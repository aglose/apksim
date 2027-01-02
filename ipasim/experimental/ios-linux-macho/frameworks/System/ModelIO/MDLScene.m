// Between Model I/O and SceneKit, both ways. SceneKit is a library of its own: its classes are found by name, so that this one also works without it.
// Texture coordinates begin at the lower left here and at the upper left there.
#import <SceneKit/ModelIO.h>
#import <UIKit/UIKit.h>
#import "ModelIO_Private.h"

static Class kit(NSString *name) { return NSClassFromString(name) ?: (apx_kit_part_symbol("SceneKit", "_ApxSceneKitHere", 1), NSClassFromString(name)); }
#define KIT(name) ((Class)kit(@#name))
static BOOL same(M4 a, M4 b) { return simd_almost_equal_elements(a, b, 1e-6f); }
// SceneKit's constants, by what the documentation calls them.
static NSString *constant(const char *symbol) { NSString *const *p = (NSString *const *)apx_kit_part_symbol("SceneKit", symbol, 1); return p ? *p : @""; }

// ---- To Model I/O ----
@interface ApxMDLFromScene : NSObject {
 @public
  id<MDLMeshBufferAllocator> _allocator;
  NSMapTable *_known;  // of materials and pictures, which are often used again
  NSMapTable<SCNNode *, MDLObject *> *_nodes;
  NSMutableArray<MDLObject *> *_moves;
  int _left;
}
@end
@implementation ApxMDLFromScene
- (instancetype)initWith:(id<MDLMeshBufferAllocator>)allocator {
  if ((self = [super init])) _allocator = allocator ?: [MDLMeshBufferDataAllocator new], _known = [NSMapTable strongToStrongObjectsMapTable], _nodes = [NSMapTable strongToStrongObjectsMapTable], _moves = [NSMutableArray new], _left = ApxMostObjects;
  return self;
}
static NSData *valuesOf(SCNGeometrySource *s, NSUInteger points, BOOL whole) {  // a V4 for each point; whole: numbers that are not parts of 1
  NSInteger n = MIN(4, s.componentsPerVector), size = s.bytesPerComponent, stride = s.dataStride ?: n * size;
  NSData *d = s.data;
  if (n < 1 || (size != 1 && size != 2 && size != 4 && size != 8) || s.dataOffset < 0 || stride < 0) return nil;
  NSMutableData *r = [NSMutableData dataWithLength:points * 16];
  V4 *v = r.mutableBytes;
  for (NSUInteger i = 0; i < points; i++) {
    v[i] = (V4){0, 0, 0, 1};
    NSUInteger at = (NSUInteger)s.dataOffset + i * (NSUInteger)stride;
    if (i >= (NSUInteger)s.vectorCount || at > d.length || d.length - at < (NSUInteger)(n * size)) continue;
    for (NSInteger k = 0; k < n; k++) {
      const uint8_t *p = (const uint8_t *)d.bytes + at + k * size;
      double x = 0;
      if (s.floatComponents) { if (size == 4) { float f; memcpy(&f, p, 4), x = f; } else if (size == 8) memcpy(&x, p, 8); else if (size == 2) { __fp16 h; memcpy(&h, p, 2), x = h; } }
      else { uint64_t u = 0; memcpy(&u, p, size), x = whole ? u : size < 4 ? u / (double)((1u << size * 8) - 1) : u; }
      v[i][k] = isfinite(x) ? x : 0;
    }
  }
  return r;
}
- (MDLSubmesh *)submesh:(SCNGeometryElement *)e points:(NSUInteger)points material:(MDLMaterial *)material name:(NSString *)name {
  NSInteger size = e.bytesPerIndex, channels = MAX(1, e.indicesChannelCount);
  NSUInteger count = e.primitiveCount, all = size == 1 || size == 2 || size == 4 ? e.data.length / size : 0;
  SCNGeometryPrimitiveType type = e.primitiveType;
  NSUInteger head = type == SCNGeometryPrimitiveTypePolygon ? count : 0;
  NSMutableData *index = [NSMutableData new], *counts = [NSMutableData new];
  uint32_t (^at)(NSUInteger) = ^uint32_t(NSUInteger i) {
    if (!e.data.length) return (uint32_t)i;
    if (i >= all) return UINT32_MAX;
    uint32_t v = 0;
    memcpy(&v, (const char *)e.data.bytes + i * size, size);
    return v;
  };
  NSUInteger each = all > head ? (all - head) / channels : 0;
  uint32_t (^corner)(NSUInteger) = ^uint32_t(NSUInteger i) { return e.data.length && i >= each ? UINT32_MAX : at(head + (e.interleavedIndicesChannels ? i * channels : i)); };  // the first channel is that of the places
  NSUInteger most = e.data.length ? all : points;
  if (count > most) count = most;
  MDLGeometryType to = MDLGeometryTypeTriangles;
  if (type == SCNGeometryPrimitiveTypePolygon) {
    BOOL four = count > 0;
    NSUInteger from = 0;
    for (NSUInteger i = 0; i < count; i++) {
      uint32_t n = at(i);
      if (n > each - MIN(each, from)) break;
      for (uint32_t k = 0; k < n; k++) { uint32_t c = corner(from + k); [index appendBytes:&c length:4]; }
      [counts appendBytes:&n length:4], from += n, four &= n == 4;
    }
    to = four ? MDLGeometryTypeQuads : MDLGeometryTypeVariableTopology;
  } else {
    BOOL strip = type == SCNGeometryPrimitiveTypeTriangleStrip;
    uint32_t n = type == SCNGeometryPrimitiveTypePoint ? 1 : type == SCNGeometryPrimitiveTypeLine ? 2 : 3;
    to = n == 1 ? MDLGeometryTypePoints : n == 2 ? MDLGeometryTypeLines : MDLGeometryTypeTriangles;
    for (NSUInteger i = 0; i < count; i++) {
      uint32_t c[3];
      BOOL there = YES;
      for (uint32_t k = 0; k < n; k++) c[k] = corner(strip ? i + (i & 1 && k < 2 ? 1 - k : k) : i * n + k), there &= c[k] != UINT32_MAX;
      if (!there) break;
      [index appendBytes:c length:n * 4], [counts appendBytes:&n length:4];
    }
  }
  return ApxMDLSubmesh(name, index, points, to, material, counts, _allocator) ?: ApxMDLSubmesh(name, index, points, MDLGeometryTypeTriangles, material, counts, _allocator);
}
- (void)take:(id)contents from:(SCNMaterialProperty *)from as:(MDLMaterialSemantic)semantic name:(NSString *)name into:(MDLMaterial *)m {
  if (!contents) return;
  MDLMaterialProperty *p = [[MDLMaterialProperty alloc] initWithName:name semantic:semantic];
  MDLTexture *t = nil;
  if ([contents isKindOfClass:UIColor.class]) p.color = [contents CGColor];
  else if ([contents isKindOfClass:NSNumber.class]) p.floatValue = [contents floatValue];
  else if ([contents isKindOfClass:NSString.class]) p.stringValue = contents;
  else if ([contents isKindOfClass:NSURL.class]) t = [[MDLURLTexture alloc] initWithURL:contents name:[contents lastPathComponent]];
  else if ([contents isKindOfClass:MDLTexture.class]) t = contents;
  else {
    t = [_known objectForKey:contents];
    CGImageRef i = [contents isKindOfClass:UIImage.class] ? [contents CGImage] : CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID() ? (__bridge CGImageRef)contents : NULL;
    if (!t && i && [(t = [MDLTexture new]) _apxTake:i]) [_known setObject:t forKey:contents];
    if (!t) return;  // a layer, a film or a scene
  }
  if (t) {
    static const MDLMaterialTextureWrapMode wraps[] = {MDLMaterialTextureWrapModeClamp, MDLMaterialTextureWrapModeRepeat, MDLMaterialTextureWrapModeClamp, MDLMaterialTextureWrapModeMirror};
    MDLTextureSampler *s = [MDLTextureSampler new];
    s.texture = t, s.hardwareFilter = [MDLTextureFilter new];
    s.hardwareFilter.sWrapMode = wraps[from.wrapS & 3], s.hardwareFilter.tWrapMode = wraps[from.wrapT & 3];
    if (from.magnificationFilter == SCNFilterModeNearest) s.hardwareFilter.magFilter = MDLMaterialTextureFilterModeNearest;
    if (from.minificationFilter == SCNFilterModeNearest) s.hardwareFilter.minFilter = MDLMaterialTextureFilterModeNearest;
    M4 turn = SCNMatrix4ToMat4(from.contentsTransform);
    if (!same(turn, matrix_identity_float4x4)) s.transform = [[MDLTransform alloc] initWithMatrix:turn];
    p.textureSamplerValue = s;
  }
  [m setProperty:p];
}
- (MDLMaterial *)material:(SCNMaterial *)m {
  if (!m) return nil;
  MDLMaterial *r = [_known objectForKey:m];
  if (r) return r;
  BOOL physical = [m.lightingModelName isEqual:constant("_SCNLightingModelPhysicallyBased")];
  r = [[MDLMaterial alloc] initWithName:m.name ?: @"" scatteringFunction:physical ? [MDLPhysicallyPlausibleScatteringFunction new] : [MDLScatteringFunction new]];
  [_known setObject:r forKey:m];
  [self take:m.diffuse.contents from:m.diffuse as:MDLMaterialSemanticBaseColor name:@"baseColor" into:r];
  [self take:m.emission.contents ?: UIColor.blackColor from:m.emission as:MDLMaterialSemanticEmission name:@"emission" into:r];
  if (physical) {
    [self take:m.metalness.contents from:m.metalness as:MDLMaterialSemanticMetallic name:@"metallic" into:r];
    [self take:m.roughness.contents from:m.roughness as:MDLMaterialSemanticRoughness name:@"roughness" into:r];
    [self take:m.clearCoat.contents from:m.clearCoat as:MDLMaterialSemanticClearcoat name:@"clearcoat" into:r];
  } else {
    [self take:m.specular.contents from:m.specular as:MDLMaterialSemanticSpecular name:@"specular" into:r];
    [r setProperty:[[MDLMaterialProperty alloc] initWithName:@"specularExponent" semantic:MDLMaterialSemanticSpecularExponent float:m.shininess]];
  }
  if (![m.normal.contents isKindOfClass:UIColor.class]) [self take:m.normal.contents from:m.normal as:MDLMaterialSemanticTangentSpaceNormal name:@"normal" into:r];
  if (![m.ambientOcclusion.contents isKindOfClass:UIColor.class]) [self take:m.ambientOcclusion.contents from:m.ambientOcclusion as:MDLMaterialSemanticAmbientOcclusion name:@"ambientOcclusion" into:r];
  if (![m.displacement.contents isKindOfClass:UIColor.class]) [self take:m.displacement.contents from:m.displacement as:MDLMaterialSemanticDisplacement name:@"displacement" into:r];
  id clear = m.transparent.contents;
  if (clear && ![clear isKindOfClass:UIColor.class]) [self take:clear from:m.transparent as:MDLMaterialSemanticOpacity name:@"opacity" into:r];
  else [r setProperty:[[MDLMaterialProperty alloc] initWithName:@"opacity" semantic:MDLMaterialSemanticOpacity float:m.transparency]];
  r.materialFace = m.doubleSided ? MDLMaterialFaceDoubleSided : m.cullMode == SCNCullModeFront ? MDLMaterialFaceBack : MDLMaterialFaceFront;
  return r;
}
- (MDLMesh *)mesh:(SCNGeometry *)g skinner:(SCNSkinner *)skinner {
  MDLMesh *mesh = [[MDLMesh alloc] initWithBufferAllocator:_allocator];
  mesh.name = g.name ?: @"";
  NSArray<SCNGeometrySource *> *sources = g.geometrySources;
  NSUInteger points = 0;
  for (SCNGeometrySource *s in sources) if ([s.semantic isEqual:constant("_SCNGeometrySourceSemanticVertex")]) points = MIN(MAX(0, s.vectorCount), 1 << 27);
  mesh.vertexCount = points;
  NSArray *names = @[@[constant("_SCNGeometrySourceSemanticVertex"), MDLVertexAttributePosition, @3], @[constant("_SCNGeometrySourceSemanticNormal"), MDLVertexAttributeNormal, @3], @[constant("_SCNGeometrySourceSemanticTexcoord"), MDLVertexAttributeTextureCoordinate, @2],
                     @[constant("_SCNGeometrySourceSemanticColor"), MDLVertexAttributeColor, @4], @[constant("_SCNGeometrySourceSemanticTangent"), MDLVertexAttributeTangent, @4], @[constant("_SCNGeometrySourceSemanticBoneWeights"), MDLVertexAttributeJointWeights, @4],
                     @[constant("_SCNGeometrySourceSemanticBoneIndices"), MDLVertexAttributeJointIndices, @4]];
  if (skinner) sources = [sources arrayByAddingObjectsFromArray:[NSArray arrayWithObjects:skinner.boneWeights ?: (id)skinner.boneIndices, skinner.boneIndices, nil]];
  for (SCNGeometrySource *s in sources) for (NSArray *n in names) {
    if (![s.semantic isEqual:n[0]]) continue;
    NSString *name = n[1];
    for (int more = 1; [mesh.vertexDescriptor attributeNamed:name] && more < 8; more++) name = [NSString stringWithFormat:@"%@%d", n[1], more];  // more texture coordinates
    BOOL joints = n == names[6];
    NSMutableData *v = [valuesOf(s, points, joints) mutableCopy];
    V4 *p = v.mutableBytes;
    if (!v) break;
    if (n == names[2]) for (NSUInteger i = 0; i < points; i++) p[i].y = 1 - p[i].y;
    int parts = [n[2] intValue];
    [mesh _apxSet:name values:p format:joints ? MDLVertexFormatUShort4 : (MDLVertexFormat)(MDLVertexFormatFloatBits | parts)];
    break;
  }
  NSArray<SCNGeometryElement *> *elements = g.geometryElements;
  NSArray<SCNMaterial *> *materials = g.materials;
  NSUInteger i = 0;
  for (SCNGeometryElement *e in elements) {
    SCNMaterial *m = materials.count ? materials[i % materials.count] : nil;
    MDLSubmesh *s = [self submesh:e points:points material:[self material:m] name:m.name ?: @""];
    if (s) [mesh.submeshes addObject:s];
    i++;
  }
  return mesh;
}
- (MDLLight *)light:(SCNLight *)l {
  NSString *type = l.type;
  BOOL area = [type isEqual:constant("_SCNLightTypeArea")], ies = [type isEqual:constant("_SCNLightTypeIES")];
  MDLPhysicallyPlausibleLight *r = area ? [MDLAreaLight new] : ies && l.IESProfileURL ? [[MDLPhotometricLight alloc] initWithIESProfile:l.IESProfileURL] ?: [MDLPhysicallyPlausibleLight new] : [MDLPhysicallyPlausibleLight new];
  if ([type isEqual:constant("_SCNLightTypeProbe")]) { MDLLightProbe *p = [[MDLLightProbe alloc] initWithReflectiveTexture:nil irradianceTexture:nil]; p.name = l.name ?: @""; return p; }
  if (area) {
    MDLAreaLight *a = (MDLAreaLight *)r;
    simd_float3 e = l.areaExtents;
    a.lightType = MDLLightTypeRectangularArea, a.areaRadius = e.x / 2, a.aspect = e.y / MAX(1e-6f, e.x);
  } else if (!ies) r.lightType = [type isEqual:constant("_SCNLightTypeAmbient")] ? MDLLightTypeAmbient : [type isEqual:constant("_SCNLightTypeDirectional")] ? MDLLightTypeDirectional : [type isEqual:constant("_SCNLightTypeSpot")] ? MDLLightTypeSpot : MDLLightTypePoint;
  r.name = l.name ?: @"", r.lumens = l.intensity;
  UIColor *c = [l.color isKindOfClass:UIColor.class] ? l.color : l.color && CFGetTypeID((__bridge CFTypeRef)l.color) == CGColorGetTypeID() ? [UIColor colorWithCGColor:(__bridge CGColorRef)l.color] : UIColor.whiteColor;
  r.color = c.CGColor;
  r.innerConeAngle = l.spotInnerAngle / 2, r.outerConeAngle = l.spotOuterAngle / 2;  // whole angles there, from the middle here
  r.attenuationStartDistance = l.attenuationStartDistance, r.attenuationEndDistance = l.attenuationEndDistance > 0 ? l.attenuationEndDistance : FLT_MAX;
  return r;
}
- (MDLCamera *)camera:(SCNCamera *)c {
  MDLCamera *r = [MDLCamera new];
  r.name = c.name ?: @"", r.nearVisibilityDistance = c.zNear, r.farVisibilityDistance = c.zFar;
  r.sensorVerticalAperture = c.sensorHeight, r.projection = c.usesOrthographicProjection ? MDLCameraProjectionOrthographic : MDLCameraProjectionPerspective;
  r.fieldOfView = c.fieldOfView, r.fStop = c.fStop, r.focusDistance = c.focusDistance, r.apertureBladeCount = MAX(0, c.apertureBladeCount);
  return r;
}
// Its movement of its own: animations of the transform with values at times.
- (BOOL)moves:(SCNNode *)node into:(void (^)(M4 m, double time))each {
  BOOL some = NO;
  for (NSString *key in node.animationKeys) {
    SCNAnimation *a = [node animationPlayerForKey:key].animation;
    CAAnimation *c = a ? [KIT(CAAnimation) animationWithSCNAnimation:a] : nil;
    NSArray *all = [c isKindOfClass:CAAnimationGroup.class] ? ((CAAnimationGroup *)c).animations : c ? @[c] : @[];
    for (CAKeyframeAnimation *k in all) {
      if (![k isKindOfClass:CAKeyframeAnimation.class] || ![k.keyPath isEqual:@"transform"] || some) continue;
      double length = k.duration ?: c.duration;
      for (NSUInteger i = 0; i < k.values.count; i++) {
        NSValue *v = k.values[i];
        if (![v isKindOfClass:NSValue.class] || strcmp(v.objCType, @encode(SCNMatrix4))) continue;
        double t = i < k.keyTimes.count ? k.keyTimes[i].doubleValue : k.values.count > 1 ? (double)i / (k.values.count - 1) : 0;
        each(SCNMatrix4ToMat4(v.SCNMatrix4Value), k.beginTime + t * length), some = YES;
      }
    }
  }
  return some;
}
- (MDLObject *)object:(SCNNode *)node depth:(int)depth {
  if (--_left < 0 || depth > ApxMostDepth) return nil;
  MDLObject *o = node.geometry ? [self mesh:node.geometry skinner:node.skinner] : node.light ? [self light:node.light] : node.camera ? [self camera:node.camera] : [MDLObject new];
  o.name = node.name ?: o.name ?: @"", o.hidden = node.hidden;
  if (node.geometry && node.light) [o addChild:[self light:node.light]];  // a node can have all three at once
  if ((node.geometry || node.light) && node.camera) [o addChild:[self camera:node.camera]];
  M4 m = node.simdTransform;  // the pivot is in it
  MDLTransform *t = [[MDLTransform alloc] initWithMatrix:m];
  BOOL moves = [self moves:node into:^(M4 at, double time) { [t setMatrix:at forTime:time]; }];
  if (moves || !same(m, matrix_identity_float4x4)) o.transform = t;
  [_nodes setObject:o forKey:node];
  for (SCNNode *c in node.childNodes) { MDLObject *b = [self object:c depth:depth + 1]; if (b) [o addChild:b]; }
  return o;
}
- (void)bind:(SCNNode *)node depth:(int)depth {  // once all nodes are there
  SCNSkinner *s = node.skinner;
  MDLObject *o = [_nodes objectForKey:node];
  if (s && o && s.bones.count) {
    NSMutableArray<NSString *> *paths = [NSMutableArray new];
    NSHashTable *bones = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (SCNNode *b in s.bones) [bones addObject:b];
    for (SCNNode *b in s.bones) {
      NSString *path = b.name ?: @"";
      int n = 0;
      for (SCNNode *up = b.parentNode; up && [bones containsObject:up] && n < ApxMostDepth; up = up.parentNode, n++) path = [NSString stringWithFormat:@"%@/%@", up.name ?: @"", path];
      [paths addObject:path];
    }
    MDLSkeleton *k = [[MDLSkeleton alloc] initWithName:[(s.skeleton.name ?: o.name) stringByAppendingString:@"-skeleton"] jointPaths:paths];
    MDLPackedJointAnimation *moves = [[MDLPackedJointAnimation alloc] initWithName:@"" jointPaths:paths];
    NSUInteger n = paths.count;
    NSMutableData *bind = [NSMutableData dataWithLength:n * sizeof(M4)], *rest = [NSMutableData dataWithLength:n * sizeof(M4)];
    NSMutableIndexSet *times = [NSMutableIndexSet new];
    NSMutableArray<MDLObject *> *joints = [NSMutableArray new];
    for (NSUInteger i = 0; i < n; i++) {
      ((M4 *)bind.mutableBytes)[i] = i < s.boneInverseBindTransforms.count ? simd_inverse(SCNMatrix4ToMat4(s.boneInverseBindTransforms[i].SCNMatrix4Value)) : matrix_identity_float4x4;
      ((M4 *)rest.mutableBytes)[i] = s.bones[i].simdTransform;
      MDLObject *j = [_nodes objectForKey:s.bones[i]] ?: [MDLObject new];
      [joints addObject:j];
      if (j.transform.keyTimes.count > 1) for (NSNumber *t in j.transform.keyTimes) [times addIndex:(NSUInteger)MAX(0, MIN(1e9, t.doubleValue * 1000))];
    }
    [k.jointBindTransforms setFloat4x4Array:bind.bytes count:n], [k.jointRestTransforms setFloat4x4Array:rest.bytes count:n];
    MDLAnimationBindComponent *c = [MDLAnimationBindComponent new];
    c.skeleton = k, c.jointPaths = paths;
    M4 g = SCNMatrix4ToMat4(s.baseGeometryBindTransform);
    matrix_double4x4 wide;
    for (int i = 0; i < 4; i++) wide.columns[i] = __builtin_convertvector(g.columns[i], simd_double4);
    c.geometryBindTransform = wide;
    if (times.count && times.count * n < 2000000) {
      NSMutableData *move = [NSMutableData dataWithLength:n * 16], *turn = [NSMutableData dataWithLength:n * sizeof(simd_quatf)], *size = [NSMutableData dataWithLength:n * 16];
      for (NSUInteger ms = times.firstIndex; ms != NSNotFound; ms = [times indexGreaterThanIndex:ms]) {
        for (NSUInteger i = 0; i < n; i++) {
          M4 m = joints[i].transform ? [joints[i].transform localTransformAtTime:ms / 1000.0] : matrix_identity_float4x4;
          V3 scale = {simd_length(m.columns[0].xyz), simd_length(m.columns[1].xyz), simd_length(m.columns[2].xyz)};
          ((V3 *)move.mutableBytes)[i] = m.columns[3].xyz, ((V3 *)size.mutableBytes)[i] = scale;
          for (int a = 0; a < 3; a++) m.columns[a] /= MAX(1e-20f, scale[a]);
          ((simd_quatf *)turn.mutableBytes)[i] = simd_quaternion(m);
        }
        [moves.translations setFloat3Array:move.bytes count:n atTime:ms / 1000.0], [moves.scales setFloat3Array:size.bytes count:n atTime:ms / 1000.0], [moves.rotations setFloatQuaternionArray:turn.bytes count:n atTime:ms / 1000.0];
      }
      c.jointAnimation = moves, [_moves addObject:moves];
    }
    [o setComponent:c forProtocol:@protocol(MDLComponent)];
  }
  if (depth < ApxMostDepth) for (SCNNode *c in node.childNodes) [self bind:c depth:depth + 1];
}
- (void)scene:(SCNScene *)scene into:(MDLAsset *)asset {
  SCNNode *root = scene.rootNode;
  BOOL plain = same(root.simdTransform, matrix_identity_float4x4) && !root.geometry && !root.light && !root.camera;
  for (SCNNode *n in plain ? root.childNodes : @[root]) { MDLObject *o = [self object:n depth:0]; if (o) [asset addObject:o]; }
  [self bind:root depth:0];
  for (MDLObject *o in _moves) [asset.animations addObject:o];
  NSNumber *start = [scene attributeForKey:constant("_SCNSceneStartTimeAttributeKey")], *end = [scene attributeForKey:constant("_SCNSceneEndTimeAttributeKey")], *rate = [scene attributeForKey:constant("_SCNSceneFrameRateAttributeKey")];
  double last = 0;
  for (SCNNode *n in _nodes) last = MAX(last, [_nodes objectForKey:n].transform.maximumTime);
  asset.startTime = [start isKindOfClass:NSNumber.class] ? start.doubleValue : 0;
  asset.endTime = MAX(last, [end isKindOfClass:NSNumber.class] ? end.doubleValue : 0);
  if (asset.endTime > asset.startTime) asset.frameInterval = [rate isKindOfClass:NSNumber.class] && rate.doubleValue > 0 ? 1 / rate.doubleValue : 1 / 24.0;  // UNDOCUMENTED: 24 where the scene does not say
  NSValue *up = [scene attributeForKey:constant("_SCNSceneUpAxisAttributeKey")];
  if ([up isKindOfClass:NSValue.class] && !strcmp(up.objCType, @encode(SCNVector3))) { SCNVector3 v = up.SCNVector3Value; asset.upAxis = (V3){v.x, v.y, v.z}; }
}
@end

