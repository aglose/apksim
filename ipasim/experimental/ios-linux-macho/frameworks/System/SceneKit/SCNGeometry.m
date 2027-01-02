// Geometry: the arrays an app gives, the shapes with their sizes, and the triangles that are drawn of either.
#import "SceneKit_Private.h"
#import <CoreText/CoreText.h>

@interface SCNGeometrySource () {
 @public
  id<MTLBuffer> _buffer;
  NSData *_data;
}
- (BOOL)_apxRead:(NSInteger)i into:(float[4])v;  // what is missing stays
@end
@implementation SCNGeometrySource
+ (instancetype)geometrySourceWithData:(NSData *)data semantic:(SCNGeometrySourceSemantic)semantic vectorCount:(NSInteger)count floatComponents:(BOOL)floats componentsPerVector:(NSInteger)components
                     bytesPerComponent:(NSInteger)bytes dataOffset:(NSInteger)offset dataStride:(NSInteger)stride {
  SCNGeometrySource *s = [self new];
  s->_data = [data copy] ?: [NSData data], s->_semantic = [semantic copy], s->_vectorCount = MAX(0, count), s->_floatComponents = floats, s->_componentsPerVector = MAX(1, MIN(16, components));
  s->_bytesPerComponent = MAX(1, MIN(8, bytes)), s->_dataOffset = MAX(0, offset), s->_dataStride = stride > 0 ? stride : s->_componentsPerVector * s->_bytesPerComponent;
  return s;
}
+ (instancetype)geometrySourceWithVertices:(const SCNVector3 *)v count:(NSInteger)n { return [self _apxVectors:v count:n semantic:SCNGeometrySourceSemanticVertex]; }
+ (instancetype)geometrySourceWithNormals:(const SCNVector3 *)v count:(NSInteger)n { return [self _apxVectors:v count:n semantic:SCNGeometrySourceSemanticNormal]; }
+ (instancetype)_apxVectors:(const SCNVector3 *)v count:(NSInteger)n semantic:(NSString *)semantic {
  return [self geometrySourceWithData:[NSData dataWithBytes:v length:MAX(0, n) * sizeof *v] semantic:semantic vectorCount:n floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:0 dataStride:12];
}
+ (instancetype)geometrySourceWithTextureCoordinates:(const CGPoint *)p count:(NSInteger)n {
  NSMutableData *d = [NSMutableData dataWithLength:MAX(0, n) * 8];
  for (NSInteger i = 0; i < n; i++) ((float *)d.mutableBytes)[2 * i] = p[i].x, ((float *)d.mutableBytes)[2 * i + 1] = p[i].y;
  return [self geometrySourceWithData:d semantic:SCNGeometrySourceSemanticTexcoord vectorCount:n floatComponents:YES componentsPerVector:2 bytesPerComponent:4 dataOffset:0 dataStride:8];
}
+ (instancetype)geometrySourceWithBuffer:(id<MTLBuffer>)buffer vertexFormat:(MTLVertexFormat)format semantic:(SCNGeometrySourceSemantic)semantic vertexCount:(NSInteger)count dataOffset:(NSInteger)offset dataStride:(NSInteger)stride {
  int n = 0, bytes = 4;
  BOOL floats = YES;
  if (format >= MTLVertexFormatFloat && format <= MTLVertexFormatFloat4) n = (int)(format - MTLVertexFormatFloat) + 1;
  else if (format >= MTLVertexFormatHalf2 && format <= MTLVertexFormatHalf4) n = (int)(format - MTLVertexFormatHalf2) + 2, bytes = 2;
  else if (format >= MTLVertexFormatUChar2 && format <= MTLVertexFormatUChar4) n = (int)(format - MTLVertexFormatUChar2) + 2, bytes = 1, floats = NO;
  else if (format >= MTLVertexFormatUShort2 && format <= MTLVertexFormatUShort4) n = (int)(format - MTLVertexFormatUShort2) + 2, bytes = 2, floats = NO;
  if (!n) apx_gap("SceneKit: a geometry source of this vertex format is empty");
  SCNGeometrySource *s = [self geometrySourceWithData:nil semantic:semantic vectorCount:n ? count : 0 floatComponents:floats componentsPerVector:MAX(1, n) bytesPerComponent:bytes dataOffset:offset dataStride:stride];
  s->_buffer = buffer;
  return s;
}
- (NSData *)data { return _buffer ? [NSData dataWithBytes:_buffer.contents length:_buffer.length] : _data; }
- (BOOL)_apxRead:(NSInteger)i into:(float[4])v {
  const uint8_t *all = _buffer ? _buffer.contents : _data.bytes;
  NSUInteger length = _buffer ? _buffer.length : _data.length, at = _dataOffset + (NSUInteger)i * _dataStride, n = MIN(4, _componentsPerVector);
  if (i < 0 || i >= _vectorCount || !all || at > length || n * _bytesPerComponent > length - at) return NO;
  for (NSUInteger k = 0; k < n; k++) {
    const uint8_t *p = all + at + k * _bytesPerComponent;
    if (_floatComponents) {
      if (_bytesPerComponent == 4) memcpy(v + k, p, 4);
      else if (_bytesPerComponent == 8) { double d; memcpy(&d, p, 8), v[k] = d; }
      else if (_bytesPerComponent == 2) { __fp16 h; memcpy(&h, p, 2), v[k] = h; }
      if (!isfinite(v[k])) v[k] = 0;
    } else if (_bytesPerComponent == 1) v[k] = *p;
    else if (_bytesPerComponent == 2) { uint16_t u; memcpy(&u, p, 2), v[k] = u; }
    else if (_bytesPerComponent == 4) { uint32_t u; memcpy(&u, p, 4), v[k] = u; }
  }
  return YES;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:self.data forKey:@"data"], [c encodeObject:_semantic forKey:@"semantic"], [c encodeInteger:_vectorCount forKey:@"count"], [c encodeBool:_floatComponents forKey:@"floats"];
  [c encodeInteger:_componentsPerVector forKey:@"components"], [c encodeInteger:_bytesPerComponent forKey:@"bytes"], [c encodeInteger:_dataOffset forKey:@"offset"], [c encodeInteger:_dataStride forKey:@"stride"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [SCNGeometrySource geometrySourceWithData:[c decodeObjectOfClass:NSData.class forKey:@"data"] semantic:[c decodeObjectOfClass:NSString.class forKey:@"semantic"] vectorCount:[c decodeIntegerForKey:@"count"]
    floatComponents:[c decodeBoolForKey:@"floats"] componentsPerVector:[c decodeIntegerForKey:@"components"] bytesPerComponent:[c decodeIntegerForKey:@"bytes"] dataOffset:[c decodeIntegerForKey:@"offset"] dataStride:[c decodeIntegerForKey:@"stride"]];
}
@end

