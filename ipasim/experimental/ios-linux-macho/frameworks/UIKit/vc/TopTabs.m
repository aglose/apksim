// The tab bar at the top of an iPad's screen, in one row with the navigation bar (iOS 18). As documented it scrolls when it is full, has the button
// that turns it into the sidebar at its start, and shows only the pictures of pinned tabs, at its end.
// UNDOCUMENTED: all sizes, and that the other tabs show their titles alone.
#import "Tabs_Private.h"

@interface ApxTopTab : UIControl
@property(nonatomic, strong) UITabBarItem *item;
@property(nonatomic) BOOL isPicture, isProminent;
@end
@implementation ApxTopTab {
  UILabel *_label, *_badge;
  UIImageView *_picture;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _label = [[UILabel alloc] initWithFrame:CGRectZero];
    _badge = [[UILabel alloc] initWithFrame:CGRectZero];
    _picture = [[UIImageView alloc] initWithFrame:CGRectZero];
    _picture.contentMode = UIViewContentModeCenter;
    _badge.font = [UIFont systemFontOfSize:12];
    _badge.textAlignment = NSTextAlignmentCenter;
    _badge.textColor = UIColor.whiteColor;
    _badge.clipsToBounds = YES;
    _badge.layer.cornerRadius = 8;
    for (UIView *v in @[ _label, _picture, _badge ]) [self addSubview:v];
    self.layer.cornerRadius = 15;
  }
  return self;
}
- (BOOL)_apxActsOnTap { return YES; }
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return _item.accessibilityLabel ?: _item.title; }
- (NSString *)accessibilityValue { return _item.accessibilityValue ?: _item.badgeValue; }
- (NSString *)accessibilityHint { return _item.accessibilityHint; }
- (NSString *)accessibilityIdentifier { return _item.accessibilityIdentifier; }
- (UIAccessibilityTraits)accessibilityTraits {
  return UIAccessibilityTraitButton | (self.selected ? UIAccessibilityTraitSelected : 0) | (self.enabled ? 0 : UIAccessibilityTraitNotEnabled);
}
- (void)show {
  BOOL on = self.selected, picture = _isPicture || !_item.title.length;
  self.enabled = _item.enabled;
  UIColor *tint = !_item.enabled ? UIColor.tertiaryLabelColor : _isProminent ? UIColor.whiteColor : on ? self.tintColor : UIColor.labelColor;
  self.backgroundColor = _isProminent ? self.tintColor : on ? UIColor.tertiarySystemFillColor : nil;
  _label.hidden = picture, _picture.hidden = !picture;
  _label.font = [UIFont systemFontOfSize:15 weight:on ? UIFontWeightSemibold : UIFontWeightMedium];
  _label.text = _item.title;
  _label.textColor = _picture.tintColor = tint;
  _picture.image = on && _item.selectedImage ? _item.selectedImage : _item.image;
  _badge.text = _item.badgeValue;
  _badge.hidden = !_item.badgeValue.length;
  _badge.backgroundColor = _item.badgeColor ?: UIColor.systemRedColor;
  [self setNeedsLayout];
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  [self show];
}
- (double)badgeWidth { return _badge.hidden ? 0 : MAX(16, ceil(_badge.intrinsicContentSize.width) + 8); }
- (double)width {
  double more = self.badgeWidth;
  return (_picture.hidden ? ceil(_label.intrinsicContentSize.width) + 24 : 40) + (more ? more + 4 : 0);
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  double more = self.badgeWidth, room = b.size.width - (more ? more + 4 : 0), h = _label.intrinsicContentSize.height;
  BOOL rtl = apx_right_to_left(self);
  _picture.frame = CGRectMake(rtl ? b.size.width - room : 0, 0, room, b.size.height);
  double w = ceil(_label.intrinsicContentSize.width);
  _label.frame = CGRectMake(rtl ? b.size.width - 12 - w : 12, apx_pixel((b.size.height - h) / 2), w, h);
  _badge.frame = CGRectMake(rtl ? 8 : b.size.width - 8 - more, (b.size.height - 16) / 2, more, 16);
}
@end

