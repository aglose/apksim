// How annotations look that have no look of their own in the file. ISO 32000-1, 12.5.6 and 12.7.4, says what is where; how icons, marks and
// line ends are drawn in detail is UNDOCUMENTED.
#import "PDFKit_Private.h"

void ApxPDFUpright(CGContextRef c, CGRect r, void (^draw)(CGRect r)) {
  CGContextSaveGState(c);
  CGContextTranslateCTM(c, CGRectGetMinX(r), CGRectGetMaxY(r));
  CGContextScaleCTM(c, 1, -1);
  UIGraphicsPushContext(c);
  draw(CGRectMake(0, 0, r.size.width, r.size.height));
  UIGraphicsPopContext();
  CGContextRestoreGState(c);
}
static NSDictionary *look_of(PDFAnnotation *a, UIFont *font, UIColor *color) {
  NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
  p.alignment = a.alignment;
  p.lineBreakMode = NSLineBreakByWordWrapping;
  return @{NSFontAttributeName : font, NSForegroundColorAttributeName : color, NSParagraphStyleAttributeName : p};
}
static void line_end(CGContextRef c, PDFLineStyle style, CGPoint at, CGFloat angle, CGFloat width, UIColor *inside) {
  if (style == kPDFLineStyleNone) return;
  CGFloat s = fmax(width, 1) * 3;
  CGContextSaveGState(c);
  CGContextTranslateCTM(c, at.x, at.y);
  CGContextRotateCTM(c, angle);  // the line comes from the left
  CGContextSetLineDash(c, 0, NULL, 0);
  switch (style) {
    case kPDFLineStyleSquare: CGContextAddRect(c, CGRectMake(-s, -s, 2 * s, 2 * s)); break;
    case kPDFLineStyleCircle: CGContextAddEllipseInRect(c, CGRectMake(-s, -s, 2 * s, 2 * s)); break;
    case kPDFLineStyleDiamond:
      CGContextAddLines(c, (CGPoint[]){{-s, 0}, {0, s}, {s, 0}, {0, -s}}, 4);
      CGContextClosePath(c);
      break;
    default:
      CGContextAddLines(c, (CGPoint[]){{-s * 2, s}, {0, 0}, {-s * 2, -s}}, 3);
      if (style == kPDFLineStyleClosedArrow) CGContextClosePath(c);
  }
  if (inside && style != kPDFLineStyleOpenArrow) CGContextSetFillColorWithColor(c, inside.CGColor), CGContextDrawPath(c, kCGPathFillStroke);
  else CGContextStrokePath(c);
  CGContextRestoreGState(c);
}

