// The device and what lies in its memory: buffers, textures, heaps, samplers. The memory is this process's, and what a shader or an app writes
// is seen by the other at once. DESIGN.md says when an app gets a device at all.
#import "Metal_Private.h"
#include <math.h>
#include <float.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

NSErrorDomain const MTLCommandBufferErrorDomain = @"MTLCommandBufferErrorDomain", MTLLibraryErrorDomain = @"MTLLibraryErrorDomain", MTLCounterErrorDomain = @"MTLCounterErrorDomain";
// GUESS: the texts of these; an app gets them from here only.
NSErrorUserInfoKey const MTLCommandBufferEncoderInfoErrorKey = @"MTLCommandBufferEncoderInfoErrorKey";
MTLCommonCounter const MTLCommonCounterTimestamp = @"timestamp";
MTLCommonCounterSet const MTLCommonCounterSetTimestamp = @"timestamp";

void apxg_gap(const char *what) { apx_gap(what); }
NSString *ApxText(const char *c) { return !c ? @"" : [NSString stringWithUTF8String:c] ?: [NSString stringWithCString:c encoding:NSISOLatin1StringEncoding] ?: @"?"; }
NSError *ApxMetalError(NSErrorDomain domain, NSInteger code, NSString *text) { return [NSError errorWithDomain:domain code:code userInfo:@{NSLocalizedDescriptionKey: text}]; }

// ---- Whether there is a device ----
// Every app gets one. What a compiled shader needs that is missing here is said by name when the app asks for the function (MTLShaders.m).
id<MTLDevice> MTLCreateSystemDefaultDevice(void) {
  static ApxDevice *device;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const char *wish = apx_param("metal");
    if (wish && !strcmp(wish, "off")) { apx_gap("Metal: there is no device, as --ios-metal off asked"); return; }
    device = [ApxDevice new];
  });
  return device;
}

static void side_by_side(int n, void (*work)(void *, int), void *context) {
  dispatch_apply((size_t)n, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t k) { work(context, (int)k); });
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wprotocol"  // the rest is in MTLShaders.m
@implementation ApxDevice {
  _Atomic NSInteger _allocated;
}
// In MTLMore.m
@dynamic counterSets, supportsRaytracing, supportsRaytracingFromRender, supportsPrimitiveMotionBlur, supportsDynamicLibraries, supportsRenderDynamicLibraries, supportsPlacementSparse,
  sparseTileSizeInBytes, maximumConcurrentCompilationTaskCount;
