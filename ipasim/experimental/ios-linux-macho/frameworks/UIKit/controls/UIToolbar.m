#import "Bars_Private.h"

@interface UIToolbar () <ApxBar>
@end
@implementation UIToolbar {
  __weak UIScrollEdgeEffect *_edge;
  NSArray<UIBarButtonItem *> *_all;
  _UIBarBackground *_backdrop;
  UIImage *_background, *_shadow;
}
@dynamic tintColor;
- (void)_apxSetUp {
  _translucent = YES;
  _standardAppearance = [[UIToolbarAppearance alloc] init];
  _backdrop = [[_UIBarBackground alloc] initWithFrame:CGRectZero];
  [self addSubview:_backdrop];
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    self.items = [c decodeObjectForKey:@"UIItems"];
  }
  return self;
}
- (UIView *)_backgroundView { return _backdrop; }  // private on iOS too, like the navigation bar's
- (UIBarPosition)barPosition {
  id<UIToolbarDelegate> d = _delegate;
  return [d respondsToSelector:@selector(positionForBar:)] ? [d positionForBar:self] : UIBarPositionBottom;
}
- (NSArray<UIBarButtonItem *> *)items { return _all; }
- (void)setItems:(NSArray<UIBarButtonItem *> *)items { [self setItems:items animated:NO]; }
- (void)setItems:(NSArray<UIBarButtonItem *> *)items animated:(BOOL)animated {
  for (UIBarButtonItem *old in _all)
    if (![items containsObject:old]) [old.view removeFromSuperview], old->_owner = nil;
  _all = [items copy];
  for (UIBarButtonItem *i in _all) i->_owner = self;
  [self setNeedsLayout];
}
- (void)_apxItemsChanged { [self setNeedsLayout]; }
- (void)_apxChanged { [self setNeedsLayout]; }
#define CHANGE(type, setter, ivar) \
  -(void)setter : (type)value {    \
    ivar = value;                  \
    [self _apxChanged];            \
  }
CHANGE(UIColor *, setBarTintColor, _barTintColor)
CHANGE(UIBarStyle, setBarStyle, _barStyle)
CHANGE(BOOL, setTranslucent, _translucent)
CHANGE(UIToolbarAppearance *, setCompactAppearance, _compactAppearance)
CHANGE(UIToolbarAppearance *, setScrollEdgeAppearance, _scrollEdgeAppearance)
- (void)setStandardAppearance:(UIToolbarAppearance *)appearance {
  _standardAppearance = appearance ?: [[UIToolbarAppearance alloc] init];
  [self setNeedsLayout];
}
- (void)setBackgroundImage:(UIImage *)image
        forToolbarPosition:(UIBarPosition)position
                barMetrics:(UIBarMetrics)metrics {
  _background = image;
  [self setNeedsLayout];
}
- (UIImage *)backgroundImageForToolbarPosition:(UIBarPosition)position barMetrics:(UIBarMetrics)metrics {
  return _background;
}
- (void)setShadowImage:(UIImage *)image forToolbarPosition:(UIBarPosition)position {
  _shadow = image;
  [self setNeedsLayout];
}
- (UIImage *)shadowImageForToolbarPosition:(UIBarPosition)position { return _shadow; }
- (void)_apxSetEdge:(UIScrollEdgeEffect *)edge {
  _edge = edge;
  [self setNeedsLayout];
}
- (CGSize)sizeThatFits:(CGSize)size {
  return CGSizeMake(size.width > 0 && size.width < 1e6 ? size.width : self.superview.bounds.size.width, 44);
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 44); }

- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  UIEdgeInsets safe = self.safeAreaInsets;
  UIToolbarAppearance *look = _barTintColor || _background ? _standardAppearance : (id)apx_edge_look(_standardAppearance, _edge);
  if (_barTintColor || _background || _shadow || _barStyle != UIBarStyleDefault) {
    look = [look copy];
    if (_barStyle != UIBarStyleDefault) look.backgroundEffect = nil, look.backgroundColor = UIColor.blackColor;
    if (_barTintColor) look.backgroundEffect = nil, look.backgroundColor = _barTintColor;
    if (_background) look.backgroundEffect = nil, look.backgroundImage = _background;
    if (_shadow) look.shadowColor = nil, look.shadowImage = _shadow.size.width > 0 ? _shadow : nil;
  }
  // A bar that ends where the safe area does reaches down to the screen's edge.
  double below = 0;
  if (self.window) {
    double bottom = [self convertPoint:CGPointMake(0, b.size.height) toView:nil].y,
           screen = self.window.bounds.size.height;
    if (bottom < screen && fabs(screen - bottom - self.window.safeAreaInsets.bottom) < 1) below = screen - bottom;
  }
  _backdrop.frame = CGRectMake(0, 0, b.size.width, b.size.height + below);
  [_backdrop showAppearance:look hairlineAtBottom:NO];
  [self sendSubviewToBack:_backdrop];

  double fixed = 0, flexible = 0;
  double height = MIN(b.size.height - safe.bottom, 44);
  double side = apx_side_margin(b.size.width);
  CGRect area = CGRectMake(safe.left + side, 0, b.size.width - safe.left - safe.right - 2 * side, height);
  NSMutableArray<NSNumber *> *widths = [NSMutableArray array];
  BOOL after = NO;  // the item before is a button: buttons side by side keep a gap
  for (UIBarButtonItem *i in _all) {
    double w = 0;
    if (i->_isFlexible) {
      flexible++;
      after = NO;
    } else if (i->_isSpace) {
      w = i.width;
      after = NO;
    } else if (!i.hidden) {
      apx_place_items(self, self, @[ i ], look.buttonAppearance, look.doneButtonAppearance, 0, NO, area);
      w = i.view.bounds.size.width;
      if (after) fixed += 8;
      after = YES;
    }
    fixed += w;
    [widths addObject:@(w)];
  }
  double spare = MAX(0, area.size.width - fixed), x = CGRectGetMinX(area);
  BOOL rtl = apx_right_to_left(self);
  after = NO;
  NSUInteger k = 0;
  for (UIBarButtonItem *i in _all) {
    double w = widths[k++].doubleValue;
    if (i->_isFlexible) {
      x += spare / flexible;
      after = NO;
    } else if (i->_isSpace) {
      x += w;
      after = NO;
    } else if (!i.hidden) {
      if (after) x += 8;
      double mid = rtl ? b.size.width - x - w / 2 : x + w / 2;
      i.view.center = CGPointMake(apx_pixel(mid - w / 2) + w / 2, i.view.center.y);
      x += w;
      after = YES;
    }
  }
}
@end
