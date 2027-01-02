// The layer that Metal draws into. A drawable is one of up to three textures. When it is presented, and what writes to it is done, its pixels
// become the layer's contents at the next 60th of a second, and the drawable can be had again.
#import "Metal_Private.h"
#import "QuartzCore_Private.h"
#include <math.h>
#include <string.h>

@class ApxMetalDrawable;
@interface CAMetalLayer ()
- (void)_apxShow:(ApxMetalDrawable *)d at:(CFTimeInterval)time;
- (void)_apxGiveBack:(ApxTexture *)t;
@end
@interface ApxMetalDrawable : NSObject <CAMetalDrawable, ApxDrawable> {
 @package
  CAMetalLayer *_layer;
  ApxTexture *_texture;
  NSUInteger _number;
  NSMutableArray<MTLDrawablePresentedHandler> *_handlers;
  int _writers;
  BOOL _wanted, _sent;
  CFTimeInterval _time, _shown;
}
@end
@implementation ApxMetalDrawable
- (void)dealloc { [_layer _apxGiveBack:_texture]; }
- (id<MTLTexture>)texture { return _texture; }
- (CAMetalLayer *)layer { return _layer; }
- (NSUInteger)drawableID { return _number; }
- (CFTimeInterval)presentedTime { return _shown; }
- (void)addPresentedHandler:(MTLDrawablePresentedHandler)h { @synchronized (self) { if (!_handlers) _handlers = [NSMutableArray new]; [_handlers addObject:[h copy]]; } }
- (void)present { [self presentAtTime:0]; }
- (void)presentAfterMinimumDuration:(CFTimeInterval)duration { [self presentAtTime:-duration]; }  // less than nothing: after the picture before it
- (void)presentAtTime:(CFTimeInterval)time {
  @synchronized (self) { if (_wanted) return; _wanted = YES, _time = time; }
  [self _apxMaybe];
}
- (void)_apxWillBeWritten { @synchronized (self) { _writers++; } }
- (void)_apxWritten { @synchronized (self) { _writers--; } [self _apxMaybe]; }
- (void)_apxMaybe {
  @synchronized (self) { if (!_wanted || _writers || _sent) return; _sent = YES; }
  [_layer _apxShow:self at:_time];
}
@end

// The bytes of a texture as Cairo has them: BGRA, premultiplied. The screen has no more than white: what is brighter is cut there. `linear`:
// the numbers are light, by the layer's colour space or since the format undid sRGB's curve when they were read.
static cairo_surface_t *picture(const GxTexture *t, bool opaque, bool linear) {
  cairo_surface_t *s = cairo_image_surface_create(opaque ? CAIRO_FORMAT_RGB24 : CAIRO_FORMAT_ARGB32, (int)t->width, (int)t->height);
  if (cairo_surface_status(s)) { cairo_surface_destroy(s); return NULL; }
  uint8_t *to = cairo_image_surface_get_data(s);
  size_t row = (size_t)cairo_image_surface_get_stride(s);
  int number = t->format->number;
  linear |= t->format->srgb;
  for (uint32_t y = 0; y < t->height; y++, to += row) {
    const uint8_t *from = t->level[0].data + y * t->level[0].row;
    if (number == MTLPixelFormatBGRA8Unorm || number == MTLPixelFormatBGRA8Unorm_sRGB) { memcpy(to, from, (size_t)t->width * 4); continue; }
    for (uint32_t x = 0; x < t->width; x++) {
      GxColor c;
      apxg_load(t->format, from + x * t->format->bytes, &c);
      for (int k = 0; k < 4; k++) { float v = c.f[k < 3 ? 2 - k : 3]; if (linear && k < 3) v = apxg_to_srgb(v); to[x * 4 + (uint32_t)k] = (uint8_t)((v > 0 ? v < 1 ? v : 1 : 0) * 255 + 0.5f); }
    }
  }
  cairo_surface_mark_dirty(s);
  return s;
}

