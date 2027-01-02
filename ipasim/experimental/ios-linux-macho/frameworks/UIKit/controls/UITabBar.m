#import "Bars_Private.h"

// iOS's names for a tab and its picture, and like there the tabs are the bar's subviews: tab bars of an app's own move them
// to make room for a button in the middle, and animate the picture.
@interface UITabBarSwappableImageView : UIImageView
@end
@implementation UITabBarSwappableImageView
@end
@interface UITabBarButtonLabel : UILabel
@end
@implementation UITabBarButtonLabel
@end
@interface _UIBadgeView : UILabel
@end
@implementation _UIBadgeView
@end
@interface UITabBarButton : UIControl
@property(nonatomic, weak) UITabBarItem *item;
@property(nonatomic, strong) UIImageView *icon;
@property(nonatomic, strong) UILabel *title, *badge;
@property(nonatomic) BOOL isSmall;
@end
@implementation UITabBarButton
- (BOOL)_apxActsOnTap { return YES; }
- (BOOL)isAccessibilityElement { return self.alpha > 0; }
- (NSString *)accessibilityLabel { return _item.accessibilityLabel ?: _item.title; }
- (NSString *)accessibilityValue { return _item.badgeValue; }
- (NSString *)accessibilityIdentifier { return _item.accessibilityIdentifier; }
- (UIAccessibilityTraits)accessibilityTraits {
  return UIAccessibilityTraitButton | (self.selected ? UIAccessibilityTraitSelected : 0) |
         (self.enabled ? 0 : UIAccessibilityTraitNotEnabled);
}
- (void)layoutSubviews {
  [super layoutSubviews];
  double w = self.bounds.size.width, h = _title.intrinsicContentSize.height;
  UIOffset shift = _item.titlePositionAdjustment;
  BOOL both = _item.title.length > 0 && !_isSmall;
  _icon.frame = UIEdgeInsetsInsetRect(CGRectMake(0, both ? 3 : 5, w, both ? 30 : 38), _item.imageInsets);
  _title.frame = CGRectMake(shift.horizontal, apx_pixel(41 - h / 2 + shift.vertical), w, h);
  if (_badge) _badge.frame = CGRectMake(w / 2 + 4, 2, MAX(18, _badge.intrinsicContentSize.width + 10), 18);
}
@end

