#import "GAPhotoRenderer.h"
#import "GAPhotoLibrary.h"

typedef struct { uint32_t state; } GARandom;

static CGFloat GANext(GARandom *random, CGFloat from, CGFloat to) {
  random->state = random->state * 1664525u + 1013904223u;
  return from + (to - from) * (random->state >> 8) / (CGFloat)0xFFFFFF;
}

static void GAFill(CGContextRef ctx, CGFloat r, CGFloat g, CGFloat b, CGRect rect) {
  CGContextSetRGBFillColor(ctx, r / 255, g / 255, b / 255, 1);
  CGContextFillRect(ctx, rect);
}

static void GADrawGradient(CGContextRef ctx, NSArray<UIColor *> *colors, const CGFloat *stops, CGPoint from, CGPoint to) {
  NSMutableArray *refs = [NSMutableArray array];
  for (UIColor *color in colors) [refs addObject:(__bridge id)color.CGColor];
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)refs, stops);
  CGContextDrawLinearGradient(ctx, gradient, from, to, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
  CGGradientRelease(gradient);
  CGColorSpaceRelease(space);
}

static UIColor *GAColor(CGFloat hue, CGFloat saturation, CGFloat brightness) {
  return [UIColor colorWithHue:hue - floor(hue) saturation:saturation brightness:brightness alpha:1];
}

@implementation GAPhotoRenderer

+ (UIGraphicsImageRenderer *)rendererForSize:(CGSize)size scale:(CGFloat)scale {
  UIGraphicsImageRendererFormat *format = [[UIGraphicsImageRendererFormat alloc] init];
  format.scale = scale;
  format.opaque = YES;
  format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
  return [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
}

+ (UIImage *)imageOfPhoto:(GAPhoto *)photo {
  CGSize size = photo.pixelSize;
  return [[self rendererForSize:size scale:1] imageWithActions:^(UIGraphicsImageRendererContext *renderer) {
    CGContextRef ctx = renderer.CGContext;
    switch (photo.kind) {
      case GAPhotoKindBars: [self drawBarsIn:ctx size:size]; break;
      case GAPhotoKindBlend: [self drawBlendModesIn:ctx size:size]; break;
      case GAPhotoKindClip: [self drawClipsIn:ctx size:size]; break;
      case GAPhotoKindDunes: [self drawDunesIn:ctx size:size seed:photo.seed]; break;
      case GAPhotoKindHarbour: [self drawHarbourIn:ctx size:size seed:photo.seed]; break;
      case GAPhotoKindAurora: [self drawAuroraIn:ctx size:size seed:photo.seed]; break;
    }
    if (photo.kind >= GAPhotoKindDunes) [self drawCaption:photo.title size:size];
  }];
}

+ (UIImage *)thumbnailOfImage:(UIImage *)image side:(CGFloat)side scale:(CGFloat)scale {
  return [[self rendererForSize:CGSizeMake(side, side) scale:scale] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
    CGFloat factor = side / MIN(image.size.width, image.size.height);
    CGSize fill = CGSizeMake(image.size.width * factor, image.size.height * factor);
    CGContextSetInterpolationQuality(ctx.CGContext, kCGInterpolationHigh);
    [image drawInRect:CGRectMake((side - fill.width) / 2, (side - fill.height) / 2, fill.width, fill.height)];
  }];
}

#pragma mark - Charts

+ (void)drawBarsIn:(CGContextRef)ctx size:(CGSize)size {
  static const CGFloat bars[8][3] = {{191, 191, 191}, {191, 191, 0}, {0, 191, 191}, {0, 191, 0},
                                     {191, 0, 191},   {191, 0, 0},   {0, 0, 191},   {16, 16, 16}};
  CGFloat width = size.width / 8, height = size.height * 0.75;
  for (int i = 0; i < 8; i++) {
    GAFill(ctx, bars[i][0], bars[i][1], bars[i][2], CGRectMake(i * width, 0, width, height));
    CGFloat grey = i * 36;
    GAFill(ctx, grey, grey, grey, CGRectMake(i * width, height, width, size.height - height));
  }
}

