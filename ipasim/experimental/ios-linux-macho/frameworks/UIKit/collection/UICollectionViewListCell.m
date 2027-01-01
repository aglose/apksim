#import "UICollectionView_Private.h"
#include <math.h>

static const double kMargin = 16, kLow = 44;

// An accessory in sight and its view.
@interface ApxShownAccessory : NSObject {
 @public
  UICellAccessory *_accessory;
  UIView *_view;
}
@end
@implementation ApxShownAccessory
@end

@implementation UICollectionViewListCell {
  NSArray<ApxShownAccessory *> *_marks;  // from the leading edge to the trailing one
  NSUInteger _leading;                   // how many of them are before the content
  UIView *_line, *_topLine;
  UILayoutGuide *_guide;
  NSLayoutConstraint *_guideLeft, *_guideRight;
  ApxSwipeActions *_buttons;
  BOOL _rounded, _clipped;  // by the cell itself
  double _shift;
  BOOL _ownFill;
}
- (void)_apxSetUpList {
  _indentationWidth = 10;
  _indentsAccessories = YES;
  _accessories = @[];
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUpList];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) [self _apxSetUpList];
  return self;
}
- (struct ApxListPlace)_apxPlace {
  static const struct ApxListPlace none;
  return _attributes ? _attributes->_list : none;
}
- (void)_apxApply:(UICollectionViewLayoutAttributes *)a {
  struct ApxListPlace was = [self _apxPlace], now = a->_list;
  [super _apxApply:a];
  if (was.inList == now.inList && was.appearance == now.appearance && was.header == now.header &&
      was.footer == now.footer && was.first == now.first && was.last == now.last && was.line == now.line &&
      was.topLine == now.topLine && was.lineLeading == now.lineLeading && was.lineTrailing == now.lineTrailing)
    return;
  [self setNeedsUpdateConfiguration];
}
- (void)prepareForReuse {
  [super prepareForReuse];
  if (_shift || _buttons) [self _apxSetShift:0 actions:nil];
}

- (UIListContentConfiguration *)defaultContentConfiguration {
  struct ApxListPlace p = [self _apxPlace];
  BOOL plain = p.appearance == UICollectionLayoutListAppearancePlain,
       side = p.appearance >= UICollectionLayoutListAppearanceSidebar;
  if (p.header)
    return side ? [UIListContentConfiguration sidebarHeaderConfiguration]
           : plain ? [UIListContentConfiguration plainHeaderConfiguration]
                   : [UIListContentConfiguration groupedHeaderConfiguration];
  if (p.footer)
    return plain || side ? [UIListContentConfiguration plainFooterConfiguration]
                         : [UIListContentConfiguration groupedFooterConfiguration];
  return side ? [UIListContentConfiguration sidebarCellConfiguration] : [UIListContentConfiguration cellConfiguration];
}

// ---- Background ----

- (void)setBackgroundConfiguration:(UIBackgroundConfiguration *)c {
  _ownFill = c != nil;
  [super setBackgroundConfiguration:c];
  if (!c) [self _apxChanged];
}
- (UIBackgroundConfiguration *)defaultBackgroundConfiguration {
  struct ApxListPlace p = [self _apxPlace];
  if (!p.inList || p.appearance >= UICollectionLayoutListAppearanceSidebar)
    return [UIBackgroundConfiguration clearConfiguration];
  BOOL plain = p.appearance == UICollectionLayoutListAppearancePlain;
  if (p.header || p.footer)
    return plain ? [UIBackgroundConfiguration listPlainHeaderFooterConfiguration]
                 : [UIBackgroundConfiguration listGroupedHeaderFooterConfiguration];
  return plain ? [UIBackgroundConfiguration listPlainCellConfiguration]
               : [UIBackgroundConfiguration listGroupedCellConfiguration];
}
- (void)_apxFill:(UICellConfigurationState *)state {
  struct ApxListPlace p = [self _apxPlace];
  if (_ownFill || !p.inList || !self.automaticallyUpdatesBackgroundConfiguration) return;
  UIBackgroundConfiguration *c = [self defaultBackgroundConfiguration];
  BOOL side = p.appearance >= UICollectionLayoutListAppearanceSidebar, chosen = self.selectedBackgroundView != nil;
  if (side) c.cornerRadius = 10;
  if ((state.selected || state.highlighted) && !chosen && !p.header && !p.footer)
    c.backgroundColor = UIColor.systemGray4Color;
  [super setBackgroundConfiguration:c];
}

// ---- Accessories ----

