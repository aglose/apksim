// Textures: from data, from files and made up, their smaller copies, cubes and what light they give.
#import "ModelIO_Private.h"
#import <ImageIO/ImageIO.h>

// ---- Colors ----
V4 ApxMDLColor(CGColorRef c) {
  if (!c) return (V4){0, 0, 0, 1};
  size_t n = CGColorGetNumberOfComponents(c);
  const CGFloat *v = CGColorGetComponents(c);
  CGColorSpaceModel model = CGColorSpaceGetModel(CGColorGetColorSpace(c));
  if (v && n == 2) return (V4){v[0], v[0], v[0], v[1]};
  if (v && n == 4 && model == kCGColorSpaceModelRGB) return (V4){v[0], v[1], v[2], v[3]};
  CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGColorRef same = CGColorCreateCopyByMatchingToColorSpace(rgb, kCGRenderingIntentDefault, c, NULL);
  V4 r = {0, 0, 0, 1};
  if (same && CGColorGetNumberOfComponents(same) == 4 && (v = CGColorGetComponents(same))) r = (V4){v[0], v[1], v[2], v[3]};
  CGColorRelease(same), CGColorSpaceRelease(rgb);
  return r;
}
CGColorRef ApxMDLMakeColor(V3 c) {
  CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGColorRef r = CGColorCreate(rgb, (CGFloat[]){c.x, c.y, c.z, 1});
  CGColorSpaceRelease(rgb);
  return r;
}
// Planck's law, seen through curves that are close to those of the eye (each the sum of a few bells), as linear sRGB.
V3 ApxMDLGlow(float kelvin) {
  double t = isfinite(kelvin) ? MAX(500, MIN(40000, kelvin)) : 6500, x = 0, y = 0, z = 0;
#define BELL(at, left, right) exp(-.5 * pow((l - at) * (l < at ? left : right), 2))
  for (double l = 380; l <= 780; l += 5) {
    double e = 1e15 / pow(l, 5) / (exp(1.4388e7 / (l * t)) - 1);
    x += e * (1.056 * BELL(599.8, .0264, .0323) + .362 * BELL(442, .0624, .0374) - .065 * BELL(501.1, .049, .0382));
    y += e * (.821 * BELL(568.8, .0213, .0247) + .286 * BELL(530.9, .0613, .0322));
    z += e * (1.217 * BELL(437, .0845, .0278) + .681 * BELL(459, .0385, .0725));
  }
#undef BELL
  V3 c = {3.2406 * x - 1.5372 * y - .4986 * z, -.9689 * x + 1.8758 * y + .0415 * z, .0557 * x - .204 * y + 1.057 * z};
  c = simd_max(c / (float)y, (V3){0, 0, 0});
  return c / MAX(simd_reduce_max(c), 1e-6f);
}
V3 ApxMDLCubeDirection(int face, float x, float y) {
  V3 d = {-x, -y, -1};
  if (face == 0) d = (V3){1, -y, -x}; else if (face == 1) d = (V3){-1, -y, x}; else if (face == 2) d = (V3){x, 1, y}; else if (face == 3) d = (V3){x, -1, -y}; else if (face == 4) d = (V3){x, -y, 1};
  return simd_normalize(d);
}

static size_t bytes(MDLTextureChannelEncoding e) { static const uint8_t n[] = {1, 2, 3, 4, 2, 4, 2}; return e >= 0 && e < 7 ? n[e] : 0; }
static float get(MDLTextureChannelEncoding e, const uint8_t *p) {
  uint32_t v = 0;
  if (e == MDLTextureChannelEncodingUInt8) return *p / 255.f;
  if (e == MDLTextureChannelEncodingFloat32) { float f; memcpy(&f, p, 4); return f; }
  memcpy(&v, p, bytes(e));
  if (e == MDLTextureChannelEncodingUInt16) return v / 65535.f;
  if (e == MDLTextureChannelEncodingUInt24) return v / 16777215.f;
  if (e == MDLTextureChannelEncodingUInt32) return v / 4294967295.f;
  __fp16 h;
  memcpy(&h, p, 2);
  return h;
}
static void put(MDLTextureChannelEncoding e, float f, uint8_t *p) {
  if (e == MDLTextureChannelEncodingFloat32) { memcpy(p, &f, 4); return; }
  if (e == MDLTextureChannelEncodingFloat16 || e == MDLTextureChannelEncodingFloat16SR) { __fp16 h = f; memcpy(p, &h, 2); return; }
  static const double most[] = {255, 65535, 16777215, 4294967295.};
  uint32_t v = (uint32_t)rint((isfinite(f) ? MAX(0, MIN(1, (double)f)) : 0) * most[e]);
  memcpy(p, &v, bytes(e));
}

