// Command queues, command buffers and encoders. An encoder turns each call into a block; a queue runs its command buffers one after the other on a
// thread of its own, in the order in which they were enqueued. Everything is retained until it ran, whatever the app asked for.
#import "Metal_Private.h"
#import <QuartzCore/QuartzCore.h>
#include <stdlib.h>
#include <string.h>

#define MTL_SAME(a, b) ({ MTLSize one = a, other = b; one.width == other.width && one.height == other.height && one.depth == other.depth; })
// What is the same for all encoders is in their common class; apps/CheckMetal looks whether all methods of the protocols are there.
#pragma clang diagnostic ignored "-Wprotocol"
@interface ApxEncoderInfo : NSObject <MTLCommandBufferEncoderInfo> {
 @package
  NSString *_label;
  NSMutableArray<NSString *> *_signposts;
  NSMutableArray<ApxWork> *_work;
  MTLCommandEncoderErrorState _state;
}
@end
@implementation ApxEncoderInfo
- (instancetype)init { if ((self = [super init])) _work = [NSMutableArray new], _signposts = [NSMutableArray new]; return self; }
- (NSString *)label { return _label ?: @""; }
- (NSArray<NSString *> *)debugSignposts { return _signposts; }
- (MTLCommandEncoderErrorState)errorState { return _state; }
@end

// ---- Events and fences ----
@implementation MTLSharedEventListener {
  dispatch_queue_t _queue;
}
- (instancetype)init { return [self initWithDispatchQueue:dispatch_queue_create("MTLSharedEventListener", DISPATCH_QUEUE_SERIAL)]; }
- (instancetype)initWithDispatchQueue:(dispatch_queue_t)queue { if ((self = [super init])) _queue = queue; return self; }
- (dispatch_queue_t)dispatchQueue { return _queue; }
@end
@implementation MTLSharedEventHandle
- (NSString *)label { return self._apxEvent.label; }
@end
@implementation MTLSharedTextureHandle  // nobody makes one: textures are not shared between processes
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return nil; }
@end
@implementation ApxEvent {
  NSCondition *_changed;
  uint64_t _value;
  NSMutableArray *_waiting;  // [value, queue, block]
}
@synthesize label = _label;
- (instancetype)init { if ((self = [super init])) _changed = [NSCondition new], _waiting = [NSMutableArray new]; return self; }
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (uint64_t)signaledValue { [_changed lock]; uint64_t v = _value; [_changed unlock]; return v; }
- (void)setSignaledValue:(uint64_t)value {
  [_changed lock];
  _value = value;
  [_changed broadcast];
  NSMutableArray *now = [NSMutableArray new];
  for (NSArray *w in _waiting) if ([w[0] unsignedLongLongValue] <= value) [now addObject:w];
  [_waiting removeObjectsInArray:now];
  [_changed unlock];
  for (NSArray *w in now) dispatch_async(w[1], ^{ ((MTLSharedEventNotificationBlock)w[2])(self, [w[0] unsignedLongLongValue]); });
}
- (void)notifyListener:(MTLSharedEventListener *)listener atValue:(uint64_t)value block:(MTLSharedEventNotificationBlock)block {
  [_changed lock];
  BOOL now = _value >= value;
  if (!now) [_waiting addObject:@[@(value), listener.dispatchQueue, [block copy]]];
  [_changed unlock];
  if (now) dispatch_async(listener.dispatchQueue, ^{ block(self, value); });
}
- (MTLSharedEventHandle *)newSharedEventHandle { MTLSharedEventHandle *h = [MTLSharedEventHandle new]; h._apxEvent = self; return h; }
- (BOOL)waitUntilSignaledValue:(uint64_t)value timeoutMS:(uint64_t)ms {
  double end = apx_now() + ms / 1000.0;
  [_changed lock];
  while (_value < value && [_changed waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:end - apx_now()]]) {}
  BOOL ok = _value >= value;
  [_changed unlock];
  return ok;
}
- (BOOL)_apxWait:(uint64_t)value { return [self waitUntilSignaledValue:value timeoutMS:10000]; }
@end
@interface ApxFence : NSObject <MTLFence>
@end
@implementation ApxFence  // encoders run one after the other: there is nothing to wait for
@synthesize label = _label;
- (id<MTLDevice>)device { return ApxDevice.shared; }
@end

// ---- Command buffers ----

@implementation ApxCommandQueue {
  NSMutableArray<ApxCommandBuffer *> *_line;
  NSMutableSet *_sets;  // residency sets, which only have to live as long
  dispatch_queue_t _work;
}
@synthesize label = _label;
- (instancetype)initWithMax:(NSUInteger)max {
  if (!(self = [super init])) return nil;
  _places = dispatch_semaphore_create((long)(max ?: 64));
  _line = [NSMutableArray new], _sets = [NSMutableSet new];
  dispatch_queue_attr_t serial = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0);
  _work = dispatch_queue_create("Metal", serial), _tell = dispatch_queue_create("Metal handlers", serial);
  return self;
}
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (id<MTLCommandBuffer>)commandBuffer { return [self commandBufferWithDescriptor:[MTLCommandBufferDescriptor new]]; }
- (id<MTLCommandBuffer>)commandBufferWithUnretainedReferences {
  MTLCommandBufferDescriptor *d = [MTLCommandBufferDescriptor new];
  d.retainedReferences = NO;
  return [self commandBufferWithDescriptor:d];
}
- (void)insertDebugCaptureBoundary {}
- (void)addResidencySet:(id<MTLResidencySet>)s { if (s) @synchronized (_sets) { [_sets addObject:s]; } }
- (void)addResidencySets:(id<MTLResidencySet> const[])s count:(NSUInteger)n { for (NSUInteger k = 0; k < n; k++) [self addResidencySet:s[k]]; }
- (void)removeResidencySet:(id<MTLResidencySet>)s { if (s) @synchronized (_sets) { [_sets removeObject:s]; } }
- (void)removeResidencySets:(id<MTLResidencySet> const[])s count:(NSUInteger)n { for (NSUInteger k = 0; k < n; k++) [self removeResidencySet:s[k]]; }
- (void)_apxLineUp:(ApxCommandBuffer *)buffer {
  @synchronized (_line) {
    if (buffer->_linedUp) return;
    buffer->_linedUp = YES;
    buffer->_status = MTLCommandBufferStatusEnqueued;
    [_line addObject:buffer];
  }
}
- (void)_apxStart {
  @synchronized (_line) {
    while (_line.count && _line[0]->_committed) {
      ApxCommandBuffer *b = _line[0];
      [_line removeObjectAtIndex:0];
      dispatch_async(_work, ^{ @autoreleasepool { [b _apxRun]; } });
    }
  }
}
- (id<MTLCommandBuffer>)commandBufferWithDescriptor:(MTLCommandBufferDescriptor *)d {
  dispatch_semaphore_wait(_places, DISPATCH_TIME_FOREVER);
  ApxCommandBuffer *b = [[ApxCommandBuffer alloc] init];
  b->_queue = self;
  b->_retained = d.retainedReferences, b->_options = d.errorOptions;
  return b;
}
@end

@class ApxPass;
@interface ApxEncoder : NSObject <MTLCommandEncoder> {
 @package
  ApxCommandBuffer *_buffer;
  ApxEncoderInfo *_info;
  BOOL _ended;
  NSArray *_samples;  // [ApxCounterBuffer, first, last] for each that is taken at the end
  id _four;  // the MTL4CommandBuffer, when it is an encoder of Metal 4
  ApxArgumentTable *_tables[2];  // of the vertex stage or the only one, and of the fragment stage
  ApxBuffer *_bound[2][31];  // what the tables' addresses are of: those of the vertex stage (or the only one), of the fragment stage
}
- (instancetype)initIn:(ApxCommandBuffer *)buffer;
- (void)_apxDo:(ApxWork)work;
- (void)_apxLast;  // what is done at the end
@end
@interface ApxRenderEncoder : ApxEncoder <MTLRenderCommandEncoder>
- (instancetype)initIn:(ApxCommandBuffer *)buffer pass:(MTLRenderPassDescriptor *)pass begins:(BOOL)begins ends:(BOOL)ends;
- (instancetype)initPartIn:(ApxCommandBuffer *)b info:(ApxEncoderInfo *)info pass:(ApxPass *)pass;
@end
@interface ApxParallelEncoder : ApxEncoder <MTLParallelRenderCommandEncoder>
- (instancetype)initIn:(ApxCommandBuffer *)buffer pass:(MTLRenderPassDescriptor *)pass;
@end
@interface ApxComputeEncoder : ApxEncoder <MTLComputeCommandEncoder>
- (instancetype)initIn:(ApxCommandBuffer *)buffer type:(MTLDispatchType)type;
@end
@interface ApxBlitEncoder : ApxEncoder <MTLBlitCommandEncoder>
- (instancetype)_apxInitBeside:(ApxEncoder *)e __attribute__((objc_method_family(init)));
@end

