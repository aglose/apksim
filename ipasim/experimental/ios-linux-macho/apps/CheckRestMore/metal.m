// Metal: the second colour of a fragment, where [[stage_in]] of a kernel begins, layers of extended range. Then what archives keep of
// anchors, and particles with a depth.
#import "Check.h"
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>

static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "vertex float4 whole(uint k [[vertex_id]]) { return float4(k == 1 ? 3 : -1, k == 2 ? 3 : -1, 0, 1); }\n"
    "struct Two { float4 color [[color(0), index(0)]]; float4 cover [[color(0), index(1)]]; };\n"
    "fragment Two two() { Two t; t.color = float4(1, 1, 1, 1); t.cover = float4(1, 0.5, 0, 1); return t; }\n"
    "fragment float4 light() { return float4(0.5, 2, 0, 1); }\n"
    "struct In { float v [[attribute(0)]]; };\n"
    "kernel void take(In in [[stage_in]], device float *out [[buffer(1)]], uint at [[thread_position_in_grid]]) { out[at] = in.v; }\n";

static MTLRenderPassDescriptor *onto(id<MTLTexture> t) {
  MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
  d.colorAttachments[0].texture = t;
  d.colorAttachments[0].loadAction = MTLLoadActionClear;
  d.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
  return d;
}

void metal(UIView *page) {
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  if (!device) return;
  NSError *error = nil;
  id<MTLLibrary> library = [device newLibraryWithSource:kSource options:nil error:&error];
  SAME(error, nil);
  id<MTLCommandQueue> queue = [device newCommandQueue];
  // What is there times one minus the second colour, and the first times the second: subpixels of text are drawn so.
  MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
  d.vertexFunction = [library newFunctionWithName:@"whole"];
  d.fragmentFunction = [library newFunctionWithName:@"two"];
  MTLRenderPipelineColorAttachmentDescriptor *a = d.colorAttachments[0];
  a.pixelFormat = MTLPixelFormatRGBA8Unorm;
  a.blendingEnabled = YES;
  a.sourceRGBBlendFactor = MTLBlendFactorSource1Color;
  a.destinationRGBBlendFactor = MTLBlendFactorOneMinusSource1Color;
  a.sourceAlphaBlendFactor = MTLBlendFactorSource1Alpha;
  a.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSource1Alpha;
  id<MTLRenderPipelineState> pipeline = [device newRenderPipelineStateWithDescriptor:d error:&error];
  SAME(error, nil);
  MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:8 height:8 mipmapped:NO];
  td.usage = MTLTextureUsageRenderTarget;
  id<MTLTexture> t = [device newTextureWithDescriptor:td];
  id<MTLCommandBuffer> c = [queue commandBuffer];
  id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:onto(t)];
  [e setRenderPipelineState:pipeline];
  [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  [e endEncoding];
  [c commit];
  [c waitUntilCompleted];
  uint8_t p[4];
  [t getBytes:p bytesPerRow:4 fromRegion:MTLRegionMake2D(3, 3, 1, 1) mipmapLevel:0];
  CHECK(p[0] == 255 && abs(p[1] - 128) < 2 && p[2] == 255 && p[3] == 255);

  // A kernel whose thread 0 reads the third number.
  MTLComputePipelineDescriptor *k = [MTLComputePipelineDescriptor new];
  k.computeFunction = [library newFunctionWithName:@"take"];
  k.stageInputDescriptor = [MTLStageInputOutputDescriptor stageInputOutputDescriptor];
  k.stageInputDescriptor.attributes[0].format = MTLAttributeFormatFloat;
  k.stageInputDescriptor.layouts[0].stride = 4;
  k.stageInputDescriptor.layouts[0].stepFunction = MTLStepFunctionThreadPositionInGridX;
  id<MTLComputePipelineState> take = [device newComputePipelineStateWithDescriptor:k options:0 reflection:nil error:&error];
  SAME(error, nil);
  float in[6] = {10, 11, 12, 13, 14, 15};
  id<MTLBuffer> from = [device newBufferWithBytes:in length:sizeof in options:0], to = [device newBufferWithLength:16 options:0];
  c = [queue commandBuffer];
  id<MTLComputeCommandEncoder> q = [c computeCommandEncoder];
  [q setComputePipelineState:take];
  [q setBuffer:from offset:0 atIndex:0];
  [q setBuffer:to offset:0 atIndex:1];
  [q setStageInRegion:MTLRegionMake1D(2, 4)];
  [q dispatchThreads:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)];
  [q endEncoding];
  [c commit];
  [c waitUntilCompleted];
  const float *out = to.contents;
  CHECK(out[0] == 12 && out[3] == 15);

  // Layers of ten bits and more: half the light is 188 of 255, and what is brighter than the screen is as bright as it gets. The test looks.
  const MTLPixelFormat formats[] = {MTLPixelFormatBGR10_XR_sRGB, MTLPixelFormatBGRA10_XR, MTLPixelFormatRGBA16Float};
  for (int i = 0; i < 3; i++) {
    CAMetalLayer *l = [CAMetalLayer layer];
    l.device = device;
    l.pixelFormat = formats[i];
    CHECK(l.pixelFormat == formats[i]);
    l.wantsExtendedDynamicRangeContent = YES;
    if (i == 2) {
      CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
      l.colorspace = space;
      CGColorSpaceRelease(space);
    }
    l.frame = CGRectMake(20 + 50 * i, 660, 40, 40);
    [page.layer addSublayer:l];
    d.fragmentFunction = [library newFunctionWithName:@"light"];
    a.blendingEnabled = NO;
    a.pixelFormat = formats[i];
    pipeline = [device newRenderPipelineStateWithDescriptor:d error:&error];
    id<CAMetalDrawable> drawable = [l nextDrawable];
    c = [queue commandBuffer];
    e = [c renderCommandEncoderWithDescriptor:onto(drawable.texture)];
    [e setRenderPipelineState:pipeline];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    [c presentDrawable:drawable];
    [c commit];
  }
}

