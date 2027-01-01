// Where pixels go and come from without a CGImage: memory, pixel buffers, surfaces and textures; the app's own processors; accumulators.
#import "CoreImage_Private.h"
#import <IOSurface/IOSurfaceObjC.h>
#import <Metal/Metal.h>
#include <math.h>

static CGColorSpaceRef linear_space(void) {
  static CGColorSpaceRef space;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ space = CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB); });
  return space;
}
static CGColorSpaceRef standard_space(void) {
  static CGColorSpaceRef space;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); });
  return space;
}
// ---- Images of memory ----
@implementation CIImage (ApxMemory)
+ (CIImage *)imageWithBitmapData:(NSData *)data bytesPerRow:(size_t)row size:(CGSize)size format:(CIFormat)format colorSpace:(CGColorSpaceRef)space {
  long w = (long)size.width, h = (long)size.height, step = apx_ci_size(format);
  if (!step || w < 1 || h < 1 || w > 16384 || h > 16384 || row < (size_t)(w * step) || row > 1 << 24 || data.length < row * (size_t)(h - 1) + (size_t)(w * step)) {
    if (!step) apx_gap("CIImage: this pixel format");
    return nil;
  }
  data = [data copy];
  id kept = space ? (__bridge id)space : (__bridge id)linear_space();  // "nil: not color matched"
  return [self _apxWithExtent:CGRectMake(0, 0, w, h) fill:^(F4 *out, Tile t) {
    const uint8_t *from = (const uint8_t *)data.bytes + (size_t)(h - t.y - t.h) * row + t.x * step;
    apx_ci_read(from, (ptrdiff_t)row, format, (__bridge CGColorSpaceRef)kept, out, t.w, t.h);
  }];
}
- (instancetype)initWithBitmapData:(NSData *)data bytesPerRow:(size_t)row size:(CGSize)size format:(CIFormat)format colorSpace:(CGColorSpaceRef)space {
  return (id)[self.class imageWithBitmapData:data bytesPerRow:row size:size format:format colorSpace:space];
}
+ (CIImage *)imageWithIOSurface:(IOSurfaceRef)surface {
  CVPixelBufferRef buffer = NULL;
  if (surface) CVPixelBufferCreateWithIOSurface(NULL, surface, NULL, &buffer);
  CIImage *i = buffer ? [CIImage imageWithCVPixelBuffer:buffer] : nil;
  CVPixelBufferRelease(buffer);
  return i;
}
- (instancetype)initWithIOSurface:(IOSurfaceRef)surface { return (id)[CIImage imageWithIOSurface:surface]; }
static CIFormat format_of(MTLPixelFormat f, BOOL *encoded) {
  *encoded = f == MTLPixelFormatRGBA8Unorm_sRGB || f == MTLPixelFormatBGRA8Unorm_sRGB || f == MTLPixelFormatR8Unorm_sRGB;
  switch (f) {
    case MTLPixelFormatRGBA8Unorm: case MTLPixelFormatRGBA8Unorm_sRGB: return kCIFormatRGBA8;
    case MTLPixelFormatBGRA8Unorm: case MTLPixelFormatBGRA8Unorm_sRGB: return kCIFormatBGRA8;
    case MTLPixelFormatR8Unorm: case MTLPixelFormatR8Unorm_sRGB: return kCIFormatR8;
    case MTLPixelFormatRGBA16Float: return kCIFormatRGBAh;
    case MTLPixelFormatRGBA32Float: return kCIFormatRGBAf;
    case MTLPixelFormatR16Float: return kCIFormatRh;
    case MTLPixelFormatR32Float: return kCIFormatRf;
    default: return 0;
  }
}
// The first row of a texture is at y = 0 of the image, so that a picture that was loaded for Metal is upside down, as is documented.
+ (CIImage *)imageWithMTLTexture:(id<MTLTexture>)texture options:(NSDictionary *)options {
  BOOL encoded;
  CIFormat f = format_of(texture.pixelFormat, &encoded);
  long w = (long)texture.width, h = (long)texture.height, row = w * apx_ci_size(f);
  if (!f || texture.textureType != MTLTextureType2D) {
    if (texture) apx_gap("CIImage: a texture of this kind");
    return nil;
  }
  id space = options[kCIImageColorSpace];
  CGColorSpaceRef own = space && space != NSNull.null ? (__bridge CGColorSpaceRef)space : encoded ? standard_space() : space ? linear_space() : standard_space();
  id kept = (__bridge id)own;
  return [self _apxWithExtent:CGRectMake(0, 0, w, h) fill:^(F4 *out, Tile t) {  // as it is when it is drawn
    NSMutableData *all = [NSMutableData dataWithLength:(NSUInteger)(t.h * row)];
    [texture getBytes:all.mutableBytes bytesPerRow:(NSUInteger)row fromRegion:MTLRegionMake2D(0, (NSUInteger)t.y, (NSUInteger)w, (NSUInteger)t.h) mipmapLevel:0];
    const uint8_t *last = (const uint8_t *)all.bytes + (t.h - 1) * row + t.x * apx_ci_size(f);
    apx_ci_read(last, -row, f, (__bridge CGColorSpaceRef)kept, out, t.w, t.h);
  }];
}
- (instancetype)initWithMTLTexture:(id<MTLTexture>)texture options:(NSDictionary *)options { return (id)[CIImage imageWithMTLTexture:texture options:options]; }
@end