@implementation ApxCommandBuffer
@synthesize label = _label, error = _error, GPUStartTime = _began, GPUEndTime = _over, kernelStartTime = _kernelBegan, kernelEndTime = _kernelOver, retainedReferences = _retained, errorOptions = _options;
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _parts = [NSMutableArray new], _kept = [NSMutableArray new], _drawables = [NSMutableSet new], _onSchedule = [NSMutableArray new], _onCompletion = [NSMutableArray new];
  _scheduled = dispatch_group_create(), _completed = dispatch_group_create();
  dispatch_group_enter(_scheduled), dispatch_group_enter(_completed);
  return self;
}
- (void)dealloc {
  if (!_committed) {  // it never ran
    [self _apxLetGo];
    if (!_part) dispatch_semaphore_signal(_queue->_places);
    dispatch_group_leave(_scheduled), dispatch_group_leave(_completed);
  }
}
- (void)_apxLetGo {
  for (id<ApxDrawable> d in _drawables) [d _apxWritten];
  [_drawables removeAllObjects];
  if (_committed) for (IOSurface *s in _surfaces) [s _apxWork:-1];
  _surfaces = nil;
  [_parts removeAllObjects];
  [_kept removeAllObjects];
}
- (void)_apxKeep:(id)what {
  if (!what || what == _kept.lastObject) return;
  [_kept addObject:what];
  if (![what isKindOfClass:ApxTexture.class]) return;
  ApxTexture *t = what;
  if (t->_surface) { if (!_surfaces) _surfaces = [NSMutableSet new]; [_surfaces addObject:t->_surface]; }
  id<ApxDrawable> d = t->_drawable;
  if (d && ![_drawables containsObject:d]) { [_drawables addObject:d]; [d _apxWillBeWritten]; }
}
// Room for the bytes that an encoder is given, until the command buffer is gone.
- (uint8_t *)_apxBytes:(const void *)bytes length:(NSUInteger)n {
  NSUInteger room = (n + 31) & ~15ul;
  if (room > _bytesLeft) {
    ApxBuffer *more = [[ApxBuffer alloc] initWithLength:MAX(room, 16384ul) options:0 memory:NULL heap:nil offset:0 done:nil];
    [_kept addObject:more];
    _bytes = more->_bytes, _bytesLeft = more->_length;
  }
  uint8_t *p = _bytes;
  _bytes += room, _bytesLeft -= room;
  return memcpy(p, bytes, n);
}
- (id<MTLCommandQueue>)commandQueue { return _queue; }
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (MTLCommandBufferStatus)status { return _status; }
- (void)enqueue { [_queue _apxLineUp:self]; }
- (void)commit {
  if (_committed) ApxMetalMisuse(@"MTLCommandBuffer: commit was called twice");
  if (_open) ApxMetalMisuse(@"MTLCommandBuffer: commit while an encoder has not ended");
  [_queue _apxLineUp:self];
  _status = MTLCommandBufferStatusCommitted;
  for (IOSurface *s in _surfaces) [s _apxWork:1];
  _committed = YES;
  apx_drawing(1);
  [_queue _apxStart];
}
- (void)_apxRun {
  for (MTLCommandBufferHandler h in _onSchedule) h(self);
  [_onSchedule removeAllObjects];
  _kernelBegan = _began = CACurrentMediaTime();
  _status = MTLCommandBufferStatusScheduled;
  dispatch_group_leave(_scheduled);
  _kernelOver = _began;
  const char *why = NULL;
  for (ApxEncoderInfo *part in _parts) {
    part->_state = why ? MTLCommandEncoderErrorStateAffected : MTLCommandEncoderErrorStateCompleted;
    if (!why) for (ApxWork w in part->_work) if ((why = w())) { part->_state = MTLCommandEncoderErrorStateFaulted; break; }
  }
  if (why) {
    NSInteger code = strstr(why, "event") || strstr(why, "end") ? MTLCommandBufferErrorTimeout : MTLCommandBufferErrorInternal;
    NSMutableDictionary *info = [@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Execution of the command buffer was aborted: %s.", why]} mutableCopy];
    if (_options & MTLCommandBufferErrorOptionEncoderExecutionStatus) info[MTLCommandBufferEncoderInfoErrorKey] = [_parts copy];
    _error = [NSError errorWithDomain:MTLCommandBufferErrorDomain code:code userInfo:info];
    apx_gap([NSString stringWithFormat:@"Metal: a command buffer failed: %s", why].UTF8String);
  }
  _over = CACurrentMediaTime();
  [self _apxLetGo];
  _status = why ? MTLCommandBufferStatusError : MTLCommandBufferStatusCompleted;
  dispatch_semaphore_signal(_queue->_places);
  // Who waits is woken after the handlers; without any at once, even while those of an earlier buffer still run.
  if (!_onCompletion.count) { dispatch_group_leave(_completed), apx_drawing(-1); return; }
  dispatch_async(_queue->_tell, ^{
    @autoreleasepool {
      for (MTLCommandBufferHandler h in self->_onCompletion) h(self);
      [self->_onCompletion removeAllObjects];
    }
    dispatch_group_leave(self->_completed);
    apx_drawing(-1);
  });
}
- (void)addScheduledHandler:(MTLCommandBufferHandler)block {
  if (_committed) ApxMetalMisuse(@"MTLCommandBuffer: a handler was added after commit");
  [_onSchedule addObject:[block copy]];
}
- (void)addCompletedHandler:(MTLCommandBufferHandler)block {
  if (_committed) ApxMetalMisuse(@"MTLCommandBuffer: a handler was added after commit");
  [_onCompletion addObject:[block copy]];
}
- (void)waitUntilScheduled {
  if (!_committed) ApxMetalMisuse(@"MTLCommandBuffer: waiting for one that was not committed");
  dispatch_group_wait(_scheduled, DISPATCH_TIME_FOREVER);
}
- (void)waitUntilCompleted {
  if (!_committed) ApxMetalMisuse(@"MTLCommandBuffer: waiting for one that was not committed");
  dispatch_group_wait(_completed, DISPATCH_TIME_FOREVER);
}
- (void)presentDrawable:(id<MTLDrawable>)d { if (d) [self addScheduledHandler:^(id<MTLCommandBuffer> b) { [d present]; }]; }
- (void)presentDrawable:(id<MTLDrawable>)d atTime:(CFTimeInterval)time { if (d) [self addScheduledHandler:^(id<MTLCommandBuffer> b) { [d presentAtTime:time]; }]; }
- (void)presentDrawable:(id<MTLDrawable>)d afterMinimumDuration:(CFTimeInterval)time { if (d) [self addScheduledHandler:^(id<MTLCommandBuffer> b) { [d presentAfterMinimumDuration:time]; }]; }
- (void)_apxStep:(ApxWork)work {
  if (_open || _committed) ApxMetalMisuse(@"MTLCommandBuffer: this cannot be encoded while an encoder has not ended, or after commit");
  ApxEncoderInfo *part = [ApxEncoderInfo new];
  [part->_work addObject:work];
  [_parts addObject:part];
}
- (void)encodeWaitForEvent:(id<MTLEvent>)event value:(uint64_t)value { [self _apxStep:^const char * { return [(ApxEvent *)event _apxWait:value] ? NULL : "nobody signalled the event that it waits for"; }]; }
- (void)encodeSignalEvent:(id<MTLEvent>)event value:(uint64_t)value { [self _apxStep:^const char * { ((ApxEvent *)event).signaledValue = value; return NULL; }]; }
- (id<MTLRenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)d { return [[ApxRenderEncoder alloc] initIn:self pass:[d copy] begins:YES ends:YES]; }
- (id<MTLParallelRenderCommandEncoder>)parallelRenderCommandEncoderWithDescriptor:(MTLRenderPassDescriptor *)d { return [[ApxParallelEncoder alloc] initIn:self pass:[d copy]]; }
- (id<MTLComputeCommandEncoder>)computeCommandEncoder { return [self computeCommandEncoderWithDispatchType:MTLDispatchTypeSerial]; }
// The samples that a pass takes at its beginning and at its end: [buffer, first, last].
static NSArray *samples(id attachments) {
  NSMutableArray *all = nil;
  for (NSUInteger k = 0; k < 4; k++) {
    MTLComputePassSampleBufferAttachmentDescriptor *a = ((MTLComputePassSampleBufferAttachmentDescriptorArray *)attachments)[k];  // those of a blit pass have the same names
    ApxCounterBuffer *b = (ApxCounterBuffer *)a.sampleBuffer;
    if (!b) continue;
    [b _apxCheck:a.startOfEncoderSampleIndex];
    [b _apxCheck:a.endOfEncoderSampleIndex];
    if (!all) all = [NSMutableArray new];
    [all addObject:@[b, @(a.startOfEncoderSampleIndex), @(a.endOfEncoderSampleIndex)]];
  }
  return all;
}
static id sampled(ApxEncoder *e, NSArray *all) {
  if (!all) return e;
  [e _apxDo:^const char * { for (NSArray *s in all) [(ApxCounterBuffer *)s[0] _apxTake:[s[1] unsignedIntegerValue]]; return NULL; }];
  e->_samples = all;
  return e;
}
- (id<MTLComputeCommandEncoder>)computeCommandEncoderWithDescriptor:(MTLComputePassDescriptor *)d { return sampled((ApxEncoder *)[self computeCommandEncoderWithDispatchType:d.dispatchType], samples(d.sampleBufferAttachments)); }
- (id<MTLComputeCommandEncoder>)computeCommandEncoderWithDispatchType:(MTLDispatchType)type { return [[ApxComputeEncoder alloc] initIn:self type:type]; }
- (id<MTLBlitCommandEncoder>)blitCommandEncoder { return [[ApxBlitEncoder alloc] initIn:self]; }
- (id<MTLBlitCommandEncoder>)blitCommandEncoderWithDescriptor:(MTLBlitPassDescriptor *)d { return sampled((ApxEncoder *)[self blitCommandEncoder], samples(d.sampleBufferAttachments)); }
- (void)useResidencySet:(id<MTLResidencySet>)s { if (s) [_kept addObject:s]; }
- (void)useResidencySets:(id<MTLResidencySet> const[])s count:(NSUInteger)n { for (NSUInteger k = 0; k < n; k++) [self useResidencySet:s[k]]; }
- (void)pushDebugGroup:(NSString *)string {}
- (void)popDebugGroup {}
- (void)_apxMoveTo:(ApxCommandQueue *)queue {
  dispatch_semaphore_signal(_queue->_places);
  _queue = queue;
  dispatch_semaphore_wait(queue->_places, DISPATCH_TIME_FOREVER);
}
- (id)_apxRender:(MTLRenderPassDescriptor *)d options:(NSUInteger)o for:(id)whose {
  ApxRenderEncoder *e = [[ApxRenderEncoder alloc] initIn:self pass:[d copy] begins:!(o & MTL4RenderEncoderOptionResuming) ends:!(o & MTL4RenderEncoderOptionSuspending)];
  e->_four = whose;
  return e;
}
- (id)_apxComputeFor:(id)whose { ApxComputeEncoder *e = [[ApxComputeEncoder alloc] initIn:self type:MTLDispatchTypeConcurrent]; e->_four = whose; return e; }
@end

void ApxEncode(id<MTLCommandBuffer> buffer, NSArray *uses, const char *(^work)(void)) {
  for (id each in uses) [(ApxCommandBuffer *)buffer _apxKeep:each];
  [(ApxCommandBuffer *)buffer _apxStep:work];
}

// ---- Encoders ----
@implementation ApxEncoder
- (instancetype)initIn:(ApxCommandBuffer *)buffer {
  if (!(self = [super init])) return nil;
  if (buffer->_committed) ApxMetalMisuse(@"MTLCommandBuffer: an encoder was asked for after commit");
  if (buffer->_open) ApxMetalMisuse(@"MTLCommandBuffer: an encoder was asked for while another has not ended");
  buffer->_open = YES;
  _buffer = buffer;
  _info = [ApxEncoderInfo new];
  [buffer->_parts addObject:_info];
  return self;
}
- (void)_apxDo:(ApxWork)work {
  if (_ended) ApxMetalMisuse(@"MTLCommandEncoder: a command after endEncoding");
  [_info->_work addObject:work];
}
// Metal 4: an encoder has the methods of both, and what is the same is done once.
- (id<MTL4CommandBuffer>)commandBuffer { return _four; }
- (void)waitForFence:(id<MTLFence>)fence beforeEncoderStages:(MTLStages)stages {}
- (void)updateFence:(id<MTLFence>)fence afterEncoderStages:(MTLStages)stages {}
- (void)barrierAfterQueueStages:(MTLStages)after beforeStages:(MTLStages)before visibilityOptions:(MTL4VisibilityOptions)o {}
- (void)barrierAfterStages:(MTLStages)after beforeQueueStages:(MTLStages)before visibilityOptions:(MTL4VisibilityOptions)o {}
- (void)barrierAfterEncoderStages:(MTLStages)after beforeEncoderStages:(MTLStages)before visibilityOptions:(MTL4VisibilityOptions)o {}
static const GxLayout open_strides[31];  // of no pipeline
// A draw or a dispatch takes what the table has when it is encoded; the table may be changed for the next.
- (void)_apxFill:(GxTable *)t layouts:(GxLayout *)layouts of:(const GxLayout *)own from:(ApxArgumentTable *)a {
  if (!a) return;
  memcpy(t->buffers, a->_buffers, sizeof t->buffers);
  memcpy(t->textures, a->_textures, sizeof t->textures);
  memcpy(t->samplers, a->_samplers, sizeof t->samplers);
  // One without a stride is that of the pipeline again, whatever the table said for the draw before.
  if (layouts) for (int k = 0; k < 31; k++) layouts[k].stride = a->_strides[k] != UINT32_MAX ? a->_strides[k] : own[k].stride;
}
static const char *at_address(MTLGPUAddress at, void *to, size_t n) {
  if (!apxg_reachable(at, n)) return "the arguments of a command do not lie in a buffer";
  memcpy(to, (const void *)at, n);
  return NULL;
}
- (void)writeTimestampWithGranularity:(MTL4TimestampGranularity)g intoHeap:(id<MTL4CounterHeap>)heap atIndex:(NSUInteger)i { [self sampleCountersInBuffer:(id<MTLCounterSampleBuffer>)heap atSampleIndex:i withBarrier:YES]; }
- (void)writeTimestampWithGranularity:(MTL4TimestampGranularity)g afterStage:(MTLRenderStages)s intoHeap:(id<MTL4CounterHeap>)heap atIndex:(NSUInteger)i {
  [self writeTimestampWithGranularity:g intoHeap:heap atIndex:i];
}
- (void)_apxLast {
  NSArray *all = _samples;
  if (all) [self _apxDo:^const char * { for (NSArray *s in all) [(ApxCounterBuffer *)s[0] _apxTake:[s[2] unsignedIntegerValue]]; return NULL; }];
}
- (void)endEncoding {
  if (_ended) ApxMetalMisuse(@"MTLCommandEncoder: endEncoding was called twice");
  [self _apxLast];
  _ended = YES;
  _buffer->_open = NO;
}
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _info->_label; }
- (void)setLabel:(NSString *)label { _info->_label = [label copy]; }
- (void)insertDebugSignpost:(NSString *)s { [_info->_signposts addObject:s]; }
- (void)pushDebugGroup:(NSString *)s {}
- (void)popDebugGroup {}
// Encoders and what they do run in their order, and all memory is the same for everybody.
- (void)waitForFence:(id<MTLFence>)fence {}
- (void)updateFence:(id<MTLFence>)fence {}
- (void)waitForFence:(id<MTLFence>)fence beforeStages:(MTLRenderStages)stages {}
- (void)updateFence:(id<MTLFence>)fence afterStages:(MTLRenderStages)stages {}
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope {}
- (void)memoryBarrierWithScope:(MTLBarrierScope)scope afterStages:(MTLRenderStages)after beforeStages:(MTLRenderStages)before {}
- (void)memoryBarrierWithResources:(id<MTLResource> const[])resources count:(NSUInteger)count {}
- (void)memoryBarrierWithResources:(id<MTLResource> const[])resources count:(NSUInteger)count afterStages:(MTLRenderStages)after beforeStages:(MTLRenderStages)before {}
- (void)sampleCountersInBuffer:(id<MTLCounterSampleBuffer>)b atSampleIndex:(NSUInteger)i withBarrier:(BOOL)barrier {
  if (!b) return;
  ApxCounterBuffer *samples = (ApxCounterBuffer *)b;
  [samples _apxCheck:i];
  [self _apxDo:^const char * { [samples _apxTake:i]; return NULL; }];
}
// What argument buffers point to is found by its address; it only has to live as long.
- (void)useResource:(id<MTLResource>)r usage:(MTLResourceUsage)usage { [_buffer _apxKeep:r]; }
- (void)useResources:(id<MTLResource> const[])r count:(NSUInteger)n usage:(MTLResourceUsage)usage { for (NSUInteger k = 0; k < n; k++) [_buffer _apxKeep:r[k]]; }
- (void)useHeap:(id<MTLHeap>)heap { [_buffer _apxKeep:heap]; }
- (void)useHeaps:(id<MTLHeap> const[])heaps count:(NSUInteger)n { for (NSUInteger k = 0; k < n; k++) [_buffer _apxKeep:heaps[k]]; }
- (void)useResource:(id<MTLResource>)r usage:(MTLResourceUsage)usage stages:(MTLRenderStages)stages { [_buffer _apxKeep:r]; }
- (void)useResources:(id<MTLResource> const[])r count:(NSUInteger)n usage:(MTLResourceUsage)usage stages:(MTLRenderStages)stages { [self useResources:r count:n usage:usage]; }
- (void)useHeap:(id<MTLHeap>)heap stages:(MTLRenderStages)stages { [_buffer _apxKeep:heap]; }
- (void)useHeaps:(id<MTLHeap> const[])heaps count:(NSUInteger)n stages:(MTLRenderStages)stages { [self useHeaps:heaps count:n]; }

