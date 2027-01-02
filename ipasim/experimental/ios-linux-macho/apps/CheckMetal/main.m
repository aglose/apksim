// What Metal's objects do and refuse: memory, copies, passes, shaders from source, handlers, errors, events, drawables; and MetalKit.
#import <CoreVideo/CoreVideo.h>
#import <MetalKit/MetalKit.h>
#import <objc/runtime.h>

#define CHECK(x) do { if (!(x)) { NSLog(@"FAIL %s:%d %s", __func__, __LINE__, #x); exit(1); } } while (0)
#define NEAR(a, b) (fabs((double)(a) - (double)(b)) < 1e-3)
static id<MTLDevice> device;
static id<MTLCommandQueue> queue;

static NSString *const source = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct V { float2 at [[attribute(0)]]; float4 color [[attribute(1)]]; };\n"
"struct O { float4 at [[position]]; float4 color; };\n"
"constant bool twice [[function_constant(0)]];\n"
"constant float bias [[function_constant(1)]];\n"
"vertex O corner(V v [[stage_in]], constant float2 &by [[buffer(1)]]) { return {float4(v.at * by, 0, 1), v.color}; }\n"
"fragment float4 paint(O o [[stage_in]]) { return o.color; }\n"
"vertex O whole(uint i [[vertex_id]], constant float4 &c [[buffer(0)]]) { return {float4(i & 1 ? 3 : -1, i & 2 ? 3 : -1, 0.5, 1), c}; }\n"
"fragment float4 picture(O o [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) { return t.sample(s, o.at.xy / 4) * o.color; }\n"
"kernel void add(device float *a [[buffer(0)]], constant float &b [[buffer(1)]], uint i [[thread_position_in_grid]]) { a[i] += twice ? b * 2 + bias : b; }\n"
"struct Args { device float *values [[id(0)]]; texture2d<float> t [[id(1)]]; sampler s [[id(2)]]; float gain [[id(3)]]; };\n"
"kernel void args(constant Args &a [[buffer(0)]], uint i [[thread_position_in_grid]]) { a.values[i] = a.t.sample(a.s, float2(0.5)).x * a.gain; }\n"
"kernel void forever(device uint *a [[buffer(0)]]) { while (true) { a[0] += 1; if (a[1]) break; } }\n";
static id<MTLLibrary> library;

static void missing(id object, Protocol *p) {  // every method that the protocol has
  unsigned n = 0;
  struct objc_method_description *all = protocol_copyMethodDescriptionList(p, YES, YES, &n);
  for (unsigned k = 0; k < n; k++) if (![object respondsToSelector:all[k].name]) { NSLog(@"FAIL %@ lacks %s", [object class], sel_getName(all[k].name)); exit(1); }
  free(all);
  Protocol *__unsafe_unretained *above = protocol_copyProtocolList(p, &n);
  for (unsigned k = 0; k < n; k++) if (above[k] != @protocol(NSObject)) missing(object, above[k]);
  free(above);
}
static id<MTLTexture> texture(MTLPixelFormat f, NSUInteger w, NSUInteger h, MTLTextureUsage usage) {
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];
  d.usage = usage;
  return [device newTextureWithDescriptor:d];
}
static void finish(id<MTLCommandBuffer> b) { [b commit]; [b waitUntilCompleted]; CHECK(b.status == MTLCommandBufferStatusCompleted && !b.error); }

typedef struct { float x, y; uint8_t c[4]; } Corner;
static MTLVertexDescriptor *corners(MTLVertexDescriptor *v) {
  v.attributes[0].format = MTLVertexFormatFloat2;
  v.attributes[1].format = MTLVertexFormatUChar4Normalized;
  v.attributes[1].offset = 8;
  v.layouts[0].stride = sizeof(Corner);
  return v;
}
static void descriptors(void) {
  MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:300 height:20 mipmapped:YES];
  CHECK(t.mipmapLevelCount == 9 && t.usage == MTLTextureUsageShaderRead && t.textureType == MTLTextureType2D);
  t.storageMode = MTLStorageModePrivate;
  MTLTextureDescriptor *copy = [t copy];
  t.width = 5;
  CHECK(copy.width == 300 && copy.resourceOptions == MTLResourceStorageModePrivate);
  MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
  // A client can configure the layout directly without first assigning a descriptor.
  MTLVertexDescriptor *layout = corners(p.vertexDescriptor);
  CHECK(layout && p.vertexDescriptor == layout && p.vertexDescriptor.layouts[0].stride == sizeof(Corner));
  p.vertexFunction = [library newFunctionWithName:@"corner"];
  p.fragmentFunction = [library newFunctionWithName:@"paint"];
  p.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
  CHECK([device newRenderPipelineStateWithDescriptor:p error:NULL]);
  [p reset];
  CHECK(p.vertexDescriptor && !p.vertexDescriptor.attributes[0].format && !p.vertexDescriptor.layouts[0].stride);
  p.colorAttachments[2].blendingEnabled = YES;
  p.label = @"one";
  MTLVertexDescriptor *v = [MTLVertexDescriptor vertexDescriptor];
  v.attributes[3].offset = 12;
  p.vertexDescriptor = v;
  v.attributes[3].offset = 1;
  MTLRenderPipelineDescriptor *q = [p copy];
  p.colorAttachments[2].blendingEnabled = NO;
  CHECK(q.colorAttachments[2].blendingEnabled && q.vertexDescriptor.attributes[3].offset == 12 && [q.label isEqual:@"one"] && q.colorAttachments[0].writeMask == MTLColorWriteMaskAll);
  [p reset];
  CHECK(!p.label && p.rasterizationEnabled && p.rasterSampleCount == 1);
  MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
  CHECK(r.depthAttachment.clearDepth == 1 && r.colorAttachments[0].storeAction == MTLStoreActionStore);
  r.depthAttachment = nil;
  CHECK(r.depthAttachment);
  CHECK([MTLDepthStencilDescriptor new].depthCompareFunction == MTLCompareFunctionAlways && [MTLSamplerDescriptor new].normalizedCoordinates);
}