@interface ApxTopTabs () <UIDragInteractionDelegate, UIDropInteractionDelegate>
@end
@implementation ApxTopTabs {
  UIVisualEffectView *_plate;
  UIScrollView *_scroll;
  UIButton *_button;
  NSArray<UITabBarItem *> *_items, *_pinned;
  NSMutableArray<ApxTopTab *> *_tabs;  // those of _items, then those of _pinned
  __weak UITabBarItem *_chosen;
  UITab *_carried;                     // the user drags it out of the bar
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _items = _pinned = @[];
    _tabs = [NSMutableArray array];
    _plate = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
    _plate.clipsToBounds = YES;
    _plate.layer.cornerRadius = 18;
    [self addSubview:_plate];
    _scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _scroll.showsHorizontalScrollIndicator = NO;
    _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [_plate.contentView addSubview:_scroll];
    _button = [UIButton buttonWithType:UIButtonTypeSystem];
    [_button setImage:[UIImage systemImageNamed:@"sidebar.left"] forState:UIControlStateNormal];
    _button.accessibilityLabel = @"Show Sidebar";
    [_button addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [_plate.contentView addSubview:_button];
    [self addInteraction:[[UIDragInteraction alloc] initWithDelegate:self]];
    [self addInteraction:[[UIDropInteraction alloc] initWithDelegate:self]];
  }
  return self;
}
// The navigation bar's buttons are beside the plate.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
  UIView *hit = [super hitTest:point withEvent:event];
  return hit == self ? nil : hit;
}
- (void)toggle { [_owner _apxToggleSidebar]; }
- (void)pick:(ApxTopTab *)tab { [_owner _apxPickItem:tab.item]; }
- (CGRect)plate {
  [self layoutIfNeeded];
  return _plate.frame;
}
- (UIView *)viewOf:(UITabBarItem *)item {
  for (ApxTopTab *t in _tabs) if (t.item == item) return t;
  return nil;
}
- (void)showItems:(NSArray<UITabBarItem *> *)items pinned:(NSArray<UITabBarItem *> *)pinned chosen:(UITabBarItem *)chosen prominent:(UITabBarItem *)prominent {
  NSArray *all = [items arrayByAddingObjectsFromArray:pinned];
  BOOL moved = _chosen != chosen;
  _items = [items copy], _pinned = [pinned copy], _chosen = chosen;
  NSMutableArray<ApxTopTab *> *old = _tabs, *now = [NSMutableArray array];
  for (UITabBarItem *i in all) {
    ApxTopTab *t = nil;
    for (ApxTopTab *o in old) if (o.item == i) t = o;
    if (!t) {
      t = [[ApxTopTab alloc] initWithFrame:CGRectZero];
      t.item = i;
      [t addTarget:self action:@selector(pick:) forControlEvents:UIControlEventTouchUpInside];
    }
    BOOL pin = now.count >= items.count;
    UIView *into = pin ? _plate.contentView : _scroll;
    if (t.superview != into) [into addSubview:t];
    t.isPicture = pin && i.image, t.isProminent = i == prominent, t.selected = i == chosen;
    [t show];
    [now addObject:t];
  }
  for (ApxTopTab *o in old) if (![now containsObject:o]) [o removeFromSuperview];
  _tabs = now;
  [self setNeedsLayout];
  if (!moved) return;
  [self layoutIfNeeded];
  UIView *v = [self viewOf:chosen];
  if (v.superview == _scroll) [_scroll scrollRectToVisible:v.frame animated:self.window != nil];
}
- (void)setHasButton:(BOOL)has { if (has != _hasButton) _hasButton = has, [self setNeedsLayout]; }
- (void)setMost:(double)most { if (most != _most) _most = most, [self setNeedsLayout]; }
- (void)setIsEditing:(BOOL)editing {
  _isEditing = editing;
  _plate.layer.borderColor = self.tintColor.CGColor;
  _plate.layer.borderWidth = editing ? 1 : 0;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  double head = _hasButton ? 40 : 3, tail = 3, x = 0;
  BOOL rtl = apx_right_to_left(self);
  for (NSUInteger i = _items.count; i < _tabs.count; i++) tail += _tabs[i].width;
  for (NSUInteger i = 0; i < _items.count; i++) x += _tabs[i].width;
  double width = MIN(MAX(80, head + x + tail), _most > 0 ? _most : b.size.width), room = MAX(0, width - head - tail), content = x;
  _plate.frame = CGRectMake(apx_pixel((b.size.width - width) / 2), apx_pixel((b.size.height - 36) / 2), width, 36);
  _button.hidden = !_hasButton;
  _button.frame = CGRectMake(rtl ? width - 40 : 0, 0, 40, 36);
  _scroll.frame = CGRectMake(rtl ? tail : head, 0, room, 36);
  _scroll.contentSize = CGSizeMake(MAX(room, content), 36);
  _scroll.scrollEnabled = content > room + .5;
  x = 0;
  for (NSUInteger i = 0; i < _tabs.count; i++) {
    ApxTopTab *t = _tabs[i];
    double w = t.width, across = i < _items.count ? MAX(room, content) : width;
    if (i == _items.count) x = width - tail;
    t.frame = CGRectMake(rtl ? across - x - w : x, 3, w, 30);
    x += w;
  }
}

// ---- Arranged by the user, and what the app takes on a tab ----

