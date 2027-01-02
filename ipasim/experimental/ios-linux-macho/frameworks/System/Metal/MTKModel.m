// Meshes of Model I/O in Metal's buffers. Model I/O is a library of its own that this one only loads when it has to make something of it.
#import <MetalKit/MetalKit.h>
#import "Metal_Private.h"

// UNDOCUMENTED: the texts of these; an app gets them from here only.
MTKModelError const MTKModelErrorDomain = @"MTKModelErrorDomain", MTKModelErrorKey = @"MTKModelErrorKey";
static id fail(NSError **error, NSString *text) {
  if (error) *error = [NSError errorWithDomain:MTKModelErrorDomain code:0 userInfo:@{NSLocalizedDescriptionKey: text, MTKModelErrorKey: text}];
  return nil;
}
static Class model(NSString *name) { return NSClassFromString(name) ?: (apx_kit_part_symbol("ModelIO", "_ApxModelIOHere", 1), NSClassFromString(name)); }

// ---- Memory ----
@interface ApxMeshZone : NSObject <MDLMeshBufferZone> {
 @public
  id<MTLBuffer> _buffer;
  NSUInteger _used;
}
@end
@implementation ApxMeshZone
@synthesize allocator = _allocator;
- (instancetype)initWith:(id<MTLBuffer>)buffer allocator:(MTKMeshBufferAllocator *)allocator { if ((self = [super init])) _buffer = buffer, _allocator = allocator; return self; }
- (NSUInteger)capacity { return _buffer.length; }
- (NSUInteger)_apxTake:(NSUInteger)length {  // where it begins; NSNotFound when there is no room
  @synchronized(self) {
    NSUInteger at = (_used + 255) & ~(NSUInteger)255;  // where a buffer of any kind may begin
    if (at > _buffer.length || _buffer.length - at < length) return NSNotFound;
    _used = at + length;
    return at;
  }
}
@end
@implementation MTKMeshBuffer
- (instancetype)_initApx:(id<MTLBuffer>)buffer offset:(NSUInteger)offset length:(NSUInteger)length type:(MDLMeshBufferType)type zone:(id<MDLMeshBufferZone>)zone allocator:(MTKMeshBufferAllocator *)allocator {
  if ((self = [super init])) _buffer = buffer, _offset = offset, _length = length, _type = type, _zone = zone, _allocator = allocator;
  return self;
}
- (void)fillData:(NSData *)data offset:(NSUInteger)offset { if (offset < _length) memcpy((char *)_buffer.contents + _offset + offset, data.bytes, MIN(data.length, _length - offset)); }
- (MDLMeshBufferMap *)map { id<MTLBuffer> keep = _buffer; return [[model(@"MDLMeshBufferMap") alloc] initWithBytes:(char *)_buffer.contents + _offset deallocator:^{ (void)keep; }]; }
- (id)copyWithZone:(NSZone *)zone { return [_allocator newBufferWithData:[NSData dataWithBytes:(char *)_buffer.contents + _offset length:_length] type:_type]; }
@end
@implementation MTKMeshBufferAllocator
- (instancetype)initWithDevice:(id<MTLDevice>)device { if (!device) [NSException raise:NSInvalidArgumentException format:@"MTKMeshBufferAllocator needs a device"]; if ((self = [super init])) _device = device; return self; }
- (id<MDLMeshBufferZone>)newZone:(NSUInteger)capacity { return [[ApxMeshZone alloc] initWith:[_device newBufferWithLength:MAX((NSUInteger)1, capacity) options:MTLResourceStorageModeShared] allocator:self]; }
- (id<MDLMeshBufferZone>)newZoneForBuffersWithSize:(NSArray<NSNumber *> *)sizes andType:(NSArray<NSNumber *> *)types {
  NSUInteger all = 0;
  for (NSNumber *n in sizes) all += (n.unsignedIntegerValue + 255) & ~(NSUInteger)255;
  return [self newZone:all];
}
- (id<MDLMeshBuffer>)newBuffer:(NSUInteger)length type:(MDLMeshBufferType)type { return [[MTKMeshBuffer alloc] _initApx:[_device newBufferWithLength:MAX((NSUInteger)1, length) options:MTLResourceStorageModeShared] offset:0 length:length type:type zone:nil allocator:self]; }
- (id<MDLMeshBuffer>)newBufferWithData:(NSData *)data type:(MDLMeshBufferType)type { id<MDLMeshBuffer> b = [self newBuffer:data.length type:type]; [b fillData:data offset:0]; return b; }
- (id<MDLMeshBuffer>)newBufferFromZone:(id<MDLMeshBufferZone>)zone length:(NSUInteger)length type:(MDLMeshBufferType)type {
  if (!zone) return [self newBuffer:length type:type];
  if (![(id)zone isKindOfClass:ApxMeshZone.class]) return nil;
  NSUInteger at = [(ApxMeshZone *)zone _apxTake:length];
  return at == NSNotFound ? nil : [[MTKMeshBuffer alloc] _initApx:((ApxMeshZone *)zone)->_buffer offset:at length:length type:type zone:zone allocator:self];
}
- (id<MDLMeshBuffer>)newBufferFromZone:(id<MDLMeshBufferZone>)zone data:(NSData *)data type:(MDLMeshBufferType)type { id<MDLMeshBuffer> b = [self newBufferFromZone:zone length:data.length type:type]; [b fillData:data offset:0]; return b; }
@end

