// MTKView and MTKTextureLoader. The view draws when its display link says so, when it needs display, or when the app calls draw.
#import <ImageIO/ImageIO.h>
#import <MetalKit/MetalKit.h>
#import <objc/runtime.h>
#include <string.h>
#import "Metal_Private.h"

@interface MTKView ()
- (void)_apxTick;
@end
// A display link holds its target: this one lets the view go.
@interface ApxViewTicker : NSObject { @package __weak MTKView *_view; }
@end
@implementation ApxViewTicker
- (void)tick:(CADisplayLink *)link { MTKView *v = _view; if (v) [v _apxTick]; else [link invalidate]; }
@end

@implementation MTKView {
  CADisplayLink *_link;
  id<CAMetalDrawable> _drawable;
  id<MTLTexture> _depth, _samples;
  MTLRenderPassDescriptor *_pass;
  CGSize _told, _size;
}
@synthesize delegate = _delegate, depthStencilAttachmentTextureUsage = _depthUsage, multisampleColorAttachmentTextureUsage = _samplesUsage, depthStencilPixelFormat = _depthFormat, depthStencilStorageMode = _depthStorage,
            sampleCount = _sampleCount, clearColor = _clearColor, clearDepth = _clearDepth, clearStencil = _clearStencil, preferredFramesPerSecond = _rate, enableSetNeedsDisplay = _onDemand,
            autoResizeDrawable = _resizes, paused = _paused;
+ (Class)layerClass { return CAMetalLayer.class; }
- (CAMetalLayer *)_apxLayer { return (CAMetalLayer *)self.layer; }
- (void)_apxSetUp:(id<MTLDevice>)device {
  _depthUsage = _samplesUsage = MTLTextureUsageRenderTarget;
  _depthFormat = MTLPixelFormatInvalid;
  _depthStorage = MTLStorageModePrivate;
  _sampleCount = 1;
  _clearColor = MTLClearColorMake(0, 0, 0, 1);
  _clearDepth = 1;
  _rate = 60;
  _resizes = YES;
  _told = CGSizeMake(-1, -1);
  self._apxLayer.device = device;
}
- (instancetype)initWithFrame:(CGRect)frame device:(id<MTLDevice>)device { if ((self = [super initWithFrame:frame])) [self _apxSetUp:device]; return self; }
- (instancetype)initWithFrame:(CGRect)frame { return [self initWithFrame:frame device:nil]; }
- (instancetype)initWithCoder:(NSCoder *)coder { if ((self = [super initWithCoder:coder])) [self _apxSetUp:nil]; return self; }
- (void)dealloc { [_link invalidate]; }
- (id<MTLDevice>)device { return self._apxLayer.device; }
- (void)setDevice:(id<MTLDevice>)device { self._apxLayer.device = device; [self releaseDrawables]; [self setNeedsDisplay]; }
- (id<MTLDevice>)preferredDevice { return self._apxLayer.preferredDevice; }
- (BOOL)framebufferOnly { return self._apxLayer.framebufferOnly; }
- (void)setFramebufferOnly:(BOOL)only { self._apxLayer.framebufferOnly = only; }
- (BOOL)presentsWithTransaction { return self._apxLayer.presentsWithTransaction; }
- (void)setPresentsWithTransaction:(BOOL)with { self._apxLayer.presentsWithTransaction = with; }
- (MTLPixelFormat)colorPixelFormat { return self._apxLayer.pixelFormat; }
- (void)setColorPixelFormat:(MTLPixelFormat)f { self._apxLayer.pixelFormat = f; [self releaseDrawables]; }
- (void)setDepthStencilPixelFormat:(MTLPixelFormat)f { _depthFormat = f; [self releaseDrawables]; }
- (void)setDepthStencilStorageMode:(MTLStorageMode)m { _depthStorage = m; [self releaseDrawables]; }
- (void)setDepthStencilAttachmentTextureUsage:(MTLTextureUsage)u { _depthUsage = u; [self releaseDrawables]; }
- (void)setMultisampleColorAttachmentTextureUsage:(MTLTextureUsage)u { _samplesUsage = u; [self releaseDrawables]; }
- (void)setSampleCount:(NSUInteger)n { _sampleCount = n; [self releaseDrawables]; }