static void resources(void) {
  id<MTLBuffer> b = [device newBufferWithBytes:"hello" length:6 options:0];
  CHECK(!strcmp(b.contents, "hello") && b.length == 6 && b.storageMode == MTLStorageModeShared && b.device == device && b.gpuAddress);
  CHECK(![device newBufferWithLength:16 options:MTLResourceStorageModePrivate].contents && ![device newBufferWithLength:0 options:0]);
  static float own[64];
  __block int freed = 0;
  @autoreleasepool { CHECK([device newBufferWithBytesNoCopy:own length:sizeof own options:0 deallocator:^(void *p, NSUInteger n) { freed += p == own && n == sizeof own; }].contents == own); }
  CHECK(freed == 1);
  NSUInteger before = device.currentAllocatedSize;
  @autoreleasepool { CHECK([device newBufferWithLength:1 << 20 options:0] && device.currentAllocatedSize >= before + (1 << 20)); }
  CHECK(device.currentAllocatedSize == before);

  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:4 mipmapped:YES];
  id<MTLTexture> t = [device newTextureWithDescriptor:d];
  uint32_t in[16], out[16];
  for (uint32_t k = 0; k < 16; k++) in[k] = k * 0x01010101u;
  [t replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:in bytesPerRow:16];
  [t getBytes:out bytesPerRow:8 fromRegion:MTLRegionMake2D(1, 2, 2, 2) mipmapLevel:0];
  CHECK(out[0] == in[9] && out[3] == in[14] && t.mipmapLevelCount == 3);
  id<MTLTexture> view = [t newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB textureType:MTLTextureType2D levels:NSMakeRange(1, 2) slices:NSMakeRange(0, 1)];
  CHECK(view.parentTexture == t && view.width == 2 && view.mipmapLevelCount == 2 && view.parentRelativeLevel == 1);
  id<MTLCommandBuffer> c = [queue commandBuffer];
  id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
  [e generateMipmapsForTexture:t];
  [e fillBuffer:b range:NSMakeRange(0, 2) value:'j'];
  id<MTLBuffer> rows = [device newBufferWithLength:256 options:0];
  [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 1, 0) sourceSize:MTLSizeMake(4, 2, 1) toBuffer:rows destinationOffset:16 destinationBytesPerRow:32 destinationBytesPerImage:0];
  id<MTLTexture> other = texture(MTLPixelFormatRGBA8Unorm, 4, 4, MTLTextureUsageShaderRead);
  [e copyFromTexture:t toTexture:other];
  [e endEncoding];
  finish(c);
  CHECK(!strcmp(b.contents, "jjllo") && ((uint32_t *)rows.contents)[4] == in[4] && ((uint32_t *)rows.contents)[12] == in[8]);
  [view getBytes:out bytesPerRow:8 fromRegion:MTLRegionMake2D(0, 0, 2, 2) mipmapLevel:0];
  CHECK((out[0] & 255) >= 2 && (out[0] & 255) <= 3);  // of 0, 1, 4 and 5
  [other getBytes:out bytesPerRow:16 fromRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0];
  CHECK(!memcmp(in, out, 64));
  id<MTLTexture> linear = [rows newTextureWithDescriptor:[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:2 mipmapped:NO] offset:16 bytesPerRow:32];
  [linear getBytes:out bytesPerRow:16 fromRegion:MTLRegionMake2D(0, 0, 4, 2) mipmapLevel:0];
  CHECK(linear.buffer == rows && linear.bufferBytesPerRow == 32 && !memcmp(out, in + 4, 32));

  MTLHeapDescriptor *h = [MTLHeapDescriptor new];
  h.size = 4096;
  h.storageMode = MTLStorageModeShared;
  id<MTLHeap> heap = [device newHeapWithDescriptor:h];
  id<MTLBuffer> x = [heap newBufferWithLength:3000 options:MTLResourceStorageModeShared];
  CHECK(x.heap == heap && heap.usedSize >= 3000 && ![heap newBufferWithLength:3000 options:MTLResourceStorageModeShared] && [heap maxAvailableSizeWithAlignment:256] == 1024);
  [x makeAliasable];
  CHECK([heap newBufferWithLength:3000 options:MTLResourceStorageModeShared].contents == x.contents);

  CVPixelBufferRef pixels = NULL;
  CVMetalTextureCacheRef cache = NULL;
  CVMetalTextureRef image = NULL;
  CHECK(!CVPixelBufferCreate(NULL, 5, 3, kCVPixelFormatType_32BGRA, NULL, &pixels) && !CVMetalTextureCacheCreate(NULL, NULL, device, NULL, &cache));
  CHECK(!CVMetalTextureCacheCreateTextureFromImage(NULL, cache, pixels, NULL, MTLPixelFormatBGRA8Unorm, 5, 3, 0, &image));
  [CVMetalTextureGetTexture(image) replaceRegion:MTLRegionMake2D(4, 2, 1, 1) mipmapLevel:0 withBytes:"abcd" bytesPerRow:4];
  CHECK(!memcmp((char *)CVPixelBufferGetBaseAddress(pixels) + 2 * CVPixelBufferGetBytesPerRow(pixels) + 16, "abcd", 4));
  CHECK(CVMetalTextureCacheCreateTextureFromImage(NULL, cache, pixels, NULL, MTLPixelFormatBGRA8Unorm, 50, 3, 0, &image) && !image);
  CVPixelBufferRelease(pixels);
  CFRelease(cache);
}