- (void)setAccessories:(NSArray<UICellAccessory *> *)accessories {
  _accessories = [[NSArray alloc] initWithArray:accessories ?: @[] copyItems:YES];
  [self _apxChanged];
}
- (void)setIndentationLevel:(NSInteger)level {
  if (level == _indentationLevel) return;
  _indentationLevel = level;
  [self _apxChanged];
}
- (void)setIndentationWidth:(CGFloat)width {
  _indentationWidth = width;
  [self _apxChanged];
}
- (void)setIndentsAccessories:(BOOL)on {
  _indentsAccessories = on;
  [self _apxChanged];
}
- (UICellConfigurationState *)configurationState {
  UICellConfigurationState *s = [super configurationState];
  s.swiped = _shift != 0;
  return s;
}
static void place(NSMutableArray<UICellAccessory *> *side, UICellAccessory *a) {
  UICellAccessoryPosition where =
      [a isKindOfClass:[UICellAccessoryCustomView class]] ? ((UICellAccessoryCustomView *)a).position : nil;
  NSUInteger i = where ? where([side copy]) : side.count;
  [side insertObject:a atIndex:MIN(i, side.count)];
}
- (void)_apxDressFor:(UICellConfigurationState *)state {
  [self _apxFill:state];
  NSUInteger shown = _marks.count;
  [self _apxShowAccessories:state];
  if (shown && shown != _marks.count) [_collection _apxRefit:self];
}
- (void)_apxShowAccessories:(UICellConfigurationState *)state {
  if (!_accessories.count && !_marks.count) return;
  NSMutableArray<UICellAccessory *> *before = [NSMutableArray array], *after = [NSMutableArray array];
  for (UICellAccessory *a in _accessories) {
    if (a.hidden || a.displayedState == (state.editing ? UICellAccessoryDisplayedWhenNotEditing
                                                       : UICellAccessoryDisplayedWhenEditing))
      continue;
    place(a._apxLeads ? before : after, a);
  }
  _leading = before.count;
  [before addObjectsFromArray:after];
  NSMutableArray<ApxShownAccessory *> *old = [_marks mutableCopy] ?: [NSMutableArray array],
                                      *now = [NSMutableArray array];
  for (UICellAccessory *a in before) {
    BOOL own = [a isKindOfClass:[UICellAccessoryCustomView class]];
    ApxShownAccessory *m = [[ApxShownAccessory alloc] init], *like = nil;
    for (ApxShownAccessory *o in old)
      if ([o->_accessory class] == [a class] && (!own || o->_view == ((UICellAccessoryCustomView *)a).customView)) {
        like = o;
        break;
      }
    if (like) [old removeObjectIdenticalTo:like];
    m->_accessory = a;
    m->_view = [a _apxView:like ? like->_view : nil state:state cell:self];
    if (!like) [self _apxAdd:m];
    [now addObject:m];
  }
  for (ApxShownAccessory *o in old)
    if (o->_view.superview == self) [o->_view removeFromSuperview];
  _marks = now;
  for (ApxShownAccessory *m in now)  // one that takes the touches of the whole cell leaves the others theirs
    if ([m->_accessory isKindOfClass:UICellAccessoryPopUpMenu.class]) [self insertSubview:m->_view aboveSubview:self.contentView];
  [self setNeedsLayout];
}
- (void)_apxAdd:(ApxShownAccessory *)m {
  UIView *v = m->_view;
  [self addSubview:v];
  NSString *label = m->_accessory._apxLabel;
  if (!label) return;
  v.userInteractionEnabled = YES;
  v.isAccessibilityElement = YES;
  v.accessibilityLabel = label;
  v.accessibilityTraits = UIAccessibilityTraitButton;
  UIGestureRecognizer *g;
  if ([m->_accessory isKindOfClass:[UICellAccessoryReorder class]]) {
    if (!_collection) return;
    g = [[UILongPressGestureRecognizer alloc] initWithTarget:_collection action:@selector(_apxMovePress:)];
    ((UILongPressGestureRecognizer *)g).minimumPressDuration = 0;
  } else {
    g = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxMarkTapped:)];
  }
  [v addGestureRecognizer:g];
}
- (void)_apxMarkTapped:(UIGestureRecognizer *)g {
  for (ApxShownAccessory *m in _marks)
    if (m->_view == g.view) return [self _apxPerform:m->_accessory];
}
- (void)_apxPerform:(UICellAccessory *)a {
  void (^action)(void) = a._apxAction;
  if (action) return action();
  if ([a isKindOfClass:[UICellAccessoryOutlineDisclosure class]]) {
    NSIndexPath *p = [_collection indexPathForCell:self];
    id source = _collection.dataSource;
    if (p && [source isKindOfClass:[UICollectionViewDiffableDataSource class]]) [source _apxToggle:p];
  } else if ([a isKindOfClass:[UICellAccessoryDelete class]]) {
    [_collection _apxRevealSwipe:self];
  }
}
- (BOOL)_apxTappedAsHeader {
  for (ApxShownAccessory *m in _marks) {
    if (![m->_accessory isKindOfClass:[UICellAccessoryOutlineDisclosure class]]) continue;
    UICellAccessoryOutlineDisclosureStyle s = ((UICellAccessoryOutlineDisclosure *)m->_accessory).style;
    if (s == UICellAccessoryOutlineDisclosureStyleCell ||
        (s == UICellAccessoryOutlineDisclosureStyleAutomatic && ![self _apxPlace].header))
      return NO;
    [self _apxPerform:m->_accessory];
    return YES;
  }
  return NO;
}

