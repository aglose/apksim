// Pictures for sprites. A texture may be a part of another one, whose pixels it then shares.
#import "SpriteKit_Private.h"

@implementation SKTexture {
 @package
  CGImageRef _image;  // of this part
  CGSize _size;
  CGRect _rect;
  CGImageRef _tinted;  // the last one, and with what
  uint32_t _tint;
  ApxSKPixels *_pixels4;  // of the image
  CGImageRef _of;  // not retained: which image that was
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_apxInit:(CGImageRef)image size:(CGSize)size __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _image = CGImageRetain(image);
    _size = size;
    _rect = CGRectMake(0, 0, 1, 1);
    _filteringMode = SKTextureFilteringLinear;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  UIImage *image = [UIImage imageWithData:[coder decodeObjectOfClass:NSData.class forKey:@"png"] ?: NSData.data];
  if ((self = [self _apxInit:image.CGImage size:[coder decodeCGSizeForKey:@"size"]])) _filteringMode = [coder decodeIntegerForKey:@"filteringMode"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  if (self.CGImage) [coder encodeObject:UIImagePNGRepresentation([UIImage imageWithCGImage:self.CGImage]) forKey:@"png"];
  [coder encodeCGSize:_size forKey:@"size"];
  [coder encodeInteger:_filteringMode forKey:@"filteringMode"];
}
- (id)copyWithZone:(NSZone *)zone {
  SKTexture *t = [[SKTexture alloc] _apxInit:self.CGImage size:_size];
  t.filteringMode = _filteringMode;
  t->_rect = _rect;
  return t;
}
- (void)dealloc {
  CGImageRelease(_image);
  CGImageRelease(_tinted);
}
+ (instancetype)textureWithCGImage:(CGImageRef)image {
  return [[self alloc] _apxInit:image size:image ? CGSizeMake(CGImageGetWidth(image), CGImageGetHeight(image)) : CGSizeZero];
}
+ (instancetype)textureWithImage:(UIImage *)image {
  if (image.imageOrientation != UIImageOrientationUp) {  // the pixels as they are seen
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
    f.scale = image.scale;
    UIImage *turned = image;
    image = [[[UIGraphicsImageRenderer alloc] initWithSize:image.size format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) { [turned drawAtPoint:CGPointZero]; }];
  }
  return [[self alloc] _apxInit:image.CGImage size:image.size];
}
// A name without a picture gives a placeholder, as documented. UNDOCUMENTED: what it looks like.
+ (instancetype)textureWithImageNamed:(NSString *)name {
  UIImage *image = [UIImage imageNamed:name];
  if (image) return [self textureWithImage:image];
  NSLog(@"SKTexture: Error loading image resource: \"%@\"", name);
  CGFloat scale = 1;
  CGImageRef cross = ApxSKPicture(CGRectMake(0, 0, 64, 64), &scale, ^(CGContextRef c) {
    CGContextSetFillColorWithColor(c, UIColor.whiteColor.CGColor);
    CGContextFillRect(c, CGRectMake(0, 0, 64, 64));
    CGContextSetStrokeColorWithColor(c, UIColor.redColor.CGColor);
    CGContextSetLineWidth(c, 6);
    CGContextStrokeRect(c, CGRectMake(0, 0, 64, 64));
    CGContextMoveToPoint(c, 0, 0), CGContextAddLineToPoint(c, 64, 64), CGContextMoveToPoint(c, 64, 0), CGContextAddLineToPoint(c, 0, 64);
    CGContextStrokePath(c);
  });
  SKTexture *t = [self textureWithCGImage:cross];
  CGImageRelease(cross);
  return t;
}
+ (instancetype)textureWithRect:(CGRect)r inTexture:(SKTexture *)whole {
  CGImageRef image = whole.CGImage;
  r = CGRectIntersection(r, CGRectMake(0, 0, 1, 1));
  if (!image || CGRectIsNull(r)) return [[self alloc] _apxInit:NULL size:CGSizeZero];
  double w = CGImageGetWidth(image), h = CGImageGetHeight(image);
  CGImageRef part = CGImageCreateWithImageInRect(image, CGRectMake(round(r.origin.x * w), round((1 - CGRectGetMaxY(r)) * h), round(r.size.width * w), round(r.size.height * h)));
  SKTexture *t = [[self alloc] _apxInit:part size:CGSizeMake(whole.size.width * r.size.width, whole.size.height * r.size.height)];
  CGImageRelease(part);
  CGRect in = whole.textureRect;
  t->_rect = CGRectMake(in.origin.x + r.origin.x * in.size.width, in.origin.y + r.origin.y * in.size.height, r.size.width * in.size.width, r.size.height * in.size.height);
  t.filteringMode = whole.filteringMode;
  return t;
}
// Pixels of four bytes, premultiplied. UNDOCUMENTED: the first row is the lowest one, unless they are flipped.
static CGImageRef fromPixels(NSData *data, CGSize size, size_t row, BOOL topFirst) {
  long w = size.width, h = size.height;
  if (!row) row = w * 4;
  if (w <= 0 || h <= 0 || w > 16384 || h > 16384 || row < w * 4 || data.length < row * (h - 1) + w * 4) return NULL;
  NSMutableData *copy = [NSMutableData dataWithLength:w * 4 * h];
  for (long y = 0; y < h; y++) memcpy(copy.mutableBytes + y * w * 4, data.bytes + (topFirst ? y : h - 1 - y) * row, w * 4);
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)copy);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGImageRef image = CGImageCreate(w, h, 8, 32, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast, from, NULL, true, kCGRenderingIntentDefault);
  CGColorSpaceRelease(rgb);
  CGDataProviderRelease(from);
  return image;
}
static SKTexture *made(Class class, CGImageRef image) {
  SKTexture *t = [class textureWithCGImage:image];
  CGImageRelease(image);
  return t;
}
+ (instancetype)textureWithData:(NSData *)data size:(CGSize)size { return made(self, fromPixels(data, size, 0, NO)); }
+ (instancetype)textureWithData:(NSData *)data size:(CGSize)size flipped:(BOOL)flipped { return made(self, fromPixels(data, size, 0, flipped)); }
+ (instancetype)textureWithData:(NSData *)data size:(CGSize)size rowLength:(unsigned)row alignment:(unsigned)alignment {
  size_t bytes = (size_t)(row ?: (unsigned)size.width) * 4;
  if (alignment > 1 && alignment <= 4096) bytes = (bytes + alignment - 1) / alignment * alignment;
  return made(self, fromPixels(data, size, bytes, NO));
}
- (instancetype)textureByApplyingCIFilter:(CIFilter *)filter {
  if (!self.CGImage) return self;
  CIImage *in = [CIImage imageWithCGImage:self.CGImage];
  [filter setValue:in forKey:kCIInputImageKey];
  CIImage *out = filter.outputImage;
  CGRect r = CGRectIsInfinite(out.extent) ? in.extent : out.extent;
  CGImageRef image = out ? [[CIContext contextWithOptions:nil] createCGImage:out fromRect:r] : NULL;
  if (!image) return self;
  double scale = _size.width / MAX(1, CGImageGetWidth(self.CGImage));
  SKTexture *t = [[SKTexture alloc] _apxInit:image size:CGSizeMake(r.size.width * scale, r.size.height * scale)];
  CGImageRelease(image);
  return t;
}