- (void)_apxTable:(GxTable *)t stage:(int)stage buffer:(id<MTLBuffer>)b offset:(NSUInteger)offset at:(NSUInteger)i {
  if (i >= 31) ApxMetalMisuse([NSString stringWithFormat:@"a buffer at index %lu: there are 31", i]);
  if (b && offset > b.length) ApxMetalMisuse([NSString stringWithFormat:@"the offset %lu lies beyond the end of a buffer of %lu bytes", offset, b.length]);
  t->buffers[i] = b ? (uintptr_t)((ApxBuffer *)b)->_bytes + offset : 0;
  _bound[stage][i] = (ApxBuffer *)b;
  [_buffer _apxKeep:b];
}
- (void)_apxMove:(GxTable *)t stage:(int)stage offset:(NSUInteger)offset at:(NSUInteger)i {
  ApxBuffer *b = i < 31 ? _bound[stage][i] : nil;
  if (!b) ApxMetalMisuse([NSString stringWithFormat:@"the offset of a buffer at index %lu, where there is none", i]);
  [self _apxTable:t stage:stage buffer:b offset:offset at:i];
}
- (void)_apxTable:(GxTable *)t stage:(int)stage bytes:(const void *)bytes length:(NSUInteger)n at:(NSUInteger)i {
  if (i >= 31) ApxMetalMisuse([NSString stringWithFormat:@"bytes at index %lu: there are 31", i]);
  if (!bytes || !n) ApxMetalMisuse(@"setBytes: there are none");
  t->buffers[i] = (uintptr_t)[_buffer _apxBytes:bytes length:n];
  _bound[stage][i] = nil;
}
- (void)_apxTable:(GxTable *)t texture:(id<MTLTexture>)x at:(NSUInteger)i {
  if (i >= 128) ApxMetalMisuse([NSString stringWithFormat:@"a texture at index %lu: there are 128", i]);
  t->textures[i] = x ? ((ApxTexture *)x)->_handle : 0;
  [_buffer _apxKeep:x];
}
- (void)_apxTable:(GxTable *)t sampler:(id<MTLSamplerState>)s from:(float)least to:(float)most at:(NSUInteger)i {
  if (i >= 16) ApxMetalMisuse([NSString stringWithFormat:@"a sampler at index %lu: there are 16", i]);
  t->samplers[i] = s ? [(ApxSamplerState *)s _apxHandleFrom:least to:most] : 0;
  [_buffer _apxKeep:s];
}
@end

// ---- Drawing ----
// What an encoder has set when a draw comes. Draws share it until something is set again.
@interface ApxDrawState : NSObject { @package GxDraw _d; uint32_t _strides[31]; ApxRenderPipeline *_pipeline; }
@end
@implementation ApxDrawState
@end
#define NO_STRIDE UINT32_MAX

typedef struct { GxTarget color[8], depth, stencil, resolve[8], resolve_depth, resolve_stencil; uint32_t width, height, layers; int samples; float at[8][2]; BOOL own; } Targets;
static GxTarget target(MTLRenderPassAttachmentDescriptor *a) {
  ApxTexture *t = (ApxTexture *)a.texture;
  return t ? (GxTarget){&t->_gx, (uint8_t)a.level, (uint32_t)(a.slice + a.depthPlane)} : (GxTarget){0};
}
static GxTarget resolved(MTLRenderPassAttachmentDescriptor *a) {
  ApxTexture *t = (ApxTexture *)a.resolveTexture;
  return t ? (GxTarget){&t->_gx, (uint8_t)a.resolveLevel, (uint32_t)(a.resolveSlice + a.resolveDepthPlane)} : (GxTarget){0};
}
static void measure(Targets *t, MTLRenderPassAttachmentDescriptor *a, ApxCommandBuffer *b) {
  ApxTexture *x = (ApxTexture *)a.texture;
  if (!x) return;
  if (a.level >= x->_gx.levels || a.slice >= x->_gx.slices || (x->_gx.type == GX_3D && a.depthPlane >= x->_gx.depth)) ApxMetalMisuse(@"MTLRenderPassDescriptor: a level or slice that the texture does not have");
  uint32_t w = apxg_mip(x->_gx.width, (unsigned)a.level), h = apxg_mip(x->_gx.height, (unsigned)a.level);
  if (!t->width || w < t->width) t->width = w;
  if (!t->height || h < t->height) t->height = h;
  if (t->samples && t->samples != x->_gx.samples) ApxMetalMisuse(@"MTLRenderPassDescriptor: the attachments differ in their number of samples");
  t->samples = x->_gx.samples;
  [b _apxKeep:x];
  [b _apxKeep:a.resolveTexture];
}
static BOOL resolves(MTLStoreAction a) { return a == MTLStoreActionMultisampleResolve || a == MTLStoreActionStoreAndMultisampleResolve; }

