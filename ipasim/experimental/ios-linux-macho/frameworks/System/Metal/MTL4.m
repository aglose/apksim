// Metal 4 over the same renderer. A command buffer of it is a coat around one of the older kind: that one is made at each begin and goes to the queue when it
// is committed. Its encoders are the older ones too, which know the few methods that are new (MTLCommands.m). The device does not say that it is of
// Metal 4's family, as much of that is not here; an app that asks takes the older way.
#import "Metal_Private.h"

NSErrorDomain const MTL4CommandQueueErrorDomain = @"MTL4CommandQueueErrorDomain";

// ---- Descriptors. Copies are made value by value: a descriptor may be changed after its use. ----
#define COPY(...) - (id)copyWithZone:(NSZone *)zone { typeof(self) c = [self.class new]; __VA_ARGS__; return c; }
@implementation MTL4CommandQueueDescriptor
COPY(c.label = _label, c.feedbackQueue = _feedbackQueue)
@end
@implementation MTL4CommandAllocatorDescriptor
COPY(c.label = _label)
@end
@implementation MTL4CommandBufferOptions
COPY()
@end
@implementation MTL4CommitOptions { @package NSMutableArray<MTL4CommitFeedbackHandler> *_handlers; }
- (void)addFeedbackHandler:(MTL4CommitFeedbackHandler)block { if (!_handlers) _handlers = [NSMutableArray new]; [_handlers addObject:[block copy]]; }
@end
@implementation MTL4ArgumentTableDescriptor
COPY(c.maxBufferBindCount = _maxBufferBindCount, c.maxTextureBindCount = _maxTextureBindCount, c.maxSamplerStateBindCount = _maxSamplerStateBindCount, c.initializeBindings = _initializeBindings,
     c.supportAttributeStrides = _supportAttributeStrides, c.label = _label)
@end
@implementation MTL4CounterHeapDescriptor
COPY(c.type = _type, c.count = _count)
@end
@implementation MTL4FunctionDescriptor
COPY()
@end
@implementation MTL4LibraryFunctionDescriptor
COPY(c.name = self.name, c.library = _library)
@end
@implementation MTL4SpecializedFunctionDescriptor
COPY(c.functionDescriptor = _functionDescriptor, c.specializedName = self.specializedName, c.constantValues = _constantValues)
@end
@implementation MTL4LibraryDescriptor
COPY(c.source = self.source, c.options = self.options, c.name = self.name)
@end
@implementation MTL4CompilerDescriptor
COPY(c.label = _label)
@end
@implementation MTL4CompilerTaskOptions
COPY()
@end
@implementation MTL4PipelineOptions
COPY(c.shaderReflection = _shaderReflection)
@end
@implementation MTL4PipelineDescriptor
COPY(c.label = _label, c.options = _options)
@end
@implementation MTL4ComputePipelineDescriptor
- (id)copyWithZone:(NSZone *)zone {
  MTL4ComputePipelineDescriptor *c = [super copyWithZone:zone];
  c.computeFunctionDescriptor = _computeFunctionDescriptor, c.threadGroupSizeIsMultipleOfThreadExecutionWidth = _threadGroupSizeIsMultipleOfThreadExecutionWidth;
  c.maxTotalThreadsPerThreadgroup = _maxTotalThreadsPerThreadgroup, c.requiredThreadsPerThreadgroup = _requiredThreadsPerThreadgroup;
  c.supportBinaryLinking = _supportBinaryLinking, c.supportIndirectCommandBuffers = _supportIndirectCommandBuffers;
  return c;
}
- (void)reset {
  self.label = nil, self.options = nil, _computeFunctionDescriptor = nil, _threadGroupSizeIsMultipleOfThreadExecutionWidth = _supportBinaryLinking = NO;
  _maxTotalThreadsPerThreadgroup = 0, _requiredThreadsPerThreadgroup = MTLSizeMake(0, 0, 0), _supportIndirectCommandBuffers = 0;
}
@end
@implementation MTL4RenderPipelineColorAttachmentDescriptor
- (instancetype)init { if ((self = [super init])) [self reset]; return self; }
COPY(c.pixelFormat = _pixelFormat, c.blendingState = _blendingState, c.sourceRGBBlendFactor = _sourceRGBBlendFactor, c.destinationRGBBlendFactor = _destinationRGBBlendFactor,
     c.sourceAlphaBlendFactor = _sourceAlphaBlendFactor, c.destinationAlphaBlendFactor = _destinationAlphaBlendFactor, c.rgbBlendOperation = _rgbBlendOperation,
     c.alphaBlendOperation = _alphaBlendOperation, c.writeMask = _writeMask)
