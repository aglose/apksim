// The border of an annotation and how a widget looks (ISO 32000-1, 12.5.4 and 12.5.6.19)
#import "PDFKit_Private.h"

CGRect ApxPDFInset(CGRect r, CGFloat by) { return r.size.width > 2 * by && r.size.height > 2 * by ? CGRectInset(r, by, by) : CGRectMake(CGRectGetMidX(r), CGRectGetMidY(r), 0, 0); }

@implementation PDFBorder {
  __weak PDFAnnotation *_of;
}
- (instancetype)init {
  self = [super init];
  _lineWidth = 1;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  self = [self init];
  _style = [coder decodeIntegerForKey:@"style"];
  _lineWidth = [coder decodeDoubleForKey:@"lineWidth"];
  _dashPattern = [[coder decodeObjectForKey:@"dashPattern"] copy];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInteger:_style forKey:@"style"];
  [coder encodeDouble:_lineWidth forKey:@"lineWidth"];
  [coder encodeObject:_dashPattern forKey:@"dashPattern"];
}
- (id)copyWithZone:(NSZone *)zone {
  PDFBorder *b = [self.class new];
  b.style = _style;
  b.lineWidth = _lineWidth;
  b.dashPattern = _dashPattern;
  return b;
}
- (void)_apxSetOf:(PDFAnnotation *)annotation { _of = annotation; }
- (void)setStyle:(PDFBorderStyle)style { _style = style; [_of _apxTouch]; }
- (void)setLineWidth:(CGFloat)width { _lineWidth = fmax(0, width); [_of _apxTouch]; }
- (void)setDashPattern:(NSArray *)pattern { _dashPattern = [pattern copy]; [_of _apxTouch]; }
- (NSDictionary *)borderKeyValues {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[PDFBorderKeyLineWidth] = @(_lineWidth);
  d[PDFBorderKeyStyle] = @[ @"/S", @"/D", @"/B", @"/I", @"/U" ][(NSUInteger)MIN(MAX(_style, 0), 4)];
  d[PDFBorderKeyDashPattern] = [_dashPattern copy];
  return d;
}
- (void)_apxDrawIn:(CGRect)rect path:(CGPathRef)path context:(CGContextRef)c {  // with the stroke colour that is set
  if (!(_lineWidth > 0)) return;
  CGContextSaveGState(c);
  CGContextSetLineWidth(c, _lineWidth);
  CGRect in = ApxPDFInset(rect, _lineWidth / 2);
  if (_style == kPDFBorderStyleDashed) {
    CGFloat dashes[8];
    size_t n = 0;
    for (id v in _dashPattern) if (n < 8 && [v isKindOfClass:NSNumber.class] && [v doubleValue] >= 0) dashes[n++] = [v doubleValue];
    CGFloat sum = 0;
    for (size_t i = 0; i < n; i++) sum += dashes[i];
    if (!(sum > 0)) dashes[0] = 3, n = 1;
    CGContextSetLineDash(c, 0, dashes, n);
  }
  if (path) {
    CGContextAddPath(c, path);
    CGContextStrokePath(c);
  } else if (_style == kPDFBorderStyleUnderline) {
    CGContextMoveToPoint(c, CGRectGetMinX(rect), CGRectGetMinY(in));
    CGContextAddLineToPoint(c, CGRectGetMaxX(rect), CGRectGetMinY(in));
    CGContextStrokePath(c);
  } else {
    CGContextStrokeRect(c, in);
    if (_style == kPDFBorderStyleBeveled || _style == kPDFBorderStyleInset) {
      // Light from the upper left, inside of the line
      CGRect r = ApxPDFInset(rect, 1.5 * _lineWidth);
      BOOL up = _style == kPDFBorderStyleBeveled;
      for (int dark = 0; dark < 2; dark++) {
        CGContextSetGrayStrokeColor(c, up ? (dark ? .5 : 1) : (dark ? .75 : .5), 1);
        CGContextMoveToPoint(c, CGRectGetMinX(r), CGRectGetMinY(r));
        if (dark) CGContextAddLineToPoint(c, CGRectGetMaxX(r), CGRectGetMinY(r));
        else CGContextAddLineToPoint(c, CGRectGetMinX(r), CGRectGetMaxY(r));
        CGContextAddLineToPoint(c, CGRectGetMaxX(r), CGRectGetMaxY(r));
        CGContextStrokePath(c);
      }
    }
  }
  CGContextRestoreGState(c);
}
- (void)drawInRect:(CGRect)rect {
  CGContextRef c = UIGraphicsGetCurrentContext();
  if (c) [self _apxDrawIn:rect path:NULL context:c];
}
@end

@implementation PDFAppearanceCharacteristics {
  __weak PDFAnnotation *_of;
}
- (instancetype)init {
  self = [super init];
  _controlType = kPDFWidgetUnknownControl;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  PDFAppearanceCharacteristics *a = [self.class new];
  a.controlType = _controlType;
  a.backgroundColor = _backgroundColor;
  a.borderColor = _borderColor;
  a.rotation = _rotation;
  a.caption = _caption;
  a.rolloverCaption = _rolloverCaption;
  a.downCaption = _downCaption;
  return a;
}
- (void)_apxSetOf:(PDFAnnotation *)annotation { _of = annotation; }
- (void)setControlType:(PDFWidgetControlType)v { _controlType = v; [_of _apxTouch]; }
- (void)setBackgroundColor:(UIColor *)v { _backgroundColor = [v copy]; [_of _apxTouch]; }
- (void)setBorderColor:(UIColor *)v { _borderColor = [v copy]; [_of _apxTouch]; }
- (void)setRotation:(NSInteger)v { _rotation = v; [_of _apxTouch]; }
- (void)setCaption:(NSString *)v { _caption = [v copy]; [_of _apxTouch]; }
- (void)setRolloverCaption:(NSString *)v { _rolloverCaption = [v copy]; }
- (void)setDownCaption:(NSString *)v { _downCaption = [v copy]; }
- (NSDictionary *)appearanceCharacteristicsKeyValues {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[PDFAppearanceCharacteristicsKeyBackgroundColor] = _backgroundColor;
  d[PDFAppearanceCharacteristicsKeyBorderColor] = _borderColor;
  if (_rotation) d[PDFAppearanceCharacteristicsKeyRotation] = @(_rotation);
  d[PDFAppearanceCharacteristicsKeyCaption] = _caption;
  d[PDFAppearanceCharacteristicsKeyRolloverCaption] = _rolloverCaption;
  d[PDFAppearanceCharacteristicsKeyDownCaption] = _downCaption;
  return d;
}
@end