@interface ApxPass : NSObject { @package Targets _t; MTLRenderPassDescriptor *_d; }
@end
@implementation ApxPass
- (instancetype)initWithDescriptor:(MTLRenderPassDescriptor *)d buffer:(ApxCommandBuffer *)b {
  if (!(self = [super init])) return nil;
  _d = d;
  for (NSUInteger k = 0; k < 8; k++) { measure(&_t, d.colorAttachments[k], b); _t.color[k] = target(d.colorAttachments[k]), _t.resolve[k] = resolved(d.colorAttachments[k]); }
  measure(&_t, d.depthAttachment, b), measure(&_t, d.stencilAttachment, b);
  _t.depth = target(d.depthAttachment), _t.stencil = target(d.stencilAttachment);
  _t.resolve_depth = resolved(d.depthAttachment), _t.resolve_stencil = resolved(d.stencilAttachment);
  if (d.renderTargetWidth) _t.width = (uint32_t)d.renderTargetWidth;
  if (d.renderTargetHeight) _t.height = (uint32_t)d.renderTargetHeight;
  if (!_t.width || !_t.height) ApxMetalMisuse(@"MTLRenderPassDescriptor: there is nothing to draw to");
  if (!_t.samples) _t.samples = (int)(d.defaultRasterSampleCount ?: 1);
  _t.layers = (uint32_t)(d.renderTargetArrayLength ?: 1);
  MTLSamplePosition at[8];
  NSUInteger n = [d getSamplePositions:at count:8];
  if (n && (int)n == _t.samples) { _t.own = YES; for (NSUInteger k = 0; k < n; k++) _t.at[k][0] = at[k].x, _t.at[k][1] = at[k].y; }
  [b _apxKeep:d.visibilityResultBuffer];
  for (NSUInteger k = 0; k < 4; k++) {
    MTLRenderPassSampleBufferAttachmentDescriptor *a = d.sampleBufferAttachments[k];
    ApxCounterBuffer *s = (ApxCounterBuffer *)a.sampleBuffer;
    [s _apxCheck:a.startOfVertexSampleIndex], [s _apxCheck:a.endOfVertexSampleIndex], [s _apxCheck:a.startOfFragmentSampleIndex], [s _apxCheck:a.endOfFragmentSampleIndex];
  }
  return self;
}
// The stages of a pass run together, draw for draw: both begin with it and end with it.
- (void)_apxSample:(BOOL)end {
  for (NSUInteger k = 0; k < 4; k++) {
    MTLRenderPassSampleBufferAttachmentDescriptor *a = _d.sampleBufferAttachments[k];
    ApxCounterBuffer *s = (ApxCounterBuffer *)a.sampleBuffer;
    [s _apxTake:end ? a.endOfVertexSampleIndex : a.startOfVertexSampleIndex];
    [s _apxTake:end ? a.endOfFragmentSampleIndex : a.startOfFragmentSampleIndex];
  }
}
- (const char *)begin {
  [self _apxSample:NO];
  for (NSUInteger k = 0; k < 8; k++) if (_t.color[k].texture && _d.colorAttachments[k].loadAction == MTLLoadActionClear) {
    MTLClearColor c = _d.colorAttachments[k].clearColor;
    const GxFormat *f = _t.color[k].texture->format;
    GxColor to;
    double v[4] = {c.red, c.green, c.blue, c.alpha};
    for (int q = 0; q < 4; q++) if (f->cls == GX_FLOAT) to.f[q] = (float)v[q]; else if (f->cls == GX_SINT) to.i[q] = (int32_t)v[q]; else to.u[q] = (uint32_t)v[q];
    apxg_clear(&_t.color[k], _t.layers, &to, 0, 0, 1);
  }
  if (_t.depth.texture && _d.depthAttachment.loadAction == MTLLoadActionClear) apxg_clear(&_t.depth, _t.layers, NULL, _d.depthAttachment.clearDepth, 0, 2);
  if (_t.stencil.texture && _d.stencilAttachment.loadAction == MTLLoadActionClear) apxg_clear(&_t.stencil, _t.layers, NULL, 0, _d.stencilAttachment.clearStencil, 4);
  return NULL;
}
- (const char *)finish {
  [self _apxSample:YES];
  for (NSUInteger k = 0; k < 8; k++) if (_t.color[k].texture && resolves(_d.colorAttachments[k].storeAction)) {
    if (!_t.resolve[k].texture) return "an attachment is to be resolved into no texture";
    apxg_resolve(&_t.color[k], &_t.resolve[k], _t.layers, 0, 1);
  }
  if (_t.depth.texture && resolves(_d.depthAttachment.storeAction) && _t.resolve_depth.texture) apxg_resolve(&_t.depth, &_t.resolve_depth, _t.layers, (int)_d.depthAttachment.depthResolveFilter, 2);
  if (_t.stencil.texture && resolves(_d.stencilAttachment.storeAction) && _t.resolve_stencil.texture) apxg_resolve(&_t.stencil, &_t.resolve_stencil, _t.layers, 0, 4);
  return NULL;
}
- (void)fill:(GxDraw *)d {
  memcpy(d->color, _t.color, sizeof d->color);
  d->depth = _t.depth, d->stencil = _t.stencil;
  d->width = _t.width, d->height = _t.height, d->layers = _t.layers, d->samples = _t.samples;
  d->sample_at = _t.own ? _t.at : NULL;
  d->nviewports = 1, d->viewports[0] = (GxViewport){0, 0, _t.width, _t.height, 0, 1};
}
@end

