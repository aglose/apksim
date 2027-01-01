// Points and faces: the memory they are in, the layouts of points, and what is made from them.
#import "ModelIO_Private.h"

// ---- Memory ----
@implementation MDLMeshBufferMap { void (^_done)(void); }
- (instancetype)initWithBytes:(void *)bytes deallocator:(void (^)(void))done { if ((self = [super init])) _bytes = bytes, _done = [done copy]; return self; }
- (void)dealloc { if (_done) _done(); }
@end
@implementation MDLMeshBufferZoneDefault
- (instancetype)_apxCapacity:(NSUInteger)n of:(id<MDLMeshBufferAllocator>)allocator { _capacity = n, _allocator = allocator; return self; }
@end
@implementation MDLMeshBufferData {
  NSMutableData *_all;
}
@synthesize type = _type, zone = _zone, allocator = _allocator;
- (instancetype)initWithType:(MDLMeshBufferType)type length:(NSUInteger)length {
  if ((self = [super init])) _type = type, _all = [NSMutableData dataWithLength:length], _allocator = [MDLMeshBufferDataAllocator new];
  return self;
}
- (instancetype)initWithType:(MDLMeshBufferType)type data:(NSData *)data {
  if ((self = [super init])) _type = type, _all = [data mutableCopy] ?: [NSMutableData new], _allocator = [MDLMeshBufferDataAllocator new];
  return self;
}
- (instancetype)_apxIn:(id<MDLMeshBufferZone>)zone of:(id<MDLMeshBufferAllocator>)allocator { _zone = zone, _allocator = allocator; return self; }
- (id)copyWithZone:(NSZone *)zone { return [[[self.class alloc] initWithType:_type data:_all] _apxIn:_zone of:_allocator]; }
- (NSData *)data { return _all; }
- (NSUInteger)length { return _all.length; }
- (void)fillData:(NSData *)data offset:(NSUInteger)offset {
  if (offset < _all.length) memcpy((char *)_all.mutableBytes + offset, data.bytes, MIN(data.length, _all.length - offset));
}
- (MDLMeshBufferMap *)map { NSMutableData *keep = _all; return [[MDLMeshBufferMap alloc] initWithBytes:_all.mutableBytes deallocator:^{ (void)keep; }]; }
@end
@implementation MDLMeshBufferDataAllocator
- (id<MDLMeshBufferZone>)newZone:(NSUInteger)capacity { return [[MDLMeshBufferZoneDefault new] _apxCapacity:capacity of:self]; }
- (id<MDLMeshBufferZone>)newZoneForBuffersWithSize:(NSArray<NSNumber *> *)sizes andType:(NSArray<NSNumber *> *)types {
  NSUInteger all = 0;
  for (NSNumber *n in sizes) all += (n.unsignedIntegerValue + 15) & ~(NSUInteger)15;
  return [self newZone:all];
}
- (id<MDLMeshBuffer>)newBuffer:(NSUInteger)length type:(MDLMeshBufferType)type { return [self newBufferFromZone:nil length:length type:type]; }
- (id<MDLMeshBuffer>)newBufferWithData:(NSData *)data type:(MDLMeshBufferType)type { return [self newBufferFromZone:nil data:data type:type]; }
- (id<MDLMeshBuffer>)newBufferFromZone:(id<MDLMeshBufferZone>)zone length:(NSUInteger)length type:(MDLMeshBufferType)type { return [[[MDLMeshBufferData alloc] initWithType:type length:length] _apxIn:zone of:self]; }
- (id<MDLMeshBuffer>)newBufferFromZone:(id<MDLMeshBufferZone>)zone data:(NSData *)data type:(MDLMeshBufferType)type { return [[[MDLMeshBufferData alloc] initWithType:type data:data] _apxIn:zone of:self]; }
@end

// ---- Formats ----
enum { Packed = 0x1000 };
int ApxMDLParts(MDLVertexFormat f) { int n = f & 0xff; return n > 4 ? 0 : n; }
static size_t each(MDLVertexFormat f) {
  switch (f & 0xff0000) {
    case MDLVertexFormatUCharBits: case MDLVertexFormatCharBits: case MDLVertexFormatUCharNormalizedBits: case MDLVertexFormatCharNormalizedBits: return 1;
    case MDLVertexFormatUShortBits: case MDLVertexFormatShortBits: case MDLVertexFormatUShortNormalizedBits: case MDLVertexFormatShortNormalizedBits: case MDLVertexFormatHalfBits: return 2;
    case MDLVertexFormatUIntBits: case MDLVertexFormatIntBits: case MDLVertexFormatFloatBits: return 4;
  }
  return 0;
}
size_t ApxMDLSize(MDLVertexFormat f) { return f == MDLVertexFormatInt1010102Normalized || f == MDLVertexFormatUInt1010102Normalized ? 4 : each(f) * ApxMDLParts(f); }
void ApxMDLRead(MDLVertexFormat f, const void *from, float to[4]) {
  int n = ApxMDLParts(f);
  if (f < 0x10000) {
    uint32_t v;
    memcpy(&v, from, 4);
    for (int i = 0; i < 4 && ApxMDLSize(f); i++) {
      int bits = i < 3 ? 10 : 2;
      uint32_t u = v >> (i * 10) & ((1u << bits) - 1);
      to[i] = f == MDLVertexFormatUInt1010102Normalized ? u / (float)((1 << bits) - 1) : MAX(-1, ((int32_t)(u << (32 - bits)) >> (32 - bits)) / (float)((1 << (bits - 1)) - 1));
    }
    return;
  }
#define AS(T, scale) do { T v[4]; memcpy(v, from, n * sizeof(T)); for (int i = 0; i < n; i++) to[i] = (float)v[i] * (scale); } while (0)
  switch (f & 0xff0000) {
    case MDLVertexFormatUCharBits: AS(uint8_t, 1); break;
    case MDLVertexFormatCharBits: AS(int8_t, 1); break;
    case MDLVertexFormatUCharNormalizedBits: AS(uint8_t, 1 / 255.f); break;
    case MDLVertexFormatCharNormalizedBits: AS(int8_t, 1 / 127.f); break;
    case MDLVertexFormatUShortBits: AS(uint16_t, 1); break;
    case MDLVertexFormatShortBits: AS(int16_t, 1); break;
    case MDLVertexFormatUShortNormalizedBits: AS(uint16_t, 1 / 65535.f); break;
    case MDLVertexFormatShortNormalizedBits: AS(int16_t, 1 / 32767.f); break;
    case MDLVertexFormatUIntBits: AS(uint32_t, 1); break;
    case MDLVertexFormatIntBits: AS(int32_t, 1); break;
    case MDLVertexFormatHalfBits: AS(__fp16, 1); break;
    case MDLVertexFormatFloatBits: memcpy(to, from, n * 4); break;
  }
#undef AS
}
void ApxMDLWrite(MDLVertexFormat f, const float from[4], void *to) {
  int n = ApxMDLParts(f);
  if (f < 0x10000) {
    uint32_t v = 0;
    BOOL plain = f == MDLVertexFormatUInt1010102Normalized;
    if (!ApxMDLSize(f)) return;
    for (int i = 0; i < 4; i++) {
      int bits = i < 3 ? 10 : 2;
      float x = isfinite(from[i]) ? from[i] : 0;
      int32_t q = plain ? (int32_t)lrintf(MAX(0, MIN(1, x)) * ((1 << bits) - 1)) : (int32_t)lrintf(MAX(-1, MIN(1, x)) * ((1 << (bits - 1)) - 1));
      v |= ((uint32_t)q & ((1u << bits) - 1)) << (i * 10);
    }
    memcpy(to, &v, 4);
    return;
  }
#define AS(T, scale, low, high) do { T v[4]; for (int i = 0; i < n; i++) { double x = isfinite(from[i]) ? from[i] * (double)(scale) : 0; v[i] = (T)rint(MAX((double)(low), MIN((double)(high), x))); } memcpy(to, v, n * sizeof(T)); } while (0)
  switch (f & 0xff0000) {
    case MDLVertexFormatUCharBits: AS(uint8_t, 1, 0, 255); break;
    case MDLVertexFormatCharBits: AS(int8_t, 1, -128, 127); break;
    case MDLVertexFormatUCharNormalizedBits: AS(uint8_t, 255, 0, 255); break;
    case MDLVertexFormatCharNormalizedBits: AS(int8_t, 127, -127, 127); break;
    case MDLVertexFormatUShortBits: AS(uint16_t, 1, 0, 65535); break;
    case MDLVertexFormatShortBits: AS(int16_t, 1, -32768, 32767); break;
    case MDLVertexFormatUShortNormalizedBits: AS(uint16_t, 65535, 0, 65535); break;
    case MDLVertexFormatShortNormalizedBits: AS(int16_t, 32767, -32767, 32767); break;
    case MDLVertexFormatUIntBits: AS(uint32_t, 1, 0, UINT32_MAX); break;
    case MDLVertexFormatIntBits: AS(int32_t, 1, INT32_MIN, INT32_MAX); break;
    case MDLVertexFormatHalfBits: { __fp16 v[4]; for (int i = 0; i < n; i++) v[i] = from[i]; memcpy(to, v, n * 2); break; }
    case MDLVertexFormatFloatBits: memcpy(to, from, n * 4); break;
  }
#undef AS
}