static void order(void) {  // of handlers, queues and events
  id<MTLSharedEvent> event = [device newSharedEvent];
  id<MTLBuffer> b = [device newBufferWithLength:4 options:0];
  id<MTLCommandBuffer> first = [queue commandBuffer], second = [queue commandBuffer];
  NSMutableArray *seen = [NSMutableArray new];
  for (id<MTLCommandBuffer> c in @[first, second]) {
    NSString *name = c == first ? @"1" : @"2";
    [c addScheduledHandler:^(id<MTLCommandBuffer> x) { @synchronized (seen) { [seen addObject:[@"s" stringByAppendingString:name]]; } }];
    [c addCompletedHandler:^(id<MTLCommandBuffer> x) { @synchronized (seen) { [seen addObject:[x.status == MTLCommandBufferStatusCompleted ? @"c" : @"?" stringByAppendingString:name]]; } }];
  }
  [first enqueue];
  id<MTLBlitCommandEncoder> e = [second blitCommandEncoder];
  [e fillBuffer:b range:NSMakeRange(0, 4) value:2];
  [e endEncoding];
  [second encodeSignalEvent:event value:7];
  [second commit];  // waits for the first, which was enqueued before it
  [NSThread sleepForTimeInterval:0.05];
  CHECK(!seen.count && second.status == MTLCommandBufferStatusCommitted);
  e = [first blitCommandEncoder];
  [e fillBuffer:b range:NSMakeRange(0, 4) value:1];
  [e endEncoding];
  [first commit];
  [second waitUntilCompleted];
  // Buffers begin in their order and end in it. That the second begins after the first's completed handler is promised nowhere: they run on another queue.
  CHECK(([seen isEqual:@[@"s1", @"c1", @"s2", @"c2"]] || [seen isEqual:@[@"s1", @"s2", @"c1", @"c2"]]) && *(int *)b.contents == 0x02020202 && event.signaledValue == 7 && second.GPUEndTime >= second.GPUStartTime);
  dispatch_semaphore_t told = dispatch_semaphore_create(0);
  [event notifyListener:[MTLSharedEventListener new] atValue:8 block:^(id<MTLSharedEvent> x, uint64_t v) { dispatch_semaphore_signal(told); }];
  id<MTLCommandBuffer> waits = [[device newCommandQueue] commandBuffer];  // of another queue, until this one signals
  [waits encodeWaitForEvent:event value:8];
  [waits commit];
  CHECK(waits.status != MTLCommandBufferStatusCompleted);
  id<MTLCommandBuffer> signals = [queue commandBuffer];
  [signals encodeSignalEvent:event value:8];
  [signals commit];
  [waits waitUntilCompleted];
  CHECK(!dispatch_semaphore_wait(told, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) && ![event waitUntilSignaledValue:9 timeoutMS:5]);
}

static id<MTLRenderPipelineState> pipeline(NSString *v, NSString *f, MTLVertexDescriptor *vd, NSUInteger samples, BOOL blend) {
  MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
  d.vertexFunction = [library newFunctionWithName:v];
  d.fragmentFunction = [library newFunctionWithName:f];
  d.vertexDescriptor = vd;
  d.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
  d.colorAttachments[0].blendingEnabled = blend;
  d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  d.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  d.rasterSampleCount = samples;
  NSError *error = nil;
  id<MTLRenderPipelineState> p = [device newRenderPipelineStateWithDescriptor:d error:&error];
  if (!p) NSLog(@"FAIL %@", error);
  CHECK(p);
  return p;
}
static const Corner red[3] = {{-1, -1, {255, 0, 0, 255}}, {0, 1, {255, 0, 0, 255}}, {1, -1, {255, 0, 0, 255}}};
static const float one[2] = {1, 1};
static MTLRenderPassDescriptor *pass(id<MTLTexture> t, MTLLoadAction load, MTLClearColor c) {
  MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
  d.colorAttachments[0].texture = t;
  d.colorAttachments[0].loadAction = load;
  d.colorAttachments[0].clearColor = c;
  return d;
}