@implementation ApxRenderEncoder {
  ApxPass *_pass;
  ApxDrawState *_state;
  BOOL _shared, _ends;  // shared: a draw holds the state; ends: the pass is over with it
}
- (void)_apxStartWith:(ApxPass *)pass {
  _pass = pass;
  _state = [ApxDrawState new];
  GxDraw *d = &_state->_d;
  [pass fill:d];
  d->front_clockwise = true, d->depth_compare = MTLCompareFunctionAlways, d->rasterize = true;
  for (int k = 0; k < 31; k++) _state->_strides[k] = NO_STRIDE;
}
- (instancetype)initIn:(ApxCommandBuffer *)b pass:(MTLRenderPassDescriptor *)d begins:(BOOL)begins ends:(BOOL)ends {
  if (!(self = [super initIn:b])) return nil;
  _ends = ends;
  ApxPass *pass = [[ApxPass alloc] initWithDescriptor:d buffer:b];
  if (begins) [self _apxDo:^{ return [pass begin]; }];
  [self _apxStartWith:pass];
  return self;
}
- (instancetype)initPartIn:(ApxCommandBuffer *)b info:(ApxEncoderInfo *)info pass:(ApxPass *)pass {  // one of a parallel encoder's
  if (!(self = [super init])) return nil;
  _buffer = b, _info = info;
  [self _apxStartWith:pass];
  return self;
}
- (void)_apxLast {
  ApxPass *pass = _pass;
  if (_ends) [self _apxDo:^{ return [pass finish]; }];
}
- (GxDraw *)_apxChange {
  if (_shared) {
    ApxDrawState *s = [ApxDrawState new];
    memcpy(&s->_d, &_state->_d, sizeof s->_d);
    memcpy(s->_strides, _state->_strides, sizeof s->_strides);
    s->_pipeline = _state->_pipeline;
    _state = s;
    _shared = NO;
  }
  return &_state->_d;
}
- (void)_apxDraw:(MTLPrimitiveType)type set:(const char *(^)(GxDraw *))set {
  if (!_state->_pipeline) ApxMetalMisuse(@"a draw without a render pipeline state");
  [self _apxFromTables];
  _shared = YES;
  ApxDrawState *s = _state;
  [self _apxDo:^const char * {
    GxDraw d = s->_d;
    d.primitive = (int)type;
    d.instances = 1;
    const char *why = set(&d);
    return why ?: d.count && d.instances ? apxg_draw(&d) : NULL;
  }];
}
static const char *range_in(ApxBuffer *b, NSUInteger offset, NSRange *r) {
  MTLIndirectCommandBufferExecutionRange a;
  if (!b || !ApxInside(offset, sizeof a, b->_length)) return "a range of commands lies beyond the end of its buffer";
  memcpy(&a, b->_bytes + offset, sizeof a);
  *r = NSMakeRange(a.location, a.length);
  return NULL;
}
static const char *indices(GxDraw *d, ApxBuffer *b, NSUInteger offset, MTLIndexType type, NSUInteger count) {
  int n = type == MTLIndexTypeUInt32 ? 4 : 2;
  if (!b || offset > b->_length || count > (b->_length - offset) / (NSUInteger)n) return "a draw takes indices from beyond the end of their buffer";
  d->indices = b->_bytes + offset, d->index_bytes = n, d->count = (uint32_t)count;
  return NULL;
}
- (void)drawPrimitives:(MTLPrimitiveType)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count { [self drawPrimitives:type vertexStart:start vertexCount:count instanceCount:1 baseInstance:0]; }
- (void)drawPrimitives:(MTLPrimitiveType)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count instanceCount:(NSUInteger)n { [self drawPrimitives:type vertexStart:start vertexCount:count instanceCount:n baseInstance:0]; }
- (void)drawPrimitives:(MTLPrimitiveType)type vertexStart:(NSUInteger)start vertexCount:(NSUInteger)count instanceCount:(NSUInteger)n baseInstance:(NSUInteger)base {
  [self _apxDraw:type set:^const char *(GxDraw *d) { d->start = (uint32_t)start, d->count = (uint32_t)count, d->instances = (uint32_t)n, d->base_instance = (uint32_t)base; return NULL; }];
}
- (void)drawPrimitives:(MTLPrimitiveType)type indirectBuffer:(id<MTLBuffer>)b indirectBufferOffset:(NSUInteger)offset {
  [_buffer _apxKeep:b];
  [self _apxDraw:type set:^const char *(GxDraw *d) {
    MTLDrawPrimitivesIndirectArguments a;
    if (!ApxInside(offset, sizeof a, b.length)) return "the arguments of a draw lie beyond the end of their buffer";
    memcpy(&a, ((ApxBuffer *)b)->_bytes + offset, sizeof a);
    d->start = a.vertexStart, d->count = a.vertexCount, d->instances = a.instanceCount, d->base_instance = a.baseInstance;
    return NULL;
  }];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)count indexType:(MTLIndexType)it indexBuffer:(id<MTLBuffer>)b indexBufferOffset:(NSUInteger)offset {
  [self drawIndexedPrimitives:type indexCount:count indexType:it indexBuffer:b indexBufferOffset:offset instanceCount:1 baseVertex:0 baseInstance:0];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)count indexType:(MTLIndexType)it indexBuffer:(id<MTLBuffer>)b indexBufferOffset:(NSUInteger)offset instanceCount:(NSUInteger)n {
  [self drawIndexedPrimitives:type indexCount:count indexType:it indexBuffer:b indexBufferOffset:offset instanceCount:n baseVertex:0 baseInstance:0];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)count indexType:(MTLIndexType)it indexBuffer:(id<MTLBuffer>)b indexBufferOffset:(NSUInteger)offset
                instanceCount:(NSUInteger)n baseVertex:(NSInteger)vertex baseInstance:(NSUInteger)base {
  if (!b) ApxMetalMisuse(@"drawIndexedPrimitives: there is no buffer of indices");
  [_buffer _apxKeep:b];
  [self _apxDraw:type set:^const char *(GxDraw *d) { d->instances = (uint32_t)n, d->base_vertex = (int32_t)vertex, d->base_instance = (uint32_t)base; return indices(d, (ApxBuffer *)b, offset, it, count); }];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexType:(MTLIndexType)it indexBuffer:(id<MTLBuffer>)b indexBufferOffset:(NSUInteger)offset indirectBuffer:(id<MTLBuffer>)args
         indirectBufferOffset:(NSUInteger)at {
  [_buffer _apxKeep:b];
  [_buffer _apxKeep:args];
  [self _apxDraw:type set:^const char *(GxDraw *d) {
    MTLDrawIndexedPrimitivesIndirectArguments a;
    if (!ApxInside(at, sizeof a, args.length)) return "the arguments of a draw lie beyond the end of their buffer";
    memcpy(&a, ((ApxBuffer *)args)->_bytes + at, sizeof a);
    d->instances = a.instanceCount, d->base_vertex = a.baseVertex, d->base_instance = a.baseInstance;
    NSUInteger from;
    if (__builtin_add_overflow(offset, a.indexStart * (it == MTLIndexTypeUInt32 ? 4ul : 2ul), &from)) from = NSUIntegerMax;  // beyond any end
    return indices(d, (ApxBuffer *)b, from, it, a.indexCount);
  }];
}
- (void)_apxIndirect:(ApxIndirectBuffer *)b range:(const char *(^)(NSRange *))range {
  [self _apxFromTables];
  _shared = YES;
  ApxDrawState *s = _state;
  [self _apxDo:^const char * {
    NSRange r;
    return range(&r) ?: [b _apxDraw:r with:&s->_d ready:s->_pipeline != nil];
  }];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)b withRange:(NSRange)range {
  [(ApxIndirectBuffer *)b _apxCheck:range];
  [self _apxIndirect:(ApxIndirectBuffer *)b range:^const char *(NSRange *r) { *r = range; return NULL; }];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)b indirectBuffer:(id<MTLBuffer>)from indirectBufferOffset:(NSUInteger)offset {
  [_buffer _apxKeep:from];
  [self _apxIndirect:(ApxIndirectBuffer *)b range:^const char *(NSRange *r) { return range_in((ApxBuffer *)from, offset, r); }];
}
- (void)_apxFromTables {
  if (!_tables[0] && !_tables[1]) return;
  ApxRenderPipeline *p = _state->_pipeline;  // none: all is in an indirect command buffer
  GxDraw *d = [self _apxChange];
  [self _apxFill:&d->vertex_table layouts:d->layouts of:p ? p->_draw.layouts : open_strides from:_tables[0]];
  [self _apxFill:&d->fragment_table layouts:NULL of:NULL from:_tables[1]];
}
- (void)setArgumentTable:(id<MTL4ArgumentTable>)t atStages:(MTLRenderStages)stages {
  if (stages & MTLRenderStageVertex) _tables[0] = (ApxArgumentTable *)t;
  if (stages & MTLRenderStageFragment) _tables[1] = (ApxArgumentTable *)t;
}
static const char *indices_at(GxDraw *d, MTLGPUAddress at, NSUInteger length, NSUInteger start, MTLIndexType type, NSUInteger count) {
  NSUInteger n = type == MTLIndexTypeUInt32 ? 4 : 2;
  if (start > length / n || count > length / n - start || !apxg_reachable(at + start * n, count * n)) return "a draw takes indices from beyond the end of their buffer";
  d->indices = (const void *)(at + start * n), d->index_bytes = (int)n, d->count = (uint32_t)count;
  return NULL;
}
- (void)drawPrimitives:(MTLPrimitiveType)type indirectBuffer:(MTLGPUAddress)at {
  [self _apxDraw:type set:^const char *(GxDraw *d) {
    MTLDrawPrimitivesIndirectArguments a;
    const char *why = at_address(at, &a, sizeof a);
    if (!why) d->start = a.vertexStart, d->count = a.vertexCount, d->instances = a.instanceCount, d->base_instance = a.baseInstance;
    return why;
  }];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)count indexType:(MTLIndexType)it indexBuffer:(MTLGPUAddress)at indexBufferLength:(NSUInteger)length {
  [self drawIndexedPrimitives:type indexCount:count indexType:it indexBuffer:at indexBufferLength:length instanceCount:1 baseVertex:0 baseInstance:0];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)count indexType:(MTLIndexType)it indexBuffer:(MTLGPUAddress)at indexBufferLength:(NSUInteger)length instanceCount:(NSUInteger)n {
  [self drawIndexedPrimitives:type indexCount:count indexType:it indexBuffer:at indexBufferLength:length instanceCount:n baseVertex:0 baseInstance:0];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexCount:(NSUInteger)count indexType:(MTLIndexType)it indexBuffer:(MTLGPUAddress)at indexBufferLength:(NSUInteger)length
                instanceCount:(NSUInteger)n baseVertex:(NSInteger)vertex baseInstance:(NSUInteger)base {
  [self _apxDraw:type set:^const char *(GxDraw *d) { d->instances = (uint32_t)n, d->base_vertex = (int32_t)vertex, d->base_instance = (uint32_t)base; return indices_at(d, at, length, 0, it, count); }];
}
- (void)drawIndexedPrimitives:(MTLPrimitiveType)type indexType:(MTLIndexType)it indexBuffer:(MTLGPUAddress)at indexBufferLength:(NSUInteger)length indirectBuffer:(MTLGPUAddress)args {
  [self _apxDraw:type set:^const char *(GxDraw *d) {
    MTLDrawIndexedPrimitivesIndirectArguments a;
    const char *why = at_address(args, &a, sizeof a);
    if (why) return why;
    d->instances = a.instanceCount, d->base_vertex = a.baseVertex, d->base_instance = a.baseInstance;
    return indices_at(d, at, length, a.indexStart, it, a.indexCount);
  }];
}
static const char *range_at(MTLGPUAddress at, NSRange *r) {
  MTLIndirectCommandBufferExecutionRange a = {0};
  const char *why = at_address(at, &a, sizeof a);
  *r = NSMakeRange(a.location, a.length);
  return why;
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)b indirectBuffer:(MTLGPUAddress)at { [self _apxIndirect:(ApxIndirectBuffer *)b range:^const char *(NSRange *r) { return range_at(at, r); }]; }
- (NSUInteger)tileWidth { return 0; }  // no tile shading: the first families have none
- (NSUInteger)tileHeight { return 0; }
- (void)setRenderPipelineState:(id<MTLRenderPipelineState>)state {
  ApxRenderPipeline *p = (ApxRenderPipeline *)state;
  if (!p) ApxMetalMisuse(@"setRenderPipelineState: nil");
  GxDraw *d = [self _apxChange];
  const GxDraw *from = &p->_draw;
  ApxUsePipeline(d, from);
  if (from->samples != _pass->_t.samples && from->rasterize) ApxMetalMisuse([NSString stringWithFormat:@"a pipeline for %d samples in a pass of %d", from->samples, _pass->_t.samples]);
  _state->_pipeline = p;
  [self _apxStrides];
  [_buffer _apxKeep:p];
}
- (void)_apxStrides { for (int k = 0; k < 31; k++) if (_state->_strides[k] != NO_STRIDE) _state->_d.layouts[k].stride = _state->_strides[k]; }
- (void)setColorStoreAction:(MTLStoreAction)a atIndex:(NSUInteger)i { _pass->_d.colorAttachments[i].storeAction = a; }
- (void)setColorStoreActionOptions:(MTLStoreActionOptions)o atIndex:(NSUInteger)i {}
- (void)setDepthStoreAction:(MTLStoreAction)a { _pass->_d.depthAttachment.storeAction = a; }
- (void)setDepthStoreActionOptions:(MTLStoreActionOptions)o {}
- (void)setStencilStoreAction:(MTLStoreAction)a { _pass->_d.stencilAttachment.storeAction = a; }
- (void)setStencilStoreActionOptions:(MTLStoreActionOptions)o {}
- (void)setBlendColorRed:(float)r green:(float)g blue:(float)b alpha:(float)a { GxDraw *d = [self _apxChange]; d->blend_color[0] = r, d->blend_color[1] = g, d->blend_color[2] = b, d->blend_color[3] = a; }
- (void)setTriangleFillMode:(MTLTriangleFillMode)m { [self _apxChange]->lines = m == MTLTriangleFillModeLines; }
- (void)setFrontFacingWinding:(MTLWinding)w { [self _apxChange]->front_clockwise = w == MTLWindingClockwise; }
- (void)setCullMode:(MTLCullMode)m { [self _apxChange]->cull = (uint8_t)m; }
- (void)setDepthStencilState:(id<MTLDepthStencilState>)state {
  GxDraw *d = [self _apxChange];
  ApxDepthStencil *s = (ApxDepthStencil *)state ?: [[ApxDepthStencil alloc] initWithDescriptor:[MTLDepthStencilDescriptor new]];
  uint32_t front = d->front.reference, back = d->back.reference;
  d->depth_compare = s->_draw.depth_compare, d->depth_write = s->_draw.depth_write, d->stencil_test = s->_draw.stencil_test, d->front = s->_draw.front, d->back = s->_draw.back;
  d->front.reference = front, d->back.reference = back;
}
- (void)setDepthBias:(float)bias slopeScale:(float)slope clamp:(float)clamp { GxDraw *d = [self _apxChange]; d->bias = bias, d->bias_slope = slope, d->bias_clamp = clamp; }
- (void)setDepthClipMode:(MTLDepthClipMode)m { [self _apxChange]->clamp_depth = m == MTLDepthClipModeClamp; }
- (void)setStencilReferenceValue:(uint32_t)v { [self setStencilFrontReferenceValue:v backReferenceValue:v]; }
- (void)setStencilFrontReferenceValue:(uint32_t)front backReferenceValue:(uint32_t)back { GxDraw *d = [self _apxChange]; d->front.reference = front, d->back.reference = back; }
- (void)setViewport:(MTLViewport)v { [self setViewports:&v count:1]; }
- (void)setViewports:(const MTLViewport[])v count:(NSUInteger)n {
  if (!n || n > 16) ApxMetalMisuse(@"setViewports: there can be 1 to 16");
  GxDraw *d = [self _apxChange];
  d->nviewports = (int)n;
  for (NSUInteger k = 0; k < n; k++) d->viewports[k] = (GxViewport){v[k].originX, v[k].originY, v[k].width, v[k].height, v[k].znear, v[k].zfar};
}
- (void)setScissorRect:(MTLScissorRect)r { [self setScissorRects:&r count:1]; }
- (void)setScissorRects:(const MTLScissorRect[])r count:(NSUInteger)n {
  if (!n || n > 16) ApxMetalMisuse(@"setScissorRects: there can be 1 to 16");
  GxDraw *d = [self _apxChange];
  d->nscissors = (int)n;
  for (NSUInteger k = 0; k < n; k++) {
    if (r[k].x + r[k].width > _pass->_t.width || r[k].y + r[k].height > _pass->_t.height) ApxMetalMisuse([NSString stringWithFormat:@"setScissorRect: (%lu, %lu, %lu, %lu) reaches beyond the render pass (%u x %u)", r[k].x, r[k].y, r[k].width, r[k].height, _pass->_t.width, _pass->_t.height]);
    d->scissors[k] = (GxScissor){(uint32_t)r[k].x, (uint32_t)r[k].y, (uint32_t)r[k].width, (uint32_t)r[k].height};
  }
}
- (void)setVisibilityResultMode:(MTLVisibilityResultMode)mode offset:(NSUInteger)offset {
  GxDraw *d = [self _apxChange];
  d->visible = NULL;
  ApxBuffer *b = (ApxBuffer *)_pass->_d.visibilityResultBuffer;
  if (mode == MTLVisibilityResultModeDisabled) return;
  if (!b || offset % 8 || !ApxInside(offset, 8, b->_length)) ApxMetalMisuse(@"setVisibilityResultMode: there is no place for the result");
  uint64_t *at = d->visible = (uint64_t *)(void *)(b->_bytes + offset);
  [self _apxDo:^const char * { *at = 0; return NULL; }];
}
- (void)setThreadgroupMemoryLength:(NSUInteger)n offset:(NSUInteger)offset atIndex:(NSUInteger)i { if (n) apx_gap("Metal: memory of a tile"); }

- (void)setVertexBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->vertex_table stage:0 buffer:b offset:offset at:i]; }
- (void)setVertexBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)i { [self setVertexBuffer:b offset:offset atIndex:i]; [self _apxStride:stride at:i]; }
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)n atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->vertex_table stage:0 bytes:bytes length:n at:i]; }
- (void)setVertexBytes:(const void *)bytes length:(NSUInteger)n attributeStride:(NSUInteger)stride atIndex:(NSUInteger)i { [self setVertexBytes:bytes length:n atIndex:i]; [self _apxStride:stride at:i]; }
- (void)_apxStride:(NSUInteger)stride at:(NSUInteger)i {
  [self _apxChange];
  _state->_strides[i] = stride == MTLAttributeStrideStatic ? NO_STRIDE : (uint32_t)stride;
  if (stride != MTLAttributeStrideStatic) _state->_d.layouts[i].stride = (uint32_t)stride; else if (_state->_pipeline) _state->_d.layouts[i].stride = _state->_pipeline->_draw.layouts[i].stride;
}
- (void)setVertexBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)i { [self _apxMove:&[self _apxChange]->vertex_table stage:0 offset:offset at:i]; }
- (void)setVertexBufferOffset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)i { [self setVertexBufferOffset:offset atIndex:i]; [self _apxStride:stride at:i]; }
- (void)setVertexTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->vertex_table texture:t at:i]; }
- (void)setVertexSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i { [self setVertexSamplerState:s lodMinClamp:0 lodMaxClamp:INFINITY atIndex:i]; }
- (void)setVertexSamplerState:(id<MTLSamplerState>)s lodMinClamp:(float)least lodMaxClamp:(float)most atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->vertex_table sampler:s from:least to:most at:i]; }
- (void)setVertexBuffers:(id<MTLBuffer> const[])b offsets:(const NSUInteger[])offsets withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setVertexBuffer:b[k] offset:offsets[k] atIndex:r.location + k]; }
- (void)setVertexBuffers:(id<MTLBuffer> const[])b offsets:(const NSUInteger[])offsets attributeStrides:(const NSUInteger[])strides withRange:(NSRange)r {
  for (NSUInteger k = 0; k < r.length; k++) [self setVertexBuffer:b[k] offset:offsets[k] attributeStride:strides[k] atIndex:r.location + k];
}
- (void)setVertexTextures:(id<MTLTexture> const[])t withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setVertexTexture:t[k] atIndex:r.location + k]; }
- (void)setVertexSamplerStates:(id<MTLSamplerState> const[])s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setVertexSamplerState:s[k] atIndex:r.location + k]; }
- (void)setVertexSamplerStates:(id<MTLSamplerState> const[])s lodMinClamps:(const float[])least lodMaxClamps:(const float[])most withRange:(NSRange)r {
  for (NSUInteger k = 0; k < r.length; k++) [self setVertexSamplerState:s[k] lodMinClamp:least[k] lodMaxClamp:most[k] atIndex:r.location + k];
}
- (void)setFragmentBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->fragment_table stage:1 buffer:b offset:offset at:i]; }
- (void)setFragmentBytes:(const void *)bytes length:(NSUInteger)n atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->fragment_table stage:1 bytes:bytes length:n at:i]; }
- (void)setFragmentBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)i { [self _apxMove:&[self _apxChange]->fragment_table stage:1 offset:offset at:i]; }
- (void)setFragmentTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->fragment_table texture:t at:i]; }
- (void)setFragmentSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i { [self setFragmentSamplerState:s lodMinClamp:0 lodMaxClamp:INFINITY atIndex:i]; }
- (void)setFragmentSamplerState:(id<MTLSamplerState>)s lodMinClamp:(float)least lodMaxClamp:(float)most atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->fragment_table sampler:s from:least to:most at:i]; }
- (void)setFragmentBuffers:(id<MTLBuffer> const[])b offsets:(const NSUInteger[])offsets withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setFragmentBuffer:b[k] offset:offsets[k] atIndex:r.location + k]; }
- (void)setFragmentTextures:(id<MTLTexture> const[])t withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setFragmentTexture:t[k] atIndex:r.location + k]; }
- (void)setFragmentSamplerStates:(id<MTLSamplerState> const[])s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setFragmentSamplerState:s[k] atIndex:r.location + k]; }
- (void)setFragmentSamplerStates:(id<MTLSamplerState> const[])s lodMinClamps:(const float[])least lodMaxClamps:(const float[])most withRange:(NSRange)r {
  for (NSUInteger k = 0; k < r.length; k++) [self setFragmentSamplerState:s[k] lodMinClamp:least[k] lodMaxClamp:most[k] atIndex:r.location + k];
}
@end

