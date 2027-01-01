// The classes that an app fills in to say what it wants, with the defaults that the documentation gives. APX_NO_ARC
#import "Metal_Private.h"
#import <objc/runtime.h>
#include <float.h>
#include <stdlib.h>
#include <string.h>

void ApxMetalMisuse(NSString *what) {
  char *text = strdup([NSString stringWithFormat:@"Metal: %@", what].UTF8String);
  apx_log(text);
  apx_crash_message(text);
  abort();
}

// A copy of a descriptor: its texts and the descriptors and arrays in it are copied, what else it points to (textures, functions) is held.
static id copied(id from) {
  Class class = object_getClass(from);
  size_t head = class_getInstanceSize([NSObject class]), size = class_getInstanceSize(class);
  id to = [class alloc];
  memcpy((char *)to + head, (char *)from + head, size - head);
  for (Class c = class; c != [NSObject class]; c = class_getSuperclass(c)) {
    unsigned n = 0;
    Ivar *all = class_copyIvarList(c, &n);
    for (unsigned k = 0; k < n; k++) {
      const char *type = ivar_getTypeEncoding(all[k]);
      if (!type || type[0] != '@') continue;
      id *slot = (id *)((char *)to + ivar_getOffset(all[k])), value = *slot;
      BOOL own = [value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSDictionary class]] || [value respondsToSelector:@selector(_apxDescribes)];
      *slot = own ? [value copy] : [value retain];
    }
    free(all);
  }
  return to;
}
static void letGo(id object, Class last) {
  for (Class c = object_getClass(object); c != last; c = class_getSuperclass(c)) {
    unsigned n = 0;
    Ivar *all = class_copyIvarList(c, &n);
    for (unsigned k = 0; k < n; k++) {
      const char *type = ivar_getTypeEncoding(all[k]);
      if (type && type[0] == '@') [*(id *)((char *)object + ivar_getOffset(all[k])) release];
    }
    free(all);
  }
}
#define COMMON \
  - (void)_apxDescribes {} \
  - (id)copyWithZone:(NSZone *)zone { (void)zone; return copied(self); } \
  - (void)dealloc { letGo(self, [NSObject class]); [super dealloc]; }

// ---- The arrays of descriptors, whose elements are made when they are asked for ----
static id element(id array, NSMutableDictionary **items, Class kind, NSUInteger count, NSUInteger i, id put) {
  if (i >= count) ApxMetalMisuse([NSString stringWithFormat:@"%@: there is no element %lu, only %lu of them", object_getClass(array), (unsigned long)i, (unsigned long)count]);
  @synchronized (array) {
    if (!*items) *items = [NSMutableDictionary new];
    NSNumber *key = @(i);
    id item = put ? [put copy] : [(*items)[key] retain] ?: [kind new];
    (*items)[key] = item;
    return [item autorelease];
  }
}
#define ARRAY(name, kind, count) \
  @interface name () { NSMutableDictionary *_items; } @end \
  @implementation name \
  - (void)_apxDescribes {} \
  - (kind *)objectAtIndexedSubscript:(NSUInteger)i { return element(self, &_items, [kind class], count, i, nil); } \
  - (void)setObject:(kind *)item atIndexedSubscript:(NSUInteger)i { element(self, &_items, [kind class], count, i, item ?: [[kind new] autorelease]); } \
  - (id)copyWithZone:(NSZone *)zone { \
    name *a = [[self class] allocWithZone:zone]; \
    @synchronized (self) { for (NSNumber *k in _items) element(a, &a->_items, [kind class], count, k.unsignedIntegerValue, _items[k]); } \
    return a; \
  } \
  - (void)dealloc { [_items release]; [super dealloc]; } \
  @end
ARRAY(MTLRenderPassColorAttachmentDescriptorArray, MTLRenderPassColorAttachmentDescriptor, 8)
ARRAY(MTLRenderPassSampleBufferAttachmentDescriptorArray, MTLRenderPassSampleBufferAttachmentDescriptor, 4)
ARRAY(MTLPipelineBufferDescriptorArray, MTLPipelineBufferDescriptor, 31)
ARRAY(MTLVertexBufferLayoutDescriptorArray, MTLVertexBufferLayoutDescriptor, 31)
ARRAY(MTLVertexAttributeDescriptorArray, MTLVertexAttributeDescriptor, 31)
ARRAY(MTLRenderPipelineColorAttachmentDescriptorArray, MTLRenderPipelineColorAttachmentDescriptor, 8)
ARRAY(MTLBufferLayoutDescriptorArray, MTLBufferLayoutDescriptor, 31)
ARRAY(MTLAttributeDescriptorArray, MTLAttributeDescriptor, 31)
ARRAY(MTLBlitPassSampleBufferAttachmentDescriptorArray, MTLBlitPassSampleBufferAttachmentDescriptor, 4)
ARRAY(MTLComputePassSampleBufferAttachmentDescriptorArray, MTLComputePassSampleBufferAttachmentDescriptor, 4)