- (void)reset {
  _pixelFormat = MTLPixelFormatInvalid, _blendingState = MTL4BlendStateDisabled, _sourceRGBBlendFactor = _sourceAlphaBlendFactor = MTLBlendFactorOne;
  _destinationRGBBlendFactor = _destinationAlphaBlendFactor = MTLBlendFactorZero, _rgbBlendOperation = _alphaBlendOperation = MTLBlendOperationAdd, _writeMask = MTLColorWriteMaskAll;
}
@end
@implementation MTL4RenderPipelineColorAttachmentDescriptorArray { MTL4RenderPipelineColorAttachmentDescriptor *_all[8]; }
- (MTL4RenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)i {
  if (i >= 8) ApxMetalMisuse([NSString stringWithFormat:@"MTL4RenderPipelineColorAttachmentDescriptorArray: there is no element %lu, only 8 of them", i]);
  return _all[i] ?: (_all[i] = [MTL4RenderPipelineColorAttachmentDescriptor new]);
}
- (void)setObject:(MTL4RenderPipelineColorAttachmentDescriptor *)a atIndexedSubscript:(NSUInteger)i { (void)self[i]; _all[i] = [a copy]; }
- (void)reset { for (int k = 0; k < 8; k++) _all[k] = nil; }
- (id)copyWithZone:(NSZone *)zone { MTL4RenderPipelineColorAttachmentDescriptorArray *c = [self.class new]; for (int k = 0; k < 8; k++) c->_all[k] = [_all[k] copy]; return c; }
@end
@implementation MTL4RenderPipelineDescriptor
- (instancetype)init { if ((self = [super init])) _colorAttachments = [MTL4RenderPipelineColorAttachmentDescriptorArray new], _rasterSampleCount = _maxVertexAmplificationCount = 1, _rasterizationEnabled = YES; return self; }
- (id)copyWithZone:(NSZone *)zone {
  MTL4RenderPipelineDescriptor *c = [super copyWithZone:zone];
  c.vertexFunctionDescriptor = _vertexFunctionDescriptor, c.fragmentFunctionDescriptor = _fragmentFunctionDescriptor, c.vertexDescriptor = _vertexDescriptor, c.rasterSampleCount = _rasterSampleCount;
  c.maxVertexAmplificationCount = _maxVertexAmplificationCount, c.alphaToCoverageState = _alphaToCoverageState, c.alphaToOneState = _alphaToOneState, c.rasterizationEnabled = _rasterizationEnabled;
  c.inputPrimitiveTopology = _inputPrimitiveTopology, c.supportVertexBinaryLinking = _supportVertexBinaryLinking, c.supportFragmentBinaryLinking = _supportFragmentBinaryLinking;
  c.supportIndirectCommandBuffers = _supportIndirectCommandBuffers, c->_colorAttachments = [_colorAttachments copy];
  return c;
}
- (void)reset {
  self.label = nil, self.options = nil, _vertexFunctionDescriptor = _fragmentFunctionDescriptor = nil, _vertexDescriptor = nil, _rasterSampleCount = _maxVertexAmplificationCount = 1;
  _alphaToCoverageState = 0, _alphaToOneState = 0, _rasterizationEnabled = YES, _inputPrimitiveTopology = 0, _supportVertexBinaryLinking = _supportFragmentBinaryLinking = NO, _supportIndirectCommandBuffers = 0;
  [_colorAttachments reset];
}
@end
@interface MTL4RenderPassDescriptor () { @package MTLRenderPassDescriptor *_d; }  // which has all that this one has, by the same names
@end
@implementation MTL4RenderPassDescriptor
- (instancetype)init { if ((self = [super init])) _d = [MTLRenderPassDescriptor new]; return self; }
#define PASS(type, get, set) - (type)get { return _d.get; } - (void)set:(type)v { _d.get = v; }
- (MTLRenderPassColorAttachmentDescriptorArray *)colorAttachments { return _d.colorAttachments; }
PASS(MTLRenderPassDepthAttachmentDescriptor *, depthAttachment, setDepthAttachment)
PASS(MTLRenderPassStencilAttachmentDescriptor *, stencilAttachment, setStencilAttachment)
PASS(id<MTLBuffer>, visibilityResultBuffer, setVisibilityResultBuffer)
PASS(NSUInteger, renderTargetArrayLength, setRenderTargetArrayLength)
PASS(NSUInteger, renderTargetWidth, setRenderTargetWidth)
PASS(NSUInteger, renderTargetHeight, setRenderTargetHeight)
PASS(NSUInteger, defaultRasterSampleCount, setDefaultRasterSampleCount)
PASS(NSUInteger, threadgroupMemoryLength, setThreadgroupMemoryLength)
PASS(NSUInteger, tileWidth, setTileWidth)
PASS(NSUInteger, tileHeight, setTileHeight)
- (void)setSamplePositions:(const MTLSamplePosition *)p count:(NSUInteger)n { [_d setSamplePositions:p count:n]; }
- (NSUInteger)getSamplePositions:(MTLSamplePosition *)p count:(NSUInteger)n { return [_d getSamplePositions:p count:n]; }
COPY(c->_d = [_d copy])
@end