@implementation MDLTexture {
  NSMutableArray *_bottom;  // by level; NSNull where it was not asked for
  NSData *_floats;
  CGImageRef _shown;
  NSUInteger _shownLevel;
}
@synthesize name = _name;
- (instancetype)init { return [self initWithData:nil topLeftOrigin:YES name:nil dimensions:(vector_int2){0, 0} rowStride:0 channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 isCube:NO]; }
- (instancetype)initWithData:(NSData *)data topLeftOrigin:(BOOL)top name:(NSString *)name dimensions:(vector_int2)size rowStride:(NSInteger)stride channelCount:(NSUInteger)channels channelEncoding:(MDLTextureChannelEncoding)encoding isCube:(BOOL)cube {
  if (!(self = [super init])) return nil;
  _name = [name copy] ?: @"", _size = simd_clamp(size, (vector_int2){0, 0}, (vector_int2){1 << 16, 1 << 19}), _channels = MIN(channels, (NSUInteger)4), _encoding = encoding, _isCube = cube, _top = [NSMutableArray new], _bottom = [NSMutableArray new];
  _hasAlphaValues = channels == 4;
  NSInteger tight = _size.x * _channels * bytes(encoding);
  _stride = data ? stride : tight;
  if (!data) return self;
  _tried = YES;
  if (_size.x <= 0 || _size.y <= 0) return self;
  if (stride < tight || !_size.y || data.length < (size_t)stride * (_size.y - 1) + tight) {
    if (stride || !tight || data.length < (size_t)tight * _size.y) { if (stride || tight) NSLog(@"MDLTexture: %lu bytes are too few for a texture of %d by %d", (unsigned long)data.length, _size.x, _size.y); return self; }
    stride = tight;
  }
  NSData *kept = [data copy];
  if (top) [_top addObject:kept], [_bottom addObject:NSNull.null];
  else [_top addObject:[self _apxTurned:kept level:0 stride:stride]], [_bottom addObject:kept];
  return self;
}
- (void)dealloc { CGImageRelease(_shown); }
- (void)_apxMake {}
- (void)_apxForget { @synchronized(self) { [_top removeAllObjects], [_bottom removeAllObjects], _floats = nil, _tried = NO, CGImageRelease(_shown), _shown = NULL; } }
// Textures are read by several threads, as when a scene is drawn while an asset loads its textures: what is made when it is first needed is made once.
- (BOOL)_apxReady {
  @synchronized(self) {
    if (!_top.count && !_tried) _tried = YES, [self _apxMake];
    return _top.count > 0;
  }
}
- (vector_int2)dimensions { return _size; }
- (NSInteger)rowStride { return _stride; }
- (NSUInteger)channelCount { return _channels; }
- (MDLTextureChannelEncoding)channelEncoding { return _encoding; }
- (NSUInteger)mipLevelCount { return MAX((NSUInteger)1, _top.count) - 1; }  // documented: 0 where there is one image
- (vector_int2)_apxSize:(NSUInteger)level {
  int w = MAX(1, _size.x >> MIN(level, (NSUInteger)30));
  return (vector_int2){w, _isCube && _size.y == _size.x * 6 ? w * 6 : MAX(1, _size.y >> MIN(level, (NSUInteger)30))};
}
- (NSInteger)_apxStride:(NSUInteger)level { NSInteger tight = [self _apxSize:level].x * _channels * bytes(_encoding); return level || _stride < tight ? tight : _stride; }
- (NSData *)_apxTurned:(NSData *)d level:(NSUInteger)level stride:(NSInteger)stride {
  NSInteger rows = [self _apxSize:level].y;
  NSMutableData *r = [NSMutableData dataWithLength:rows * stride];
  for (NSInteger y = 0; y < rows; y++) { size_t at = y * stride; if (at < d.length) memcpy((char *)r.mutableBytes + (rows - 1 - y) * stride, (const char *)d.bytes + at, MIN((size_t)stride, d.length - at)); }
  return r;
}
// Half as large: each texel is the average of four; the sides of a cube stay apart.
- (BOOL)_apxLevels:(NSUInteger)level {
  size_t unit = bytes(_encoding);
  while (_top.count <= level) {
    NSUInteger k = _top.count;
    vector_int2 was = [self _apxSize:k - 1], now = [self _apxSize:k];
    if (was.x == now.x && was.y == now.y) return NO;
    NSInteger from = [self _apxStride:k - 1], to = [self _apxStride:k];
    int sides = _isCube && _size.y == _size.x * 6 ? 6 : 1, oldRows = was.y / sides, rows = now.y / sides;
    const uint8_t *s = _top[k - 1].bytes;
    NSMutableData *d = [NSMutableData dataWithLength:to * now.y];
    for (int y = 0; y < now.y; y++) for (int x = 0; x < now.x; x++) for (NSUInteger c = 0; c < _channels; c++) {
      int side = y / rows, y0 = MIN(y % rows * 2, oldRows - 1), y1 = MIN(y0 + 1, oldRows - 1), x0 = MIN(x * 2, was.x - 1), x1 = MIN(x0 + 1, was.x - 1);
      const uint8_t *a = s + (size_t)(side * oldRows + y0) * from + c * unit, *b = s + (size_t)(side * oldRows + y1) * from + c * unit;
      float v = (get(_encoding, a + x0 * _channels * unit) + get(_encoding, a + x1 * _channels * unit) + get(_encoding, b + x0 * _channels * unit) + get(_encoding, b + x1 * _channels * unit)) / 4;
      put(_encoding, v, (uint8_t *)d.mutableBytes + (size_t)y * to + (x * _channels + c) * unit);
    }
    [_top addObject:d], [_bottom addObject:NSNull.null];
  }
  return YES;
}
- (NSData *)texelDataWithTopLeftOrigin { return [self texelDataWithTopLeftOriginAtMipLevel:0 create:NO]; }
- (NSData *)texelDataWithBottomLeftOrigin { return [self texelDataWithBottomLeftOriginAtMipLevel:0 create:NO]; }
- (NSData *)texelDataWithTopLeftOriginAtMipLevel:(NSInteger)level create:(BOOL)create {
  @synchronized(self) {
    if (level < 0 || level > 30 || ![self _apxReady]) return nil;
    if (level >= (NSInteger)_top.count && (!create || ![self _apxLevels:level])) return nil;
    return _top[level];
  }
}
- (NSData *)texelDataWithBottomLeftOriginAtMipLevel:(NSInteger)level create:(BOOL)create {
  @synchronized(self) {
    NSData *top = [self texelDataWithTopLeftOriginAtMipLevel:level create:create];
    if (!top) return nil;
    if (_bottom[level] == NSNull.null) _bottom[level] = [self _apxTurned:top level:level stride:[self _apxStride:level]];
    return _bottom[level];
  }
}
- (const float *)_apxFloats { @synchronized(self) { return [self _apxMakeFloats]; } }
- (const float *)_apxMakeFloats {
  if (_floats) return _floats.bytes;
  if (![self _apxReady] || !_channels) return NULL;
  size_t unit = bytes(_encoding);
  NSInteger stride = [self _apxStride:0];
  NSMutableData *d = [NSMutableData dataWithLength:(size_t)_size.x * _size.y * 16];
  float *to = d.mutableBytes;
  for (int y = 0; y < _size.y; y++) for (int x = 0; x < _size.x; x++, to += 4) {
    const uint8_t *p = (const uint8_t *)_top[0].bytes + (size_t)y * stride + x * _channels * unit;
    float v[4] = {0, 0, 0, 1};
    for (NSUInteger c = 0; c < _channels; c++) v[c] = get(_encoding, p + c * unit);
    if (_channels == 1) v[1] = v[2] = v[0];
    if (_channels == 2) v[3] = v[1], v[1] = v[2] = v[0];
    memcpy(to, v, 16);
  }
  _floats = d;
  return d.bytes;
}
- (void)_apxFill:(void (^)(int, int, float *))texel {
  size_t unit = bytes(_encoding), tight = _size.x * _channels * unit;
  if (!tight || !_size.y || (size_t)_size.y > ((size_t)2 << 30) / tight) return;
  NSMutableData *d = [NSMutableData dataWithLength:tight * _size.y];
  uint8_t *to = d.mutableBytes;
  for (int y = 0; y < _size.y; y++) for (int x = 0; x < _size.x; x++) {
    float v[4] = {0, 0, 0, 1};
    texel(x, y, v);
    if (_channels < 3) v[0] = v[0] == v[1] && v[1] == v[2] ? v[0] : .2126f * v[0] + .7152f * v[1] + .0722f * v[2], v[1] = v[3];
    for (NSUInteger c = 0; c < _channels; c++, to += unit) put(_encoding, v[c], to);
  }
  _stride = tight;
  [_top setArray:@[d]], [_bottom setArray:@[NSNull.null]];
}
- (V3)_apxAlong:(V3)d {
  const float *f = self._apxFloats;
  if (!f || !_size.x || !_size.y) return (V3){0, 0, 0};
  int w = _size.x, h = _size.y, first = 0;
  float x, y;
  if (h == w * 6) {
    V3 a = simd_abs(d);
    int face = a.x >= a.y && a.x >= a.z ? (d.x < 0) : a.y >= a.z ? 2 + (d.y < 0) : 4 + (d.z < 0);
    float m = MAX(MAX(MAX(a.x, a.y), a.z), 1e-20f);
    d /= m;
    x = face == 0 ? -d.z : face == 1 ? d.z : face == 5 ? -d.x : d.x, y = face == 2 ? d.z : face == 3 ? -d.z : -d.y;
    first = face * w, h = w, x = (x + 1) / 2, y = (y + 1) / 2;
  } else d = apx_unit(d, (V3){0, 1, 0}), x = .5f + atan2f(d.x, -d.z) / (2 * (float)M_PI), y = acosf(MAX(-1, MIN(1, d.y))) / (float)M_PI;  // the whole world as one picture
  x = MAX(0, MIN(w - 1, x * w - .5f)), y = MAX(0, MIN(h - 1, y * h - .5f));
  int x0 = x, y0 = y, x1 = MIN(x0 + 1, w - 1), y1 = MIN(y0 + 1, h - 1);
#define AT(X, Y) ((V4){f[((size_t)(first + (Y)) * w + (X)) * 4], f[((size_t)(first + (Y)) * w + (X)) * 4 + 1], f[((size_t)(first + (Y)) * w + (X)) * 4 + 2], 1})
  V4 r = (AT(x0, y0) * (1 - x + x0) + AT(x1, y0) * (x - x0)) * (1 - y + y0) + (AT(x0, y1) * (1 - x + x0) + AT(x1, y1) * (x - x0)) * (y - y0);
#undef AT
  return r.xyz;
}