@implementation MDLAsset (SceneKit)
+ (instancetype)assetWithSCNScene:(SCNScene *)scene { return [self assetWithSCNScene:scene bufferAllocator:nil]; }
+ (instancetype)assetWithSCNScene:(SCNScene *)scene bufferAllocator:(id<MDLMeshBufferAllocator>)allocator {
  MDLAsset *a = [[self alloc] initWithBufferAllocator:allocator];
  if (scene) [[[ApxMDLFromScene alloc] initWith:a.bufferAllocator] scene:scene into:a];
  return a;
}
@end
@implementation MDLAsset (ApxScene)
- (BOOL)_apxUsd:(NSURL *)url error:(NSString **)why {  // the reader of OpenUSD is SceneKit's
  NSError *error = nil;
  SCNScene *scene = [KIT(SCNScene) sceneWithURL:url options:nil error:&error];
  if (!scene) { *why = error.localizedDescription ?: @"The file is damaged."; return NO; }
  [[[ApxMDLFromScene alloc] initWith:self.bufferAllocator] scene:scene into:self];
  return YES;
}
@end
@implementation MDLObject (SceneKit)
+ (instancetype)objectWithSCNNode:(SCNNode *)node { return [self objectWithSCNNode:node bufferAllocator:nil]; }
+ (instancetype)objectWithSCNNode:(SCNNode *)node bufferAllocator:(id<MDLMeshBufferAllocator>)allocator {
  ApxMDLFromScene *f = [[ApxMDLFromScene alloc] initWith:allocator];
  MDLObject *o = node ? [f object:node depth:0] : nil;
  if (o) [f bind:node depth:0];
  return o ?: [MDLObject new];
}
@end
@implementation MDLMesh (SceneKit)
+ (instancetype)meshWithSCNGeometry:(SCNGeometry *)g { return [self meshWithSCNGeometry:g bufferAllocator:nil]; }
+ (instancetype)meshWithSCNGeometry:(SCNGeometry *)g bufferAllocator:(id<MDLMeshBufferAllocator>)allocator { return [[[ApxMDLFromScene alloc] initWith:allocator] mesh:g skinner:nil]; }
@end
@implementation MDLSubmesh (SceneKit)
+ (instancetype)submeshWithSCNGeometryElement:(SCNGeometryElement *)e { return [self submeshWithSCNGeometryElement:e bufferAllocator:nil]; }
+ (instancetype)submeshWithSCNGeometryElement:(SCNGeometryElement *)e bufferAllocator:(id<MDLMeshBufferAllocator>)allocator { return [[[ApxMDLFromScene alloc] initWith:allocator] submesh:e points:(NSUInteger)1 << 27 material:nil name:@""]; }
@end
@implementation MDLMaterial (SceneKit)
+ (instancetype)materialWithSCNMaterial:(SCNMaterial *)m { return [[[ApxMDLFromScene alloc] initWith:nil] material:m] ?: [self new]; }
@end
@implementation MDLLight (SceneKit)
+ (instancetype)lightWithSCNLight:(SCNLight *)l { return [[[ApxMDLFromScene alloc] initWith:nil] light:l]; }
@end
@implementation MDLCamera (SceneKit)
+ (instancetype)cameraWithSCNCamera:(SCNCamera *)c { return [[[ApxMDLFromScene alloc] initWith:nil] camera:c]; }
@end

