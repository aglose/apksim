// The renderer without a view: pictures at the times an app names, and into its Metal textures.
#import "SceneKit_Private.h"
#import "SCNSceneRenderer.h"
#include <dlfcn.h>

// Metal is a library of its own, which an app that uses it has loaded.
id<MTLDevice> ApxSceneDevice(void) {
  typedef id<MTLDevice> (*Maker)(void) NS_RETURNS_RETAINED;
  Maker any = (Maker)dlsym(RTLD_DEFAULT, "MTLCreateSystemDefaultDevice");
  return any ? any() : nil;
}

@implementation SCNRenderer {
  ApxSCNRender *_r;
  id<MTLDevice> _device;
  id<MTLCommandQueue> _queue;
  MTLRenderPassDescriptor *_pass;
  CGRect _viewport;
  double _time;
}
+ (instancetype)rendererWithDevice:(id<MTLDevice>)device options:(NSDictionary *)options {
  SCNRenderer *r = [self new];
  r->_device = device ?: ApxSceneDevice();
  return r;
}
+ (instancetype)rendererWithContext:(EAGLContext *)context options:(NSDictionary *)options {
  apx_gap("SceneKit: a renderer does not draw into an OpenGL ES context; snapshots and Metal work");
  return [self new];
}
- (instancetype)init {
  if ((self = [super init])) _r = [ApxSCNRender new], _r->_owner = self, _viewport = CGRectMake(0, 0, 1, 1);
  return self;
}
APX_SCENE_RENDERER
- (CGSize)_apxSize { return _viewport.size; }
- (double)currentTime { return _time; }
- (void)setCurrentTime:(double)t { _time = t; }
- (double)nextFrameTime { return _r->_moving ? _time : INFINITY; }
- (void)updateAtTime:(double)time { _time = time, [_r step:time]; }
- (void)updateProbes:(NSArray<SCNNode *> *)probes atTime:(double)time { [_r updateProbes:probes at:time]; }
- (void)render { [self renderAtTime:CACurrentMediaTime()]; }
- (void)renderAtTime:(double)time { [self updateAtTime:time]; }  // there is no context to draw into
- (UIImage *)snapshotAtTime:(double)time withSize:(CGSize)size antialiasingMode:(SCNAntialiasingMode)mode {
  [self updateAtTime:time];
  _viewport = (CGRect){CGPointZero, size};
  CGImageRef i = [_r picture:size scale:1 samples:ApxSCNSamples(mode) at:time];
  UIImage *image = i ? [UIImage imageWithCGImage:i] : nil;
  CGImageRelease(i);
  return image;
}
- (void)renderAtTime:(double)time viewport:(CGRect)viewport commandBuffer:(id<MTLCommandBuffer>)buffer passDescriptor:(MTLRenderPassDescriptor *)pass {
  [self updateAtTime:time];
  [self renderWithViewport:viewport commandBuffer:buffer passDescriptor:pass];
}
// The picture is made here and copied into the texture when the commands run. UNDOCUMENTED: a texture that is loaded instead of cleared keeps what the scene leaves free only if the scene covers nothing of it.
- (void)renderWithViewport:(CGRect)viewport commandBuffer:(id<MTLCommandBuffer>)buffer passDescriptor:(MTLRenderPassDescriptor *)pass {
  id<MTLTexture> into = pass.colorAttachments[0].texture, to = pass.colorAttachments[0].resolveTexture ?: into;
  if (to.sampleCount > 1) return apx_gap("SceneKit: a renderer draws into a texture of many samples only if another one resolves it");
  int w = viewport.size.width, h = viewport.size.height, x = viewport.origin.x, y = viewport.origin.y;
  if (!to || !buffer || w < 1 || h < 1 || x < 0 || y < 0 || (NSUInteger)(x + w) > to.width || (NSUInteger)(y + h) > to.height) return;
  BOOL bgra = to.pixelFormat == MTLPixelFormatBGRA8Unorm || to.pixelFormat == MTLPixelFormatBGRA8Unorm_sRGB;
  if (!bgra && to.pixelFormat != MTLPixelFormatRGBA8Unorm && to.pixelFormat != MTLPixelFormatRGBA8Unorm_sRGB) return apx_gap("SceneKit: a renderer draws only into Metal textures of four bytes for each pixel");
  _viewport = viewport, _pass = pass;
  size_t row = (size_t)w * 4;
  id<MTLBuffer> pixels = [buffer.device newBufferWithLength:row * h options:MTLResourceStorageModeShared];
  uint8_t *p = pixels.contents;
  MTLClearColor clear = pass.colorAttachments[0].clearColor;
  UIColor *before = _r->_background;
  if (pass.colorAttachments[0].loadAction == MTLLoadActionClear) _r->_background = [UIColor colorWithRed:clear.red green:clear.green blue:clear.blue alpha:clear.alpha];
  BOOL drawn = p && [_r draw:viewport.size scale:1 samples:(int)MAX(1, MIN(16, into.sampleCount)) into:p row:row at:_time];
  _r->_background = before;
  if (drawn) {
    if (!bgra) for (size_t i = 0; i < row * h; i += 4) { uint8_t b = p[i]; p[i] = p[i + 2], p[i + 2] = b; }
    id<MTLBlitCommandEncoder> e = [buffer blitCommandEncoder];
    [e copyFromBuffer:pixels sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row * h sourceSize:MTLSizeMake(w, h, 1) toTexture:to destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(x, y, 0)];
    [e endEncoding];
  }
  _pass = nil;
}
@end