+ (void)drawBlendModesIn:(CGContextRef)ctx size:(CGSize)size {
  static const CGBlendMode modes[8] = {kCGBlendModeNormal,  kCGBlendModeMultiply, kCGBlendModeScreen,     kCGBlendModeOverlay,
                                       kCGBlendModeDarken,  kCGBlendModeLighten,  kCGBlendModeDifference, kCGBlendModePlusLighter};
  GAFill(ctx, 204, 102, 51, CGRectMake(0, 0, size.width, size.height));
  CGFloat width = size.width / 4, height = size.height / 2;
  for (int i = 0; i < 8; i++) {
    CGContextSaveGState(ctx);
    CGContextSetBlendMode(ctx, modes[i]);
    GAFill(ctx, 51, 153, 204, CGRectInset(CGRectMake(i % 4 * width, i / 4 * height, width, height), 20, 20));
    CGContextRestoreGState(ctx);
  }
}

+ (void)drawClipsIn:(CGContextRef)ctx size:(CGSize)size {
  GAFill(ctx, 255, 255, 255, CGRectMake(0, 0, size.width, size.height));
  CGPoint left = CGPointMake(size.width / 4, size.height / 2), right = CGPointMake(size.width * 3 / 4, size.height / 2);

  // A ring: the inner circle is out by the even-odd rule. Stripes through it.
  CGContextSaveGState(ctx);
  CGContextAddEllipseInRect(ctx, CGRectMake(left.x - 140, left.y - 140, 280, 280));
  CGContextAddEllipseInRect(ctx, CGRectMake(left.x - 60, left.y - 60, 120, 120));
  CGContextEOClip(ctx);
  GAFill(ctx, 0, 90, 200, CGRectMake(0, 0, size.width / 2, size.height));
  CGContextClipToRect(ctx, CGRectMake(0, left.y, size.width / 2, size.height / 2));
  GAFill(ctx, 250, 190, 20, CGRectMake(0, 0, size.width / 2, size.height));
  CGContextRestoreGState(ctx);

  // Squares, each turned by 45 degrees and smaller than the one before.
  CGContextSaveGState(ctx);
  CGContextTranslateCTM(ctx, right.x, right.y);
  static const CGFloat colors[4][3] = {{220, 40, 60}, {255, 255, 255}, {40, 160, 90}, {20, 20, 20}};
  for (int i = 0; i < 4; i++) {
    GAFill(ctx, colors[i][0], colors[i][1], colors[i][2], CGRectMake(-140, -140, 280, 280));
    CGContextRotateCTM(ctx, M_PI_4);
    CGContextScaleCTM(ctx, M_SQRT1_2, M_SQRT1_2);
  }
  CGContextRestoreGState(ctx);

  // A dashed frame, after everything above was undone.
  const CGFloat dashes[] = {24, 12};
  CGContextSetLineDash(ctx, 0, dashes, 2);
  CGContextSetLineWidth(ctx, 6);
  CGContextSetRGBStrokeColor(ctx, 0.3, 0.3, 0.3, 1);
  CGContextStrokeRect(ctx, CGRectInset(CGRectMake(0, 0, size.width, size.height), 12, 12));
}

#pragma mark - Scenes