// ---- Pictures ----
- (CGImageRef)imageFromTexture { return [self imageFromTextureAtLevel:0]; }
- (CGImageRef)imageFromTextureAtLevel:(NSUInteger)level { @synchronized(self) { return [self _apxShow:level]; } }
- (CGImageRef)_apxShow:(NSUInteger)level {  // kept until another level is asked for; eight bits for each channel
  NSData *d = level < 31 ? [self texelDataWithTopLeftOriginAtMipLevel:level create:NO] : nil;
  if (!d || !_channels) return NULL;
  if (_shown && _shownLevel == level) return _shown;
  vector_int2 size = [self _apxSize:level];
  NSInteger stride = [self _apxStride:level];
  size_t unit = bytes(_encoding);
  NSMutableData *made = [NSMutableData dataWithLength:(size_t)size.x * size.y * 4];
  uint8_t *to = made.mutableBytes;
  for (int y = 0; y < size.y; y++) for (int x = 0; x < size.x; x++, to += 4) {
    const uint8_t *p = (const uint8_t *)d.bytes + (size_t)y * stride + x * _channels * unit;
    uint8_t v[4] = {0, 0, 0, 255};
    for (NSUInteger c = 0; c < _channels; c++) put(MDLTextureChannelEncodingUInt8, get(_encoding, p + c * unit), v + c);
    if (_channels < 3) { if (_channels == 2) v[3] = v[1]; v[1] = v[2] = v[0]; }
    memcpy(to, v, 4);
  }
  CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)made);
  CGImageRelease(_shown);
  _shownLevel = level, _shown = CGImageCreate(size.x, size.y, 8, 32, size.x * 4, rgb, (CGBitmapInfo)(_channels == 2 || _channels == 4 ? kCGImageAlphaLast : kCGImageAlphaNoneSkipLast), from, NULL, true, kCGRenderingIntentDefault);
  CGDataProviderRelease(from), CGColorSpaceRelease(rgb);
  return _shown;
}
- (BOOL)writeToURL:(NSURL *)url { return [self writeToURL:url level:0]; }
- (BOOL)writeToURL:(NSURL *)url level:(NSUInteger)level {
  NSString *type = @{@"png": @"public.png", @"jpg": @"public.jpeg", @"jpeg": @"public.jpeg", @"tif": @"public.tiff", @"tiff": @"public.tiff"}[url.pathExtension.lowercaseString];
  return type && [self writeToURL:url type:(__bridge CFStringRef)type level:level];
}
- (BOOL)writeToURL:(NSURL *)url type:(CFStringRef)type { return [self writeToURL:url type:type level:0]; }
- (BOOL)writeToURL:(NSURL *)url type:(CFStringRef)type level:(NSUInteger)level {
  CGImageRef image = [self imageFromTextureAtLevel:level];
  CGImageDestinationRef to = image && url && type ? CGImageDestinationCreateWithURL((__bridge CFURLRef)url, type, 1, NULL) : NULL;
  if (!to) return NO;
  CGImageDestinationAddImage(to, image, NULL);
  BOOL fine = CGImageDestinationFinalize(to);
  CFRelease(to);
  return fine;
}
- (BOOL)_apxLoad:(NSURL *)url {
  CGImageSourceRef source = url ? CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL) : NULL;
  CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
  if (source) CFRelease(source);
  BOOL fine = [self _apxTake:image];
  CGImageRelease(image);
  return fine;
}
- (BOOL)_apxTake:(CGImageRef)image {  // four channels of eight bits, not multiplied by the alpha
  size_t w = image ? CGImageGetWidth(image) : 0, h = image ? CGImageGetHeight(image) : 0;
  if (!w || !h || w > 32768 || h > 32768 * 6 || w * h > (size_t)1 << 28) return NO;
  CGImageAlphaInfo alpha = CGImageGetAlphaInfo(image);
  NSMutableData *d = [NSMutableData dataWithLength:w * h * 4];
  CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef c = CGBitmapContextCreate(d.mutableBytes, w, h, 8, w * 4, rgb, kCGImageAlphaPremultipliedLast);
  if (c) CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
  CGContextRelease(c), CGColorSpaceRelease(rgb);
  uint8_t *p = d.mutableBytes;
  for (size_t i = 0; i < w * h; i++, p += 4) if (p[3] && p[3] < 255) for (int k = 0; k < 3; k++) p[k] = MIN(255, (p[k] * 255 + p[3] / 2) / p[3]);
  _size = (vector_int2){(int)w, (int)h}, _channels = 4, _encoding = MDLTextureChannelEncodingUInt8, _stride = w * 4;
  _hasAlphaValues = alpha != kCGImageAlphaNone && alpha != kCGImageAlphaNoneSkipLast && alpha != kCGImageAlphaNoneSkipFirst;
  [_top setArray:@[d]], [_bottom setArray:@[NSNull.null]];
  return YES;
}
static MDLTexture *loaded(Class c, NSURL *url, NSString *name) { MDLTexture *t = url ? [c new] : nil; if (![t _apxLoad:url]) return nil; t.name = name; return t; }
static NSURL *named(NSString *name, NSBundle *bundle) { return name.length ? [bundle ?: NSBundle.mainBundle URLForResource:name.stringByDeletingPathExtension withExtension:name.pathExtension] : nil; }
+ (instancetype)textureNamed:(NSString *)name { return [self textureNamed:name bundle:nil]; }
+ (instancetype)textureNamed:(NSString *)name bundle:(NSBundle *)bundle { return loaded(self, named(name, bundle), name); }
+ (instancetype)textureNamed:(NSString *)name assetResolver:(id<MDLAssetResolver>)resolver { return name && [resolver canResolveAssetNamed:name] ? loaded(self, [resolver resolveAssetNamed:name], name) : nil; }
+ (instancetype)textureCubeWithImagesNamed:(NSArray<NSString *> *)names { return [self textureCubeWithImagesNamed:names bundle:nil]; }
+ (instancetype)textureCubeWithImagesNamed:(NSArray<NSString *> *)names bundle:(NSBundle *)bundle {
  NSMutableArray<MDLTexture *> *all = [NSMutableArray new];
  for (NSString *n in names) { MDLTexture *t = [self textureNamed:n bundle:bundle]; if (!t) return nil; [all addObject:t]; }
  NSUInteger n = all.count;
  if (n != 1 && n != 2 && n != 3 && n != 6) return nil;
  vector_int2 size = all[0].dimensions;
  BOOL wide = n == 1 && size.x == size.y * 6;
  int side = wide ? size.y : size.x, each = 6 / (int)n;
  for (MDLTexture *t in all) if (t.dimensions.x != size.x || t.dimensions.y != size.y || (!wide && size.y != side * each)) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:(size_t)side * side * 24];
  for (int face = 0; face < 6; face++) {
    int image = n == 2 ? face % 2 : face / each, at = n == 2 ? face / 2 : face % each;  // two images: the positive sides, then the negative ones
    const char *from = [all[image] texelDataWithTopLeftOrigin].bytes;
    for (int y = 0; y < side; y++) memcpy((char *)d.mutableBytes + (size_t)(face * side + y) * side * 4, wide ? from + ((size_t)y * size.x + face * side) * 4 : from + (size_t)(at * side + y) * side * 4, side * 4);
  }
  return [[self alloc] initWithData:d topLeftOrigin:YES name:names[0] dimensions:(vector_int2){side, side * 6} rowStride:side * 4 channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 isCube:YES];
}
+ (instancetype)irradianceTextureCubeWithTexture:(MDLTexture *)t name:(NSString *)name dimensions:(vector_int2)size { return [self irradianceTextureCubeWithTexture:t name:name dimensions:size roughness:1]; }
// Each texel is the average of the light around its direction. UNDOCUMENTED: by the cosine to a power that falls to 1 with the roughness.
+ (instancetype)irradianceTextureCubeWithTexture:(MDLTexture *)t name:(NSString *)name dimensions:(vector_int2)size roughness:(float)rough {
  int side = MAX(1, MIN(512, size.x));
  rough = isfinite(rough) ? MAX(0, MIN(1, rough)) : 1;
  float power = 2 / MAX(rough * rough * rough * rough, 1e-6f) - 1;
  int fine = power < 8 ? 12 : 24;
  BOOL plain = power > 400;
  MDLTexture *r = [[self alloc] initWithData:nil topLeftOrigin:YES name:name dimensions:(vector_int2){side, side * 6} rowStride:0 channelCount:t.channelCount ?: 4 channelEncoding:t.channelEncoding isCube:YES];
  NSMutableData *from = [NSMutableData dataWithLength:plain ? 0 : (size_t)fine * fine * 6 * 32];
  V4 *s = from.mutableBytes;
  for (int f = 0; f < 6 && !plain; f++) for (int y = 0; y < fine; y++) for (int x = 0; x < fine; x++, s += 2) {
    V3 sum = {0, 0, 0}, d = {0, 0, 0};
    for (int k = 0; k < 16; k++) d = ApxMDLCubeDirection(f, 2 * (x + (k % 4 + .5f) / 4) / fine - 1, 2 * (y + (k / 4 + .5f) / 4) / fine - 1), sum += [t _apxAlong:d] / 16;
    float u = 2 * (x + .5f) / fine - 1, v = 2 * (y + .5f) / fine - 1;
    s[0] = simd_make_float4(ApxMDLCubeDirection(f, u, v), powf(1 + u * u + v * v, -1.5f)), s[1] = simd_make_float4(sum, 0);
  }
  r->_tried = YES;
  [r _apxFill:^(int x, int y, float *c) {
    V3 d = ApxMDLCubeDirection(y / side, 2 * (x + .5f) / side - 1, 2 * (y % side + .5f) / side - 1), sum = {0, 0, 0};
    float all = 0;
    if (plain) sum = [t _apxAlong:d], all = 1;
    else for (const V4 *p = from.bytes, *end = p + from.length / 16; p < end; p += 2) { float a = simd_dot(p->xyz, d); if (a > 0) a = p->w * (power == 1 ? a : powf(a, power)), sum += p[1].xyz * a, all += a; }
    sum /= MAX(all, 1e-20f), c[0] = sum.x, c[1] = sum.y, c[2] = sum.z;
  }];
  return r;
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; name = \"%@\"; %d by %d>", self.class, self, _name, _size.x, _size.y]; }
@end