// ---- Its size ----
- (CGFloat)_apxScale { return self.window ? self.window.screen.scale : self.contentScaleFactor; }
- (CGSize)preferredDrawableSize { CGFloat s = [self _apxScale]; return CGSizeMake(round(self.bounds.size.width * s), round(self.bounds.size.height * s)); }
- (CGSize)drawableSize { return self._apxLayer.drawableSize; }
- (void)setDrawableSize:(CGSize)size {
  self._apxLayer.drawableSize = size;
  if (CGSizeEqualToSize(size, _told)) return;
  _told = size;
  [self releaseDrawables];
  [_delegate mtkView:self drawableSizeWillChange:size];
}
- (void)setAutoResizeDrawable:(BOOL)on { _resizes = on; if (on) [self setNeedsLayout]; }
- (void)layoutSubviews {
  [super layoutSubviews];
  if (_resizes) self.drawableSize = self.preferredDrawableSize;
}
- (void)setDelegate:(id<MTKViewDelegate>)delegate { _delegate = delegate; }

// ---- When it draws ----
- (void)_apxLink {
  BOOL wanted = self.window && !_paused && !_onDemand && _rate > 0;
  if (wanted && !_link) {
    ApxViewTicker *t = [ApxViewTicker new];
    t->_view = self;
    _link = [CADisplayLink displayLinkWithTarget:t selector:@selector(tick:)];
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  }
  _link.preferredFramesPerSecond = _rate;
  _link.paused = !wanted;
}
- (void)didMoveToWindow { [super didMoveToWindow]; if (self.window) [self setNeedsLayout]; [self _apxLink]; }
- (void)setPaused:(BOOL)paused { _paused = paused; [self _apxLink]; }
- (void)setEnableSetNeedsDisplay:(BOOL)on { _onDemand = on; [self _apxLink]; if (on) [self setNeedsDisplay]; }
- (void)setPreferredFramesPerSecond:(NSInteger)n { _rate = n; [self _apxLink]; }
- (void)_apxTick { if (UIApplication.sharedApplication.applicationState != UIApplicationStateBackground) [self draw]; }
- (void)displayLayer:(CALayer *)layer { if (_onDemand) [self draw]; }
- (void)draw {
  @autoreleasepool {
    // A subclass draws in drawRect:, everybody else in the delegate.
    if (class_getMethodImplementation(object_getClass(self), @selector(drawRect:)) != class_getMethodImplementation(MTKView.class, @selector(drawRect:))) [self drawRect:self.bounds];
    else [_delegate drawInMTKView:self];
    _drawable = nil;
    _pass = nil;
  }
}