// ---- Made from numbers ----
// Smooth noise: random values on a grid, four times finer each time and half as strong; from 0 to 1.
static uint32_t mix(uint32_t x, uint32_t y, uint32_t seed) {
  uint32_t h = x * 374761393u + y * 668265263u + seed * 2246822519u;
  h = (h ^ h >> 13) * 1274126177u;
  return h ^ h >> 16;
}
static double noiseAt(double x, double y, uint32_t seed, double smoothness) {
  double all = 0, sum = 0, weight = 1, step = 1 + 63 * fmax(0, fmin(1, smoothness));
  for (int octave = 0; octave < 4; octave++, step /= 2, weight *= 0.5) {
    double fx = x / step, fy = y / step, ix = floor(fx), iy = floor(fy), u = fx - ix, v = fy - iy, k[4];
    for (int i = 0; i < 4; i++) k[i] = mix((int32_t)ix + (i & 1), (int32_t)iy + (i >> 1), seed + octave) / (double)UINT32_MAX;
    u = u * u * (3 - 2 * u), v = v * v * (3 - 2 * v);
    sum += weight * ((k[0] * (1 - u) + k[1] * u) * (1 - v) + (k[2] * (1 - u) + k[3] * u) * v), all += weight;
    if (step <= 1) break;
  }
  return sum / all;
}
static SKTexture *noise(Class class, double smoothness, CGSize size, BOOL gray, BOOL vector) {
  long w = MIN(MAX(size.width, 1), 4096), h = MIN(MAX(size.height, 1), 4096);
  NSMutableData *data = [NSMutableData dataWithLength:w * h * 4];
  uint8_t *p = data.mutableBytes;
  uint32_t seed = arc4random();
  for (long y = 0; y < h; y++)
    for (long x = 0; x < w; x++, p += 4) {
      for (int i = 0; i < 3; i++) p[i] = gray && i ? p[0] : (uint8_t)(255 * noiseAt(x, y, seed + 100 * i, smoothness));
      if (vector) p[2] = 128;
      p[3] = 255;
    }
  return made(class, fromPixels(data, CGSizeMake(w, h), 0, NO));
}
+ (instancetype)textureNoiseWithSmoothness:(CGFloat)smoothness size:(CGSize)size grayscale:(BOOL)gray { return noise(self, smoothness, size, gray, NO); }
+ (instancetype)textureVectorNoiseWithSmoothness:(CGFloat)smoothness size:(CGSize)size { return noise(self, smoothness, size, NO, YES); }
// How steep the brightness is becomes the direction that a surface there would face: red to the right, green up, blue to the viewer.
- (instancetype)textureByGeneratingNormalMapWithSmoothness:(CGFloat)smoothness contrast:(CGFloat)contrast {
  CGImageRef image = self.CGImage;
  if (!image) return self;
  CGFloat scale = 1;
  CGImageRef plain = ApxSKPicture(CGRectMake(0, 0, CGImageGetWidth(image), CGImageGetHeight(image)), &scale, ^(CGContextRef c) {
    CGContextDrawImage(c, CGContextGetClipBoundingBox(c), image);
    size_t w = CGBitmapContextGetWidth(c), h = CGBitmapContextGetHeight(c), row = CGBitmapContextGetBytesPerRow(c);
    uint8_t *p = CGBitmapContextGetData(c);
    float *light = p ? malloc(w * h * sizeof(float)) : NULL;
    if (!light) return;
    for (size_t y = 0; y < h; y++) for (size_t x = 0; x < w; x++) light[y * w + x] = (p[y * row + x * 4] + p[y * row + x * 4 + 1] + p[y * row + x * 4 + 2]) / 765.f;
    long d = 1 + lround(4 * MAX(0, MIN(1, smoothness)));
    for (long y = 0; y < (long)h; y++)
      for (long x = 0; x < (long)w; x++) {
        float dx = light[y * w + MIN(x + d, (long)w - 1)] - light[y * w + MAX(x - d, 0)], dy = light[MAX(y - d, 0) * w + x] - light[MIN(y + d, (long)h - 1) * w + x];
        float nx = -dx * contrast * 4, ny = -dy * contrast * 4, l = sqrtf(nx * nx + ny * ny + 1);
        uint8_t *q = p + y * row + x * 4;
        q[0] = 127.5f + 127.5f * nx / l, q[1] = 127.5f + 127.5f * ny / l, q[2] = 127.5f + 127.5f / l, q[3] = 255;
      }
    free(light);
  });
  SKTexture *t = [[SKTexture alloc] _apxInit:plain size:_size];
  CGImageRelease(plain);
  return t;
}
- (instancetype)textureByGeneratingNormalMap { return [self textureByGeneratingNormalMapWithSmoothness:0 contrast:1]; }