@synthesize shouldMaximizeConcurrentCompilation = _maximize;
- (instancetype)init {
  if ((self = [super init])) apxg_parallel = side_by_side;
  return self;
}
+ (ApxDevice *)shared { return (ApxDevice *)MTLCreateSystemDefaultDevice(); }
- (void)_apxAllocated:(NSInteger)bytes { _allocated += bytes; }
- (NSString *)name { return @"apksim software renderer"; }
- (MTLArchitecture *)architecture { return [MTLArchitecture new]; }
- (uint64_t)registryID { return 1; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p> name = %@", self.class, self, self.name]; }

// What is said to be there is what is done here: the oldest two families, whose features (no tessellation, no tile shading) these are. More than
// that works too, such as grids of threads that are no whole groups, but an app must not conclude from a family that all of it does.
- (BOOL)supportsFamily:(MTLGPUFamily)f { return f == MTLGPUFamilyApple1 || f == MTLGPUFamilyApple2 || f == MTLGPUFamilyCommon1; }
- (BOOL)supportsFeatureSet:(MTLFeatureSet)f {
  switch (f) {
    case MTLFeatureSet_iOS_GPUFamily1_v1: case MTLFeatureSet_iOS_GPUFamily2_v1: case MTLFeatureSet_iOS_GPUFamily1_v2: case MTLFeatureSet_iOS_GPUFamily2_v2: case MTLFeatureSet_iOS_GPUFamily1_v3:
    case MTLFeatureSet_iOS_GPUFamily2_v3: case MTLFeatureSet_iOS_GPUFamily1_v4: case MTLFeatureSet_iOS_GPUFamily2_v4: case MTLFeatureSet_iOS_GPUFamily1_v5: case MTLFeatureSet_iOS_GPUFamily2_v5: return YES;
    default: return NO;
  }
}
- (NSUInteger)maxThreadgroupMemoryLength { return 16352; }  // of the second family, as in Apple's table of limits
- (MTLSize)maxThreadsPerThreadgroup { return MTLSizeMake(512, 512, 512); }
- (NSUInteger)maxBufferLength { return 256 << 20; }
- (BOOL)supports32BitMSAA { return YES; }
- (BOOL)supports32BitFloatFiltering { return YES; }
- (BOOL)supportsPullModelInterpolation { return NO; }
- (BOOL)supportsShaderBarycentricCoordinates { return NO; }
- (BOOL)areBarycentricCoordsSupported { return NO; }
- (BOOL)areProgrammableSamplePositionsSupported { return YES; }
- (BOOL)areRasterOrderGroupsSupported { return NO; }
- (BOOL)supportsBCTextureCompression { return YES; }
- (BOOL)supportsQueryTextureLOD { return NO; }
- (MTLReadWriteTextureTier)readWriteTextureSupport { return MTLReadWriteTextureTier2; }
- (BOOL)supportsFunctionPointers { return NO; }
- (BOOL)supportsFunctionPointersFromRender { return NO; }
- (MTLArgumentBuffersTier)argumentBuffersSupport { return MTLArgumentBuffersTier2; }
- (NSUInteger)maxArgumentBufferSamplerCount { return 1024; }
- (NSUInteger)currentAllocatedSize { return (NSUInteger)_allocated; }
- (uint64_t)recommendedMaxWorkingSetSize { return 1ull << 30; }
- (BOOL)hasUnifiedMemory { return YES; }
- (BOOL)supportsTextureSampleCount:(NSUInteger)n { return n == 1 || n == 2 || n == 4; }
- (NSUInteger)minimumLinearTextureAlignmentForPixelFormat:(MTLPixelFormat)format { return 16; }
- (NSUInteger)minimumTextureBufferAlignmentForPixelFormat:(MTLPixelFormat)format { return 16; }
- (void)getDefaultSamplePositions:(MTLSamplePosition *)positions count:(NSUInteger)count {
  const float (*at)[2] = apxg_sample_positions((int)count);
  for (NSUInteger k = 0; k < count && (count == 1 || count == 2 || count == 4 || count == 8); k++) positions[k] = MTLSamplePositionMake(at[k][0], at[k][1]);
}
- (void)sampleTimestamps:(MTLTimestamp *)cpu gpuTimestamp:(MTLTimestamp *)gpu {
  *cpu = *gpu = ApxNow();
}
- (id<MTLCommandQueue>)newCommandQueue { return [[ApxCommandQueue alloc] initWithMax:64]; }
- (id<MTLCommandQueue>)newCommandQueueWithMaxCommandBufferCount:(NSUInteger)n { return [[ApxCommandQueue alloc] initWithMax:n]; }
- (id<MTLCommandQueue>)newCommandQueueWithDescriptor:(MTLCommandQueueDescriptor *)d { return [[ApxCommandQueue alloc] initWithMax:d.maxCommandBufferCount]; }

- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)n options:(MTLResourceOptions)o { return [[ApxBuffer alloc] initWithLength:n options:o memory:NULL heap:nil offset:0 done:nil]; }
- (id<MTLBuffer>)newBufferWithBytes:(const void *)bytes length:(NSUInteger)n options:(MTLResourceOptions)o {
  ApxBuffer *b = [[ApxBuffer alloc] initWithLength:n options:o memory:NULL heap:nil offset:0 done:nil];
  if (b) memcpy(b->_bytes, bytes, n);
  return b;
}
- (id<MTLBuffer>)newBufferWithBytesNoCopy:(void *)bytes length:(NSUInteger)n options:(MTLResourceOptions)o deallocator:(void (^)(void *, NSUInteger))done {
  if (!bytes) return nil;
  return [[ApxBuffer alloc] initWithLength:n options:o memory:bytes heap:nil offset:0 done:done ?: ^(void *p, NSUInteger l) {}];
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d {
  NSString *fault = ApxTextureFault(d);
  if (fault) ApxMetalMisuse(fault);
  return [[ApxTexture alloc] initWithDescriptor:d memory:NULL heap:nil offset:0];
}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d iosurface:(IOSurfaceRef)s plane:(NSUInteger)plane {
  NSString *fault = ApxTextureFault(d);
  const GxFormat *f = apxg_format((int)d.pixelFormat);
  if (!s) fault = fault ?: @"newTextureWithDescriptor:iosurface:plane: without a surface";
  if (!fault && (d.mipmapLevelCount != 1 || d.arrayLength != 1 || d.depth != 1 || d.sampleCount != 1 || d.textureType != MTLTextureType2D || f->block_w != 1)) fault = @"a texture over an IOSurface has two dimensions, one level and one sample";
  if (!fault && plane >= MAX(IOSurfaceGetPlaneCount(s), 1ul)) fault = @"newTextureWithDescriptor:iosurface:plane: the surface has no such plane";
  size_t row = fault ? 0 : IOSurfaceGetBytesPerRowOfPlane(s, plane);
  if (!fault && (d.width > IOSurfaceGetWidthOfPlane(s, plane) || d.height > IOSurfaceGetHeightOfPlane(s, plane) || d.width * f->bytes > row)) fault = @"a texture reaches beyond its IOSurface";
  if (fault) ApxMetalMisuse(fault);
  ApxTexture *t = [[ApxTexture alloc] initWithDescriptor:d bytes:IOSurfaceGetBaseAddressOfPlane(s, plane) row:row keeping:(__bridge id)s];
  t->_surface = (__bridge IOSurface *)s, t->_plane = plane;
  return t;
}
- (id<MTLTexture>)newSharedTextureWithDescriptor:(MTLTextureDescriptor *)d {
  apx_gap("MTLDevice newSharedTextureWithDescriptor: textures shared between processes");
  return nil;
}
- (id<MTLTexture>)newSharedTextureWithHandle:(MTLSharedTextureHandle *)handle { return nil; }
- (id<MTLHeap>)newHeapWithDescriptor:(MTLHeapDescriptor *)d {
  if (d.type == MTLHeapTypeSparse) { apx_gap("Metal: sparse heaps"); return nil; }
  return d.size ? [[ApxHeap alloc] initWithDescriptor:d] : nil;
}
- (MTLSizeAndAlign)heapBufferSizeAndAlignWithLength:(NSUInteger)n options:(MTLResourceOptions)o { return (MTLSizeAndAlign){(n + 255) & ~255ul, 256}; }
- (MTLSizeAndAlign)heapTextureSizeAndAlignWithDescriptor:(MTLTextureDescriptor *)d { return (MTLSizeAndAlign){([ApxTexture sizeFor:d] + 255) & ~255ul, 256}; }
- (id<MTLSamplerState>)newSamplerStateWithDescriptor:(MTLSamplerDescriptor *)d { return [[ApxSamplerState alloc] initWithDescriptor:d]; }
- (id<MTLFence>)newFence { return [NSClassFromString(@"ApxFence") new]; }
- (id<MTLSharedEvent>)newSharedEventWithHandle:(MTLSharedEventHandle *)handle { return handle._apxEvent; }
- (id<MTLEvent>)newEvent { return [ApxEvent new]; }
- (id<MTLSharedEvent>)newSharedEvent { return [ApxEvent new]; }
@end
#pragma clang diagnostic pop

// ---- Resources ----
@implementation ApxResource
@synthesize label = _label;
- (void)_apxOptions:(MTLResourceOptions)o size:(NSUInteger)size heap:(id<MTLHeap>)heap offset:(NSUInteger)offset {
  _options = o, _size = size, _heap = heap, _offset = offset;
  _purgeable = MTLPurgeableStateNonVolatile;
  if (!heap) [ApxDevice.shared _apxAllocated:(NSInteger)size];
}
- (void)dealloc {
  if (_heap && !_aliasable) [(ApxHeap *)_heap _apxGiveBack:_offset size:_size];
  if (!_heap) [ApxDevice.shared _apxAllocated:-(NSInteger)_size];
}
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (MTLCPUCacheMode)cpuCacheMode { return _options & 15; }
- (MTLStorageMode)storageMode { return _options >> 4 & 15; }
- (MTLHazardTrackingMode)hazardTrackingMode { return _options >> 8 & 3 ?: _heap ? MTLHazardTrackingModeUntracked : MTLHazardTrackingModeTracked; }
- (MTLResourceOptions)resourceOptions { return _options; }
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)state {  // nothing is ever purged
  MTLPurgeableState old = _purgeable;
  if (state != MTLPurgeableStateKeepCurrent) _purgeable = state;
  return old;
}
- (NSUInteger)allocatedSize { return _size; }
- (id<MTLHeap>)heap { return _heap; }
- (NSUInteger)heapOffset { return _offset; }
- (void)makeAliasable {
  if (!_heap || _aliasable) return;
  _aliasable = YES;
  [(ApxHeap *)_heap _apxGiveBack:_offset size:_size];
}
- (BOOL)isAliasable { return _aliasable; }
@end

