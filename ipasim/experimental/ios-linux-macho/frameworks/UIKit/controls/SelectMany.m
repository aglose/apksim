// Two fingers that are drawn over the rows of a table or the items of a collection view select them, or take them out of the selection
// when the first one was in it. What the fingers have passed and come back over is as it was before.
#import "Table_Private.h"
#import <UIKit/UIGestureRecognizerSubclass.h>

@implementation ApxManyPan {
  __weak UIScrollView<ApxManyList> *_list;
  NSIndexPath *_first, *_last;
  NSSet<NSIndexPath *> *_before;
  BOOL _asked, _may, _selects, _runs;
  CADisplayLink *_link;
}
- (instancetype)initWithList:(UIScrollView<ApxManyList> *)list {
  if ((self = [super initWithTarget:nil action:NULL])) {
    [self addTarget:self action:@selector(_apxDrawn)];
    self.minimumNumberOfTouches = self.maximumNumberOfTouches = 2;
    _list = list;
  }
  return self;
}
- (void)dealloc { [_link invalidate]; }
- (void)reset {
  [super reset];
  _asked = _may = NO;
}
// Once for each time the fingers come down, though the view's own pan wants to know it as well.
- (BOOL)_apxMayBegin {
  if (self.numberOfTouches != 2) return NO;
  if (_asked) return _may;
  _asked = YES;
  UIScrollView<ApxManyList> *list = _list;
  CGPoint at = [self locationInView:list], moved = [self translationInView:list];
  _first = [list _apxManyAt:CGPointMake(at.x - moved.x, at.y - moved.y)] ?: [list _apxManyAt:at];
  return _may = _first && [list _apxManyMayBegin:_first];
}
- (void)_apxDrawn {
  UIScrollView<ApxManyList> *list = _list;
  switch (self.state) {
    case UIGestureRecognizerStateBegan:
      [list setEditing:YES];
      _before = [NSSet setWithArray:[list _apxManySelected]];
      _selects = ![_before containsObject:_first];
      _last = nil;
      _runs = YES;
      [list _apxManyBegan:_first];
      [self _apxTo:_first];
      [self _apxReach];
      _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(_apxFrame:)];
      [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
      return;
    case UIGestureRecognizerStateChanged: [self _apxReach]; return;
    default:
      if (!_runs) return;
      _runs = NO;
      [_link invalidate];
      _link = nil;
      _first = _last = nil;
      _before = nil;
      [list _apxManyEnded];
  }
}
- (void)_apxReach {
  NSIndexPath *now = _runs ? [_list _apxManyAt:[self locationInView:_list]] : nil;
  if (now) [self _apxTo:now];
}
static BOOL within(NSIndexPath *p, NSIndexPath *a, NSIndexPath *b) {
  if (!a || !b) return NO;
  if ([a compare:b] == NSOrderedDescending) return within(p, b, a);
  return [a compare:p] != NSOrderedDescending && [p compare:b] != NSOrderedDescending;
}
- (void)_apxTo:(NSIndexPath *)now {
  if ([now isEqual:_last]) return;
  NSIndexPath *was = _last ?: _first, *from = was, *to = now;
  if ([from compare:to] == NSOrderedDescending) from = now, to = was;
  _last = now;
  UIScrollView<ApxManyList> *list = _list;
  NSMutableArray<NSIndexPath *> *paths = [NSMutableArray array];
  for (NSInteger s = from.section; s <= to.section && s < [list numberOfSections]; s++) {
    NSInteger end = s == to.section ? to.item + 1 : [list _apxManyIn:s];
    for (NSInteger i = s == from.section ? from.item : 0; i < end; i++) [paths addObject:[NSIndexPath indexPathForItem:i inSection:s]];
  }
  for (NSIndexPath *p in paths) {
    if (!_runs) return;  // a delegate that reloads ends it
    BOOL wanted = within(p, _first, now) ? _selects : [_before containsObject:p];
    if (wanted != [[list _apxManySelected] containsObject:p]) [list _apxMany:p selected:wanted];
  }
}
// Near an edge the list scrolls by while the fingers rest there.
static double step(double at, double low, double high) {
  return at < low + 40 ? -MIN(12, (low + 40 - at) / 4) : at > high - 40 ? MIN(12, (at - high + 40) / 4) : 0;
}
- (void)_apxFrame:(CADisplayLink *)link {
  UIScrollView *s = _list;
  if (!s.window) return [link invalidate];
  UIEdgeInsets in = s.adjustedContentInset;
  CGPoint o = s.contentOffset, at = [self locationInView:s];
  CGSize size = s.bounds.size, all = s.contentSize;
  double x = o.x, y = o.y;
  if (all.height + in.top + in.bottom > size.height) y += step(at.y, o.y + in.top, o.y + size.height - in.bottom);
  if (all.width + in.left + in.right > size.width) x += step(at.x, o.x + in.left, o.x + size.width - in.right);
  x = MAX(-in.left, MIN(x, MAX(-in.left, all.width + in.right - size.width)));
  y = MAX(-in.top, MIN(y, MAX(-in.top, all.height + in.bottom - size.height)));
  if (x == o.x && y == o.y) return;
  s.contentOffset = CGPointMake(x, y);
  [s layoutIfNeeded];
  [self _apxReach];
}
@end
