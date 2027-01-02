// What stands beside the drawing: samples of the time, residency sets, binary archives, and files that are loaded into buffers and textures.
#import "Metal_Private.h"
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

NSErrorDomain const MTLBinaryArchiveDomain = @"MTLBinaryArchiveDomain", MTLIOErrorDomain = @"MTLIOErrorDomain";
uint64_t ApxNow(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000 + (uint64_t)t.tv_nsec;
}
uint64_t ApxNumber(void) { static _Atomic uint64_t last = 1ull << 40; return ++last; }  // apart from the handles of textures and samplers

// ---- Counters: the time alone, in nanoseconds of the clock that sampleTimestamps: reads ----
@interface ApxCounter : NSObject <MTLCounter>
@end
@implementation ApxCounter
- (NSString *)name { return MTLCommonCounterTimestamp; }
@end
@interface ApxCounterSet : NSObject <MTLCounterSet>
@end
@implementation ApxCounterSet
- (NSString *)name { return MTLCommonCounterSetTimestamp; }
- (NSArray<id<MTLCounter>> *)counters { static NSArray *all; static dispatch_once_t once; dispatch_once(&once, ^{ all = @[[ApxCounter new]]; }); return all; }
+ (NSArray<id<MTLCounterSet>> *)all { static NSArray *all; static dispatch_once_t once; dispatch_once(&once, ^{ all = @[[ApxCounterSet new]]; }); return all; }
@end
@implementation ApxCounterBuffer {
  NSString *_label;
  MTLStorageMode _mode;
}
- (instancetype)initWithDescriptor:(MTLCounterSampleBufferDescriptor *)d {
  if (!(self = [super init])) return nil;
  _label = [d.label copy], _mode = d.storageMode, _count = d.sampleCount, _at = malloc(_count * 8);
  if (!_at) return nil;
  for (NSUInteger k = 0; k < _count; k++) _at[k] = MTLCounterErrorValue;  // UNDOCUMENTED for one that was never taken
  return self;
}
- (void)dealloc { free(_at); }
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _label; }
- (NSUInteger)sampleCount { return _count; }
- (NSData *)resolveCounterRange:(NSRange)r {
  if (_mode == MTLStorageModePrivate) return nil;
  if (r.location > _count || r.length > _count - r.location) ApxMetalMisuse(@"resolveCounterRange: samples that the buffer does not have");
  return [NSData dataWithBytes:_at + r.location length:r.length * sizeof(MTLCounterResultTimestamp)];
}
- (void)_apxCheck:(NSUInteger)i { if (i != MTLCounterDontSample && i >= _count) ApxMetalMisuse([NSString stringWithFormat:@"sample %lu of a buffer that has room for %lu", i, _count]); }
- (void)_apxTake:(NSUInteger)i { if (i != MTLCounterDontSample) _at[i] = ApxNow(); }
@end

// ---- Residency sets: all memory is always there, so they only know what is in them ----
@interface ApxResidencySet : NSObject <MTLResidencySet>
@end
@implementation ApxResidencySet {
  NSString *_label;
  NSMutableOrderedSet *_staged;
  NSOrderedSet *_now;
  uint64_t _bytes;
}
- (instancetype)initWithDescriptor:(MTLResidencySetDescriptor *)d { if ((self = [super init])) _label = [d.label copy], _staged = [NSMutableOrderedSet new], _now = [NSOrderedSet new]; return self; }
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _label; }
- (void)addAllocation:(id<MTLAllocation>)a { if (a) @synchronized (self) { [_staged addObject:a]; } }
- (void)addAllocations:(id<MTLAllocation> const[])a count:(NSUInteger)n { for (NSUInteger k = 0; k < n; k++) [self addAllocation:a[k]]; }
- (void)removeAllocation:(id<MTLAllocation>)a { if (a) @synchronized (self) { [_staged removeObject:a]; } }
- (void)removeAllocations:(id<MTLAllocation> const[])a count:(NSUInteger)n { for (NSUInteger k = 0; k < n; k++) [self removeAllocation:a[k]]; }
- (void)removeAllAllocations { @synchronized (self) { [_staged removeAllObjects]; } }
- (void)commit {
  @synchronized (self) {
    _now = [_staged copy], _bytes = 0;
    for (id<MTLAllocation> a in _now) _bytes += a.allocatedSize;
  }
}
- (BOOL)containsAllocation:(id<MTLAllocation>)a { @synchronized (self) { return a && [_now containsObject:a]; } }  // UNDOCUMENTED: what is only staged is not in it
- (NSArray<id<MTLAllocation>> *)allAllocations { @synchronized (self) { return _now.array; } }
- (NSUInteger)allocationCount { @synchronized (self) { return _now.count; } }
- (uint64_t)allocatedSize { @synchronized (self) { return _bytes; } }
- (void)requestResidency {}
- (void)endResidency {}
@end