@implementation ApxBuffer {
  void (^_done)(void *, NSUInteger);
}
- (instancetype)initWithLength:(NSUInteger)n options:(MTLResourceOptions)o memory:(void *)memory heap:(id<MTLHeap>)heap offset:(NSUInteger)offset done:(void (^)(void *, NSUInteger))done {
  if (!n || n > 1ul << 32) return nil;
  if (!(self = [super init])) return nil;
  _bytes = memory ?: calloc(1, n);
  if (!_bytes) return nil;
  _length = n;
  _done = [done copy];
  if (!heap) apxg_memory_add(_bytes, n);
  [self _apxOptions:o size:n heap:heap offset:offset];
  return self;
}
- (void)dealloc {
  if (self.heap || !_bytes) return;
  apxg_memory_remove(_bytes, _length);
  if (_done) _done(_bytes, _length); else free(_bytes);
}
- (void *)contents { return self.storageMode == MTLStorageModePrivate ? NULL : _bytes; }
- (NSUInteger)length { return _length; }
- (MTLGPUAddress)gpuAddress { return (uintptr_t)_bytes; }
- (void)addDebugMarker:(NSString *)marker range:(NSRange)range {}
- (void)removeAllDebugMarkers {}
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d offset:(NSUInteger)offset bytesPerRow:(NSUInteger)row {
  NSString *fault = ApxTextureFault(d);
  const GxFormat *f = apxg_format((int)d.pixelFormat);
  if (!fault && (d.mipmapLevelCount != 1 || d.arrayLength != 1 || d.depth != 1 || (d.textureType != MTLTextureType2D && d.textureType != MTLTextureTypeTextureBuffer))) fault = @"a texture over a buffer has two dimensions and one level";
  size_t all;
  if (!fault && (row < d.width * f->bytes || !ApxSpan(row, row, d.height, 0, 1, &all) || !ApxInside(offset, all, _length))) fault = @"a texture reaches beyond its buffer";
  if (fault) ApxMetalMisuse(fault);
  ApxTexture *t = [[ApxTexture alloc] initWithDescriptor:d bytes:_bytes + offset row:row keeping:self];
  t->_start = offset;
  return t;
}
@end