- (CGSize)size { return _size; }
- (CGRect)textureRect { return _rect; }
- (CGImageRef)CGImage { return _image; }
- (ApxSKPixels *)_apxTexels {
  CGImageRef image = self.CGImage;
  if (!image) return nil;
  if (_of != image || !_pixels4) _pixels4 = [ApxSKPixels of:image], _of = image;
  return _pixels4;
}
// Each channel times the colour's, as far as the factor says.
- (CGImageRef)_apxTinted:(UIColor *)color by:(CGFloat)factor {
  CGImageRef image = self.CGImage;
  CGFloat k[4] = {1, 1, 1, 1};
  if (factor <= 0 || !image) return image;
  [color getRed:k green:k + 1 blue:k + 2 alpha:k + 3];
  struct { uint32_t of[3]; } by;
  uint32_t key = 0;
  for (int i = 0; i < 3; i++) by.of[i] = (uint32_t)lround(255 * MAX(0, MIN(1, 1 + (k[i] - 1) * factor))), key = key << 8 | by.of[i];
  if (key == 0xffffff) return image;
  if (_tinted && _tint == key) return _tinted;
  CGFloat scale = 1;
  CGImageRef next = ApxSKPicture(CGRectMake(0, 0, CGImageGetWidth(image), CGImageGetHeight(image)), &scale, ^(CGContextRef c) {
    CGContextDrawImage(c, CGContextGetClipBoundingBox(c), image);
    size_t w = CGBitmapContextGetWidth(c), h = CGBitmapContextGetHeight(c), row = CGBitmapContextGetBytesPerRow(c);
    uint8_t *p = CGBitmapContextGetData(c);
    for (size_t y = 0; p && y < h; y++)
      for (uint8_t *q = p + y * row, *end = q + w * 4; q < end; q += 4)
        for (int i = 0; i < 3; i++) q[i] = (q[i] * by.of[i] + 127) / 255;
  });
  if (!next) return image;
  CGImageRelease(_tinted);
  _tinted = next, _tint = key;
  return next;
}
- (void)preloadWithCompletionHandler:(void (^)(void))done { [SKTexture preloadTextures:@[self] withCompletionHandler:done]; }
+ (void)preloadTextures:(NSArray<SKTexture *> *)textures withCompletionHandler:(void (^)(void))done { if (done) dispatch_async(dispatch_get_main_queue(), done); }
@end

