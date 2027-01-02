// Draws a tree of nodes into a Core Graphics context: first all that is to be seen is listed, then it is drawn by its height.
#import "SpriteKit_Private.h"

typedef struct {
  __unsafe_unretained SKNode *node;
  CGT t;
  CGFloat alpha, z;
  int order;
} Item;

double ApxSKAlpha = 1;
UIColor *ApxSKMix(UIColor *a, UIColor *b, double t) {
  CGFloat p[4] = {0}, q[4] = {0};
  [a getRed:p green:p + 1 blue:p + 2 alpha:p + 3];
  [b getRed:q green:q + 1 blue:q + 2 alpha:q + 3];
  for (int i = 0; i < 4; i++) p[i] += (q[i] - p[i]) * t;
  return [UIColor colorWithRed:p[0] green:p[1] blue:p[2] alpha:p[3]];
}
void ApxSKBlend(CGContextRef c, SKBlendMode mode) {
  static const CGBlendMode modes[] = {kCGBlendModeNormal, kCGBlendModePlusLighter, kCGBlendModeDifference, kCGBlendModeMultiply,
                                      kCGBlendModeMultiply, kCGBlendModeScreen, kCGBlendModeCopy, kCGBlendModeMultiply};
  if (mode > 0 && mode <= SKBlendModeMultiplyAlpha) CGContextSetBlendMode(c, modes[mode]);
}
// Core Graphics has no such modes: what is drawn becomes a picture of its own first, then its pixels meet those that are there.
// UNDOCUMENTED: where the source is transparent nothing is doubled. The page of MultiplyAlpha is empty: here all that is there is multiplied by the source's alpha, within its rectangle.
void ApxSKBlended(CGContextRef c, SKBlendMode mode, CGRect area, void (^draw)(CGContextRef)) {
  if (mode != SKBlendModeSubtract && mode != SKBlendModeMultiplyX2 && mode != SKBlendModeMultiplyAlpha) { ApxSKBlend(c, mode), draw(c); return; }
  CGT t = CGContextGetCTM(c);
  uint8_t *there = CGBitmapContextGetData(c);
  CGImageAlphaInfo alpha = CGBitmapContextGetAlphaInfo(c);
  if (!there || CGBitmapContextGetBitsPerPixel(c) != 32 || CGBitmapContextGetBitsPerComponent(c) != 8 || (alpha != kCGImageAlphaPremultipliedLast && alpha != kCGImageAlphaPremultipliedFirst)) {
    apx_gap("SpriteKit: subtracting and doubling blend modes in a context that is no picture are drawn with a similar one");
    ApxSKBlend(c, mode), draw(c);
    return;
  }
  size_t width = CGBitmapContextGetWidth(c), height = CGBitmapContextGetHeight(c), row = CGBitmapContextGetBytesPerRow(c);
  int A = alpha == kCGImageAlphaPremultipliedLast || (CGBitmapContextGetBitmapInfo(c) & kCGBitmapByteOrderMask) == kCGBitmapByteOrder32Little ? 3 : 0;
  CGRect r = CGRectIntersection(CGRectIntegral(CGRectApplyAffineTransform(CGRectIntersection(area, CGContextGetClipBoundingBox(c)), t)), CGRectMake(0, 0, width, height));
  if (CGRectIsNull(r) || CGRectIsEmpty(r)) return;
  size_t w = r.size.width, h = r.size.height, x0 = r.origin.x, y0 = height - (size_t)CGRectGetMaxY(r);
  CGContextRef pictures[2] = {NULL, NULL};  // what is drawn; for the last mode what its rectangle covers
  for (int i = 0; i < (mode == SKBlendModeMultiplyAlpha ? 2 : 1); i++) {
    CGContextRef d = pictures[i] = CGBitmapContextCreate(NULL, w, h, 8, w * 4, CGBitmapContextGetColorSpace(c), CGBitmapContextGetBitmapInfo(c));
    if (!d) continue;
    CGContextTranslateCTM(d, -r.origin.x, -r.origin.y);
    CGContextConcatCTM(d, t);
    if (i) CGContextSetRGBFillColor(d, 1, 1, 1, 1), CGContextFillRect(d, area);
    else CGContextSetAlpha(d, ApxSKAlpha), draw(d);
  }
  const uint8_t *s = pictures[0] ? CGBitmapContextGetData(pictures[0]) : NULL, *covers = pictures[1] ? CGBitmapContextGetData(pictures[1]) : NULL;
  for (size_t y = 0; y < h && s && (covers || mode != SKBlendModeMultiplyAlpha); y++) {
    uint8_t *d = there + (y0 + y) * row + x0 * 4;
    const uint8_t *p = s + y * w * 4;
    for (size_t x = 0; x < w; x++, d += 4, p += 4) {
      int S = p[A], D = d[A];
      if (mode == SKBlendModeMultiplyAlpha) {
        int k = 255 - covers[(y * w + x) * 4 + A] * (255 - S) / 255;
        if (k < 255) for (int i = 0; i < 4; i++) d[i] = d[i] * k / 255;
      } else if (S) for (int i = 0; i < 4; i++) {
        if (i == A) continue;
        d[i] = mode == SKBlendModeSubtract ? MAX(0, d[i] - p[i]) : MIN(D, (d[i] * (255 - S) + 2 * p[i] * d[i] + 127) / 255);
      }
    }
  }
  CGContextRelease(pictures[0]), CGContextRelease(pictures[1]);
}
CGImageRef ApxSKPicture(CGRect area, CGFloat *scale, void (^draw)(CGContextRef)) {
  double most = MAX(area.size.width, area.size.height);
  if (CGRectIsNull(area) || CGRectIsInfinite(area) || !(area.size.width > 0) || !(area.size.height > 0) || !(*scale > 0) || !isfinite(most)) return NULL;
  *scale = MIN(*scale, 4096 / most);
  return ApxSKPictureOf(area, MAX(1, ceil(area.size.width * *scale - 1e-6)), MAX(1, ceil(area.size.height * *scale - 1e-6)), draw);
}
CGImageRef ApxSKPictureOf(CGRect area, size_t w, size_t h, void (^draw)(CGContextRef)) {
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, rgb, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  if (!c) return NULL;
  CGContextScaleCTM(c, w / area.size.width, h / area.size.height);
  CGContextTranslateCTM(c, -area.origin.x, -area.origin.y);
  draw(c);
  CGImageRef image = CGBitmapContextCreateImage(c);
  CGContextRelease(c);
  return image;
}