// ---- Tables and heaps ----
@implementation ApxArgumentTable { NSUInteger _most[3]; }
@synthesize label = _label;
- (instancetype)initWithDescriptor:(MTL4ArgumentTableDescriptor *)d {
  if (!(self = [super init])) return nil;
  _label = [d.label copy], _most[0] = d.maxBufferBindCount, _most[1] = d.maxTextureBindCount, _most[2] = d.maxSamplerStateBindCount;
  for (int k = 0; k < 31; k++) _strides[k] = UINT32_MAX;
  return self;
}
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (void)_apxCheck:(NSUInteger)i of:(int)kind {
  if (i >= _most[kind]) ApxMetalMisuse([NSString stringWithFormat:@"MTL4ArgumentTable: index %lu in a table with room for %lu %s", i, _most[kind], (const char *[]){"buffers", "textures", "samplers"}[kind]]);
}
- (void)setAddress:(MTLGPUAddress)a atIndex:(NSUInteger)i { [self setAddress:a attributeStride:MTLAttributeStrideStatic atIndex:i]; }
- (void)setAddress:(MTLGPUAddress)a attributeStride:(NSUInteger)stride atIndex:(NSUInteger)i { [self _apxCheck:i of:0]; _buffers[i] = a, _strides[i] = stride == MTLAttributeStrideStatic ? UINT32_MAX : (uint32_t)stride; }
- (void)setResource:(MTLResourceID)r atBufferIndex:(NSUInteger)i { [self _apxCheck:i of:0]; _buffers[i] = r._impl; }
- (void)setTexture:(MTLResourceID)r atIndex:(NSUInteger)i { [self _apxCheck:i of:1]; _textures[i] = r._impl; }
- (void)setSamplerState:(MTLResourceID)r atIndex:(NSUInteger)i { [self _apxCheck:i of:2]; _samplers[i] = r._impl; }
@end
@implementation ApxCounterHeap
@synthesize label = _name;
- (NSUInteger)count { return _count; }
- (MTL4CounterHeapType)type { return MTL4CounterHeapTypeTimestamp; }
- (void)invalidateCounterRange:(NSRange)r {
  if (r.location > _count || r.length > _count - r.location) ApxMetalMisuse(@"invalidateCounterRange: entries that the heap does not have");
  for (NSUInteger k = 0; k < r.length; k++) _at[r.location + k] = 0;  // UNDOCUMENTED: what stands there then
}
@end

