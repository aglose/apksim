// A scene in an app's own Metal frame: it is drawn by the processor and laid over what is there as one rectangle.
// Metal is a library of its own, which such an app has loaded: its classes are asked for by name.
#import "SpriteKit_Private.h"

@implementation SKRenderer {
  id<MTLDevice> _device;
  NSMutableDictionary<NSNumber *, id<MTLRenderPipelineState>> *_states;  // for each kind of target
  double _last;
  BOOL _started;
}
+ (SKRenderer *)rendererWithDevice:(id<MTLDevice>)device {
  SKRenderer *r = [self new];
  r->_device = device;
  return r;
}
- (instancetype)init {
  if ((self = [super init])) _shouldCullNonVisibleNodes = YES, _states = [NSMutableDictionary new];
  return self;
}
- (void)updateAtTime:(NSTimeInterval)time {
  double dt = _started ? MIN(0.1, MAX(0, time - _last)) : 0;  // as in a view: after a long pause nothing jumps
  _last = time, _started = YES;
  [_scene _apxStep:dt at:time];
}
- (id<MTLRenderPipelineState>)_apxStateFor:(MTLRenderPassDescriptor *)pass {
  id<MTLTexture> to = pass.colorAttachments[0].texture;
  MTLPixelFormat depth = pass.depthAttachment.texture ? pass.depthAttachment.texture.pixelFormat : MTLPixelFormatInvalid;
  MTLPixelFormat stencil = pass.stencilAttachment.texture ? pass.stencilAttachment.texture.pixelFormat : MTLPixelFormatInvalid;
  NSNumber *key = @(((unsigned long long)to.pixelFormat << 40) | ((unsigned long long)depth << 24) | ((unsigned long long)stencil << 8) | to.sampleCount);
  if (_states[key]) return _states[key];
  static NSString *const source = @"#include <metal_stdlib>\nusing namespace metal;\nstruct Corner { float4 at [[position]]; float2 uv; };\n"
    "vertex Corner apx_corner(uint i [[vertex_id]]) { float2 p = float2(i & 1, i >> 1); Corner c; c.at = float4(p * 2 - 1, 0, 1); c.uv = float2(p.x, 1 - p.y); return c; }\n"
    "fragment float4 apx_pixel(Corner c [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(filter::nearest); return t.sample(s, c.uv); }\n";
  NSError *error = nil;
  id<MTLLibrary> library = [_device newLibraryWithSource:source options:nil error:&error];
  MTLRenderPipelineDescriptor *d = [NSClassFromString(@"MTLRenderPipelineDescriptor") new];
  d.vertexFunction = [library newFunctionWithName:@"apx_corner"], d.fragmentFunction = [library newFunctionWithName:@"apx_pixel"];
  MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0];
  c.pixelFormat = to.pixelFormat;
  c.blendingEnabled = YES;
  c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne;
  c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  d.depthAttachmentPixelFormat = depth, d.stencilAttachmentPixelFormat = stencil, d.rasterSampleCount = MAX(1, to.sampleCount);
  id<MTLRenderPipelineState> state = [_device newRenderPipelineStateWithDescriptor:d error:&error];
  if (state) _states[key] = state;
  else NSLog(@"SKRenderer: %@", error);
  return state;
}
// UNDOCUMENTED: the scene's background covers what is there; an app that wants to see through gives it a clear colour.
- (void)renderWithViewport:(CGRect)viewport renderCommandEncoder:(id<MTLRenderCommandEncoder>)encoder renderPassDescriptor:(MTLRenderPassDescriptor *)pass commandQueue:(id<MTLCommandQueue>)queue {
  if (!_scene || !encoder || !(viewport.size.width >= 1) || !(viewport.size.height >= 1) || MAX(viewport.size.width, viewport.size.height) > 4096) return;
  if (!_device) _device = queue.device;
  id<MTLRenderPipelineState> state = [self _apxStateFor:pass];
  CGSize size = viewport.size;
  CGFloat scale = 1;
  id<MTLTexture> texture = nil;
  __block id<MTLTexture> made = nil;
  CGImageRef image = !state ? NULL : ApxSKPicture((CGRect){CGPointZero, size}, &scale, ^(CGContextRef c) {
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 0, size.height), CGContextScaleCTM(c, 1, -1);
    int nodes = ApxSKDrawScene(self->_scene, c, size, CGColorGetAlpha(self->_scene.backgroundColor.CGColor) <= 0);
    NSMutableArray *says = [NSMutableArray new];  // as a view does
    if (self->_showsNodeCount) [says addObject:[NSString stringWithFormat:@"nodes:%d", nodes]];
    if (self->_showsDrawCount) [says addObject:[NSString stringWithFormat:@"draws:%d", nodes]];
    if (self->_showsQuadCount) [says addObject:[NSString stringWithFormat:@"quads:%d", nodes]];
    ApxSKDrawOver(self->_scene, c, size, self->_showsPhysics, self->_showsFields, says);
    CGContextRestoreGState(c);
    size_t w = CGBitmapContextGetWidth(c), h = CGBitmapContextGetHeight(c);
    MTLTextureDescriptor *d = [NSClassFromString(@"MTLTextureDescriptor") texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:NO];
    made = [self->_device newTextureWithDescriptor:d];
    if (CGBitmapContextGetData(c)) [made replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:CGBitmapContextGetData(c) bytesPerRow:CGBitmapContextGetBytesPerRow(c)];
  });
  CGImageRelease(image);
  texture = made;
  if (!texture) return;
  [encoder setViewport:(MTLViewport){viewport.origin.x, viewport.origin.y, size.width, size.height, 0, 1}];
  [encoder setRenderPipelineState:state];
  [encoder setCullMode:MTLCullModeNone];
  [encoder setFragmentTexture:texture atIndex:0];
  [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
}
- (void)renderWithViewport:(CGRect)viewport commandBuffer:(id<MTLCommandBuffer>)buffer renderPassDescriptor:(MTLRenderPassDescriptor *)pass {
  id<MTLRenderCommandEncoder> encoder = [buffer renderCommandEncoderWithDescriptor:pass];
  [self renderWithViewport:viewport renderCommandEncoder:encoder renderPassDescriptor:pass commandQueue:buffer.commandQueue];
  [encoder endEncoding];
}
@end