@interface SCNGeometryElement () {
 @public
  id<MTLBuffer> _buffer;
  NSData *_data;
}
@end
@implementation SCNGeometryElement
+ (instancetype)geometryElementWithData:(NSData *)data primitiveType:(SCNGeometryPrimitiveType)type primitiveCount:(NSInteger)count bytesPerIndex:(NSInteger)bytes {
  return [self geometryElementWithData:data primitiveType:type primitiveCount:count indicesChannelCount:1 interleavedIndicesChannels:YES bytesPerIndex:bytes];
}
+ (instancetype)geometryElementWithData:(NSData *)data primitiveType:(SCNGeometryPrimitiveType)type primitiveCount:(NSInteger)count indicesChannelCount:(NSInteger)channels interleavedIndicesChannels:(BOOL)interleaved bytesPerIndex:(NSInteger)bytes {
  SCNGeometryElement *e = [self new];
  e->_data = [data copy], e->_primitiveType = type, e->_primitiveCount = MAX(0, MIN(count, 10000000)), e->_bytesPerIndex = bytes, e->_indicesChannelCount = MAX(1, MIN(16, channels)), e->_interleavedIndicesChannels = interleaved;
  return e;
}
+ (instancetype)geometryElementWithBuffer:(id<MTLBuffer>)buffer primitiveType:(SCNGeometryPrimitiveType)type primitiveCount:(NSInteger)count bytesPerIndex:(NSInteger)bytes {
  return [self geometryElementWithBuffer:buffer primitiveType:type primitiveCount:count indicesChannelCount:1 interleavedIndicesChannels:YES bytesPerIndex:bytes];
}
+ (instancetype)geometryElementWithBuffer:(id<MTLBuffer>)buffer primitiveType:(SCNGeometryPrimitiveType)type primitiveCount:(NSInteger)count indicesChannelCount:(NSInteger)channels interleavedIndicesChannels:(BOOL)interleaved bytesPerIndex:(NSInteger)bytes {
  SCNGeometryElement *e = [self geometryElementWithData:nil primitiveType:type primitiveCount:count indicesChannelCount:channels interleavedIndicesChannels:interleaved bytesPerIndex:bytes];
  e->_buffer = buffer;
  return e;
}
- (instancetype)init {
  if ((self = [super init])) _primitiveRange = NSMakeRange(NSNotFound, 0), _pointSize = _minimumPointScreenSpaceRadius = _maximumPointScreenSpaceRadius = 1, _indicesChannelCount = 1;
  return self;
}
- (NSData *)data { return _buffer ? [NSData dataWithBytes:_buffer.contents length:_buffer.length] : _data ?: [NSData data]; }
APX_SHOWN(NSRange, primitiveRange, setPrimitiveRange)
APX_SHOWN(CGFloat, pointSize, setPointSize)
APX_SHOWN(CGFloat, minimumPointScreenSpaceRadius, setMinimumPointScreenSpaceRadius)
APX_SHOWN(CGFloat, maximumPointScreenSpaceRadius, setMaximumPointScreenSpaceRadius)
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  if (_data || _buffer) [c encodeObject:self.data forKey:@"data"];
  [c encodeInteger:_primitiveType forKey:@"type"], [c encodeInteger:_primitiveCount forKey:@"count"], [c encodeInteger:_bytesPerIndex forKey:@"bytes"], [c encodeInteger:_indicesChannelCount forKey:@"channels"];
  if (_primitiveRange.location != NSNotFound) [c encodeInteger:_primitiveRange.location forKey:@"from"], [c encodeInteger:_primitiveRange.length forKey:@"length"];
  [c encodeBool:_interleavedIndicesChannels forKey:@"interleaved"], [c encodeDouble:_pointSize forKey:@"size"], [c encodeDouble:_minimumPointScreenSpaceRadius forKey:@"least"], [c encodeDouble:_maximumPointScreenSpaceRadius forKey:@"most"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  SCNGeometryElement *e = [SCNGeometryElement geometryElementWithData:[c decodeObjectOfClass:NSData.class forKey:@"data"] primitiveType:[c decodeIntegerForKey:@"type"] primitiveCount:[c decodeIntegerForKey:@"count"]
    indicesChannelCount:[c decodeIntegerForKey:@"channels"] interleavedIndicesChannels:[c decodeBoolForKey:@"interleaved"] bytesPerIndex:[c decodeIntegerForKey:@"bytes"]];
  e->_pointSize = [c decodeDoubleForKey:@"size"], e->_minimumPointScreenSpaceRadius = [c decodeDoubleForKey:@"least"], e->_maximumPointScreenSpaceRadius = [c decodeDoubleForKey:@"most"];
  if ([c containsValueForKey:@"from"]) e->_primitiveRange = NSMakeRange([c decodeIntegerForKey:@"from"], [c decodeIntegerForKey:@"length"]);
  return e;
}
@end