@implementation ApxSKPixels
+ (ApxSKPixels *)of:(CGImageRef)image {
  CGFloat scale = 1;
  CGRect r = image ? CGRectMake(0, 0, CGImageGetWidth(image), CGImageGetHeight(image)) : CGRectNull;
  ApxSKPixels *p = [self new];
  CGImageRef plain = ApxSKPicture(r, &scale, ^(CGContextRef c) {
    CGContextDrawImage(c, r, image);
    size_t row = CGBitmapContextGetBytesPerRow(c), h = CGBitmapContextGetHeight(c);
    if (!CGBitmapContextGetData(c)) return;
    p->_w = (int)CGBitmapContextGetWidth(c), p->_h = (int)h, p->_row = row;
    p->_data = [NSData dataWithBytes:CGBitmapContextGetData(c) length:row * h];
    p->_p = p->_data.bytes;
  });
  CGImageRelease(plain);
  return p->_p ? p : nil;
}
@end

static void list(SKNode *n, CGT t, CGFloat alpha, CGFloat z, NSMutableData *all, CGRect clip) {
  if (n.hidden) return;
  alpha *= n.alpha;
  if (alpha <= 0.001 || all.length / sizeof(Item) > 200000) return;
  t = CGAffineTransformConcat(ApxSKLocal(n), t);
  z += n.zPosition;
  CGRect own = [n _apxReach];
  if (!CGRectIsNull(own) && CGRectIntersectsRect(CGRectApplyAffineTransform(own, t), clip)) {
    Item i = {n, t, alpha, z, (int)(all.length / sizeof(Item))};
    [all appendBytes:&i length:sizeof i];
  }
  if ([n _apxIsGroup]) return;
  for (SKNode *c in n.children) list(c, t, alpha, z, all, clip);
}
static int byHeight(const void *a, const void *b) {
  const Item *p = a, *q = b;
  return p->z < q->z ? -1 : p->z > q->z ? 1 : p->order - q->order;
}
int ApxSKDrawNodes(NSArray<SKNode *> *nodes, CGContextRef c, CGFloat alpha) {
  NSMutableData *all = [NSMutableData new];
  CGRect clip = CGContextGetClipBoundingBox(c);
  for (SKNode *n in nodes) list(n, CGAffineTransformIdentity, alpha, 0, all, clip);
  Item *items = all.mutableBytes;
  int count = (int)(all.length / sizeof(Item));
  BOOL sorted = YES;
  for (int i = 1; i < count && sorted; i++) sorted = items[i].z >= items[i - 1].z;
  if (!sorted) qsort(items, count, sizeof(Item), byHeight);
  for (int i = 0; i < count; i++) {
    CGContextSaveGState(c);
    CGContextConcatCTM(c, items[i].t);
    CGContextSetAlpha(c, ApxSKAlpha = items[i].alpha);
    SKNode *n = items[i].node;
    if ([n isKindOfClass:SKEmitterNode.class]) [n _apxDraw:c];  // blends each particle
    else ApxSKBlended(c, n._apxBlend, [n _apxReach], ^(CGContextRef d) { [n _apxDraw:d]; });
    CGContextRestoreGState(c);
  }
  return count;
}
int ApxSKDrawChildren(SKNode *node, CGContextRef c, CGFloat alpha) { return ApxSKDrawNodes(node.children, c, alpha); }