@implementation MDLURLTexture
- (instancetype)initWithURL:(NSURL *)url name:(NSString *)name { if ((self = [super init])) _URL = [url copy], self.name = name ?: @""; return self; }
- (void)setURL:(NSURL *)url { _URL = [url copy]; [self _apxForget]; }
- (void)_apxMake { if (![self _apxLoad:_URL]) NSLog(@"MDLURLTexture: no picture at %@", _URL.path); }
- (vector_int2)dimensions { [self _apxReady]; return _size; }  // only the file knows
- (NSInteger)rowStride { [self _apxReady]; return _stride; }
@end

@implementation MDLCheckerboardTexture
- (instancetype)initWithDivisions:(float)divisions name:(NSString *)name dimensions:(vector_int2)size channelCount:(int)channels channelEncoding:(MDLTextureChannelEncoding)encoding color1:(CGColorRef)a color2:(CGColorRef)b {
  if ((self = [super initWithData:nil topLeftOrigin:YES name:name dimensions:size rowStride:0 channelCount:MAX(0, channels) channelEncoding:encoding isCube:NO])) _divisions = divisions, _color1 = CGColorRetain(a), _color2 = CGColorRetain(b);
  return self;
}
- (void)dealloc { CGColorRelease(_color1), CGColorRelease(_color2); }
- (void)setDivisions:(float)d { _divisions = d; [self _apxForget]; }
- (void)setColor1:(CGColorRef)c { CGColorRetain(c), CGColorRelease(_color1), _color1 = c; [self _apxForget]; }
- (void)setColor2:(CGColorRef)c { CGColorRetain(c), CGColorRelease(_color2), _color2 = c; [self _apxForget]; }
- (void)_apxMake {
  V4 a = ApxMDLColor(_color1), b = ApxMDLColor(_color2);
  float n = isfinite(_divisions) ? MAX(0, MIN(65536, _divisions)) : 0;
  vector_int2 size = _size;
  [self _apxFill:^(int x, int y, float *c) { V4 v = ((int)((x + .5f) * n / size.x) + (int)((y + .5f) * n / size.y)) & 1 ? b : a; memcpy(c, &v, 16); }];
}
@end