// ---- Triangles of sources and elements ----
typedef struct {
  const uint8_t *p;
  NSUInteger count, head, each;  // head: how many side counts of polygons come first; each: how many corners each channel has
  NSInteger bytes;
  int channels;
  BOOL interleaved;
} Indexes;
static Indexes indexesOf(SCNGeometryElement *e, NSData *data) {  // of a width that cannot be, none: every corner then names no vertex
  NSInteger bytes = e.bytesPerIndex;
  Indexes x = {.p = data.length ? data.bytes : NULL, .bytes = bytes, .channels = (int)e.indicesChannelCount, .interleaved = e.interleavedIndicesChannels};
  if (x.p && (bytes == 1 || bytes == 2 || bytes == 4 || bytes == 8)) x.count = data.length / bytes;
  if (e.primitiveType == SCNGeometryPrimitiveTypePolygon) x.head = e.primitiveCount;
  x.each = x.count > x.head ? (x.count - x.head) / x.channels : 0;
  return x;
}
static uint32_t indexAt(const Indexes *x, NSUInteger i) {  // without data the vertices come in their order
  if (!x->p) return i < UINT32_MAX ? (uint32_t)i : UINT32_MAX;
  if (i >= x->count) return UINT32_MAX;
  if (x->bytes == 1) return x->p[i];
  if (x->bytes == 2) { uint16_t v; memcpy(&v, x->p + 2 * i, 2); return v; }
  if (x->bytes == 8) { uint64_t v; memcpy(&v, x->p + 8 * i, 8); return v < UINT32_MAX ? (uint32_t)v : UINT32_MAX; }
  uint32_t v;
  memcpy(&v, x->p + 4 * i, 4);
  return v;
}
static uint32_t cornerAt(const Indexes *x, NSUInteger corner, int channel) {
  if (!x->p) return indexAt(x, corner);
  if (corner >= x->each) return UINT32_MAX;
  return indexAt(x, x->head + (x->interleaved ? corner * x->channels + channel : channel * x->each + corner));
}
// The corners of an element's triangles, lines or points, as places in the list that each channel has. `faces`: the primitive of each triangle.
static uint32_t *corners(SCNGeometryElement *e, const Indexes *x, uint32_t *count, uint8_t *kind, uint32_t **faces) {
  NSUInteger n = e.primitiveCount, from = 0;
  SCNGeometryPrimitiveType type = e.primitiveType;
  if (e.primitiveRange.location != NSNotFound) from = MIN(n, e.primitiveRange.location), n = MIN(n, from + MIN(n, e.primitiveRange.length));
  *kind = type == SCNGeometryPrimitiveTypePoint ? APX_POINTS : type == SCNGeometryPrimitiveTypeLine ? APX_LINES : APX_TRIANGLES;
  *count = 0, *faces = NULL;
  if (type == SCNGeometryPrimitiveTypePolygon) {  // UNDOCUMENTED: first how many corners each has, then the corners
    NSUInteger at = 0, most = x->each * 3;
    uint32_t *out = x->p && most ? malloc(most * sizeof *out) : NULL, *face = out ? malloc(most / 3 * sizeof *face) : NULL, made = 0;
    if (!face) { free(out); return NULL; }
    for (NSUInteger i = 0; i < n; i++) {
      uint32_t sides = indexAt(x, i);
      if (sides > x->each - at) break;
      if (i >= from)
        for (uint32_t k = 1; k + 1 < sides; k++) out[made] = (uint32_t)at, out[made + 1] = (uint32_t)(at + k), out[made + 2] = (uint32_t)(at + k + 1), face[made / 3] = (uint32_t)i, made += 3;
      at += sides;
    }
    *count = made, *faces = face;
    return out;
  }
  if (x->p) n = MIN(n, x->each);  // each needs one index at least
  int step = type == SCNGeometryPrimitiveTypeLine ? 2 : type == SCNGeometryPrimitiveTypePoint ? 1 : 3;
  if (n <= from || n - from > 20000000) return NULL;
  uint32_t *out = malloc((n - from) * step * sizeof *out), made = 0;
  for (NSUInteger i = from; out && i < n; i++) {
    if (type == SCNGeometryPrimitiveTypeTriangleStrip) out[made++] = (uint32_t)i, out[made++] = (uint32_t)(i + 1 + (i & 1)), out[made++] = (uint32_t)(i + 2 - (i & 1));
    else for (int k = 0; k < step; k++) out[made++] = (uint32_t)(i * step + k);
  }
  *count = out ? made : 0;
  return out;
}
static SCNGeometrySource *first(NSArray<SCNGeometrySource *> *all, NSString *semantic, int skip) {
  for (SCNGeometrySource *s in all) if ([s.semantic isEqual:semantic] && skip-- == 0) return s;
  return nil;
}
static ApxSCNMesh *meshOf(NSArray<SCNGeometrySource *> *sources, NSArray<SCNGeometryElement *> *elements, NSArray<NSNumber *> *channels) {
  SCNGeometrySource *given[5] = {first(sources, SCNGeometrySourceSemanticVertex, 0), first(sources, SCNGeometrySourceSemanticNormal, 0), first(sources, SCNGeometrySourceSemanticColor, 0),
                             first(sources, SCNGeometrySourceSemanticTexcoord, 0), first(sources, SCNGeometrySourceSemanticTexcoord, 1)};
  SCNGeometrySource *__strong *s = given;  // used below in a block that ends before this does
  if (!s[0] || s[0].vectorCount > 20000000) return nil;
  int channel[5] = {0};
  BOOL split = NO;  // each source has indexes of its own: every corner becomes a point
  for (int i = 0; i < 5; i++) {
    NSUInteger at = s[i] ? [sources indexOfObjectIdenticalTo:s[i]] : NSNotFound;
    channel[i] = at < channels.count ? MAX(0, channels[at].intValue) : 0;
  }
  for (SCNGeometryElement *e in elements) split |= e.indicesChannelCount > 1;
  ApxSCNMesh *mesh = [ApxSCNMesh new];
  ApxMesh *m = &mesh->m;
  m->part = calloc(elements.count + 1, sizeof *m->part), m->face = calloc(elements.count + 1, sizeof *m->face);
  if (!m->part || !m->face) return nil;
  NSUInteger points = split ? 0 : s[0].vectorCount;
  for (SCNGeometryElement *e in elements) {
    __attribute__((objc_precise_lifetime)) NSData *data = e.data;
    Indexes x = indexesOf(e, data);
    ApxPart *p = m->part + m->parts;
    p->index = corners(e, &x, &p->count, &p->kind, m->face + m->parts);
    p->size = e.pointSize, p->least = e.minimumPointScreenSpaceRadius, p->most = e.maximumPointScreenSpaceRadius, m->parts++;
    if (split) points += p->count;
    else for (uint32_t i = 0; i < p->count; i++) p->index[i] = cornerAt(&x, p->index[i], 0);  // the renderer skips those that name no vertex
  }
  if (points > 20000000) return nil;
  m->count = (uint32_t)points;
  size_t room = MAX(1, points);
  m->position = calloc(room, sizeof *m->position), m->normal = s[1] ? calloc(room, sizeof *m->normal) : NULL, m->color = s[2] ? calloc(room, sizeof *m->color) : NULL;
  for (int i = 0; i < 2; i++) m->uv[i] = s[3 + i] ? calloc(room, sizeof *m->uv[i]) : NULL;
  if (!m->position || (s[1] && !m->normal) || (s[2] && !m->color) || (s[3] && !m->uv[0]) || (s[4] && !m->uv[1])) return m->count = 0, nil;
  float scale = s[2] && !s[2].floatComponents ? s[2].bytesPerComponent == 1 ? 1 / 255.f : s[2].bytesPerComponent == 2 ? 1 / 65535.f : 1 : 1;
  void (^take)(uint32_t, const uint32_t *) = ^(uint32_t to, const uint32_t *from) {
    float v[4] = {0, 0, 0, 1};
    [s[0] _apxRead:from[0] into:v], m->position[to] = (V3){v[0], v[1], v[2]};
    if (s[1]) memset(v, 0, sizeof v), [s[1] _apxRead:from[1] into:v], m->normal[to] = apx_unit((V3){v[0], v[1], v[2]}, (V3){0, 0, 1});
    if (s[2]) {
      v[0] = v[1] = v[2] = v[3] = 1 / scale;
      [s[2] _apxRead:from[2] into:v], m->color[to] = (V4){v[0], v[1], v[2], v[3]} * scale;  // UNDOCUMENTED: taken as linear
    }
    for (int i = 0; i < 2; i++) if (s[3 + i]) v[0] = v[1] = 0, [s[3 + i] _apxRead:from[3 + i] into:v], m->uv[i][to] = (V2){v[0], v[1]};
  };
  if (!split)
    for (uint32_t i = 0; i < m->count; i++) take(i, (uint32_t[5]){i, i, i, i, i});
  else {
    uint32_t to = 0;
    for (NSUInteger k = 0; k < elements.count; k++) {
      SCNGeometryElement *e = elements[k];
      __attribute__((objc_precise_lifetime)) NSData *data = e.data;
      Indexes x = indexesOf(e, data);
      for (uint32_t i = 0; i < m->part[k].count; i++) {
        uint32_t corner = m->part[k].index[i], from[5];
        for (int c = 0; c < 5; c++) from[c] = cornerAt(&x, corner, MIN(channel[c], x.channels - 1));
        take(to, from), m->part[k].index[i] = from[0] < s[0].vectorCount ? to : UINT32_MAX, to++;
      }
    }
  }
  [mesh measure];
  return mesh;
}