// ---- Destinations ----
@interface CIRenderInfo ()
@property (readwrite) NSTimeInterval kernelExecutionTime;
@property (readwrite) NSInteger pixelsProcessed;
@end
@implementation CIRenderInfo
- (NSInteger)passCount { return 1; }
- (NSTimeInterval)kernelCompileTime { return 0; }
@end
@interface CIRenderTask () {
 @public
  CIRenderInfo *_info;
}
@end
@implementation CIRenderTask  // over when it is given out
- (CIRenderInfo *)waitUntilCompletedAndReturnError:(NSError **)error { return _info; }
@end

@implementation CIRenderDestination {
 @package
  CVPixelBufferRef _buffer;
  id<MTLTexture> _texture;
  id<MTLTexture> (^_provider)(void);
  id<MTLCommandBuffer> _commands;
  uint8_t *_bytes;
  size_t _row;
  CIFormat _format;
}
@synthesize colorSpace = _colorSpace;
- (instancetype)_apxInitWidth:(NSUInteger)w height:(NSUInteger)h __attribute__((objc_method_family(init))) {
  if (!(self = [super init])) return nil;
  _width = w, _height = h, _clamped = YES, _alphaMode = CIRenderDestinationAlphaPremultiplied, _blendsInDestinationColorSpace = NO;
  _colorSpace = CGColorSpaceRetain(standard_space());
  return self;
}
- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)b {
  if ((self = [self _apxInitWidth:CVPixelBufferGetWidth(b) height:CVPixelBufferGetHeight(b)])) _buffer = CVPixelBufferRetain(b);
  return self;
}
- (instancetype)initWithIOSurface:(IOSurface *)s {
  if ((self = [self _apxInitWidth:(NSUInteger)s.width height:(NSUInteger)s.height])) CVPixelBufferCreateWithIOSurface(NULL, (__bridge IOSurfaceRef)s, NULL, &_buffer);
  return self;
}
- (instancetype)initWithMTLTexture:(id<MTLTexture>)t commandBuffer:(id<MTLCommandBuffer>)c {
  if ((self = [self _apxInitWidth:t.width height:t.height])) _texture = t, _commands = c;
  return self;
}
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h pixelFormat:(MTLPixelFormat)f commandBuffer:(id<MTLCommandBuffer>)c mtlTextureProvider:(id<MTLTexture> (^)(void))block {
  if ((self = [self _apxInitWidth:w height:h])) _provider = [block copy], _commands = c;
  return self;
}
- (instancetype)initWithBitmapData:(void *)data width:(NSUInteger)w height:(NSUInteger)h bytesPerRow:(NSUInteger)row format:(CIFormat)f {
  if ((self = [self _apxInitWidth:w height:h])) _bytes = data, _row = row, _format = f;
  return self;
}
- (void)dealloc {
  CVPixelBufferRelease(_buffer);
  CGColorSpaceRelease(_colorSpace);
}
- (CGColorSpaceRef)colorSpace { return _colorSpace; }
- (void)setColorSpace:(CGColorSpaceRef)space {
  CGColorSpaceRetain(space);
  CGColorSpaceRelease(_colorSpace);
  _colorSpace = space;
}
@end