// ---- Binary archives: nothing is compiled that would be worth to be kept, so one knows the names of the functions of its pipelines ----
@implementation ApxBinaryArchive { NSMutableSet<NSString *> *_names; }
@synthesize label = _label;
static NSString *const HEAD = @"APXMETALARCHIVE 1";
- (instancetype)initWithDescriptor:(MTLBinaryArchiveDescriptor *)d error:(NSError **)error {
  if (!(self = [super init])) return nil;
  _names = [NSMutableSet new];
  if (!d.url) return self;
  NSString *text = [NSString stringWithContentsOfURL:d.url encoding:NSUTF8StringEncoding error:NULL];
  NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
  if (![lines.firstObject isEqualToString:HEAD]) {  // one that a device wrote is for that device, and is refused elsewhere too
    if (error) *error = ApxMetalError(MTLBinaryArchiveDomain, MTLBinaryArchiveErrorInvalidFile, @"The file is not a binary archive of this device.");
    return nil;
  }
  for (NSUInteger k = 1; k < lines.count; k++) if (lines[k].length) [_names addObject:lines[k]];
  return self;
}
- (id<MTLDevice>)device { return ApxDevice.shared; }
+ (NSString *)nameOf:(id)d {
  if ([d isKindOfClass:MTLRenderPipelineDescriptor.class]) return [NSString stringWithFormat:@"render %@ %@", ((MTLRenderPipelineDescriptor *)d).vertexFunction.name, ((MTLRenderPipelineDescriptor *)d).fragmentFunction.name ?: @"-"];
  return [@"compute " stringByAppendingString:((MTLComputePipelineDescriptor *)d).computeFunction.name ?: @"-"];
}
- (void)_apxAdd:(NSString *)name { @synchronized (self) { [_names addObject:name]; } }
- (BOOL)addComputePipelineFunctionsWithDescriptor:(MTLComputePipelineDescriptor *)d error:(NSError **)error {
  if (![ApxDevice.shared newComputePipelineStateWithDescriptor:d options:0 reflection:NULL error:error]) return NO;
  return [self _apxAdd:[ApxBinaryArchive nameOf:d]], YES;
}
- (BOOL)addRenderPipelineFunctionsWithDescriptor:(MTLRenderPipelineDescriptor *)d error:(NSError **)error {
  if (![ApxDevice.shared newRenderPipelineStateWithDescriptor:d error:error]) return NO;
  return [self _apxAdd:[ApxBinaryArchive nameOf:d]], YES;
}
- (BOOL)addFunctionWithDescriptor:(MTLFunctionDescriptor *)d library:(id<MTLLibrary>)library error:(NSError **)error {
  id<MTLFunction> f = [library newFunctionWithDescriptor:d error:error];
  if (f) [self _apxAdd:[@"function " stringByAppendingString:f.name]];
  return f != nil;
}
- (BOOL)serializeToURL:(NSURL *)url error:(NSError **)error {
  NSArray *all;
  @synchronized (self) { all = [_names.allObjects sortedArrayUsingSelector:@selector(compare:)]; }
  return [[NSString stringWithFormat:@"%@\n%@\n", HEAD, [all componentsJoinedByString:@"\n"]] writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:error];
}
+ (BOOL)misses:(id)d options:(MTLPipelineOption)options error:(NSError **)error {
  NSArray<id<MTLBinaryArchive>> *archives = ((MTLRenderPipelineDescriptor *)d).binaryArchives;
  if (!(options & MTLPipelineOptionFailOnBinaryArchiveMiss) || !archives.count) return NO;
  NSString *name = [self nameOf:d];
  for (ApxBinaryArchive *a in archives) @synchronized (a) { if ([a->_names containsObject:name]) return NO; }
  if (error) *error = ApxMetalError(MTLBinaryArchiveDomain, MTLBinaryArchiveErrorCompilationFailure, @"None of the binary archives has the pipeline.");  // UNDOCUMENTED: which error
  return YES;
}
@end