// ---- Work ----
@interface ApxAllocator : NSObject <MTL4CommandAllocator> { @package NSString *_name; }
@end
@implementation ApxAllocator  // command buffers have memory of their own, so there is nothing to give back
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _name; }
- (uint64_t)allocatedSize { return 0; }
- (void)reset {}
@end
@interface ApxCommandBuffer4 : NSObject <MTL4CommandBuffer> { @package ApxCommandBuffer *_b; BOOL _over; }
@end
@implementation ApxCommandBuffer4
@synthesize label = _label;
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (void)beginCommandBufferWithAllocator:(id<MTL4CommandAllocator>)a { [self beginCommandBufferWithAllocator:a options:nil]; }
- (void)beginCommandBufferWithAllocator:(id<MTL4CommandAllocator>)a options:(MTL4CommandBufferOptions *)o {
  static ApxCommandQueue *before;  // where command buffers are until they are committed; there is no limit to them
  static dispatch_once_t once;
  dispatch_once(&once, ^{ before = [[ApxCommandQueue alloc] initWithMax:NSIntegerMax]; });
  if (!a) ApxMetalMisuse(@"MTL4CommandBuffer: begin without an allocator");
  if (_b && !_over) ApxMetalMisuse(@"MTL4CommandBuffer: begin for one that has begun and not ended");
  _b = (ApxCommandBuffer *)[before commandBuffer], _b.label = _label, _over = NO;
}
- (ApxCommandBuffer *)_apxOpen { if (!_b || _over) ApxMetalMisuse(@"MTL4CommandBuffer: commands come after begin and before end"); return _b; }
- (void)endCommandBuffer {
  if (self._apxOpen->_open) ApxMetalMisuse(@"MTL4CommandBuffer: end while an encoder has not ended");
  _over = YES;
}
- (id<MTL4RenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTL4RenderPassDescriptor *)d { return [self renderCommandEncoderWithDescriptor:d options:0]; }
- (id<MTL4RenderCommandEncoder>)renderCommandEncoderWithDescriptor:(MTL4RenderPassDescriptor *)d options:(MTL4RenderEncoderOptions)o {
  if (!d) ApxMetalMisuse(@"MTL4CommandBuffer: a render pass without a descriptor");
  return [self._apxOpen _apxRender:d->_d options:o for:self];
}
- (id<MTL4ComputeCommandEncoder>)computeCommandEncoder { return [self._apxOpen _apxComputeFor:self]; }
- (void)useResidencySet:(id<MTLResidencySet>)s { [self._apxOpen useResidencySet:s]; }
- (void)useResidencySets:(const id<MTLResidencySet>[])s count:(NSUInteger)n { [self._apxOpen useResidencySets:s count:n]; }
- (void)pushDebugGroup:(NSString *)s {}
- (void)popDebugGroup {}
- (void)writeTimestampIntoHeap:(id<MTL4CounterHeap>)h atIndex:(NSUInteger)i {
  ApxCounterHeap *heap = (ApxCounterHeap *)h;
  if (!heap) ApxMetalMisuse(@"writeTimestampIntoHeap: there is no heap");
  [heap _apxCheck:i];
  ApxEncode(self._apxOpen, @[], ^const char * { [heap _apxTake:i]; return NULL; });
}
- (void)resolveCounterHeap:(id<MTL4CounterHeap>)h withRange:(NSRange)r intoBuffer:(MTL4BufferRange)to waitFence:(id<MTLFence>)wait updateFence:(id<MTLFence>)update {
  ApxCounterHeap *heap = (ApxCounterHeap *)h;
  if (!heap || r.location > heap->_count || r.length > heap->_count - r.location || to.length < r.length * 8) ApxMetalMisuse(@"resolveCounterHeap: a range that the heap does not have, or too small a place for it");
  ApxEncode(self._apxOpen, @[], ^const char * {
    if (!apxg_reachable(to.bufferAddress, r.length * 8)) return "counters are to be written where there is no buffer";
    memcpy((void *)to.bufferAddress, heap->_at + r.location, r.length * 8);
    return NULL;
  });
}
@end
@interface ApxFeedback : NSObject <MTL4CommitFeedback>
@end
@implementation ApxFeedback { @package NSError *_error; CFTimeInterval _from, _to; }
- (NSError *)error { return _error; }
- (CFTimeInterval)GPUStartTime { return _from; }
- (CFTimeInterval)GPUEndTime { return _to; }
@end
@interface ApxCommandQueue4 : NSObject <MTL4CommandQueue>
@end
@implementation ApxCommandQueue4 {
  ApxCommandQueue *_q;
  NSString *_label;
  dispatch_queue_t _tell;
}
- (instancetype)initWithDescriptor:(MTL4CommandQueueDescriptor *)d {
  if ((self = [super init])) _q = [[ApxCommandQueue alloc] initWithMax:0], _label = [d.label copy], _tell = d.feedbackQueue ?: dispatch_queue_create("Metal feedback", DISPATCH_QUEUE_SERIAL);
  return self;
}
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _label; }
- (void)commit:(const id<MTL4CommandBuffer>[])b count:(NSUInteger)n { [self commit:b count:n options:nil]; }
- (void)commit:(const id<MTL4CommandBuffer>[])all count:(NSUInteger)n options:(MTL4CommitOptions *)o {
  if (!n) return;
  NSArray<MTL4CommitFeedbackHandler> *handlers = o ? [o->_handlers copy] : nil;
  ApxFeedback *f = [ApxFeedback new];
  dispatch_queue_t tell = _tell;
  for (NSUInteger k = 0; k < n; k++) {
    ApxCommandBuffer4 *four = (ApxCommandBuffer4 *)all[k];
    ApxCommandBuffer *b = four ? four->_b : nil;
    if (!b || !four->_over) ApxMetalMisuse(@"MTL4CommandQueue: commit of a command buffer that has not ended, or that was committed already");
    four->_b = nil;
    if (o) [b addCompletedHandler:^(id<MTLCommandBuffer> done) {  // one after the other
      if (!k) f->_from = done.GPUStartTime;
      f->_to = done.GPUEndTime;
      if (done.error && !f->_error) f->_error = [NSError errorWithDomain:MTL4CommandQueueErrorDomain code:done.error.code == MTLCommandBufferErrorTimeout ? MTL4CommandQueueErrorTimeout : MTL4CommandQueueErrorInternal
                                                                userInfo:done.error.userInfo];
      if (k == n - 1) dispatch_async(tell, ^{ for (MTL4CommitFeedbackHandler h in handlers) h(f); });
    }];
    [b _apxMoveTo:_q];
    [b commit];
  }
}
- (void)signalEvent:(id<MTLEvent>)e value:(uint64_t)v { ApxCommandBuffer *b = (ApxCommandBuffer *)[_q commandBuffer]; [b encodeSignalEvent:e value:v]; [b commit]; }
- (void)waitForEvent:(id<MTLEvent>)e value:(uint64_t)v { ApxCommandBuffer *b = (ApxCommandBuffer *)[_q commandBuffer]; [b encodeWaitForEvent:e value:v]; [b commit]; }
// A drawable counts who writes to it from the moment that a pass is encoded, and is shown when they are done.
- (void)signalDrawable:(id<MTLDrawable>)d {}
- (void)waitForDrawable:(id<MTLDrawable>)d {}
- (void)addResidencySet:(id<MTLResidencySet>)s { [_q addResidencySet:s]; }
- (void)addResidencySets:(const id<MTLResidencySet>[])s count:(NSUInteger)n { [_q addResidencySets:s count:n]; }
- (void)removeResidencySet:(id<MTLResidencySet>)s { [_q removeResidencySet:s]; }
- (void)removeResidencySets:(const id<MTLResidencySet>[])s count:(NSUInteger)n { [_q removeResidencySets:s count:n]; }
@end