// ---- Textures ----
NSString *ApxTextureFault(MTLTextureDescriptor *d) {
  const GxFormat *f = apxg_format((int)d.pixelFormat);
  if (!f) return [NSString stringWithFormat:@"MTLTextureDescriptor: pixel format %lu is not supported", d.pixelFormat];
  if (!d.width || !d.height || !d.depth || !d.arrayLength || !d.mipmapLevelCount || !d.sampleCount) return @"MTLTextureDescriptor: a size of 0";
  NSUInteger most = d.textureType == MTLTextureType3D ? 2048 : d.textureType == MTLTextureTypeTextureBuffer ? 64 << 20 : 16384;
  if (d.width > most || d.height > most || d.depth > 2048 || d.arrayLength > 2048) return [NSString stringWithFormat:@"MTLTextureDescriptor: %lu x %lu x %lu, %lu in the array: more than the device allows", d.width, d.height, d.depth, d.arrayLength];
  NSUInteger levels = 1;
  for (NSUInteger n = MAX(MAX(d.width, d.height), d.depth); n >>= 1;) levels++;
  if (d.mipmapLevelCount > levels) return [NSString stringWithFormat:@"MTLTextureDescriptor: %lu levels, and there can be %lu", d.mipmapLevelCount, levels];
  BOOL samples = d.textureType == MTLTextureType2DMultisample || d.textureType == MTLTextureType2DMultisampleArray;
  if (samples != (d.sampleCount > 1)) return @"MTLTextureDescriptor: the number of samples does not go with the type";
  if (samples && ![ApxDevice.shared supportsTextureSampleCount:d.sampleCount]) return [NSString stringWithFormat:@"MTLTextureDescriptor: %lu samples are not supported", d.sampleCount];
  if ((d.textureType == MTLTextureTypeCube || d.textureType == MTLTextureTypeCubeArray) && d.width != d.height) return @"MTLTextureDescriptor: the faces of a cube are squares";
  if (f->block_w > 1 && d.usage & (MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget)) return @"MTLTextureDescriptor: a compressed texture cannot be written by the device";
  return nil;
}
static BOOL isPVRTC(const GxFormat *f) { return f->number >= 160 && f->number <= 167; }
static BOOL isASTC(const GxFormat *f) { return f->number >= 186 && f->number <= 236; }
size_t ApxBlocks(const GxFormat *f, size_t n, BOOL high) { size_t each = high ? f->block_h : f->block_w, k = (n + each - 1) / each; return isPVRTC(f) && k < 2 ? 2 : k; }
static NSUInteger lay(GxTexture *t, MTLTextureDescriptor *d) {  // where each level begins; the size of all
  BOOL cube = d.textureType == MTLTextureTypeCube || d.textureType == MTLTextureTypeCubeArray;
  t->format = apxg_format((int)d.pixelFormat);
  t->type = (uint8_t)d.textureType, t->levels = (uint8_t)d.mipmapLevelCount, t->samples = (uint8_t)d.sampleCount;
  t->width = (uint32_t)d.width, t->height = (uint32_t)d.height, t->depth = (uint32_t)d.depth, t->slices = (uint32_t)d.arrayLength * (cube ? 6 : 1);
  MTLTextureSwizzleChannels s = d.swizzle;
  t->swizzle[0] = (uint8_t)s.red, t->swizzle[1] = (uint8_t)s.green, t->swizzle[2] = (uint8_t)s.blue, t->swizzle[3] = (uint8_t)s.alpha;
  t->swizzled = t->swizzle[0] != 2 || t->swizzle[1] != 3 || t->swizzle[2] != 4 || t->swizzle[3] != 5;
  NSUInteger at = 0;
  for (unsigned l = 0; l < t->levels; l++) {
    size_t w = ApxBlocks(t->format, apxg_mip(t->width, l), NO), h = ApxBlocks(t->format, apxg_mip(t->height, l), YES);
    t->level[l].row = (w * t->format->bytes * t->samples + 15) & ~15ul;
    t->level[l].image = t->level[l].row * h;
    t->level[l].data = (uint8_t *)at;
    at += t->level[l].image * (t->type == GX_3D ? apxg_mip(t->depth, l) : t->slices);
  }
  return at;
}
@implementation ApxTexture
+ (NSUInteger)sizeFor:(MTLTextureDescriptor *)d { GxTexture t; return lay(&t, d); }
- (instancetype)initWithDescriptor:(MTLTextureDescriptor *)d memory:(void *)memory heap:(id<MTLHeap>)heap offset:(NSUInteger)offset {
  if (!(self = [super init])) return nil;
  _shape = [d copy];
  NSUInteger size = lay(&_gx, d);
  if (!memory) memory = _memory = calloc(1, size);
  if (!memory) return nil;
  for (int l = 0; l < _gx.levels; l++) _gx.level[l].data += (uintptr_t)memory;
  if (_gx.format->block_w > 1) {
    MTLTextureDescriptor *plain = [d copy];
    plain.pixelFormat = [self _apxPlainFormat];
    _plainMemory = calloc(1, lay(&_plain, plain));
    if (!_plainMemory) return nil;
    for (int l = 0; l < _plain.levels; l++) _plain.level[l].data += (uintptr_t)_plainMemory;
  }
  _handle = _plainMemory ? apxg_handle(&_plain) : apxg_handle(&_gx);
  [self _apxOptions:d.resourceOptions size:size heap:heap offset:offset];
  return self;
}
- (instancetype)initWithDescriptor:(MTLTextureDescriptor *)d bytes:(void *)bytes row:(NSUInteger)row keeping:(id)owner {
  if (!(self = [super init])) return nil;
  _shape = [d copy];
  lay(&_gx, d);
  _gx.level[0].data = bytes, _gx.level[0].row = _row = row, _gx.level[0].image = row * ((d.height + _gx.format->block_h - 1) / _gx.format->block_h);
  _keeps = owner;
  _handle = apxg_handle(&_gx);
  [self _apxOptions:[owner isKindOfClass:ApxResource.class] ? ((ApxResource *)owner)->_options : d.resourceOptions size:0 heap:nil offset:0];
  return self;
}
- (void)dealloc { apxg_handle_free(_handle); free(_memory); free(_plainMemory); }
- (MTLPixelFormat)_apxPlainFormat {
  int n = _gx.format->number, plain = apxg_block_plain(n);
  if (plain) return (MTLPixelFormat)plain;
  if (n >= 222) return MTLPixelFormatRGBA16Float;
  return (isPVRTC(_gx.format) ? n & 1 : n <= 200) ? MTLPixelFormatRGBA8Unorm_sRGB : MTLPixelFormatRGBA8Unorm;
}
- (void)_apxDecode:(MTLRegion)r level:(NSUInteger)l slice:(NSUInteger)slice {
  const GxFormat *f = _gx.format;
  if (!_plain.format || !r.size.width || !r.size.height) return;
  unsigned level = (unsigned)l;
  NSUInteger w = apxg_mip(_gx.width, level), h = apxg_mip(_gx.height, level), x = r.origin.x / f->block_w * f->block_w, y = r.origin.y / f->block_h * f->block_h;
  for (NSUInteger z = 0; z < r.size.depth; z++) {
    MTLOrigin o = MTLOriginMake(x, y / f->block_h, r.origin.z + z);
    if (isPVRTC(f)) {  // a word has a say in the pixels around it
      apx_pvrtc_decode([self _apxAt:MTLOriginMake(0, 0, o.z) level:l slice:slice], (int)w, (int)h, f->block_w == 8, f->number < 164, apxg_texel(&_plain, level, 0, 0, (uint32_t)(_gx.type == GX_3D ? o.z : slice), 0), _plain.level[l].row);
    } else {
      int wide = (int)(MIN(w, r.origin.x + r.size.width) - x), high = (int)(MIN(h, r.origin.y + r.size.height) - y);
      const uint8_t *from = [self _apxAt:o level:l slice:slice];
      uint8_t *to = apxg_texel(&_plain, level, (uint32_t)x, (uint32_t)y, (uint32_t)(_gx.type == GX_3D ? o.z : slice), 0);
      if (!isASTC(f)) apxg_unblock(f, from, _gx.level[l].row, wide, high, to, _plain.level[l].row);
      else if (f->number >= 222) apx_astc_decode_half(from, _gx.level[l].row, f->block_w, f->block_h, wide, high, to, _plain.level[l].row);
      else apx_astc_decode(from, _gx.level[l].row, f->block_w, f->block_h, wide, high, f->number <= 200, to, _plain.level[l].row);  // HDR in a format without it is an error's colour
    }
  }
}
- (MTLTextureType)textureType { return _shape.textureType; }
- (MTLPixelFormat)pixelFormat { return _shape.pixelFormat; }
- (NSUInteger)width { return _shape.width; }
- (NSUInteger)height { return _shape.height; }
- (NSUInteger)depth { return _shape.depth; }
- (NSUInteger)mipmapLevelCount { return _shape.mipmapLevelCount; }
- (NSUInteger)arrayLength { return _shape.arrayLength; }
- (NSUInteger)sampleCount { return _shape.sampleCount; }
- (MTLTextureUsage)usage { return _shape.usage; }
- (BOOL)isFramebufferOnly { return _framebufferOnly; }
- (BOOL)allowGPUOptimizedContents { return _shape.allowGPUOptimizedContents; }
- (BOOL)isShareable { return NO; }
- (MTLTextureSwizzleChannels)swizzle { return _shape.swizzle; }
- (IOSurfaceRef)iosurface { return (__bridge IOSurfaceRef)_surface; }
- (NSUInteger)iosurfacePlane { return _plane; }
- (id<MTLTexture>)parentTexture { return [_keeps isKindOfClass:ApxTexture.class] ? _keeps : nil; }
- (NSUInteger)parentRelativeLevel { return _parentLevel; }
- (NSUInteger)parentRelativeSlice { return _parentSlice; }
- (id<MTLBuffer>)buffer { return [_keeps isKindOfClass:ApxBuffer.class] ? _keeps : nil; }
- (NSUInteger)bufferOffset { return _start; }
- (NSUInteger)bufferBytesPerRow { return self.buffer ? _row : 0; }
- (id<MTLResource>)rootResource { return [_keeps isKindOfClass:ApxResource.class] ? _keeps : nil; }
- (MTLSharedTextureHandle *)newSharedTextureHandle { return nil; }
- (NSUInteger)firstMipmapInTail { return 0; }
- (NSUInteger)tailSizeInBytes { return 0; }
- (MTLTextureCompressionType)compressionType { return _shape.compressionType; }
- (MTLResourceID)gpuResourceID { return (MTLResourceID){_handle}; }

- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)format {
  return [self newTextureViewWithPixelFormat:format textureType:self.textureType levels:NSMakeRange(0, _gx.levels) slices:NSMakeRange(0, _gx.slices)];
}
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)format textureType:(MTLTextureType)type levels:(NSRange)levels slices:(NSRange)slices {
  return [self newTextureViewWithPixelFormat:format textureType:type levels:levels slices:slices swizzle:MTLTextureSwizzleChannelsDefault];
}
- (id<MTLTexture>)newTextureViewWithPixelFormat:(MTLPixelFormat)number textureType:(MTLTextureType)type levels:(NSRange)levels slices:(NSRange)slices swizzle:(MTLTextureSwizzleChannels)swizzle {
  const GxFormat *f = apxg_format((int)number);
  BOOL part = _gx.format->depth && _gx.format->stencil && (number == MTLPixelFormatX32_Stencil8 || number == MTLPixelFormatX24_Stencil8);
  if (!f || (f->bytes != _gx.format->bytes && !part) || f->block_w != _gx.format->block_w) ApxMetalMisuse([NSString stringWithFormat:@"newTextureViewWithPixelFormat: format %lu does not go with %lu", number, self.pixelFormat]);
  if (!levels.length || !ApxInside(levels.location, levels.length, _gx.levels) || !slices.length || !ApxInside(slices.location, slices.length, _gx.slices)) ApxMetalMisuse(@"newTextureViewWithPixelFormat: levels or slices that the texture does not have");
  MTLTextureDescriptor *d = [_shape copy];
  BOOL cube = type == MTLTextureTypeCube || type == MTLTextureTypeCubeArray;
  if (cube && slices.length % 6) ApxMetalMisuse(@"newTextureViewWithPixelFormat: a cube has six slices");
  d.pixelFormat = number;
  d.textureType = type;
  d.width = apxg_mip(_gx.width, (unsigned)levels.location), d.height = apxg_mip(_gx.height, (unsigned)levels.location), d.depth = apxg_mip(_gx.depth, (unsigned)levels.location);
  d.mipmapLevelCount = levels.length;
  d.arrayLength = cube ? slices.length / 6 : slices.length;
  d.swizzle = swizzle;
  ApxTexture *t = [[ApxTexture alloc] initWithDescriptor:d bytes:NULL row:0 keeping:self];
  for (NSUInteger l = 0; l < levels.length; l++) {
    t->_gx.level[l] = _gx.level[l + levels.location];
    t->_gx.level[l].data += t->_gx.level[l].image * slices.location;
  }
  if (_plain.format) {
    GxTexture plain = t->_gx;
    plain.format = apxg_format((int)[t _apxPlainFormat]);
    if (plain.format->bytes != _plain.format->bytes || plain.format->kind != _plain.format->kind) ApxMetalMisuse(@"newTextureViewWithPixelFormat: a view of blocks that mean something else");
    for (NSUInteger l = 0; l < levels.length; l++) {
      plain.level[l] = _plain.level[l + levels.location];
      plain.level[l].data += plain.level[l].image * slices.location;
    }
    t->_plain = plain;
    apxg_handle_free(t->_handle);
    t->_handle = apxg_handle(&t->_plain);
  }
  t->_parentLevel = levels.location, t->_parentSlice = slices.location;
  t->_row = 0;
  t->_drawable = _drawable, t->_surface = _surface, t->_plane = _plane;
  t.label = self.label;
  return t;
}
- (id<MTLTexture>)newTextureViewWithDescriptor:(MTLTextureViewDescriptor *)d {
  if (d.minLOD > 0) apx_gap("Metal: the minLOD of a texture view");
  return [self newTextureViewWithPixelFormat:d.pixelFormat textureType:d.textureType levels:d.levelRange slices:d.sliceRange swizzle:d.swizzle];
}
- (void)_apxCheck:(MTLRegion)r level:(NSUInteger)level slice:(NSUInteger)slice {
  if (level >= _gx.levels || slice >= _gx.slices || !ApxInside(r.origin.x, r.size.width, apxg_mip(_gx.width, (unsigned)level)) || !ApxInside(r.origin.y, r.size.height, apxg_mip(_gx.height, (unsigned)level)) ||
      !ApxInside(r.origin.z, r.size.depth, apxg_mip(_gx.depth, (unsigned)level)))
    ApxMetalMisuse([NSString stringWithFormat:@"a region of a texture lies outside of it (%lu x %lu at %lu, %lu, level %lu, slice %lu)", r.size.width, r.size.height, r.origin.x, r.origin.y, level, slice]);
}
- (uint8_t *)_apxAt:(MTLOrigin)o level:(NSUInteger)l slice:(NSUInteger)slice {
  return _gx.level[l].data + _gx.level[l].image * (_gx.type == GX_3D ? o.z : slice) + _gx.level[l].row * o.y + o.x / _gx.format->block_w * _gx.format->bytes * _gx.samples;
}
// Copies rows of pixels, or of blocks, out of the texture or into it.
- (void)_apxCopy:(uint8_t *)bytes row:(NSUInteger)row image:(NSUInteger)image region:(MTLRegion)r level:(NSUInteger)level slice:(NSUInteger)slice in:(BOOL)in {
  [self _apxCheck:r level:level slice:slice];
  const GxFormat *f = _gx.format;
  size_t wide = ApxBlocks(f, r.size.width, NO) * f->bytes * _gx.samples, high = ApxBlocks(f, r.size.height, YES);
  if (isPVRTC(f)) {  // its words have an order of their own: only a whole level can be copied, whatever is said of rows
    if (r.origin.x || r.origin.y || r.size.width != apxg_mip(_gx.width, (unsigned)level) || r.size.height != apxg_mip(_gx.height, (unsigned)level)) ApxMetalMisuse(@"a part of a texture in PVRTC cannot be copied");
    row = wide;
  }
  for (NSUInteger z = 0; z < r.size.depth; z++) for (size_t y = 0; y < high; y++) {
    uint8_t *own = [self _apxAt:MTLOriginMake(r.origin.x, r.origin.y / f->block_h + y, r.origin.z + z) level:level slice:slice];
    uint8_t *other = bytes + image * z + row * y;
    if (in) memcpy(own, other, wide); else memcpy(other, own, wide);
  }
  if (in) [self _apxDecode:r level:level slice:slice];
}
- (void)replaceRegion:(MTLRegion)r mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row bytesPerImage:(NSUInteger)image {
  [self _apxCopy:(uint8_t *)bytes row:row image:image region:r level:level slice:slice in:YES];
}
- (void)replaceRegion:(MTLRegion)r mipmapLevel:(NSUInteger)level withBytes:(const void *)bytes bytesPerRow:(NSUInteger)row {
  [self _apxCopy:(uint8_t *)bytes row:row image:0 region:r level:level slice:0 in:YES];
}
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row bytesPerImage:(NSUInteger)image fromRegion:(MTLRegion)r mipmapLevel:(NSUInteger)level slice:(NSUInteger)slice {
  [self _apxCopy:bytes row:row image:image region:r level:level slice:slice in:NO];
}
- (void)getBytes:(void *)bytes bytesPerRow:(NSUInteger)row fromRegion:(MTLRegion)r mipmapLevel:(NSUInteger)level { [self _apxCopy:bytes row:row image:0 region:r level:level slice:0 in:NO]; }
@end