// ---- Places ----

static double width_of(UIView *v) {
  return v.bounds.size.width > 0 ? v.bounds.size.width : [v sizeThatFits:CGSizeZero].width;
}
static void set_margins(UIView *content, const double margins[2]) {
  // The margins are all of the cell's making: the layout keeps cells clear of the safe area already, and content that
  // is swiped aside must not make room for what it crosses.
  if (content.insetsLayoutMarginsFromSafeArea) content.insetsLayoutMarginsFromSafeArea = NO;
  if (content.preservesSuperviewLayoutMargins) content.preservesSuperviewLayoutMargins = NO;
  NSDirectionalEdgeInsets m = NSDirectionalEdgeInsetsMake(11, margins[0], 11, margins[1]),
                          was = content.directionalLayoutMargins;
  if (memcmp(&m, &was, sizeof m)) content.directionalLayoutMargins = m;
}
// What the accessories leave for the content view, and the margins in it.
- (void)_apxContent:(double[2])from margins:(double[2])margins {
  double indent = _indentationLevel * _indentationWidth;
  double x = kMargin + (_indentsAccessories ? indent : 0), end = 0;
  for (NSUInteger i = 0; i < _leading; i++)
    x += [_marks[i]->_accessory _apxWidth:width_of(_marks[i]->_view)] + (i ? kMargin : 0);
  for (NSUInteger i = _leading; i < _marks.count; i++) {
    double w = [_marks[i]->_accessory _apxWidth:width_of(_marks[i]->_view)];
    end += w + (i > _leading ? 10 : kMargin);
  }
  from[0] = _leading ? x : 0, from[1] = end;
  margins[0] = (_leading ? kMargin : x) + (_indentsAccessories ? 0 : indent),
  margins[1] = _marks.count > _leading ? 8 : kMargin;
}
- (CGSize)_apxSizeFor:(CGSize)size width:(BOOL)fitsWidth height:(BOOL)fitsHeight {
  [self _apxConfigure];
  double from[2], margins[2];
  [self _apxContent:from margins:margins];
  UIView *content = self.contentView;
  set_margins(content, margins);
  double beside = from[0] + from[1];
  CGSize s =
      apx_fitting_size(content, [self _apxConfigured], CGSizeMake(MAX(0, size.width - beside), size.height), fitsWidth, fitsHeight);
  s.width = fitsWidth ? s.width + beside : size.width;
  struct ApxListPlace p = [self _apxPlace];
  if (fitsHeight && !p.header && !p.footer && [content isKindOfClass:[UIListContentView class]])
    s.height = MAX(kLow, s.height);
  return s;
}
- (UILayoutGuide *)separatorLayoutGuide {
  if (_guide) return _guide;
  _guide = [[UILayoutGuide alloc] init];
  [self addLayoutGuide:_guide];
  _guideLeft = [_guide.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kMargin];
  _guideRight = [_guide.trailingAnchor constraintEqualToAnchor:self.trailingAnchor];
  NSLayoutConstraint *low = [_guide.bottomAnchor constraintEqualToAnchor:self.bottomAnchor];
  NSLayoutConstraint *height = [_guide.heightAnchor constraintEqualToConstant:1 / UIScreen.mainScreen.scale];
  _guideLeft.priority = _guideRight.priority = low.priority = height.priority = UILayoutPriorityDefaultLow - 1;
  [NSLayoutConstraint activateConstraints:@[ _guideLeft, _guideRight, low, height ]];
  return _guide;
}
// Where the text begins, from the leading edge: what separators keep to.
- (double)_apxTextStart:(double)otherwise {
  UIView *content = self.contentView;
  if (![content isKindOfClass:[UIListContentView class]]) return otherwise;
  [content layoutIfNeeded];
  for (UIView *v in content.subviews) {
    if (v.hidden || ![v isKindOfClass:[UILabel class]]) continue;
    CGRect f = [self convertRect:v.frame fromView:content];
    return (apx_right_to_left(self) ? self.bounds.size.width - CGRectGetMaxX(f) + _shift : f.origin.x - _shift);
  }
  return otherwise;
}
- (UIView *)_apxLine:(UIView *)line shown:(BOOL)shown from:(double)from to:(double)to y:(double)y {
  if (!shown) {
    [line removeFromSuperview];
    return nil;
  }
  if (!line) {
    line = [[UIView alloc] initWithFrame:CGRectZero];
    line.userInteractionEnabled = NO;
    [self addSubview:line];
  }
  line.backgroundColor = _attributes->_lineColor;
  double w = self.bounds.size.width, thick = 1 / UIScreen.mainScreen.scale;
  line.frame = CGRectMake(apx_right_to_left(self) ? to : from, y, MAX(0, w - from - to), thick);
  return line;
}
- (void)layoutSubviews {
  [self _apxConfigure];
  double from[2], margins[2];
  [self _apxContent:from margins:margins];
  CGSize b = self.bounds.size;
  BOOL rtl = apx_right_to_left(self);
  UIView *content = self.contentView;
  CGRect f = CGRectMake((rtl ? from[1] : from[0]) + _shift, 0, MAX(0, b.width - from[0] - from[1]), b.height);
  if (!CGRectEqualToRect(content.frame, f)) content.frame = f;
  set_margins(content, margins);
  [super layoutSubviews];
  double x = kMargin + (_indentsAccessories ? _indentationLevel * _indentationWidth : 0);
  for (NSUInteger i = 0; i < _marks.count; i++) {
    UIView *v = _marks[i]->_view;
    CGSize s = v.bounds.size;
    if (s.width <= 0) s = [v sizeThatFits:CGSizeZero], v.bounds = (CGRect){CGPointZero, s};
    double slot = [_marks[i]->_accessory _apxWidth:s.width];
    if (i == _leading) x = b.width - from[1];
    v.center = CGPointMake((rtl ? b.width - x - slot / 2 : x + slot / 2) + _shift,
                           apx_pixel((b.height - s.height) / 2) + s.height / 2);
    x += slot + (i + 1 < _leading ? kMargin : 10);
  }
  [self _apxPlaceFill:_shift];

  struct ApxListPlace p = [self _apxPlace];
  double start = p.line || p.topLine || _guide ? [self _apxTextStart:from[0] + margins[0]] : 0, end = 0;
  if (_guide) {
    if (_guideLeft.constant != start) _guideLeft.constant = start;
    CGRect g = _guide.layoutFrame;
    if (g.size.width > 0) {
      start = rtl ? b.width - CGRectGetMaxX(g) : g.origin.x;
      end = rtl ? g.origin.x : b.width - CGRectGetMaxX(g);
    }
  }
  _line = [self _apxLine:_line shown:p.line from:p.lineLeading == CGFLOAT_MAX ? start : p.lineLeading
                      to:MAX(end, p.lineTrailing) y:b.height - 1 / UIScreen.mainScreen.scale];
  _topLine = [self _apxLine:_topLine shown:p.topLine from:p.topLeading == CGFLOAT_MAX ? start : p.topLeading
                         to:p.topTrailing y:0];

  BOOL cards = p.appearance == UICollectionLayoutListAppearanceInsetGrouped && p.inList && (p.first || p.last);
  CALayer *l = self.layer;
  if (cards || _rounded) {  // else the corners are the app's own
    _rounded = cards;
    l.cornerRadius = cards ? 10 : 0;
    l.maskedCorners = (p.first || !cards ? kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner : 0) |
                      (p.last || !cards ? kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner : 0);
  }
  BOOL clips = cards || _shift != 0;
  if (clips ? !self.clipsToBounds : _clipped) self.clipsToBounds = _clipped = clips;
  double wide = fabs(_shift);
  _buttons.frame = CGRectMake(_shift > 0 ? 0 : b.width - wide, 0, wide, b.height);
}

// ---- Swiping ----

- (double)_apxShift { return _shift; }
- (ApxSwipeActions *)_apxButtons { return _buttons; }
- (void)_apxSetShift:(double)shift actions:(ApxSwipeActions *)actions {
  if (actions != _buttons) {
    [_buttons removeFromSuperview];
    _buttons = actions;
    if (actions) {
      actions.frame = CGRectMake(apx_right_to_left(self) == actions.leading ? self.bounds.size.width : 0, 0, 0,
                                 self.bounds.size.height);
      [self addSubview:actions];
    }
  }
  BOOL changed = (shift != 0) != (_shift != 0);
  _shift = shift;
  if (changed) [self setNeedsUpdateConfiguration];
  [self setNeedsLayout];
}
@end