// ---- Layouts ----
// UNDOCUMENTED: the text of the names; an app gets them from here only.
#define NAMED(n, text) NSString *const MDLVertexAttribute##n = @text;
NAMED(Anisotropy, "anisotropy") NAMED(Binormal, "binormal") NAMED(Bitangent, "bitangent") NAMED(Color, "color") NAMED(EdgeCrease, "edgeCrease") NAMED(JointIndices, "jointIndices") NAMED(JointWeights, "jointWeights")
NAMED(Normal, "normal") NAMED(OcclusionValue, "occlusionValue") NAMED(Position, "position") NAMED(ShadingBasisU, "shadingBasisU") NAMED(ShadingBasisV, "shadingBasisV") NAMED(SubdivisionStencil, "subdivisionStencil")
NAMED(Tangent, "tangent") NAMED(TextureCoordinate, "textureCoordinate")

@implementation MDLVertexAttribute
- (instancetype)init { return [self initWithName:@"" format:MDLVertexFormatInvalid offset:0 bufferIndex:0]; }
- (instancetype)initWithName:(NSString *)name format:(MDLVertexFormat)format offset:(NSUInteger)offset bufferIndex:(NSUInteger)index {
  if ((self = [super init])) _name = [name copy] ?: @"", _format = format, _offset = offset, _bufferIndex = index, _initializationValue = (V4){0, 0, 0, 1};
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  MDLVertexAttribute *a = [[self.class alloc] initWithName:_name format:_format offset:_offset bufferIndex:_bufferIndex];
  a.time = _time, a.initializationValue = _initializationValue;
  return a;
}
- (BOOL)isEqual:(id)o {
  MDLVertexAttribute *a = o;
  return self == o || ([o isKindOfClass:MDLVertexAttribute.class] && [a.name isEqual:_name] && a.format == _format && a.offset == _offset && a.bufferIndex == _bufferIndex && a.time == _time && simd_equal(a.initializationValue, _initializationValue));
}
- (NSUInteger)hash { return _name.hash ^ _format ^ _offset << 8 ^ _bufferIndex << 20; }
- (NSString *)description { return [NSString stringWithFormat:@"<MDLVertexAttribute: name=\"%@\" format=0x%lx offset=%lu bufferIndex=%lu>", _name, (unsigned long)_format, (unsigned long)_offset, (unsigned long)_bufferIndex]; }
@end
@implementation MDLVertexBufferLayout
- (instancetype)initWithStride:(NSUInteger)stride { if ((self = [super init])) _stride = stride; return self; }
- (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] initWithStride:_stride]; }
- (BOOL)isEqual:(id)o { return self == o || ([o isKindOfClass:MDLVertexBufferLayout.class] && ((MDLVertexBufferLayout *)o).stride == _stride); }
- (NSUInteger)hash { return _stride; }
@end
@implementation MDLVertexDescriptor
- (instancetype)init { if ((self = [super init])) [self reset]; return self; }
- (instancetype)initWithVertexDescriptor:(MDLVertexDescriptor *)o {
  if ((self = [super init])) _attributes = [[NSMutableArray alloc] initWithArray:o.attributes ?: @[] copyItems:YES], _layouts = [[NSMutableArray alloc] initWithArray:o.layouts ?: @[] copyItems:YES];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] initWithVertexDescriptor:self]; }