static void drawing(void) {
  id<MTLTexture> t = texture(MTLPixelFormatBGRA8Unorm, 64, 64, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead);
  MTLRenderPassDescriptor *d = pass(t, MTLLoadActionClear, MTLClearColorMake(0, 0, 1, 1));
  id<MTLBuffer> visible = [device newBufferWithLength:16 options:0];
  d.visibilityResultBuffer = visible;
  id<MTLCommandBuffer> c = [queue commandBuffer];
  id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:d];
  missing(e, @protocol(MTLRenderCommandEncoder));
  [e setRenderPipelineState:pipeline(@"corner", @"paint", corners([MTLVertexDescriptor vertexDescriptor]), 1, NO)];
  [e setVertexBytes:red length:sizeof red atIndex:0];
  [e setVertexBytes:one length:8 atIndex:1];
  [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:8];
  [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  [e setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0];
  [e setScissorRect:(MTLScissorRect){0, 0, 4, 4}];  // a corner of it all, in half a white
  [e setRenderPipelineState:pipeline(@"whole", @"paint", nil, 1, YES)];
  float white[4] = {.5f, .5f, .5f, .5f};
  [e setVertexBytes:white length:16 atIndex:0];
  [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  [e endEncoding];
  finish(c);
  uint32_t p[64 * 64];
  [t getBytes:p bytesPerRow:256 fromRegion:MTLRegionMake2D(0, 0, 64, 64) mipmapLevel:0];
  NSUInteger n = 0;
  for (int k = 0; k < 64 * 64; k++) n += p[k] == 0xffff0000;
  CHECK(p[40 * 64 + 32] == 0xffff0000 && p[63] == 0xff0000ff && n == ((uint64_t *)visible.contents)[1] && labs((long)n - 2048) < 70);
  CHECK(p[0] == 0xff8080ff && p[4] == 0xff0000ff);
  // What was drawn, as a texture; four samples, and their mean.
  id<MTLTexture> small = texture(MTLPixelFormatBGRA8Unorm, 4, 4, MTLTextureUsageRenderTarget);
  MTLTextureDescriptor *md = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:4 height:4 mipmapped:NO];
  md.textureType = MTLTextureType2DMultisample;
  md.sampleCount = 4;
  md.usage = MTLTextureUsageRenderTarget;
  d = pass([device newTextureWithDescriptor:md], MTLLoadActionClear, MTLClearColorMake(0, 0, 0, 0));
  d.colorAttachments[0].resolveTexture = small;
  d.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve;
  c = [queue commandBuffer];
  id<MTLParallelRenderCommandEncoder> all = [c parallelRenderCommandEncoderWithDescriptor:d];
  missing(all, @protocol(MTLParallelRenderCommandEncoder));
  e = [all renderCommandEncoder];
  [e setRenderPipelineState:pipeline(@"whole", @"picture", nil, 4, NO)];
  float full[4] = {1, 1, 1, 1};
  [e setVertexBytes:full length:16 atIndex:0];
  [e setFragmentTexture:t atIndex:0];
  MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
  [e setFragmentSamplerState:[device newSamplerStateWithDescriptor:sd] atIndex:0];
  const uint16_t order[3] = {0, 1, 2};
  id<MTLBuffer> indices = [device newBufferWithBytes:order length:6 options:0];
  [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:3 indexType:MTLIndexTypeUInt16 indexBuffer:indices indexBufferOffset:0];
  [e endEncoding];
  [all endEncoding];
  finish(c);
  uint32_t q[16];
  [small getBytes:q bytesPerRow:16 fromRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0];
  CHECK(q[2 * 4 + 1] == 0xffff0000 && q[3] == 0xff0000ff);
  // A pass keeps what was there when it loads it, and a depth that is nearer stays.
  c = [queue commandBuffer];
  [[c renderCommandEncoderWithDescriptor:pass(small, MTLLoadActionLoad, MTLClearColorMake(1, 1, 1, 1))] endEncoding];
  finish(c);
  uint32_t again[16];
  [small getBytes:again bytesPerRow:16 fromRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0];
  CHECK(!memcmp(q, again, 64));
}