// Its encoders are filled by several threads and run in the order in which they were made.
@interface ApxPartEncoder : ApxRenderEncoder { @package __weak ApxParallelEncoder *_whose; }
@end
@implementation ApxParallelEncoder {
  ApxPass *_pass;
  _Atomic int _living;
  NSMutableArray<ApxCommandBuffer *> *_owns;  // what the encoders keep
}
- (instancetype)initIn:(ApxCommandBuffer *)b pass:(MTLRenderPassDescriptor *)d {
  if (!(self = [super initIn:b])) return nil;
  ApxPass *pass = _pass = [[ApxPass alloc] initWithDescriptor:d buffer:b];
  [self _apxDo:^{ return [pass begin]; }];
  return self;
}
- (id<MTLRenderCommandEncoder>)renderCommandEncoder {
  if (_ended) ApxMetalMisuse(@"MTLParallelRenderCommandEncoder: an encoder was asked for after endEncoding");
  ApxEncoderInfo *part = [ApxEncoderInfo new];
  ApxCommandBuffer *own = [[ApxCommandBuffer alloc] init];  // what it keeps, kept apart from the other threads'
  own->_queue = _buffer->_queue;
  own->_part = YES;
  @synchronized (self) { [_buffer->_parts addObject:part]; [_buffer->_kept addObject:own]; if (!_owns) _owns = [NSMutableArray new]; [_owns addObject:own]; }
  ApxPartEncoder *e = [[ApxPartEncoder alloc] initPartIn:own info:part pass:_pass];
  e->_whose = self;
  _living++;
  return e;
}
- (void)_apxOneEnded { _living--; }
- (void)_apxLast {
  if (_living) ApxMetalMisuse(@"MTLParallelRenderCommandEncoder: endEncoding while one of its encoders has not ended");
  for (ApxCommandBuffer *own in _owns) {  // drawables and surfaces are busy as long as the whole command buffer
    for (IOSurface *s in own->_surfaces) { if (!_buffer->_surfaces) _buffer->_surfaces = [NSMutableSet new]; [_buffer->_surfaces addObject:s]; }
    for (id<ApxDrawable> d in own->_drawables) if ([_buffer->_drawables containsObject:d]) [d _apxWritten]; else [_buffer->_drawables addObject:d];
    [own->_drawables removeAllObjects];
  }
  _owns = nil;
  ApxEncoderInfo *last = [ApxEncoderInfo new];
  ApxPass *pass = _pass;
  [last->_work addObject:^{ return [pass finish]; }];
  [_buffer->_parts addObject:last];
}
- (void)setColorStoreAction:(MTLStoreAction)a atIndex:(NSUInteger)i { _pass->_d.colorAttachments[i].storeAction = a; }
- (void)setColorStoreActionOptions:(MTLStoreActionOptions)o atIndex:(NSUInteger)i {}
- (void)setDepthStoreAction:(MTLStoreAction)a { _pass->_d.depthAttachment.storeAction = a; }
- (void)setDepthStoreActionOptions:(MTLStoreActionOptions)o {}
- (void)setStencilStoreAction:(MTLStoreAction)a { _pass->_d.stencilAttachment.storeAction = a; }
- (void)setStencilStoreActionOptions:(MTLStoreActionOptions)o {}
@end
@implementation ApxPartEncoder
- (void)endEncoding { [super endEncoding]; [_whose _apxOneEnded]; }
@end

