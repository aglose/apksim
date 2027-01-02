#import "EconomyGraphView.h"

static const CGFloat kFullScale = 12.0;  // l/100 km at the right edge

@implementation EconomyGraphView

- (id)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.backgroundColor = [UIColor colorWithWhite:0.95 alpha:1.0];
    self.contentMode = UIViewContentModeRedraw;
    self.isAccessibilityElement = YES;
  }
  return self;
}

- (void)dealloc {
  [values_ release];
  [labels_ release];
  [super dealloc];
}

- (void)setValues:(NSArray *)values labels:(NSArray *)labels {
  if (values != values_) {
    [values_ release];
    values_ = [values copy];
  }
  if (labels != labels_) {
    [labels_ release];
    labels_ = [labels copy];
  }
  self.accessibilityLabel = [NSString stringWithFormat:@"Economy of %lu vehicles", (unsigned long)[labels_ count]];
  [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
  CGContextRef context = UIGraphicsGetCurrentContext();
  CGFloat rowHeight = 22, y = 6;
  for (NSUInteger i = 0; i < [values_ count] && y + rowHeight <= self.bounds.size.height; i++) {
    double value = [[values_ objectAtIndex:i] doubleValue];
    CGRect bar = CGRectMake(0, y, self.bounds.size.width * MIN(value / kFullScale, 1.0), rowHeight - 4);
    if (value <= 8.0) {
      CGContextSetRGBFillColor(context, 0.0, 0.6, 0.2, 1.0);
    } else {
      CGContextSetRGBFillColor(context, 0.8, 0.1, 0.1, 1.0);
    }
    CGContextFillRect(context, bar);
    [[UIColor whiteColor] set];
    NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:[UIFont boldSystemFontOfSize:12], NSFontAttributeName,
                                                                          [UIColor whiteColor], NSForegroundColorAttributeName, nil];
    [[labels_ objectAtIndex:i] drawInRect:CGRectInset(bar, 6, 1) withAttributes:attributes];
    y += rowHeight;
  }
  // The scale: a dashed line at 8 l/100 km.
  CGFloat x = floorf(self.bounds.size.width * 8.0 / kFullScale) + 0.5;
  CGFloat dash[] = {4, 3};
  CGContextSaveGState(context);
  CGContextSetLineDash(context, 0, dash, 2);
  CGContextSetStrokeColorWithColor(context, [UIColor grayColor].CGColor);
  CGContextMoveToPoint(context, x, 0);
  CGContextAddLineToPoint(context, x, self.bounds.size.height);
  CGContextStrokePath(context);
  CGContextRestoreGState(context);
}

@end