static V3 hsl(V3 c) {
  float high = simd_reduce_max(c), low = simd_reduce_min(c), d = high - low, l = (high + low) / 2, h = 0;
  if (d > 0) h = high == c.x ? fmodf((c.y - c.z) / d + 6, 6) : high == c.y ? (c.z - c.x) / d + 2 : (c.x - c.y) / d + 4;
  return (V3){h / 6, d > 0 ? d / MAX(1e-6f, 1 - fabsf(2 * l - 1)) : 0, l};
}
static V3 rgb(V3 c) {
  V3 h = c.x * 6 + (V3){0, 4, 2}, k;
  for (int i = 0; i < 3; i++) k[i] = MAX(0, MIN(1, fabsf(fmodf(h[i] + 6, 6) - 3) - 1));
  return c.z + c.y * (k - .5f) * (1 - fabsf(2 * c.z - 1));
}
@implementation MDLColorSwatchTexture {
  V4 _from, _to;
  float _warm, _cold;
}
- (instancetype)initWithColorTemperatureGradientFrom:(float)a toColorTemperature:(float)b name:(NSString *)name textureDimensions:(vector_int2)size {
  if ((self = [super initWithData:nil topLeftOrigin:YES name:name dimensions:size rowStride:0 channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 isCube:NO])) _warm = MAX(1, a), _cold = MAX(1, b);
  return self;
}
- (instancetype)initWithColorGradientFrom:(CGColorRef)a toColor:(CGColorRef)b name:(NSString *)name textureDimensions:(vector_int2)size {
  if ((self = [super initWithData:nil topLeftOrigin:YES name:name dimensions:size rowStride:0 channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 isCube:NO])) _from = ApxMDLColor(a), _to = ApxMDLColor(b);
  return self;
}
- (void)_apxMake {
  V3 a = hsl(_from.xyz), b = hsl(_to.xyz);
  if (a.y == 0) a.x = b.x;  // a gray has no hue
  if (b.y == 0) b.x = a.x;
  if (b.x - a.x > .5f) a.x += 1; else if (a.x - b.x > .5f) b.x += 1;  // the shorter way around
  __block V4 row = {0, 0, 0, 1};
  __block int last = -1;
  int rows = MAX(1, _size.y - 1);
  [self _apxFill:^(int x, int y, float *c) {
    if (y != last) {
      float t = (float)y / rows;
      V3 v = self->_warm ? ApxMDLGlow(self->_warm + (self->_cold - self->_warm) * t) : rgb(a + (b - a) * t);
      if (self->_warm) for (int i = 0; i < 3; i++) v[i] = v[i] <= .0031308f ? v[i] * 12.92f : 1.055f * powf(v[i], 1 / 2.4f) - .055f;
      row = simd_make_float4(v, self->_warm ? 1 : self->_from.w + (self->_to.w - self->_from.w) * t), last = y;
    }
    memcpy(c, &row, 16);
  }];
}
@end