// ---- Computing ----
// For SceneKit, whose own threads shade: a kernel for `count` threads, now and here. NULL, or what went wrong.
typedef struct { void *bytes; size_t length; } ApxMetalMemory;
__attribute__((visibility("default"))) const char *ApxMetalRun(id<MTLComputePipelineState> state, const ApxMetalMemory *buffers, int nbuffers, const uint64_t *textures, int ntextures, const uint64_t *samplers, int nsamplers, uint32_t count) {
  ApxComputePipeline *p = (ApxComputePipeline *)state;
  if (!p || !count) return NULL;
  if (nbuffers > 31 || ntextures > 128 || nsamplers > 16) return "too many arguments";
  GxDispatch d = p->_dispatch;
  memset(&d.table, 0, sizeof d.table);
  for (int i = 0; i < nbuffers; i++) if (buffers[i].bytes && buffers[i].length) apxg_memory_add(buffers[i].bytes, buffers[i].length), d.table.buffers[i] = (uintptr_t)buffers[i].bytes;
  for (int i = 0; i < ntextures; i++) d.table.textures[i] = textures[i];
  for (int i = 0; i < nsamplers; i++) d.table.samplers[i] = samplers[i];
  uint32_t group = count < 256 ? count : 256;
  d.group[0] = group, d.group[1] = d.group[2] = 1, d.groups[0] = (count + group - 1) / group, d.groups[1] = d.groups[2] = 1, d.grid[0] = count, d.grid[1] = d.grid[2] = 1;
  const char *why = apxg_dispatch(&d);
  for (int i = 0; i < nbuffers; i++) if (buffers[i].bytes && buffers[i].length) apxg_memory_remove(buffers[i].bytes, buffers[i].length);
  return why;
}
@interface ApxDispatchState : NSObject { @package GxDispatch _d; uint32_t _strides[31]; ApxComputePipeline *_pipeline; }
@end
@implementation ApxDispatchState
@end
@implementation ApxComputeEncoder {
  ApxDispatchState *_state;
  BOOL _shared;
  MTLDispatchType _type;
  ApxBlitEncoder *_copies;
}
- (instancetype)initIn:(ApxCommandBuffer *)b type:(MTLDispatchType)type {
  if (!(self = [super initIn:b])) return nil;
  _type = type;
  _state = [ApxDispatchState new];
  for (int k = 0; k < 31; k++) _state->_strides[k] = NO_STRIDE;
  return self;
}
- (MTLDispatchType)dispatchType { return _type; }
- (GxDispatch *)_apxChange {
  if (_shared) {
    ApxDispatchState *s = [ApxDispatchState new];
    memcpy(&s->_d, &_state->_d, sizeof s->_d);
    memcpy(s->_strides, _state->_strides, sizeof s->_strides);
    s->_pipeline = _state->_pipeline;
    _state = s;
    _shared = NO;
  }
  return &_state->_d;
}
- (void)setComputePipelineState:(id<MTLComputePipelineState>)state {
  ApxComputePipeline *p = (ApxComputePipeline *)state;
  if (!p) ApxMetalMisuse(@"setComputePipelineState: nil");
  GxDispatch *d = [self _apxChange];
  d->program = p->_dispatch.program;
  memcpy(d->attributes, p->_dispatch.attributes, sizeof d->attributes);
  memcpy(d->layouts, p->_dispatch.layouts, sizeof d->layouts);
  for (int k = 0; k < 31; k++) if (_state->_strides[k] != NO_STRIDE) d->layouts[k].stride = _state->_strides[k];
  _state->_pipeline = p;
  [_buffer _apxKeep:p];
}
- (void)setBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->table stage:0 buffer:b offset:offset at:i]; }
- (void)setBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)i { [self setBuffer:b offset:offset atIndex:i]; [self _apxStride:stride at:i]; }
- (void)_apxStride:(NSUInteger)stride at:(NSUInteger)i {
  [self _apxChange];
  _state->_strides[i] = stride == MTLAttributeStrideStatic ? NO_STRIDE : (uint32_t)stride;
  if (stride != MTLAttributeStrideStatic) _state->_d.layouts[i].stride = (uint32_t)stride; else if (_state->_pipeline) _state->_d.layouts[i].stride = _state->_pipeline->_dispatch.layouts[i].stride;
}
- (void)setBufferOffset:(NSUInteger)offset atIndex:(NSUInteger)i { [self _apxMove:&[self _apxChange]->table stage:0 offset:offset at:i]; }
- (void)setBufferOffset:(NSUInteger)offset attributeStride:(NSUInteger)stride atIndex:(NSUInteger)i { [self setBufferOffset:offset atIndex:i]; [self _apxStride:stride at:i]; }
- (void)setBytes:(const void *)bytes length:(NSUInteger)n atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->table stage:0 bytes:bytes length:n at:i]; }
- (void)setBytes:(const void *)bytes length:(NSUInteger)n attributeStride:(NSUInteger)stride atIndex:(NSUInteger)i { [self setBytes:bytes length:n atIndex:i]; [self _apxStride:stride at:i]; }
- (void)setTexture:(id<MTLTexture>)t atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->table texture:t at:i]; }
- (void)setSamplerState:(id<MTLSamplerState>)s atIndex:(NSUInteger)i { [self setSamplerState:s lodMinClamp:0 lodMaxClamp:INFINITY atIndex:i]; }
- (void)setSamplerState:(id<MTLSamplerState>)s lodMinClamp:(float)least lodMaxClamp:(float)most atIndex:(NSUInteger)i { [self _apxTable:&[self _apxChange]->table sampler:s from:least to:most at:i]; }
- (void)setThreadgroupMemoryLength:(NSUInteger)n atIndex:(NSUInteger)i {
  if (i >= 31 || n % 16) ApxMetalMisuse(@"setThreadgroupMemoryLength: an index below 31 and a multiple of 16 bytes are wanted");
  [self _apxChange]->threadgroup_lengths[i] = (uint32_t)n;
}
- (void)setStageInRegion:(MTLRegion)r {  // "threads outside of the maximum stage-in data size have undefined behavior": so the size is not looked at
  GxDispatch *d = [self _apxChange];
  d->stage_in[0] = (uint32_t)r.origin.x, d->stage_in[1] = (uint32_t)r.origin.y, d->stage_in[2] = (uint32_t)r.origin.z;
}
- (void)_apxDispatch:(const char *(^)(GxDispatch *))set group:(MTLSize)group {
  if (!_state->_pipeline) ApxMetalMisuse(@"a dispatch without a compute pipeline state");
  if (!ApxGroupFits(group, _state->_pipeline->_most)) ApxMetalMisuse([NSString stringWithFormat:@"a threadgroup of %lu x %lu x %lu threads; this pipeline allows %lu", group.width, group.height, group.depth, _state->_pipeline->_most]);
  [self _apxFromTables];
  _shared = YES;
  ApxDispatchState *s = _state;
  [self _apxDo:^const char * {
    GxDispatch d = s->_d;
    d.group[0] = (uint32_t)group.width, d.group[1] = (uint32_t)group.height, d.group[2] = (uint32_t)group.depth;
    const char *why = set(&d);
    return why ?: d.groups[0] && d.groups[1] && d.groups[2] ? apxg_dispatch(&d) : NULL;
  }];
}
- (void)dispatchThreads:(MTLSize)n threadsPerThreadgroup:(MTLSize)group {
  [self _apxDispatch:^const char *(GxDispatch *d) {
    d->grid[0] = (uint32_t)n.width, d->grid[1] = (uint32_t)n.height, d->grid[2] = (uint32_t)n.depth;
    for (int k = 0; k < 3; k++) d->groups[k] = (d->grid[k] + d->group[k] - 1) / d->group[k];
    return NULL;
  } group:group];
}
static void groups(GxDispatch *d, const uint32_t n[3]) { for (int k = 0; k < 3; k++) d->groups[k] = n[k], d->grid[k] = n[k] * d->group[k]; }
- (void)dispatchThreadgroups:(MTLSize)n threadsPerThreadgroup:(MTLSize)group {
  [self _apxDispatch:^const char *(GxDispatch *d) { groups(d, (uint32_t[]){(uint32_t)n.width, (uint32_t)n.height, (uint32_t)n.depth}); return NULL; } group:group];
}
- (void)dispatchThreadgroupsWithIndirectBuffer:(id<MTLBuffer>)b indirectBufferOffset:(NSUInteger)offset threadsPerThreadgroup:(MTLSize)group {
  [_buffer _apxKeep:b];
  [self _apxDispatch:^const char *(GxDispatch *d) {
    uint32_t n[3];
    if (!ApxInside(offset, sizeof n, b.length)) return "the arguments of a dispatch lie beyond the end of their buffer";
    memcpy(n, ((ApxBuffer *)b)->_bytes + offset, sizeof n);
    groups(d, n);
    return NULL;
  } group:group];
}
- (void)_apxIndirect:(ApxIndirectBuffer *)b range:(const char *(^)(NSRange *))range {
  [self _apxFromTables];
  _shared = YES;
  ApxDispatchState *s = _state;
  [self _apxDo:^const char * {
    NSRange r;
    return range(&r) ?: [b _apxDispatch:r with:&s->_d pipeline:s->_pipeline];
  }];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)b withRange:(NSRange)range {
  [(ApxIndirectBuffer *)b _apxCheck:range];
  [self _apxIndirect:(ApxIndirectBuffer *)b range:^const char *(NSRange *r) { *r = range; return NULL; }];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)b indirectBuffer:(id<MTLBuffer>)from indirectBufferOffset:(NSUInteger)offset {
  [_buffer _apxKeep:from];
  [self _apxIndirect:(ApxIndirectBuffer *)b range:^const char *(NSRange *r) { return range_in((ApxBuffer *)from, offset, r); }];
}
- (void)_apxFromTables {
  if (!_tables[0]) return;
  ApxComputePipeline *p = _state->_pipeline;
  GxDispatch *d = [self _apxChange];
  [self _apxFill:&d->table layouts:d->layouts of:p ? p->_dispatch.layouts : open_strides from:_tables[0]];
}
- (void)setArgumentTable:(id<MTL4ArgumentTable>)t { _tables[0] = (ApxArgumentTable *)t; }
- (MTLStages)stages { return MTLStageDispatch | MTLStageBlit; }  // what it can do; UNDOCUMENTED whether only what was encoded counts
- (void)dispatchThreadgroupsWithIndirectBuffer:(MTLGPUAddress)at threadsPerThreadgroup:(MTLSize)group {
  [self _apxDispatch:^const char *(GxDispatch *d) {
    uint32_t n[3] = {0};
    const char *why = at_address(at, n, sizeof n);
    groups(d, n);
    return why;
  } group:group];
}
- (void)dispatchThreadsWithIndirectBuffer:(MTLGPUAddress)at {
  if (!_state->_pipeline) ApxMetalMisuse(@"a dispatch without a compute pipeline state");
  NSUInteger most = _state->_pipeline->_most;
  [self _apxDispatch:^const char *(GxDispatch *d) {
    MTLDispatchThreadsIndirectArguments a;
    const char *why = at_address(at, &a, sizeof a);
    if (why) return why;
    const uint32_t *g = a.threadsPerThreadgroup;
    if (!ApxGroupFits(MTLSizeMake(g[0], g[1], g[2]), most)) return "a dispatch has a threadgroup that its pipeline does not allow";
    for (int k = 0; k < 3; k++) d->group[k] = g[k], d->grid[k] = a.threadsPerGrid[k], d->groups[k] = (uint32_t)(((uint64_t)d->grid[k] + g[k] - 1) / g[k]);
    return NULL;
  } group:MTLSizeMake(1, 1, 1)];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)b indirectBuffer:(MTLGPUAddress)at { [self _apxIndirect:(ApxIndirectBuffer *)b range:^const char *(NSRange *r) { return range_at(at, r); }]; }
// Metal 4 copies with this encoder too. One for copies that puts its work beside this one's does it.
- (id)_apxCopies { if (_ended) ApxMetalMisuse(@"MTLCommandEncoder: a command after endEncoding"); if (!_copies && _four) _copies = [[ApxBlitEncoder alloc] _apxInitBeside:self]; return _copies; }
- (id)forwardingTargetForSelector:(SEL)s { return [ApxBlitEncoder instancesRespondToSelector:s] ? self._apxCopies : nil; }
- (BOOL)respondsToSelector:(SEL)s { return [super respondsToSelector:s] || (_four && [ApxBlitEncoder instancesRespondToSelector:s]); }
- (void)setBuffers:(id<MTLBuffer> const[])b offsets:(const NSUInteger[])offsets withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setBuffer:b[k] offset:offsets[k] atIndex:r.location + k]; }
- (void)setBuffers:(id<MTLBuffer> const[])b offsets:(const NSUInteger[])offsets attributeStrides:(const NSUInteger[])strides withRange:(NSRange)r {
  for (NSUInteger k = 0; k < r.length; k++) [self setBuffer:b[k] offset:offsets[k] attributeStride:strides[k] atIndex:r.location + k];
}
- (void)setTextures:(id<MTLTexture> const[])t withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setTexture:t[k] atIndex:r.location + k]; }
- (void)setSamplerStates:(id<MTLSamplerState> const[])s withRange:(NSRange)r { for (NSUInteger k = 0; k < r.length; k++) [self setSamplerState:s[k] atIndex:r.location + k]; }
- (void)setSamplerStates:(id<MTLSamplerState> const[])s lodMinClamps:(const float[])least lodMaxClamps:(const float[])most withRange:(NSRange)r {
  for (NSUInteger k = 0; k < r.length; k++) [self setSamplerState:s[k] lodMinClamp:least[k] lodMaxClamp:most[k] atIndex:r.location + k];
}
@end