+ (void)drawDunesIn:(CGContextRef)ctx size:(CGSize)size seed:(uint32_t)seed {
  GARandom random = {seed};
  CGFloat hue = GANext(&random, 0.02, 0.14);
  const CGFloat stops[] = {0, 0.6, 1};
  GADrawGradient(ctx, @[ GAColor(hue + 0.55, 0.5, 0.75), GAColor(hue, 0.35, 1), GAColor(hue, 0.5, 1) ], stops, CGPointZero,
                 CGPointMake(0, size.height));

  // The sun: a radial gradient that ends in nothing.
  CGPoint sun = CGPointMake(GANext(&random, 0.2, 0.8) * size.width, GANext(&random, 0.2, 0.45) * size.height);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  const CGFloat glow[] = {1, 1, 0.9, 1, 1, 0.95, 0.7, 0.6, 1, 0.9, 0.6, 0};
  const CGFloat rings[] = {0, 0.3, 1};
  CGGradientRef gradient = CGGradientCreateWithColorComponents(space, glow, rings, 3);
  CGContextDrawRadialGradient(ctx, gradient, sun, 18, sun, 150, kCGGradientDrawsBeforeStartLocation);
  CGGradientRelease(gradient);
  CGColorSpaceRelease(space);

  for (int layer = 0; layer < 4; layer++) {
    CGFloat base = size.height * (0.55 + 0.12 * layer);
    UIBezierPath *dune = [UIBezierPath bezierPath];
    [dune moveToPoint:CGPointMake(0, size.height)];
    [dune addLineToPoint:CGPointMake(0, base + GANext(&random, -20, 20))];
    for (CGFloat x = 0; x < size.width; x += size.width / 3) {
      CGFloat third = size.width / 9;
      [dune addCurveToPoint:CGPointMake(x + 3 * third, base + GANext(&random, -30, 30))
              controlPoint1:CGPointMake(x + third, base + GANext(&random, -70, 0))
              controlPoint2:CGPointMake(x + 2 * third, base + GANext(&random, 0, 50))];
    }
    [dune addLineToPoint:CGPointMake(size.width, size.height)];
    [dune closePath];
    [GAColor(hue, 0.45 + 0.12 * layer, 0.95 - 0.17 * layer) setFill];
    [dune fill];
  }
}

+ (void)drawHarbourIn:(CGContextRef)ctx size:(CGSize)size seed:(uint32_t)seed {
  GARandom random = {seed};
  CGFloat horizon = size.height * 0.55, hue = GANext(&random, 0.52, 0.64);
  GADrawGradient(ctx, @[ GAColor(hue, 0.7, 0.35), GAColor(hue - 0.05, 0.3, 0.9) ], NULL, CGPointZero, CGPointMake(0, horizon));

  // The town, drawn into a layer once and used again upside down as its reflection.
  CGLayerRef town = CGLayerCreateWithContext(ctx, CGSizeMake(size.width, horizon), NULL);
  CGContextRef townContext = CGLayerGetContext(town);
  for (CGFloat x = 0; x < size.width;) {
    CGFloat width = GANext(&random, 24, 70), height = GANext(&random, 30, horizon * 0.6);
    CGFloat shade = GANext(&random, 25, 90);
    GAFill(townContext, shade, shade * 0.9, shade * 1.2, CGRectMake(x, 0, width - 3, height));
    for (CGFloat wy = 8; wy + 8 < height; wy += 14) {
      for (CGFloat wx = x + 5; wx + 7 < x + width - 3; wx += 12) {
        if (GANext(&random, 0, 1) > 0.55) GAFill(townContext, 255, 220, 130, CGRectMake(wx, wy, 5, 7));
      }
    }
    x += width;
  }
  CGContextSaveGState(ctx);
  CGContextTranslateCTM(ctx, 0, horizon);
  CGContextScaleCTM(ctx, 1, -1);
  CGContextDrawLayerAtPoint(ctx, CGPointZero, town);
  CGContextRestoreGState(ctx);

  CGContextSaveGState(ctx);
  CGContextClipToRect(ctx, CGRectMake(0, horizon, size.width, size.height - horizon));
  GAFill(ctx, 18, 40, 70, CGRectMake(0, horizon, size.width, size.height - horizon));
  CGContextSetAlpha(ctx, 0.45);
  CGContextDrawLayerInRect(ctx, CGRectMake(0, horizon, size.width, horizon * 0.8), town);
  CGContextRestoreGState(ctx);
  CGLayerRelease(town);

  CGContextSetRGBStrokeColor(ctx, 1, 1, 1, 0.12);
  for (int i = 0; i < 30; i++) {
    CGFloat y = GANext(&random, horizon + 6, size.height), x = GANext(&random, 0, size.width);
    CGContextMoveToPoint(ctx, x, y);
    CGContextAddLineToPoint(ctx, x + GANext(&random, 20, 90), y);
  }
  CGContextStrokePath(ctx);
}