// ---- Files into memory ----
@interface ApxFileHandle : NSObject <MTLIOFileHandle> { @package int _file; }
@end
@implementation ApxFileHandle
@synthesize label = _label;
- (void)dealloc { if (_file >= 0) close(_file); }
@end
@interface ApxFileQueue : NSObject <MTLIOCommandQueue> { @package dispatch_queue_t _work; }
@end
typedef NSString *(^Load)(void);  // what went wrong, or nil
@interface ApxFileStep : NSObject { @package Load _load; ApxBuffer *_told; NSUInteger _at; }  // told: no load, but where the status of those before it goes
@end
@implementation ApxFileStep
@end
@interface ApxFileCommands : NSObject <MTLIOCommandBuffer>
@end
@implementation ApxFileCommands {
  ApxFileQueue *_queue;
  NSMutableArray<ApxFileStep *> *_steps;
  NSMutableArray<MTLIOCommandBufferHandler> *_handlers;
  dispatch_group_t _done;
  BOOL _committed;
  _Atomic BOOL _cancelled;
  _Atomic MTLIOStatus _status;
}
@synthesize label = _label, error = _error;
- (instancetype)initWithQueue:(ApxFileQueue *)q {
  if ((self = [super init])) _queue = q, _steps = [NSMutableArray new], _handlers = [NSMutableArray new], _done = dispatch_group_create();
  return self;
}
- (MTLIOStatus)status { return _status; }
- (void)_apxAdd:(Load)load told:(id<MTLBuffer>)b at:(NSUInteger)at {
  if (_committed) ApxMetalMisuse(@"MTLIOCommandBuffer: a command after commit");
  ApxFileStep *s = [ApxFileStep new];
  s->_load = load, s->_told = (ApxBuffer *)b, s->_at = at;
  [_steps addObject:s];
}
- (void)_apxAdd:(Load)load { [self _apxAdd:load told:nil at:0]; }
static void opened(id h) { if (!h) ApxMetalMisuse(@"MTLIOCommandBuffer: a load without a file"); }
static BOOL whole(ApxFileHandle *h, void *to, size_t n, size_t offset) {
  for (size_t at = 0; at < n;) {
    ssize_t got = pread(h->_file, (uint8_t *)to + at, n - at, (off_t)(offset + at));
    if (got <= 0) return NO;
    at += (size_t)got;
  }
  return YES;
}
static NSString *const SHORT = @"The file ends before what is to be loaded.";
- (void)loadBytes:(void *)to size:(NSUInteger)n sourceHandle:(id<MTLIOFileHandle>)h sourceHandleOffset:(NSUInteger)offset {
  opened(h);
  [self _apxAdd:^NSString * { return whole((ApxFileHandle *)h, to, n, offset) ? nil : SHORT; }];
}
- (void)loadBuffer:(id<MTLBuffer>)b offset:(NSUInteger)at size:(NSUInteger)n sourceHandle:(id<MTLIOFileHandle>)h sourceHandleOffset:(NSUInteger)offset {
  opened(h);
  if (!b || !ApxInside(at, n, b.length)) ApxMetalMisuse(@"loadBuffer: the range lies beyond the end of the buffer");
  [self _apxAdd:^NSString * { return whole((ApxFileHandle *)h, ((ApxBuffer *)b)->_bytes + at, n, offset) ? nil : SHORT; }];
}
- (void)loadTexture:(id<MTLTexture>)texture slice:(NSUInteger)slice level:(NSUInteger)level size:(MTLSize)size sourceBytesPerRow:(NSUInteger)row sourceBytesPerImage:(NSUInteger)image
  destinationOrigin:(MTLOrigin)origin sourceHandle:(id<MTLIOFileHandle>)h sourceHandleOffset:(NSUInteger)offset {
  ApxTexture *t = (ApxTexture *)texture;
  opened(h);
  if (!t) ApxMetalMisuse(@"loadTexture: there is no texture");
  MTLRegion r = {origin, size};
  [t _apxCheck:r level:level slice:slice];
  [self _apxAdd:^NSString * {
    const GxFormat *f = t->_gx.format;
    size_t wide = ApxBlocks(f, size.width, NO) * f->bytes * t->_gx.samples, high = ApxBlocks(f, size.height, YES), all;
    if (!wide || !high || !size.depth) return nil;
    struct stat s;
    if (!ApxSpan(wide, row, high, image, size.depth, &all) || fstat(((ApxFileHandle *)h)->_file, &s) || (high > 1 && row < wide) || !ApxInside(offset, all, (size_t)s.st_size)) return SHORT;
    NSMutableData *d = [NSMutableData dataWithLength:all];
    if (!d || !whole((ApxFileHandle *)h, d.mutableBytes, all, offset)) return SHORT;
    [t _apxCopy:d.mutableBytes row:row image:image region:r level:level slice:slice in:YES];
    return nil;
  }];
}
- (void)copyStatusToBuffer:(id<MTLBuffer>)b offset:(NSUInteger)offset {
  if (!b || !ApxInside(offset, sizeof(MTLIOStatus), b.length)) ApxMetalMisuse(@"copyStatusToBuffer: there is no room for it");
  // UNDOCUMENTED: that of the commands before this one, in the size of the type
  [self _apxAdd:nil told:b at:offset];
}
- (void)waitForEvent:(id<MTLSharedEvent>)e value:(uint64_t)v { [self _apxAdd:^NSString * { return [(ApxEvent *)e _apxWait:v] ? nil : @"Nobody signalled the event that is waited for."; }]; }
- (void)signalEvent:(id<MTLSharedEvent>)e value:(uint64_t)v { [self _apxAdd:^NSString * { e.signaledValue = v; return nil; }]; }
- (void)addBarrier {}  // commands run in their order
- (void)pushDebugGroup:(NSString *)s {}
- (void)popDebugGroup {}
- (void)enqueue {}  // UNDOCUMENTED for one that is committed later than the next: here those run in the order of their commits
- (void)tryCancel { _cancelled = YES; }
- (void)addCompletedHandler:(MTLIOCommandBufferHandler)block {
  if (_committed) ApxMetalMisuse(@"MTLIOCommandBuffer: a handler was added after commit");
  [_handlers addObject:[block copy]];
}
- (void)commit {
  if (_committed) ApxMetalMisuse(@"MTLIOCommandBuffer: commit was called twice");
  _committed = YES;
  dispatch_group_async(_done, _queue->_work, ^{
    @autoreleasepool {
      NSString *why = nil;
      MTLIOStatus status = MTLIOStatusComplete;
      for (ApxFileStep *s in self->_steps) {  // nothing is loaded after a failure, but who asked for the status is told of it
        if (s->_told) memcpy(s->_told->_bytes + s->_at, &status, sizeof status);
        else if (status == MTLIOStatusComplete) status = self->_cancelled ? MTLIOStatusCancelled : (why = s->_load()) ? MTLIOStatusError : status;
      }
      [self->_steps removeAllObjects];
      if (why) self->_error = ApxMetalError(MTLIOErrorDomain, MTLIOErrorInternal, why);
      self->_status = status;
      for (MTLIOCommandBufferHandler h in self->_handlers) h(self);
      [self->_handlers removeAllObjects];
    }
  });
}
- (void)waitUntilCompleted {
  if (!_committed) ApxMetalMisuse(@"MTLIOCommandBuffer: waiting for one that was not committed");
  dispatch_group_wait(_done, DISPATCH_TIME_FOREVER);
}
@end
@implementation ApxFileQueue
@synthesize label = _label;
- (instancetype)init { if ((self = [super init])) _work = dispatch_queue_create("Metal files", DISPATCH_QUEUE_SERIAL); return self; }
- (id<MTLIOCommandBuffer>)commandBuffer { return [[ApxFileCommands alloc] initWithQueue:self]; }
- (id<MTLIOCommandBuffer>)commandBufferWithUnretainedReferences { return [self commandBuffer]; }
- (void)enqueueBarrier {}
@end