// ---- What it draws into ----
- (void)releaseDrawables { _depth = _samples = nil; _drawable = nil; _pass = nil; }
- (id<CAMetalDrawable>)currentDrawable {
  if (!_drawable && self.device) _drawable = [self._apxLayer nextDrawable];
  return _drawable;
}
- (id<MTLTexture>)_apxTexture:(MTLPixelFormat)format usage:(MTLTextureUsage)usage storage:(MTLStorageMode)storage {
  CGSize s = self.drawableSize;
  if (!self.device || !format || s.width < 1 || s.height < 1) return nil;
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:(NSUInteger)s.width height:(NSUInteger)s.height mipmapped:NO];
  if (_sampleCount > 1) d.textureType = MTLTextureType2DMultisample, d.sampleCount = _sampleCount;
  d.usage = usage;
  d.storageMode = storage;
  return [self.device newTextureWithDescriptor:d];
}
- (id<MTLTexture>)depthStencilTexture { return _depth ?: (_depth = [self _apxTexture:_depthFormat usage:_depthUsage storage:_depthStorage]); }
- (id<MTLTexture>)multisampleColorTexture { return _samples ?: _sampleCount < 2 ? _samples : (_samples = [self _apxTexture:self.colorPixelFormat usage:_samplesUsage storage:MTLStorageModePrivate]); }
- (MTLRenderPassDescriptor *)currentRenderPassDescriptor {
  id<MTLTexture> picture = self.currentDrawable.texture, depth = self.depthStencilTexture;
  if (!picture) return nil;
  if (!_pass) _pass = [MTLRenderPassDescriptor renderPassDescriptor];
  MTLRenderPassColorAttachmentDescriptor *c = _pass.colorAttachments[0];
  c.loadAction = MTLLoadActionClear;
  c.clearColor = _clearColor;
  if (_sampleCount > 1) c.texture = self.multisampleColorTexture, c.resolveTexture = picture, c.storeAction = MTLStoreActionMultisampleResolve;
  else c.texture = picture, c.storeAction = MTLStoreActionStore;
  const GxFormat *f = apxg_format((int)_depthFormat);
  if (depth && f->depth) {
    MTLRenderPassDepthAttachmentDescriptor *d = _pass.depthAttachment;
    d.texture = depth, d.loadAction = MTLLoadActionClear, d.storeAction = MTLStoreActionDontCare, d.clearDepth = _clearDepth;
  }
  if (depth && f->stencil) {
    MTLRenderPassStencilAttachmentDescriptor *d = _pass.stencilAttachment;
    d.texture = depth, d.loadAction = MTLLoadActionClear, d.storeAction = MTLStoreActionDontCare, d.clearStencil = _clearStencil;
  }
  return _pass;
}
@end

// ---- Textures from pictures ----
// GUESS: the texts of these; an app gets them from here only.
MTKTextureLoaderError const MTKTextureLoaderErrorDomain = @"MTKTextureLoaderErrorDomain", MTKTextureLoaderErrorKey = @"MTKTextureLoaderErrorKey";
MTKTextureLoaderOption const MTKTextureLoaderOptionAllocateMipmaps = @"MTKTextureLoaderOptionAllocateMipmaps", MTKTextureLoaderOptionGenerateMipmaps = @"MTKTextureLoaderOptionGenerateMipmaps",
    MTKTextureLoaderOptionSRGB = @"MTKTextureLoaderOptionSRGB", MTKTextureLoaderOptionTextureUsage = @"MTKTextureLoaderOptionTextureUsage",
    MTKTextureLoaderOptionTextureCPUCacheMode = @"MTKTextureLoaderOptionTextureCPUCacheMode", MTKTextureLoaderOptionTextureStorageMode = @"MTKTextureLoaderOptionTextureStorageMode",
    MTKTextureLoaderOptionCubeLayout = @"MTKTextureLoaderOptionCubeLayout", MTKTextureLoaderOptionOrigin = @"MTKTextureLoaderOptionOrigin", MTKTextureLoaderOptionLoadAsArray = @"MTKTextureLoaderOptionLoadAsArray";
MTKTextureLoaderCubeLayout const MTKTextureLoaderCubeLayoutVertical = @"MTKTextureLoaderCubeLayoutVertical";
MTKTextureLoaderOrigin const MTKTextureLoaderOriginTopLeft = @"MTKTextureLoaderOriginTopLeft", MTKTextureLoaderOriginBottomLeft = @"MTKTextureLoaderOriginBottomLeft",
    MTKTextureLoaderOriginFlippedVertically = @"MTKTextureLoaderOriginFlippedVertically";