@implementation SKMutableTexture {
  NSMutableData *_pixels;
}
- (instancetype)initWithSize:(CGSize)size { return [self initWithSize:size pixelFormat:kCVPixelFormatType_32RGBA]; }
- (instancetype)initWithSize:(CGSize)size pixelFormat:(int)format {
  size = CGSizeMake(MIN(MAX(1, floor(size.width)), 8192), MIN(MAX(1, floor(size.height)), 8192));
  if (format != kCVPixelFormatType_32RGBA) apx_gap("SpriteKit: a texture that can be changed has pixels of four bytes only");
  if ((self = [super _apxInit:NULL size:size])) _pixels = [NSMutableData dataWithLength:(size_t)size.width * (size_t)size.height * 4];
  return self;
}
+ (instancetype)mutableTextureWithSize:(CGSize)size { return [[self alloc] initWithSize:size]; }
- (void)modifyPixelDataWithBlock:(void (^)(void *, size_t))block {
  dispatch_block_t change = ^{
    if (block) block(self->_pixels.mutableBytes, self->_pixels.length);
    CGImageRelease(self->_image);
    CGImageRelease(self->_tinted);
    self->_image = self->_tinted = NULL, self->_pixels4 = nil;
    CHANGED();
  };
  if (NSThread.isMainThread) change();
  else dispatch_async(dispatch_get_main_queue(), change);
}
- (CGImageRef)CGImage {
  if (!_image) _image = fromPixels(_pixels, _size, 0, NO);
  return _image;
}
@end

// ---- Atlases: a folder NAME.atlas in the bundle, a sprite atlas of an asset catalog, or pictures that the app gives ----
@implementation SKTextureAtlas {
  NSDictionary<NSString *, id> *_given;  // SKTexture, UIImage or a path
  NSMutableDictionary<NSString *, SKTexture *> *_made;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
+ (instancetype)atlasWithDictionary:(NSDictionary<NSString *, id> *)given {
  SKTextureAtlas *a = [self new];
  a->_given = [given copy];
  a->_made = [NSMutableDictionary new];
  return a;
}
static NSString *bare(NSString *file) {  // without the ending, the scale and the kind of device
  NSString *name = file.stringByDeletingPathExtension;
  for (NSString *end in @[@"~iphone", @"~ipad", @"@2x", @"@3x"]) if ([name hasSuffix:end]) name = [name substringToIndex:name.length - end.length];
  return name;
}
+ (instancetype)atlasNamed:(NSString *)name {
  NSString *folder = [NSBundle.mainBundle pathForResource:name ofType:@"atlas"];
  if (!folder && [NSBundle.mainBundle pathForResource:name ofType:@"atlasc"]) apx_gap("SpriteKit: compiled atlases (.atlasc) are not read");
  NSMutableDictionary *given = [NSMutableDictionary new];
  for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder ?: @"" error:NULL]) {
    NSString *path = [folder stringByAppendingPathComponent:bare(file)];
    if (file.pathExtension.length && ![file.pathExtension isEqual:@"plist"]) given[bare(file)] = [path stringByAppendingPathExtension:file.pathExtension];
  }
  return [self atlasWithDictionary:given];
}
- (NSArray *)textureNames { return [_given.allKeys sortedArrayUsingSelector:@selector(compare:)]; }
- (SKTexture *)textureNamed:(NSString *)name {
  SKTexture *t = _made[name] ?: _made[bare(name)];
  if (t) return t;
  id v = _given[name] ?: _given[bare(name)];
  if ([v isKindOfClass:NSString.class]) v = [UIImage imageWithContentsOfFile:v];
  else if ([v isKindOfClass:NSURL.class]) v = [UIImage imageWithContentsOfFile:[v path]];
  t = [v isKindOfClass:SKTexture.class] ? v : [v isKindOfClass:UIImage.class] ? [SKTexture textureWithImage:v] : [SKTexture textureWithImageNamed:name];
  _made[name] = t;
  return t;
}
- (void)preloadWithCompletionHandler:(void (^)(void))done { if (done) dispatch_async(dispatch_get_main_queue(), done); }
+ (void)preloadTextureAtlases:(NSArray<SKTextureAtlas *> *)atlases withCompletionHandler:(void (^)(void))done { if (done) dispatch_async(dispatch_get_main_queue(), done); }
+ (void)preloadTextureAtlasesNamed:(NSArray<NSString *> *)names withCompletionHandler:(void (^)(NSError *, NSArray<SKTextureAtlas *> *))done {
  NSMutableArray *all = [NSMutableArray new];
  for (NSString *n in names) [all addObject:[self atlasNamed:n]];
  if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(nil, all); });
}
@end