- (void)setAttributes:(NSMutableArray<MDLVertexAttribute *> *)a { _attributes = [a mutableCopy] ?: [NSMutableArray new]; }  // Swift gives an array that cannot change
- (void)setLayouts:(NSMutableArray<MDLVertexBufferLayout *> *)a { _layouts = [a mutableCopy] ?: [NSMutableArray new]; }
- (void)reset { _attributes = [NSMutableArray arrayWithObject:[MDLVertexAttribute new]], _layouts = [NSMutableArray arrayWithObject:[MDLVertexBufferLayout new]]; }
- (MDLVertexAttribute *)attributeNamed:(NSString *)name { for (MDLVertexAttribute *a in _attributes) if (a.format != MDLVertexFormatInvalid && [a.name isEqual:name]) return a; return nil; }
- (void)addOrReplaceAttribute:(MDLVertexAttribute *)attribute {
  if (!attribute) return;
  NSUInteger empty = NSNotFound;
  for (NSUInteger i = 0; i < _attributes.count; i++) {
    if ([_attributes[i].name isEqual:attribute.name]) { _attributes[i] = attribute; return; }
    if (empty == NSNotFound && _attributes[i].format == MDLVertexFormatInvalid) empty = i;
  }
  if (empty == NSNotFound) [_attributes addObject:attribute]; else _attributes[empty] = attribute;  // UNDOCUMENTED: takes the place of an empty one
}
- (void)removeAttributeNamed:(NSString *)name { for (NSUInteger i = _attributes.count; i-- > 0;) if ([_attributes[i].name isEqual:name]) [_attributes removeObjectAtIndex:i]; }
- (void)setPackedOffsets {
  NSMutableDictionary<NSNumber *, NSNumber *> *ends = [NSMutableDictionary new];
  for (MDLVertexAttribute *a in _attributes) if (a.format != MDLVertexFormatInvalid) a.offset = ends[@(a.bufferIndex)].unsignedIntegerValue, ends[@(a.bufferIndex)] = @(a.offset + ApxMDLSize(a.format));
}
- (NSUInteger)_apxEnd:(NSUInteger)buffer { NSUInteger end = 0; for (MDLVertexAttribute *a in _attributes) if (a.bufferIndex == buffer && ApxMDLSize(a.format)) end = MAX(end, a.offset + ApxMDLSize(a.format)); return end; }
- (void)setPackedStrides {
  NSUInteger most = 0;
  for (MDLVertexAttribute *a in _attributes) if (a.format != MDLVertexFormatInvalid && a.bufferIndex < 256) most = MAX(most, a.bufferIndex + 1);
  while (_layouts.count < most) [_layouts addObject:[MDLVertexBufferLayout new]];
  for (NSUInteger i = 0; i < _layouts.count; i++) _layouts[i].stride = [self _apxEnd:i];
}
- (BOOL)isEqual:(id)o { return self == o || ([o isKindOfClass:MDLVertexDescriptor.class] && [((MDLVertexDescriptor *)o).attributes isEqual:_attributes] && [((MDLVertexDescriptor *)o).layouts isEqual:_layouts]); }
- (NSUInteger)hash { return _attributes.hash ^ _layouts.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<MDLVertexDescriptor: %p attributes:%@ layouts:%@>", self, _attributes, [_layouts valueForKey:@"stride"]]; }
@end
@implementation MDLVertexAttributeData
@end

// ---- Submeshes ----
@implementation MDLSubmeshTopology {
  __weak MDLSubmesh *_of;
}
- (instancetype)initWithSubmesh:(MDLSubmesh *)submesh { if ((self = [super init])) _of = submesh; return self; }
- (id<MDLMeshBuffer>)faceTopology {  // documented: made when it is asked for, where all faces are alike
  MDLSubmesh *s = _of;
  static const uint8_t sides[] = {1, 2, 3, 0, 4, 0};
  int n = s && s.geometryType >= 0 && s.geometryType < 6 ? sides[s.geometryType] : 0;
  if (!_faceTopology && n) {
    NSMutableData *d = [NSMutableData dataWithLength:s.indexCount / n];
    memset(d.mutableBytes, n, d.length);
    _faceTopology = [[MDLMeshBufferData alloc] initWithType:MDLMeshBufferTypeIndex data:d], _faceCount = d.length;
  }
  return _faceTopology;
}
- (NSUInteger)faceCount { if (!_faceCount) [self faceTopology]; return _faceCount; }
@end
@implementation MDLSubmesh
@synthesize name = _name;
- (instancetype)initWithName:(NSString *)name indexBuffer:(id<MDLMeshBuffer>)buffer indexCount:(NSUInteger)count indexType:(MDLIndexBitDepth)type geometryType:(MDLGeometryType)geometry material:(MDLMaterial *)material topology:(MDLSubmeshTopology *)topology {
  if ((self = [super init])) _name = [name copy] ?: @"", _indexBuffer = buffer, _indexCount = count, _indexType = type, _geometryType = geometry, _material = material, _topology = topology;
  return self;
}
- (instancetype)initWithName:(NSString *)name indexBuffer:(id<MDLMeshBuffer>)buffer indexCount:(NSUInteger)count indexType:(MDLIndexBitDepth)type geometryType:(MDLGeometryType)geometry material:(MDLMaterial *)material {
  return [self initWithName:name indexBuffer:buffer indexCount:count indexType:type geometryType:geometry material:material topology:nil];
}
- (instancetype)initWithIndexBuffer:(id<MDLMeshBuffer>)buffer indexCount:(NSUInteger)count indexType:(MDLIndexBitDepth)type geometryType:(MDLGeometryType)geometry material:(MDLMaterial *)material {
  return [self initWithName:@"" indexBuffer:buffer indexCount:count indexType:type geometryType:geometry material:material topology:nil];
}
- (NSData *)_apxIndexes {
  MDLMeshBufferMap *map = [_indexBuffer map];
  NSUInteger size = _indexType / 8, n = size == 1 || size == 2 || size == 4 ? MIN(_indexCount, _indexBuffer.length / size) : 0;
  NSMutableData *d = [NSMutableData dataWithLength:n * 4];
  uint32_t *to = d.mutableBytes;
  const void *from = map.bytes;
  if (!from) return [NSData data];
  if (size == 4) memcpy(to, from, n * 4);
  else for (NSUInteger i = 0; i < n; i++) to[i] = size == 1 ? ((const uint8_t *)from)[i] : ((const uint16_t *)from)[i];
  return d;
}
- (NSData *)_apxFaces:(NSData **)counts {
  NSData *all = [self _apxIndexes];
  const uint32_t *i = all.bytes;
  NSUInteger n = all.length / 4;
  NSMutableData *index = [NSMutableData new], *sizes = [NSMutableData new];
  *counts = sizes;
  if (_geometryType == MDLGeometryTypeTriangleStrips) {
    for (NSUInteger k = 0; k + 2 < n; k++) {
      uint32_t t[3] = {i[k + (k & 1)], i[k + 1 - (k & 1)], i[k + 2]}, three = 3;
      if (t[0] != t[1] && t[1] != t[2] && t[0] != t[2]) [index appendBytes:t length:12], [sizes appendBytes:&three length:4];
    }
    return index;
  }
  uint32_t side = _geometryType == MDLGeometryTypePoints ? 1 : _geometryType == MDLGeometryTypeLines ? 2 : _geometryType == MDLGeometryTypeQuads ? 4 : 3;
  if (_geometryType != MDLGeometryTypeVariableTopology) {
    sizes.length = n / side * 4;
    for (NSUInteger k = 0; k < n / side; k++) ((uint32_t *)sizes.mutableBytes)[k] = side;
    return [all subdataWithRange:NSMakeRange(0, n / side * side * 4)];
  }
  id<MDLMeshBuffer> faces = _topology.faceTopology;
  const uint8_t *f = [faces map].bytes;
  NSUInteger at = 0;
  for (NSUInteger k = 0; f && k < MIN(_topology.faceCount, faces.length); k++) {
    uint32_t c = f[k];
    if (at + c > n) break;
    [sizes appendBytes:&c length:4], at += c;
  }
  return [all subdataWithRange:NSMakeRange(0, at * 4)];
}
- (NSData *)_apxTriangles:(NSMutableData *)faces points:(NSUInteger)points {
  NSData *counts, *index = [self _apxFaces:&counts];
  const uint32_t *i = index.bytes, *c = counts.bytes;
  NSMutableData *all = [NSMutableData dataWithCapacity:index.length];
  for (uint32_t f = 0; f < counts.length / 4; i += c[f++])
    for (uint32_t k = 2; k < c[f]; k++) {
      uint32_t t[3] = {i[0], i[k - 1], i[k]};
      if (t[0] >= points || t[1] >= points || t[2] >= points) continue;
      [all appendBytes:t length:12];
      [faces appendBytes:&f length:4];
    }
  return all;
}
- (id<MDLMeshBuffer>)indexBufferAsIndexType:(MDLIndexBitDepth)type {
  if (type == _indexType) return _indexBuffer;
  NSData *all = [self _apxIndexes];
  NSUInteger size = type / 8, n = all.length / 4;
  if (size != 1 && size != 2 && size != 4) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:n * size];
  for (NSUInteger i = 0; i < n; i++) {
    uint32_t v = ((const uint32_t *)all.bytes)[i];
    if (size < 4 && v >> (size * 8)) { NSLog(@"MDLSubmesh: the index %u does not fit into %lu bits", v, (unsigned long)type); return nil; }
    if (size == 1) ((uint8_t *)d.mutableBytes)[i] = v; else if (size == 2) ((uint16_t *)d.mutableBytes)[i] = v; else ((uint32_t *)d.mutableBytes)[i] = v;
  }
  return [_indexBuffer.allocator ?: [MDLMeshBufferDataAllocator new] newBufferWithData:d type:MDLMeshBufferTypeIndex];
}
// UNDOCUMENTED: to triangles, strips, lines and points; four-sided faces only where all of them are.
- (instancetype)initWithMDLSubmesh:(MDLSubmesh *)o indexType:(MDLIndexBitDepth)type geometryType:(MDLGeometryType)geometry {
  if (!o) return nil;
  MDLSubmesh *made = o;
  if (geometry != o.geometryType) {
    NSData *counts, *faces = [o _apxFaces:&counts];
    made = ApxMDLSubmesh(o.name, faces, 0, geometry, o.material, counts, o.indexBuffer.allocator);
  }
  id<MDLMeshBuffer> b = [made indexBufferAsIndexType:type];
  if (!b) return nil;
  MDLSubmeshTopology *topology = made.topology;
  return [self initWithName:o.name indexBuffer:b indexCount:made.indexCount indexType:type geometryType:geometry material:o.material topology:topology];
}
- (NSString *)description { return [NSString stringWithFormat:@"<MDLSubmesh: %p; name = \"%@\"; %lu indexes of type %ld>", self, _name, (unsigned long)_indexCount, (long)_geometryType]; }
@end