// ---- Resources ----
// The three modes are fields of the options: the cache in the lowest four bits, then the storage, then who watches for hazards.
#define OPTIONS \
  - (MTLResourceOptions)resourceOptions { return _cpuCacheMode | _storageMode << 4 | _hazardTrackingMode << 8; } \
  - (void)setResourceOptions:(MTLResourceOptions)o { _cpuCacheMode = o & 15; _storageMode = o >> 4 & 15; _hazardTrackingMode = o >> 8 & 3; }
@implementation MTLTextureDescriptor
COMMON OPTIONS
- (instancetype)init {
  if ((self = [super init])) {
    _textureType = MTLTextureType2D;
    _pixelFormat = MTLPixelFormatRGBA8Unorm;
    _width = _height = _depth = _mipmapLevelCount = _sampleCount = _arrayLength = 1;
    _allowGPUOptimizedContents = YES;
    _usage = MTLTextureUsageShaderRead;
    _swizzle = MTLTextureSwizzleChannelsDefault;
  }
  return self;
}
static NSUInteger levels(NSUInteger most) {
  NSUInteger n = 1;
  while (most >>= 1) n++;
  return n;
}
+ (MTLTextureDescriptor *)texture2DDescriptorWithPixelFormat:(MTLPixelFormat)format width:(NSUInteger)width height:(NSUInteger)height mipmapped:(BOOL)mipmapped {
  MTLTextureDescriptor *d = [[self new] autorelease];
  d.pixelFormat = format;
  d.width = width;
  d.height = height;
  d.mipmapLevelCount = mipmapped ? levels(MAX(width, height)) : 1;
  return d;
}
+ (MTLTextureDescriptor *)textureCubeDescriptorWithPixelFormat:(MTLPixelFormat)format size:(NSUInteger)size mipmapped:(BOOL)mipmapped {
  MTLTextureDescriptor *d = [self texture2DDescriptorWithPixelFormat:format width:size height:size mipmapped:mipmapped];
  d.textureType = MTLTextureTypeCube;
  return d;
}
+ (MTLTextureDescriptor *)textureBufferDescriptorWithPixelFormat:(MTLPixelFormat)format width:(NSUInteger)width resourceOptions:(MTLResourceOptions)options
                                                           usage:(MTLTextureUsage)usage {
  MTLTextureDescriptor *d = [self texture2DDescriptorWithPixelFormat:format width:width height:1 mipmapped:NO];
  d.textureType = MTLTextureTypeTextureBuffer;
  d.resourceOptions = options;
  d.usage = usage;
  return d;
}
@end
@implementation MTLSamplerDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) {
    _normalizedCoordinates = YES;
    _rAddressMode = _sAddressMode = _tAddressMode = MTLSamplerAddressModeClampToEdge;
    _lodMaxClamp = FLT_MAX;
    _maxAnisotropy = 1;
  }
  return self;
}
@end
@implementation MTLHeapDescriptor
COMMON OPTIONS
- (instancetype)init {
  if ((self = [super init])) _storageMode = MTLStorageModePrivate;
  return self;
}
@end