static bool is_linear(CGColorSpaceRef space) {
  NSString *name = space ? CFBridgingRelease(CGColorSpaceCopyName(space)) : nil;
  return [name isEqual:(__bridge NSString *)kCGColorSpaceExtendedLinearSRGB] || [name isEqual:(__bridge NSString *)kCGColorSpaceLinearSRGB];
}

#define FRAME (1 / 60.0)
@implementation CAMetalLayer {
  id<MTLDevice> _device;
  MTLPixelFormat _format;
  BOOL _only, _sized, _waiting;
  CGSize _size;
  NSCondition *_change;
  NSMutableArray<ApxTexture *> *_free;
  NSUInteger _most, _made, _number;
  CFTimeInterval _last;
  dispatch_queue_t _screen;
  CGColorSpaceRef _space;
  id _next;  // what the main thread is to show
}
@synthesize presentsWithTransaction = _withTransaction, allowsNextDrawableTimeout = _impatient, wantsExtendedDynamicRangeContent = _bright, developerHUDProperties = _hud, EDRMetadata = _light;
- (void)_apxSetUp {
  _format = MTLPixelFormatBGRA8Unorm;
  _only = _impatient = YES;
  _most = 3;
  _change = [NSCondition new];
  _free = [NSMutableArray new];
  _screen = dispatch_queue_create("CAMetalLayer", DISPATCH_QUEUE_SERIAL);
}
- (instancetype)init {
  if ((self = [super init])) { [self _apxSetUp]; self.opaque = YES; }  // GUESS: opaque from the start, as apps set it to NO to see through
  return self;
}
- (instancetype)initWithLayer:(id)other { if ((self = [super initWithLayer:other])) [self _apxSetUp]; return self; }
- (instancetype)initWithCoder:(NSCoder *)coder { if ((self = [super initWithCoder:coder])) [self _apxSetUp]; return self; }
- (void)dealloc { if (_space) CGColorSpaceRelease(_space); }
- (CGColorSpaceRef)colorspace { return _space; }
- (void)setColorspace:(CGColorSpaceRef)s { if (s) CGColorSpaceRetain(s); if (_space) CGColorSpaceRelease(_space); _space = s; }
- (id<MTLDevice>)preferredDevice { return MTLCreateSystemDefaultDevice(); }
- (id<MTLDevice>)device { return _device; }
- (void)_apxRenew:(void (^)(void))change {  // textures of another shape are not given out any more
  [_change lock];
  change();
  _made -= _free.count;
  [_free removeAllObjects];
  [_change unlock];
}
- (void)setDevice:(id<MTLDevice>)d { [self _apxRenew:^{ self->_device = d; }]; }
- (MTLPixelFormat)pixelFormat { return _format; }
- (void)setPixelFormat:(MTLPixelFormat)f {
  switch (f) {
    case MTLPixelFormatBGRA8Unorm: case MTLPixelFormatBGRA8Unorm_sRGB: case MTLPixelFormatRGBA16Float: case MTLPixelFormatRGB10A2Unorm: case MTLPixelFormatBGR10A2Unorm: case MTLPixelFormatBGRA10_XR:
    case MTLPixelFormatBGRA10_XR_sRGB: case MTLPixelFormatBGR10_XR: case MTLPixelFormatBGR10_XR_sRGB:
      break;
    default: [NSException raise:@"CAMetalLayerInvalid" format:@"invalid pixel format %lu", f];
  }
  if (f != _format) [self _apxRenew:^{ self->_format = f; }];
}
- (BOOL)framebufferOnly { return _only; }
- (void)setFramebufferOnly:(BOOL)only { if (only != _only) [self _apxRenew:^{ self->_only = only; }]; }
- (CGSize)drawableSize {
  if (_sized) return _size;
  CGSize s = self.bounds.size;
  return CGSizeMake(round(s.width * self.contentsScale), round(s.height * self.contentsScale));
}
- (void)setDrawableSize:(CGSize)s { if (!_sized || !CGSizeEqualToSize(s, _size)) [self _apxRenew:^{ self->_size = s; self->_sized = YES; }]; }
- (NSUInteger)maximumDrawableCount { return _most; }
- (void)setMaximumDrawableCount:(NSUInteger)n {
  if (n < 2 || n > 3) [NSException raise:@"CAMetalLayerInvalid" format:@"maximumDrawableCount must be 2 or 3, not %lu", n];
  [self _apxRenew:^{ self->_most = n; }];
}
- (id<CAMetalDrawable>)nextDrawable {
  CGSize size = self.drawableSize;
  if (!_device || size.width < 1 || size.height < 1) {
    apx_log([NSString stringWithFormat:@"CAMetalLayer: no drawable without %s", _device ? "a size" : "a device"].UTF8String);
    return nil;
  }
  ApxTexture *t = nil;
  [_change lock];
  double end = apx_now() + 1;
  for (;;) {
    // Without a size of its own the layer's follows its bounds and scale, which nobody tells: textures of the old one go here.
    for (NSUInteger k = _free.count; k--;) if (_free[k]->_gx.width != (uint32_t)size.width || _free[k]->_gx.height != (uint32_t)size.height) { [_free removeObjectAtIndex:k]; _made--; }
    if (_free.count || _made < _most) break;
    if (!_impatient) [_change wait];
    else if (![_change waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:end - apx_now()]]) { [_change unlock]; return nil; }
  }
  if (_free.count) { t = _free[0]; [_free removeObjectAtIndex:0]; }
  else _made++;
  MTLPixelFormat format = _format;
  NSUInteger number = _number++;
  [_change unlock];
  if (!t) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:(NSUInteger)size.width height:(NSUInteger)size.height mipmapped:NO];
    d.usage = _only ? MTLTextureUsageRenderTarget : MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    t = (ApxTexture *)[_device newTextureWithDescriptor:d];
    t->_framebufferOnly = _only;
  }
  ApxMetalDrawable *d = [ApxMetalDrawable new];
  d->_layer = self, d->_texture = t, d->_number = number;
  t->_drawable = d;
  return d;
}
- (BOOL)_apxHasDrawable {  // whether nextDrawable has one at once
  [_change lock];
  BOOL has = _free.count || _made < _most;
  [_change unlock];
  return has;
}
- (void)_apxGiveBack:(ApxTexture *)t {
  if (!t) return;
  t->_drawable = nil;
  CGSize size = self.drawableSize;
  [_change lock];
  if (t->_gx.width == (uint32_t)size.width && t->_gx.height == (uint32_t)size.height && t.pixelFormat == _format && t->_framebufferOnly == _only && _made <= _most) [_free addObject:t];
  else _made--;
  [_change signal];
  [_change unlock];
}
- (void)_apxShow:(ApxMetalDrawable *)d at:(CFTimeInterval)time {
  cairo_surface_t *s = picture(&d->_texture->_gx, self.opaque, is_linear(_space));
  CGImageRef image = s ? ApxCGImageCreateWithSurface(s) : NULL;
  if (s) cairo_surface_destroy(s);
  id content = CFBridgingRelease(image);
  CFTimeInterval now = CACurrentMediaTime();
  [_change lock];
  CFTimeInterval at = MAX(MAX(now, time), _last + MAX(FRAME, -time));
  _last = at;
  [_change unlock];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((at - now) * 1e9)), _screen, ^{
    @synchronized (self->_change) {
      self->_next = content;
      if (!self->_waiting) {
        self->_waiting = YES;
        dispatch_async(dispatch_get_main_queue(), ^{ [self _apxShowNext]; });
      }
    }
    d->_shown = CACurrentMediaTime();
    NSArray *handlers;
    @synchronized (d) { handlers = d->_handlers; d->_handlers = nil; }
    for (MTLDrawablePresentedHandler h in handlers) h(d);
  });
}
- (void)_apxShowNext {
  id content;
  @synchronized (_change) { content = _next; _next = nil; _waiting = NO; }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.contents = content;
  [CATransaction commit];
}
@end