// ---- Geometry ----
@implementation SCNGeometry {
  NSMutableDictionary *_apxValues;
  NSMutableArray<SCNMaterial *> *_apxMaterials;
  NSArray<NSNumber *> *_apxChannels;
  ApxBox _apxGiven;
  BOOL _apxHasGiven, _apxLive;
  NSArray<NSArray *> *_apxTold;
  ApxSCNMesh *_apxToldOf, *_apxFine, *_apxFineOf;  // the last two: with more triangles, and of which mesh
  NSString *_apxFineKey;
}
APX_ANIMATABLE
@synthesize program = _program, shaderModifiers = _shaderModifiers, minimumLanguageVersion = _minimumLanguageVersion;
+ (instancetype)geometry { return [self new]; }
+ (instancetype)geometryWithSources:(NSArray<SCNGeometrySource *> *)sources elements:(NSArray<SCNGeometryElement *> *)elements { return [self geometryWithSources:sources elements:elements sourceChannels:nil]; }
+ (instancetype)geometryWithSources:(NSArray<SCNGeometrySource *> *)sources elements:(NSArray<SCNGeometryElement *> *)elements sourceChannels:(NSArray<NSNumber *> *)channels {
  SCNGeometry *g = [self new];
  g->_apxSources = [sources copy], g->_apxElements = [elements copy] ?: @[], g->_apxChannels = [channels copy];
  for (SCNGeometrySource *s in sources) g->_apxLive |= s->_buffer != nil;
  for (SCNGeometryElement *e in elements) g->_apxLive |= e->_buffer != nil;
  return g;
}
- (NSArray<NSNumber *> *)geometrySourceChannels { return _apxChannels; }
- (NSMutableArray<SCNMaterial *> *)_apxOwn {  // UNDOCUMENTED: a new geometry has one material
  if (!_apxMaterials) _apxMaterials = [NSMutableArray arrayWithObject:[SCNMaterial material]];
  return _apxMaterials;
}
- (NSArray<SCNMaterial *> *)materials { return [self._apxOwn copy]; }
- (void)setMaterials:(NSArray<SCNMaterial *> *)v { _apxMaterials = [v mutableCopy] ?: [NSMutableArray new], ApxSCNChanged(); }
- (SCNMaterial *)firstMaterial { return self._apxOwn.firstObject; }
- (void)setFirstMaterial:(SCNMaterial *)m {
  if (!m) { if (self._apxOwn.count) [_apxMaterials removeObjectAtIndex:0]; }
  else if (self._apxOwn.count) _apxMaterials[0] = m;
  else [_apxMaterials addObject:m];
  ApxSCNChanged();
}
- (SCNMaterial *)materialWithName:(NSString *)name {
  for (SCNMaterial *m in self._apxOwn) if ([m.name isEqualToString:name]) return m;
  return nil;
}
- (void)insertMaterial:(SCNMaterial *)m atIndex:(NSUInteger)i { [self._apxOwn insertObject:m atIndex:i], ApxSCNChanged(); }
- (void)removeMaterialAtIndex:(NSUInteger)i { [self._apxOwn removeObjectAtIndex:i], ApxSCNChanged(); }
- (void)replaceMaterialAtIndex:(NSUInteger)i withMaterial:(SCNMaterial *)m { [self._apxOwn replaceObjectAtIndex:i withObject:m], ApxSCNChanged(); }

- (ApxSCNMesh *)_apxBuild { return _apxSources ? meshOf(_apxSources, _apxElements, _apxChannels) : nil; }
- (void)_apxRebuild {
  @synchronized(self) { _apxMesh = nil; }
}
- (ApxSCNMesh *)_apxMade {
  @synchronized(self) {
    if (!_apxMesh || _apxLive) _apxMesh = [self _apxBuild] ?: [ApxSCNMesh new];
    return _apxMesh;
  }
}
- (ApxBox)_apxBox {
  if (_apxHasGiven) return _apxGiven;
  ApxSCNMesh *m = self._apxMade;
  return m->m.count ? m->m.box : ApxNoBox;
}
- (BOOL)getBoundingBoxMin:(SCNVector3 *)min max:(SCNVector3 *)max {
  ApxBox b = self._apxBox;
  BOOL some = apx_has_box(b);
  if (min) *min = some ? V3To(b.low) : SCNVector3Zero;
  if (max) *max = some ? V3To(b.high) : SCNVector3Zero;
  return some;
}
- (void)setBoundingBoxMin:(SCNVector3 *)min max:(SCNVector3 *)max {
  _apxHasGiven = min && max;
  if (_apxHasGiven) _apxGiven = (ApxBox){V3From(*min), V3From(*max)};
}
- (BOOL)getBoundingSphereCenter:(SCNVector3 *)center radius:(CGFloat *)radius {  // around the middle of the box, as far as the points reach
  ApxBox b = self._apxBox;
  BOOL some = apx_has_box(b);
  V3 c = some ? (b.low + b.high) / 2 : (V3){0, 0, 0};
  float r = 0;
  if (some && _apxHasGiven) r = simd_length(b.high - c);
  else if (some) {
    ApxSCNMesh *m = self._apxMade;
    for (uint32_t i = 0; i < m->m.count; i++) r = MAX(r, simd_length_squared(m->m.position[i] - c));
    r = sqrtf(r);
  }
  if (center) *center = V3To(c);
  if (radius) *radius = r;
  return some;
}