// ---- Passes ----
@implementation MTLRenderPassAttachmentDescriptor
COMMON
@end
@implementation MTLRenderPassColorAttachmentDescriptor
- (instancetype)init {
  if ((self = [super init])) {
    self.storeAction = MTLStoreActionStore;
    _clearColor = MTLClearColorMake(0, 0, 0, 1);
  }
  return self;
}
@end
@implementation MTLRenderPassDepthAttachmentDescriptor
- (instancetype)init {
  if ((self = [super init])) {
    self.loadAction = MTLLoadActionClear;
    _clearDepth = 1;
  }
  return self;
}
@end
@implementation MTLRenderPassStencilAttachmentDescriptor
- (instancetype)init {
  if ((self = [super init])) self.loadAction = MTLLoadActionClear;
  return self;
}
@end
@implementation MTLRenderPassSampleBufferAttachmentDescriptor
COMMON
@end
// A part that is never nil: made when it is first asked for, copied when it is set, and new again after nil.
#define PART(kind, name, setter) \
  - (kind *)name { return _##name ?: (_##name = [kind new]); } \
  - (void)setter:(kind *)value { kind *old = _##name; _##name = [value copy]; [old release]; }
#define HELD(kind, name) - (kind *)name { return _##name ?: (_##name = [kind new]); }
@interface MTLRenderPassDescriptor () {
  MTLSamplePosition _positions[8];
  NSUInteger _positionCount;
}
@end
@implementation MTLRenderPassDescriptor
COMMON
@synthesize depthAttachment = _depthAttachment, stencilAttachment = _stencilAttachment, colorAttachments = _colorAttachments,
            sampleBufferAttachments = _sampleBufferAttachments;
PART(MTLRenderPassDepthAttachmentDescriptor, depthAttachment, setDepthAttachment)
PART(MTLRenderPassStencilAttachmentDescriptor, stencilAttachment, setStencilAttachment)
HELD(MTLRenderPassColorAttachmentDescriptorArray, colorAttachments)
HELD(MTLRenderPassSampleBufferAttachmentDescriptorArray, sampleBufferAttachments)
+ (MTLRenderPassDescriptor *)renderPassDescriptor { return [[self new] autorelease]; }
- (void)setSamplePositions:(const MTLSamplePosition *)positions count:(NSUInteger)count {
  _positionCount = positions ? MIN(count, 8) : 0;
  if (_positionCount) memcpy(_positions, positions, _positionCount * sizeof *positions);
}
- (NSUInteger)getSamplePositions:(MTLSamplePosition *)positions count:(NSUInteger)count {
  if (positions) memcpy(positions, _positions, MIN(count, _positionCount) * sizeof *positions);
  return _positionCount;
}
@end
@implementation MTLBlitPassSampleBufferAttachmentDescriptor
COMMON
@end
@implementation MTLBlitPassDescriptor
COMMON
@synthesize sampleBufferAttachments = _sampleBufferAttachments;
HELD(MTLBlitPassSampleBufferAttachmentDescriptorArray, sampleBufferAttachments)
+ (MTLBlitPassDescriptor *)blitPassDescriptor { return [[self new] autorelease]; }
@end
@implementation MTLComputePassSampleBufferAttachmentDescriptor
COMMON
@end
@implementation MTLComputePassDescriptor
COMMON
@synthesize sampleBufferAttachments = _sampleBufferAttachments;
HELD(MTLComputePassSampleBufferAttachmentDescriptorArray, sampleBufferAttachments)
+ (MTLComputePassDescriptor *)computePassDescriptor { return [[self new] autorelease]; }
@end

// ---- Pipelines ----
@implementation MTLPipelineBufferDescriptor
COMMON
@end
@implementation MTLVertexBufferLayoutDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) _stepFunction = MTLVertexStepFunctionPerVertex, _stepRate = 1;
  return self;
}
@end
@implementation MTLVertexAttributeDescriptor
COMMON
@end
@implementation MTLVertexDescriptor
COMMON
@synthesize attributes = _attributes, layouts = _layouts;
HELD(MTLVertexAttributeDescriptorArray, attributes)
HELD(MTLVertexBufferLayoutDescriptorArray, layouts)
+ (MTLVertexDescriptor *)vertexDescriptor { return [[self new] autorelease]; }
- (void)reset {
  [_attributes release];
  [_layouts release];
  _attributes = nil;
  _layouts = nil;
}
@end
@implementation MTLRenderPipelineColorAttachmentDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) {
    _writeMask = MTLColorWriteMaskAll;
    _sourceRGBBlendFactor = _sourceAlphaBlendFactor = MTLBlendFactorOne;
  }
  return self;
}
@end
@implementation MTLRenderPipelineDescriptor
COMMON
@synthesize colorAttachments = _colorAttachments, vertexBuffers = _vertexBuffers, fragmentBuffers = _fragmentBuffers;
HELD(MTLRenderPipelineColorAttachmentDescriptorArray, colorAttachments)
HELD(MTLPipelineBufferDescriptorArray, vertexBuffers)
HELD(MTLPipelineBufferDescriptorArray, fragmentBuffers)
- (instancetype)init {
  if ((self = [super init])) {
    _rasterizationEnabled = YES;
    _rasterSampleCount = 1;
    // A client can fill in attributes directly on a fresh pipeline. The
    // copy setter still accepts an explicit nil for a vertex-ID-only shader.
    _vertexDescriptor = [MTLVertexDescriptor new];
  }
  return self;
}
- (NSUInteger)sampleCount { return _rasterSampleCount; }
- (void)setSampleCount:(NSUInteger)n { _rasterSampleCount = n; }
- (void)reset {
  letGo(self, [NSObject class]);
  size_t head = class_getInstanceSize([NSObject class]);
  memset((char *)self + head, 0, class_getInstanceSize(object_getClass(self)) - head);
  (void)[self init];
}
@end
@implementation MTLBufferLayoutDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) _stepFunction = MTLStepFunctionPerVertex, _stepRate = 1;
  return self;
}
@end
@implementation MTLAttributeDescriptor
COMMON
@end
@implementation MTLStageInputOutputDescriptor
COMMON
@synthesize attributes = _attributes, layouts = _layouts;
HELD(MTLAttributeDescriptorArray, attributes)
HELD(MTLBufferLayoutDescriptorArray, layouts)
+ (MTLStageInputOutputDescriptor *)stageInputOutputDescriptor { return [[self new] autorelease]; }
- (void)reset {
  [_attributes release];
  [_layouts release];
  _attributes = nil;
  _layouts = nil;
  _indexBufferIndex = 0;
  _indexType = MTLIndexTypeUInt16;
}
@end
@implementation MTLComputePipelineDescriptor
COMMON
@synthesize buffers = _buffers;
HELD(MTLPipelineBufferDescriptorArray, buffers)
- (void)reset {
  letGo(self, [NSObject class]);
  size_t head = class_getInstanceSize([NSObject class]);
  memset((char *)self + head, 0, class_getInstanceSize(object_getClass(self)) - head);
}
@end
@implementation MTLStencilDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) _stencilCompareFunction = MTLCompareFunctionAlways, _readMask = _writeMask = ~0u;
  return self;
}
@end
@implementation MTLDepthStencilDescriptor
COMMON
@synthesize backFaceStencil = _backFaceStencil, frontFaceStencil = _frontFaceStencil;
PART(MTLStencilDescriptor, backFaceStencil, setBackFaceStencil)
PART(MTLStencilDescriptor, frontFaceStencil, setFrontFaceStencil)
- (instancetype)init {
  if ((self = [super init])) _depthCompareFunction = MTLCompareFunctionAlways;
  return self;
}
@end
@implementation MTLArgumentDescriptor
COMMON
+ (MTLArgumentDescriptor *)argumentDescriptor { return [[self new] autorelease]; }
@end
@implementation MTLFunctionDescriptor
COMMON
+ (MTLFunctionDescriptor *)functionDescriptor { return [[self new] autorelease]; }
@end
@implementation MTLCompileOptions
COMMON
- (instancetype)init {
  if ((self = [super init])) _fastMathEnabled = YES, _mathMode = MTLMathModeFast, _languageVersion = MTLLanguageVersion3_1;
  return self;
}
@end