// ---- Groups: what is below them is drawn together ----
// What the children fill, as far as it is seen.
static CGRect seen(SKNode *n, CGContextRef c) {
  CGRect all = CGRectNull;
  for (SKNode *k in n.children) {
    CGRect r = [k calculateAccumulatedFrame];
    if (r.size.width && r.size.height) all = CGRectUnion(all, r);
  }
  return c ? CGRectIntersection(all, CGContextGetClipBoundingBox(c)) : all;
}
CGFloat ApxSKScale(CGContextRef c) {
  CGT t = CGContextGetCTM(c);
  return MAX(hypot(t.a, t.b), hypot(t.c, t.d));
}

@implementation SKEffectNode
@synthesize warpGeometry = _warpGeometry, subdivisionLevels = _subdivisionLevels;
+ (NSArray *)_apxKeys { return [@[@"shouldEnableEffects", @"shouldCenterFilter", @"shouldRasterize", @"blendMode", @"shader", @"warpGeometry", @"subdivisionLevels"] arrayByAddingObjectsFromArray:[super _apxKeys]]; }
- (instancetype)init {
  if ((self = [super init])) _shouldCenterFilter = YES, _subdivisionLevels = 3;
  return self;
}
- (void)setFilter:(CIFilter *)filter { _filter = filter, CHANGED(); }
- (void)setShouldEnableEffects:(BOOL)on { _shouldEnableEffects = on, CHANGED(); }
- (void)setBlendMode:(SKBlendMode)mode { _blendMode = mode, CHANGED(); }
- (void)setShader:(SKShader *)shader {
  _shader = shader, CHANGED();
}
- (void)setWarpGeometry:(SKWarpGeometry *)warp { _warpGeometry = warp, CHANGED(); }
- (void)setSubdivisionLevels:(NSInteger)levels { _subdivisionLevels = levels, CHANGED(); }
- (SKBlendMode)_apxBlend { return _blendMode; }
- (BOOL)_apxIsGroup { return _shouldEnableEffects || _blendMode != SKBlendModeAlpha || _shader || _warpGeometry; }
- (CGRect)_apxReach { return ApxSKWarpedArea([self _apxBounds], _warpGeometry); }
- (CGRect)_apxBounds {
  if (!self._apxIsGroup) return CGRectNull;
  CGRect r = seen(self, NULL);
  return _filter && !CGRectIsNull(r) ? CGRectInset(r, -100, -100) : r;  // a blur reaches beyond it
}
- (CGRect)calculateAccumulatedFrame { return CGRectApplyAffineTransform(CGRectIsNull(seen(self, NULL)) ? CGRectZero : seen(self, NULL), ApxSKLocal(self)); }
- (void)_apxDraw:(CGContextRef)c { [self _apxDrawGroup:c with:nil]; }
// `other` fills what the filter calls its background or target, if it has one.
- (void)_apxDrawGroup:(CGContextRef)c with:(CIImage *)other {
  // A shader and a warp speak of the whole: nothing may be cut off for them.
  CGRect area = _shader || _warpGeometry ? seen(self, NULL) : CGRectIntersection(seen(self, NULL), CGRectInset(CGContextGetClipBoundingBox(c), -100, -100));
  if (CGRectIsNull(area) || CGRectIsEmpty(area)) return;
  CGFloat scale = ApxSKScale(c), above = ApxSKAlpha;
  CGImageRef picture = ApxSKPicture(area, &scale, ^(CGContextRef d) { ApxSKDrawChildren(self, d, 1); });
  if (!picture) return;
  CIFilter *filter = _shouldEnableEffects ? _filter : nil;
  if (filter) {
    static CIContext *context;
    if (!context) context = [CIContext contextWithOptions:nil];
    CGRect whole = CGRectMake(0, 0, CGImageGetWidth(picture), CGImageGetHeight(picture));
    [filter setValue:[CIImage imageWithCGImage:picture] forKey:kCIInputImageKey];
    if (_shouldCenterFilter && [filter.inputKeys containsObject:kCIInputCenterKey])
      [filter setValue:[CIVector vectorWithX:whole.size.width / 2 Y:whole.size.height / 2] forKey:kCIInputCenterKey];
    CIImage *out = filter.outputImage;
    CGRect extent = CGRectIntersection(out.extent, CGRectInset(whole, -100 * scale, -100 * scale));
    CGImageRef after = out && !CGRectIsEmpty(extent) ? [context createCGImage:out fromRect:extent] : NULL;
    if (after) {
      CGImageRelease(picture);
      picture = after;
      area = CGRectMake(area.origin.x + extent.origin.x / scale, area.origin.y + extent.origin.y / scale, extent.size.width / scale, extent.size.height / scale);
    }
  }
  if (_shader) {
    __attribute__((objc_precise_lifetime)) ApxSKPixels *pixels = [ApxSKPixels of:picture];
    ApxSKPaint paint = {.area = area, .texture = pixels, .mix = {1, 1, 1, 1}, .alpha = above};
    if (_warpGeometry) {  // shaded first, then warped
      CGImageRef after = ApxSKPicture(area, &scale, ^(CGContextRef d) {
        ApxSKPaint whole = paint;
        whole.alpha = 1;
        if (!ApxSKShade(d, self->_shader, self, &whole)) CGContextDrawImage(d, area, picture);
      });
      if (after) CGImageRelease(picture), picture = after;
    } else if (ApxSKShade(c, _shader, self, &paint)) {
      CGImageRelease(picture);
      return;
    }
  }
  if (_warpGeometry) ApxSKWarp(c, area, picture, _warpGeometry, _subdivisionLevels, NO);
  else CGContextDrawImage(c, area, picture);
  CGImageRelease(picture);
}
@end