typedef ApxPairs Table;
uint32_t *ApxPairsAt(ApxPairs *t, uint64_t key) {
  if (t->used * 2 >= t->room) {
    Table old = *t;
    t->room = MAX(1024, old.room * 2), t->key = ApxMDLRoom(t->room, 8), t->value = ApxMDLRoom(t->room, 4), t->used = 0;
    if (!t->key || !t->value) { free(t->key), free(t->value); *t = old; return NULL; }
    for (uint32_t i = 0; i < old.room; i++) if (old.key[i]) *ApxPairsAt(t, old.key[i] - 1) = old.value[i];
    free(old.key), free(old.value);
  }
  uint32_t i = (uint32_t)((key ^ key >> 31) * 0x9E3779B97F4A7C15ull >> 32) & (t->room - 1);
  while (t->key[i] && t->key[i] != key + 1) i = (i + 1) & (t->room - 1);
  if (!t->key[i]) t->key[i] = key + 1, t->value[i] = UINT32_MAX, t->used++;
  return t->value + i;
}
MDLSubmesh *ApxMDLSubmesh(NSString *name, NSData *indexes, NSUInteger points, MDLGeometryType type, MDLMaterial *material, NSData *counts, id<MDLMeshBufferAllocator> allocator) {
  const uint32_t *i = indexes.bytes, *c = counts.bytes;
  NSUInteger faces = counts.length / 4, all = indexes.length / 4, at = 0;
  NSMutableData *out = [NSMutableData new];
  MDLSubmeshTopology *topology;
  if (type == MDLGeometryTypeVariableTopology) {
    NSMutableData *sides = [NSMutableData dataWithLength:faces];
    for (NSUInteger f = 0; f < faces; f++) {
      if (c[f] > 255) return nil;  // a polygon with more sides has no number in the documentation's buffer
      ((uint8_t *)sides.mutableBytes)[f] = c[f];
    }
    [out appendData:indexes];
    topology = [MDLSubmeshTopology new], topology.faceTopology = [allocator ?: [MDLMeshBufferDataAllocator new] newBufferWithData:sides type:MDLMeshBufferTypeIndex], topology.faceCount = faces;
  } else if (type == MDLGeometryTypeQuads) {
    for (NSUInteger f = 0; f < faces; at += c[f++]) {
      uint32_t q[4];
      if (at + c[f] > all) break;
      if (c[f] == 4) memcpy(q, i + at, 16);
      else if (c[f] == 3) memcpy(q, i + at, 12), q[3] = q[2];  // a side without length, as at the poles of a sphere
      else return nil;
      [out appendBytes:q length:16];
    }
  } else if (type == MDLGeometryTypeLines) {
    Table seen = {0};
    for (NSUInteger f = 0; f < faces; at += c[f++]) for (uint32_t k = 0; at + c[f] <= all && k < (c[f] == 2 ? 1 : c[f] > 2 ? c[f] : 0); k++) {
      uint32_t line[2] = {i[at + k], i[at + (k + 1) % c[f]]}, *e = ApxPairsAt(&seen, apx_pair(line[0], line[1]));
      if (e && *e == UINT32_MAX && line[0] != line[1]) *e = 1, [out appendBytes:line length:8];
    }
    free(seen.key), free(seen.value);
  } else if (type == MDLGeometryTypePoints) {
    NSMutableIndexSet *seen = [NSMutableIndexSet new];
    for (NSUInteger k = 0; k < all; k++) if (![seen containsIndex:i[k]]) [seen addIndex:i[k]], [out appendBytes:i + k length:4];
  } else {
    NSMutableData *triangles = [NSMutableData new];
    for (NSUInteger f = 0; f < faces; at += c[f++]) for (uint32_t k = 2; at + c[f] <= all && k < c[f]; k++) { uint32_t t[3] = {i[at], i[at + k - 1], i[at + k]}; [triangles appendBytes:t length:12]; }
    if (type == MDLGeometryTypeTriangles) out = triangles;
    else {  // strips: as long as the next triangle has the side at the end; then two points twice, which make triangles without area
      const uint32_t *t = triangles.bytes;
      NSUInteger n = triangles.length / 12, length = 0;
      uint32_t a = 0, b = 0;
      for (NSUInteger k = 0; k < n; k++, t += 3) {
        // The side (a, b) is walked the other way by a neighbour on the same side of the surface, which way depends on where the strip is.
        uint32_t from = length & 1 ? b : a, to = length & 1 ? a : b, turn = 3;
        for (uint32_t s = 0; s < 3 && length; s++) if (t[s] == from && t[(s + 1) % 3] == to) turn = s;
        if (length && turn < 3) { uint32_t p = t[(turn + 2) % 3]; [out appendBytes:&p length:4]; a = b, b = p, length++; continue; }
        if (length) {  // the first triangle of a strip has to begin at an even place
          uint32_t join[3] = {b, b, t[0]}, odd = length & 1;
          [out appendBytes:join + !odd length:(2 + odd) * 4], length += 2 + odd;
        }
        [out appendBytes:t length:12], length += 3;
        a = t[1], b = t[2];
      }
    }
  }
  uint32_t most = 0;
  for (NSUInteger k = 0; k < out.length / 4; k++) most = MAX(most, ((const uint32_t *)out.bytes)[k]);
  MDLIndexBitDepth depth = most > 65535 || points > 65536 ? MDLIndexBitDepthUInt32 : MDLIndexBitDepthUInt16;
  NSUInteger count = out.length / 4;
  if (depth == MDLIndexBitDepthUInt16) {
    NSMutableData *small = [NSMutableData dataWithLength:count * 2];
    for (NSUInteger k = 0; k < count; k++) ((uint16_t *)small.mutableBytes)[k] = ((const uint32_t *)out.bytes)[k];
    out = small;
  }
  id<MDLMeshBuffer> b = [allocator ?: [MDLMeshBufferDataAllocator new] newBufferWithData:out type:MDLMeshBufferTypeIndex];
  return [[MDLSubmesh alloc] initWithName:name indexBuffer:b indexCount:count indexType:depth geometryType:type material:material topology:topology];
}

