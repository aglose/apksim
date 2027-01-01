// What Metal has beside drawing and computing: textures in blocks, indirect command buffers, samples of the time, residency sets, binary archives, files
// that are loaded, pipelines in argument buffers, and the display link of a Metal layer. The filters are in filters.m.
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "Check.h"

id<MTLDevice> device;
id<MTLCommandQueue> queue;
static id<MTLLibrary> library;
static NSString *const source = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct O { float4 at [[position]]; float4 color; };\n"
"struct Box { float4 color; float2 low, high; };\n"
"vertex O box(uint i [[vertex_id]], uint n [[instance_id]], constant Box *b [[buffer(0)]]) {\n"
"  constant Box &c = b[n]; return {float4(i & 1 ? c.high.x : c.low.x, i & 2 ? c.high.y : c.low.y, 0.5, 1), c.color}; }\n"
"fragment float4 paint(O o [[stage_in]]) { return o.color; }\n"
"fragment float4 tint(O o [[stage_in]], constant float4 &by [[buffer(0)]]) { return o.color * by; }\n"
"kernel void add(device uint *a [[buffer(0)]], constant uint &b [[buffer(1)]], uint i [[thread_position_in_grid]]) { a[i] += b; }\n"
"kernel void look(texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], device float4 *out [[buffer(0)]], constant float2 *at [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
"  out[i] = t.sample(s, at[i], level(0)); }\n"
"struct Flat { float2 at [[attribute(0)]]; };\n"
"vertex O strided(Flat v [[stage_in]]) { return {float4(v.at, 0.5, 1), float4(0, 1, 0, 1)}; }\n"
"struct Number { uint n [[attribute(0)]]; };\n"
"kernel void fetched(Number k [[stage_in]], device uint *out [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = k.n; }\n"
"kernel void deep(texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], device float4 *out [[buffer(0)]]) { out[0] = t.sample(s, float2(0.5), level(1)); }\n";

id<MTLTexture> texture(MTLPixelFormat f, NSUInteger w, NSUInteger h) {
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];
  d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
  return [device newTextureWithDescriptor:d];
}
void finish(id<MTLCommandBuffer> b) {
  [b commit];
  [b waitUntilCompleted];
  if (b.error) NSLog(@"FAIL %@", b.error);
  CHECK(b.status == MTLCommandBufferStatusCompleted && !b.error);
}
void failed(id<MTLCommandBuffer> b) {
  [b commit];
  [b waitUntilCompleted];
  CHECK(b.status == MTLCommandBufferStatusError && b.error);
}
void missing(id object, Protocol *p) {  // every method that the protocol has
  unsigned n = 0;
  CHECK(object);
  struct objc_method_description *all = protocol_copyMethodDescriptionList(p, YES, YES, &n);
  for (unsigned k = 0; k < n; k++) if (![object respondsToSelector:all[k].name]) { NSLog(@"FAIL %@ lacks %s", [object class], sel_getName(all[k].name)); exit(1); }
  free(all);
  Protocol *__unsafe_unretained *above = protocol_copyProtocolList(p, &n);
  for (unsigned k = 0; k < n; k++) if (above[k] != @protocol(NSObject)) missing(object, above[k]);
  free(above);
}
static id<MTLComputePipelineState> kernel(NSString *name) {
  MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new];
  d.computeFunction = [library newFunctionWithName:name];
  d.supportIndirectCommandBuffers = YES;
  id<MTLComputePipelineState> p = [device newComputePipelineStateWithDescriptor:d options:0 reflection:NULL error:NULL];
  CHECK(p && p.supportIndirectCommandBuffers);
  return p;
}