@interface UITabBar () <ApxBar>
@end
@implementation UITabBar {
  NSArray<UITabBarItem *> *_all;
  NSMutableArray<UITabBarButton *> *_buttons;
  _UIBarBackground *_backdrop;
  __weak UITabBarItem *_chosen;
  __weak UIScrollEdgeEffect *_edge;
  BOOL _notUnder;  // no content under it: the scroll edge appearance
  ApxTabPicker *_picker;
  void (^_pickerEnds)(BOOL changed, BOOL gone);
  BOOL _isSmall;   // only the picture of the tab that is on, at the leading edge
}
@dynamic tintColor;
- (void)_apxSetUp {
  _translucent = YES;
  _standardAppearance = [[UITabBarAppearance alloc] init];
  _backdrop = [[_UIBarBackground alloc] initWithFrame:CGRectZero];
  _buttons = [NSMutableArray array];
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
    self.selectedItem = [c decodeObjectForKey:@"UISelectedItem"];
  }
  return self;
}
- (NSArray<UITabBarItem *> *)items { return _all; }
- (void)setItems:(NSArray<UITabBarItem *> *)items { [self setItems:items animated:NO]; }
- (void)setItems:(NSArray<UITabBarItem *> *)items animated:(BOOL)animated {
  for (UITabBarItem *old in _all)
    if (![items containsObject:old]) old->_owner = nil;
  _all = [items copy];
  for (UITabBarItem *i in _all) i->_owner = self;
  UITabBarItem *chosen = _chosen;
  if (chosen && ![_all containsObject:chosen]) _chosen = nil;
  while (_buttons.count > _all.count) {
    [_buttons.lastObject removeFromSuperview];
    [_buttons removeLastObject];
  }
  while (_buttons.count < _all.count) {
    UITabBarButton *b = [[UITabBarButton alloc] initWithFrame:CGRectZero];
    b.icon = [[UITabBarSwappableImageView alloc] initWithFrame:CGRectZero];
    b.icon.contentMode = UIViewContentModeCenter;
    b.title = [[UITabBarButtonLabel alloc] initWithFrame:CGRectZero];
    b.title.textAlignment = NSTextAlignmentCenter;
    [b addSubview:b.icon];
    [b addSubview:b.title];
    [b addTarget:self action:@selector(_apxTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:b];
    [_buttons addObject:b];
  }
  [self setNeedsLayout];
}
- (UIView *)_apxViewOf:(UITabBarItem *)item {
  [self layoutIfNeeded];
  for (UITabBarButton *b in _buttons)
    if (b.item == item) return b;
  return nil;
}
- (UITabBarItem *)selectedItem { return _chosen; }
- (void)setSelectedItem:(UITabBarItem *)item {
  _chosen = item;
  [self setNeedsLayout];
}
- (void)_apxTapped:(UITabBarButton *)button {
  UITabBarItem *item = button.item;
  if (!item) return;
  id<UITabBarDelegate> d = _delegate;
  if (![self._apxController isKindOfClass:[UITabBarController class]]) self.selectedItem = item;
  if ([d respondsToSelector:@selector(tabBar:didSelectItem:)]) [d tabBar:self didSelectItem:item];
}
// ---- The user changes what is in it ----
- (BOOL)isCustomizing { return _picker != nil; }
- (void)beginCustomizingItems:(NSArray<UITabBarItem *> *)items {
  if ([self._apxController isKindOfClass:[UITabBarController class]])
    [NSException raise:NSInternalInconsistencyException format:@"The tab bar of a tab bar controller is customized through the controller."];
  if (_picker || !self.superview) return;
  items = [items copy] ?: @[];
  id<UITabBarDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(tabBar:willBeginCustomizingItems:)]) [d tabBar:self willBeginCustomizingItems:items];
  __weak UITabBar *me = self;
  [self _apxCustomize:items
      began:^{
        id<UITabBarDelegate> d = me.delegate;
        if ([d respondsToSelector:@selector(tabBar:didBeginCustomizingItems:)]) [d tabBar:me didBeginCustomizingItems:items];
      }
      ends:^(BOOL changed, BOOL gone) {
        id<UITabBarDelegate> d = me.delegate;
        if (!gone && [d respondsToSelector:@selector(tabBar:willEndCustomizingItems:changed:)])
          [d tabBar:me willEndCustomizingItems:me.items ?: @[] changed:changed];
        if (gone && [d respondsToSelector:@selector(tabBar:didEndCustomizingItems:changed:)])
          [d tabBar:me didEndCustomizingItems:me.items ?: @[] changed:changed];
      }];
}
- (void)_apxCustomize:(NSArray<UITabBarItem *> *)items began:(void (^)(void))began ends:(void (^)(BOOL, BOOL))ends {
  if (_picker || !self.superview) return;
  __weak UITabBar *me = self;
  ApxTabPicker *picker = _picker = [[ApxTabPicker alloc] initWithBar:self items:items done:^{ [me endCustomizingAnimated:YES]; }];
  _pickerEnds = [ends copy];
  [self.superview addSubview:picker];
  [picker layoutIfNeeded];
  picker.transform = CGAffineTransformMakeTranslation(0, picker.bounds.size.height);
  [UIView animateWithDuration:.35 animations:^{ picker.transform = CGAffineTransformIdentity; } completion:^(BOOL finished) { if (began) began(); }];
}
- (BOOL)endCustomizingAnimated:(BOOL)animated {
  ApxTabPicker *picker = _picker;
  if (!picker) return NO;
  BOOL changed = picker.isChanged;
  void (^ends)(BOOL, BOOL) = _pickerEnds;
  _picker = nil, _pickerEnds = nil;
  if (ends) ends(changed, NO);
  picker.userInteractionEnabled = NO;
  void (^gone)(BOOL) = ^(BOOL finished) {
    [picker removeFromSuperview];
    if (ends) ends(changed, YES);
  };
  if (animated) [UIView animateWithDuration:.35 animations:^{ picker.transform = CGAffineTransformMakeTranslation(0, picker.bounds.size.height); } completion:gone];
  else gone(YES);
  return changed;
}
- (UIView *)_backgroundView { return _backdrop; }  // private on iOS too, like the navigation bar's
- (UIViewController *)_apxController { return self.superview._apxViewController; }
- (void)_apxItemsChanged { [self setNeedsLayout]; }
- (void)setHidden:(BOOL)hidden {
  if (hidden == self.hidden) return;
  [super setHidden:hidden];
  [self.superview setNeedsLayout];  // a tab bar controller gives its room to the content
}
- (void)_apxChanged { [self setNeedsLayout]; }
- (BOOL)_apxIsSmall { return _isSmall; }
- (void)set_apxIsSmall:(BOOL)small {
  if (small == _isSmall) return;
  _isSmall = small;
  [self setNeedsLayout];
}
- (void)_apxSetEdge:(UIScrollEdgeEffect *)edge {
  _edge = edge;
  [self setNeedsLayout];
}
- (void)_apxSetScrolledUnder:(BOOL)under {
  if (under == !_notUnder) return;
  _notUnder = !under;
  [self setNeedsLayout];
}

#define CHANGE(type, setter, ivar) \
  -(void)setter : (type)value {    \
    ivar = value;                  \
    [self _apxChanged];            \
  }