// UNDOCUMENTED: how the noise is made. It is the same every time, and goes on where a texture is repeated.
static float chance(uint32_t x, uint32_t y, uint32_t which) {
  uint32_t h = x * 0x9E3779B1u ^ y * 0x85EBCA77u ^ which * 0xC2B2AE3Du;
  h = (h ^ h >> 15) * 0x2C1B3C6Du, h = (h ^ h >> 12) * 0x297A2D39u;
  return (h ^ h >> 15) / 4294967296.f;
}
static float cloud(float x, float y, int wide, int high, uint32_t which) {
  int x0 = floorf(x), y0 = floorf(y);
  float u = x - x0, v = y - y0;
  u = u * u * (3 - 2 * u), v = v * v * (3 - 2 * v);
#define AT(X, Y) chance((uint32_t)((X) % wide), (uint32_t)((Y) % high), which)
  return (AT(x0, y0) * (1 - u) + AT(x0 + 1, y0) * u) * (1 - v) + (AT(x0, y0 + 1) * (1 - u) + AT(x0 + 1, y0 + 1) * u) * v;
#undef AT
}
@implementation MDLNoiseTexture {
  int _kind;  // vectors, numbers, cells
  float _value;
  BOOL _gray;
}
- (instancetype)_apxKind:(int)kind value:(float)v gray:(BOOL)gray { _kind = kind, _value = isfinite(v) ? v : 0, _gray = gray; return self; }
- (instancetype)initVectorNoiseWithSmoothness:(float)s name:(NSString *)name textureDimensions:(vector_int2)size channelEncoding:(MDLTextureChannelEncoding)e {
  return [[super initWithData:nil topLeftOrigin:YES name:name dimensions:size rowStride:0 channelCount:4 channelEncoding:e isCube:NO] _apxKind:0 value:s gray:NO];
}
- (instancetype)initScalarNoiseWithSmoothness:(float)s name:(NSString *)name textureDimensions:(vector_int2)size channelCount:(int)channels channelEncoding:(MDLTextureChannelEncoding)e grayscale:(BOOL)gray {
  return [[super initWithData:nil topLeftOrigin:YES name:name dimensions:size rowStride:0 channelCount:MAX(0, channels) channelEncoding:e isCube:NO] _apxKind:1 value:s gray:gray];
}
- (instancetype)initCellularNoiseWithFrequency:(float)f name:(NSString *)name textureDimensions:(vector_int2)size channelEncoding:(MDLTextureChannelEncoding)e {
  return [[super initWithData:nil topLeftOrigin:YES name:name dimensions:size rowStride:0 channelCount:4 channelEncoding:e isCube:NO] _apxKind:2 value:f gray:YES];
}
- (void)_apxMake {
  vector_int2 size = simd_max(_size, (vector_int2){1, 1});
  float smooth = MAX(0, MIN(1, _value)), cell = powf(MIN(size.x, size.y) / 2.f, smooth);
  int wide = _kind == 2 ? MAX(1, MIN(1024, (int)rintf(_value))) : MAX(1, (int)rintf(size.x / MAX(1, cell))), high = _kind == 2 ? MAX(1, wide * size.y / size.x) : MAX(1, (int)rintf(size.y / MAX(1, cell)));
  int kind = _kind;
  BOOL gray = _gray;
  [self _apxFill:^(int x, int y, float *c) {
    float u = (float)x * wide / size.x, v = (float)y * high / size.y;
    if (kind == 1) { for (int i = 0; i < (gray ? 1 : 4); i++) c[i] = cloud(u, v, wide, high, i); if (gray) c[1] = c[2] = c[0]; return; }
    if (kind == 0) {
      V3 d = apx_unit((V3){cloud(u, v, wide, high, 0), cloud(u, v, wide, high, 1), cloud(u, v, wide, high, 2)} * 2 - 1, (V3){0, 0, 1}) / 2 + .5f;
      memcpy(c, &d, 12);
      return;
    }
    float least = 2;
    int cx = u, cy = v;
    for (int j = -1; j < 2; j++) for (int i = -1; i < 2; i++) {
      uint32_t px = (cx + i + wide) % wide, py = (cy + j + high) % high;
      least = MIN(least, hypotf(cx + i + chance(px, py, 7) - u, cy + j + chance(px, py, 8) - v));
    }
    c[0] = c[1] = c[2] = MIN(1, least);
  }];
}
@end

