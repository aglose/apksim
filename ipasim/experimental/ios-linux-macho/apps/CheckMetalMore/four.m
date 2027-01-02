// Metal 4: a compute pass that copies too and a render pass, with argument tables, times and what is said after the work. And a screen that may not be recorded.
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import "Check.h"

static NSString *const source = @"#include <metal_stdlib>\nusing namespace metal;\n"
"constant float bright [[function_constant(0)]];\n"
"struct V { float2 at [[attribute(0)]]; float4 color [[attribute(1)]]; };\n"
"struct O { float4 at [[position]]; float4 color; float2 uv; };\n"
"vertex O corner(V v [[stage_in]]) { return {float4(v.at, 0.5, 1), v.color, v.at * float2(0.5, -0.5) + 0.5}; }\n"
"fragment float4 painted(O o [[stage_in]], texture2d<float> t [[texture(1)]], sampler s [[sampler(0)]]) { return o.color * t.sample(s, o.uv) * bright; }\n"
"kernel void triple(device uint *a [[buffer(0)]], constant uint &by [[buffer(2)]], uint i [[thread_position_in_grid]]) { a[i] = a[i] * 3 + by; }\n";

static void ended(id<MTL4CommandQueue> q, id<MTL4CommandBuffer> b, NSInteger want) {  // of MTL4CommandQueueError
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  __block NSInteger code = -1;
  MTL4CommitOptions *o = [MTL4CommitOptions new];
  [o addFeedbackHandler:^(id<MTL4CommitFeedback> f) {
    code = f.error ? f.error.code : 0;
    CHECK(f.error ? [f.error.domain isEqual:MTL4CommandQueueErrorDomain] : f.GPUEndTime >= f.GPUStartTime && f.GPUStartTime > 0);
    dispatch_semaphore_signal(done);
  }];
  [q commit:&b count:1 options:o];
  CHECK(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)));
  if (code != want) NSLog(@"FAIL the queue says %ld", (long)code);
  CHECK(code == want);
}
static MTL4LibraryFunctionDescriptor *named(id<MTLLibrary> l, NSString *name) { MTL4LibraryFunctionDescriptor *f = [MTL4LibraryFunctionDescriptor new]; f.library = l, f.name = name; return f; }
static uint32_t pixel(id<MTLTexture> t, NSUInteger x, NSUInteger y) { uint32_t p; [t getBytes:&p bytesPerRow:4 fromRegion:MTLRegionMake2D(x, y, 1, 1) mipmapLevel:0]; return p; }

