// Shared by the files of Metal: how descriptors are copied, and the objects behind the protocols.
#ifndef METAL_PRIVATE_H
#define METAL_PRIVATE_H
#import <Metal/Metal.h>
#include <os/lock.h>
#include "apx.h"
#include "gpu.h"
#import "IOSurface_Private.h"
#import <QuartzCore/CAMetalLayer.h>

NSString *ApxText(const char *c);  // never nil: what is not UTF-8 is read as Latin-1
NSError *ApxMetalError(NSErrorDomain domain, NSInteger code, NSString *text);
// Ends the app with a sentence, as Metal does for calls that its documentation forbids and that nothing sensible can come of.
void ApxMetalMisuse(NSString *what) __attribute__((noreturn));

// Sizes and offsets come from the app, and a sum of them may go round the end of the numbers: these say what is right without one.
static inline BOOL ApxInside(NSUInteger offset, NSUInteger n, NSUInteger length) { return offset <= length && n <= length - offset; }
// The bytes from the first of an image to the last: the last row and the last image are no longer than they have to be. NO: too many for a number.
static inline BOOL ApxSpan(size_t wide, size_t row, size_t high, size_t image, size_t deep, size_t *all) {
  size_t images;
  return !__builtin_mul_overflow(row, high - 1, all) && !__builtin_mul_overflow(image, deep - 1, &images) && !__builtin_add_overflow(*all, images, all) && !__builtin_add_overflow(*all, wide, all);
}
static inline BOOL ApxGroupFits(MTLSize g, NSUInteger most) { return g.width && g.height && g.depth && g.width <= most && g.height <= most / g.width && g.depth <= most / (g.width * g.height); }

@protocol ApxDrawable;
@interface CAMetalLayer (Apx)
- (BOOL)_apxHasDrawable;
@end
@interface ApxDevice : NSObject <MTLDevice>
+ (ApxDevice *)shared;
- (void)_apxAllocated:(NSInteger)bytes;
@end

// What buffers, textures and heaps have in common.
@interface ApxResource : NSObject <MTLResource> {
 @package
  MTLResourceOptions _options;
  NSUInteger _size, _offset;
  id<MTLHeap> _heap;
  BOOL _aliasable;
  MTLPurgeableState _purgeable;
}
- (void)_apxOptions:(MTLResourceOptions)options size:(NSUInteger)size heap:(id<MTLHeap>)heap offset:(NSUInteger)offset;
@end
@interface ApxBuffer : ApxResource <MTLBuffer> {
 @package
  uint8_t *_bytes;
  NSUInteger _length;
}
// `memory`: of a heap or the app's; NULL: of its own, all zero.
- (instancetype)initWithLength:(NSUInteger)length options:(MTLResourceOptions)options memory:(void *)memory heap:(id<MTLHeap>)heap offset:(NSUInteger)offset
                          done:(void (^)(void *, NSUInteger))done;