@interface PDFAnnotation (Looks)
- (CGFloat)_apxWidth;
@end
@implementation PDFAnnotation (Looks)
- (CGFloat)_apxWidth { return self.border ? self.border.lineWidth : 1; }
- (void)_apxDrawMarks:(CGContextRef)c {
  NSArray<NSValue *> *quads = self.quadrilateralPoints;
  CGRect b = self.bounds;
  if (quads.count < 4) quads = @[ [NSValue valueWithCGPoint:CGPointMake(0, b.size.height)], [NSValue valueWithCGPoint:CGPointMake(b.size.width, b.size.height)], [NSValue valueWithCGPoint:CGPointZero], [NSValue valueWithCGPoint:CGPointMake(b.size.width, 0)] ];
  PDFMarkupType type = self.markupType;
  CGContextTranslateCTM(c, b.origin.x, b.origin.y);
  CGContextSetFillColorWithColor(c, self.color.CGColor);
  CGContextSetStrokeColorWithColor(c, self.color.CGColor);
  if (type == kPDFMarkupTypeHighlight) CGContextSetBlendMode(c, kCGBlendModeMultiply);
  for (NSUInteger i = 0; i + 3 < quads.count; i += 4) {
    CGPoint ul = quads[i].CGPointValue, ur = quads[i + 1].CGPointValue, ll = quads[i + 2].CGPointValue, lr = quads[i + 3].CGPointValue;
    CGFloat height = hypot(ul.x - ll.x, ul.y - ll.y);
    if (type == kPDFMarkupTypeHighlight || type == kPDFMarkupTypeRedact) {
      CGContextAddLines(c, (CGPoint[]){ul, ur, lr, ll}, 4);
      CGContextClosePath(c);
      if (type == kPDFMarkupTypeHighlight) CGContextFillPath(c);
      else CGContextStrokePath(c);
      continue;
    }
    CGFloat up = type == kPDFMarkupTypeUnderline ? .08 : .45;
    CGContextSetLineWidth(c, fmax(.5, height / 14));
    CGContextMoveToPoint(c, ll.x + (ul.x - ll.x) * up, ll.y + (ul.y - ll.y) * up);
    CGContextAddLineToPoint(c, lr.x + (ur.x - lr.x) * up, lr.y + (ur.y - lr.y) * up);
    CGContextStrokePath(c);
  }
}
- (void)_apxDrawIcon:(CGContextRef)c {
  CGRect b = self.bounds;
  CGFloat side = fmin(24, fmin(b.size.width, b.size.height));
  if (!(side > 0)) return;
  UIColor *fill = [self valueForAnnotationKey:PDFAnnotationKeyColor] ?: UIColor.yellowColor;
  PDFTextAnnotationIconType type = self.iconType;
  ApxPDFUpright(c, CGRectMake(CGRectGetMinX(b), CGRectGetMaxY(b) - side, side, side), ^(CGRect r) {
    CGRect in = CGRectInset(r, side / 16, side / 16);
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:in cornerRadius:side / 8];
    [fill setFill];
    [p fill];
    [[UIColor colorWithWhite:0 alpha:.6] setStroke];
    p.lineWidth = side / 24;
    [p stroke];
    NSString *sign = @{@(kPDFTextAnnotationIconHelp) : @"?", @(kPDFTextAnnotationIconNewParagraph) : @"¶", @(kPDFTextAnnotationIconParagraph) : @"¶", @(kPDFTextAnnotationIconInsert) : @"^", @(kPDFTextAnnotationIconKey) : @"⚿"}[@(type)];
    if (sign) {
      NSDictionary *how = @{NSFontAttributeName : [UIFont boldSystemFontOfSize:side * .7], NSForegroundColorAttributeName : UIColor.blackColor};
      CGSize s = [sign sizeWithAttributes:how];
      [sign drawAtPoint:CGPointMake((side - s.width) / 2, (side - s.height) / 2) withAttributes:how];
      return;
    }
    UIBezierPath *lines = [UIBezierPath bezierPath];
    for (int i = 1; i <= 3; i++) {
      [lines moveToPoint:CGPointMake(side * .25, side * .25 * i)];
      [lines addLineToPoint:CGPointMake(side * (i == 3 ? .55 : .75), side * .25 * i)];
    }
    lines.lineWidth = side / 16;
    [lines stroke];
  });
}
- (void)_apxDrawStamp:(CGContextRef)c {
  NSString *name = self.stampName;
  if ([name isEqual:@"Default"]) return;  // UNDOCUMENTED: nothing, as apps that draw their own do not name it
  NSString *text = [name stringByReplacingOccurrencesOfString:@"([a-z])([A-Z])" withString:@"$1 $2" options:NSRegularExpressionSearch range:NSMakeRange(0, name.length)].uppercaseString;
  UIColor *color = [self valueForAnnotationKey:PDFAnnotationKeyColor] ?: UIColor.redColor;
  ApxPDFUpright(c, self.bounds, ^(CGRect r) {
    CGFloat line = fmax(1, fmin(r.size.width, r.size.height) / 20);
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:ApxPDFInset(r, line) cornerRadius:3 * line];
    p.lineWidth = line;
    [color setStroke];
    [p stroke];
    UIFont *font = [UIFont boldSystemFontOfSize:100];
    CGSize s = [text sizeWithAttributes:@{NSFontAttributeName : font}];
    CGFloat k = fmin((r.size.width - 8 * line) / fmax(s.width, 1), (r.size.height - 6 * line) / fmax(s.height, 1));
    if (!(k > 0)) return;
    NSDictionary *how = @{NSFontAttributeName : [font fontWithSize:100 * k], NSForegroundColorAttributeName : color};
    s = [text sizeWithAttributes:how];
    [text drawAtPoint:CGPointMake((r.size.width - s.width) / 2, (r.size.height - s.height) / 2) withAttributes:how];
  });
}
- (void)_apxDrawText:(NSString *)text in:(CGRect)r centred:(BOOL)centred context:(CGContextRef)c {
  if (!text.length || CGRectIsEmpty(r)) return;
  NSDictionary *how = look_of(self, self.font, self.fontColor);
  CGContextSaveGState(c);
  CGContextClipToRect(c, r);
  ApxPDFUpright(c, r, ^(CGRect in) {
    if (centred) {  // one line, in the middle of its height
      CGFloat h = [@"X" sizeWithAttributes:how].height;
      in = CGRectMake(0, (in.size.height - h) / 2, in.size.width, h);
      CGSize s = [text sizeWithAttributes:how];
      CGFloat x = self.alignment == NSTextAlignmentCenter ? (in.size.width - s.width) / 2 : self.alignment == NSTextAlignmentRight ? in.size.width - s.width : 0;
      [text drawAtPoint:CGPointMake(x, in.origin.y) withAttributes:how];
    } else [text drawInRect:in withAttributes:how];
  });
  CGContextRestoreGState(c);
}
- (void)_apxDrawWidget:(CGContextRef)c {
  CGRect b = self.bounds;
  UIColor *back = self.backgroundColor, *edge = [self valueForAnnotationKey:PDFAnnotationKeyWidgetBorderColor];
  PDFWidgetControlType control = self.widgetControlType;
  BOOL isRound = control == kPDFWidgetRadioButtonControl;
  CGFloat width = edge ? self._apxWidth : 0;
  CGFloat side = fmin(b.size.width, b.size.height);
  CGRect square = CGRectMake(CGRectGetMidX(b) - side / 2, CGRectGetMidY(b) - side / 2, side, side);
  if (back) {
    CGContextSetFillColorWithColor(c, back.CGColor);
    if (isRound) CGContextFillEllipseInRect(c, square);
    else CGContextFillRect(c, b);
  }
  if (edge) {
    CGContextSetStrokeColorWithColor(c, edge.CGColor);
    CGPathRef circle = isRound ? CGPathCreateWithEllipseInRect(ApxPDFInset(square, width / 2), NULL) : NULL;
    [self.border ?: [PDFBorder new] _apxDrawIn:b path:circle context:c];
    CGPathRelease(circle);
  }
  CGRect in = ApxPDFInset(b, fmax(2, 2 * width));
  if (control == kPDFWidgetPushButtonControl) {
    NSString *text = self.caption;
    NSDictionary *how = look_of(self, self.font, self.fontColor);
    ApxPDFUpright(c, b, ^(CGRect r) {
      CGSize s = [text sizeWithAttributes:how];
      [text drawAtPoint:CGPointMake((r.size.width - s.width) / 2, (r.size.height - s.height) / 2) withAttributes:how];
    });
  } else if (control != kPDFWidgetUnknownControl) {
    if (self.buttonWidgetState != kPDFWidgetOnState) return;
    if (isRound) {
      CGContextSetFillColorWithColor(c, self.fontColor.CGColor);
      CGContextFillEllipseInRect(c, ApxPDFInset(square, side * .28));
    } else {
      CGContextSetStrokeColorWithColor(c, self.fontColor.CGColor);
      CGContextSetLineWidth(c, side / 8);
      CGContextSetLineCap(c, kCGLineCapRound);
      CGContextSetLineJoin(c, kCGLineJoinRound);
      CGPoint o = square.origin;
      CGContextAddLines(c, (CGPoint[]){{o.x + side * .24, o.y + side * .5}, {o.x + side * .43, o.y + side * .28}, {o.x + side * .77, o.y + side * .74}}, 3);
      CGContextStrokePath(c);
    }
  } else if (self.isListChoice) {
    NSDictionary *how = look_of(self, self.font, self.fontColor);
    NSArray *all = self.choices;
    NSString *chosen = self._apxShownValue;
    CGContextSaveGState(c);
    CGContextClipToRect(c, in);
    ApxPDFUpright(c, in, ^(CGRect r) {
      CGFloat h = self.font.lineHeight, y = 0;
      for (NSString *s in all) {
        if (y >= r.size.height) break;
        CGRect row = CGRectMake(0, y, r.size.width, h);
        if ([s isEqual:chosen]) {
          [[UIColor colorWithRed:.6 green:.75 blue:.85 alpha:1] setFill];
          UIRectFill(row);
        }
        [s drawInRect:row withAttributes:how];
        y += h;
      }
    });
    CGContextRestoreGState(c);
  } else {
    NSString *text = self._apxShownValue;
    if (self.isPasswordField) text = [@"" stringByPaddingToLength:text.length withString:@"•" startingAtIndex:0];
    NSInteger cells = MIN(self.maximumLength, (NSInteger)fmax(1, fmin(b.size.width, 5000)));  // a file can say any number
    if (self.hasComb && cells > 0) {
      CGFloat each = b.size.width / cells;
      NSDictionary *how = look_of(self, self.font, self.fontColor);
      if (edge) {
        CGContextSetLineWidth(c, width);
        for (NSInteger i = 1; i < cells; i++) CGContextMoveToPoint(c, b.origin.x + i * each, CGRectGetMinY(b)), CGContextAddLineToPoint(c, b.origin.x + i * each, CGRectGetMaxY(b));
        CGContextStrokePath(c);
      }
      ApxPDFUpright(c, b, ^(CGRect r) {
        __block NSInteger i = 0;
        [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *one, NSRange a, NSRange e, BOOL *stop) {
          if (i >= cells) { *stop = YES; return; }
          CGSize s = [one sizeWithAttributes:how];
          [one drawAtPoint:CGPointMake(each * i++ + (each - s.width) / 2, (r.size.height - s.height) / 2) withAttributes:how];
        }];
      });
    } else [self _apxDrawText:text in:in centred:!self.isMultiline context:c];
  }
}
- (void)_apxDraw:(CGContextRef)c {
  NSString *type = self.type;
  CGRect b = self.bounds;
  UIColor *color = self.color, *inside = self.interiorColor;
  PDFBorder *border = self.border;
  CGFloat width = self._apxWidth;
  CGContextSaveGState(c);
  if ([@[ @"Highlight", @"Underline", @"StrikeOut", @"Redact" ] containsObject:type]) [self _apxDrawMarks:c];
  else if ([type isEqual:@"Ink"]) {
    CGContextTranslateCTM(c, b.origin.x, b.origin.y);
    CGContextSetStrokeColorWithColor(c, color.CGColor);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    for (UIBezierPath *p in self.paths) {
      // UNDOCUMENTED: a path's own width counts where there is no border
      CGContextSetLineWidth(c, border ? width : p.lineWidth);
      CGContextAddPath(c, p.CGPath);
      CGContextStrokePath(c);
    }
  } else if ([type isEqual:@"Line"]) {
    CGPoint p = CGPointMake(self.startPoint.x + b.origin.x, self.startPoint.y + b.origin.y), q = CGPointMake(self.endPoint.x + b.origin.x, self.endPoint.y + b.origin.y);
    CGFloat angle = atan2(q.y - p.y, q.x - p.x);
    CGContextSetStrokeColorWithColor(c, color.CGColor);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, p.x, p.y);
    CGPathAddLineToPoint(path, NULL, q.x, q.y);
    [border ?: [PDFBorder new] _apxDrawIn:b path:path context:c];
    CGPathRelease(path);
    CGContextSetLineWidth(c, width);
    line_end(c, self.startLineStyle, p, angle + M_PI, width, inside);
    line_end(c, self.endLineStyle, q, angle, width, inside);
  } else if ([type isEqual:@"Square"] || [type isEqual:@"Circle"]) {
    BOOL round = [type isEqual:@"Circle"];
    CGPathRef path = round ? CGPathCreateWithEllipseInRect(ApxPDFInset(b, width / 2), NULL) : CGPathCreateWithRect(ApxPDFInset(b, width / 2), NULL);
    if (inside) {
      CGContextSetFillColorWithColor(c, inside.CGColor);
      CGContextAddPath(c, path);
      CGContextFillPath(c);
    }
    CGContextSetStrokeColorWithColor(c, color.CGColor);
    [border ?: [PDFBorder new] _apxDrawIn:b path:path context:c];
    CGPathRelease(path);
  } else if ([type isEqual:@"FreeText"]) {
    // 12.5.6.2: the colour is what is behind the text
    UIColor *back = [self valueForAnnotationKey:PDFAnnotationKeyColor];
    if (back) CGContextSetFillColorWithColor(c, back.CGColor), CGContextFillRect(c, b);
    if (border) CGContextSetStrokeColorWithColor(c, self.fontColor.CGColor), [border _apxDrawIn:b path:NULL context:c];
    [self _apxDrawText:self.contents in:ApxPDFInset(b, border ? width + 2 : 2) centred:NO context:c];
  } else if ([type isEqual:@"Link"]) {
    if (border) CGContextSetStrokeColorWithColor(c, color.CGColor), [border _apxDrawIn:b path:NULL context:c];
  } else if ([type isEqual:@"Text"]) [self _apxDrawIcon:c];
  else if ([type isEqual:@"Stamp"]) [self _apxDrawStamp:c];
  else if ([type isEqual:@"Widget"]) [self _apxDrawWidget:c];
  else if (![type isEqual:@"Popup"]) apx_gap([NSString stringWithFormat:@"PDFKit: an annotation %@ without a look of its own", type].UTF8String);
  CGContextRestoreGState(c);
}
@end