CHANGE(UIColor *, setBarTintColor, _barTintColor)
CHANGE(UIColor *, setUnselectedItemTintColor, _unselectedItemTintColor)
CHANGE(UIImage *, setBackgroundImage, _backgroundImage)
CHANGE(UIImage *, setShadowImage, _shadowImage)
CHANGE(UIBarStyle, setBarStyle, _barStyle)
CHANGE(BOOL, setTranslucent, _translucent)
CHANGE(UITabBarAppearance *, setScrollEdgeAppearance, _scrollEdgeAppearance)
- (void)setStandardAppearance:(UITabBarAppearance *)appearance {
  _standardAppearance = appearance ?: [[UITabBarAppearance alloc] init];
  [self setNeedsLayout];
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  [self setNeedsLayout];
}
- (CGSize)sizeThatFits:(CGSize)size {
  double w = size.width > 0 && size.width < 1e6 ? size.width : self.superview.bounds.size.width;
  return CGSizeMake(w, 49 + self.window.safeAreaInsets.bottom);
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 49); }

- (UITabBarAppearance *)_apxAppearance {
  UITabBarAppearance *a = _barTintColor || _backgroundImage ? _standardAppearance : (id)apx_edge_look(_standardAppearance, _edge);
  if (_notUnder) {
    a = _scrollEdgeAppearance;
    if (a) return a;
    a = [_standardAppearance copy];
    [a configureWithTransparentBackground];
  }
  if (!_barTintColor && !_backgroundImage && !_shadowImage && _barStyle == UIBarStyleDefault) return a;
  a = [a copy];
  if (_barStyle != UIBarStyleDefault && !_notUnder) a.backgroundEffect = nil, a.backgroundColor = UIColor.blackColor;
  if (_barTintColor && !_notUnder) a.backgroundEffect = nil, a.backgroundColor = _barTintColor;
  if (_backgroundImage) a.backgroundEffect = nil, a.backgroundImage = _backgroundImage;
  if (_shadowImage) a.shadowColor = nil, a.shadowImage = _shadowImage.size.width > 0 ? _shadowImage : nil;
  return a;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  UITabBarAppearance *look = [self _apxAppearance];
  _backdrop.frame = b;
  [_backdrop showAppearance:look hairlineAtBottom:NO];
  [self sendSubviewToBack:_backdrop];
  NSUInteger n = _buttons.count;
  if (!n) return;
  double w = b.size.width / n;
  BOOL rtl = apx_right_to_left(self);
  UITabBarItem *chosen = _chosen;
  for (NSUInteger i = 0; i < n; i++) {
    UITabBarButton *button = _buttons[i];
    UITabBarItem *item = _all[i];
    BOOL on = item == chosen;
    apx_apply_item_appearance(item, self);
    button.item = item;
    button.selected = on;
    button.enabled = item.enabled;
    button.frame = _isSmall ? CGRectMake(rtl ? b.size.width - 72 : 8, 1, 64, 42) : CGRectMake(round((rtl ? n - 1 - i : i) * w) + 2, 1, round(w) - 4, 48);
    button.alpha = _isSmall && !on ? 0 : 1;
    button.title.alpha = _isSmall ? 0 : 1;
    button.isSmall = _isSmall;
    UITabBarItemStateAppearance *state =
        on ? look.stackedLayoutAppearance.selected : look.stackedLayoutAppearance.normal;
    UIColor *tint = on ? self.tintColor : (_unselectedItemTintColor ?: UIColor.secondaryLabelColor);
    if (!item.enabled) tint = UIColor.tertiaryLabelColor;
    button.icon.tintColor = state.iconColor ?: tint;
    button.icon.image = on && item.selectedImage ? item.selectedImage : item.image;
    NSMutableDictionary *text = [NSMutableDictionary dictionary];
    text[NSFontAttributeName] = [UIFont systemFontOfSize:10 weight:UIFontWeightMedium];
    text[NSForegroundColorAttributeName] = tint;
    [text addEntriesFromDictionary:state.titleTextAttributes ?: @{}];
    [text addEntriesFromDictionary:[item titleTextAttributesForState:on ? UIControlStateSelected : UIControlStateNormal]
                                       ?: @{}];
    button.title.attributedText =
        item.title.length ? [[NSAttributedString alloc] initWithString:item.title attributes:text] : nil;
    [self _apxBadge:button look:state];
    [button setNeedsLayout];
  }
}
- (void)_apxBadge:(UITabBarButton *)button look:(UITabBarItemStateAppearance *)look {
  NSString *value = button.item.badgeValue;
  if (!value) {
    [button.badge removeFromSuperview];
    button.badge = nil;
    return;
  }
  if (!button.badge) {
    button.badge = [[_UIBadgeView alloc] initWithFrame:CGRectZero];
    button.badge.font = [UIFont systemFontOfSize:13];
    button.badge.textAlignment = NSTextAlignmentCenter;
    button.badge.clipsToBounds = YES;
    button.badge.layer.cornerRadius = 9;
    [button addSubview:button.badge];
  }
  button.badge.textColor = UIColor.whiteColor;
  button.badge.backgroundColor = button.item.badgeColor ?: look.badgeBackgroundColor ?: UIColor.systemRedColor;
  button.badge.text = value;
}
@end