@end
@interface ApxTexture : ApxResource <MTLTexture> {
 @package
  GxTexture _gx;
  GxTexture _plain;  // what shaders read of a texture in blocks: the same as plain pixels, made anew where it is written. Without a format: there is none
  void *_plainMemory;
  MTLTextureDescriptor *_shape;
  id _keeps;  // what owns the pixels: a buffer, another texture, a pixel buffer; nil: itself
  void *_memory;
  NSUInteger _parentLevel, _parentSlice, _row, _start;
  uint64_t _handle;
  BOOL _framebufferOnly;
  __weak id<ApxDrawable> _drawable;
  IOSurface *_surface;  // whose memory it is, or nil
  NSUInteger _plane;
}
+ (NSUInteger)sizeFor:(MTLTextureDescriptor *)d;
- (instancetype)initWithDescriptor:(MTLTextureDescriptor *)d memory:(void *)memory heap:(id<MTLHeap>)heap offset:(NSUInteger)offset;
- (instancetype)initWithDescriptor:(MTLTextureDescriptor *)d bytes:(void *)bytes row:(NSUInteger)row keeping:(id)owner;  // one level, someone's memory
- (void)_apxCheck:(MTLRegion)r level:(NSUInteger)level slice:(NSUInteger)slice;  // ends the app when it lies outside
- (uint8_t *)_apxAt:(MTLOrigin)o level:(NSUInteger)level slice:(NSUInteger)slice;  // y in rows of blocks
- (void)_apxDecode:(MTLRegion)r level:(NSUInteger)level slice:(NSUInteger)slice;  // after a write into the region
- (void)_apxCopy:(uint8_t *)bytes row:(NSUInteger)row image:(NSUInteger)image region:(MTLRegion)r level:(NSUInteger)level slice:(NSUInteger)slice in:(BOOL)in;
@end
size_t ApxBlocks(const GxFormat *f, size_t pixels, BOOL high);  // how many go across, or down; PVRTC has two at least
NSString *ApxTextureFault(MTLTextureDescriptor *d);  // why there can be no such texture, or nil
@interface ApxHeap : NSObject <MTLHeap>
- (instancetype)initWithDescriptor:(MTLHeapDescriptor *)d;
- (void)_apxGiveBack:(NSUInteger)offset size:(NSUInteger)size;
@end
@interface ApxSamplerState : NSObject <MTLSamplerState> {
 @package
  GxSampler _gx;
  uint64_t _handle;
}
- (uint64_t)_apxHandleFrom:(float)least to:(float)most;  // the same with other limits of the level
- (instancetype)initWithDescriptor:(MTLSamplerDescriptor *)d;
@end
@class ApxCommandBuffer;
@interface ApxCommandQueue : NSObject <MTLCommandQueue> {
 @package
  dispatch_semaphore_t _places;  // for command buffers that are not done
  dispatch_queue_t _tell;  // runs completion handlers, in their order: the queue goes on, whatever they wait for
}
- (instancetype)initWithMax:(NSUInteger)max;
- (void)_apxLineUp:(ApxCommandBuffer *)buffer;
- (void)_apxStart;  // runs what is committed and has nobody before it
@end
// What a drawable tells the command buffers that write to it.
@protocol ApxDrawable <MTLDrawable>
- (void)_apxWillBeWritten;
- (void)_apxWritten;
@end
typedef const char *(^ApxWork)(void);  // what went wrong, or NULL
@class ApxEncoderInfo;
@interface ApxCommandBuffer : NSObject <MTLCommandBuffer> {
 @package
  ApxCommandQueue *_queue;
  NSMutableArray<ApxEncoderInfo *> *_parts;
  NSMutableArray *_kept;
  NSMutableSet<id<ApxDrawable>> *_drawables;
  NSMutableSet<IOSurface *> *_surfaces;  // nil: none. Busy from the commit on, as whoever encodes may wait for one himself
  NSMutableArray<MTLCommandBufferHandler> *_onSchedule, *_onCompletion;
  dispatch_group_t _scheduled, _completed;
  BOOL _open, _committed, _linedUp;  // open: an encoder has not ended
  BOOL _part;  // only keeps things for one of a parallel encoder's; never runs itself
  uint8_t *_bytes;
  NSUInteger _bytesLeft;
  _Atomic MTLCommandBufferStatus _status;
  BOOL _retained;
  MTLCommandBufferErrorOption _options;
}
- (void)_apxRun;
- (void)_apxKeep:(id)what;
- (void)_apxStep:(ApxWork)work;
- (void)_apxMoveTo:(ApxCommandQueue *)queue;  // before it is committed
- (id)_apxRender:(MTLRenderPassDescriptor *)d options:(NSUInteger)options for:(id)whose;  // MTL4RenderEncoderOptions
- (id)_apxComputeFor:(id)whose;
@end
@interface ApxEvent : NSObject <MTLSharedEvent>
- (BOOL)_apxWait:(uint64_t)value;  // NO: nobody signalled it for long
@end

