// The text of a page in the order in which its contents draw it. UNDOCUMENTED: where words and lines end; here a gap of a fifth of the letters'
// height is a space, and a step to the side of the writing or back begins a line.
#import "PDFKit_Private.h"
#include <math.h>

#define IS_HIGH(c) (((c) & 0xFC00) == 0xD800)
#define IS_LOW(c) (((c) & 0xFC00) == 0xDC00)

@implementation ApxPDFLayout {
  NSMutableString *_string;
  NSMutableArray<NSValue *> *_lines;
  NSMutableData *_boxes, *_sizes;  // CGRect, CGFloat
}
static CGRect box_of(CGAffineTransform place, double x0, double x1, double y0, double y1) {
  return CGRectStandardize(CGRectApplyAffineTransform(CGRectMake(x0, y0, x1 - x0, y1 - y0), place));
}
- (instancetype)initWithPage:(CGPDFPageRef)page {
  self = [super init];
  _string = [NSMutableString string];
  _lines = [NSMutableArray array];
  _boxes = [NSMutableData data];
  _sizes = [NSMutableData data];
  if (!page) return self;
  __block CGPoint end = CGPointZero, along = CGPointMake(1, 0);
  __block double before = 0;
  __block CGRect last = CGRectZero;
  __block NSUInteger start = 0;
  void (^add)(unichar, CGRect, CGFloat) = ^(unichar c, CGRect r, CGFloat size) {
    [self->_string appendString:[NSString stringWithCharacters:&c length:1]];
    [self->_boxes appendBytes:&r length:sizeof r];
    [self->_sizes appendBytes:&size length:sizeof size];
  };
  ApxPDFText((__bridge ApxCGPDFPage *)(void *)page, ^(NSString *text, CGAffineTransform place, double width, double ascent, double descent) {
    NSUInteger n = text.length;
    double size = hypot(place.c, place.d), wide = hypot(place.a, place.b);
    if (!n || !(size > 0) || !(wide > 0)) return;
    if (!(ascent > descent)) ascent = .8, descent = -.2;
    CGPoint from = CGPointApplyAffineTransform(CGPointZero, place);
    if (self->_string.length) {
      double dx = from.x - end.x, dy = from.y - end.y, on = dx * along.x + dy * along.y, aside = fabs(dx * along.y - dy * along.x), em = fmax(size, before);
      unichar c = [self->_string characterAtIndex:self->_string.length - 1];
      if (aside > em / 2 || on < -em) {
        [self->_lines addObject:[NSValue valueWithRange:NSMakeRange(start, self->_string.length - start)]];
        add('\n', CGRectMake(CGRectGetMaxX(last), CGRectGetMinY(last), 0, last.size.height), before);
        start = self->_string.length;
      } else if (on > em / 5 && c != ' ' && [text characterAtIndex:0] != ' ') {
        CGRect gap = CGRectMake(fmin(end.x, from.x), last.origin.y, fabs(dx), last.size.height);
        add(' ', gap, before);
      }
    }
    for (NSUInteger i = 0; i < n; i++) {  // the two halves of a letter beyond the first 65536 are in one place
      unichar c = [text characterAtIndex:i];
      BOOL second = i && IS_LOW(c) && IS_HIGH([text characterAtIndex:i - 1]);
      BOOL first = i + 1 < n && IS_HIGH(c) && IS_LOW([text characterAtIndex:i + 1]);
      if (!second) last = box_of(place, width * i / n, width * (i + 1 + first) / n, descent, ascent);
      add(c, last, size);
    }
    end = CGPointApplyAffineTransform(CGPointMake(width, 0), place);
    along = CGPointMake(place.a / wide, place.b / wide);
    before = size;
  });
  if (_string.length > start) [_lines addObject:[NSValue valueWithRange:NSMakeRange(start, _string.length - start)]];
  return self;
}
- (CGRect)boundsAt:(NSUInteger)i { return ((const CGRect *)_boxes.bytes)[i]; }
- (CGFloat)sizeAt:(NSUInteger)i { return ((const CGFloat *)_sizes.bytes)[i]; }
- (CGRect)boundsOf:(NSRange)range {
  CGRect all = CGRectNull;
  for (NSUInteger i = range.location; i < NSMaxRange(range); i++)
    if ([_string characterAtIndex:i] != '\n') all = CGRectUnion(all, [self boundsAt:i]);
  return all;
}
- (NSRange)lineAt:(NSUInteger)i {
  NSUInteger low = 0, high = _lines.count;
  while (low < high) {
    NSUInteger mid = (low + high) / 2;
    if (NSMaxRange(_lines[mid].rangeValue) < i) low = mid + 1;
    else high = mid;
  }
  return low < _lines.count ? _lines[low].rangeValue : NSMakeRange(_string.length, 0);
}
- (NSUInteger)placeNear:(CGPoint)p {
  double least = INFINITY;
  NSRange nearest = NSMakeRange(0, 0);
  for (NSValue *v in _lines) {
    CGRect r = [self boundsOf:v.rangeValue];
    if (CGRectIsNull(r)) continue;
    double dy = fmax(0, fmax(CGRectGetMinY(r) - p.y, p.y - CGRectGetMaxY(r))), dx = fmax(0, fmax(CGRectGetMinX(r) - p.x, p.x - CGRectGetMaxX(r)));
    double far = dy * 4 + dx;  // the line at that height, also where it is short
    if (far < least) least = far, nearest = v.rangeValue;
  }
  for (NSUInteger i = nearest.location; i < NSMaxRange(nearest); i++)
    if (p.x < CGRectGetMidX([self boundsAt:i])) return i;
  return NSMaxRange(nearest);
}
- (NSInteger)indexAt:(CGPoint)p {
  for (NSUInteger i = 0; i < _string.length; i++) if (CGRectContainsPoint([self boundsAt:i], p)) return (NSInteger)i;
  return -1;
}
@end