+ (void)drawAuroraIn:(CGContextRef)ctx size:(CGSize)size seed:(uint32_t)seed {
  GARandom random = {seed};
  GAFill(ctx, 6, 10, 28, CGRectMake(0, 0, size.width, size.height));
  for (int i = 0; i < 120; i++) {
    CGFloat r = GANext(&random, 0.5, 1.6);
    CGContextSetRGBFillColor(ctx, 1, 1, 1, GANext(&random, 0.2, 0.9));
    CGContextFillEllipseInRect(ctx, CGRectMake(GANext(&random, 0, size.width), GANext(&random, 0, size.height), 2 * r, 2 * r));
  }
  CGContextSaveGState(ctx);
  CGContextSetBlendMode(ctx, kCGBlendModeScreen);
  for (int band = 0; band < 3; band++) {
    CGFloat hue = GANext(&random, 0.33, 0.5), y = GANext(&random, 0.25, 0.6) * size.height, tilt = GANext(&random, -0.3, 0.3);
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, size.width / 2, y);
    CGContextRotateCTM(ctx, tilt);
    CGContextClipToRect(ctx, CGRectMake(-size.width, -90, 2 * size.width, 180));
    UIColor *light = GAColor(hue, 0.8, 0.8);
    GADrawGradient(ctx, @[ UIColor.blackColor, light, UIColor.blackColor ], NULL, CGPointMake(0, -90), CGPointMake(0, 90));
    CGContextRestoreGState(ctx);
  }
  CGContextRestoreGState(ctx);

  // Firs along the lower edge, with one path moved about.
  CGMutablePathRef fir = CGPathCreateMutable();
  CGPathMoveToPoint(fir, NULL, 0, -1);
  CGPathAddLineToPoint(fir, NULL, 0.35, 0);
  CGPathAddLineToPoint(fir, NULL, -0.35, 0);
  CGPathCloseSubpath(fir);
  CGContextSetRGBFillColor(ctx, 0.01, 0.03, 0.04, 1);
  for (CGFloat x = 0; x < size.width; x += GANext(&random, 12, 30)) {
    CGFloat height = GANext(&random, 40, 110);
    CGAffineTransform place = CGAffineTransformScale(CGAffineTransformMakeTranslation(x, size.height), height, height);
    CGPathRef tree = CGPathCreateCopyByTransformingPath(fir, &place);
    CGContextAddPath(ctx, tree);
    CGPathRelease(tree);
    CGContextFillPath(ctx);
  }
  CGPathRelease(fir);
}

+ (void)drawCaption:(NSString *)title size:(CGSize)size {
  NSShadow *shadow = [[NSShadow alloc] init];
  shadow.shadowColor = [UIColor colorWithWhite:0 alpha:0.6];
  shadow.shadowOffset = CGSizeMake(0, 2);
  shadow.shadowBlurRadius = 4;
  NSDictionary<NSAttributedStringKey, id> *attributes = @{
    NSFontAttributeName : [UIFont italicSystemFontOfSize:28],
    NSForegroundColorAttributeName : UIColor.whiteColor,
    NSShadowAttributeName : shadow,
  };
  CGSize text = [title sizeWithAttributes:attributes];
  [title drawAtPoint:CGPointMake(size.width - text.width - 20, size.height - text.height - 16) withAttributes:attributes];
}

@end