@implementation ApxMDLMaker
- (instancetype)init {
  if ((self = [super init])) _position = [NSMutableData new], _normal = [NSMutableData new], _uv = [NSMutableData new], _color = [NSMutableData new], _index = [NSMutableData new], _counts = [NSMutableData new];
  return self;
}
- (uint32_t)point:(V3)p normal:(V3)n uv:(V2)uv {
  V4 v[3] = {simd_make_float4(p, 1), simd_make_float4(n, 0), {uv.x, uv.y, 0, 1}};
  uint32_t i = (uint32_t)(_position.length / 16);
  [_position appendBytes:v length:16], [_normal appendBytes:v + 1 length:16], [_uv appendBytes:v + 2 length:16];
  return i;
}
- (void)face:(const uint32_t *)i count:(int)n { uint32_t c = n; [_index appendBytes:i length:n * 4], [_counts appendBytes:&c length:4]; }
// One buffer with all of a point side by side: position, normal, texture coordinates, color.
- (void)into:(MDLMesh *)mesh type:(MDLGeometryType)type name:(NSString *)name material:(MDLMaterial *)material {
  NSUInteger n = _position.length / 16;
  MDLVertexDescriptor *d = [MDLVertexDescriptor new];
  NSArray<NSData *> *all = @[_position, _normal, _uv, _color];
  NSArray<NSString *> *names = @[MDLVertexAttributePosition, MDLVertexAttributeNormal, MDLVertexAttributeTextureCoordinate, MDLVertexAttributeColor];
  static const MDLVertexFormat formats[] = {MDLVertexFormatFloat3, MDLVertexFormatFloat3, MDLVertexFormatFloat2, MDLVertexFormatFloat4};
  for (int k = 0; k < 4; k++) if (all[k].length == n * 16 && (n || k < 3)) [d addOrReplaceAttribute:[[MDLVertexAttribute alloc] initWithName:names[k] format:formats[k] offset:0 bufferIndex:0]];
  [d setPackedOffsets], [d setPackedStrides];
  NSUInteger stride = d.layouts[0].stride;
  NSMutableData *bytes = [NSMutableData dataWithLength:n * stride];
  for (int k = 0; k < 4; k++) {
    MDLVertexAttribute *a = [d attributeNamed:names[k]];
    if (a) for (NSUInteger i = 0; i < n; i++) memcpy((char *)bytes.mutableBytes + i * stride + a.offset, (const V4 *)all[k].bytes + i, ApxMDLSize(a.format));
  }
  id<MDLMeshBufferAllocator> allocator = mesh.allocator;
  mesh.vertexCount = 0, mesh.vertexBuffers = @[], mesh.vertexDescriptor = d;
  mesh.vertexBuffers = @[[allocator newBufferWithData:bytes type:MDLMeshBufferTypeVertex]], mesh.vertexCount = n;
  MDLSubmesh *s = _counts.length ? ApxMDLSubmesh(name, _index, n, type, material, _counts, allocator) : nil;
  if (_counts.length && !s) s = ApxMDLSubmesh(name, _index, n, MDLGeometryTypeTriangles, material, _counts, allocator);
  mesh.submeshes = s ? [NSMutableArray arrayWithObject:s] : [NSMutableArray new];
}
@end

// ---- Meshes ----
static id raise(NSString *what) { [NSException raise:NSInvalidArgumentException format:@"MDLMesh: %@", what]; return nil; }
@implementation MDLMesh {
  MDLAxisAlignedBoundingBox _box;
  BOOL _measured;
}
- (instancetype)init { return [self initWithBufferAllocator:nil]; }
- (instancetype)initWithBufferAllocator:(id<MDLMeshBufferAllocator>)allocator {
  if ((self = [super init])) _allocator = allocator ?: [MDLMeshBufferDataAllocator new], _vertexDescriptor = [MDLVertexDescriptor new], _vertexBuffers = @[], _submeshes = [NSMutableArray new];
  return self;
}
- (instancetype)initWithVertexBuffer:(id<MDLMeshBuffer>)buffer vertexCount:(NSUInteger)count descriptor:(MDLVertexDescriptor *)d submeshes:(NSArray<MDLSubmesh *> *)submeshes {
  return [self initWithVertexBuffers:buffer ? @[buffer] : @[] vertexCount:count descriptor:d submeshes:submeshes];
}
- (instancetype)initWithVertexBuffers:(NSArray<id<MDLMeshBuffer>> *)buffers vertexCount:(NSUInteger)count descriptor:(MDLVertexDescriptor *)d submeshes:(NSArray<MDLSubmesh *> *)submeshes {
  if ((self = [self initWithBufferAllocator:buffers.firstObject.allocator])) _vertexBuffers = [buffers copy] ?: @[], _vertexCount = count, _vertexDescriptor = [d copy] ?: [MDLVertexDescriptor new], _submeshes = [submeshes mutableCopy] ?: [NSMutableArray new];
  return self;
}
- (void)setVertexBuffers:(NSArray<id<MDLMeshBuffer>> *)b { _vertexBuffers = [b copy] ?: @[], _measured = NO; }
- (void)setVertexCount:(NSUInteger)n { _vertexCount = n, _measured = NO; }
- (void)setSubmeshes:(NSMutableArray<MDLSubmesh *> *)s { _submeshes = [s mutableCopy] ?: [NSMutableArray new]; }
- (id<MDLMeshBuffer>)_apxBuffer:(NSUInteger)i { id b = i < _vertexBuffers.count ? _vertexBuffers[i] : nil; return b == NSNull.null ? nil : b; }