static id refused(NSError **error, NSString *why) {
  if (error) *error = [NSError errorWithDomain:@"CIRenderDestination" code:1 userInfo:@{NSLocalizedDescriptionKey : why}];
  return nil;
}
@implementation CIContext (CIRenderDestination)
- (CIRenderTask *)startTaskToRender:(CIImage *)image toDestination:(CIRenderDestination *)d error:(NSError **)error {
  return [self startTaskToRender:image fromRect:CGRectMake(0, 0, d.width, d.height) toDestination:d atPoint:CGPointZero error:error];
}
- (BOOL)prepareRender:(CIImage *)image fromRect:(CGRect)from toDestination:(CIRenderDestination *)d atPoint:(CGPoint)at error:(NSError **)error { return YES; }
- (CIRenderTask *)startTaskToClear:(CIRenderDestination *)d error:(NSError **)error {
  CIImage *nothing = [CIImage imageWithColor:d.alphaMode == CIRenderDestinationAlphaNone ? CIColor.blackColor : CIColor.clearColor];
  CIBlendKernel *kernel = d.blendKernel;
  d.blendKernel = nil;
  CIRenderTask *t = [self startTaskToRender:nothing toDestination:d error:error];
  d.blendKernel = kernel;
  return t;
}
- (CIRenderTask *)startTaskToRender:(CIImage *)image fromRect:(CGRect)from toDestination:(CIRenderDestination *)d atPoint:(CGPoint)at error:(NSError **)error {
  if (!image || !d) return refused(error, @"There is nothing to render.");
  double start = apx_now();
  long w = (long)d.width, h = (long)d.height;
  // The place of the image that goes to the lower left corner, and the part of the destination that is touched
  CGRect all = CGRectMake(0, 0, w, h), to = CGRectIntersection(CGRectIntegral((CGRect){at, from.size}), all);
  if (CGRectIsInfinite(from)) to = all;
  CIRenderTask *task = [CIRenderTask new];
  task->_info = [CIRenderInfo new];
  if (CGRectIsEmpty(to) || w > 16384 || h > 16384) return task;
  CIImage *moved = [image imageByApplyingTransform:CGAffineTransformMakeTranslation(CGRectIsInfinite(from) ? 0 : at.x - from.origin.x, CGRectIsInfinite(from) ? 0 : at.y - from.origin.y)];

  id<MTLTexture> texture = d->_texture ?: d->_provider ? d->_provider() : nil;
  uint8_t *bytes = d->_bytes;
  size_t row = d->_row;
  CIFormat format = d->_format;
  CGColorSpaceRef space = d.colorSpace;
  NSMutableData *copy;
  BOOL upward = d.flipped;  // the first row in memory is that of y = 0
  if (texture) {
    BOOL encoded;
    if (!(format = format_of(texture.pixelFormat, &encoded))) return refused(error, @"A texture of this pixel format cannot be rendered to.");
    if (texture.width != d.width || texture.height != d.height) return refused(error, @"The texture is of another size.");
    row = (size_t)w * (size_t)apx_ci_size(format);
    copy = [NSMutableData dataWithLength:row * (size_t)h];
    bytes = copy.mutableBytes;
    [texture getBytes:bytes bytesPerRow:row fromRegion:MTLRegionMake2D(0, 0, (NSUInteger)w, (NSUInteger)h) mipmapLevel:0];
    upward = !upward;
  } else if (!d->_buffer && (!bytes || !apx_ci_size(format) || row < (size_t)(w * apx_ci_size(format)))) return refused(error, @"There is no such destination.");

  CGAffineTransform turned = CGAffineTransformMake(1, 0, 0, -1, 0, h);
  if (upward) moved = [moved imageByApplyingTransform:turned], to = CGRectApplyAffineTransform(to, turned);
  if (d.blendKernel) {
    CIImage *under = d->_buffer ? [CIImage imageWithCVPixelBuffer:d->_buffer]
                                : [CIImage imageWithBitmapData:[NSData dataWithBytes:bytes length:row * (size_t)(h - 1) + (size_t)(w * apx_ci_size(format))] bytesPerRow:row
                                                          size:CGSizeMake(w, h) format:format colorSpace:space];
    moved = [moved imageByCroppingToRect:to];
    moved = d.blendsInDestinationColorSpace ? [d.blendKernel applyWithForeground:moved background:under colorSpace:space] : [d.blendKernel applyWithForeground:moved background:under];
  }
  if (d.alphaMode == CIRenderDestinationAlphaNone) moved = [moved imageByCompositingOverImage:[CIImage imageWithColor:CIColor.blackColor]];
  if (d->_buffer) {
    if (d.alphaMode == CIRenderDestinationAlphaUnpremultiplied) apx_gap("CIRenderDestination: colors of a pixel buffer that are not premultiplied");
    [self render:moved toCVPixelBuffer:d->_buffer bounds:to colorSpace:space];
  } else {
    int size = apx_ci_size(format);
    uint8_t *first = bytes + (size_t)(h - (long)CGRectGetMaxY(to)) * row + (long)to.origin.x * size;
    CIImage *(^opaque)(void) = ^{ return apx_ci_map(moved, ^F4(F4 c) { c.w = 1; return c; }); };
    BOOL apart = d.alphaMode == CIRenderDestinationAlphaUnpremultiplied && size == 4 && apx_ci_size(kCIFormatA8);
    [self render:apart ? opaque() : moved toBitmap:first rowBytes:(ptrdiff_t)row bounds:to format:format colorSpace:space];
    long tw = (long)to.size.width, th = (long)to.size.height;
    int place = format == kCIFormatRGBA8 || format == kCIFormatBGRA8 ? 3 : format == kCIFormatARGB8 || format == kCIFormatABGR8 ? 0 : -1;
    if (apart && place >= 0) {  // the colors as if all were opaque, and alpha after them
      NSMutableData *alpha = [NSMutableData dataWithLength:(NSUInteger)(tw * th)];
      [self render:moved toBitmap:alpha.mutableBytes rowBytes:tw bounds:to format:kCIFormatA8 colorSpace:NULL];
      for (long y = 0; y < th; y++)
        for (long x = 0; x < tw; x++) first[(size_t)y * row + x * 4 + place] = ((const uint8_t *)alpha.bytes)[y * tw + x];
    } else if (d.alphaMode == CIRenderDestinationAlphaUnpremultiplied) apx_gap("CIRenderDestination: colors that are not premultiplied, in formats other than 8 bits of RGBA");
  }
  if (texture) [texture replaceRegion:MTLRegionMake2D(0, 0, (NSUInteger)w, (NSUInteger)h) mipmapLevel:0 withBytes:bytes bytesPerRow:row];
  task->_info.kernelExecutionTime = apx_now() - start;
  task->_info.pixelsProcessed = (NSInteger)(to.size.width * to.size.height);
  return task;
}
@end
@implementation CIContext (ApxSurfaces)
+ (CIContext *)contextWithMTLDevice:(id<MTLDevice>)device { return [self contextWithOptions:nil]; }
+ (CIContext *)contextWithMTLDevice:(id<MTLDevice>)device options:(NSDictionary *)options { return [self contextWithOptions:options]; }
+ (CIContext *)contextWithMTLCommandQueue:(id<MTLCommandQueue>)queue { return [self contextWithOptions:nil]; }
+ (CIContext *)contextWithMTLCommandQueue:(id<MTLCommandQueue>)queue options:(NSDictionary *)options { return [self contextWithOptions:options]; }
// Written at once: commands that were encoded before and not run yet come after it.
- (void)render:(CIImage *)image toMTLTexture:(id<MTLTexture>)texture commandBuffer:(id<MTLCommandBuffer>)commands bounds:(CGRect)bounds colorSpace:(CGColorSpaceRef)space {
  CIRenderDestination *d = [[CIRenderDestination alloc] initWithMTLTexture:texture commandBuffer:commands];
  if (space) d.colorSpace = space;
  if (![self startTaskToRender:image fromRect:bounds toDestination:d atPoint:CGPointZero error:NULL]) apx_gap("CIContext render:toMTLTexture: a texture of this format");
}
- (void)render:(CIImage *)image toIOSurface:(IOSurfaceRef)surface bounds:(CGRect)bounds colorSpace:(CGColorSpaceRef)space {
  CVPixelBufferRef buffer = NULL;
  if (surface) CVPixelBufferCreateWithIOSurface(NULL, surface, NULL, &buffer);
  if (buffer) [self render:image toCVPixelBuffer:buffer bounds:bounds colorSpace:space];
  CVPixelBufferRelease(buffer);
}
@end