@implementation MDLNormalMapTexture {
  MDLTexture *_from;
  float _smooth, _contrast;
}
- (instancetype)initByGeneratingNormalMapWithTexture:(MDLTexture *)source name:(NSString *)name smoothness:(float)smooth contrast:(float)contrast {
  if ((self = [super initWithData:nil topLeftOrigin:YES name:name dimensions:source.dimensions rowStride:0 channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 isCube:NO])) _from = source, _smooth = isfinite(smooth) ? MAX(0, MIN(1, smooth)) : 0, _contrast = isfinite(contrast) ? contrast : 1;
  return self;
}
- (void)_apxMake {  // bright is high; UNDOCUMENTED: a step from black to white over one texel is a slope of 45 degrees, and green looks up
  const float *f = _from._apxFloats;
  int w = _size.x, h = _size.y, reach = rintf(_smooth * 8);
  if (!f || !w || !h) return;
  NSMutableData *a = [NSMutableData dataWithLength:(size_t)w * h * 4], *b = [NSMutableData dataWithLength:a.length];
  float *p = a.mutableBytes, *q = b.mutableBytes;
  for (size_t i = 0; i < (size_t)w * h; i++) p[i] = .2126f * f[i * 4] + .7152f * f[i * 4 + 1] + .0722f * f[i * 4 + 2];
  for (int pass = 0; reach && pass < 4; pass++) {  // twice in each direction
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
      float sum = 0;
      for (int k = -reach; k <= reach; k++) sum += pass & 1 ? p[(size_t)(((y + k) % h + h) % h) * w + x] : p[(size_t)y * w + ((x + k) % w + w) % w];
      q[(size_t)y * w + x] = sum / (reach * 2 + 1);
    }
    float *t = p; p = q, q = t;
  }
  float contrast = _contrast;
  [self _apxFill:^(int x, int y, float *c) {
    float dx = (p[(size_t)y * w + (x + 1) % w] - p[(size_t)y * w + (x + w - 1) % w]) / 2, dy = (p[(size_t)((y + 1) % h) * w + x] - p[(size_t)((y + h - 1) % h) * w + x]) / 2;
    V3 n = simd_normalize((V3){-dx * contrast, dy * contrast, 1}) / 2 + .5f;
    memcpy(c, &n, 12);
  }];
}
@end