// ---- Samplers ----
@implementation ApxSamplerState {
  NSString *_label;
  NSMutableDictionary<NSNumber *, ApxSamplerState *> *_others;
}
- (instancetype)initWithDescriptor:(MTLSamplerDescriptor *)d {
  if (!(self = [super init])) return nil;
  static const uint8_t modes[] = {0, 1, 2, 3, 4, 5};  // MTLSamplerAddressMode has the order of gpu_sample.c
#define MODE(m) ((m) < 6 ? modes[m] : 0)
  _gx = (GxSampler){.min = d.minFilter, .mag = d.magFilter, .mip = d.mipFilter, .wrap = {MODE(d.sAddressMode), MODE(d.tAddressMode), MODE(d.rAddressMode)}, .border = d.borderColor, .compare = d.compareFunction,
                    .pixels = !d.normalizedCoordinates, .lod_bias = fminf(fmaxf(d.lodBias, -16), 15.999f), .lod_min = d.lodMinClamp, .lod_max = d.lodMaxClamp};
  _label = [d.label copy];
  _handle = apxg_handle(&_gx);
  return self;
}
- (void)dealloc { apxg_handle_free(_handle); }
- (uint64_t)_apxHandleFrom:(float)least to:(float)most {
  if (least <= _gx.lod_min && most >= _gx.lod_max) return _handle;
  uint32_t a, b;
  memcpy(&a, &least, 4), memcpy(&b, &most, 4);
  @synchronized (self) {
    ApxSamplerState *s = _others[@((uint64_t)a << 32 | b)];
    if (!s) {
      s = [[ApxSamplerState alloc] initWithDescriptor:[MTLSamplerDescriptor new]];
      s->_gx = _gx;
      s->_gx.lod_min = least, s->_gx.lod_max = most;
      if (!_others) _others = [NSMutableDictionary new];
      _others[@((uint64_t)a << 32 | b)] = s;
    }
    return s->_handle;
  }
}
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _label; }
- (MTLResourceID)gpuResourceID { return (MTLResourceID){_handle}; }
@end