// ---- Processors ----
@interface ApxProcessorPixels : NSObject <CIImageProcessorInput, CIImageProcessorOutput> {
 @public
  NSMutableData *_data;
  CVPixelBufferRef _pixels;
}
@property (nonatomic, readwrite) CGRect region;
@property (nonatomic, readwrite) size_t bytesPerRow;
@property (nonatomic, readwrite) CIFormat format;
@end
@implementation ApxProcessorPixels
- (void *)baseAddress { return _data.mutableBytes; }
- (IOSurfaceRef)surface { return apx_gap("CIImageProcessorKernel: surfaces (the memory is there)"), NULL; }
- (id<MTLTexture>)metalTexture { return apx_gap("CIImageProcessorKernel: textures (the memory is there)"), nil; }
- (id<MTLCommandBuffer>)metalCommandBuffer { return nil; }
- (CVPixelBufferRef)pixelBuffer {
  OSType f = _format == kCIFormatBGRA8 ? kCVPixelFormatType_32BGRA : _format == kCIFormatRGBA8 ? kCVPixelFormatType_32RGBA : _format == kCIFormatRGBAh ? kCVPixelFormatType_64RGBAHalf
             : _format == kCIFormatR8 ? kCVPixelFormatType_OneComponent8 : _format == kCIFormatRf ? kCVPixelFormatType_OneComponent32Float : 0;
  if (!_pixels && f) CVPixelBufferCreateWithBytes(NULL, (size_t)_region.size.width, (size_t)_region.size.height, f, _data.mutableBytes, _bytesPerRow, NULL, NULL, NULL, &_pixels);
  return _pixels;
}
- (uint64_t)digest {  // FNV-1a
  uint64_t h = 14695981039346656037u;
  const uint8_t *b = _data.bytes;
  for (NSUInteger i = 0; i < _data.length; i++) h = (h ^ b[i]) * 1099511628211u;
  return h;
}
- (NSUInteger)roiTileIndex { return 0; }
- (NSUInteger)roiTileCount { return 1; }
- (void)dealloc { CVPixelBufferRelease(_pixels); }
@end
static ApxProcessorPixels *pixels_for(CGRect region, CIFormat format) {
  ApxProcessorPixels *p = [ApxProcessorPixels new];
  region = CGRectIntegral(region);
  if (!apx_ci_size(format)) format = kCIFormatRGBAf;
  p.region = region, p.format = format, p.bytesPerRow = (size_t)region.size.width * (size_t)apx_ci_size(format);
  if (region.size.width > 16384 || region.size.height > 16384) return nil;
  p->_data = [NSMutableData dataWithLength:p.bytesPerRow * (size_t)region.size.height];
  return p;
}
// Colors are linear in its memory, as in all of the working space.
@implementation CIImageProcessorKernel
+ (BOOL)processWithInputs:(NSArray *)inputs arguments:(NSDictionary *)arguments output:(id<CIImageProcessorOutput>)output error:(NSError **)error {
  [NSException raise:NSInvalidArgumentException format:@"%@ does not implement processWithInputs:arguments:output:error:", self];
  return NO;
}
+ (CGRect)roiForInput:(int)input arguments:(NSDictionary *)arguments outputRect:(CGRect)rect { return rect; }
+ (NSArray *)roiTileArrayForInput:(int)input arguments:(NSDictionary *)arguments outputRect:(CGRect)rect {
  return @[[CIVector vectorWithCGRect:[self roiForInput:input arguments:arguments outputRect:rect]]];
}
+ (CIFormat)formatForInputAtIndex:(int)input { return kCIFormatBGRA8; }
+ (CIFormat)outputFormat { return kCIFormatBGRA8; }
+ (bool)outputIsOpaque { return false; }
+ (bool)synchronizeInputs { return true; }
+ (CIImage *)applyWithExtent:(CGRect)extent inputs:(NSArray<CIImage *> *)inputs arguments:(NSDictionary *)arguments error:(NSError **)error {
  if (CGRectIsEmpty(extent) || CGRectIsInfinite(extent)) return refused(error, @"The extent has no pixels, or no end.");
  inputs = [inputs copy], arguments = [arguments copy];
  return [CIImage _apxWithExtent:extent fill:^(F4 *out, Tile t) {
    CGRect here = CGRectMake(t.x, t.y, t.w, t.h);
    CIContext *context = [CIContext context];
    NSMutableArray *in = [NSMutableArray array];
    ApxProcessorPixels *to = pixels_for(here, self.outputFormat);
    for (NSUInteger i = 0; i < inputs.count && to; i++) {
      CGRect region = [self roiForInput:(int)i arguments:arguments outputRect:here];
      ApxProcessorPixels *p = pixels_for(CGRectIsInfinite(region) || CGRectIsNull(region) ? here : region, [self formatForInputAtIndex:(int)i]);
      if (!p) { to = nil; break; }
      [context render:inputs[i] toBitmap:p->_data.mutableBytes rowBytes:(ptrdiff_t)p.bytesPerRow bounds:p.region format:p.format colorSpace:linear_space()];
      [in addObject:p];
    }
    NSError *wrong;
    if (!to || ![self processWithInputs:in arguments:arguments output:to error:&wrong]) {
      NSLog(@"%@: %@", self, wrong ?: @"the image is too large");
      memset(out, 0, (size_t)(t.w * t.h) * sizeof *out);
      return;
    }
    apx_ci_read(to.baseAddress, (ptrdiff_t)to.bytesPerRow, to.format, linear_space(), out, t.w, t.h);
    if (self.outputIsOpaque) for (long i = 0; i < t.w * t.h; i++) out[i].w = 1;
  }];
}
@end

