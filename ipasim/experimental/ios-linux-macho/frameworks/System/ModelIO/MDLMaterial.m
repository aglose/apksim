// Materials: values with a meaning, the sets of them that tell how light is thrown back, and graphs that work values out.
#import "ModelIO_Private.h"

@implementation MDLTextureFilter
- (instancetype)init {  // UNDOCUMENTED: textures are repeated, as those of files are; documented: all filters begin linear
  if ((self = [super init])) _sWrapMode = _tWrapMode = _rWrapMode = MDLMaterialTextureWrapModeRepeat, _minFilter = _magFilter = MDLMaterialTextureFilterModeLinear, _mipFilter = MDLMaterialMipMapFilterModeLinear;
  return self;
}
@end
@implementation MDLTextureSampler
@end

@implementation MDLMaterialProperty {
  V4 _v;
}
@synthesize name = _name;
- (instancetype)init { return [self initWithName:@"" semantic:MDLMaterialSemanticNone]; }
- (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic { if ((self = [super init])) _name = [name copy] ?: @"", _semantic = semantic, _matrix4x4 = matrix_identity_float4x4, _luminance = 1; return self; }
#define WITH(label, T, property) - (instancetype)initWithName:(NSString *)name semantic:(MDLMaterialSemantic)semantic label:(T)value { if ((self = [self initWithName:name semantic:semantic])) self.property = value; return self; }
WITH(float, float, floatValue) WITH(float2, V2, float2Value) WITH(float3, V3, float3Value) WITH(float4, V4, float4Value) WITH(matrix4x4, M4, matrix4x4) WITH(URL, NSURL *, URLValue) WITH(string, NSString *, stringValue)
WITH(textureSampler, MDLTextureSampler *, textureSamplerValue) WITH(color, CGColorRef, color)
- (void)dealloc { CGColorRelease(_color); }
- (id)copyWithZone:(NSZone *)zone { MDLMaterialProperty *p = [[self.class alloc] initWithName:_name semantic:_semantic]; [p setProperties:self]; return p; }
// Documented: a value brings its type with it. Numbers share their place, so that a float3 can be read as a color as well.
- (void)setProperties:(MDLMaterialProperty *)o {
  if (!o || o == self) return;
  _stringValue = o->_stringValue, _URLValue = o->_URLValue, _textureSamplerValue = o->_textureSamplerValue, _v = o->_v, _matrix4x4 = o->_matrix4x4, _luminance = o->_luminance, _type = o->_type;
  CGColorRetain(o->_color), CGColorRelease(_color), _color = o->_color;
}
- (void)setStringValue:(NSString *)s { _stringValue = [s copy], _type = MDLMaterialPropertyTypeString; }
- (void)setURLValue:(NSURL *)u { _URLValue = [u copy], _type = MDLMaterialPropertyTypeURL; }
- (void)setTextureSamplerValue:(MDLTextureSampler *)s { _textureSamplerValue = s, _type = MDLMaterialPropertyTypeTexture; }
- (void)setColor:(CGColorRef)c { CGColorRetain(c), CGColorRelease(_color), _color = c, _v = ApxMDLColor(c), _type = MDLMaterialPropertyTypeColor; }
- (float)floatValue { return _v.x; }
- (V2)float2Value { return _v.xy; }
- (V3)float3Value { return _v.xyz; }
- (V4)float4Value { return _v; }
- (void)setFloatValue:(float)f { _v = (V4){f, f, f, 1}, _type = MDLMaterialPropertyTypeFloat; }
- (void)setFloat2Value:(V2)f { _v = (V4){f.x, f.y, 0, 1}, _type = MDLMaterialPropertyTypeFloat2; }
- (void)setFloat3Value:(V3)f { _v = simd_make_float4(f, 1), _type = MDLMaterialPropertyTypeFloat3; }
- (void)setFloat4Value:(V4)f { _v = f, _type = MDLMaterialPropertyTypeFloat4; }
- (void)setMatrix4x4:(M4)m { _matrix4x4 = m, _type = MDLMaterialPropertyTypeMatrix44; }
- (NSString *)description { return [NSString stringWithFormat:@"<MDLMaterialProperty: \"%@\" semantic=%lu type=%lu value=(%g %g %g %g) %@>", _name, (unsigned long)_semantic, (unsigned long)_type, _v.x, _v.y, _v.z, _v.w, _stringValue ?: _URLValue.lastPathComponent ?: @""]; }
@end

@implementation MDLMaterialPropertyConnection
@synthesize name = _name;
- (instancetype)initWithOutput:(MDLMaterialProperty *)output input:(MDLMaterialProperty *)input { if ((self = [super init])) _name = @"", _output = output, _input = input; return self; }
@end
@implementation MDLMaterialPropertyNode
@synthesize name = _name;
- (instancetype)initWithInputs:(NSArray<MDLMaterialProperty *> *)inputs outputs:(NSArray<MDLMaterialProperty *> *)outputs evaluationFunction:(void (^)(MDLMaterialPropertyNode *))function {
  if ((self = [super init])) _name = @"", _inputs = [inputs copy] ?: @[], _outputs = [outputs copy] ?: @[], _evaluationFunction = [function copy];
  return self;
}
@end
@implementation MDLMaterialPropertyGraph
// What nothing in the graph sets is an input of the whole, and what nothing reads is an output.
- (instancetype)initWithNodes:(NSArray<MDLMaterialPropertyNode *> *)nodes connections:(NSArray<MDLMaterialPropertyConnection *> *)connections {
  NSHashTable *in = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality], *out = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
  for (MDLMaterialPropertyConnection *c in connections) { if (c.input) [in addObject:c.input]; if (c.output) [out addObject:c.output]; }
  NSMutableArray *inputs = [NSMutableArray new], *outputs = [NSMutableArray new];
  for (MDLMaterialPropertyNode *n in nodes) {
    for (MDLMaterialProperty *p in n.inputs) if (![in containsObject:p]) [inputs addObject:p];
    for (MDLMaterialProperty *p in n.outputs) if (![out containsObject:p]) [outputs addObject:p];
  }
  if ((self = [super initWithInputs:inputs outputs:outputs evaluationFunction:^(MDLMaterialPropertyNode *g) { [(MDLMaterialPropertyGraph *)g evaluate]; }])) _nodes = [nodes copy] ?: @[], _connections = [connections copy] ?: @[];
  return self;
}
- (void)evaluate {  // each node after those it takes values from; a node in a circle comes when nothing else is left
  NSMutableArray<MDLMaterialPropertyNode *> *left = [_nodes mutableCopy];
  while (left.count) {
    NSUInteger next = 0;
    for (NSUInteger i = 0; i < left.count; i++) {
      BOOL waits = NO;
      for (MDLMaterialPropertyConnection *c in _connections) {
        if (!c.input || [left[i].inputs indexOfObjectIdenticalTo:c.input] == NSNotFound) continue;
        for (MDLMaterialPropertyNode *o in left) if (o != left[i] && c.output && [o.outputs indexOfObjectIdenticalTo:c.output] != NSNotFound) { waits = YES; break; }
        if (waits) break;
      }
      if (!waits) { next = i; break; }
    }
    MDLMaterialPropertyNode *n = left[next];
    [left removeObjectAtIndex:next];
    for (MDLMaterialPropertyConnection *c in _connections) if (c.input && c.output && [n.inputs indexOfObjectIdenticalTo:c.input] != NSNotFound) [c.input setProperties:c.output];
    if (n.evaluationFunction) n.evaluationFunction(n);
  }
}
@end