// ---- Textures in blocks ----
static id<MTLTexture> blocks(MTLPixelFormat f, NSUInteger size, const uint8_t bytes[16], NSUInteger n) {
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:size height:size mipmapped:NO];
  id<MTLTexture> t = [device newTextureWithDescriptor:d];
  [t replaceRegion:MTLRegionMake2D(0, 0, size, size) mipmapLevel:0 withBytes:bytes bytesPerRow:n];
  return t;
}
static void colour(id<MTLTexture> t, float x, float y, const float want[4]) {
  const float at[2] = {x, y};
  id<MTLBuffer> out = [device newBufferWithLength:16 options:0];
  id<MTLCommandBuffer> b = [queue commandBuffer];
  id<MTLComputeCommandEncoder> e = [b computeCommandEncoder];
  [e setComputePipelineState:kernel(@"look")];
  [e setTexture:t atIndex:0];
  [e setSamplerState:[device newSamplerStateWithDescriptor:[MTLSamplerDescriptor new]] atIndex:0];
  [e setBuffer:out offset:0 atIndex:0];
  [e setBytes:at length:8 atIndex:1];
  [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
  [e endEncoding];
  finish(b);
  for (int k = 0; k < 4; k++) NEAR(((float *)out.contents)[k], want[k], .003);
}
static void compressed(void) {
  CHECK(device.supportsBCTextureCompression);
  const uint8_t bc1[8] = {0x00, 0xF8, 0x1F, 0x00, 0xE4};  // red to blue: the first row has red, blue, and what lies between
  id<MTLTexture> t = blocks(MTLPixelFormatBC1_RGBA, 4, bc1, 8);
  colour(t, .1f, .1f, (float[]){1, 0, 0, 1});
  colour(t, .4f, .1f, (float[]){0, 0, 1, 1});
  colour(t, .6f, .1f, (float[]){2 / 3.f, 0, 1 / 3.f, 1});
  const uint8_t etc[8] = {0x84, 0x84, 0x84, 0x00};
  colour(blocks(MTLPixelFormatETC2_RGB8, 4, etc, 8), .1f, .1f, (float[]){0x8A / 255.f, 0x8A / 255.f, 0x8A / 255.f, 1});
  const uint8_t eac[8] = {100, 0x10, 0};
  colour(blocks(MTLPixelFormatEAC_R11Unorm, 4, eac, 8), .1f, .1f, (float[]){780 / 2047.f, 0, 0, 1});
  // One colour for the whole block, as halves: 4, 1, 0.5
  const uint8_t astc[16] = {0xFC, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x44, 0x00, 0x3C, 0x00, 0x38, 0x00, 0x3C};
  colour(blocks(MTLPixelFormatASTC_6x6_HDR, 6, astc, 16), .5f, .5f, (float[]){4, 1, .5f, 1});
  // What is copied to it with a command is decoded too, and a view of one level reads the same.
  id<MTLBuffer> b = [device newBufferWithBytes:bc1 length:8 options:0];
  t = blocks(MTLPixelFormatBC1_RGBA, 4, (const uint8_t[16]){0}, 8);
  id<MTLCommandBuffer> c = [queue commandBuffer];
  id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
  [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:8 sourceBytesPerImage:8 sourceSize:MTLSizeMake(4, 4, 1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
  [e endEncoding];
  finish(c);
  colour(t, .4f, .1f, (float[]){0, 0, 1, 1});
  MTLTextureViewDescriptor *v = [MTLTextureViewDescriptor new];
  v.pixelFormat = MTLPixelFormatBC1_RGBA_sRGB, v.textureType = MTLTextureType2D, v.levelRange = NSMakeRange(0, 1), v.sliceRange = NSMakeRange(0, 1);
  v.swizzle = MTLTextureSwizzleChannelsMake(MTLTextureSwizzleBlue, MTLTextureSwizzleGreen, MTLTextureSwizzleRed, MTLTextureSwizzleOne);
  colour([t newTextureViewWithDescriptor:v], .4f, .1f, (float[]){1, 0, 0, 1});
}
static void biased(void) {  // a sampler that takes the level after the one that is asked for
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:4 height:4 mipmapped:YES];
  id<MTLTexture> t = [device newTextureWithDescriptor:d];
  for (NSUInteger l = 0; l < 3; l++) { uint8_t p[16]; memset(p, (int)l * 100, 16); [t replaceRegion:MTLRegionMake2D(0, 0, 4 >> l, 4 >> l) mipmapLevel:l withBytes:p bytesPerRow:4 >> l]; }
  MTLSamplerDescriptor *s = [MTLSamplerDescriptor new];
  s.mipFilter = MTLSamplerMipFilterNearest;
  for (int by = 0; by < 2; by++) {
    s.lodBias = by;
    id<MTLBuffer> out = [device newBufferWithLength:16 options:0];
    id<MTLCommandBuffer> b = [queue commandBuffer];
    id<MTLComputeCommandEncoder> e = [b computeCommandEncoder];
    [e setComputePipelineState:kernel(@"deep")];
    [e setTexture:t atIndex:0];
    [e setSamplerState:[device newSamplerStateWithDescriptor:s] atIndex:0];
    [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
    [e endEncoding];
    finish(b);
    NEAR(*(float *)out.contents, (by ? 200 : 100) / 255., .002);
  }
}

// ---- Commands that stand in a buffer ----
typedef struct { float color[4], low[2], high[2]; } Box;
static id<MTLRenderPipelineState> painter(NSString *fragment) {
  MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
  d.vertexFunction = [library newFunctionWithName:@"box"];
  d.fragmentFunction = [library newFunctionWithName:fragment];
  d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
  d.supportIndirectCommandBuffers = YES;
  id<MTLRenderPipelineState> p = [device newRenderPipelineStateWithDescriptor:d error:NULL];
  CHECK(p && p.supportIndirectCommandBuffers);
  return p;
}
static uint32_t pixel(id<MTLTexture> t, NSUInteger x, NSUInteger y) {
  uint32_t p;
  [t getBytes:&p bytesPerRow:4 fromRegion:MTLRegionMake2D(x, y, 1, 1) mipmapLevel:0];
  return p;
}
static void drawn(void) {
  MTLIndirectCommandBufferDescriptor *d = [MTLIndirectCommandBufferDescriptor new];
  d.commandTypes = MTLIndirectCommandTypeDraw | MTLIndirectCommandTypeDrawIndexed;
  d.inheritPipelineState = NO, d.inheritBuffers = NO;
  d.maxVertexBufferBindCount = 1, d.maxFragmentBufferBindCount = 1;
  id<MTLIndirectCommandBuffer> all = [device newIndirectCommandBufferWithDescriptor:d maxCommandCount:4 options:0];
  missing(all, @protocol(MTLIndirectCommandBuffer));
  CHECK(all.size == 4);
  const Box boxes[4] = {{{1, 0, 0, 1}, {-1, 0}, {0, 1}}, {{0, 1, 0, 1}, {0, 0}, {1, 1}}, {{0, 0, 1, 1}, {-1, -1}, {0, 0}}, {{1, 1, 1, 1}, {0, -1}, {1, 0}}};  // a quarter each
  const uint16_t order[6] = {0, 1, 2, 2, 1, 3};
  const float half[4] = {.2f, .2f, .2f, 1};
  id<MTLBuffer> b = [device newBufferWithBytes:boxes length:sizeof boxes options:0], indices = [device newBufferWithBytes:order length:12 options:0], by = [device newBufferWithBytes:half length:16 options:0];
  for (NSUInteger k = 0; k < 4; k++) {
    id<MTLIndirectRenderCommand> c = [all indirectRenderCommandAtIndex:k];
    if (!k) missing(c, @protocol(MTLIndirectRenderCommand));
    [c setRenderPipelineState:painter(k == 3 ? @"tint" : @"paint")];
    [c setVertexBuffer:b offset:k * sizeof(Box) atIndex:0];
    if (k == 3) [c setFragmentBuffer:by offset:0 atIndex:0];
    if (k & 1) [c drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:6 indexType:MTLIndexTypeUInt16 indexBuffer:indices indexBufferOffset:0 instanceCount:1 baseVertex:0 baseInstance:0];
    else [c drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:1 baseInstance:0];
  }
  id<MTLTexture> t = texture(MTLPixelFormatRGBA8Unorm, 8, 8);
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture = t;
  pass.colorAttachments[0].loadAction = MTLLoadActionClear;
  id<MTLCommandBuffer> work = [queue commandBuffer];
  id<MTLBlitCommandEncoder> blit = [work blitCommandEncoder];  // the first command goes, before anything is drawn
  [blit resetCommandsInBuffer:all withRange:NSMakeRange(0, 1)];
  [blit optimizeIndirectCommandBuffer:all withRange:NSMakeRange(0, 4)];
  [blit endEncoding];
  id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:pass];
  [e executeCommandsInBuffer:all withRange:NSMakeRange(0, 4)];
  [e endEncoding];
  finish(work);
  CHECK(pixel(t, 1, 1) == 0xff000000 && pixel(t, 6, 1) == 0xff00ff00 && pixel(t, 1, 6) == 0xffff0000 && pixel(t, 6, 6) == 0xff333333);
  // Which commands run stands in a buffer; what is inherited comes from the encoder.
  d.inheritPipelineState = YES, d.inheritBuffers = YES;
  id<MTLIndirectCommandBuffer> two = [device newIndirectCommandBufferWithDescriptor:d maxCommandCount:2 options:0];
  for (NSUInteger k = 0; k < 2; k++) [[two indirectRenderCommandAtIndex:k] drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:1 baseInstance:k];
  id<MTLBuffer> range = [device newBufferWithBytes:&(MTLIndirectCommandBufferExecutionRange){1, 1} length:8 options:0];
  work = [queue commandBuffer];
  e = [work renderCommandEncoderWithDescriptor:pass];
  [e setRenderPipelineState:painter(@"paint")];
  [e setVertexBuffer:b offset:0 atIndex:0];
  [e executeCommandsInBuffer:two indirectBuffer:range indirectBufferOffset:0];
  [e endEncoding];
  finish(work);
  CHECK(pixel(t, 1, 1) == 0xff000000 && pixel(t, 6, 1) == 0xff00ff00);
}
// A pipeline of the command's own leaves the stride open: it is that of the buffer, whoever gave it.
static void strided(void) {
  MTLRenderPipelineDescriptor *rd = [MTLRenderPipelineDescriptor new];
  rd.vertexFunction = [library newFunctionWithName:@"strided"], rd.fragmentFunction = [library newFunctionWithName:@"paint"];
  rd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm, rd.supportIndirectCommandBuffers = YES;
  rd.vertexDescriptor.attributes[0].format = MTLVertexFormatFloat2;
  rd.vertexDescriptor.layouts[0].stride = MTLBufferLayoutStrideDynamic;
  id<MTLRenderPipelineState> p = [device newRenderPipelineStateWithDescriptor:rd error:NULL];
  MTLComputePipelineDescriptor *cd = [MTLComputePipelineDescriptor new];
  cd.computeFunction = [library newFunctionWithName:@"fetched"], cd.supportIndirectCommandBuffers = YES;
  cd.stageInputDescriptor = [MTLStageInputOutputDescriptor stageInputOutputDescriptor];
  cd.stageInputDescriptor.attributes[0].format = MTLAttributeFormatUInt;
  cd.stageInputDescriptor.layouts[0].stride = MTLBufferLayoutStrideDynamic, cd.stageInputDescriptor.layouts[0].stepFunction = MTLStepFunctionThreadPositionInGridX;
  id<MTLComputePipelineState> c = [device newComputePipelineStateWithDescriptor:cd options:0 reflection:NULL error:NULL];
  CHECK(p && c);
  id<MTLBuffer> corners = [device newBufferWithBytes:(float[]){-1, -1, 9, 9, 1, -1, 9, 9, -1, 1, 9, 9, 1, 1, 9, 9} length:64 options:0];
  id<MTLBuffer> numbers = [device newBufferWithBytes:(uint32_t[]){5, 0, 0, 6, 0, 0, 7, 0, 0} length:36 options:0], out = [device newBufferWithLength:12 options:0];
  for (int inherits = 0; inherits < 2; inherits++) {
    MTLIndirectCommandBufferDescriptor *d = [MTLIndirectCommandBufferDescriptor new];
    d.commandTypes = MTLIndirectCommandTypeDraw, d.inheritPipelineState = NO, d.inheritBuffers = inherits, d.maxVertexBufferBindCount = 1, d.maxKernelBufferBindCount = 2;
    id<MTLIndirectCommandBuffer> draws = [device newIndirectCommandBufferWithDescriptor:d maxCommandCount:1 options:0];
    d.commandTypes = MTLIndirectCommandTypeConcurrentDispatchThreads;
    id<MTLIndirectCommandBuffer> dispatches = [device newIndirectCommandBufferWithDescriptor:d maxCommandCount:1 options:0];
    id<MTLIndirectRenderCommand> draw = [draws indirectRenderCommandAtIndex:0];
    id<MTLIndirectComputeCommand> dispatch = [dispatches indirectComputeCommandAtIndex:0];
    [draw setRenderPipelineState:p];
    [dispatch setComputePipelineState:c];
    if (!inherits) [draw setVertexBuffer:corners offset:0 attributeStride:16 atIndex:0], [dispatch setKernelBuffer:numbers offset:0 attributeStride:12 atIndex:0], [dispatch setKernelBuffer:out offset:0 atIndex:1];
    [draw drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:1 baseInstance:0];
    [dispatch concurrentDispatchThreads:MTLSizeMake(3, 1, 1) threadsPerThreadgroup:MTLSizeMake(3, 1, 1)];
    id<MTLTexture> t = texture(MTLPixelFormatRGBA8Unorm, 8, 8);
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = t, pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    memset(out.contents, 0, 12);
    id<MTLCommandBuffer> work = [queue commandBuffer];
    id<MTLRenderCommandEncoder> e = [work renderCommandEncoderWithDescriptor:pass];
    if (inherits) [e setVertexBuffer:corners offset:0 attributeStride:16 atIndex:0];
    [e executeCommandsInBuffer:draws withRange:NSMakeRange(0, 1)];
    [e endEncoding];
    id<MTLComputeCommandEncoder> k = [work computeCommandEncoder];
    if (inherits) [k setBuffer:numbers offset:0 attributeStride:12 atIndex:0], [k setBuffer:out offset:0 atIndex:1];
    [k executeCommandsInBuffer:dispatches withRange:NSMakeRange(0, 1)];
    [k endEncoding];
    finish(work);
    CHECK(pixel(t, 1, 1) == 0xff00ff00 && pixel(t, 6, 6) == 0xff00ff00);
    const uint32_t *n = out.contents;
    CHECK(n[0] == 5 && n[1] == 6 && n[2] == 7);
  }
}
// Sizes and places whose sum or product goes round the end of the numbers are an error of the work.
static void enormous(void) {
  MTLIndirectCommandBufferDescriptor *d = [MTLIndirectCommandBufferDescriptor new];
  d.commandTypes = MTLIndirectCommandTypeConcurrentDispatchThreads, d.inheritPipelineState = NO, d.maxKernelBufferBindCount = 2;
  id<MTLIndirectCommandBuffer> all = [device newIndirectCommandBufferWithDescriptor:d maxCommandCount:1 options:0];
  id<MTLIndirectComputeCommand> c = [all indirectComputeCommandAtIndex:0];
  [c setComputePipelineState:kernel(@"add")];
  [c concurrentDispatchThreads:MTLSizeMake(3, 1, 1) threadsPerThreadgroup:MTLSizeMake(3, 0xaaaaaaaaaaaaaaab, 1)];  // 1, if it goes round
  id<MTLBuffer> range = [device newBufferWithBytes:&(MTLIndirectCommandBufferExecutionRange){0, 1} length:8 options:0];
  for (int k = 0; k < 2; k++) {
    id<MTLCommandBuffer> work = [queue commandBuffer];
    id<MTLComputeCommandEncoder> e = [work computeCommandEncoder];
    [e executeCommandsInBuffer:all indirectBuffer:range indirectBufferOffset:k ? NSUIntegerMax - 3 : 0];
    [e endEncoding];
    failed(work);
    CHECK([work.error.localizedDescription containsString:k ? @"range of commands" : @"threadgroup"]);
  }
}
static void computed(void) {
  MTLIndirectCommandBufferDescriptor *d = [MTLIndirectCommandBufferDescriptor new];
  d.commandTypes = MTLIndirectCommandTypeConcurrentDispatchThreads;
  d.inheritPipelineState = NO, d.inheritBuffers = NO;
  d.maxKernelBufferBindCount = 2;
  id<MTLIndirectCommandBuffer> all = [device newIndirectCommandBufferWithDescriptor:d maxCommandCount:3 options:0], copy = [device newIndirectCommandBufferWithDescriptor:d maxCommandCount:3 options:0];
  id<MTLBuffer> a = [device newBufferWithLength:32 options:0], numbers = [device newBufferWithBytes:(uint32_t[]){1, 10, 100} length:12 options:0];
  for (NSUInteger k = 0; k < 3; k++) {
    id<MTLIndirectComputeCommand> c = [all indirectComputeCommandAtIndex:k];
    if (!k) missing(c, @protocol(MTLIndirectComputeCommand));
    [c setComputePipelineState:kernel(@"add")];
    [c setKernelBuffer:a offset:0 atIndex:0];
    [c setKernelBuffer:numbers offset:4 * k atIndex:1];
    [c setBarrier];
    [c concurrentDispatchThreads:MTLSizeMake(8 - k, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)];
  }
  id<MTLCommandBuffer> work = [queue commandBuffer];
  id<MTLBlitCommandEncoder> blit = [work blitCommandEncoder];
  [blit copyIndirectCommandBuffer:all sourceRange:NSMakeRange(1, 2) destination:copy destinationIndex:0];
  [blit endEncoding];
  id<MTLComputeCommandEncoder> e = [work computeCommandEncoder];
  [e executeCommandsInBuffer:all withRange:NSMakeRange(0, 2)];
  [e executeCommandsInBuffer:copy withRange:NSMakeRange(0, 3)];
  [e endEncoding];
  finish(work);
  const uint32_t *v = a.contents;
  CHECK(v[0] == 121 && v[5] == 121 && v[6] == 21 && v[7] == 1);
}

// ---- Samples of the time ----
static void timed(void) {
  id<MTLCounterSet> set = device.counterSets.firstObject;
  CHECK([set.name isEqual:MTLCommonCounterSetTimestamp] && [set.counters.firstObject.name isEqual:MTLCommonCounterTimestamp] && [device supportsCounterSampling:MTLCounterSamplingPointAtStageBoundary]);
  MTLCounterSampleBufferDescriptor *d = [MTLCounterSampleBufferDescriptor new];
  NSError *error = nil;
  CHECK(![device newCounterSampleBufferWithDescriptor:d error:&error] && error.domain == MTLCounterErrorDomain);
  d.counterSet = set, d.sampleCount = 8, d.storageMode = MTLStorageModeShared;
  id<MTLCounterSampleBuffer> b = [device newCounterSampleBufferWithDescriptor:d error:&error];
  missing(b, @protocol(MTLCounterSampleBuffer));
  MTLTimestamp cpu, gpu;
  [device sampleTimestamps:&cpu gpuTimestamp:&gpu];
  id<MTLCommandBuffer> work = [queue commandBuffer];
  MTLComputePassDescriptor *pass = [MTLComputePassDescriptor computePassDescriptor];
  pass.sampleBufferAttachments[0].sampleBuffer = b;
  pass.sampleBufferAttachments[0].startOfEncoderSampleIndex = 0;
  pass.sampleBufferAttachments[0].endOfEncoderSampleIndex = 3;
  id<MTLComputeCommandEncoder> e = [work computeCommandEncoderWithDescriptor:pass];
  [e sampleCountersInBuffer:b atSampleIndex:1 withBarrier:YES];
  [e setComputePipelineState:kernel(@"add")];
  [e setBuffer:[device newBufferWithLength:40000 options:0] offset:0 atIndex:0];
  [e setBytes:&(uint32_t){1} length:4 atIndex:1];
  [e dispatchThreads:MTLSizeMake(10000, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
  [e sampleCountersInBuffer:b atSampleIndex:2 withBarrier:YES];
  [e endEncoding];
  id<MTLBuffer> to = [device newBufferWithLength:64 options:0];
  id<MTLBlitCommandEncoder> blit = [work blitCommandEncoder];
  [blit resolveCounters:b inRange:NSMakeRange(0, 4) destinationBuffer:to destinationOffset:8];
  [blit endEncoding];
  finish(work);
  NSData *data = [b resolveCounterRange:NSMakeRange(0, 5)];
  const uint64_t *t = data.bytes;
  CHECK(data.length == 40 && gpu <= t[0] && t[0] <= t[1] && t[1] < t[2] && t[2] <= t[3] && t[4] == MTLCounterErrorValue && !memcmp((uint8_t *)to.contents + 8, t, 32));
}

// ---- Residency sets, archives, files, pipelines in argument buffers ----
static void kept(void) {
  MTLResidencySetDescriptor *d = [MTLResidencySetDescriptor new];
  d.label = @"all", d.initialCapacity = 3;
  NSError *error = nil;
  id<MTLResidencySet> s = [device newResidencySetWithDescriptor:d error:&error];
  missing(s, @protocol(MTLResidencySet));
  id<MTLBuffer> a = [device newBufferWithLength:4096 options:0], b = [device newBufferWithLength:4096 options:0];
  id<MTLAllocation> both[2] = {a, b};
  [s addAllocations:both count:2];
  CHECK(!s.allocationCount);
  [s commit];
  CHECK([s.label isEqual:@"all"] && s.allocationCount == 2 && [s containsAllocation:a] && s.allocatedSize == a.allocatedSize + b.allocatedSize && s.allAllocations.count == 2);
  [s removeAllocation:a];
  [s commit];
  CHECK(![s containsAllocation:a] && s.allAllocations.firstObject == b);
  [s requestResidency];
  [queue addResidencySet:s];
  id<MTLCommandBuffer> c = [queue commandBuffer];
  [c useResidencySet:s];
  finish(c);
  [queue removeResidencySet:s];
}
static void archived(void) {
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"pipelines"]];
  NSError *error = nil;
  id<MTLBinaryArchive> a = [device newBinaryArchiveWithDescriptor:[MTLBinaryArchiveDescriptor new] error:&error];
  missing(a, @protocol(MTLBinaryArchive));
  MTLComputePipelineDescriptor *p = [MTLComputePipelineDescriptor new], *other = [MTLComputePipelineDescriptor new];
  p.computeFunction = [library newFunctionWithName:@"add"], other.computeFunction = [library newFunctionWithName:@"look"];
  CHECK([a addComputePipelineFunctionsWithDescriptor:p error:&error] && [a serializeToURL:url error:&error]);
  MTLBinaryArchiveDescriptor *d = [MTLBinaryArchiveDescriptor new];
  d.url = url;
  a = [device newBinaryArchiveWithDescriptor:d error:&error];
  CHECK(a);
  p.binaryArchives = other.binaryArchives = @[a];
  CHECK([device newComputePipelineStateWithDescriptor:p options:MTLPipelineOptionFailOnBinaryArchiveMiss reflection:NULL error:&error]);
  CHECK(![device newComputePipelineStateWithDescriptor:other options:MTLPipelineOptionFailOnBinaryArchiveMiss reflection:NULL error:&error] && error);
  CHECK([device newComputePipelineStateWithDescriptor:other options:0 reflection:NULL error:&error]);
  [[NSData dataWithBytes:"anything" length:8] writeToURL:url atomically:YES];
  error = nil;
  CHECK(![device newBinaryArchiveWithDescriptor:d error:&error] && [error.domain isEqual:MTLBinaryArchiveDomain] && error.code == MTLBinaryArchiveErrorInvalidFile);
}
static void loaded(void) {
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"pixels"]];
  uint32_t p[20];
  for (uint32_t k = 0; k < 20; k++) p[k] = k * 0x01010101u;
  [[NSData dataWithBytes:p length:80] writeToURL:url atomically:YES];
  NSError *error = nil;
  id<MTLIOCommandQueue> q = [device newIOCommandQueueWithDescriptor:[MTLIOCommandQueueDescriptor new] error:&error];
  id<MTLIOFileHandle> h = [device newIOFileHandleWithURL:url error:&error];
  missing(q, @protocol(MTLIOCommandQueue));
  id<MTLIOCommandBuffer> b = [q commandBuffer];
  missing(b, @protocol(MTLIOCommandBuffer));
  id<MTLTexture> t = texture(MTLPixelFormatRGBA8Unorm, 4, 4);
  id<MTLBuffer> to = [device newBufferWithLength:16 options:0];
  id<MTLSharedEvent> event = [device newSharedEvent];
  __block int told = 0;
  [b loadTexture:t slice:0 level:0 size:MTLSizeMake(4, 4, 1) sourceBytesPerRow:16 sourceBytesPerImage:64 destinationOrigin:MTLOriginMake(0, 0, 0) sourceHandle:h sourceHandleOffset:16];
  [b loadBuffer:to offset:4 size:8 sourceHandle:h sourceHandleOffset:4];
  [b signalEvent:event value:3];
  [b addCompletedHandler:^(id<MTLIOCommandBuffer> c) { told++; }];
  [b commit];
  [b waitUntilCompleted];
  CHECK(b.status == MTLIOStatusComplete && told == 1 && event.signaledValue == 3 && pixel(t, 0, 0) == p[4] && pixel(t, 3, 3) == p[19] && ((uint32_t *)to.contents)[2] == p[2]);
  b = [q commandBuffer];
  [b loadBuffer:to offset:0 size:16 sourceHandle:h sourceHandleOffset:72];  // the file is over
  [b commit];
  [b waitUntilCompleted];
  CHECK(b.status == MTLIOStatusError && b.error);
  // Who asks for the status in a buffer is told of a failure and of a cancelled load too, and nothing is loaded after them.
  id<MTLBuffer> says = [device newBufferWithLength:3 * sizeof(MTLIOStatus) options:0];
  const MTLIOStatus *s = says.contents;
  ((uint32_t *)to.contents)[2] = 9;
  b = [q commandBuffer];
  [b copyStatusToBuffer:says offset:0];
  [b loadBuffer:to offset:0 size:16 sourceHandle:h sourceHandleOffset:72];
  [b loadBuffer:to offset:8 size:4 sourceHandle:h sourceHandleOffset:4];
  [b copyStatusToBuffer:says offset:sizeof *s];
  [b commit];
  [b waitUntilCompleted];
  CHECK(b.status == MTLIOStatusError && s[0] == MTLIOStatusComplete && s[1] == MTLIOStatusError && ((uint32_t *)to.contents)[2] == 9);
  b = [q commandBuffer];
  [b waitForEvent:event value:4];
  [b loadBuffer:to offset:8 size:4 sourceHandle:h sourceHandleOffset:4];
  [b copyStatusToBuffer:says offset:2 * sizeof *s];
  [b commit];
  [b tryCancel];
  event.signaledValue = 4;
  [b waitUntilCompleted];
  CHECK(b.status == MTLIOStatusCancelled && s[2] == MTLIOStatusCancelled && ((uint32_t *)to.contents)[2] == 9);
  // Four samples need four times the bytes; and an image so large that two of them are none.
  MTLTextureDescriptor *td = [MTLTextureDescriptor new];
  td.textureType = MTLTextureType2DMultisample, td.width = td.height = 4, td.sampleCount = 4, td.usage = MTLTextureUsageRenderTarget;
  b = [q commandBuffer];
  [b loadTexture:[device newTextureWithDescriptor:td] slice:0 level:0 size:MTLSizeMake(4, 4, 1) sourceBytesPerRow:16 sourceBytesPerImage:64 destinationOrigin:MTLOriginMake(0, 0, 0) sourceHandle:h sourceHandleOffset:0];
  [b commit];
  [b waitUntilCompleted];
  CHECK(b.status == MTLIOStatusError);
  td = [MTLTextureDescriptor new];
  td.textureType = MTLTextureType3D, td.width = td.height = 2, td.depth = 3;
  b = [q commandBuffer];
  [b loadTexture:[device newTextureWithDescriptor:td] slice:0 level:0 size:MTLSizeMake(2, 2, 3) sourceBytesPerRow:8 sourceBytesPerImage:1ul << 63 destinationOrigin:MTLOriginMake(0, 0, 0) sourceHandle:h sourceHandleOffset:0];
  [b commit];
  [b waitUntilCompleted];
  CHECK(b.status == MTLIOStatusError);
  CHECK(![device newIOFileHandleWithURL:[NSURL fileURLWithPath:@"/nowhere"] error:&error] && error.domain == MTLIOErrorDomain);
}