static void computing(void) {
  NSError *error = nil;
  CHECK(library.functionNames.count == 7 && ![library newFunctionWithName:@"nothing"]);
  CHECK(![device newLibraryWithSource:@"kernel void a() { b(); }" options:nil error:&error] && error.domain == MTLLibraryErrorDomain && error.code == MTLLibraryErrorCompileFailure && [error.localizedDescription containsString:@"program_source:1"]);
  MTLFunctionConstantValues *values = [MTLFunctionConstantValues new];
  BOOL yes = YES;
  float three = 3;
  [values setConstantValue:&yes type:MTLDataTypeBool atIndex:0];
  [values setConstantValue:&three type:MTLDataTypeFloat withName:@"bias"];
  id<MTLFunction> f = [library newFunctionWithName:@"add" constantValues:values error:&error];
  CHECK(f && f.functionType == MTLFunctionTypeKernel && f.functionConstantsDictionary[@"bias"].index == 1);
  MTLComputePipelineReflection *told = nil;
  id<MTLComputePipelineState> p = [device newComputePipelineStateWithFunction:f options:MTLPipelineOptionArgumentInfo reflection:&told error:&error];
  CHECK(p && told.arguments.count == 2 && [told.arguments[1].name isEqual:@"b"] && told.arguments[1].bufferDataSize == 4 && told.bindings[0].access == MTLBindingAccessReadWrite);
  id<MTLBuffer> b = [device newBufferWithLength:400 options:0];
  float *v = b.contents;
  for (int k = 0; k < 100; k++) v[k] = k;
  id<MTLCommandBuffer> c = [queue commandBuffer];
  id<MTLComputeCommandEncoder> e = [c computeCommandEncoder];
  missing(e, @protocol(MTLComputeCommandEncoder));
  [e setComputePipelineState:p];
  [e setBuffer:b offset:0 atIndex:0];
  float ten = 10;
  [e setBytes:&ten length:4 atIndex:1];
  [e dispatchThreads:MTLSizeMake(50, 1, 1) threadsPerThreadgroup:MTLSizeMake(p.threadExecutionWidth, 1, 1)];
  [e setBufferOffset:200 atIndex:0];
  [e dispatchThreadgroups:MTLSizeMake(5, 1, 1) threadsPerThreadgroup:MTLSizeMake(2, 1, 1)];
  [e endEncoding];
  finish(c);
  CHECK(v[0] == 23 && v[49] == 72 && v[50] == 73 && v[59] == 82 && v[60] == 60);

  f = [library newFunctionWithName:@"args"];
  id<MTLArgumentEncoder> a = [f newArgumentEncoderWithBufferIndex:0];
  missing(a, @protocol(MTLArgumentEncoder));
  id<MTLBuffer> packed = [device newBufferWithLength:a.encodedLength options:0];
  id<MTLTexture> t = texture(MTLPixelFormatR32Float, 1, 1, MTLTextureUsageShaderRead);
  [t replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:&three bytesPerRow:4];
  MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
  sd.supportArgumentBuffers = YES;
  id<MTLSamplerState> s = [device newSamplerStateWithDescriptor:sd];
  [a setArgumentBuffer:packed offset:0];
  [a setBuffer:b offset:8 atIndex:0];
  [a setTexture:t atIndex:1];
  [a setSamplerState:s atIndex:2];
  *(float *)[a constantDataAtIndex:3] = 5;
  c = [queue commandBuffer];
  e = [c computeCommandEncoder];
  [e setComputePipelineState:[device newComputePipelineStateWithFunction:f error:NULL]];
  [e setBuffer:packed offset:0 atIndex:0];
  [e useResource:b usage:MTLResourceUsageWrite];
  [e useResource:t usage:MTLResourceUsageRead];
  [e dispatchThreads:MTLSizeMake(3, 1, 1) threadsPerThreadgroup:MTLSizeMake(3, 1, 1)];
  [e endEncoding];
  finish(c);
  CHECK(v[1] == 24 && v[2] == 15 && v[4] == 15 && v[5] == 28);

  // A shader without an end is stopped, and the command buffer says so, with the encoder that did it.
  MTLCommandBufferDescriptor *cd = [MTLCommandBufferDescriptor new];
  cd.errorOptions = MTLCommandBufferErrorOptionEncoderExecutionStatus;
  c = [queue commandBufferWithDescriptor:cd];
  e = [c computeCommandEncoder];
  e.label = @"endless";
  [e setComputePipelineState:[device newComputePipelineStateWithFunction:[library newFunctionWithName:@"forever"] error:NULL]];
  id<MTLBuffer> two = [device newBufferWithLength:8 options:0];
  [e setBuffer:two offset:0 atIndex:0];
  [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
  [e endEncoding];
  [c commit];
  [c waitUntilCompleted];
  id<MTLCommandBufferEncoderInfo> info = c.error.userInfo[MTLCommandBufferEncoderInfoErrorKey][0];
  CHECK(c.status == MTLCommandBufferStatusError && c.error.domain == MTLCommandBufferErrorDomain && c.error.code == MTLCommandBufferErrorTimeout && [info.label isEqual:@"endless"] && info.errorState == MTLCommandEncoderErrorStateFaulted);
}

static void loader(void) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(2, 2), YES, 1);
  [UIColor.redColor setFill];
  UIRectFill(CGRectMake(0, 0, 2, 1));
  [UIColor.blueColor setFill];
  UIRectFill(CGRectMake(0, 1, 2, 1));
  NSData *png = UIImagePNGRepresentation(UIGraphicsGetImageFromCurrentImageContext());
  UIGraphicsEndImageContext();
  MTKTextureLoader *l = [[MTKTextureLoader alloc] initWithDevice:device];
  NSError *error = nil;
  uint32_t p[4];
  id<MTLTexture> t = [l newTextureWithData:png options:@{MTKTextureLoaderOptionSRGB: @NO, MTKTextureLoaderOptionGenerateMipmaps: @YES} error:&error];
  [t getBytes:p bytesPerRow:8 fromRegion:MTLRegionMake2D(0, 0, 2, 2) mipmapLevel:0];
  CHECK(t.pixelFormat == MTLPixelFormatRGBA8Unorm && p[0] == 0xff0000ff && p[3] == 0xffff0000 && t.mipmapLevelCount == 2);
  [t getBytes:p bytesPerRow:4 fromRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:1];
  CHECK((p[0] & 255) == 128 && (p[0] >> 16 & 255) == 128);
  t = [l newTextureWithData:png options:@{MTKTextureLoaderOptionOrigin: MTKTextureLoaderOriginBottomLeft} error:&error];
  [t getBytes:p bytesPerRow:8 fromRegion:MTLRegionMake2D(0, 0, 2, 2) mipmapLevel:0];
  CHECK(t.pixelFormat == MTLPixelFormatRGBA8Unorm_sRGB && p[0] == 0xffff0000);
  CHECK(![l newTextureWithData:[@"PVR\3 and so on" dataUsingEncoding:NSUTF8StringEncoding] options:nil error:&error] && error.domain == MTKTextureLoaderErrorDomain);
}