static id fail(NSError **error, NSString *text) {
  if (error) *error = [NSError errorWithDomain:MTKTextureLoaderErrorDomain code:0 userInfo:@{NSLocalizedDescriptionKey: text, MTKTextureLoaderErrorKey: text}];
  return nil;
}
@implementation MTKTextureLoader {
  id<MTLDevice> _device;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device { if ((self = [super init])) _device = device; return self; }
- (id<MTLDevice>)device { return _device; }
// The texels are asked for once the options are known to make a texture.
- (id<MTLTexture>)_apxTexture:(NSData *(^)(void))texels format:(MTLPixelFormat)format texel:(size_t)unit width:(size_t)w height:(size_t)h cube:(BOOL)cube options:(NSDictionary<MTKTextureLoaderOption, id> *)o error:(NSError **)error {
  if (!_device) return fail(error, @"There is no device.");
  BOOL levels = [o[MTKTextureLoaderOptionGenerateMipmaps] boolValue];
  if (cube && h != w * 6) return fail(error, @"The image is not six squares one above the other.");
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:cube ? w : h mipmapped:levels || [o[MTKTextureLoaderOptionAllocateMipmaps] boolValue]];
  if (cube) d.textureType = MTLTextureTypeCube;
  if (o[MTKTextureLoaderOptionTextureUsage]) d.usage = [o[MTKTextureLoaderOptionTextureUsage] unsignedIntegerValue];
  if (o[MTKTextureLoaderOptionTextureCPUCacheMode]) d.cpuCacheMode = [o[MTKTextureLoaderOptionTextureCPUCacheMode] unsignedIntegerValue];
  if (o[MTKTextureLoaderOptionTextureStorageMode]) d.storageMode = [o[MTKTextureLoaderOptionTextureStorageMode] unsignedIntegerValue];
  NSString *fault = ApxTextureFault(d);  // a picture from outside must not end the app, as a wrong descriptor does
  if (fault) return fail(error, fault);
  NSData *bytes = texels();
  if (bytes.length < w * h * unit) return fail(error, @"The image cannot be drawn.");
  id<MTLTexture> t = [_device newTextureWithDescriptor:d];
  for (NSUInteger k = 0; k < (cube ? 6 : 1); k++)
    [t replaceRegion:MTLRegionMake2D(0, 0, w, d.height) mipmapLevel:0 slice:k withBytes:(const uint8_t *)bytes.bytes + k * w * w * unit bytesPerRow:w * unit bytesPerImage:0];
  if (levels && t.mipmapLevelCount > 1) {
    id<MTLCommandBuffer> b = [[_device newCommandQueue] commandBuffer];
    id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
    [e generateMipmapsForTexture:t];
    [e endEncoding];
    [b commit];
    [b waitUntilCompleted];
  }
  return t;
}
- (id<MTLTexture>)newTextureWithCGImage:(CGImageRef)image options:(NSDictionary<MTKTextureLoaderOption, id> *)o error:(NSError **)error {
  size_t w = image ? CGImageGetWidth(image) : 0, h = image ? CGImageGetHeight(image) : 0;
  if (!w || !h) return fail(error, @"There is no image.");
  NSNumber *srgb = o[MTKTextureLoaderOptionSRGB];
  return [self _apxTexture:^NSData * {
    NSMutableData *bytes = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(bytes.mutableBytes, w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!c) return nil;
    NSString *origin = o[MTKTextureLoaderOptionOrigin];
    if (origin && ![origin isEqualToString:MTKTextureLoaderOriginTopLeft]) { CGContextTranslateCTM(c, 0, h); CGContextScaleCTM(c, 1, -1); }  // a CGImage begins at its top
    CGContextSetBlendMode(c, kCGBlendModeCopy);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
    CGContextRelease(c);
    return bytes;
  } format:!srgb || srgb.boolValue ? MTLPixelFormatRGBA8Unorm_sRGB : MTLPixelFormatRGBA8Unorm texel:4 width:w height:h cube:o[MTKTextureLoaderOptionCubeLayout] != nil options:o error:error];
}
// The texels keep their encoding; three channels become four. UNDOCUMENTED: bytes are sRGB only when the option says so, as many of these textures are no colors.
- (id<MTLTexture>)newTextureWithMDLTexture:(MDLTexture *)texture options:(NSDictionary<MTKTextureLoaderOption, id> *)o error:(NSError **)error {
  NSData *first = [texture texelDataWithTopLeftOrigin];
  size_t w = MAX(0, texture.dimensions.x), h = MAX(0, texture.dimensions.y), n = texture.channelCount;
  if (!first || !w || !h || n < 1 || n > 4) return fail(error, @"There is no image.");
  MDLTextureChannelEncoding e = texture.channelEncoding;
  size_t each = e == MDLTextureChannelEncodingUInt8 ? 1 : e == MDLTextureChannelEncodingUInt16 || e == MDLTextureChannelEncodingFloat16 ? 2 : e == MDLTextureChannelEncodingFloat32 ? 4 : 0, stride = texture.rowStride ?: w * n * each, to = n == 3 ? 4 : n;
  if (!each) return fail(error, @"The texture has channels that Metal does not have.");
  static const MTLPixelFormat bytes[] = {MTLPixelFormatR8Unorm, MTLPixelFormatRG8Unorm, MTLPixelFormatInvalid, MTLPixelFormatRGBA8Unorm}, shorts[] = {MTLPixelFormatR16Unorm, MTLPixelFormatRG16Unorm, MTLPixelFormatInvalid, MTLPixelFormatRGBA16Unorm},
      halves[] = {MTLPixelFormatR16Float, MTLPixelFormatRG16Float, MTLPixelFormatInvalid, MTLPixelFormatRGBA16Float}, floats[] = {MTLPixelFormatR32Float, MTLPixelFormatRG32Float, MTLPixelFormatInvalid, MTLPixelFormatRGBA32Float};
  MTLPixelFormat format = (each == 1 ? bytes : each == 4 ? floats : e == MDLTextureChannelEncodingUInt16 ? shorts : halves)[to - 1];
  if (format == MTLPixelFormatRGBA8Unorm && [o[MTKTextureLoaderOptionSRGB] boolValue]) format = MTLPixelFormatRGBA8Unorm_sRGB;
  NSString *origin = o[MTKTextureLoaderOptionOrigin];
  BOOL turned = origin && ![origin isEqualToString:MTKTextureLoaderOriginTopLeft];
  id<MTLTexture> t = [self _apxTexture:^NSData * {
    NSMutableData *all = [NSMutableData dataWithLength:w * h * to * each];
    static const float one = 1;
    __fp16 half = 1;
    const void *full = e == MDLTextureChannelEncodingFloat32 ? (const void *)&one : e == MDLTextureChannelEncodingFloat16 ? (const void *)&half : (const void *)"\xff\xff";
    for (size_t y = 0; y < h; y++) {
      const char *from = (const char *)first.bytes + (turned ? h - 1 - y : y) * stride;
      char *row = (char *)all.mutableBytes + y * w * to * each;
      if ((turned ? h - 1 - y : y) * stride + w * n * each > first.length) return nil;
      if (to == n) memcpy(row, from, w * n * each);
      else for (size_t x = 0; x < w; x++) memcpy(row + x * 4 * each, from + x * 3 * each, 3 * each), memcpy(row + (x * 4 + 3) * each, full, each);
    }
    return all;
  } format:format texel:to * each width:w height:h cube:texture.isCube && h == w * 6 options:o error:error];
  t.label = texture.name;
  return t;
}
- (id<MTLTexture>)newTextureWithData:(NSData *)data options:(NSDictionary<MTKTextureLoaderOption, id> *)o error:(NSError **)error {
  static const struct { const char *head; size_t n; const char *what; } others[] = {{"\xABKTX", 4, "KTX"}, {"PVR\3", 4, "PVR"}, {"\x13\xAB\xA1\x5C", 4, "ASTC"}, {"DDS ", 4, "DDS"}};
  for (size_t k = 0; k < 4 && data.length > 4; k++) if (!memcmp(data.bytes, others[k].head, others[k].n)) {
    apx_gap([NSString stringWithFormat:@"MTKTextureLoader: %s files", others[k].what].UTF8String);
    return fail(error, @"This kind of file is not supported.");
  }
  CGImageSourceRef s = data.length ? CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL) : NULL;
  CGImageRef image = s ? CGImageSourceCreateImageAtIndex(s, 0, NULL) : NULL;
  if (s) CFRelease(s);
  if (!image) return fail(error, @"The data is no image.");
  id<MTLTexture> t = [self newTextureWithCGImage:image options:o error:error];
  CGImageRelease(image);
  return t;
}
- (id<MTLTexture>)newTextureWithContentsOfURL:(NSURL *)url options:(NSDictionary<MTKTextureLoaderOption, id> *)o error:(NSError **)error {
  NSError *why = nil;
  NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&why];
  if (!data) return fail(error, why.localizedDescription ?: @"The file cannot be read.");
  id<MTLTexture> t = [self newTextureWithData:data options:o error:error];
  t.label = url.lastPathComponent;
  return t;
}
- (id<MTLTexture>)newTextureWithName:(NSString *)name scaleFactor:(CGFloat)scale bundle:(NSBundle *)bundle options:(NSDictionary<MTKTextureLoaderOption, id> *)o error:(NSError **)error {
  UIImage *image = [UIImage imageNamed:name inBundle:bundle compatibleWithTraitCollection:[UITraitCollection traitCollectionWithDisplayScale:scale]];
  if (!image.CGImage) return fail(error, [NSString stringWithFormat:@"There is no image named %@.", name]);  // a texture set of the catalog is not found either
  id<MTLTexture> t = [self newTextureWithCGImage:image.CGImage options:o error:error];
  t.label = name;
  return t;
}
- (NSArray<id<MTLTexture>> *)newTexturesWithContentsOfURLs:(NSArray<NSURL *> *)urls options:(NSDictionary<MTKTextureLoaderOption, id> *)o error:(NSError **)error {
  NSMutableArray *all = [NSMutableArray new];
  for (NSURL *u in urls) [all addObject:[self newTextureWithContentsOfURL:u options:o error:error] ?: (id)NSNull.null];
  return all;
}
#define LATER(done, call) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ NSError *error = nil; id result = call; done(result, error); })
- (void)newTextureWithContentsOfURL:(NSURL *)url options:(NSDictionary<MTKTextureLoaderOption, id> *)o completionHandler:(MTKTextureLoaderCallback)done { LATER(done, [self newTextureWithContentsOfURL:url options:o error:&error]); }
- (void)newTextureWithMDLTexture:(MDLTexture *)texture options:(NSDictionary<MTKTextureLoaderOption, id> *)o completionHandler:(MTKTextureLoaderCallback)done { LATER(done, [self newTextureWithMDLTexture:texture options:o error:&error]); }
- (void)newTextureWithData:(NSData *)data options:(NSDictionary<MTKTextureLoaderOption, id> *)o completionHandler:(MTKTextureLoaderCallback)done { LATER(done, [self newTextureWithData:data options:o error:&error]); }
- (void)newTextureWithCGImage:(CGImageRef)image options:(NSDictionary<MTKTextureLoaderOption, id> *)o completionHandler:(MTKTextureLoaderCallback)done {
  id kept = (__bridge id)image;
  LATER(done, [self newTextureWithCGImage:(__bridge CGImageRef)kept options:o error:&error]);
}
- (void)newTextureWithName:(NSString *)name scaleFactor:(CGFloat)scale bundle:(NSBundle *)bundle options:(NSDictionary<MTKTextureLoaderOption, id> *)o completionHandler:(MTKTextureLoaderCallback)done {
  LATER(done, [self newTextureWithName:name scaleFactor:scale bundle:bundle options:o error:&error]);
}
- (void)newTexturesWithContentsOfURLs:(NSArray<NSURL *> *)urls options:(NSDictionary<MTKTextureLoaderOption, id> *)o completionHandler:(MTKTextureLoaderArrayCallback)done {
  LATER(done, [self newTexturesWithContentsOfURLs:urls options:o error:&error]);
}
@end