// Where an attribute is: its first byte, how far the points are apart, and how many of them the buffer has.
- (MDLMeshBufferMap *)_apxFind:(MDLVertexAttribute *)a at:(char **)start stride:(NSUInteger *)stride count:(NSUInteger *)count {
  size_t size = ApxMDLSize(a.format);
  id<MDLMeshBuffer> b = size ? [self _apxBuffer:a.bufferIndex] : nil;
  NSUInteger length = b.length;
  if (!b || a.offset > length || length - a.offset < size) return nil;
  *stride = a.bufferIndex < _vertexDescriptor.layouts.count ? _vertexDescriptor.layouts[a.bufferIndex].stride : 0;
  if (!*stride) *stride = size;
  *count = MIN(_vertexCount, (length - a.offset - size) / *stride + 1);
  MDLMeshBufferMap *map = [b map];
  *start = (char *)map.bytes + a.offset;
  return map.bytes ? map : nil;
}
- (MDLVertexAttributeData *)vertexAttributeDataForAttributeNamed:(NSString *)name {
  MDLVertexAttribute *a = [_vertexDescriptor attributeNamed:name];
  char *start;
  NSUInteger stride, count;
  MDLMeshBufferMap *map = a ? [self _apxFind:a at:&start stride:&stride count:&count] : nil;
  if (!map) return nil;
  MDLVertexAttributeData *d = [MDLVertexAttributeData new];
  d.map = map, d.dataStart = start, d.stride = stride, d.format = a.format, d.bufferSize = [self _apxBuffer:a.bufferIndex].length - a.offset;
  return d;
}
- (MDLVertexAttributeData *)vertexAttributeDataForAttributeNamed:(NSString *)name asFormat:(MDLVertexFormat)format {
  MDLVertexAttributeData *d = [self vertexAttributeDataForAttributeNamed:name];
  size_t size = ApxMDLSize(format);
  if (!d || d.format == format) return d;
  NSMutableData *v = size ? [self _apxValues:name] : nil;
  if (!v) return nil;
  NSMutableData *made = [NSMutableData dataWithLength:_vertexCount * size];
  for (NSUInteger i = 0; i < _vertexCount; i++) ApxMDLWrite(format, (const float *)v.bytes + i * 4, (char *)made.mutableBytes + i * size);
  d.map = [[MDLMeshBufferMap alloc] initWithBytes:made.mutableBytes deallocator:^{ (void)made; }], d.dataStart = made.mutableBytes, d.stride = size, d.format = format, d.bufferSize = made.length;
  return d;
}
- (NSMutableData *)_apxValues:(NSString *)name {
  MDLVertexAttribute *a = [_vertexDescriptor attributeNamed:name];
  char *start;
  NSUInteger stride, count;
  if (_vertexCount > (NSUInteger)1 << 27) return nil;
  MDLMeshBufferMap *map = a ? [self _apxFind:a at:&start stride:&stride count:&count] : nil;
  if (!map) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:_vertexCount * 16];
  V4 *v = d.mutableBytes;
  for (NSUInteger i = 0; i < _vertexCount; i++) { v[i] = (V4){0, 0, 0, 1}; if (i < count) ApxMDLRead(a.format, start + i * stride, (float *)(v + i)); }
  return d;
}
- (void)_apxSet:(NSString *)name values:(const V4 *)v format:(MDLVertexFormat)otherwise {
  if (![_vertexDescriptor attributeNamed:name]) [self addAttributeWithName:name format:otherwise];
  MDLVertexAttribute *a = [_vertexDescriptor attributeNamed:name];
  size_t size = ApxMDLSize(a.format);
  id<MDLMeshBuffer> b = [self _apxBuffer:a.bufferIndex];
  NSUInteger stride = a.bufferIndex < _vertexDescriptor.layouts.count ? _vertexDescriptor.layouts[a.bufferIndex].stride : size, length = b.length;
  if (!size || !b || a.offset > length || length - a.offset < size) return;
  if (!stride) stride = size;
  NSMutableData *all = [NSMutableData dataWithBytes:[b map].bytes length:length];  // written as a whole, as the memory may be another's
  for (NSUInteger i = 0; i < MIN(_vertexCount, (length - a.offset - size) / stride + 1); i++) ApxMDLWrite(a.format, (const float *)(v + i), (char *)all.mutableBytes + a.offset + i * stride);
  [b fillData:all offset:0];
  if ([name isEqual:MDLVertexAttributePosition]) _measured = NO;
}
- (void)setVertexDescriptor:(MDLVertexDescriptor *)given {
  MDLVertexDescriptor *d = [given copy] ?: [MDLVertexDescriptor new];
  if (!_vertexCount || !_vertexBuffers.count) { _vertexDescriptor = d; return; }
  if ([d isEqual:_vertexDescriptor]) return;
  NSUInteger most = 0;
  for (MDLVertexAttribute *a in d.attributes) if (ApxMDLSize(a.format) && a.bufferIndex < 256) most = MAX(most, a.bufferIndex + 1);
  while (d.layouts.count < most) [d.layouts addObject:[MDLVertexBufferLayout new]];
  NSMutableArray<NSMutableData *> *all = [NSMutableArray new];
  for (NSUInteger i = 0; i < most; i++) {
    NSUInteger end = [d _apxEnd:i], stride = d.layouts[i].stride;
    if (stride < end) d.layouts[i].stride = stride = end;  // UNDOCUMENTED: a stride too small for a point grows
    if (stride > 65536 || _vertexCount * stride > (NSUInteger)2 << 30) raise(@"the layout has points that are too large");
    [all addObject:[NSMutableData dataWithLength:_vertexCount * stride]];
  }
  for (MDLVertexAttribute *a in d.attributes) {
    size_t size = ApxMDLSize(a.format);
    if (!size || a.bufferIndex >= most) continue;
    MDLVertexAttribute *old = [_vertexDescriptor attributeNamed:a.name];
    char *start = NULL, *to = (char *)all[a.bufferIndex].mutableBytes + a.offset;
    NSUInteger stride, count = 0, step = d.layouts[a.bufferIndex].stride;
    MDLMeshBufferMap *map = old ? [self _apxFind:old at:&start stride:&stride count:&count] : nil;
    if (!map) count = 0;
    for (NSUInteger i = 0; i < _vertexCount; i++) {
      V4 v = a.initializationValue;
      if (i < count && old.format == a.format) { memcpy(to + i * step, start + i * stride, size); continue; }
      if (i < count) ApxMDLRead(old.format, start + i * stride, (float *)&v);
      ApxMDLWrite(a.format, (const float *)&v, to + i * step);
    }
  }
  NSMutableArray *buffers = [NSMutableArray new];
  for (NSData *b in all) [buffers addObject:[_allocator newBufferWithData:b type:MDLMeshBufferTypeVertex]];
  _vertexBuffers = buffers, _vertexDescriptor = d;
}
- (BOOL)_apxRepeat:(const uint32_t *)from count:(NSUInteger)count {
  NSMutableArray *buffers = [NSMutableArray new];
  for (NSUInteger i = 0; i < _vertexBuffers.count; i++) {
    id<MDLMeshBuffer> b = [self _apxBuffer:i];
    NSUInteger stride = i < _vertexDescriptor.layouts.count ? _vertexDescriptor.layouts[i].stride : 0;
    if (!stride) stride = [_vertexDescriptor _apxEnd:i];
    if (!b || !stride) { [buffers addObject:(id)b ?: NSNull.null]; continue; }
    if (count > ((NSUInteger)2 << 30) / stride) return NO;
    NSMutableData *d = [NSMutableData dataWithLength:count * stride];
    const char *old = [b map].bytes;
    for (NSUInteger k = 0; k < count; k++) { NSUInteger at = (NSUInteger)from[k] * stride; if (at < b.length) memcpy((char *)d.mutableBytes + k * stride, old + at, MIN(stride, b.length - at)); }
    [buffers addObject:[b.allocator ?: _allocator newBufferWithData:d type:MDLMeshBufferTypeVertex]];
  }
  _vertexBuffers = buffers, _vertexCount = count, _measured = NO;
  return YES;
}
- (NSArray<NSData *> *)_apxTriangles { NSMutableArray *a = [NSMutableArray new]; for (MDLSubmesh *s in _submeshes) [a addObject:[s _apxTriangles:nil points:_vertexCount]]; return a; }
- (MDLAxisAlignedBoundingBox)boundingBox {
  if (!_measured) {
    _box = ApxNoBounds, _measured = YES;
    NSData *p = [self _apxValues:MDLVertexAttributePosition];
    for (NSUInteger i = 0; i < p.length / 16; i++) { V3 v = ((const V4 *)p.bytes)[i].xyz; if (isfinite(v.x + v.y + v.z)) ApxMDLJoin(&_box, v); }
  }
  return _box;
}
- (MDLAxisAlignedBoundingBox)_apxOwnBounds { return self.boundingBox; }

// ---- Attributes ----
- (void)addAttributeWithName:(NSString *)name format:(MDLVertexFormat)format { [self addAttributeWithName:name format:format type:name data:[NSData data] stride:0 time:0]; }
- (void)addAttributeWithName:(NSString *)name format:(MDLVertexFormat)format type:(NSString *)type data:(NSData *)data stride:(NSInteger)stride { [self addAttributeWithName:name format:format type:type data:data stride:stride time:0]; }
- (void)addAttributeWithName:(NSString *)name format:(MDLVertexFormat)format type:(NSString *)type data:(NSData *)data stride:(NSInteger)stride time:(NSTimeInterval)time {
  size_t size = ApxMDLSize(format);
  if (!name || !size || [_vertexDescriptor attributeNamed:name] || _vertexCount > ((NSUInteger)2 << 30) / size) return;
  if (stride < (NSInteger)size) stride = size;
  NSUInteger index = 0;  // the first buffer that holds nothing, which one that was removed has left, or else a new one
  while (index < _vertexBuffers.count && ([_vertexDescriptor _apxEnd:index] || [self _apxBuffer:index].length)) index++;
  NSMutableData *d = [NSMutableData dataWithLength:_vertexCount * size];
  for (NSUInteger i = 0; i < _vertexCount && i * stride + size <= data.length; i++) memcpy((char *)d.mutableBytes + i * size, (const char *)data.bytes + i * stride, size);
  MDLVertexAttribute *a = [[MDLVertexAttribute alloc] initWithName:name format:format offset:0 bufferIndex:index];
  a.time = time;
  [_vertexDescriptor addOrReplaceAttribute:a];
  while (_vertexDescriptor.layouts.count <= index) [_vertexDescriptor.layouts addObject:[MDLVertexBufferLayout new]];
  _vertexDescriptor.layouts[index].stride = size;
  NSMutableArray *buffers = [_vertexBuffers mutableCopy] ?: [NSMutableArray new];
  buffers[index] = [_allocator newBufferWithData:d type:MDLMeshBufferTypeVertex];
  _vertexBuffers = buffers;
}
- (void)removeAttributeNamed:(NSString *)name {  // UNDOCUMENTED: its bytes go too
  MDLVertexAttribute *a = [_vertexDescriptor attributeNamed:name];
  if (!a) return;
  MDLVertexDescriptor *d = [_vertexDescriptor copy];
  [d removeAttributeNamed:name];
  if (a.bufferIndex < d.layouts.count && ![d _apxEnd:a.bufferIndex]) d.layouts[a.bufferIndex].stride = 0;
  self.vertexDescriptor = d;
}
- (void)replaceAttributeNamed:(NSString *)name withData:(MDLVertexAttributeData *)data { [self _apxPut:name data:data anew:YES]; }
- (void)updateAttributeNamed:(NSString *)name withData:(MDLVertexAttributeData *)data { [self _apxPut:name data:data anew:NO]; }
- (void)_apxPut:(NSString *)name data:(MDLVertexAttributeData *)data anew:(BOOL)anew {
  size_t size = ApxMDLSize(data.format);
  if (!size || !data.dataStart || _vertexCount > (NSUInteger)1 << 27) return;
  NSMutableData *v = [NSMutableData dataWithLength:_vertexCount * 16];
  for (NSUInteger i = 0; i < _vertexCount; i++) { V4 x = {0, 0, 0, 1}; if (!data.bufferSize || i * data.stride + size <= data.bufferSize) ApxMDLRead(data.format, (const char *)data.dataStart + i * data.stride, (float *)&x); ((V4 *)v.mutableBytes)[i] = x; }
  if (anew) [self removeAttributeNamed:name];  // after its bytes were read, which can be the same ones
  [self _apxSet:name values:v.bytes format:data.format];
}
- (void)flipTextureCoordinatesInAttributeNamed:(NSString *)name {
  NSMutableData *v = [self _apxValues:name];
  if (!v) raise([NSString stringWithFormat:@"there is no attribute named %@", name]);
  for (NSUInteger i = 0; i < _vertexCount; i++) ((V4 *)v.mutableBytes)[i].y = 1 - ((V4 *)v.mutableBytes)[i].y;
  [self _apxSet:name values:v.bytes format:MDLVertexFormatFloat2];
}