// ---- Meshes ----
@implementation MTKSubmesh
- (instancetype)_initApx:(MDLSubmesh *)s of:(MTKMesh *)mesh error:(NSError **)error {
  static const int kinds[] = {MTLPrimitiveTypePoint, MTLPrimitiveTypeLine, MTLPrimitiveTypeTriangle, MTLPrimitiveTypeTriangleStrip, -1, -1};
  if (!(self = [super init])) return nil;
  if (s.geometryType < 0 || s.geometryType > 5 || kinds[s.geometryType] < 0) return fail(error, [NSString stringWithFormat:@"The submesh \"%@\" has faces that Metal cannot draw; make a submesh of triangles from it.", s.name]);
  MDLIndexBitDepth depth = s.indexType == MDLIndexBitDepthUInt32 ? MDLIndexBitDepthUInt32 : MDLIndexBitDepthUInt16;  // UNDOCUMENTED: bytes become 16 bits, which Metal has
  id<MDLMeshBuffer> b = [s indexBufferAsIndexType:depth];
  if (![(id)b isKindOfClass:MTKMeshBuffer.class]) return fail(error, [NSString stringWithFormat:@"The indexes of the submesh \"%@\" were not made with an MTKMeshBufferAllocator.", s.name]);
  if (b.length / (depth / 8) < s.indexCount) return fail(error, [NSString stringWithFormat:@"The submesh \"%@\" has fewer indexes than it says.", s.name]);
  _primitiveType = kinds[s.geometryType], _indexType = depth == MDLIndexBitDepthUInt32 ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16, _indexBuffer = (MTKMeshBuffer *)b, _indexCount = s.indexCount, _mesh = mesh, _name = [s.name copy] ?: @"";
  return self;
}
@end
@implementation MTKMesh
- (instancetype)initWithMesh:(MDLMesh *)mesh device:(id<MTLDevice>)device error:(NSError **)error {
  if (!(self = [super init])) return nil;
  if (!mesh || !device) return fail(error, mesh ? @"There is no device." : @"There is no mesh.");
  for (id b in mesh.vertexBuffers) if (b != NSNull.null && ![b isKindOfClass:MTKMeshBuffer.class]) return fail(error, @"The points of the mesh were not made with an MTKMeshBufferAllocator.");
  _vertexBuffers = [mesh.vertexBuffers copy], _vertexDescriptor = [mesh.vertexDescriptor copy], _vertexCount = mesh.vertexCount, _name = [mesh.name copy] ?: @"";
  NSMutableArray *all = [NSMutableArray new];
  for (MDLSubmesh *s in mesh.submeshes) { MTKSubmesh *m = [[MTKSubmesh alloc] _initApx:s of:self error:error]; if (!m) return nil; [all addObject:m]; }
  _submeshes = all;
  return self;
}
+ (NSArray<MTKMesh *> *)newMeshesFromAsset:(MDLAsset *)asset device:(id<MTLDevice>)device sourceMeshes:(NSArray<MDLMesh *> *__autoreleasing *)source error:(NSError **)error {
  NSMutableArray<MTKMesh *> *all = [NSMutableArray new];
  NSArray<MDLMesh *> *meshes = (NSArray<MDLMesh *> *)[asset childObjectsOfClass:model(@"MDLMesh")];
  for (MDLMesh *m in meshes) { MTKMesh *k = [[self alloc] initWithMesh:m device:device error:error]; if (!k) return nil; [all addObject:k]; }
  if (source) *source = meshes ?: @[];
  return all;
}
@end