// ---- What is seen ----
@interface LayerView : UIView
@end
@implementation LayerView
+ (Class)layerClass { return CAMetalLayer.class; }
@end
@interface AppDelegate : UIResponder <UIApplicationDelegate, CAMetalDisplayLinkDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate {
  CAMetalDisplayLink *_link;
  UILabel *_state;
  __weak CAMetalDisplayLink *_alone;  // one that only its run loop keeps
  int _frames, _aloneFrames;
  CFTimeInterval _last;
}
- (void)metalDisplayLink:(CAMetalDisplayLink *)link needsUpdate:(CAMetalDisplayLinkUpdate *)u {
  if (link != _link) {
    CHECK(link == _alone && _aloneFrames < 3);
    if (++_aloneFrames == 3) [link invalidate];
    return;
  }
  CHECK(u.drawable.texture && u.targetTimestamp > _last && u.targetPresentationTimestamp > u.targetTimestamp);
  _last = u.targetTimestamp;
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture = u.drawable.texture;
  pass.colorAttachments[0].loadAction = MTLLoadActionClear;
  pass.colorAttachments[0].clearColor = MTLClearColorMake(0, .5, 1, 1);
  id<MTLCommandBuffer> b = [queue commandBuffer];
  [[b renderCommandEncoderWithDescriptor:pass] endEncoding];
  [b commit];
  [u.drawable present];
  if (++_frames >= 10 && _aloneFrames == 3 && !_alone) { link.paused = YES; _state.text = @"Ten frames"; }
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  device = MTLCreateSystemDefaultDevice();
  queue = [device newCommandQueue];
  NSError *error = nil;
  library = [device newLibraryWithSource:source options:nil error:&error];
  if (!library) NSLog(@"FAIL %@", error);
  CHECK(library && !device.supportsRaytracing);
  compressed();
  biased();
  drawn();
  strided();
  enormous();
  computed();
  timed();
  kept();
  archived();
  loaded();
  filters();
  four();
  screen();
  CHECK(CAEDRMetadata.HLGMetadata && [CAEDRMetadata HDR10MetadataWithMinLuminance:.1f maxLuminance:1000 opticalOutputScale:100]);
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  UIView *root = self.window.rootViewController.view;
  root.backgroundColor = UIColor.whiteColor;
  [self.window makeKeyAndVisible];
  UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 80, 300, 30)];
  label.text = @"Checks passed";
  [root addSubview:label];
  _state = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, 300, 30)];
  [root addSubview:_state];
  LayerView *v = [[LayerView alloc] initWithFrame:CGRectMake(20, 180, 100, 100)];
  v.isAccessibilityElement = YES;
  v.accessibilityLabel = @"sky";
  [root addSubview:v];
  ((CAMetalLayer *)v.layer).device = device;
  _link = [[CAMetalDisplayLink alloc] initWithMetalLayer:(CAMetalLayer *)v.layer];
  _link.delegate = self;
  CHECK(!_link.paused && _link.preferredFrameLatency == 1);
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  @autoreleasepool {
    CAMetalLayer *small = [CAMetalLayer layer];
    small.device = device, small.drawableSize = CGSizeMake(4, 4);
    CAMetalDisplayLink *l = [[CAMetalDisplayLink alloc] initWithMetalLayer:small];
    l.delegate = self;
    [l addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    _alone = l;
  }
  return YES;
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); } }