// ---- Faults that a review found ----
static void waiting(void) {  // a completed handler that waits for what comes after it does not stop the queue
  dispatch_semaphore_t scheduled = dispatch_semaphore_create(0);
  __block BOOL came = NO, whole = NO;
  id<MTLCommandBuffer> first = [queue commandBuffer];
  [first addCompletedHandler:^(id<MTLCommandBuffer> b) {
    id<MTLCommandBuffer> second = [queue commandBuffer];
    [second addScheduledHandler:^(id<MTLCommandBuffer> x) { dispatch_semaphore_signal(scheduled); }];
    [second commit];
    came = !dispatch_semaphore_wait(scheduled, dispatch_time(DISPATCH_TIME_NOW, 2 * (int64_t)NSEC_PER_SEC));
    if (came) [second waitUntilCompleted];
    whole = b.status == MTLCommandBufferStatusCompleted;
  }];
  finish(first);
  CHECK(came && whole);  // and waitUntilCompleted came back after the handler
}
static void foreign(void) {  // texts that are not ASCII
  for (NSString *text in @[@"kernel void g(){ int é = 1; }", @"\ufeff kernel void g(){}", @"kernel void g(){\u00a0}", @"kernel void g(){ “x”; }"]) {
    NSError *error = nil;
    @try {
      if (![device newLibraryWithSource:text options:nil error:&error]) CHECK(error.localizedDescription.length);
      [device newLibraryWithSource:text options:nil error:NULL];
    } @catch (NSException *e) { NSLog(@"FAIL %@: %@", text, e); exit(1); }
  }
  // A name that is not UTF-8 in a compiled library, or a message with a piece of one, comes to nobody as nil.
  NSMutableData *bad = [NSMutableData dataWithBytes:"MTLB\xe9\xe9\xe9\xe9" length:8];
  bad.length = 300;
  NSError *error = nil;
  CHECK(![device newLibraryWithData:dispatch_data_create(bad.bytes, bad.length, NULL, NULL) error:&error] && error.localizedDescription.length);
}
static void outliving(void) {  // what is told of a function, when the function and its library are gone
  NSArray<MTLVertexAttribute *> *a;
  NSArray<MTLAttribute *> *in;
  MTLFunctionConstant *constant;
  id<MTLArgumentEncoder> outer, inner;
  __weak id gone;
  @autoreleasepool {
    id<MTLLibrary> l = [device newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\nconstant int often [[function_constant(4)]];\n"
        "struct In { float2 place [[attribute(0)]]; float4 paint [[attribute(1)]]; };\nvertex float4 v(In in [[stage_in]]) { return in.paint + float4(in.place, 0, 1); }\n"
        "struct Within { float one [[id(0)]]; device float *two [[id(1)]]; };\nstruct Around { constant Within *w [[id(0)]]; };\n"
        "kernel void k(constant Around &a [[buffer(0)]]) { a.w->two[0] = a.w->one + often; }\n" options:nil error:NULL];
    CHECK(l);
    gone = l;
    id<MTLFunction> v = [l newFunctionWithName:@"v"];
    a = v.vertexAttributes, in = v.stageInputAttributes;
    constant = v.functionConstantsDictionary[@"often"];
    MTLFunctionConstantValues *values = [MTLFunctionConstantValues new];
    int two = 2;
    [values setConstantValue:&two type:MTLDataTypeInt atIndex:4];
    outer = [[l newFunctionWithName:@"k" constantValues:values error:NULL] newArgumentEncoderWithBufferIndex:0];
  }
  CHECK(gone);  // held by those five
  NSMutableArray *over = [NSMutableArray new];  // takes the memory, if it was given back
  for (int k = 0; k < 20; k++) [over addObject:[device newLibraryWithSource:[NSString stringWithFormat:@"kernel void other%d(device float *x [[buffer(0)]]) { x[0] = %d; }", k, k] options:nil error:NULL]];
  CHECK([a[0].name isEqual:@"place"] && a[1].attributeIndex == 1 && a[1].attributeType == MTLDataTypeFloat4 && [in[1].name isEqual:@"paint"]);
  CHECK([constant.name isEqual:@"often"] && constant.index == 4 && constant.type == MTLDataTypeInt && constant.required);
  a = nil, in = nil, constant = nil;
  inner = [outer newArgumentEncoderForBufferAtIndex:0];
  outer = nil;
  CHECK(inner.encodedLength == 16);
  inner = nil;
  @autoreleasepool {}
  CHECK(!gone);
}
static void neighbours(void) {  // two buffers side by side in a heap, and another offset for one of them
  MTLHeapDescriptor *h = [MTLHeapDescriptor new];
  h.size = 4096;
  id<MTLHeap> heap = [device newHeapWithDescriptor:h];
  id<MTLBuffer> x = [heap newBufferWithLength:256 options:0], y = [heap newBufferWithLength:256 options:0], out = [device newBufferWithLength:16 options:0];
  CHECK(y.gpuAddress == x.gpuAddress + 256);
  for (int k = 0; k < 64; k++) ((float *)x.contents)[k] = 1000 + k, ((float *)y.contents)[k] = 2000 + k;
  id<MTLLibrary> l = [device newLibraryWithSource:@"kernel void two(device float *y [[buffer(0)]], device float *x [[buffer(1)]], device float *o [[buffer(2)]]) { o[0] = y[0]; o[1] = x[0]; }" options:nil error:NULL];
  id<MTLCommandBuffer> c = [queue commandBuffer];
  id<MTLComputeCommandEncoder> e = [c computeCommandEncoder];
  [e setComputePipelineState:[device newComputePipelineStateWithFunction:[l newFunctionWithName:@"two"] error:NULL]];
  [e setBuffer:y offset:0 atIndex:0];
  [e setBuffer:x offset:0 atIndex:1];
  [e setBuffer:out offset:0 atIndex:2];
  [e setBufferOffset:4 atIndex:0];
  [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
  [e endEncoding];
  finish(c);
  const float *o = out.contents;
  CHECK(o[0] == 2001 && o[1] == 1000);
}
static float seen(id<MTLComputePipelineState> state, id<MTLBuffer> of, NSUInteger offset) {  // by a shader
  id<MTLBuffer> out = [device newBufferWithLength:16 options:0];
  id<MTLCommandBuffer> c = [queue commandBuffer];
  id<MTLComputeCommandEncoder> e = [c computeCommandEncoder];
  [e setComputePipelineState:state];
  [e setBuffer:of offset:offset atIndex:0];
  [e setBuffer:out offset:0 atIndex:1];
  [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
  [e endEncoding];
  finish(c);
  return *(float *)out.contents;
}
static void overlapping(void) {  // buffers without a copy over the same memory, of which one goes before the other
  enum { SIZE = 65536, PAGE = 16384 };
  float *own = NULL;
  CHECK(!posix_memalign((void **)&own, PAGE, SIZE));
  for (int k = 0; k < SIZE / 4; k++) own[k] = (float)k;
  id<MTLLibrary> l = [device newLibraryWithSource:@"kernel void one(device float *a [[buffer(0)]], device float *o [[buffer(1)]]) { o[0] = a[0]; }" options:nil error:NULL];
  id<MTLComputePipelineState> state = [device newComputePipelineStateWithFunction:[l newFunctionWithName:@"one"] error:NULL];
  @autoreleasepool {
    id<MTLBuffer> all = [device newBufferWithBytesNoCopy:own length:SIZE options:0 deallocator:nil];
    @autoreleasepool {
      id<MTLBuffer> within = [device newBufferWithBytesNoCopy:(char *)own + PAGE length:PAGE options:0 deallocator:nil];
      CHECK(seen(state, all, 12288 * 4) == 12288 && seen(state, all, 4) == 1 && seen(state, within, 8) == PAGE / 4 + 2);
      within = nil;
    }
    CHECK(seen(state, all, PAGE + 8) == PAGE / 4 + 2 && seen(state, all, 12288 * 4) == 12288);
    // From the same place, the shorter one first and then the longer one.
    @autoreleasepool { id<MTLBuffer> start = [device newBufferWithBytesNoCopy:own length:PAGE options:0 deallocator:nil]; CHECK(seen(state, start, 4) == 1); start = nil; }
    CHECK(seen(state, all, 4) == 1 && seen(state, all, 12288 * 4) == 12288);
    id<MTLBuffer> start = [device newBufferWithBytesNoCopy:own length:PAGE options:0 deallocator:nil];
    @autoreleasepool { all = nil; }
    CHECK(seen(state, start, 4) == 1);
  }
  free(own);
}
static void resized(void) {  // a layer without a drawableSize of its own follows its bounds
  CAMetalLayer *l = [CAMetalLayer layer];
  l.device = device;
  l.bounds = CGRectMake(0, 0, 100, 100);
  for (int k = 0; k < 3; k++) @autoreleasepool { CHECK([l nextDrawable].texture.width == 100); }
  l.bounds = CGRectMake(0, 0, 50, 200);
  @autoreleasepool {
    id<CAMetalDrawable> a = [l nextDrawable], b = [l nextDrawable], c = [l nextDrawable];  // three again, none of them lost
    CHECK(a.texture.width == 50 && a.texture.height == 200 && b.texture.height == 200 && c.texture.height == 200);
  }
  l.contentsScale = 2;
  @autoreleasepool { CHECK([l nextDrawable].texture.height == 400); }
}
static void parted(void) {  // a drawable that only an encoder of a parallel encoder names is shown
  CAMetalLayer *l = [CAMetalLayer layer];
  l.device = device;
  l.framebufferOnly = NO;
  l.drawableSize = CGSizeMake(8, 8);
  dispatch_semaphore_t shown = dispatch_semaphore_create(0);
  @autoreleasepool {
    id<CAMetalDrawable> d = [l nextDrawable];
    [d addPresentedHandler:^(id<MTLDrawable> x) { dispatch_semaphore_signal(shown); }];
    id<MTLCommandBuffer> c = [queue commandBuffer];
    id<MTLParallelRenderCommandEncoder> all = [c parallelRenderCommandEncoderWithDescriptor:pass(texture(MTLPixelFormatRGBA8Unorm, 8, 8, MTLTextureUsageRenderTarget), MTLLoadActionClear, MTLClearColorMake(0, 0, 0, 1))];
    id<MTLRenderCommandEncoder> one = [all renderCommandEncoder], other = [all renderCommandEncoder];
    [one setFragmentTexture:d.texture atIndex:0];
    [other useResource:d.texture usage:MTLResourceUsageRead];
    [one endEncoding], [other endEncoding], [all endEncoding];
    [c presentDrawable:d];
    finish(c);
  }
  CHECK(!dispatch_semaphore_wait(shown, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)));
}
static void large(void) {  // a picture that no texture can hold
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(20000, 1), YES, 1);
  UIImage *wide = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  MTKTextureLoader *l = [[MTKTextureLoader alloc] initWithDevice:device];
  NSError *error = nil;
  CHECK(wide.CGImage && ![l newTextureWithCGImage:wide.CGImage options:nil error:&error] && [error.domain isEqual:MTKTextureLoaderErrorDomain] && error.localizedDescription.length);
  error = nil;
  CHECK(![l newTextureWithData:UIImagePNGRepresentation(wide) options:nil error:&error] && error);
}
static void repaired(void) { waiting(); foreign(); outliving(); neighbours(); overlapping(); resized(); parted(); large(); }