// Submeshes with other indexes; `next` gives the new number for the corner k of all corners of the mesh that name a point.
- (void)_apxRenumber:(uint32_t (^)(NSUInteger corner, uint32_t old))next points:(NSUInteger)points {
  NSUInteger corner = 0;
  for (NSUInteger s = 0; s < _submeshes.count; s++) {
    MDLSubmesh *o = _submeshes[s];
    BOOL strip = o.geometryType == MDLGeometryTypeTriangleStrips;
    NSData *counts, *faces = [o _apxFaces:&counts];
    NSMutableData *index = [faces mutableCopy];
    uint32_t *i = index.mutableBytes;
    for (NSUInteger k = 0; k < index.length / 4; k++) { if (i[k] < points) i[k] = next(corner++, i[k]); else i[k] = 0; }
    MDLSubmesh *n = ApxMDLSubmesh(o.name, index, _vertexCount, strip ? MDLGeometryTypeTriangles : o.geometryType, o.material, counts, o.indexBuffer.allocator);
    MDLSubmeshTopology *t = o.topology;
    if (t && n) {
      if (!n.topology) n.topology = [MDLSubmeshTopology new];
      n.topology.holes = t.holes, n.topology.holeCount = t.holeCount;
    }
    if (n) _submeshes[s] = n;
  }
}
- (void)makeVerticesUnique { [self makeVerticesUniqueAndReturnError:NULL]; }
- (BOOL)makeVerticesUniqueAndReturnError:(NSError **)error {
  if (!_submeshes.count) return YES;  // no face shares a point with another
  NSMutableData *from = [NSMutableData new];
  NSUInteger points = _vertexCount;
  NSMutableArray *old = [_submeshes mutableCopy];
  [self _apxRenumber:^uint32_t(NSUInteger corner, uint32_t p) { [from appendBytes:&p length:4]; return (uint32_t)corner; } points:points];
  if ([self _apxRepeat:from.bytes count:from.length / 4]) return YES;
  _submeshes = old;
  if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadTooLargeError userInfo:@{NSLocalizedDescriptionKey: @"The mesh would be too large."}];
  return NO;
}

