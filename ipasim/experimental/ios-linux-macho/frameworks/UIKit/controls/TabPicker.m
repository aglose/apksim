// The page on which the user chooses what is in a tab bar: every item that may be moved is there, and is dragged onto the
// place in the bar that it shall have. UNDOCUMENTED: how it looks, that the two items change places, that the items of the
// bar are faint on the page.
#import "Bars_Private.h"

static UIView *picture(UITabBarItem *item, UIColor *tint) {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 80, 60)];
  UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 4, 80, 30)];
  icon.contentMode = UIViewContentModeCenter;
  icon.image = item.image;
  icon.tintColor = tint;
  UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 38, 80, 16)];
  title.font = [UIFont systemFontOfSize:11];
  title.textAlignment = NSTextAlignmentCenter;
  title.textColor = tint;
  title.text = item.title;
  [v addSubview:icon];
  [v addSubview:title];
  v.isAccessibilityElement = YES;
  v.accessibilityLabel = item.accessibilityLabel ?: item.title;
  return v;
}

@implementation ApxTabPicker {
  __weak UITabBar *_bar;
  NSArray<UITabBarItem *> *_choices, *_before;
  NSMutableArray<UIView *> *_cells, *_quiet;
  UINavigationBar *_head;
  UIView *_page, *_mark, *_carried;
  UITabBarItem *_item;  // the one under the finger
  void (^_done)(void);
}
- (instancetype)initWithBar:(UITabBar *)bar items:(NSArray<UITabBarItem *> *)items done:(void (^)(void))done {
  if ((self = [super initWithFrame:bar.superview.bounds])) {
    _bar = bar, _choices = [items copy], _before = bar.items ?: @[], _done = [done copy];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _quiet = [NSMutableArray array];  // the bar is read with the page, what the page covers is not
    for (UIView *v in bar.superview.subviews)
      if (v != bar && !v.accessibilityElementsHidden) v.accessibilityElementsHidden = YES, [_quiet addObject:v];
    _page = [[UIView alloc] initWithFrame:CGRectZero];
    _page.backgroundColor = UIColor.systemBackgroundColor;
    [self addSubview:_page];
    _head = [[UINavigationBar alloc] initWithFrame:CGRectZero];
    UINavigationItem *top = [[UINavigationItem alloc] initWithTitle:@""];
    top.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_apxEnd)];
    _head.items = @[ top ];
    [_page addSubview:_head];
    _cells = [NSMutableArray array];
    for (UITabBarItem *i in _choices) {
      [_cells addObject:picture(i, UIColor.labelColor)];
      [_page addSubview:_cells.lastObject];
    }
    _mark = [[UIView alloc] initWithFrame:CGRectZero];
    _mark.backgroundColor = [UIColor.systemGrayColor colorWithAlphaComponent:.3];
    _mark.layer.cornerRadius = 8;
    _mark.hidden = YES;
    [self addSubview:_mark];
    [self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxDrag:)]];
    [self _apxShowUsed];
  }
  return self;
}
- (void)removeFromSuperview {
  for (UIView *v in _quiet) v.accessibilityElementsHidden = NO;
  _quiet = nil;
  [super removeFromSuperview];
}
- (void)_apxEnd { _done(); }
- (BOOL)isChanged { return ![_bar.items ?: @[] isEqualToArray:_before]; }
- (CGRect)_apxBarFrame { return [_bar.superview convertRect:_bar.frame toView:self]; }
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds, bar = [self _apxBarFrame];
  double low = MAX(0, MIN(bar.origin.y, b.size.height)), top = self.safeAreaInsets.top + 44;
  _page.frame = CGRectMake(0, 0, b.size.width, low);
  _head.frame = CGRectMake(0, self.safeAreaInsets.top, b.size.width, 44);
  // All are on one page, as a finger that moves carries an item and does not scroll.
  NSUInteger across = MAX(1, MIN(floor(b.size.width / 90), 8)), rows = (_cells.count + across - 1) / across, i = 0;
  double w = b.size.width / across, h = rows ? MIN(84, MAX(0, low - top - 16) / rows) : 0;
  for (UIView *cell in _cells) {
    cell.center = CGPointMake(w * (i % across + .5), top + 16 + h * (i / across + .5));
    i++;
  }
}
- (void)_apxShowUsed {
  [_choices enumerateObjectsUsingBlock:^(UITabBarItem *i, NSUInteger at, BOOL *stop) {
    BOOL used = [self->_bar.items containsObject:i];
    self->_cells[at].alpha = used ? .3 : 1;
    self->_cells[at].accessibilityTraits = used ? UIAccessibilityTraitNotEnabled : UIAccessibilityTraitNone;
  }];
}
// The item in the bar at this point, when the user may move it.
- (UITabBarItem *)_apxItemInBarAt:(CGPoint)p {
  if (!CGRectContainsPoint([self _apxBarFrame], p)) return nil;
  for (UITabBarItem *i in _bar.items) {
    CGRect f = [self convertRect:[_bar _apxViewOf:i].bounds fromView:[_bar _apxViewOf:i]];
    if (p.x >= CGRectGetMinX(f) - 2 && p.x < CGRectGetMaxX(f) + 2) return [_choices containsObject:i] ? i : nil;
  }
  return nil;
}
- (void)_apxDrag:(UIPanGestureRecognizer *)pan {
  CGPoint p = [pan locationInView:self];
  if (pan.state == UIGestureRecognizerStateBegan) {
    CGPoint moved = [pan translationInView:self], from = CGPointMake(p.x - moved.x, p.y - moved.y);
    _item = [self _apxItemInBarAt:from];
    for (NSUInteger i = 0; i < _cells.count && !_item; i++)
      if (CGRectContainsPoint(_cells[i].frame, from) && ![_bar.items containsObject:_choices[i]]) _item = _choices[i];
    if (!_item) return;
    _carried = picture(_item, self.tintColor);
    [self addSubview:_carried];
  }
  if (!_item) return;
  UITabBarItem *over = [self _apxItemInBarAt:p];
  if (over == _item) over = nil;
  _carried.center = CGPointMake(p.x, p.y - 20);
  _mark.hidden = !over;
  if (over) {
    UIView *v = [_bar _apxViewOf:over];
    _mark.frame = [self convertRect:v.bounds fromView:v];
  }
  if (pan.state != UIGestureRecognizerStateEnded && pan.state != UIGestureRecognizerStateCancelled) return;
  if (over && pan.state == UIGestureRecognizerStateEnded) {
    NSMutableArray *items = [_bar.items mutableCopy];
    NSUInteger to = [items indexOfObjectIdenticalTo:over], was = [items indexOfObjectIdenticalTo:_item];
    if (was != NSNotFound) items[was] = over;
    items[to] = _item;
    [_bar setItems:items animated:YES];
    [self _apxShowUsed];
  }
  [_carried removeFromSuperview];
  _carried = nil, _item = nil, _mark.hidden = YES;
}
@end