#define VALUE(n, s, kind, v) [[MDLMaterialProperty alloc] initWithName:@#n semantic:MDLMaterialSemantic##s kind:v]
@implementation MDLScatteringFunction
@synthesize name = _name;
- (instancetype)init {  // UNDOCUMENTED: a base color of middle gray, 0.18, and no specular color of a color's kind; the other values are documented
  if (!(self = [super init])) return nil;
  _name = @"";
  _baseColor = VALUE(baseColor, BaseColor, float3, ((V3){.18f, .18f, .18f})), _emission = VALUE(emission, Emission, float3, ((V3){.8f, .8f, .8f})), _specular = VALUE(specular, Specular, float3, ((V3){0, 0, 0}));
  _materialIndexOfRefraction = VALUE(materialIndexOfRefraction, MaterialIndexOfRefraction, float, 1), _interfaceIndexOfRefraction = VALUE(interfaceIndexOfRefraction, InterfaceIndexOfRefraction, float, 1);
  _normal = VALUE(normal, TangentSpaceNormal, float3, ((V3){0, 0, 0})), _ambientOcclusion = VALUE(ambientOcclusion, AmbientOcclusion, float, 0), _ambientOcclusionScale = VALUE(ambientOcclusionScale, AmbientOcclusionScale, float, 1);
  return self;
}
- (NSArray<MDLMaterialProperty *> *)_apxAll { return @[_baseColor, _emission, _specular, _materialIndexOfRefraction, _interfaceIndexOfRefraction, _normal, _ambientOcclusion, _ambientOcclusionScale]; }
@end
@implementation MDLPhysicallyPlausibleScatteringFunction
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _version = 1, _subsurface = VALUE(subsurface, Subsurface, float, 0), _metallic = VALUE(metallic, Metallic, float, 0), _specularAmount = VALUE(specularAmount, Specular, float, 0), _specularTint = VALUE(specularTint, SpecularTint, float, 0);
  _roughness = VALUE(roughness, Roughness, float, .9f), _anisotropic = VALUE(anisotropic, Anisotropic, float, 0), _anisotropicRotation = VALUE(anisotropicRotation, AnisotropicRotation, float, 0), _sheen = VALUE(sheen, Sheen, float, 0);
  _sheenTint = VALUE(sheenTint, SheenTint, float, 0), _clearcoat = VALUE(clearcoat, Clearcoat, float, 0), _clearcoatGloss = VALUE(clearcoatGloss, ClearcoatGloss, float, 0);
  return self;
}
- (NSArray<MDLMaterialProperty *> *)_apxAll { return [super._apxAll arrayByAddingObjectsFromArray:@[_subsurface, _metallic, _specularTint, _roughness, _anisotropic, _anisotropicRotation, _sheen, _sheenTint, _clearcoat, _clearcoatGloss]]; }
@end