// ---- Command queues and buffers, counters, captures ----
@implementation MTLCommandBufferDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) _retainedReferences = YES;
  return self;
}
@end
@implementation MTLCommandQueueDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) _maxCommandBufferCount = 64;
  return self;
}
@end
@implementation MTLCounterSampleBufferDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) _label = @"";
  return self;
}
@end
@implementation MTLCaptureDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) _destination = MTLCaptureDestinationDeveloperTools;
  return self;
}
@end
@implementation MTLResidencySetDescriptor
COMMON
@end
@implementation MTLIndirectCommandBufferDescriptor
COMMON
- (instancetype)init {  // UNDOCUMENTED: that what was always the encoder's still is, unless an app says otherwise
  if ((self = [super init])) _inheritDepthStencilState = _inheritDepthBias = _inheritDepthClipMode = _inheritCullMode = _inheritFrontFacingWinding = _inheritTriangleFillMode = YES;
  return self;
}
@end
@implementation MTLBinaryArchiveDescriptor
COMMON
@end
@implementation MTLIOCommandQueueDescriptor
COMMON
- (instancetype)init {
  if ((self = [super init])) _priority = MTLIOPriorityNormal, _maxCommandBufferCount = 64;
  return self;
}
@end
@implementation MTLTextureViewDescriptor
COMMON
- (instancetype)init {  // UNDOCUMENTED: the ranges are empty until an app sets them
  if ((self = [super init])) _textureType = MTLTextureType2D, _swizzle = MTLTextureSwizzleChannelsDefault;
  return self;
}
@end