// ---- Heaps ----
@implementation ApxHeap {
  MTLHeapDescriptor *_shape;
  uint8_t *_memory;
  NSMutableArray<NSValue *> *_used;  // ranges, in order
}
@synthesize label = _label;
- (instancetype)initWithDescriptor:(MTLHeapDescriptor *)d {
  if (!(self = [super init])) return nil;
  _shape = [d copy];
  _memory = aligned_alloc(256, (d.size + 255) & ~255ul);
  if (!_memory) return nil;
  memset(_memory, 0, d.size);
  _used = [NSMutableArray new];
  apxg_memory_add(_memory, d.size);
  [ApxDevice.shared _apxAllocated:(NSInteger)d.size];
  return self;
}
- (void)dealloc {
  if (!_memory) return;
  apxg_memory_remove(_memory, _shape.size);
  free(_memory);
  [ApxDevice.shared _apxAllocated:-(NSInteger)_shape.size];
}
- (NSUInteger)_apxTake:(NSUInteger)size at:(NSUInteger)wanted {  // NSNotFound: no room
  @synchronized (self) {
    if (wanted != NSNotFound) return wanted + size <= _shape.size ? wanted : NSNotFound;
    NSUInteger at = 0, k = 0;
    for (; k < _used.count; k++) {
      NSRange r = _used[k].rangeValue;
      if (r.location >= at + size) break;
      at = (NSMaxRange(r) + 255) & ~255ul;
    }
    if (at + size > _shape.size) return NSNotFound;
    [_used insertObject:[NSValue valueWithRange:NSMakeRange(at, size)] atIndex:k];
    return at;
  }
}
- (void)_apxGiveBack:(NSUInteger)offset size:(NSUInteger)size {
  @synchronized (self) { [_used removeObject:[NSValue valueWithRange:NSMakeRange(offset, size)]]; }
}
- (id<MTLBuffer>)_apxBuffer:(NSUInteger)n options:(MTLResourceOptions)o at:(NSUInteger)wanted {
  NSUInteger at = [self _apxTake:n at:wanted];
  if (at == NSNotFound) return nil;
  return [[ApxBuffer alloc] initWithLength:n options:o memory:_memory + at heap:self offset:at done:nil];
}
- (id<MTLTexture>)_apxTexture:(MTLTextureDescriptor *)d at:(NSUInteger)wanted {
  NSString *fault = ApxTextureFault(d);
  if (fault) ApxMetalMisuse(fault);
  NSUInteger at = [self _apxTake:[ApxTexture sizeFor:d] at:wanted];
  if (at == NSNotFound) return nil;
  return [[ApxTexture alloc] initWithDescriptor:d memory:_memory + at heap:self offset:at];
}
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)n options:(MTLResourceOptions)o { return self.type == MTLHeapTypePlacement ? nil : [self _apxBuffer:n options:o at:NSNotFound]; }
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)n options:(MTLResourceOptions)o offset:(NSUInteger)at { return self.type != MTLHeapTypePlacement ? nil : [self _apxBuffer:n options:o at:at]; }
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d { return self.type == MTLHeapTypePlacement ? nil : [self _apxTexture:d at:NSNotFound]; }
- (id<MTLTexture>)newTextureWithDescriptor:(MTLTextureDescriptor *)d offset:(NSUInteger)at { return self.type != MTLHeapTypePlacement ? nil : [self _apxTexture:d at:at]; }
- (MTLPurgeableState)setPurgeableState:(MTLPurgeableState)state { return MTLPurgeableStateNonVolatile; }
- (NSUInteger)maxAvailableSizeWithAlignment:(NSUInteger)alignment {
  @synchronized (self) {
    NSUInteger at = 0, most = 0;
    if (alignment < 256) alignment = 256;
    for (NSValue *v in _used) { NSRange r = v.rangeValue; if (r.location > at) most = MAX(most, r.location - at); at = (NSMaxRange(r) + alignment - 1) / alignment * alignment; }
    return at < _shape.size ? MAX(most, _shape.size - at) : most;
  }
}
- (NSUInteger)size { return _shape.size; }
- (NSUInteger)allocatedSize { return _shape.size; }
- (NSUInteger)currentAllocatedSize { return _shape.size; }
- (NSUInteger)usedSize { @synchronized (self) { NSUInteger n = 0; for (NSValue *v in _used) n += v.rangeValue.length; return n; } }
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (MTLHeapType)type { return _shape.type; }
- (MTLStorageMode)storageMode { return _shape.storageMode; }
- (MTLCPUCacheMode)cpuCacheMode { return _shape.cpuCacheMode; }
- (MTLHazardTrackingMode)hazardTrackingMode { return _shape.hazardTrackingMode ?: MTLHazardTrackingModeUntracked; }
- (MTLResourceOptions)resourceOptions { return _shape.resourceOptions; }
@end