@implementation MDLMaterial {
  NSMutableArray<MDLMaterialProperty *> *_all;
}
@synthesize name = _name;
- (instancetype)init { return [self initWithName:@"" scatteringFunction:[MDLScatteringFunction new]]; }
- (instancetype)initWithName:(NSString *)name scatteringFunction:(MDLScatteringFunction *)f {  // the properties of the function are the material's own
  if ((self = [super init])) _name = [name copy] ?: @"", _scatteringFunction = f ?: [MDLScatteringFunction new], _all = [_scatteringFunction._apxAll mutableCopy];
  return self;
}
// Documented: takes the place of one with the same name or meaning; what is made for an app (none and user defined) is only told apart by its name.
// A property of the scattering function takes the new value, so that both say the same.
- (void)setProperty:(MDLMaterialProperty *)p {
  if (!p || [_all indexOfObjectIdenticalTo:p] != NSNotFound) return;
  NSUInteger at = NSNotFound;
  for (NSUInteger i = _all.count; i-- > 0;) {
    if (![_all[i].name isEqual:p.name] && (p.semantic >= MDLMaterialSemanticNone || _all[i].semantic != p.semantic)) continue;
    if (at != NSNotFound) [_all removeObjectAtIndex:at];
    at = i;
  }
  if (at == NSNotFound) { [_all addObject:p]; return; }
  if ([_scatteringFunction._apxAll indexOfObjectIdenticalTo:_all[at]] != NSNotFound) [_all[at] setProperties:p];
  _all[at] = p;
}
- (void)removeProperty:(MDLMaterialProperty *)p { if (p) [_all removeObjectIdenticalTo:p]; }
- (void)removeAllProperties { [_all removeAllObjects]; }
- (MDLMaterialProperty *)propertyNamed:(NSString *)name {
  MDLMaterial *m = self;
  for (int i = 0; m && i < 32; i++, m = m.baseMaterial) for (MDLMaterialProperty *p in m->_all) if ([p.name isEqual:name]) return p;
  return nil;
}
- (MDLMaterialProperty *)propertyWithSemantic:(MDLMaterialSemantic)s { return [self propertiesWithSemantic:s].firstObject; }
- (NSArray<MDLMaterialProperty *> *)propertiesWithSemantic:(MDLMaterialSemantic)s {
  MDLMaterial *m = self;
  NSMutableArray *a = [NSMutableArray new];
  for (int i = 0; m && i < 32 && !a.count; i++, m = m.baseMaterial) for (MDLMaterialProperty *p in m->_all) if (p.semantic == s) [a addObject:p];
  return a;
}
- (MDLMaterialProperty *)objectAtIndexedSubscript:(NSUInteger)i { return i < _all.count ? _all[i] : nil; }
- (MDLMaterialProperty *)objectForKeyedSubscript:(NSString *)name { return [self propertyNamed:name]; }
- (NSUInteger)count { return _all.count; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained[])buffer count:(NSUInteger)n { return [_all countByEnumeratingWithState:state objects:buffer count:n]; }
- (void)resolveTexturesWithResolver:(id<MDLAssetResolver>)resolver {
  for (MDLMaterialProperty *p in [_all copy]) if (p.type == MDLMaterialPropertyTypeString && p.stringValue.length && [resolver canResolveAssetNamed:p.stringValue]) { NSURL *u = [resolver resolveAssetNamed:p.stringValue]; if (u) p.URLValue = u; }
}
- (void)loadTexturesUsingResolver:(id<MDLAssetResolver>)resolver {
  [self resolveTexturesWithResolver:resolver];
  for (MDLMaterialProperty *p in [_all copy]) {
    if (p.type != MDLMaterialPropertyTypeURL || !p.URLValue.isFileURL || ![NSFileManager.defaultManager isReadableFileAtPath:p.URLValue.path]) continue;
    MDLTextureSampler *s = [MDLTextureSampler new];
    s.texture = [[MDLURLTexture alloc] initWithURL:p.URLValue name:p.URLValue.lastPathComponent], s.hardwareFilter = [MDLTextureFilter new];
    p.textureSamplerValue = s;
  }
}
- (NSString *)description { return [NSString stringWithFormat:@"<MDLMaterial: %p; name = \"%@\"; %@>", self, _name, _all]; }
@end
