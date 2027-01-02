#import "Controls_Private.h"

double apx_ceil(double points) {
  static double scale;
  if (!scale) scale = UIScreen.mainScreen.scale ?: 3;
  return ceil(points * scale - 1e-3) / scale;
}
CGSize apx_ceil_size(CGSize size) { return CGSizeMake(apx_ceil(size.width), apx_ceil(size.height)); }

// By this method and in these words, because apps have replaced it to let the exception go: then the value comes after all.
void apx_forbidden_key(NSString *class_name, NSString *key) {
  [NSException raise:NSGenericException
              format:@"Access to %@'s %@ ivar is prohibited. This is an application bug", class_name, key];
}

BOOL apx_right_to_left(UIView *view) {
  return view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

NSString *apx_number(NSInteger number, NSUInteger digits, NSLocale *locale) {
  static NSNumberFormatter *last;  // for the many rows of one wheel
  if (!last || ![last.locale isEqual:locale]) {
    last = [[NSNumberFormatter alloc] init];
    last.locale = locale;
    last.usesGroupingSeparator = NO;
  }
  last.minimumIntegerDigits = digits;
  return [last stringFromNumber:@(number)];
}
NSString *apx_percent(double part) {
  return [NSNumberFormatter localizedStringFromNumber:@(round(part * 100) / 100) numberStyle:NSNumberFormatterPercentStyle];
}

CGRect apx_content_rect(CGSize c, CGRect b, UIViewContentMode mode) {
  double x = CGRectGetMinX(b), y = CGRectGetMinY(b), w = b.size.width, h = b.size.height;
  double cx = x + (w - c.width) / 2, cy = y + (h - c.height) / 2, rx = x + w - c.width, by = y + h - c.height;
  switch (mode) {
    case UIViewContentModeScaleToFill: case UIViewContentModeRedraw: return b;
    case UIViewContentModeScaleAspectFit: case UIViewContentModeScaleAspectFill: {
      if (c.width <= 0 || c.height <= 0) return b;
      double sx = w / c.width, sy = h / c.height,
             s = mode == UIViewContentModeScaleAspectFit ? MIN(sx, sy) : MAX(sx, sy);
      return CGRectMake(x + (w - c.width * s) / 2, y + (h - c.height * s) / 2, c.width * s, c.height * s);
    }
    case UIViewContentModeCenter: return CGRectMake(cx, cy, c.width, c.height);
    case UIViewContentModeTop: return CGRectMake(cx, y, c.width, c.height);
    case UIViewContentModeBottom: return CGRectMake(cx, by, c.width, c.height);
    case UIViewContentModeLeft: return CGRectMake(x, cy, c.width, c.height);
    case UIViewContentModeRight: return CGRectMake(rx, cy, c.width, c.height);
    case UIViewContentModeTopLeft: return CGRectMake(x, y, c.width, c.height);
    case UIViewContentModeTopRight: return CGRectMake(rx, y, c.width, c.height);
    case UIViewContentModeBottomLeft: return CGRectMake(x, by, c.width, c.height);
    case UIViewContentModeBottomRight: return CGRectMake(rx, by, c.width, c.height);
  }
  return b;
}

// Strokes in a unit square, y down. Each line is a list of points; NAN separates lines, and a circle is {NAN, NAN, cx,
// cy, r}.
static void line(UIBezierPath *p, double s, int n, const double *xy) {
  for (int i = 0; i < n; i++) {
    CGPoint q = CGPointMake(xy[2 * i] * s, xy[2 * i + 1] * s);
    if (i) [p addLineToPoint:q];
    else [p moveToPoint:q];
  }
}
#define LINE(...) line(p, size, sizeof((double[]){__VA_ARGS__}) / sizeof(double) / 2, (double[]){__VA_ARGS__})

static UIImage *draw_glyph(ApxGlyph glyph, double size) {
  CGSize box = CGSizeMake(size, size);
  UIBezierPath *p = [UIBezierPath bezierPath], *fill = nil;
  double weight = 0.1;
  CGPoint middle = CGPointMake(size / 2, size / 2);
  switch (glyph) {
    case ApxGlyphChevronBack: LINE(0.65, 0.1, 0.25, 0.5, 0.65, 0.9); break;
    case ApxGlyphChevronForward: LINE(0.35, 0.1, 0.75, 0.5, 0.35, 0.9); break;
    case ApxGlyphChevronUp: LINE(0.1, 0.65, 0.5, 0.25, 0.9, 0.65); break;
    case ApxGlyphChevronDown: LINE(0.1, 0.35, 0.5, 0.75, 0.9, 0.35); break;
    case ApxGlyphCheck: LINE(0.12, 0.55, 0.4, 0.85, 0.88, 0.15); break;
    case ApxGlyphPlus: LINE(0.5, 0.08, 0.5, 0.92); LINE(0.08, 0.5, 0.92, 0.5); break;
    case ApxGlyphMinus: LINE(0.08, 0.5, 0.92, 0.5); break;
    case ApxGlyphClose: LINE(0.15, 0.15, 0.85, 0.85); LINE(0.85, 0.15, 0.15, 0.85); break;
    case ApxGlyphReorder: LINE(0, 0.25, 1, 0.25); LINE(0, 0.5, 1, 0.5); LINE(0, 0.75, 1, 0.75); weight = 0.06; break;
    case ApxGlyphSearch:
      [p addArcWithCenter:CGPointMake(size * 0.42, size * 0.42)
                   radius:size * 0.32
               startAngle:0
                 endAngle:2 * M_PI
                clockwise:YES];
      LINE(0.65, 0.65, 0.92, 0.92);
      break;
    case ApxGlyphInfo:
      [p addArcWithCenter:middle radius:size * 0.45 startAngle:0 endAngle:2 * M_PI clockwise:YES];
      LINE(0.5, 0.45, 0.5, 0.75);
      LINE(0.5, 0.26, 0.5, 0.29);
      weight = 0.08;
      break;
    case ApxGlyphClear:  // a filled disc with the cross left out
      fill = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, size, size)];
      LINE(0.32, 0.32, 0.68, 0.68);
      LINE(0.68, 0.32, 0.32, 0.68);
      break;
    case ApxGlyphMore:
      fill = [UIBezierPath bezierPath];
      for (int i = 0; i < 3; i++)
        [fill appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(size * (0.08 + 0.34 * i), size * 0.42,
                                                                           size * 0.16, size * 0.16)]];
      break;
  }
  p.lineWidth = size * weight;
  p.lineCapStyle = kCGLineCapRound;
  p.lineJoinStyle = kCGLineJoinRound;
  UIGraphicsBeginImageContextWithOptions(box, NO, 0);
  [UIColor.blackColor set];
  [fill fill];
  if (glyph == ApxGlyphClear) [p strokeWithBlendMode:kCGBlendModeClear alpha:1];
  else [p stroke];
  UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
  return glyph == ApxGlyphChevronBack || glyph == ApxGlyphChevronForward
             ? [image imageFlippedForRightToLeftLayoutDirection]
             : image;
}

UIImage *apx_glyph(ApxGlyph glyph, CGFloat size) {
  static NSMutableDictionary *cache;
  if (!cache) cache = [NSMutableDictionary dictionary];
  NSNumber *key = @(glyph * 1000 + (NSInteger)(size * 2));
  UIImage *image = cache[key];
  if (!image) cache[key] = image = draw_glyph(glyph, size);
  return image;
}

void apx_send_value_changed(UIControl *control) {
  [control sendActionsForControlEvents:UIControlEventValueChanged];
  [control sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
}