- (ApxTopTab *)at:(CGPoint)p {
  for (ApxTopTab *t in _tabs) if (CGRectContainsPoint([self convertRect:t.bounds fromView:t], p)) return t;
  return nil;
}
- (UITab *)carriedIn:(id<UIDragDropSession>)session {
  id x = session.items.firstObject.localObject;
  return _isEditing && session.items.count == 1 && [x isKindOfClass:[UITab class]] && ((UITab *)x).tabBarController == _owner ? x : nil;
}
- (NSArray<UIDragItem *> *)dragInteraction:(UIDragInteraction *)interaction itemsForBeginningSession:(id<UIDragSession>)session {
  UITab *tab = _isEditing ? [_owner _apxTabOf:[self at:[session locationInView:self]].item] : nil;
  if (!tab || ![_owner._apxBarTabs containsObject:tab]) return @[];
  UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:[[NSItemProvider alloc] initWithObject:tab.title]];
  item.localObject = _carried = tab;
  return @[ item ];
}
- (UITargetedDragPreview *)dragInteraction:(UIDragInteraction *)interaction previewForLiftingItem:(UIDragItem *)item session:(id<UIDragSession>)session {
  UIView *v = [self viewOf:[(UITab *)item.localObject _apxItem]];
  return v ? [[UITargetedDragPreview alloc] initWithView:v parameters:[UIDragPreviewParameters new]] : nil;
}
// As documented: one that is dropped beside the bar leaves it, unless its placement keeps it there.
- (void)dragInteraction:(UIDragInteraction *)interaction session:(id<UIDragSession>)session didEndWithOperation:(UIDropOperation)operation {
  UITab *tab = _carried;
  _carried = nil;
  if (!tab || operation == UIDropOperationMove || tab.preferredPlacement == UITabPlacementMovable || CGRectContainsPoint(_plate.frame, [session locationInView:self])) return;
  NSMutableArray *names = [[_owner._apxBarTabs valueForKey:@"identifier"] mutableCopy];
  [names removeObject:tab.identifier];
  [_owner _apxBarHas:names];
}
- (BOOL)dropInteraction:(UIDropInteraction *)interaction canHandleSession:(id<UIDropSession>)session { return YES; }
- (UIDropProposal *)dropInteraction:(UIDropInteraction *)interaction sessionDidUpdate:(id<UIDropSession>)session {
  UITab *carried = [self carriedIn:session];
  UIDropOperation op;
  if (carried) {
    UITabPlacement p = carried.preferredPlacement;
    op = p == UITabPlacementFixed || p == UITabPlacementPinned || p == UITabPlacementSidebarOnly ? UIDropOperationForbidden : UIDropOperationMove;
  } else {
    op = [_owner _apxDrop:session on:[_owner _apxTabOf:[self at:[session locationInView:self]].item] ask:YES];
  }
  return [[UIDropProposal alloc] initWithDropOperation:op];
}
- (void)dropInteraction:(UIDropInteraction *)interaction performDrop:(id<UIDropSession>)session {
  CGPoint p = [session locationInView:self];
  UITab *carried = [self carriedIn:session];
  if (!carried) return (void)[_owner _apxDrop:session on:[_owner _apxTabOf:[self at:p].item] ask:NO];
  NSMutableArray<UITab *> *all = [_owner._apxBarTabs mutableCopy];
  [all removeObjectIdenticalTo:carried];
  NSUInteger at = 0;
  BOOL rtl = apx_right_to_left(self);
  for (UITab *t in all) {
    UIView *v = [self viewOf:t._apxItem];
    double middle = [self convertPoint:CGPointMake(CGRectGetMidX(v.bounds), 0) fromView:v].x;
    if (rtl ? p.x > middle : p.x < middle) break;
    at++;
  }
  [all insertObject:carried atIndex:at];
  [_owner _apxBarHas:[all valueForKey:@"identifier"]];
}
@end

CGRect apx_tabs_over(UIView *bar) {
  for (UIResponder *r = bar.nextResponder; r; r = r.nextResponder) {
    if (![r isKindOfClass:[UITabBarController class]]) continue;
    for (UIView *v in ((UITabBarController *)r).viewIfLoaded.subviews) {
      if (![v isKindOfClass:[ApxTopTabs class]] || v.hidden) continue;
      CGRect f = [bar convertRect:((ApxTopTabs *)v).plate fromView:v];
      // A bar beside the primary column of a split view may have the tabs over it in part or not at all.
      if (f.origin.y < 44 && CGRectGetMaxY(f) > 0 && CGRectGetMaxX(f) > 0 && f.origin.x < bar.bounds.size.width) return f;
    }
  }
  return CGRectNull;
}