// The shapes tell what they are made of in the same way as an app does.
- (void)_apxTell {
  if (_apxSources || _apxElements) return;
  ApxSCNMesh *mesh = self._apxMade;
  ApxMesh *m = &mesh->m;
  NSMutableArray *s = [NSMutableArray new], *e = [NSMutableArray new];
  if (m->count) {
    NSMutableData *p = [NSMutableData dataWithLength:m->count * 12], *n = [NSMutableData dataWithLength:m->count * 12];
    for (uint32_t i = 0; i < m->count; i++) ((SCNVector3 *)p.mutableBytes)[i] = V3To(m->position[i]), ((SCNVector3 *)n.mutableBytes)[i] = V3To(m->normal[i]);
    [s addObject:[SCNGeometrySource geometrySourceWithVertices:p.bytes count:m->count]], [s addObject:[SCNGeometrySource geometrySourceWithNormals:n.bytes count:m->count]];
    [s addObject:[SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:m->uv[0] length:m->count * 8] semantic:SCNGeometrySourceSemanticTexcoord vectorCount:m->count floatComponents:YES
                  componentsPerVector:2 bytesPerComponent:4 dataOffset:0 dataStride:8]];
  }
  for (int i = 0; i < m->parts; i++)
    [e addObject:[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:m->part[i].index length:m->part[i].count * 4] primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:m->part[i].count / 3 bytesPerIndex:4]];
  _apxTold = @[s, e], _apxToldOf = mesh;
}
- (NSArray *)_apxParts:(int)which {
  if (_apxSources) return which ? (NSArray *)_apxElements : _apxSources;
  if (!_apxTold || _apxToldOf != self._apxMade) [self _apxTell];
  return _apxTold[which] ?: @[];
}
- (NSArray<SCNGeometrySource *> *)geometrySources { return [self _apxParts:0]; }
- (NSArray<SCNGeometryElement *> *)geometryElements { return [self _apxParts:1]; }
- (NSInteger)geometryElementCount { return _apxSources ? _apxElements.count : self._apxMade->m.parts; }
- (SCNGeometryElement *)geometryElementAtIndex:(NSInteger)i { return self.geometryElements[i]; }
- (NSArray<SCNGeometrySource *> *)geometrySourcesForSemantic:(SCNGeometrySourceSemantic)semantic {
  return [self.geometrySources filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(SCNGeometrySource *s, NSDictionary *d) { return [s.semantic isEqual:semantic]; }]];
}
APX_SHOWN(NSArray<SCNLevelOfDetail *> *, levelsOfDetail, setLevelsOfDetail)
APX_SHOWN(NSUInteger, subdivisionLevel, setSubdivisionLevel) APX_SHOWN(SCNGeometryTessellator *, tessellator, setTessellator)
APX_SHOWN(SCNGeometryElement *, edgeCreasesElement, setEdgeCreasesElement) APX_SHOWN(SCNGeometrySource *, edgeCreasesSource, setEdgeCreasesSource)
- (BOOL)_apxFines {
  if (_subdivisionLevel || _tessellator) return YES;
  for (SCNMaterial *m in _apxMaterials) if (m.displacement->_apxSet && m.displacement.contents) return YES;
  return NO;
}
- (int)_apxPiecesOf:(const ApxMesh *)m pixels:(double)unit {  // UNDOCUMENTED: all triangles are cut alike, so that no gap opens between them
  SCNGeometryTessellator *t = _tessellator;
  double n = MAX(t.edgeTessellationFactor, t.insideTessellationFactor) * t.tessellationFactorScale;
  if (t.adaptive && t.maximumEdgeLength > 0) {
    float longest = 0;
    for (int k = 0; k < m->parts; k++)
      for (uint32_t i = 0; m->part[k].kind == APX_TRIANGLES && i + 2 < m->part[k].count; i += 3) {
        const uint32_t *v = m->part[k].index + i;
        if (v[0] >= m->count || v[1] >= m->count || v[2] >= m->count) continue;
        for (int e = 0; e < 3; e++) longest = fmaxf(longest, simd_length(m->position[v[e]] - m->position[v[(e + 1) % 3]]));
      }
    n = longest * (t.screenSpace ? unit : 1) / t.maximumEdgeLength * t.tessellationFactorScale;
    n = exp2(ceil(log2(MAX(1, n))));  // in few steps, as it is made anew for each
  } else if (t.tessellationPartitionMode == MTLTessellationPartitionModePow2) n = exp2(ceil(log2(MAX(1, n))));
  return (int)MIN(64, MAX(1, ceil(n - 1e-6)));
}
- (NSData *)_apxCreasesOf:(ApxSCNMesh *)mesh {
  SCNGeometryElement *e = _edgeCreasesElement;
  SCNGeometrySource *points = first(_apxSources, SCNGeometrySourceSemanticVertex, 0);
  if (!e || e.primitiveType != SCNGeometryPrimitiveTypeLine || !points) return nil;
  __attribute__((objc_precise_lifetime)) NSData *data = e.data;
  Indexes x = indexesOf(e, data);
  NSMutableData *out = [NSMutableData new];
  NSMutableDictionary<NSData *, NSNumber *> *where = nil;
  if (mesh->m.count != points.vectorCount) {  // its points are not those of the source
    where = [NSMutableDictionary new];
    for (uint32_t i = mesh->m.count; i-- > 0;) where[[NSData dataWithBytes:&mesh->m.position[i] length:12]] = @(i);
  }
  for (NSUInteger i = 0; i < (NSUInteger)e.primitiveCount && 2 * i + 1 < x.each; i++) {
    float v[4] = {10, 0, 0, 0}, p[4] = {0};
    if (_edgeCreasesSource) v[0] = 0, [_edgeCreasesSource _apxRead:i into:v];
    uint32_t ends[2] = {cornerAt(&x, (uint32_t)(2 * i), 0), cornerAt(&x, (uint32_t)(2 * i + 1), 0)};
    for (int k = 0; k < 2 && where; k++) {
      memset(p, 0, sizeof p);
      NSNumber *to = [points _apxRead:ends[k] into:p] ? where[[NSData dataWithBytes:p length:12]] : nil;
      ends[k] = to ? to.unsignedIntValue : UINT32_MAX;
    }
    ApxCrease c = {ends[0], ends[1], v[0]};
    if (c.a != UINT32_MAX && c.b != UINT32_MAX && v[0] > 0) [out appendBytes:&c length:sizeof c];
  }
  return out;
}
- (ApxSCNMesh *)_apxFine:(ApxSCNMesh *)mesh pixels:(double)unit keep:(NSMutableArray *)keep {
  if (!self._apxFines || !mesh->m.count) return mesh;
  NSArray<SCNMaterial *> *materials = self.materials;
  int pieces = _tessellator ? [self _apxPiecesOf:&mesh->m pixels:unit] : 1, levels = (int)MIN(6, _subdivisionLevel);
  NSMutableString *key = [NSMutableString stringWithFormat:@"%d %d %d %p %p", levels, pieces, (int)_tessellator.smoothingMode, _edgeCreasesElement, _edgeCreasesSource];
  ApxMap maps[16], *map = maps;
  const ApxMap *of[16] = {0};
  BOOL moved = NO;
  NSUInteger used = MIN(16, materials.count);
  for (NSUInteger i = 0; i < used; i++) {
    SCNMaterialProperty *d = materials[i].displacement;
    if (!d->_apxSet || !d.contents) continue;
    map[i] = [d _apxMapRaw:YES keep:keep], of[i] = map + i, moved = YES;
    [key appendFormat:@" %d %p %@", (int)i, map[i].image, [[NSData dataWithBytes:&map[i].color length:sizeof map[i] - offsetof(ApxMap, color)] base64EncodedStringWithOptions:0]];
  }
  @synchronized(self) { if (_apxFineOf == mesh && [_apxFineKey isEqual:key]) return _apxFine; }
  ApxSCNMesh *made = mesh;
  if (levels) {
    NSData *creases = [self _apxCreasesOf:mesh], *corners = nil;
    SCNGeometrySource *sharp = first(_apxSources, SCNGeometrySourceSemanticVertexCrease, 0);
    if (sharp && sharp.vectorCount == mesh->m.count) {
      NSMutableData *d = [NSMutableData dataWithLength:mesh->m.count * 4];
      for (uint32_t i = 0; i < mesh->m.count; i++) { float v[4] = {0}; [sharp _apxRead:i into:v], ((float *)d.mutableBytes)[i] = v[0]; }
      corners = d;
    }
    ApxSCNMesh *to = [ApxSCNMesh new];
    if (apx_subdivide(&mesh->m, levels, creases.bytes, (uint32_t)(creases.length / sizeof(ApxCrease)), corners.bytes, &to->m)) made = to;
  }
  if (pieces > 1 || (_tessellator && made == mesh && moved)) {
    ApxSCNMesh *to = [ApxSCNMesh new];
    if (apx_tessellate(&made->m, pieces, (int)_tessellator.smoothingMode, &to->m)) made = to;
  }
  if (moved && made->m.normal) {
    ApxSCNMesh *to = made == mesh ? ApxSCNLike(mesh) : made;
    NSMutableData *all = [NSMutableData dataWithLength:(to ? to->m.parts + 1 : 1) * sizeof(void *)];
    for (int k = 0; to && k < to->m.parts; k++) ((const ApxMap **)all.mutableBytes)[k] = of[k % materials.count % 16];
    if (to && apx_displace(&to->m, all.mutableBytes)) made = to;
  }
  if (made != mesh) [made measure];
  @synchronized(self) { _apxFine = made, _apxFineOf = mesh, _apxFineKey = key; }
  return made;
}
APX_SHADABLE
+ (NSArray *)_apxKeys { return @[@"name", @"levelsOfDetail", @"subdivisionLevel", @"wantsAdaptiveSubdivision", @"tessellator", @"edgeCreasesElement", @"edgeCreasesSource", @"shaderModifiers"]; }
+ (NSArray *)_apxAllKeys { return [self isEqual:SCNGeometry.class] ? [self _apxKeys] : [[self _apxKeys] arrayByAddingObjectsFromArray:[SCNGeometry _apxKeys]]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone {
  SCNGeometry *g = [self.class new];
  g->_apxSources = _apxSources, g->_apxElements = _apxElements, g->_apxChannels = _apxChannels, g->_apxLive = _apxLive, g->_apxHasGiven = _apxHasGiven, g->_apxGiven = _apxGiven;
  for (NSString *k in [self.class _apxAllKeys]) [g setValue:[self valueForKey:k] forKey:k];
  g->_apxMaterials = [self._apxOwn mutableCopy], g->_program = _program;
  @synchronized(self) { g->_apxValues = [_apxValues mutableCopy]; }
  g->_apxMesh = _apxMesh;  // the points are shared until one of them changes
  return g;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    for (NSString *k in [self.class _apxAllKeys]) {
      id v = [coder containsValueForKey:k] ? coder.requiresSecureCoding ? [coder decodeObjectOfClasses:ApxSCNClasses() forKey:k] : [coder decodeObjectForKey:k] : nil;
      @try { if (v) [self setValue:v forKey:k]; } @catch (NSException *e) {}
    }
    id (^list)(NSString *, Class) = ^id(NSString *key, Class c) {
      NSArray *a = coder.requiresSecureCoding ? [coder decodeObjectOfClasses:ApxSCNClasses() forKey:key] : [coder decodeObjectForKey:key];
      if (![a isKindOfClass:NSArray.class]) return nil;
      for (id o in a) if (![o isKindOfClass:c]) return nil;
      return a;
    };
    _apxSources = list(@"sources", SCNGeometrySource.class), _apxElements = _apxSources ? list(@"elements", SCNGeometryElement.class) ?: @[] : nil, _apxChannels = list(@"channels", NSNumber.class);
    _apxMaterials = [list(@"materials", SCNMaterial.class) mutableCopy];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  for (NSString *k in [self.class _apxAllKeys]) {
    id v = [self valueForKey:k];
    if (v) [coder encodeObject:v forKey:k];
  }
  if (_apxSources) [coder encodeObject:_apxSources forKey:@"sources"], [coder encodeObject:_apxElements forKey:@"elements"];
  if (_apxChannels) [coder encodeObject:_apxChannels forKey:@"channels"];
  [coder encodeObject:self.materials forKey:@"materials"];
}
@end

@implementation SCNLevelOfDetail
+ (instancetype)levelOfDetailWithGeometry:(SCNGeometry *)g screenSpaceRadius:(CGFloat)r {
  SCNLevelOfDetail *l = [self new];
  l->_geometry = g, l->_screenSpaceRadius = r;
  return l;
}
+ (instancetype)levelOfDetailWithGeometry:(SCNGeometry *)g worldSpaceDistance:(CGFloat)d {
  SCNLevelOfDetail *l = [self new];
  l->_geometry = g, l->_worldSpaceDistance = d;
  return l;
}
APX_VALUE(@"geometry", @"screenSpaceRadius", @"worldSpaceDistance")
@end
@implementation SCNGeometryTessellator
- (instancetype)init {
  if ((self = [super init])) _edgeTessellationFactor = _insideTessellationFactor = _tessellationFactorScale = _maximumEdgeLength = 1;
  return self;
}
APX_SHOWN(SCNTessellationSmoothingMode, smoothingMode, setSmoothingMode) APX_SHOWN(CGFloat, edgeTessellationFactor, setEdgeTessellationFactor) APX_SHOWN(CGFloat, insideTessellationFactor, setInsideTessellationFactor)
APX_SHOWN(BOOL, adaptive, setAdaptive) APX_SHOWN(BOOL, screenSpace, setScreenSpace) APX_SHOWN(CGFloat, maximumEdgeLength, setMaximumEdgeLength) APX_SHOWN(CGFloat, tessellationFactorScale, setTessellationFactorScale)
APX_SHOWN(MTLTessellationPartitionMode, tessellationPartitionMode, setTessellationPartitionMode)
APX_VALUE(@"smoothingMode", @"edgeTessellationFactor", @"insideTessellationFactor", @"adaptive", @"screenSpace", @"maximumEdgeLength", @"tessellationFactorScale", @"tessellationPartitionMode")
@end

// ---- Shapes ----
#define SHAPE(...) + (NSArray *)_apxKeys { return @[__VA_ARGS__]; }
#define NEW(...) - (instancetype)init { if ((self = [super init])) __VA_ARGS__; return self; }
@implementation SCNPlane
SHAPE(@"width", @"height", @"widthSegmentCount", @"heightSegmentCount", @"cornerRadius", @"cornerSegmentCount")
NEW(_width = _height = 1, _widthSegmentCount = _heightSegmentCount = 1, _cornerSegmentCount = 10)
+ (instancetype)planeWithWidth:(CGFloat)w height:(CGFloat)h { SCNPlane *g = [self new]; g->_width = w, g->_height = h; return g; }
APX_SIZE(CGFloat, width, setWidth) APX_SIZE(CGFloat, height, setHeight) APX_SIZE(NSInteger, widthSegmentCount, setWidthSegmentCount) APX_SIZE(NSInteger, heightSegmentCount, setHeightSegmentCount)
APX_SIZE(CGFloat, cornerRadius, setCornerRadius) APX_SIZE(NSInteger, cornerSegmentCount, setCornerSegmentCount)
- (ApxSCNMesh *)_apxBuild { return ApxSCNPlaneMesh(_width, _height, (int)_widthSegmentCount, (int)_heightSegmentCount, _cornerRadius, (int)_cornerSegmentCount); }
@end
@implementation SCNBox
SHAPE(@"width", @"height", @"length", @"widthSegmentCount", @"heightSegmentCount", @"lengthSegmentCount", @"chamferRadius", @"chamferSegmentCount")
NEW(_width = _height = _length = 1, _widthSegmentCount = _heightSegmentCount = _lengthSegmentCount = 1, _chamferSegmentCount = 10)
+ (instancetype)boxWithWidth:(CGFloat)w height:(CGFloat)h length:(CGFloat)l chamferRadius:(CGFloat)r { SCNBox *g = [self new]; g->_width = w, g->_height = h, g->_length = l, g->_chamferRadius = r; return g; }
APX_SIZE(CGFloat, width, setWidth) APX_SIZE(CGFloat, height, setHeight) APX_SIZE(CGFloat, length, setLength) APX_SIZE(CGFloat, chamferRadius, setChamferRadius) APX_SIZE(NSInteger, chamferSegmentCount, setChamferSegmentCount)
APX_SIZE(NSInteger, widthSegmentCount, setWidthSegmentCount) APX_SIZE(NSInteger, heightSegmentCount, setHeightSegmentCount) APX_SIZE(NSInteger, lengthSegmentCount, setLengthSegmentCount)
- (ApxSCNMesh *)_apxBuild { return ApxSCNBoxMesh(_width, _height, _length, (int)_widthSegmentCount, (int)_heightSegmentCount, (int)_lengthSegmentCount, _chamferRadius, (int)_chamferSegmentCount); }
@end
@implementation SCNPyramid
SHAPE(@"width", @"height", @"length", @"widthSegmentCount", @"heightSegmentCount", @"lengthSegmentCount")
NEW(_width = _height = _length = 1, _widthSegmentCount = _heightSegmentCount = _lengthSegmentCount = 1)
+ (instancetype)pyramidWithWidth:(CGFloat)w height:(CGFloat)h length:(CGFloat)l { SCNPyramid *g = [self new]; g->_width = w, g->_height = h, g->_length = l; return g; }
APX_SIZE(CGFloat, width, setWidth) APX_SIZE(CGFloat, height, setHeight) APX_SIZE(CGFloat, length, setLength)
APX_SIZE(NSInteger, widthSegmentCount, setWidthSegmentCount) APX_SIZE(NSInteger, heightSegmentCount, setHeightSegmentCount) APX_SIZE(NSInteger, lengthSegmentCount, setLengthSegmentCount)
- (ApxSCNMesh *)_apxBuild { return ApxSCNPyramidMesh(_width, _height, _length, (int)_widthSegmentCount, (int)_heightSegmentCount, (int)_lengthSegmentCount); }
@end
@implementation SCNSphere
SHAPE(@"radius", @"geodesic", @"segmentCount")
NEW(_radius = 0.5, _segmentCount = 48)
+ (instancetype)sphereWithRadius:(CGFloat)r { SCNSphere *g = [self new]; g->_radius = r; return g; }
APX_SIZE(CGFloat, radius, setRadius) APX_SIZE(BOOL, geodesic, setGeodesic) APX_SIZE(NSInteger, segmentCount, setSegmentCount)
- (ApxSCNMesh *)_apxBuild { return ApxSCNSphereMesh(_radius, (int)MIN(_segmentCount, 1000), _geodesic); }
@end
@implementation SCNCylinder
SHAPE(@"radius", @"height", @"radialSegmentCount", @"heightSegmentCount")
NEW(_radius = 0.5, _height = 1, _radialSegmentCount = 48, _heightSegmentCount = 1)
+ (instancetype)cylinderWithRadius:(CGFloat)r height:(CGFloat)h { SCNCylinder *g = [self new]; g->_radius = r, g->_height = h; return g; }
APX_SIZE(CGFloat, radius, setRadius) APX_SIZE(CGFloat, height, setHeight) APX_SIZE(NSInteger, radialSegmentCount, setRadialSegmentCount) APX_SIZE(NSInteger, heightSegmentCount, setHeightSegmentCount)
- (ApxSCNMesh *)_apxBuild { return ApxSCNColumnMesh(_radius, _radius, 0, _height, (int)_radialSegmentCount, (int)_heightSegmentCount); }
@end
@implementation SCNCone
SHAPE(@"topRadius", @"bottomRadius", @"height", @"radialSegmentCount", @"heightSegmentCount")
NEW(_topRadius = 0, _bottomRadius = 0.5, _height = 1, _radialSegmentCount = 48, _heightSegmentCount = 1)
+ (instancetype)coneWithTopRadius:(CGFloat)t bottomRadius:(CGFloat)b height:(CGFloat)h { SCNCone *g = [self new]; g->_topRadius = t, g->_bottomRadius = b, g->_height = h; return g; }
APX_SIZE(CGFloat, topRadius, setTopRadius) APX_SIZE(CGFloat, bottomRadius, setBottomRadius) APX_SIZE(CGFloat, height, setHeight) APX_SIZE(NSInteger, radialSegmentCount, setRadialSegmentCount)
APX_SIZE(NSInteger, heightSegmentCount, setHeightSegmentCount)
- (ApxSCNMesh *)_apxBuild { return ApxSCNColumnMesh(_topRadius, _bottomRadius, 0, _height, (int)_radialSegmentCount, (int)_heightSegmentCount); }
@end
@implementation SCNTube
SHAPE(@"outerRadius", @"innerRadius", @"height", @"radialSegmentCount", @"heightSegmentCount")
NEW(_outerRadius = 0.5, _innerRadius = 0.25, _height = 1, _radialSegmentCount = 48, _heightSegmentCount = 1)
+ (instancetype)tubeWithInnerRadius:(CGFloat)i outerRadius:(CGFloat)o height:(CGFloat)h { SCNTube *g = [self new]; g->_innerRadius = i, g->_outerRadius = o, g->_height = h; return g; }
APX_SIZE(CGFloat, outerRadius, setOuterRadius) APX_SIZE(CGFloat, innerRadius, setInnerRadius) APX_SIZE(CGFloat, height, setHeight) APX_SIZE(NSInteger, radialSegmentCount, setRadialSegmentCount)
APX_SIZE(NSInteger, heightSegmentCount, setHeightSegmentCount)
- (ApxSCNMesh *)_apxBuild { return _innerRadius < _outerRadius ? ApxSCNColumnMesh(_outerRadius, _outerRadius, _innerRadius, _height, (int)_radialSegmentCount, (int)_heightSegmentCount) : nil; }
@end
@implementation SCNCapsule
SHAPE(@"capRadius", @"height", @"radialSegmentCount", @"capSegmentCount", @"heightSegmentCount")
NEW(_capRadius = 0.5, _height = 2, _radialSegmentCount = 48, _capSegmentCount = 24, _heightSegmentCount = 1)
+ (instancetype)capsuleWithCapRadius:(CGFloat)r height:(CGFloat)h { SCNCapsule *g = [self new]; g->_capRadius = r, g->_height = h; return g; }
APX_SIZE(CGFloat, capRadius, setCapRadius) APX_SIZE(CGFloat, height, setHeight) APX_SIZE(NSInteger, radialSegmentCount, setRadialSegmentCount) APX_SIZE(NSInteger, capSegmentCount, setCapSegmentCount)
APX_SIZE(NSInteger, heightSegmentCount, setHeightSegmentCount)
- (ApxSCNMesh *)_apxBuild { return ApxSCNCapsuleMesh(_capRadius, _height, (int)_radialSegmentCount, (int)_capSegmentCount, (int)_heightSegmentCount); }
@end
@implementation SCNTorus
SHAPE(@"ringRadius", @"pipeRadius", @"ringSegmentCount", @"pipeSegmentCount")
NEW(_ringRadius = 0.5, _pipeRadius = 0.25, _ringSegmentCount = 48, _pipeSegmentCount = 24)
+ (instancetype)torusWithRingRadius:(CGFloat)r pipeRadius:(CGFloat)p { SCNTorus *g = [self new]; g->_ringRadius = r, g->_pipeRadius = p; return g; }
APX_SIZE(CGFloat, ringRadius, setRingRadius) APX_SIZE(CGFloat, pipeRadius, setPipeRadius) APX_SIZE(NSInteger, ringSegmentCount, setRingSegmentCount) APX_SIZE(NSInteger, pipeSegmentCount, setPipeSegmentCount)
- (ApxSCNMesh *)_apxBuild { return ApxSCNTorusMesh(_ringRadius, _pipeRadius, (int)_ringSegmentCount, (int)_pipeSegmentCount); }
@end

@implementation SCNFloor
SHAPE(@"reflectivity", @"reflectionFalloffStart", @"reflectionFalloffEnd", @"reflectionResolutionScaleFactor", @"reflectionCategoryBitMask", @"width", @"length")
NEW(_reflectivity = 0.25, _reflectionResolutionScaleFactor = 0.5, _reflectionCategoryBitMask = ~(NSUInteger)0)
+ (instancetype)floor { return [self new]; }
APX_ANIMATED(CGFloat, reflectivity, setReflectivity) APX_ANIMATED(CGFloat, reflectionFalloffStart, setReflectionFalloffStart) APX_ANIMATED(CGFloat, reflectionFalloffEnd, setReflectionFalloffEnd)
APX_SHOWN(CGFloat, reflectionResolutionScaleFactor, setReflectionResolutionScaleFactor) APX_SHOWN(NSUInteger, reflectionCategoryBitMask, setReflectionCategoryBitMask)
APX_SIZE(CGFloat, width, setWidth) APX_SIZE(CGFloat, length, setLength)
- (ApxSCNMesh *)_apxBuild {  // one without an end goes far beyond what a camera sees; a picture on it is as large as one unit
  float w = _width > 0 ? _width : 20000, l = _length > 0 ? _length : 20000;
  ApxSCNMesh *mesh = ApxSCNPlaneMesh(w, l, 1, 1, 0, 1);
  for (uint32_t i = 0; mesh && i < mesh->m.count; i++) {
    V3 p = mesh->m.position[i];
    mesh->m.position[i] = (V3){p.x, 0, -p.y}, mesh->m.normal[i] = (V3){0, 1, 0};
    if (!(_width > 0)) mesh->m.uv[0][i].x = p.x;
    if (!(_length > 0)) mesh->m.uv[0][i].y = -p.y;
  }
  [mesh measure];
  return mesh;
}
- (ApxBox)_apxBox { return _width > 0 && _length > 0 ? [super _apxBox] : ApxNoBox; }  // no camera could show all of it
@end

@implementation SCNShape
SHAPE(@"path", @"extrusionDepth", @"chamferMode", @"chamferProfile", @"chamferRadius")
NEW(_extrusionDepth = 1)
+ (instancetype)shapeWithPath:(UIBezierPath *)path extrusionDepth:(CGFloat)depth { SCNShape *g = [self new]; g->_path = [path copy], g->_extrusionDepth = depth; return g; }
APX_SIZE(CGFloat, extrusionDepth, setExtrusionDepth) APX_SIZE(SCNChamferMode, chamferMode, setChamferMode) APX_SIZE(CGFloat, chamferRadius, setChamferRadius)
- (void)setPath:(UIBezierPath *)p { ApxSCNChanged(), _path = [p copy], [self _apxRebuild]; }
- (void)setChamferProfile:(UIBezierPath *)p { ApxSCNChanged(), _chamferProfile = [p copy], [self _apxRebuild]; }
- (ApxSCNMesh *)_apxBuild { return ApxSCNExtruded(_path, _path.flatness, _extrusionDepth, _chamferRadius, _chamferMode, _chamferProfile, 8); }
@end

@implementation SCNText {
  UIFont *_font;
}
SHAPE(@"string", @"font", @"containerFrame", @"wrapped", @"alignmentMode", @"truncationMode", @"flatness", @"extrusionDepth", @"chamferRadius", @"chamferProfile", @"chamferSegmentCount")
NEW(_flatness = 0.6, _alignmentMode = kCAAlignmentNatural, _truncationMode = kCATruncationNone, _chamferSegmentCount = 5)
+ (instancetype)textWithString:(id)string extrusionDepth:(CGFloat)depth { SCNText *g = [self new]; g->_string = [string copy], g->_extrusionDepth = depth; return g; }
APX_SIZE(CGFloat, flatness, setFlatness) APX_SIZE(CGFloat, extrusionDepth, setExtrusionDepth) APX_SIZE(CGFloat, chamferRadius, setChamferRadius) APX_SIZE(BOOL, wrapped, setWrapped)
APX_SIZE(NSInteger, chamferSegmentCount, setChamferSegmentCount)
- (void)setString:(id)s { ApxSCNChanged(), _string = [s copy], [self _apxRebuild]; }
- (void)setFont:(UIFont *)f { ApxSCNChanged(), _font = f, [self _apxRebuild]; }
- (UIFont *)font { return _font ?: [UIFont fontWithName:@"Helvetica" size:36] ?: [UIFont systemFontOfSize:36]; }
- (void)setContainerFrame:(CGRect)f { ApxSCNChanged(), _containerFrame = f, [self _apxRebuild]; }
- (void)setAlignmentMode:(NSString *)m { ApxSCNChanged(), _alignmentMode = [m copy], [self _apxRebuild]; }
- (void)setTruncationMode:(NSString *)m { ApxSCNChanged(), _truncationMode = [m copy], [self _apxRebuild]; }
- (void)setChamferProfile:(UIBezierPath *)p { ApxSCNChanged(), _chamferProfile = [p copy], [self _apxRebuild]; }
// The outlines of the glyphs, with the lower left corner of the text at the origin or in its frame.
- (UIBezierPath *)_apxOutline:(CGSize *)size {
  NSMutableAttributedString *s = [_string isKindOfClass:NSAttributedString.class] ? [_string mutableCopy] : [[NSMutableAttributedString alloc] initWithString:[_string description] ?: @""];
  *size = CGSizeZero;
  if (!s.length || s.length > 20000) return nil;
  UIFont *font = self.font;
  [s enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0, s.length) options:0 usingBlock:^(id v, NSRange r, BOOL *stop) { if (!v) [s addAttribute:NSFontAttributeName value:font range:r]; }];
  BOOL framed = _containerFrame.size.width > 0 && _containerFrame.size.height > 0;
  double wide = framed && _wrapped ? _containerFrame.size.width : 1e6;
  CTTypesetterRef setter = CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)s);
  NSMutableArray *lines = [NSMutableArray new];
  NSMutableArray<NSNumber *> *heights = [NSMutableArray new], *drops = [NSMutableArray new];
  double total = 0, most = 0;
  for (CFIndex at = 0; at < (CFIndex)s.length && lines.count < 5000;) {
    CFIndex n = CTTypesetterSuggestLineBreak(setter, at, wide);
    if (n < 1) n = 1;
    CTLineRef line = CTTypesetterCreateLine(setter, CFRangeMake(at, n));
    CGFloat up = 0, down = 0, gap = 0;
    double w = CTLineGetTypographicBounds(line, &up, &down, &gap);
    BOOL cutting = framed && ![_truncationMode isEqual:kCATruncationNone], full = framed && total + up + down > _containerFrame.size.height + 0.01;
    if (cutting && full) { CFRelease(line); break; }
    if (cutting && w > _containerFrame.size.width) {
      CTLineRef dots = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:@"…" attributes:@{NSFontAttributeName : font}]);
      CTLineTruncationType type = [_truncationMode isEqual:kCATruncationStart] ? kCTLineTruncationStart : [_truncationMode isEqual:kCATruncationMiddle] ? kCTLineTruncationMiddle : kCTLineTruncationEnd;
      CTLineRef shorter = CTLineCreateTruncatedLine(line, _containerFrame.size.width, type, dots);
      CFRelease(dots);
      if (shorter) CFRelease(line), line = shorter, w = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    }
    w -= CTLineGetTrailingWhitespaceWidth(line);
    [lines addObject:(__bridge_transfer id)line], [heights addObject:@(up)], [drops addObject:@(down + gap)];
    total += up + down + gap, most = MAX(most, w), at += n;
  }
  CFRelease(setter);
  *size = CGSizeMake(most, total);
  double box = framed ? _containerFrame.size.width : most, x0 = framed ? _containerFrame.origin.x : 0, y = framed ? CGRectGetMaxY(_containerFrame) : total;
  UIBezierPath *path = [UIBezierPath bezierPath];
  for (NSUInteger i = 0; i < lines.count; i++) {
    CTLineRef line = (__bridge CTLineRef)lines[i];
    double w = CTLineGetTypographicBounds(line, NULL, NULL, NULL) - CTLineGetTrailingWhitespaceWidth(line), x = x0;
    if ([_alignmentMode isEqual:kCAAlignmentRight]) x += box - w;
    else if ([_alignmentMode isEqual:kCAAlignmentCenter]) x += (box - w) / 2;
    y -= heights[i].doubleValue;
    for (id one in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
      CTRunRef run = (__bridge CTRunRef)one;
      CFIndex n = CTRunGetGlyphCount(run);
      if (n < 1 || n > 20000) continue;
      CTFontRef f = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
      CGGlyph *glyph = calloc(n, sizeof *glyph);
      CGPoint *place = calloc(n, sizeof *place);
      if (glyph && place && f) {
        CTRunGetGlyphs(run, CFRangeMake(0, n), glyph), CTRunGetPositions(run, CFRangeMake(0, n), place);
        for (CFIndex g = 0; g < n; g++) {
          CGAffineTransform t = CGAffineTransformMakeTranslation(x + place[g].x, y + place[g].y);
          CGPathRef p = CTFontCreatePathForGlyph(f, glyph[g], &t);
          if (p) [path appendPath:[UIBezierPath bezierPathWithCGPath:p]], CGPathRelease(p);
        }
      }
      free(glyph), free(place);
    }
    y -= drops[i].doubleValue;
  }
  return path;
}
- (CGSize)textSize {
  CGSize size;
  [self _apxOutline:&size];
  return size;
}
- (ApxSCNMesh *)_apxBuild {
  CGSize size;
  return ApxSCNExtruded([self _apxOutline:&size], _flatness, _extrusionDepth, _chamferRadius, SCNChamferModeBoth, _chamferProfile, (int)_chamferSegmentCount);
}
@end