void four(void) {
  NSError *error = nil;
  CHECK(![device supportsFamily:MTLGPUFamilyMetal4] && !device.supportsRaytracing);
  id<MTL4CommandQueue> q = [device newMTL4CommandQueue];
  id<MTL4CommandAllocator> allocator = [device newCommandAllocator];
  id<MTL4CommandBuffer> b = [device newCommandBuffer];
  id<MTL4Compiler> compiler = [device newCompilerWithDescriptor:[MTL4CompilerDescriptor new] error:&error];
  MTL4ArgumentTableDescriptor *td = [MTL4ArgumentTableDescriptor new];
  td.maxBufferBindCount = 5, td.maxTextureBindCount = 2, td.maxSamplerStateBindCount = 1;
  id<MTL4ArgumentTable> table = [device newArgumentTableWithDescriptor:td error:&error];
  MTL4CounterHeapDescriptor *hd = [MTL4CounterHeapDescriptor new];
  CHECK(![device newCounterHeapWithDescriptor:hd error:&error] && error);
  hd.type = MTL4CounterHeapTypeTimestamp, hd.count = 4;
  id<MTL4CounterHeap> heap = [device newCounterHeapWithDescriptor:hd error:&error];
  missing(q, @protocol(MTL4CommandQueue)), missing(allocator, @protocol(MTL4CommandAllocator)), missing(b, @protocol(MTL4CommandBuffer)), missing(compiler, @protocol(MTL4Compiler));
  missing(table, @protocol(MTL4ArgumentTable)), missing(heap, @protocol(MTL4CounterHeap));
  heap.label = @"times";
  CHECK([heap.label isEqual:@"times"] && heap.count == 4 && [device sizeOfCounterHeapEntry:heap.type] == 8);

  MTL4LibraryDescriptor *ld = [MTL4LibraryDescriptor new];
  ld.source = source, ld.name = @"shapes";
  id<MTLLibrary> l = [compiler newLibraryWithDescriptor:ld error:&error];
  if (!l) NSLog(@"FAIL %@", error);
  CHECK([l.label isEqual:@"shapes"]);
  __block id<MTLComputePipelineState> triple = nil;
  MTL4ComputePipelineDescriptor *cd = [MTL4ComputePipelineDescriptor new];
  cd.computeFunctionDescriptor = named(l, @"triple");
  id<MTL4CompilerTask> task = [compiler newComputePipelineStateWithDescriptor:cd compilerTaskOptions:nil completionHandler:^(id<MTLComputePipelineState> p, NSError *e) { triple = p; }];
  [task waitUntilCompleted];
  CHECK(triple && task.status == MTL4CompilerTaskStatusFinished && task.compiler == compiler);
  cd.computeFunctionDescriptor = named(l, @"nothing");
  error = nil;
  CHECK(![compiler newComputePipelineStateWithDescriptor:cd compilerTaskOptions:nil error:&error] && error);

  // Numbers: a copy, a dispatch over it, one whose size stands in a buffer, and a copy of the result.
  id<MTLBuffer> from = [device newBufferWithBytes:(uint32_t[]){1, 2, 3, 4} length:16 options:0], a = [device newBufferWithLength:16 options:0], last = [device newBufferWithLength:16 options:0];
  id<MTLBuffer> by = [device newBufferWithBytes:(uint32_t[]){5, 7} length:8 options:0], times = [device newBufferWithLength:32 options:0];
  id<MTLBuffer> size = [device newBufferWithBytes:&(MTLDispatchThreadsIndirectArguments){{2, 1, 1}, {2, 1, 1}} length:24 options:0];
  [b beginCommandBufferWithAllocator:allocator];
  id<MTL4ComputeCommandEncoder> c = [b computeCommandEncoder];
  missing(c, @protocol(MTL4ComputeCommandEncoder));
  CHECK(c.commandBuffer == b);
  [c writeTimestampWithGranularity:MTL4TimestampGranularityPrecise intoHeap:heap atIndex:0];
  [c copyFromBuffer:from sourceOffset:0 toBuffer:a destinationOffset:0 size:16];
  [c barrierAfterEncoderStages:MTLStageBlit beforeEncoderStages:MTLStageDispatch visibilityOptions:MTL4VisibilityOptionDevice];
  [c setComputePipelineState:triple];
  [c setArgumentTable:table];
  [table setAddress:a.gpuAddress atIndex:0];
  [table setAddress:by.gpuAddress atIndex:2];
  [c dispatchThreads:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)];  // 8 11 14 17
  [table setAddress:by.gpuAddress + 4 atIndex:2];  // only for what comes now
  [c dispatchThreadsWithIndirectBuffer:size.gpuAddress];  // 31 40
  [c copyFromBuffer:a sourceOffset:0 toBuffer:last destinationOffset:0 size:16];
  [c writeTimestampWithGranularity:MTL4TimestampGranularityPrecise intoHeap:heap atIndex:1];
  [c endEncoding];
  [b resolveCounterHeap:heap withRange:NSMakeRange(0, 2) intoBuffer:(MTL4BufferRange){times.gpuAddress + 8, 16} waitFence:nil updateFence:nil];
  [b endCommandBuffer];
  id<MTLSharedEvent> event = [device newSharedEvent];
  [q waitForEvent:event value:1];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0), ^{ event.signaledValue = 1; });
  ended(q, b, MTL4CommandQueueErrorNone);
  const uint32_t *got = last.contents;
  CHECK(got[0] == 31 && got[1] == 40 && got[2] == 14 && got[3] == 17);
  const uint64_t *t = times.contents;
  CHECK(!t[0] && t[1] && t[2] >= t[1] && !memcmp([heap resolveCounterRange:NSMakeRange(0, 2)].bytes, t + 1, 16));

  // A picture: two halves in two passes that are one, the first from a list and the second by indices.
  MTL4RenderPipelineDescriptor *rd = [MTL4RenderPipelineDescriptor new];
  MTL4SpecializedFunctionDescriptor *sd = [MTL4SpecializedFunctionDescriptor new];
  sd.functionDescriptor = named(l, @"painted"), sd.constantValues = [MTLFunctionConstantValues new];
  [sd.constantValues setConstantValue:&(float){.5f} type:MTLDataTypeFloat atIndex:0];
  rd.vertexFunctionDescriptor = named(l, @"corner"), rd.fragmentFunctionDescriptor = sd;
  rd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
  MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
  vd.attributes[0].format = MTLVertexFormatFloat2, vd.attributes[0].bufferIndex = 4, vd.attributes[1].format = MTLVertexFormatFloat4, vd.attributes[1].offset = 8, vd.attributes[1].bufferIndex = 4;
  vd.layouts[4].stride = 24;
  rd.vertexDescriptor = vd;
  id<MTLRenderPipelineState> paint = [compiler newRenderPipelineStateWithDescriptor:rd compilerTaskOptions:nil error:&error];
  if (!paint) NSLog(@"FAIL %@", error);
  CHECK(paint);
  const float v[4][6] = {{-1, -1, 1, 0, 0, 1}, {0, -1, 1, 0, 0, 1}, {-1, 1, 1, 0, 0, 1}, {0, 1, 1, 0, 0, 1}}, w[4][6] = {{0, -1, 0, 1, 0, 1}, {1, -1, 0, 1, 0, 1}, {0, 1, 0, 1, 0, 1}, {1, 1, 0, 1, 0, 1}};
  id<MTLBuffer> left = [device newBufferWithBytes:v length:sizeof v options:0], right = [device newBufferWithBytes:w length:sizeof w options:0];
  id<MTLBuffer> order = [device newBufferWithBytes:(uint16_t[]){9, 0, 1, 2, 2, 1, 3} length:14 options:0];
  id<MTLTexture> white = texture(MTLPixelFormatRGBA8Unorm, 1, 1), to = texture(MTLPixelFormatRGBA8Unorm, 8, 8);
  [white replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:(uint32_t[]){0xffffffff} bytesPerRow:4];
  id<MTLSamplerState> s = [device newSamplerStateWithDescriptor:({ MTLSamplerDescriptor *x = [MTLSamplerDescriptor new]; x.supportArgumentBuffers = YES; x; })];
  [table setTexture:white.gpuResourceID atIndex:1];
  [table setSamplerState:s.gpuResourceID atIndex:0];
  MTL4RenderPassDescriptor *pass = [MTL4RenderPassDescriptor new];
  pass.colorAttachments[0].texture = to, pass.colorAttachments[0].loadAction = MTLLoadActionClear, pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
  CHECK([[pass copy] colorAttachments][0].texture == to);
  [b beginCommandBufferWithAllocator:allocator];
  for (int k = 0; k < 2; k++) {
    id<MTL4RenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:pass options:k ? MTL4RenderEncoderOptionResuming : MTL4RenderEncoderOptionSuspending];
    if (!k) missing(e, @protocol(MTL4RenderCommandEncoder));
    CHECK(e.commandBuffer == b);
    [e setRenderPipelineState:paint];
    [e setArgumentTable:table atStages:MTLRenderStageVertex | MTLRenderStageFragment];
    [e setScissorRect:(MTLScissorRect){0, 0, 8, 6}];
    [table setAddress:(k ? right : left).gpuAddress atIndex:4];
    if (k) [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:6 indexType:MTLIndexTypeUInt16 indexBuffer:order.gpuAddress + 2 indexBufferLength:12];
    else [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    [e endEncoding];
  }
  [b endCommandBuffer];
  ended(q, b, MTL4CommandQueueErrorNone);
  uint32_t one = pixel(to, 1, 1), two = pixel(to, 6, 1), below = pixel(to, 1, 7);
  if (one != 0x80000080 || two != 0x80008000 || below != 0xffff0000) NSLog(@"FAIL %x %x %x", one, two, below);
  CHECK(one == 0x80000080 && two == 0x80008000 && below == 0xffff0000);

  // Without options, as most apps commit. A stride that comes with a buffer is over with the next buffer that has none.
  td.supportAttributeStrides = YES;
  id<MTL4ArgumentTable> strides = [device newArgumentTableWithDescriptor:td error:&error];
  [strides setTexture:white.gpuResourceID atIndex:1];
  [strides setSamplerState:s.gpuResourceID atIndex:0];
  float wide[4][12] = {0};
  for (int k = 0; k < 4; k++) memcpy(wide[k], v[k], 24);
  id<MTLBuffer> apart = [device newBufferWithBytes:wide length:sizeof wide options:0];
  [b beginCommandBufferWithAllocator:allocator];
  id<MTL4RenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:pass];
  [e setRenderPipelineState:paint];
  [e setArgumentTable:strides atStages:MTLRenderStageVertex | MTLRenderStageFragment];
  [strides setAddress:apart.gpuAddress attributeStride:48 atIndex:4];
  [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
  [strides setAddress:right.gpuAddress atIndex:4];
  [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
  [e endEncoding];
  [b endCommandBuffer];
  [q commit:&b count:1];
  [q signalEvent:event value:7];
  CHECK([event waitUntilSignaledValue:7 timeoutMS:20000]);
  one = pixel(to, 1, 1), two = pixel(to, 6, 6);
  if (one != 0x80000080 || two != 0x80008000) NSLog(@"FAIL %x %x", one, two);
  CHECK(one == 0x80000080 && two == 0x80008000);

  // Addresses where there is no buffer are an error of the work, not the end of the app.
  [b beginCommandBufferWithAllocator:allocator];
  c = [b computeCommandEncoder];
  [c setComputePipelineState:triple];
  [c setArgumentTable:table];
  [c dispatchThreadsWithIndirectBuffer:16];
  [c endEncoding];
  [b endCommandBuffer];
  ended(q, b, MTL4CommandQueueErrorInternal);
}

// ---- The screen ----
@interface Watcher : NSObject <SCContentSharingPickerObserver, SCStreamOutput>
@end
@implementation Watcher { @package NSError *_error; }
- (void)contentSharingPicker:(SCContentSharingPicker *)p didCancelForStream:(SCStream *)s { CHECK(NO); }
- (void)contentSharingPicker:(SCContentSharingPicker *)p didUpdateWithFilter:(SCContentFilter *)f forStream:(SCStream *)s { CHECK(NO); }
- (void)contentSharingPickerStartDidFailWithError:(NSError *)e { _error = e; }
@end
void screen(void) {
  Watcher *w = [Watcher new];
  SCContentSharingPicker *p = SCContentSharingPicker.sharedPicker;
  [p addObserver:w];
  p.active = YES;
  CHECK(!p.available && p.active);
  [p present];
  for (int k = 0; k < 100 && !w->_error; k++) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
  CHECK([w->_error.domain isEqual:SCStreamErrorDomain] && w->_error.code == SCStreamErrorUserDeclined);
  [p removeObserver:w];
  SCStream *s = [[SCStream alloc] initWithFilter:[SCContentFilter new] configuration:[SCStreamConfiguration new] delegate:nil];
  NSError *error = nil;
  CHECK([s addStreamOutput:w type:SCStreamOutputTypeScreen sampleHandlerQueue:nil error:&error] && !s.capturing && ![SCStreamFrameInfoStatus isEqual:SCStreamFrameInfoContentRect]);
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  [s startCaptureWithCompletionHandler:^(NSError *e) { CHECK(e.code == SCStreamErrorUserDeclined); dispatch_semaphore_signal(done); }];
  CHECK(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)));
}