// ---- Beside the drawing (MTLMore.m) ----
uint64_t ApxNow(void);     // the time that timestamps have
uint64_t ApxNumber(void);  // a gpuResourceID for what no shader looks into: pipelines, indirect command buffers
@interface ApxCounterBuffer : NSObject <MTLCounterSampleBuffer> {
 @package
  uint64_t *_at;
  NSUInteger _count;
}
- (instancetype)initWithDescriptor:(MTLCounterSampleBufferDescriptor *)d;
- (void)_apxCheck:(NSUInteger)i;  // ends the app when there is no such sample
- (void)_apxTake:(NSUInteger)i;
@end
@interface ApxBinaryArchive : NSObject <MTLBinaryArchive>
- (instancetype)initWithDescriptor:(MTLBinaryArchiveDescriptor *)d error:(NSError **)error;
+ (BOOL)misses:(id)pipelineDescriptor options:(MTLPipelineOption)options error:(NSError **)error;  // the pipeline has to be in an archive and is not
@end
// ---- Metal 4 (MTL4.m) ----
@interface ApxCounterHeap : ApxCounterBuffer <MTL4CounterHeap>
@end
@interface ApxArgumentTable : NSObject <MTL4ArgumentTable> {
 @package
  uint64_t _buffers[31], _textures[128], _samplers[16];
  uint32_t _strides[31];  // UINT32_MAX: that of the pipeline
}
@end
@class ApxComputePipeline;
@interface ApxIndirectBuffer : ApxResource <MTLIndirectCommandBuffer> { @package NSUInteger _count; }
- (instancetype)initWithDescriptor:(MTLIndirectCommandBufferDescriptor *)d count:(NSUInteger)count options:(MTLResourceOptions)options;
- (void)_apxCheck:(NSRange)r;
- (void)_apxCopy:(NSRange)r to:(ApxIndirectBuffer *)other at:(NSUInteger)i;
- (const char *)_apxDraw:(NSRange)r with:(const GxDraw *)d ready:(BOOL)ready;  // ready: the encoder has a pipeline
- (const char *)_apxDispatch:(NSRange)r with:(const GxDispatch *)d pipeline:(ApxComputePipeline *)p;
@end

// Work of the kit's own between two encoders (MetalPerformanceShaders): `uses` are textures and buffers. What went wrong, or NULL.
void ApxEncode(id<MTLCommandBuffer> buffer, NSArray *uses, const char *(^work)(void));

// ---- Shaders ----
#include "gpu_msl.h"
#include "gpu_air.h"
@interface ApxLibrary : NSObject <MTLLibrary> {
 @package
  MtLibrary *_l;
  AirLibrary *_air;  // instead of it, when Xcode compiled the library
}
- (instancetype)initWithSource:(NSString *)source options:(MTLCompileOptions *)options error:(NSError **)error;
- (instancetype)initWithCompiled:(NSData *)data name:(NSString *)name error:(NSError **)error;
- (id<MTLFunction>)_apxFunction:(NSString *)name values:(MTLFunctionConstantValues *)values error:(NSError **)error;
@end
@interface ApxFunction : NSObject <MTLFunction> {
 @package
  ApxLibrary *_library;
  GxProgram *_program;
  const MtFunction *_info;
  NSString *_name;
}
@end
@interface ApxRenderPipeline : NSObject <MTLRenderPipelineState> {
 @package
  ApxFunction *_vertex, *_fragment;
  NSString *_label;
  GxLink *_link;
  GxDraw _draw;  // what a pipeline says of a draw
  BOOL _indirect;
  uint64_t _number;
}
@end
@interface ApxComputePipeline : NSObject <MTLComputePipelineState> {
 @package
  ApxFunction *_function;
  NSString *_label;
  GxDispatch _dispatch;
  NSUInteger _most;
  BOOL _indirect;
  uint64_t _number;
}
@end
void ApxUsePipeline(GxDraw *d, const GxDraw *from);  // gives a draw what its pipeline says
@interface ApxDepthStencil : NSObject <MTLDepthStencilState> {
 @package
  GxDraw _draw;
}
- (instancetype)initWithDescriptor:(MTLDepthStencilDescriptor *)d;
@end
@interface MTLSharedEventHandle ()
@property(strong) ApxEvent *_apxEvent;
@end
@interface ApxDevice (Shaders)
@end
id<MTLArgumentEncoder> ApxArgumentEncoderFor(const MtType *type, ApxLibrary *whose) NS_RETURNS_RETAINED;
#endif