// UNDOCUMENTED: the sky. Sunlight that the air scatters once, blue more than red, and dust in all colors around the sun; the values an app
// has not set are 1, but an exposure of 0 (each step doubles), no horizon change, and light from 0 to 1 is shown.
@implementation MDLSkyCubeTexture
- (instancetype)initWithName:(NSString *)name channelEncoding:(MDLTextureChannelEncoding)e textureDimensions:(vector_int2)size turbidity:(float)turbidity sunElevation:(float)sun upperAtmosphereScattering:(float)upper groundAlbedo:(float)albedo {
  return [self initWithName:name channelEncoding:e textureDimensions:size turbidity:turbidity sunElevation:sun sunAzimuth:0 upperAtmosphereScattering:upper groundAlbedo:albedo];
}
- (instancetype)initWithName:(NSString *)name channelEncoding:(MDLTextureChannelEncoding)e textureDimensions:(vector_int2)size turbidity:(float)turbidity sunElevation:(float)sun sunAzimuth:(float)azimuth upperAtmosphereScattering:(float)upper groundAlbedo:(float)albedo {
  int side = MAX(1, MIN(4096, size.x));  // the size is that of one side
  if ((self = [super initWithData:nil topLeftOrigin:YES name:name dimensions:(vector_int2){side, side * 6} rowStride:0 channelCount:4 channelEncoding:e isCube:YES])) {
    _turbidity = turbidity, _sunElevation = sun, _sunAzimuth = azimuth, _upperAtmosphereScattering = upper, _groundAlbedo = albedo;
    _gamma = _brightness = _contrast = _saturation = 1, _highDynamicRangeCompression = (V2){0, 1};
  }
  return self;
}
- (void)dealloc { CGColorRelease(_groundColor); }
- (void)setGroundColor:(CGColorRef)c { CGColorRetain(c), CGColorRelease(_groundColor), _groundColor = c; }
- (void)updateTexture { [self _apxForget]; }
static float air(float height) { return 1 / (MAX(0, height) + .025f * expf(-11 * MAX(0, height))); }  // how much of it is that way; 40 at the horizon
- (void)_apxMake {
  int side = _size.x;
  float up = (MAX(0, MIN(1, _sunElevation)) - .5f) * (float)M_PI, high = sinf(up);
  V3 sun = {cosf(up) * sinf(_sunAzimuth), high, -cosf(up) * cosf(_sunAzimuth)};
  V3 blue = (V3){.047f, .109f, .265f} * (.35f + .65f * MAX(0, MIN(1, _upperAtmosphereScattering)));
  float dust = .005f + .1f * MAX(0, MIN(1, _turbidity)), day = MAX(0, MIN(1, (high + .12f) / .2f)), fog = MAX(0, MIN(10, _groundAlbedo)) / 10;
  day = day * day * (3 - 2 * day);
  V3 lit = -(blue + dust) * air(high);
  for (int i = 0; i < 3; i++) lit[i] = expf(lit[i]);
  V4 ground = ApxMDLColor(_groundColor);
  float horizon = _horizonElevation, scale = exp2f(_exposure) * _brightness, low = _highDynamicRangeCompression.x, range = MAX(1e-6f, _highDynamicRangeCompression.y - low), gamma = _gamma > 0 ? 1 / _gamma : 1, contrast = _contrast, saturation = _saturation;
  BOOL solid = _groundColor != NULL;
  [self _apxFill:^(int x, int y, float *c) {
    V3 d = ApxMDLCubeDirection(y / side, 2 * (x + .5f) / side - 1, 2 * (y % side + .5f) / side - 1);
    if (solid && d.y < horizon) { memcpy(c, &ground, 12); return; }
    V3 seen = {d.x, fabsf(d.y), d.z}, thick = (blue + dust) * air(seen.y), gone;
    for (int i = 0; i < 3; i++) gone[i] = expf(-thick[i]);
    float a = simd_dot(d, sun), g = .76f, even = .75f * (1 + a * a), ahead = (1 - g * g) / powf(1 + g * g - 2 * g * a, 1.5f) / 2;
    V3 v = lit * day * 1.6f * (blue * even + dust * ahead) / (blue + dust) * (1 - gone);
    if (a > .9998f && d.y > 0) v += lit * gone * day * 50;
    float gray = simd_dot(v, (V3){.2126f, .7152f, .0722f});
    v = simd_mix(v, (V3){1, 1, 1} * (gray * .5f + .4f * day), (V3){1, 1, 1} * (fog * .8f)), gray = simd_dot(v, (V3){.2126f, .7152f, .0722f});
    v = ((gray + (v - gray) * saturation) * scale - .5f) * contrast + .5f;
    for (int i = 0; i < 3; i++) c[i] = powf(MAX(0, MIN(1, (v[i] - low) / range)), gamma);
  }];
}
@end