// ---- The compiler ----
@interface ApxCompiler : NSObject <MTL4Compiler> { @package NSString *_name; dispatch_queue_t _work; }
@end
@interface ApxCompilerTask : NSObject <MTL4CompilerTask>
@end
@implementation ApxCompilerTask {
  ApxCompiler *_compiler;
  dispatch_group_t _done;
  _Atomic MTL4CompilerTaskStatus _status;
}
- (instancetype)initWith:(ApxCompiler *)c work:(dispatch_block_t)work {
  if (!(self = [super init])) return nil;
  _compiler = c, _done = dispatch_group_create(), _status = MTL4CompilerTaskStatusScheduled;
  dispatch_group_async(_done, c->_work, ^{ self->_status = MTL4CompilerTaskStatusCompiling; work(); self->_status = MTL4CompilerTaskStatusFinished; });
  return self;
}
- (id<MTL4Compiler>)compiler { return _compiler; }
- (MTL4CompilerTaskStatus)status { return _status; }
- (void)waitUntilCompleted { dispatch_group_wait(_done, DISPATCH_TIME_FOREVER); }
@end
@implementation ApxCompiler
- (id<MTLDevice>)device { return ApxDevice.shared; }
- (NSString *)label { return _name; }
- (id<MTLLibrary>)newLibraryWithDescriptor:(MTL4LibraryDescriptor *)d error:(NSError **)error {
  id<MTLLibrary> l = [ApxDevice.shared newLibraryWithSource:d.source ?: @"" options:d.options error:error];
  l.label = d.name;
  return l;
}
- (id<MTLFunction>)_apxFunction:(MTL4FunctionDescriptor *)d error:(NSError **)error {
  MTL4SpecializedFunctionDescriptor *special = [d isKindOfClass:MTL4SpecializedFunctionDescriptor.class] ? (MTL4SpecializedFunctionDescriptor *)d : nil;
  MTL4LibraryFunctionDescriptor *plain = (MTL4LibraryFunctionDescriptor *)(special ? special.functionDescriptor : d);
  if (![plain isKindOfClass:MTL4LibraryFunctionDescriptor.class] || !plain.library || !plain.name) {
    if (error) *error = ApxMetalError(MTLLibraryErrorDomain, MTLLibraryErrorFunctionNotFound, @"The descriptor names no function of a library.");
    return nil;
  }
  id<MTLFunction> f = [plain.library newFunctionWithName:plain.name constantValues:special.constantValues ?: [MTLFunctionConstantValues new] error:error];
  if (f && special.specializedName) ((ApxFunction *)f)->_name = [special.specializedName copy];
  return f;
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)d compilerTaskOptions:(MTL4CompilerTaskOptions *)o error:(NSError **)error {
  MTLComputePipelineDescriptor *c = [MTLComputePipelineDescriptor new];
  if (!(c.computeFunction = [self _apxFunction:d.computeFunctionDescriptor error:error])) return nil;
  c.label = d.label, c.threadGroupSizeIsMultipleOfThreadExecutionWidth = d.threadGroupSizeIsMultipleOfThreadExecutionWidth, c.maxTotalThreadsPerThreadgroup = d.maxTotalThreadsPerThreadgroup;
  c.supportIndirectCommandBuffers = d.supportIndirectCommandBuffers == MTL4IndirectCommandBufferSupportStateEnabled;
  return [ApxDevice.shared newComputePipelineStateWithDescriptor:c options:0 reflection:NULL error:error];
}
- (id<MTLRenderPipelineState>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)any compilerTaskOptions:(MTL4CompilerTaskOptions *)o error:(NSError **)error {
  MTL4RenderPipelineDescriptor *d = (MTL4RenderPipelineDescriptor *)any;
  if (![d isKindOfClass:MTL4RenderPipelineDescriptor.class]) ApxMetalMisuse(@"MTL4Compiler: a render pipeline of a descriptor of another kind");
  MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new];
  if (!(r.vertexFunction = [self _apxFunction:d.vertexFunctionDescriptor error:error])) return nil;
  if (d.fragmentFunctionDescriptor && !(r.fragmentFunction = [self _apxFunction:d.fragmentFunctionDescriptor error:error])) return nil;
  r.label = d.label, r.vertexDescriptor = d.vertexDescriptor, r.rasterSampleCount = d.rasterSampleCount, r.rasterizationEnabled = d.rasterizationEnabled, r.inputPrimitiveTopology = d.inputPrimitiveTopology;
  r.alphaToCoverageEnabled = d.alphaToCoverageState == MTL4AlphaToCoverageStateEnabled, r.alphaToOneEnabled = d.alphaToOneState == MTL4AlphaToOneStateEnabled;
  r.supportIndirectCommandBuffers = d.supportIndirectCommandBuffers == MTL4IndirectCommandBufferSupportStateEnabled;
  for (NSUInteger k = 0; k < 8; k++) {
    MTL4RenderPipelineColorAttachmentDescriptor *a = d.colorAttachments[k];
    MTLRenderPipelineColorAttachmentDescriptor *b = r.colorAttachments[k];
    b.pixelFormat = a.pixelFormat, b.blendingEnabled = a.blendingState == MTL4BlendStateEnabled, b.writeMask = a.writeMask;
    b.sourceRGBBlendFactor = a.sourceRGBBlendFactor, b.destinationRGBBlendFactor = a.destinationRGBBlendFactor, b.rgbBlendOperation = a.rgbBlendOperation;
    b.sourceAlphaBlendFactor = a.sourceAlphaBlendFactor, b.destinationAlphaBlendFactor = a.destinationAlphaBlendFactor, b.alphaBlendOperation = a.alphaBlendOperation;
  }
  return [ApxDevice.shared newRenderPipelineStateWithDescriptor:r error:error];
}
- (id<MTLRenderPipelineState>)newRenderPipelineStateBySpecializationWithDescriptor:(MTL4PipelineDescriptor *)d pipeline:(id<MTLRenderPipelineState>)p error:(NSError **)error {
  return [self newRenderPipelineStateWithDescriptor:d compilerTaskOptions:nil error:error];  // the descriptor says all; nothing is saved by the one before
}
#define TASK(kind, make, handler) \
  id c = [d copy]; \
  return [[ApxCompilerTask alloc] initWith:self work:^{ NSError *error = nil; id<kind> made = make; handler(made, made ? nil : error); }];