// ---- Accumulators ----
@implementation CIImageAccumulator {
  NSMutableData *_pixels;  // as they are worked with, whatever the format: it only says how exact they could be
  Tile _t;
}
+ (instancetype)imageAccumulatorWithExtent:(CGRect)e format:(CIFormat)f { return [[self alloc] initWithExtent:e format:f]; }
+ (instancetype)imageAccumulatorWithExtent:(CGRect)e format:(CIFormat)f colorSpace:(CGColorSpaceRef)s { return [[self alloc] initWithExtent:e format:f]; }
- (instancetype)initWithExtent:(CGRect)e format:(CIFormat)f colorSpace:(CGColorSpaceRef)s { return [self initWithExtent:e format:f]; }
- (instancetype)initWithExtent:(CGRect)e format:(CIFormat)f {
  if (!(self = [super init])) return nil;
  _t = apx_ci_tile(e);
  if (_t.w < 1 || _t.h < 1 || _t.w > 16384 || _t.h > 16384 || !apx_ci_size(f)) return nil;
  _extent = e, _format = f;
  [self clear];
  return self;
}
- (void)clear { _pixels = [NSMutableData dataWithLength:(NSUInteger)(_t.w * _t.h) * sizeof(F4)]; }
- (CIImage *)image {
  NSData *now = _pixels;  // it is replaced, not changed
  Tile all = _t;
  return [CIImage _apxWithExtent:_extent fill:^(F4 *out, Tile t) {
    for (long y = 0; y < t.h; y++) memcpy(out + y * t.w, (const F4 *)now.bytes + (t.y - all.y + y) * all.w + t.x - all.x, (size_t)t.w * sizeof *out);
  }];
}
- (void)setImage:(CIImage *)image { [self setImage:image dirtyRect:_extent]; }
- (void)setImage:(CIImage *)image dirtyRect:(CGRect)dirty {
  CIImage *cut = [image imageByCroppingToRect:CGRectIntersection(dirty, _extent)];
  if (!image || CGRectIsEmpty(cut.extent)) return;
  Tile d = apx_ci_tile(CGRectIntersection(dirty, _extent));
  NSMutableData *part = [NSMutableData dataWithLength:(NSUInteger)(d.w * d.h) * sizeof(F4)], *all = [_pixels mutableCopy];
  [image _apxFill:part.mutableBytes tile:d];
  for (long y = 0; y < d.h; y++)
    memcpy((F4 *)all.mutableBytes + (d.y - _t.y + y) * _t.w + d.x - _t.x, (const F4 *)part.bytes + y * d.w, (size_t)d.w * sizeof(F4));
  _pixels = all;
}
@end