// ---- Layouts ----
static const struct { MTLVertexFormat metal; MDLVertexFormat model; } Formats[] = {
#define ONE(T, N) {MTLVertexFormat##T##N, MDLVertexFormat##T##N}
#define FEW(T) ONE(T, ), ONE(T, 2), ONE(T, 3), ONE(T, 4)
#define NORMAL(T) ONE(T, Normalized), ONE(T, 2Normalized), ONE(T, 3Normalized), ONE(T, 4Normalized)
  FEW(UChar), FEW(Char), FEW(UShort), FEW(Short), FEW(UInt), FEW(Int), FEW(Half), FEW(Float), NORMAL(UChar), NORMAL(Char), NORMAL(UShort), NORMAL(Short), ONE(Int1010102, Normalized), ONE(UInt1010102, Normalized),
};
MDLVertexFormat MTKModelIOVertexFormatFromMetal(MTLVertexFormat f) { for (size_t i = 0; i < sizeof Formats / sizeof *Formats; i++) if (Formats[i].metal == f) return Formats[i].model; return MDLVertexFormatInvalid; }
MTLVertexFormat MTKMetalVertexFormatFromModelIO(MDLVertexFormat f) { for (size_t i = 0; i < sizeof Formats / sizeof *Formats; i++) if (Formats[i].model == f) return Formats[i].metal; return MTLVertexFormatInvalid; }

MDLVertexDescriptor *MTKModelIOVertexDescriptorFromMetal(MTLVertexDescriptor *d) { return MTKModelIOVertexDescriptorFromMetalWithError(d, NULL); }
// As many attributes and layouts as Metal has, so that the numbers are the same; the names are the app's to set, as documented.
MDLVertexDescriptor *MTKModelIOVertexDescriptorFromMetalWithError(MTLVertexDescriptor *d, NSError **error) {
  MDLVertexDescriptor *r = [model(@"MDLVertexDescriptor") new];
  NSMutableArray *attributes = [NSMutableArray new], *layouts = [NSMutableArray new];
  for (NSUInteger i = 0; i < 31; i++) {
    MTLVertexAttributeDescriptor *a = d.attributes[i];
    MDLVertexFormat f = MTKModelIOVertexFormatFromMetal(a.format);
    if (a.format != MTLVertexFormatInvalid && f == MDLVertexFormatInvalid) fail(error, [NSString stringWithFormat:@"The format of attribute %lu is not one of Model I/O's.", (unsigned long)i]);
    [attributes addObject:[[model(@"MDLVertexAttribute") alloc] initWithName:@"" format:f offset:a.offset bufferIndex:a.bufferIndex]];
    [layouts addObject:[[model(@"MDLVertexBufferLayout") alloc] initWithStride:d.layouts[i].stride]];
  }
  r.attributes = attributes, r.layouts = layouts;
  return r;
}
MTLVertexDescriptor *MTKMetalVertexDescriptorFromModelIO(MDLVertexDescriptor *d) { return MTKMetalVertexDescriptorFromModelIOWithError(d, NULL); }
MTLVertexDescriptor *MTKMetalVertexDescriptorFromModelIOWithError(MDLVertexDescriptor *d, NSError **error) {
  if (!d) return fail(error, @"There is no descriptor.");
  MTLVertexDescriptor *r = [MTLVertexDescriptor vertexDescriptor];
  NSUInteger i = 0;
  for (MDLVertexAttribute *a in d.attributes) {
    if (i >= 31) { fail(error, @"Metal has no more than 31 attributes."); break; }
    MTLVertexFormat f = MTKMetalVertexFormatFromModelIO(a.format);
    if (a.format != MDLVertexFormatInvalid && (f == MTLVertexFormatInvalid || a.bufferIndex >= 31)) fail(error, [NSString stringWithFormat:@"The attribute \"%@\" cannot be one of Metal's.", a.name]);
    else if (f != MTLVertexFormatInvalid) r.attributes[i].format = f, r.attributes[i].offset = a.offset, r.attributes[i].bufferIndex = a.bufferIndex;
    i++;
  }
  i = 0;
  for (MDLVertexBufferLayout *l in d.layouts) { if (i >= 31) break; if (l.stride) r.layouts[i].stride = l.stride; i++; }
  return r;
}