#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"  // the class says that it has the protocol, and this is where
@implementation ApxDevice (More)
- (NSArray<id<MTLCounterSet>> *)counterSets { return ApxCounterSet.all; }
- (BOOL)supportsCounterSampling:(MTLCounterSamplingPoint)point { return point != MTLCounterSamplingPointAtTileDispatchBoundary; }
- (id<MTLCounterSampleBuffer>)newCounterSampleBufferWithDescriptor:(MTLCounterSampleBufferDescriptor *)d error:(NSError **)error {
  NSString *why = !d.counterSet ? @"The descriptor has no set of counters." : !d.sampleCount || d.sampleCount > 1 << 20 ? @"The number of samples is not supported." : nil;
  ApxCounterBuffer *b = why ? nil : [[ApxCounterBuffer alloc] initWithDescriptor:d];
  if (!b && error) *error = ApxMetalError(MTLCounterErrorDomain, why ? MTLCounterSampleBufferErrorInvalid : MTLCounterSampleBufferErrorOutOfMemory, why ?: @"There is no memory for the samples.");
  return b;
}
- (uint64_t)queryTimestampFrequency { return 1000000000; }
- (id<MTLResidencySet>)newResidencySetWithDescriptor:(MTLResidencySetDescriptor *)d error:(NSError **)error { return [[ApxResidencySet alloc] initWithDescriptor:d]; }
- (id<MTLIndirectCommandBuffer>)newIndirectCommandBufferWithDescriptor:(MTLIndirectCommandBufferDescriptor *)d maxCommandCount:(NSUInteger)n options:(MTLResourceOptions)o {
  return [[ApxIndirectBuffer alloc] initWithDescriptor:d count:n options:o];
}
- (id<MTLBinaryArchive>)newBinaryArchiveWithDescriptor:(MTLBinaryArchiveDescriptor *)d error:(NSError **)error { return [[ApxBinaryArchive alloc] initWithDescriptor:d error:error]; }
- (id<MTLIOCommandQueue>)newIOCommandQueueWithDescriptor:(MTLIOCommandQueueDescriptor *)d error:(NSError **)error { return [ApxFileQueue new]; }
- (id<MTLIOFileHandle>)newIOFileHandleWithURL:(NSURL *)url error:(NSError **)error {
  int file = url.isFileURL ? open(url.fileSystemRepresentation, O_RDONLY | O_CLOEXEC) : -1;
  if (file < 0) { if (error) *error = ApxMetalError(MTLIOErrorDomain, MTLIOErrorURLInvalid, @"The file cannot be opened."); return nil; }
  ApxFileHandle *h = [ApxFileHandle new];
  h->_file = file;
  return h;
}
// The files that Apple's tools and MTLIOCompressionContext write have no public description.
- (id<MTLIOFileHandle>)newIOFileHandleWithURL:(NSURL *)url compressionMethod:(MTLIOCompressionMethod)method error:(NSError **)error {
  apx_gap("Metal: compressed files for an MTLIOCommandQueue");
  if (error) *error = ApxMetalError(MTLIOErrorDomain, MTLIOErrorInternal, @"Compressed files are not supported.");
  return nil;
}
- (id<MTLIOFileHandle>)newIOHandleWithURL:(NSURL *)url error:(NSError **)error { return [self newIOFileHandleWithURL:url error:error]; }
- (id<MTLIOFileHandle>)newIOHandleWithURL:(NSURL *)url compressionMethod:(MTLIOCompressionMethod)method error:(NSError **)error { return [self newIOFileHandleWithURL:url compressionMethod:method error:error]; }
// What the families that this device is of do not have.
- (BOOL)supportsRaytracing { return NO; }
- (BOOL)supportsRaytracingFromRender { return NO; }
- (BOOL)supportsPrimitiveMotionBlur { return NO; }
- (BOOL)supportsDynamicLibraries { return NO; }
- (BOOL)supportsRenderDynamicLibraries { return NO; }
- (BOOL)supportsPlacementSparse { return NO; }
- (BOOL)supportsRasterizationRateMapWithLayerCount:(NSUInteger)n { return NO; }
- (BOOL)supportsVertexAmplificationCount:(NSUInteger)n { return n == 1; }
- (NSUInteger)sparseTileSizeInBytes { return 0; }
- (NSUInteger)maximumConcurrentCompilationTaskCount { return MAX((NSUInteger)NSProcessInfo.processInfo.activeProcessorCount, 1ul); }
@end