void layers(UIView *page) {
  // Anchors keep their place in the view that is archived with them, and a constraint the distance that it is about.
  UIView *root = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)], *inside = [[UIView alloc] initWithFrame:CGRectMake(10, 10, 10, 10)];
  [root addSubview:inside];
  NSLayoutConstraint *gap = [[root.leadingAnchor anchorWithOffsetToAnchor:inside.leadingAnchor] constraintEqualToAnchor:inside.widthAnchor multiplier:2];
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:@[ root, inside.bottomAnchor, gap ] requiringSecureCoding:NO error:NULL];
  NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:NULL];
  u.requiresSecureCoding = NO;
  NSArray *back = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey];
  CHECK(back.count == 3);
  UIView *again = back.firstObject, *child = again.subviews.firstObject;
  SAME(back[1], child.bottomAnchor);
  child.translatesAutoresizingMaskIntoConstraints = NO;
  [back[2] setActive:YES];
  [child.widthAnchor constraintEqualToConstant:15].active = YES;
  [again layoutIfNeeded];
  NEAR(child.frame.origin.x, 30, 0.01);

  // One particle, 100 points in front of a layer that is seen from 200: twice as far from the middle, and twice as large; flat it stays.
  for (int deep = 0; deep < 2; deep++) {
    CALayer *room = [CALayer layer];
    room.frame = CGRectMake(20, deep ? 560 : 450, 200, 100);
    CATransform3D eye = CATransform3DIdentity;
    eye.m34 = -1 / 200.0;
    room.sublayerTransform = eye;
    CAEmitterLayer *l = [CAEmitterLayer layer];
    l.frame = room.bounds;
    l.emitterPosition = CGPointMake(130, 50);
    l.emitterZPosition = 100;
    l.preservesDepth = deep;
    CAEmitterCell *cell = [CAEmitterCell emitterCell];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(10, 10), YES, 1);
    [UIColor.redColor setFill];
    UIRectFill(CGRectMake(0, 0, 10, 10));
    cell.contents = (__bridge id)UIGraphicsGetImageFromCurrentImageContext().CGImage;
    UIGraphicsEndImageContext();
    cell.birthRate = 5;
    cell.lifetime = 2;
    l.emitterCells = @[ cell ];
    [room addSublayer:l];
    [page.layer addSublayer:room];
  }
}