// ---- Copying ----
@implementation ApxBlitEncoder
- (instancetype)_apxInitBeside:(ApxEncoder *)e { if ((self = [super init])) _buffer = e->_buffer, _info = e->_info; return self; }
- (void)generateMipmapsForTexture:(id<MTLTexture>)t {
  [_buffer _apxKeep:t];
  if (t.mipmapLevelCount < 2) ApxMetalMisuse(@"generateMipmapsForTexture: the texture has one level only");
  if (((ApxTexture *)t)->_gx.format->block_w > 1) ApxMetalMisuse(@"generateMipmapsForTexture: the texture is compressed");
  [self _apxDo:^const char * { apxg_mipmaps(&((ApxTexture *)t)->_gx); return NULL; }];
}
- (void)copyFromBuffer:(id<MTLBuffer>)a sourceOffset:(NSUInteger)from toBuffer:(id<MTLBuffer>)b destinationOffset:(NSUInteger)to size:(NSUInteger)n {
  if (!a || !b || !ApxInside(from, n, a.length) || !ApxInside(to, n, b.length)) ApxMetalMisuse([NSString stringWithFormat:@"copyFromBuffer: %lu bytes from %lu of %lu to %lu of %lu", n, from, a.length, to, b.length]);
  [_buffer _apxKeep:a];
  [_buffer _apxKeep:b];
  [self _apxDo:^const char * { memmove(((ApxBuffer *)b)->_bytes + to, ((ApxBuffer *)a)->_bytes + from, n); return NULL; }];
}
- (void)fillBuffer:(id<MTLBuffer>)b range:(NSRange)r value:(uint8_t)v {
  if (!b || !ApxInside(r.location, r.length, b.length)) ApxMetalMisuse(@"fillBuffer: the range lies beyond the end of the buffer");
  [_buffer _apxKeep:b];
  [self _apxDo:^const char * { memset(((ApxBuffer *)b)->_bytes + r.location, v, r.length); return NULL; }];
}
static MTLSize sizeOf(ApxTexture *t, NSUInteger level) { return MTLSizeMake(apxg_mip(t->_gx.width, (unsigned)level), apxg_mip(t->_gx.height, (unsigned)level), t->_gx.type == GX_3D ? apxg_mip(t->_gx.depth, (unsigned)level) : 1); }
- (void)copyFromTexture:(id<MTLTexture>)a toTexture:(id<MTLTexture>)b {
  NSUInteger la = 0, lb = 0;  // the largest levels that are as large as each other
  while (la < a.mipmapLevelCount && !MTL_SAME(sizeOf((ApxTexture *)a, la), sizeOf((ApxTexture *)b, 0))) la++;
  if (la == a.mipmapLevelCount) for (la = 0; lb < b.mipmapLevelCount && !MTL_SAME(sizeOf((ApxTexture *)a, 0), sizeOf((ApxTexture *)b, lb)); lb++) {}
  if (lb == b.mipmapLevelCount) ApxMetalMisuse(@"copyFromTexture: the textures have no level of the same size");
  [self copyFromTexture:a sourceSlice:0 sourceLevel:la toTexture:b destinationSlice:0 destinationLevel:lb sliceCount:MIN(((ApxTexture *)a)->_gx.slices, ((ApxTexture *)b)->_gx.slices)
             levelCount:MIN(a.mipmapLevelCount - la, b.mipmapLevelCount - lb)];
}
- (void)copyFromTexture:(id<MTLTexture>)a sourceSlice:(NSUInteger)sa sourceLevel:(NSUInteger)la toTexture:(id<MTLTexture>)b destinationSlice:(NSUInteger)sb destinationLevel:(NSUInteger)lb
             sliceCount:(NSUInteger)slices levelCount:(NSUInteger)levels {
  for (NSUInteger l = 0; l < levels; l++) for (NSUInteger s = 0; s < slices; s++)
    [self copyFromTexture:a sourceSlice:sa + s sourceLevel:la + l sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:sizeOf((ApxTexture *)a, la + l) toTexture:b destinationSlice:sb + s destinationLevel:lb + l
        destinationOrigin:MTLOriginMake(0, 0, 0)];
}
- (void)copyFromTexture:(id<MTLTexture>)from sourceSlice:(NSUInteger)sa sourceLevel:(NSUInteger)la sourceOrigin:(MTLOrigin)oa sourceSize:(MTLSize)n toTexture:(id<MTLTexture>)to
       destinationSlice:(NSUInteger)sb destinationLevel:(NSUInteger)lb destinationOrigin:(MTLOrigin)ob {
  ApxTexture *a = (ApxTexture *)from, *b = (ApxTexture *)to;
  if (!a || !b || a->_gx.format->bytes != b->_gx.format->bytes || a->_gx.samples != b->_gx.samples) ApxMetalMisuse(@"copyFromTexture: the textures differ in their formats or samples");
  [a _apxCheck:(MTLRegion){oa, n} level:la slice:sa];
  [b _apxCheck:(MTLRegion){ob, n} level:lb slice:sb];
  [_buffer _apxKeep:a];
  [_buffer _apxKeep:b];
  [self _apxDo:^const char * {
    const GxFormat *f = a->_gx.format;
    size_t wide = ApxBlocks(f, n.width, NO) * f->bytes * a->_gx.samples, high = ApxBlocks(f, n.height, YES);
    for (NSUInteger z = 0; z < n.depth; z++) for (size_t y = 0; y < high; y++)
      memmove([b _apxAt:MTLOriginMake(ob.x, ob.y / f->block_h + y, ob.z + z) level:lb slice:sb], [a _apxAt:MTLOriginMake(oa.x, oa.y / f->block_h + y, oa.z + z) level:la slice:sa], wide);
    [b _apxDecode:(MTLRegion){ob, n} level:lb slice:sb];
    return NULL;
  }];
}
// Between buffers and textures. A format with both depth and stencil can be copied only a part at a time, and lies in the buffer as that part alone.
- (void)_apxBuffer:(ApxBuffer *)b offset:(NSUInteger)offset row:(NSUInteger)row image:(NSUInteger)image size:(MTLSize)n texture:(ApxTexture *)t slice:(NSUInteger)slice level:(NSUInteger)level
            origin:(MTLOrigin)o options:(MTLBlitOption)options into:(BOOL)into {
  if (!b || !t) ApxMetalMisuse(@"a copy between a buffer and a texture: one is missing");
  MTLRegion r = {o, n};
  [t _apxCheck:r level:level slice:slice];
  const GxFormat *f = t->_gx.format;
  BOOL both = f->depth && f->stencil, stencil = both && options & MTLBlitOptionStencilFromDepthStencil;
  if (both && !(options & (MTLBlitOptionDepthFromDepthStencil | MTLBlitOptionStencilFromDepthStencil))) ApxMetalMisuse(@"a copy of a texture with depth and stencil has to say which of them");
  size_t each = stencil ? 1 : both ? 4 : f->bytes, wide = ApxBlocks(f, n.width, NO) * each * t->_gx.samples, high = ApxBlocks(f, n.height, YES);
  if (f->number >= 160 && f->number <= 167) row = wide;  // PVRTC has no rows
  if (!n.width || !n.height || !n.depth) return;
  size_t all;
  if ((high > 1 && row < wide) || !ApxSpan(wide, row, high, image, n.depth, &all) || !ApxInside(offset, all, b->_length)) ApxMetalMisuse([NSString stringWithFormat:@"a copy between a buffer and a texture reaches beyond the buffer (%lu bytes)", b->_length]);
  [_buffer _apxKeep:b];
  [_buffer _apxKeep:t];
  [self _apxDo:^const char * {
    if (!both) { [t _apxCopy:b->_bytes + offset row:row image:image region:r level:level slice:slice in:into]; return NULL; }
    for (NSUInteger z = 0; z < n.depth; z++) for (size_t y = 0; y < high; y++) {
      uint8_t *own = [t _apxAt:MTLOriginMake(o.x, o.y + y, o.z + z) level:level slice:slice] + (stencil ? 4 : 0), *other = b->_bytes + offset + image * z + row * y;
      for (size_t x = 0; x < n.width; x++) if (into) memcpy(own + x * f->bytes, other + x * each, each); else memcpy(other + x * each, own + x * f->bytes, each);
    }
    return NULL;
  }];
}
- (void)copyFromBuffer:(id<MTLBuffer>)b sourceOffset:(NSUInteger)offset sourceBytesPerRow:(NSUInteger)row sourceBytesPerImage:(NSUInteger)image sourceSize:(MTLSize)n toTexture:(id<MTLTexture>)t
      destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level destinationOrigin:(MTLOrigin)o {
  [self copyFromBuffer:b sourceOffset:offset sourceBytesPerRow:row sourceBytesPerImage:image sourceSize:n toTexture:t destinationSlice:slice destinationLevel:level destinationOrigin:o options:MTLBlitOptionNone];
}
- (void)copyFromBuffer:(id<MTLBuffer>)b sourceOffset:(NSUInteger)offset sourceBytesPerRow:(NSUInteger)row sourceBytesPerImage:(NSUInteger)image sourceSize:(MTLSize)n toTexture:(id<MTLTexture>)t
      destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level destinationOrigin:(MTLOrigin)o options:(MTLBlitOption)options {
  [self _apxBuffer:(ApxBuffer *)b offset:offset row:row image:image size:n texture:(ApxTexture *)t slice:slice level:level origin:o options:options into:YES];
}
- (void)copyFromTexture:(id<MTLTexture>)t sourceSlice:(NSUInteger)slice sourceLevel:(NSUInteger)level sourceOrigin:(MTLOrigin)o sourceSize:(MTLSize)n toBuffer:(id<MTLBuffer>)b
      destinationOffset:(NSUInteger)offset destinationBytesPerRow:(NSUInteger)row destinationBytesPerImage:(NSUInteger)image {
  [self copyFromTexture:t sourceSlice:slice sourceLevel:level sourceOrigin:o sourceSize:n toBuffer:b destinationOffset:offset destinationBytesPerRow:row destinationBytesPerImage:image options:MTLBlitOptionNone];
}
- (void)copyFromTexture:(id<MTLTexture>)t sourceSlice:(NSUInteger)slice sourceLevel:(NSUInteger)level sourceOrigin:(MTLOrigin)o sourceSize:(MTLSize)n toBuffer:(id<MTLBuffer>)b
      destinationOffset:(NSUInteger)offset destinationBytesPerRow:(NSUInteger)row destinationBytesPerImage:(NSUInteger)image options:(MTLBlitOption)options {
  [self _apxBuffer:(ApxBuffer *)b offset:offset row:row image:image size:n texture:(ApxTexture *)t slice:slice level:level origin:o options:options into:NO];
}
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)t {}
- (void)optimizeContentsForGPUAccess:(id<MTLTexture>)t slice:(NSUInteger)slice level:(NSUInteger)level {}
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)t {}
- (void)optimizeContentsForCPUAccess:(id<MTLTexture>)t slice:(NSUInteger)slice level:(NSUInteger)level {}
- (void)resolveCounters:(id<MTLCounterSampleBuffer>)b inRange:(NSRange)r destinationBuffer:(id<MTLBuffer>)to destinationOffset:(NSUInteger)offset {
  ApxCounterBuffer *samples = (ApxCounterBuffer *)b;
  if (!samples || !ApxInside(r.location, r.length, samples->_count)) ApxMetalMisuse(@"resolveCounters: samples that the buffer does not have");
  if (!to || offset > to.length || r.length > (to.length - offset) / 8) ApxMetalMisuse(@"resolveCounters: the destination is too short");
  [_buffer _apxKeep:to];
  [self _apxDo:^const char * { memcpy(((ApxBuffer *)to)->_bytes + offset, samples->_at + r.location, r.length * 8); return NULL; }];
}
- (void)resetCommandsInBuffer:(id<MTLIndirectCommandBuffer>)b withRange:(NSRange)r {
  [(ApxIndirectBuffer *)b _apxCheck:r];
  [self _apxDo:^const char * { [b resetWithRange:r]; return NULL; }];
}
- (void)copyIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)from sourceRange:(NSRange)r destination:(id<MTLIndirectCommandBuffer>)to destinationIndex:(NSUInteger)i {
  if (!from || !to) ApxMetalMisuse(@"copyIndirectCommandBuffer: one is missing");
  [(ApxIndirectBuffer *)from _apxCheck:r];
  [(ApxIndirectBuffer *)to _apxCheck:NSMakeRange(i, r.length)];
  [self _apxDo:^const char * { [(ApxIndirectBuffer *)from _apxCopy:r to:(ApxIndirectBuffer *)to at:i]; return NULL; }];
}
- (void)optimizeIndirectCommandBuffer:(id<MTLIndirectCommandBuffer>)b withRange:(NSRange)r { [(ApxIndirectBuffer *)b _apxCheck:r]; }
@end

// ---- Capture ----
@interface ApxCaptureScope : NSObject <MTLCaptureScope> { @package id<MTLCommandQueue> _queue; }
@end
@implementation ApxCaptureScope
@synthesize label = _label;
- (void)beginScope {}
- (void)endScope {}
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (id<MTLCommandQueue>)commandQueue { return _queue; }
@end
// Without Xcode a device writes captures only for an app whose Info.plist has MetalCaptureEnabled; here nobody can, and that is what is said.
@implementation MTLCaptureManager
@synthesize defaultCaptureScope = _scope;
+ (MTLCaptureManager *)sharedCaptureManager {
  static MTLCaptureManager *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [MTLCaptureManager new]; });
  return one;
}
- (instancetype)init { return [super init]; }
- (BOOL)supportsDestination:(MTLCaptureDestination)destination { return NO; }
- (id<MTLCaptureScope>)newCaptureScopeWithDevice:(id<MTLDevice>)device { return [ApxCaptureScope new]; }
- (id<MTLCaptureScope>)newCaptureScopeWithCommandQueue:(id<MTLCommandQueue>)queue { ApxCaptureScope *s = [ApxCaptureScope new]; s->_queue = queue; return s; }
- (BOOL)startCaptureWithDescriptor:(MTLCaptureDescriptor *)d error:(NSError **)error {
  if (error) *error = ApxMetalError(@"MTLCaptureError", MTLCaptureErrorNotSupported, @"Capturing is not supported.");
  return NO;
}
- (void)startCaptureWithDevice:(id<MTLDevice>)device {}
- (void)startCaptureWithCommandQueue:(id<MTLCommandQueue>)queue {}
- (void)startCaptureWithScope:(id<MTLCaptureScope>)scope {}
- (void)stopCapture {}
- (BOOL)isCapturing { return NO; }
@end