// ---- What is seen ----
@interface Drawing : NSObject <MTKViewDelegate> { @public id<MTLRenderPipelineState> state; int frames, sizes; UILabel *label; }
@end
@implementation Drawing
- (void)mtkView:(MTKView *)v drawableSizeWillChange:(CGSize)size { sizes++; }
- (void)drawInMTKView:(MTKView *)v {
  CHECK(sizes == 1);  // told before it draws
  id<MTLCommandBuffer> c = [queue commandBuffer];
  id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:v.currentRenderPassDescriptor];
  [e setRenderPipelineState:state];
  [e setVertexBytes:red length:sizeof red atIndex:0];
  [e setVertexBytes:one length:8 atIndex:1];
  [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  [e endEncoding];
  [c presentDrawable:v.currentDrawable];
  [c commit];
  label.text = [NSString stringWithFormat:@"Frames %d", ++frames];
}
@end
@interface OwnView : MTKView
@end
@implementation OwnView  // draws in drawRect:, when it is asked to
- (void)drawRect:(CGRect)r {
  id<MTLCommandBuffer> c = [queue commandBuffer];
  id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:self.currentRenderPassDescriptor];
  [e setViewport:(MTLViewport){0, 0, self.drawableSize.width, self.drawableSize.height / 2, 0, 1}];
  [e setRenderPipelineState:pipeline(@"whole", @"paint", nil, 4, NO)];
  float yellow[4] = {1, .8f, 0, 1};
  [e setVertexBytes:yellow length:16 atIndex:0];
  [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  [e endEncoding];
  [c presentDrawable:self.currentDrawable];
  [c commit];
}
@end
@interface LayerView : UIView
@end
@implementation LayerView
+ (Class)layerClass { return CAMetalLayer.class; }
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate {
  Drawing *_drawing;
  MTKView *_view;
  UILabel *_state;
}
- (void)show:(UIView *)v name:(NSString *)name at:(int)k {
  v.frame = CGRectMake(20 + k % 2 * 170, 200 + k / 2 * 170, 150, 150);
  v.isAccessibilityElement = YES;
  v.accessibilityLabel = name;
  [self.window.rootViewController.view addSubview:v];
}
- (UIView *)layer:(MTLClearColor)color opaque:(BOOL)opaque {
  LayerView *v = [LayerView new];
  CAMetalLayer *l = (CAMetalLayer *)v.layer;
  CHECK(l.pixelFormat == MTLPixelFormatBGRA8Unorm && l.framebufferOnly && l.maximumDrawableCount == 3 && !l.nextDrawable);
  l.device = device;
  l.opaque = opaque;
  l.drawableSize = CGSizeMake(30, 20);
  id<CAMetalDrawable> a = [l nextDrawable], b = [l nextDrawable], c = [l nextDrawable];
  CHECK(a.texture.width == 30 && a.texture.framebufferOnly && a.layer == l && a.texture != b.texture && c && c.drawableID == a.drawableID + 2);
  id<MTLCommandBuffer> work = [queue commandBuffer];
  [[work renderCommandEncoderWithDescriptor:pass(b.texture, MTLLoadActionClear, color)] endEncoding];
  UILabel *state = _state;
  [b addPresentedHandler:^(id<MTLDrawable> d) {
    CHECK(d.presentedTime > 0);
    dispatch_async(dispatch_get_main_queue(), ^{ if ([state.text isEqual:@"one"]) state.text = @"Drawn"; else state.text = @"one"; });
  }];
  [work presentDrawable:b];
  [work commit];
  return v;
}
- (void)late:(UIButton *)b {  // work that takes long, of which the main thread knows nothing: `settle` waits for it
  id<MTLSharedEvent> event = [device newSharedEvent];
  id<MTLCommandBuffer> work = [queue commandBuffer];
  [work encodeWaitForEvent:event value:1];
  UILabel *state = _state;
  [work addCompletedHandler:^(id<MTLCommandBuffer> w) { dispatch_async(dispatch_get_main_queue(), ^{ state.text = @"Late work done"; }); }];
  [work commit];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ event.signaledValue = 1; });
}
- (void)start:(UIButton *)b {  // the first tap starts it, the second stops it: an app whose screen goes on changing does not settle
  _view.paused = !_view.paused;
  _state.text = _view.paused ? @"Stopped" : @"Going";
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  device = MTLCreateSystemDefaultDevice();
  CHECK(device && device == MTLCreateSystemDefaultDevice() && device.name.length && [device supportsFamily:MTLGPUFamilyCommon1] && ![device supportsFamily:MTLGPUFamilyApple9]);
  missing(device, @protocol(MTLDevice));
  queue = [device newCommandQueue];
  missing(queue, @protocol(MTLCommandQueue));
  missing([queue commandBuffer], @protocol(MTLCommandBuffer));
  missing([device newBufferWithLength:4 options:0], @protocol(MTLBuffer));
  missing(texture(MTLPixelFormatR8Unorm, 1, 1, MTLTextureUsageShaderRead), @protocol(MTLTexture));
  missing([device newSharedEvent], @protocol(MTLSharedEvent));
  missing([device newFence], @protocol(MTLFence));
  NSError *error = nil;
  library = [device newLibraryWithSource:source options:nil error:&error];
  if (!library) NSLog(@"FAIL %@", error);
  CHECK(library && !device.newDefaultLibrary);
  descriptors();
  resources();
  order();
  drawing();
  computing();
  loader();
  repaired();
  CHECK(![MTLCaptureManager.sharedCaptureManager startCaptureWithDescriptor:[MTLCaptureDescriptor new] error:&error] && !MTLCaptureManager.sharedCaptureManager.isCapturing);

  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  self.window.rootViewController.view.backgroundColor = UIColor.whiteColor;
  [self.window makeKeyAndVisible];
  UIView *root = self.window.rootViewController.view;
  UILabel *(^label)(CGFloat, NSString *) = ^(CGFloat y, NSString *text) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, y, 200, 24)];
    l.text = text;
    [root addSubview:l];
    return l;
  };
  label(60, @"Checks passed");
  _state = label(90, @"");
  _drawing = [Drawing new];
  _drawing->label = label(120, @"Frames 0");
  _drawing->state = pipeline(@"corner", @"paint", corners([MTLVertexDescriptor vertexDescriptor]), 1, NO);
  _view = [[MTKView alloc] initWithFrame:CGRectZero device:device];
  _view.clearColor = MTLClearColorMake(0, 0, 1, 1);
  _view.delegate = _drawing;
  _view.paused = YES;
  [self show:_view name:@"triangle" at:0];
  [self show:[self layer:MTLClearColorMake(0, 1, 0, .2) opaque:YES] name:@"cleared" at:1];
  [self show:[self layer:MTLClearColorMake(.5, 0, 0, .5) opaque:NO] name:@"half" at:2];
  OwnView *own = [[OwnView alloc] initWithFrame:CGRectZero device:device];
  own.enableSetNeedsDisplay = YES;
  own.paused = YES;
  own.sampleCount = 4;
  own.clearColor = MTLClearColorMake(.5, 0, .5, 1);
  [self show:own name:@"upper half" at:3];
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:@"Start" forState:UIControlStateNormal];
  b.frame = CGRectMake(20, 150, 80, 40);
  [b addTarget:self action:@selector(start:) forControlEvents:UIControlEventTouchUpInside];
  [root addSubview:b];
  UIButton *late = [UIButton buttonWithType:UIButtonTypeSystem];
  [late setTitle:@"Late" forState:UIControlStateNormal];
  late.frame = CGRectMake(120, 150, 80, 40);
  [late addTarget:self action:@selector(late:) forControlEvents:UIControlEventTouchUpInside];
  [root addSubview:late];
  dispatch_async(dispatch_get_main_queue(), ^{ [root layoutIfNeeded]; [self->_view draw]; });
  return YES;
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); } }