@implementation SKCropNode
- (id)copyWithZone:(NSZone *)zone {
  SKCropNode *n = [super copyWithZone:zone];
  n.maskNode = [_maskNode copy];
  return n;
}
- (void)setMaskNode:(SKNode *)mask { _maskNode = mask, CHANGED(); }
- (BOOL)_apxIsGroup { return _maskNode != nil; }
- (CGRect)_apxArea { return CGRectIntersection(seen(self, NULL), [_maskNode calculateAccumulatedFrame]); }
- (CGRect)_apxBounds { return _maskNode ? [self _apxArea] : CGRectNull; }
- (CGRect)calculateAccumulatedFrame {
  if (!_maskNode) return [super calculateAccumulatedFrame];
  CGRect r = [self _apxArea];
  return CGRectApplyAffineTransform(CGRectIsNull(r) ? CGRectZero : r, ApxSKLocal(self));
}
// A pixel is seen where the mask covers at least 0.05 of it, as documented.
- (void)_apxDraw:(CGContextRef)c {
  CGRect area = CGRectIntersection([self _apxArea], CGContextGetClipBoundingBox(c));
  if (CGRectIsNull(area) || CGRectIsEmpty(area)) return;
  CGFloat scale = ApxSKScale(c);
  CGImageRef mask = ApxSKPicture(area, &scale, ^(CGContextRef d) { ApxSKDrawNodes(@[self->_maskNode], d, 1); });
  if (!mask) return;
  NSData *covers = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(mask)));
  size_t row = CGImageGetBytesPerRow(mask);
  CGImageRelease(mask);
  CGImageRef picture = ApxSKPicture(area, &scale, ^(CGContextRef d) {
    ApxSKDrawChildren(self, d, 1);
    uint8_t *to = CGBitmapContextGetData(d);
    const uint8_t *from = covers.bytes;
    size_t w = CGBitmapContextGetWidth(d), h = CGBitmapContextGetHeight(d), stride = CGBitmapContextGetBytesPerRow(d);
    if (!to || covers.length < row * h || row < w * 4) return;
    for (size_t y = 0; y < h; y++)
      for (size_t x = 0; x < w; x++) if (from[y * row + x * 4 + 3] < 13) memset(to + y * stride + x * 4, 0, 4);
  });
  if (picture) CGContextDrawImage(c, area, picture);
  CGImageRelease(picture);
}
@end