// ---- To SceneKit ----
static SCNGeometryElement *elementOf(MDLSubmesh *s) {
  NSData *counts, *faces = [s _apxFaces:&counts];
  NSUInteger n = counts.length / 4;
  const uint32_t *c = counts.bytes;
  uint32_t least = UINT32_MAX, most = 0;
  for (NSUInteger i = 0; i < n; i++) least = MIN(least, c[i]), most = MAX(most, c[i]);
  SCNGeometryPrimitiveType type = !n || (least == 3 && most == 3) ? SCNGeometryPrimitiveTypeTriangles : least == 2 && most == 2 ? SCNGeometryPrimitiveTypeLine : least == 1 && most == 1 ? SCNGeometryPrimitiveTypePoint : SCNGeometryPrimitiveTypePolygon;
  NSMutableData *all = [NSMutableData new];
  if (type == SCNGeometryPrimitiveTypePolygon) [all appendData:counts];
  [all appendData:faces];
  return [KIT(SCNGeometryElement) geometryElementWithData:all primitiveType:type primitiveCount:n bytesPerIndex:4];
}
static void show(MDLMaterialProperty *p, SCNMaterialProperty *to) {
  id contents = nil;
  switch (p.type) {
    case MDLMaterialPropertyTypeColor: contents = p.color ? [UIColor colorWithCGColor:p.color] : nil; break;
    case MDLMaterialPropertyTypeFloat3: case MDLMaterialPropertyTypeFloat4: { V4 v = p.float4Value; contents = [UIColor colorWithRed:v.x green:v.y blue:v.z alpha:v.w]; break; }
    case MDLMaterialPropertyTypeFloat: contents = @(p.floatValue); break;
    case MDLMaterialPropertyTypeURL: contents = p.URLValue; break;
    case MDLMaterialPropertyTypeString: contents = p.stringValue; break;
    case MDLMaterialPropertyTypeTexture: {
      MDLTextureSampler *s = p.textureSamplerValue;
      contents = [s.texture isKindOfClass:MDLURLTexture.class] ? (id)((MDLURLTexture *)s.texture).URL : s.texture;
      static const SCNWrapMode wraps[] = {SCNWrapModeClamp, SCNWrapModeRepeat, SCNWrapModeMirror};
      MDLTextureFilter *f = s.hardwareFilter;
      to.wrapS = f && f.sWrapMode < 3 ? wraps[f.sWrapMode] : SCNWrapModeRepeat, to.wrapT = f && f.tWrapMode < 3 ? wraps[f.tWrapMode] : SCNWrapModeRepeat;
      if (f.magFilter == MDLMaterialTextureFilterModeNearest && f) to.magnificationFilter = SCNFilterModeNearest;
      if (f.minFilter == MDLMaterialTextureFilterModeNearest && f) to.minificationFilter = SCNFilterModeNearest;
      if (s.transform) to.contentsTransform = SCNMatrix4FromMat4(s.transform.matrix);
      break;
    }
    default: return;
  }
  if (p.type == MDLMaterialPropertyTypeURL || p.type == MDLMaterialPropertyTypeString) to.wrapS = to.wrapT = SCNWrapModeRepeat;
  if (contents) to.contents = contents;
}
static SCNMaterial *materialOf(MDLMaterial *m, NSMapTable *known) {
  if (!m) return nil;
  SCNMaterial *r = [known objectForKey:m];
  if (r) return r;
  r = [KIT(SCNMaterial) material], [known setObject:r forKey:m];
  BOOL physical = [m.scatteringFunction isKindOfClass:MDLPhysicallyPlausibleScatteringFunction.class];
  r.name = m.name, r.lightingModelName = constant(physical ? "_SCNLightingModelPhysicallyBased" : "_SCNLightingModelBlinn");
  r.doubleSided = m.materialFace == MDLMaterialFaceDoubleSided, r.cullMode = m.materialFace == MDLMaterialFaceBack ? SCNCullModeFront : SCNCullModeBack;
  MDLMaterialProperty *(^of)(MDLMaterialSemantic) = ^(MDLMaterialSemantic s) { return [m propertyWithSemantic:s]; };
  BOOL (^drawn)(MDLMaterialProperty *) = ^BOOL(MDLMaterialProperty *p) { return p.type == MDLMaterialPropertyTypeURL || p.type == MDLMaterialPropertyTypeTexture || p.type == MDLMaterialPropertyTypeString; };
  show(of(MDLMaterialSemanticBaseColor), r.diffuse);
  if (of(MDLMaterialSemanticBaseColor).type == MDLMaterialPropertyTypeFloat) { float g = of(MDLMaterialSemanticBaseColor).floatValue; r.diffuse.contents = [UIColor colorWithWhite:g alpha:1]; }
  // The gray that every scattering function begins with, and the Ka of .mtl, which stands for light from all around, do not make a surface shine here.
  MDLMaterialProperty *glow = of(MDLMaterialSemanticEmission);
  V3 e = glow.float3Value;
  if (glow && [glow.name.lowercaseString hasSuffix:@"ka"]) show(glow, r.ambient), r.locksAmbientWithDiffuse = YES;
  else if (glow && (drawn(glow) || !(glow == m.scatteringFunction.emission && e.x == .8f && e.y == .8f && e.z == .8f))) show(glow, r.emission);
  if (physical) show(of(MDLMaterialSemanticMetallic), r.metalness), show(of(MDLMaterialSemanticRoughness), r.roughness), show(of(MDLMaterialSemanticClearcoat), r.clearCoat);
  else {
    show(of(MDLMaterialSemanticSpecular), r.specular);
    MDLMaterialProperty *x = of(MDLMaterialSemanticSpecularExponent);
    if (x && !drawn(x)) r.shininess = MAX(0, x.floatValue);
  }
  MDLMaterialProperty *n = of(MDLMaterialSemanticTangentSpaceNormal), *b = of(MDLMaterialSemanticBump), *clear = of(MDLMaterialSemanticOpacity), *ao = of(MDLMaterialSemanticAmbientOcclusion), *d = of(MDLMaterialSemanticDisplacement);
  if (n && drawn(n)) show(n, r.normal);
  else if (b && drawn(b)) {  // heights become normals
    MDLTexture *t = b.type == MDLMaterialPropertyTypeTexture ? b.textureSamplerValue.texture : b.URLValue ? [[MDLURLTexture alloc] initWithURL:b.URLValue name:nil] : nil;
    if (t) r.normal.contents = [[MDLNormalMapTexture alloc] initByGeneratingNormalMapWithTexture:t name:@"" smoothness:0 contrast:4], r.normal.wrapS = r.normal.wrapT = SCNWrapModeRepeat;
  }
  if (clear && drawn(clear)) show(clear, r.transparent), r.transparencyMode = SCNTransparencyModeAOne; else if (clear) r.transparency = MAX(0, MIN(1, clear.floatValue));
  if (ao && drawn(ao)) show(ao, r.ambientOcclusion);
  if (d && drawn(d)) show(d, r.displacement);
  return r;
}
static SCNGeometrySource *sourceOf(MDLMesh *m, NSString *name, const char *semantic, int parts) {
  NSMutableData *v = [m _apxValues:name];
  if (!v || !m.vertexCount) return nil;
  NSUInteger n = m.vertexCount;
  const V4 *p = v.bytes;
  if (parts < 0) {  // joints
    NSMutableData *d = [NSMutableData dataWithLength:n * 8];
    for (NSUInteger i = 0; i < n * 4; i++) ((uint16_t *)d.mutableBytes)[i] = MAX(0, MIN(65535, i % 4 < (NSUInteger)ApxMDLParts([m.vertexDescriptor attributeNamed:name].format) ? ((const float *)p)[i] : 0));
    return [KIT(SCNGeometrySource) geometrySourceWithData:d semantic:constant(semantic) vectorCount:n floatComponents:NO componentsPerVector:4 bytesPerComponent:2 dataOffset:0 dataStride:8];
  }
  NSMutableData *d = [NSMutableData dataWithLength:n * parts * 4];
  float *to = d.mutableBytes;
  for (NSUInteger i = 0; i < n; i++) for (int k = 0; k < parts; k++) *to++ = parts == 2 && k == 1 ? 1 - p[i].y : p[i][k];
  return [KIT(SCNGeometrySource) geometrySourceWithData:d semantic:constant(semantic) vectorCount:n floatComponents:YES componentsPerVector:parts bytesPerComponent:4 dataOffset:0 dataStride:parts * 4];
}
static SCNGeometry *geometryOf(MDLMesh *m, NSMapTable *known) {
  SCNGeometry *g = [known objectForKey:m];
  if (g) return g;
  NSMutableArray *sources = [NSMutableArray new], *elements = [NSMutableArray new], *materials = [NSMutableArray new];
  void (^add)(id) = ^(id s) { if (s) [sources addObject:s]; };
  add(sourceOf(m, MDLVertexAttributePosition, "_SCNGeometrySourceSemanticVertex", 3)), add(sourceOf(m, MDLVertexAttributeNormal, "_SCNGeometrySourceSemanticNormal", 3));
  for (int i = 0; i < 8; i++) add(sourceOf(m, i ? [NSString stringWithFormat:@"%@%d", MDLVertexAttributeTextureCoordinate, i] : MDLVertexAttributeTextureCoordinate, "_SCNGeometrySourceSemanticTexcoord", 2));
  add(sourceOf(m, MDLVertexAttributeColor, "_SCNGeometrySourceSemanticColor", 4));
  if (ApxMDLParts([m.vertexDescriptor attributeNamed:MDLVertexAttributeTangent].format) == 4) add(sourceOf(m, MDLVertexAttributeTangent, "_SCNGeometrySourceSemanticTangent", 4));
  for (MDLSubmesh *s in m.submeshes) [elements addObject:elementOf(s)], [materials addObject:materialOf(s.material, known) ?: [KIT(SCNMaterial) material]];
  g = [KIT(SCNGeometry) geometryWithSources:sources elements:elements];
  g.name = m.name.length ? m.name : nil, g.materials = materials;
  [known setObject:g forKey:m];
  return g;
}
static SCNLight *lightOf(MDLLight *l) {
  SCNLight *r = [KIT(SCNLight) light];
  static const char *types[] = {"_SCNLightTypeOmni", "_SCNLightTypeAmbient", "_SCNLightTypeDirectional", "_SCNLightTypeSpot", "_SCNLightTypeOmni", "_SCNLightTypeArea", "_SCNLightTypeArea", "_SCNLightTypeArea", "_SCNLightTypeArea", "_SCNLightTypeIES", "_SCNLightTypeProbe", "_SCNLightTypeProbe"};
  MDLLightType type = l.lightType;
  r.type = constant(types[type < 12 ? type : 0]), r.name = l.name.length ? l.name : nil;
  if (![l isKindOfClass:MDLPhysicallyPlausibleLight.class]) return r;
  MDLPhysicallyPlausibleLight *p = (MDLPhysicallyPlausibleLight *)l;
  if (p.color) r.color = [UIColor colorWithCGColor:p.color];
  r.intensity = p.lumens, r.spotInnerAngle = MIN(180, p.innerConeAngle * 2), r.spotOuterAngle = MIN(180, p.outerConeAngle * 2);
  if (p.attenuationEndDistance < FLT_MAX) r.attenuationStartDistance = p.attenuationStartDistance, r.attenuationEndDistance = p.attenuationEndDistance;
  if ([l isKindOfClass:MDLAreaLight.class] && type >= MDLLightTypeLinear && type <= MDLLightTypeSuperElliptical) {
    float w = ((MDLAreaLight *)l).areaRadius * 2;
    r.areaType = SCNLightAreaTypeRectangle, r.areaExtents = (V3){w, type == MDLLightTypeLinear ? w / 100 : w * ((MDLAreaLight *)l).aspect, 0};
  }
  if ([l isKindOfClass:MDLPhotometricLight.class]) r.IESProfileURL = ((MDLPhotometricLight *)l)->_profile;
  return r;
}
static SCNCamera *cameraOf(MDLCamera *c) {
  SCNCamera *r = [KIT(SCNCamera) camera];
  r.name = c.name.length ? c.name : nil, r.zNear = c.nearVisibilityDistance, r.zFar = c.farVisibilityDistance, r.sensorHeight = c.sensorVerticalAperture, r.fieldOfView = c.fieldOfView;
  r.fStop = c.fStop, r.focusDistance = c.focusDistance, r.apertureBladeCount = c.apertureBladeCount;
  if (c.projection == MDLCameraProjectionOrthographic) r.usesOrthographicProjection = YES, r.orthographicScale = c.projectionMatrix.columns[1].y ? 1 / c.projectionMatrix.columns[1].y : 1;
  return r;
}
static void play(SCNNode *n, NSArray<NSNumber *> *times, M4 (^at)(double)) {  // UNDOCUMENTED: over and over, as SceneKit's own files do
  double first = times.firstObject.doubleValue, length = times.lastObject.doubleValue;
  if (times.count < 2 || length <= first) return;
  NSMutableArray *values = [NSMutableArray new], *keys = [NSMutableArray new];
  for (NSNumber *t in times) [values addObject:[NSValue valueWithSCNMatrix4:SCNMatrix4FromMat4(at(t.doubleValue))]], [keys addObject:@(MAX(0, t.doubleValue) / length)];
  if (first > 0) [values insertObject:values[0] atIndex:0], [keys insertObject:@0 atIndex:0];
  CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
  a.values = values, a.keyTimes = keys, a.duration = length, a.repeatCount = HUGE_VALF, a.removedOnCompletion = NO;
  [n addAnimation:(id)a forKey:@"transform"];
}
static SCNNode *nodeOf(MDLObject *o, NSMapTable *known, NSMutableArray *skins, int depth, int *left) {
  if (depth > ApxMostDepth || --*left < 0) return nil;
  SCNNode *n = [KIT(SCNNode) node];
  n.name = o.name.length ? o.name : nil, n.hidden = o.hidden;
  id<MDLTransformComponent> t = o.transform;
  if (t) {
    n.simdTransform = t.matrix;
    if ([(id)t respondsToSelector:@selector(localTransformAtTime:)]) play(n, t.keyTimes, ^M4(double time) { return [t localTransformAtTime:time]; });
  }
  if ([o isKindOfClass:MDLMesh.class]) {
    n.geometry = geometryOf((MDLMesh *)o, known);
    MDLAnimationBindComponent *c = (id)[o componentConformingToProtocol:@protocol(MDLComponent)];
    if ([c isKindOfClass:MDLAnimationBindComponent.class] && c.skeleton) [skins addObject:@[n, o, c]];
  } else if ([o isKindOfClass:MDLLight.class]) n.light = lightOf((MDLLight *)o);
  else if ([o isKindOfClass:MDLCamera.class]) n.camera = cameraOf((MDLCamera *)o);
  if (o.instance && o.instance != o) {
    SCNNode *i = nodeOf(o.instance, known, skins, depth + 1, left);
    if (i) i.simdTransform = matrix_identity_float4x4, [n addChildNode:i];
  }
  for (MDLObject *b in o.children.objects) { if ([b isKindOfClass:MDLSkeleton.class] || [b isKindOfClass:MDLPackedJointAnimation.class]) continue; SCNNode *k = nodeOf(b, known, skins, depth + 1, left); if (k) [n addChildNode:k]; }
  return n;
}
static void bind(SCNNode *root, NSArray *skins) {
  for (NSArray *s in skins) {
    SCNNode *node = s[0];
    MDLMesh *mesh = s[1];
    MDLAnimationBindComponent *c = s[2];
    NSArray<NSString *> *paths = c.skeleton.jointPaths, *used = c.jointPaths ?: paths;
    SCNGeometrySource *weights = sourceOf(mesh, MDLVertexAttributeJointWeights, "_SCNGeometrySourceSemanticBoneWeights", 4), *indexes = sourceOf(mesh, MDLVertexAttributeJointIndices, "_SCNGeometrySourceSemanticBoneIndices", -1);
    NSUInteger n = paths.count;
    if (!weights || !indexes || !n || !used.count || n > 65535) continue;
    NSMutableData *binds = [NSMutableData dataWithLength:n * sizeof(M4)], *rests = [NSMutableData dataWithLength:n * sizeof(M4)];
    [c.skeleton.jointBindTransforms getFloat4x4Array:binds.mutableBytes maxCount:n], [c.skeleton.jointRestTransforms getFloat4x4Array:rests.mutableBytes maxCount:n];
    NSMutableDictionary<NSString *, SCNNode *> *bones = [NSMutableDictionary new];
    BOOL there = YES;  // nodes of the same names are the bones; or else they are made
    for (NSString *p in paths) { SCNNode *b = [root childNodeWithName:p.lastPathComponent recursively:YES]; if (b && !b.geometry) bones[p] = b; else there = NO; }
    if (!there) {
      SCNNode *top = [KIT(SCNNode) node];
      top.name = c.skeleton.name, [node.parentNode ?: node addChildNode:top], [bones removeAllObjects];
      for (NSUInteger i = 0; i < n; i++) { SCNNode *b = [KIT(SCNNode) node]; b.name = paths[i].lastPathComponent, b.simdTransform = ((const M4 *)rests.bytes)[i], bones[paths[i]] = b; }
      for (NSString *p in paths) { SCNNode *b = bones[p], *up = bones[p.stringByDeletingLastPathComponent]; if (!b.parentNode) [(up && up != b ? up : top) addChildNode:b]; }
      MDLPackedJointAnimation *a = [(id)c.jointAnimation isKindOfClass:MDLPackedJointAnimation.class] ? (id)c.jointAnimation : nil;
      NSMutableOrderedSet<NSNumber *> *times = [NSMutableOrderedSet new];
      for (MDLAnimatedValue *v in a ? @[a.translations, a.rotations, a.scales] : @[]) [times addObjectsFromArray:v.keyTimes];
      [times sortUsingComparator:^NSComparisonResult(NSNumber *x, NSNumber *y) { return [x compare:y]; }];
      NSUInteger m = a.jointPaths.count;
      for (NSUInteger i = 0; i < m && times.count > 1 && m * m * times.count < 100000000; i++) {
        SCNNode *b = bones[a.jointPaths[i]];
        if (b) play(b, times.array, ^M4(double t) {
          NSMutableData *move = [NSMutableData dataWithLength:m * 16], *turn = [NSMutableData dataWithLength:m * 16], *size = [NSMutableData dataWithLength:m * 16];
          BOOL sized = a.scales.keyTimes.count > 0;
          [a.translations getFloat3Array:move.mutableBytes maxCount:m atTime:t], [a.rotations getFloatQuaternionArray:turn.mutableBytes maxCount:m atTime:t], [a.scales getFloat3Array:size.mutableBytes maxCount:m atTime:t];
          simd_quatf q = ((const simd_quatf *)turn.bytes)[i];
          M4 r = simd_length_squared(q.vector) > 0 ? simd_matrix4x4(simd_normalize(q)) : matrix_identity_float4x4;
          for (int k = 0; k < 3 && sized; k++) r.columns[k] *= ((const V3 *)size.bytes)[i][k];
          r.columns[3].xyz = ((const V3 *)move.bytes)[i];
          return r;
        });
      }
    }
    NSMutableArray *list = [NSMutableArray new], *back = [NSMutableArray new];
    for (NSString *p in used) {
      NSUInteger i = [paths indexOfObject:p];
      [list addObject:i == NSNotFound ? [KIT(SCNNode) node] : bones[p]];
      [back addObject:[NSValue valueWithSCNMatrix4:SCNMatrix4FromMat4(i == NSNotFound ? matrix_identity_float4x4 : simd_inverse(((const M4 *)binds.bytes)[i]))]];
    }
    SCNSkinner *k = [KIT(SCNSkinner) skinnerWithBaseGeometry:node.geometry bones:list boneInverseBindTransforms:back boneWeights:weights boneIndices:indexes];
    matrix_double4x4 g = c.geometryBindTransform;
    M4 narrow;
    for (int i = 0; i < 4; i++) narrow.columns[i] = __builtin_convertvector(g.columns[i], simd_float4);
    k.baseGeometryBindTransform = SCNMatrix4FromMat4(narrow);
    node.skinner = k;
  }
}
// What SceneKit's side asks for (SCNModelIO.m).
id ApxGeometryFromMesh(id mesh);
id ApxGeometryFromMesh(id mesh) { return geometryOf(mesh, [NSMapTable strongToStrongObjectsMapTable]); }
id ApxLightFromLight(id light);
id ApxLightFromLight(id light) { return lightOf(light); }
id ApxCameraFromCamera(id camera);
id ApxCameraFromCamera(id camera) { return cameraOf(camera); }
id ApxSceneFromModel(id from);
id ApxSceneFromModel(id from) {
  NSMapTable *known = [NSMapTable strongToStrongObjectsMapTable];
  if ([from isKindOfClass:MDLSubmesh.class]) return elementOf(from);
  if ([from isKindOfClass:MDLMaterial.class]) return materialOf(from, known);
  NSMutableArray *skins = [NSMutableArray new];
  int left = ApxMostObjects;
  if ([from isKindOfClass:MDLObject.class]) { SCNNode *n = nodeOf(from, known, skins, 0, &left); bind(n, skins); return n; }
  if (![from isKindOfClass:MDLAsset.class]) return nil;
  MDLAsset *a = from;
  SCNScene *scene = [KIT(SCNScene) scene];
  for (MDLObject *o in a) { if ([o isKindOfClass:MDLSkeleton.class]) continue; SCNNode *n = nodeOf(o, known, skins, 0, &left); if (n) [scene.rootNode addChildNode:n]; }
  bind(scene.rootNode, skins);
  if (a.endTime > a.startTime) [scene setAttribute:@(a.startTime) forKey:constant("_SCNSceneStartTimeAttributeKey")], [scene setAttribute:@(a.endTime) forKey:constant("_SCNSceneEndTimeAttributeKey")];
  if (a.frameInterval > 0) [scene setAttribute:@(1 / a.frameInterval) forKey:constant("_SCNSceneFrameRateAttributeKey")];
  [scene setAttribute:[NSValue valueWithSCNVector3:SCNVector3Make(a.upAxis.x, a.upAxis.y, a.upAxis.z)] forKey:constant("_SCNSceneUpAxisAttributeKey")];
  return scene;
}