// ---- Normals and tangents ----
// The points at one place have one number, whatever else they have.
uint32_t *ApxMDLPlaces(const V4 *p, NSUInteger n, uint32_t *count) {
  uint32_t *where = ApxMDLRoom(n, 4), room = 1024;
  while (room < n * 2) room *= 2;
  uint32_t *table = ApxMDLRoom(room, 4);  // a point and one
  if (!where || !table) { free(where), free(table); return NULL; }
  *count = 0;
  for (uint32_t i = 0; i < n; i++) {
    V3 v = p[i].xyz + 0.f;  // no minus zero
    uint32_t b[3], h = 0;
    memcpy(b, &v, 12);
    for (int k = 0; k < 3; k++) h = (h ^ b[k]) * 0x9E3779B1u, h ^= h >> 15;
    uint32_t at = h & (room - 1);
    while (table[at] && memcmp(&(V3){p[table[at] - 1].x + 0.f, p[table[at] - 1].y + 0.f, p[table[at] - 1].z + 0.f}, &v, 12)) at = (at + 1) & (room - 1);
    if (!table[at]) table[at] = i + 1, where[i] = (*count)++;
    else where[i] = where[table[at] - 1];
  }
  free(table);
  return where;
}
- (void)addNormalsWithAttributeNamed:(NSString *)given creaseThreshold:(float)crease {
  NSString *name = given ?: MDLVertexAttributeNormal;
  NSData *positions = [self _apxValues:MDLVertexAttributePosition];
  if (!positions) { if (!_vertexCount || [_vertexDescriptor attributeNamed:MDLVertexAttributePosition]) return; raise(@"normals need positions"); }
  const V4 *p = positions.bytes;
  NSUInteger points = _vertexCount;
  // The normals of faces, with their areas as lengths, and the faces around each place.
  NSMutableData *normals = [NSMutableData new], *corners = [NSMutableData new];  // of faces; of each corner its face
  for (MDLSubmesh *s in _submeshes) {
    NSData *counts, *faces = [s _apxFaces:&counts];
    const uint32_t *i = faces.bytes, *c = counts.bytes;
    for (NSUInteger f = 0; f < counts.length / 4; i += c[f++]) {
      V4 n = {0, 0, 0, 0};
      for (uint32_t k = 2; k < c[f]; k++) if (i[0] < points && i[k - 1] < points && i[k] < points) n.xyz += simd_cross(p[i[k - 1]].xyz - p[i[0]].xyz, p[i[k]].xyz - p[i[0]].xyz);
      if (!isfinite(n.x + n.y + n.z)) n = (V4){0, 0, 0, 0};
      uint32_t face = (uint32_t)(normals.length / 16);
      [normals appendBytes:&n length:16];
      for (uint32_t k = 0; k < c[f]; k++) if (i[k] < points) [corners appendBytes:&face length:4];
    }
  }
  uint32_t places_ = 0, *where = ApxMDLPlaces(p, points, &places_), *first = ApxMDLRoom((size_t)places_ + 2, 4);
  NSUInteger all = corners.length / 4;
  uint32_t *around = ApxMDLRoom(all, 4), *owner = ApxMDLRoom(all, 4);
  V4 *sum = ApxMDLRoom(places_, 16);
  if (!where || !first || !around || !owner || !sum) { free(where), free(first), free(around), free(owner), free(sum); return; }
  __block NSUInteger seen = 0;
  NSMutableArray<MDLSubmesh *> *kept = [_submeshes mutableCopy];
  for (MDLSubmesh *s in kept) { NSData *counts, *faces = [s _apxFaces:&counts]; for (NSUInteger k = 0; k < faces.length / 4; k++) { uint32_t i = ((const uint32_t *)faces.bytes)[k]; if (i < points) owner[seen++] = i; } }
  const uint32_t *face = corners.bytes;
  const V4 *fn = normals.bytes;
  for (NSUInteger k = 0; k < all; k++) first[where[owner[k]] + 2]++, sum[where[owner[k]]] += fn[face[k]];
  for (uint32_t k = 2; k < places_ + 2; k++) first[k] += first[k - 1];
  for (NSUInteger k = 0; k < all; k++) around[first[where[owner[k]] + 1]++] = face[k];
  // Each corner takes the faces that are nearly parallel to its own; a point whose corners differ becomes several.
  NSMutableData *made = [NSMutableData new], *from = [NSMutableData new], *next = [NSMutableData new];  // normals; the point each was; the next one of the same point
  uint32_t *latest = ApxMDLRoom(points, 4), *number = ApxMDLRoom(all, 4);
  for (NSUInteger i = 0; i < points && latest; i++) latest[i] = UINT32_MAX;
  for (NSUInteger k = 0; k < all && latest && number; k++) {
    uint32_t w = where[owner[k]], a = first[w], b = first[w + 1];
    V3 own = apx_unit(fn[face[k]].xyz, (V3){0, 0, 0}), n = {0, 0, 0};
    if (b - a > 512) n = crease < 1 ? sum[w].xyz : own;  // so many faces around one place are smooth, or it would take too long
    else for (uint32_t j = a; j < b; j++) { V3 o = fn[around[j]].xyz; if (around[j] == face[k] || (crease < 1 && simd_dot(apx_unit(o, own), own) >= crease - 1e-4f)) n += o; }
    V4 v = simd_make_float4(apx_unit(n, simd_length_squared(own) > 0 ? own : (V3){0, 1, 0}), 0);
    uint32_t i = latest[owner[k]];
    while (i != UINT32_MAX && simd_distance_squared(((const V4 *)made.bytes)[i], v) > 1e-8f) i = ((const uint32_t *)next.bytes)[i];
    if (i == UINT32_MAX) i = (uint32_t)(made.length / 16), [made appendBytes:&v length:16], [from appendBytes:owner + k length:4], [next appendBytes:latest + owner[k] length:4], latest[owner[k]] = i;
    number[k] = i;
  }
  if (latest && number) {
    // Points keep their numbers where they can: the first of each point stays, the others come after all.
    NSUInteger more = 0, versions = from.length / 4;
    const uint32_t *f = from.bytes;
    uint32_t *final = ApxMDLRoom(versions, 4);
    NSMutableIndexSet *taken = [NSMutableIndexSet new];
    NSMutableData *repeat = [NSMutableData dataWithLength:points * 4], *values = [NSMutableData dataWithLength:points * 16];
    for (uint32_t i = 0; i < points; i++) ((uint32_t *)repeat.mutableBytes)[i] = i, ((V4 *)values.mutableBytes)[i] = (V4){0, 1, 0, 0};
    for (uint32_t i = 0; i < versions && final; i++) {
      if (![taken containsIndex:f[i]]) [taken addIndex:f[i]], final[i] = f[i], ((V4 *)values.mutableBytes)[f[i]] = ((const V4 *)made.bytes)[i];
      else final[i] = (uint32_t)(points + more++), [repeat appendBytes:f + i length:4], [values appendBytes:(const V4 *)made.bytes + i length:16];
    }
    if (final && (!more || [self _apxRepeat:repeat.bytes count:points + more])) {
      if (more) [self _apxRenumber:^uint32_t(NSUInteger corner, uint32_t old) { return final[number[corner]]; } points:points];
      [self _apxSet:name values:values.bytes format:MDLVertexFormatFloat3];
    }
    free(final);
  }
  free(where), free(first), free(around), free(owner), free(sum), free(latest), free(number);
}
// The directions in which the texture coordinates grow, for each point; and which way the second one goes.
- (void)_apxTangents:(NSString *)uvName normal:(NSString *)normalName tangent:(NSString *)tangentName bitangent:(NSString *)bitangentName upright:(BOOL)upright {
  NSData *ps = [self _apxValues:MDLVertexAttributePosition], *uvs = [self _apxValues:uvName], *ns = normalName ? [self _apxValues:normalName] : nil;
  if (!_vertexCount) return;
  if (!ps || !uvs) raise(@"tangents need positions and texture coordinates");
  if (normalName && !ns) [self addNormalsWithAttributeNamed:normalName creaseThreshold:0], ps = [self _apxValues:MDLVertexAttributePosition], uvs = [self _apxValues:uvName], ns = [self _apxValues:normalName];
  NSUInteger n = _vertexCount;
  const V4 *p = ps.bytes, *uv = uvs.bytes, *normal = ns.bytes;
  NSMutableData *a = [NSMutableData dataWithLength:n * 16], *b = [NSMutableData dataWithLength:n * 16], *flat = [NSMutableData dataWithLength:n * 16];
  V4 *s = a.mutableBytes, *t = b.mutableBytes, *up = flat.mutableBytes;
  for (NSData *d in [self _apxTriangles]) for (NSUInteger k = 0; k < d.length / 12; k++) {
    const uint32_t *i = (const uint32_t *)d.bytes + k * 3;
    V3 e = p[i[1]].xyz - p[i[0]].xyz, f = p[i[2]].xyz - p[i[0]].xyz, side = simd_cross(e, f);
    V2 u = uv[i[1]].xy - uv[i[0]].xy, v = uv[i[2]].xy - uv[i[0]].xy;
    float area = u.x * v.y - v.x * u.y;
    if (!isfinite(side.x + side.y + side.z + area)) continue;
    float sign = area < 0 ? -1 : 1;
    V4 along = simd_make_float4((e * v.y - f * u.y) * sign, 0), down = simd_make_float4((f * u.x - e * v.x) * sign, 0);  // longer for larger faces
    for (int c = 0; c < 3; c++) { up[i[c]] += simd_make_float4(side, 0); if (area) s[i[c]] += along, t[i[c]] += down; }
  }
  for (NSUInteger i = 0; i < n; i++) {
    V3 z = apx_unit(normal ? normal[i].xyz : up[i].xyz, (V3){0, 0, 1}), x = s[i].xyz, y = t[i].xyz;
    if (upright || normal) x -= z * simd_dot(z, x);
    x = apx_unit(x, apx_across(z)), y = apx_unit(y, simd_cross(z, x));
    s[i] = simd_make_float4(x, simd_dot(simd_cross(z, x), y) < 0 ? -1 : 1), t[i] = simd_make_float4(y, 0);
  }
  [self _apxSet:tangentName values:s format:bitangentName ? MDLVertexFormatFloat3 : MDLVertexFormatFloat4];
  if (bitangentName) [self _apxSet:bitangentName values:t format:MDLVertexFormatFloat3];
}
- (void)addTangentBasisForTextureCoordinateAttributeNamed:(NSString *)uv tangentAttributeNamed:(NSString *)tangent bitangentAttributeNamed:(NSString *)bitangent { [self _apxTangents:uv normal:nil tangent:tangent bitangent:bitangent upright:NO]; }
- (void)addTangentBasisForTextureCoordinateAttributeNamed:(NSString *)uv normalAttributeNamed:(NSString *)normal tangentAttributeNamed:(NSString *)tangent { [self _apxTangents:uv normal:normal tangent:tangent bitangent:nil upright:YES]; }
- (void)addOrthTanBasisForTextureCoordinateAttributeNamed:(NSString *)uv normalAttributeNamed:(NSString *)normal tangentAttributeNamed:(NSString *)tangent { [self _apxTangents:uv normal:normal tangent:tangent bitangent:nil upright:YES]; }

- (NSString *)description { return [NSString stringWithFormat:@"<MDLMesh: %p; name = \"%@\"; %lu points, %lu submeshes>", self, self.name, (unsigned long)_vertexCount, (unsigned long)_submeshes.count]; }
@end