- (id<MTL4CompilerTask>)newLibraryWithDescriptor:(MTL4LibraryDescriptor *)d completionHandler:(MTLNewLibraryCompletionHandler)h { TASK(MTLLibrary, [self newLibraryWithDescriptor:c error:&error], h) }
- (id<MTL4CompilerTask>)newComputePipelineStateWithDescriptor:(MTL4ComputePipelineDescriptor *)d compilerTaskOptions:(MTL4CompilerTaskOptions *)o completionHandler:(MTLNewComputePipelineStateCompletionHandler)h {
  TASK(MTLComputePipelineState, [self newComputePipelineStateWithDescriptor:c compilerTaskOptions:o error:&error], h)
}
- (id<MTL4CompilerTask>)newRenderPipelineStateWithDescriptor:(MTL4PipelineDescriptor *)d compilerTaskOptions:(MTL4CompilerTaskOptions *)o completionHandler:(MTLNewRenderPipelineStateCompletionHandler)h {
  TASK(MTLRenderPipelineState, [self newRenderPipelineStateWithDescriptor:c compilerTaskOptions:o error:&error], h)
}
@end

#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"  // the class says that it has the protocol, and this is where
@implementation ApxDevice (Four)
- (id<MTL4CommandQueue>)newMTL4CommandQueue { return [[ApxCommandQueue4 alloc] initWithDescriptor:nil]; }
- (id<MTL4CommandQueue>)newMTL4CommandQueueWithDescriptor:(MTL4CommandQueueDescriptor *)d error:(NSError **)error { return [[ApxCommandQueue4 alloc] initWithDescriptor:d]; }
- (id<MTL4CommandAllocator>)newCommandAllocator { return [ApxAllocator new]; }
- (id<MTL4CommandAllocator>)newCommandAllocatorWithDescriptor:(MTL4CommandAllocatorDescriptor *)d error:(NSError **)error { ApxAllocator *a = [ApxAllocator new]; a->_name = [d.label copy]; return a; }
- (id<MTL4CommandBuffer>)newCommandBuffer { return [ApxCommandBuffer4 new]; }
- (id<MTL4ArgumentTable>)newArgumentTableWithDescriptor:(MTL4ArgumentTableDescriptor *)d error:(NSError **)error {
  if (d.maxBufferBindCount > 31 || d.maxTextureBindCount > 128 || d.maxSamplerStateBindCount > 16) {
    if (error) *error = ApxMetalError(MTLLibraryErrorDomain, MTLLibraryErrorUnsupported, @"A table has at most 31 buffers, 128 textures and 16 samplers.");  // UNDOCUMENTED: which error
    return nil;
  }
  return [[ApxArgumentTable alloc] initWithDescriptor:d];
}
- (id<MTL4Compiler>)newCompilerWithDescriptor:(MTL4CompilerDescriptor *)d error:(NSError **)error {
  ApxCompiler *c = [ApxCompiler new];
  c->_name = [d.label copy], c->_work = dispatch_queue_create("Metal compiler", DISPATCH_QUEUE_SERIAL);
  return c;
}
- (id<MTL4CounterHeap>)newCounterHeapWithDescriptor:(MTL4CounterHeapDescriptor *)d error:(NSError **)error {
  MTLCounterSampleBufferDescriptor *b = [MTLCounterSampleBufferDescriptor new];
  b.sampleCount = d.count, b.storageMode = MTLStorageModeShared;
  ApxCounterHeap *h = d.type == MTL4CounterHeapTypeTimestamp && d.count && d.count <= 1 << 20 ? [[ApxCounterHeap alloc] initWithDescriptor:b] : nil;
  if (!h && error) *error = ApxMetalError(MTLCounterErrorDomain, MTLCounterSampleBufferErrorInvalid, @"The descriptor has no type, or a number of entries that is not supported.");
  return h;
}
- (NSUInteger)sizeOfCounterHeapEntry:(MTL4CounterHeapType)t { return t == MTL4CounterHeapTypeTimestamp ? sizeof(MTL4TimestampHeapEntry) : 0; }
@end
