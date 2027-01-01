#import "Bars_Private.h"

@implementation UIBarItem {
  NSMutableDictionary<NSNumber *, NSDictionary *> *_titleAttributes;
  NSString *_identifierText;
}
- (instancetype)init {
  if ((self = [super init])) _enabled = YES;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    _title = [[c decodeObjectForKey:@"UITitle"] copy];
    _image = [c decodeObjectForKey:@"UIImage"];
    _landscapeImagePhone = [c decodeObjectForKey:@"UILandscapeImagePhone"];
    _largeContentSizeImage = [c decodeObjectForKey:@"UILargeContentSizeImage"];
    if ([c containsValueForKey:@"UIImageInsets"]) _imageInsets = [c decodeUIEdgeInsetsForKey:@"UIImageInsets"];
    if ([c containsValueForKey:@"UILandscapeImagePhoneInsets"])
      _landscapeImagePhoneInsets = [c decodeUIEdgeInsetsForKey:@"UILandscapeImagePhoneInsets"];
    _tag = [c decodeIntegerForKey:@"UITag"];
    if ([c containsValueForKey:@"UIEnabled"]) _enabled = [c decodeBoolForKey:@"UIEnabled"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  if (_title) [c encodeObject:_title forKey:@"UITitle"];
  if (_image) [c encodeObject:_image forKey:@"UIImage"];
  if (_landscapeImagePhone) [c encodeObject:_landscapeImagePhone forKey:@"UILandscapeImagePhone"];
  if (_largeContentSizeImage) [c encodeObject:_largeContentSizeImage forKey:@"UILargeContentSizeImage"];
  [c encodeUIEdgeInsets:_imageInsets forKey:@"UIImageInsets"];
  [c encodeUIEdgeInsets:_landscapeImagePhoneInsets forKey:@"UILandscapeImagePhoneInsets"];
  [c encodeInteger:_tag forKey:@"UITag"];
  [c encodeBool:_enabled forKey:@"UIEnabled"];
}
- (void)_apxChanged {
  UIView *owner = _owner;
  if (owner) [(id<ApxBar>)owner _apxItemsChanged];
}
#define CHANGE(type, setter, ivar) \
  -(void)setter : (type)value {    \
    if (value == ivar) return;     \
    ivar = value;                  \
    [self _apxChanged];            \
  }
CHANGE(BOOL, setEnabled, _enabled)
CHANGE(UIImage *, setImage, _image)
- (void)setTitle:(NSString *)title {
  if (title == _title || [title isEqualToString:_title]) return;
  _title = [title copy];
  [self _apxChanged];
}
// The bar's button says what its item says, also when that changes alone.
- (void)setAccessibilityLabel:(NSString *)label {
  [super setAccessibilityLabel:label];
  [self _apxChanged];
}
- (void)setAccessibilityHint:(NSString *)hint {
  [super setAccessibilityHint:hint];
  [self _apxChanged];
}
- (void)setAccessibilityValue:(NSString *)value {
  [super setAccessibilityValue:value];
  [self _apxChanged];
}
- (NSString *)accessibilityIdentifier { return _identifierText; }
- (void)setAccessibilityIdentifier:(NSString *)identifier {
  _identifierText = [identifier copy];
  [self _apxChanged];
}
- (void)setTitleTextAttributes:(NSDictionary<NSAttributedStringKey, id> *)attributes forState:(UIControlState)state {
  if (!_titleAttributes) _titleAttributes = [NSMutableDictionary dictionary];
  _titleAttributes[@(state)] = [attributes copy];
  [self _apxChanged];
}
- (NSDictionary<NSAttributedStringKey, id> *)titleTextAttributesForState:(UIControlState)state {
  return _titleAttributes[@(state)];
}
@end

// ---- Bar button items ----

typedef struct { __unsafe_unretained NSString *title, *symbol, *label; } SystemItem;
static SystemItem system_item(UIBarButtonSystemItem i) {
  static const SystemItem all[] = {
    {@"Done", nil, @"Done"}, {@"Cancel", nil, @"Cancel"}, {@"Edit", nil, @"Edit"}, {@"Save", nil, @"Save"},
    {nil, @"plus", @"Add"}, {nil, nil, nil}, {nil, nil, nil}, {nil, @"square.and.pencil", @"Compose"},
    {nil, @"arrowshape.turn.up.left", @"Reply"}, {nil, @"square.and.arrow.up", @"Share"}, {nil, @"folder", @"Organize"},
    {nil, @"book", @"Bookmarks"}, {nil, @"magnifyingglass", @"Search"}, {nil, @"arrow.clockwise", @"Refresh"},
    {nil, @"xmark", @"Stop"}, {nil, @"camera", @"Camera"}, {nil, @"trash", @"Delete"}, {nil, @"play.fill", @"Play"},
    {nil, @"pause.fill", @"Pause"}, {nil, @"backward.fill", @"Rewind"}, {nil, @"forward.fill", @"Fast forward"},
    {@"Undo", nil, @"Undo"}, {@"Redo", nil, @"Redo"}, {nil, @"doc", @"Page Curl"}, {nil, @"xmark", @"Close"},
  };
  if (i < 0 || i >= (NSInteger)(sizeof all / sizeof *all)) return (SystemItem){nil, nil, nil};
  return (SystemItem){apx_kit_string(all[i].title), all[i].symbol, apx_kit_string(all[i].label)};
}

@interface UIBarButtonItemBadge ()
- (instancetype)_apxInit __attribute__((objc_method_family(init)));
@end
@implementation UIBarButtonItemBadge
- (instancetype)_apxInit { return [super init]; }
+ (instancetype)badgeWithString:(NSString *)string {
  UIBarButtonItemBadge *b = [[self alloc] _apxInit];
  b->_stringValue = [string copy];
  return b;
}
+ (instancetype)badgeWithCount:(NSUInteger)count { return [self badgeWithString:apx_number((NSInteger)MIN(count, (NSUInteger)NSIntegerMax), 1, NSLocale.currentLocale)]; }
+ (instancetype)indicatorBadge { return [[self alloc] _apxInit]; }
- (id)copyWithZone:(NSZone *)zone {
  UIBarButtonItemBadge *b = [[self.class alloc] _apxInit];
  b->_stringValue = _stringValue, b->_foregroundColor = _foregroundColor, b->_backgroundColor = _backgroundColor, b->_font = _font;
  return b;
}
@end

// The button of an item. The item is what its action gets as sender.
@interface ApxBarButton : UIButton
@property(nonatomic, weak) UIBarButtonItem *item;
@end
@implementation ApxBarButton {
  UILabel *_badge;
}
// UNDOCUMENTED: over the upper trailing corner of what the button shows, 18 points high, or a dot of 10.
- (void)layoutSubviews {
  [super layoutSubviews];
  UIBarButtonItemBadge *b = _item.badge;
  if (!b) {
    [_badge removeFromSuperview], _badge = nil;
    return;
  }
  if (!_badge) {
    _badge = [[UILabel alloc] initWithFrame:CGRectZero];
    _badge.textAlignment = NSTextAlignmentCenter;
    _badge.clipsToBounds = YES;
    [self addSubview:_badge];
  }
  _badge.text = b.stringValue;
  _badge.font = b.font ?: [UIFont systemFontOfSize:13];
  _badge.textColor = b.foregroundColor ?: UIColor.whiteColor;
  _badge.backgroundColor = b.backgroundColor ?: UIColor.systemRedColor;
  CGSize t = _badge.intrinsicContentSize;
  double h = b.stringValue ? MAX(18, ceil(t.height) + 2) : 10, w = b.stringValue ? MAX(h, ceil(t.width) + 10) : 10;
  UIView *on = self.currentImage ? self.imageView : self.titleLabel;
  BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
  double x = rtl ? CGRectGetMinX(on.frame) - w / 2 : CGRectGetMaxX(on.frame) - w / 2;
  _badge.frame = CGRectMake(x, MAX(CGRectGetMinY(on.frame) - h / 2, -4), w, h);
  _badge.layer.cornerRadius = h / 2;
  [self bringSubviewToFront:_badge];
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
  return CGRectContainsPoint(CGRectInset(self.bounds, -8, -8), p);
}
- (CGRect)backgroundRectForBounds:(CGRect)bounds {
  UIBarButtonItem *item = _item;
  return item ? CGRectOffset(bounds, 0, item->_fillShift) : bounds;
}
@end

@implementation UIBarButtonItem
@synthesize selected = _selected;
- (instancetype)init {
  if ((self = [super init])) _sharesBackground = YES;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _style = [c decodeIntegerForKey:@"UIStyle"];
    _width = [c decodeDoubleForKey:@"UIWidth"];
    _target = [c decodeObjectForKey:@"UITarget"];
    NSString *action = [c decodeObjectForKey:@"UIAction"];
    if (action) _action = NSSelectorFromString(action);
    _customView = [c decodeObjectForKey:@"UICustomView"];
    UIColor *tint = [c decodeObjectForKey:@"UITintColor"];
    if (tint) self.tintColor = tint;
    if ([c containsValueForKey:@"UISystemItem"]) [self _apxBecome:[c decodeIntegerForKey:@"UISystemItem"]];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeInteger:_style forKey:@"UIStyle"];
  [c encodeDouble:_width forKey:@"UIWidth"];
  [c encodeConditionalObject:_target forKey:@"UITarget"];
  if (_action) [c encodeObject:NSStringFromSelector(_action) forKey:@"UIAction"];
  if (_customView) [c encodeObject:_customView forKey:@"UICustomView"];
  if (self.tintColor) [c encodeObject:self.tintColor forKey:@"UITintColor"];
  if (_isSystem) [c encodeInteger:_system forKey:@"UISystemItem"];
}
- (void)_apxBecome:(UIBarButtonSystemItem)system {
  _isSystem = YES;
  _system = system;
  _isFlexible = system == UIBarButtonSystemItemFlexibleSpace;
  _isSpace = _isFlexible || system == UIBarButtonSystemItemFixedSpace;
  if (system == UIBarButtonSystemItemDone || system == UIBarButtonSystemItemSave) _style = UIBarButtonItemStyleDone;
}
- (instancetype)initWithImage:(UIImage *)image style:(UIBarButtonItemStyle)style target:(id)target action:(SEL)action {
  if ((self = [self init])) self.image = image, _style = style, _target = target, _action = action;
  return self;
}
- (instancetype)initWithImage:(UIImage *)image
          landscapeImagePhone:(UIImage *)landscape
                        style:(UIBarButtonItemStyle)style
                       target:(id)target
                       action:(SEL)action {
  if ((self = [self initWithImage:image style:style target:target action:action])) self.landscapeImagePhone = landscape;
  return self;
}
- (instancetype)initWithTitle:(NSString *)title style:(UIBarButtonItemStyle)style target:(id)target action:(SEL)action {
  if ((self = [self init])) self.title = title, _style = style, _target = target, _action = action;
  return self;
}
- (instancetype)initWithBarButtonSystemItem:(UIBarButtonSystemItem)system target:(id)target action:(SEL)action {
  if ((self = [self init])) {
    [self _apxBecome:system];
    _target = target, _action = action;
  }
  return self;
}
- (instancetype)initWithCustomView:(UIView *)view {
  if ((self = [self init])) _customView = view;
  return self;
}
- (instancetype)initWithPrimaryAction:(UIAction *)action {
  if ((self = [self init])) self.primaryAction = action;
  return self;
}
- (instancetype)initWithBarButtonSystemItem:(UIBarButtonSystemItem)system primaryAction:(UIAction *)action {
  if ((self = [self initWithBarButtonSystemItem:system target:nil action:NULL])) _primaryAction = action;
  return self;
}
- (instancetype)initWithBarButtonSystemItem:(UIBarButtonSystemItem)system menu:(UIMenu *)menu {
  if ((self = [self initWithBarButtonSystemItem:system target:nil action:NULL])) _menu = menu;
  return self;
}
- (instancetype)initWithTitle:(NSString *)title menu:(UIMenu *)menu {
  if ((self = [self init])) self.title = title, _menu = menu;
  return self;
}
- (instancetype)initWithImage:(UIImage *)image menu:(UIMenu *)menu {
  if ((self = [self init])) self.image = image, _menu = menu;
  return self;
}
- (instancetype)initWithPrimaryAction:(UIAction *)action menu:(UIMenu *)menu {
  if ((self = [self initWithPrimaryAction:action])) _menu = menu;
  return self;
}
+ (instancetype)fixedSpaceItemOfWidth:(CGFloat)width {
  UIBarButtonItem *i = [[self alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace
                                                          target:nil
                                                          action:NULL];
  i.width = width;
  return i;
}
+ (instancetype)flexibleSpaceItem {
  return [[self alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL];
}
CHANGE(UIBarButtonItemStyle, setStyle, _style)
CHANGE(CGFloat, setWidth, _width)
CHANGE(UIMenu *, setMenu, _menu)
- (void)_apxSetMenuQuietly:(UIMenu *)menu { _menu = menu; }
CHANGE(BOOL, setSelected, _selected)
CHANGE(UIBarButtonItemBadge *, setBadge, _badge)
CHANGE(BOOL, setHidden, _hidden)
CHANGE(UIColor *, setTintColor, _tintColor)
- (void)setCustomView:(UIView *)view {
  if (view == _customView) return;
  [_customView removeFromSuperview];
  _customView = view;
  [self _apxChanged];
}
- (void)setPrimaryAction:(UIAction *)action {
  _primaryAction = [action copy];
  if (action.title.length) self.title = action.title;
  if (action.image) self.image = action.image;
  [self _apxChanged];
}
static NSMutableDictionary *filled(NSMutableDictionary *all, UIImage *image, UIControlState state,
                                   UIBarMetrics metrics) {
  if (metrics != UIBarMetricsDefault) return all;
  if (!all) all = [NSMutableDictionary dictionary];
  if (image) all[@(state)] = image;
  else [all removeObjectForKey:@(state)];
  return all;
}
- (void)setBackgroundImage:(UIImage *)image forState:(UIControlState)state barMetrics:(UIBarMetrics)metrics {
  if (_fills[@(state)] == image) return;
  _fills = filled(_fills, image, state, metrics);
  [self _apxChanged];
}
- (UIImage *)backgroundImageForState:(UIControlState)state barMetrics:(UIBarMetrics)metrics {
  return metrics == UIBarMetricsDefault ? _fills[@(state)] : nil;
}
- (void)setBackgroundImage:(UIImage *)image
                  forState:(UIControlState)state
                     style:(UIBarButtonItemStyle)style
                barMetrics:(UIBarMetrics)metrics {
  if (_styleFills[@(style)][@(state)] == image) return;
  if (!_styleFills) _styleFills = [NSMutableDictionary dictionary];
  _styleFills[@(style)] = filled(_styleFills[@(style)], image, state, metrics);
  [self _apxChanged];
}
- (UIImage *)backgroundImageForState:(UIControlState)state
                               style:(UIBarButtonItemStyle)style
                          barMetrics:(UIBarMetrics)metrics {
  return metrics == UIBarMetricsDefault ? _styleFills[@(style)][@(state)] : nil;
}
// Bars have one height here, so only the metrics of that one count.
#define SHIFT(type, setter, getter, ivar, none)                   \
  -(void)setter : (type)shift forBarMetrics : (UIBarMetrics)m {   \
    if (m != UIBarMetricsDefault) return;                         \
    ivar = shift;                                                 \
    [self _apxChanged];                                           \
  }                                                               \
  -(type)getter : (UIBarMetrics)m { return m == UIBarMetricsDefault ? ivar : none; }
SHIFT(UIOffset, setTitlePositionAdjustment, titlePositionAdjustmentForBarMetrics, _titleShift, UIOffsetZero)
SHIFT(CGFloat, setBackgroundVerticalPositionAdjustment, backgroundVerticalPositionAdjustmentForBarMetrics, _fillShift, 0)
SHIFT(CGFloat, setBackButtonBackgroundVerticalPositionAdjustment, backButtonBackgroundVerticalPositionAdjustmentForBarMetrics,
      _backFillShift, 0)
- (void)setBackButtonTitlePositionAdjustment:(UIOffset)adjustment forBarMetrics:(UIBarMetrics)metrics {
  if (metrics != UIBarMetricsDefault || UIOffsetEqualToOffset(adjustment, _backShift)) return;
  _backShift = adjustment;
  [self _apxChanged];
}
- (UIOffset)backButtonTitlePositionAdjustmentForBarMetrics:(UIBarMetrics)metrics {
  return metrics == UIBarMetricsDefault ? _backShift : UIOffsetZero;
}
- (void)setBackButtonBackgroundImage:(UIImage *)image forState:(UIControlState)state barMetrics:(UIBarMetrics)metrics {
  if (_backFills[@(state)] == image) return;
  _backFills = filled(_backFills, image, state, metrics);
  [self _apxChanged];
}
- (UIImage *)backButtonBackgroundImageForState:(UIControlState)state barMetrics:(UIBarMetrics)metrics {
  return metrics == UIBarMetricsDefault ? _backFills[@(state)] : nil;
}

- (void)_apxSetSymbolImage:(UIImage *)image transition:(UISymbolContentTransition *)transition {
  _symbolMove = self.image && image != self.image ? transition : nil;
  self.image = image;
}
- (UIView *)view { return _customView ?: _view; }
- (void)_setWidth:(CGFloat)width { self.width = width; }  // private on iOS too
- (NSString *)_apxShownTitle { return self.title ?: _isSystem ? system_item(_system).title : nil; }
- (UIView *)_apxViewWithAppearance:(UIBarButtonItemAppearance *)appearance {
  if (_customView) return _customView;
  if (_isSpace) return nil;
  ApxBarButton *b = (ApxBarButton *)_view;
  if (!b) {
    _view = b = [ApxBarButton buttonWithType:UIButtonTypeSystem];
    b.item = self;
    [b addTarget:self action:@selector(_apxTapped:event:) forControlEvents:UIControlEventTouchUpInside];
  }
  SystemItem s = _isSystem ? system_item(_system) : (SystemItem){nil, nil, nil};
  NSString *title = [self _apxShownTitle];
  UIImage *image = self.image;
  if (!image && s.symbol) {
    if (_system == UIBarButtonSystemItemAdd) image = apx_glyph(ApxGlyphPlus, 20);
    else if (_system == UIBarButtonSystemItemStop || _system == UIBarButtonSystemItemClose)
      image = apx_glyph(ApxGlyphClose, 18);
    else if (_system == UIBarButtonSystemItemSearch) image = apx_glyph(ApxGlyphSearch, 21);
    else image = [UIImage systemImageNamed:s.symbol];
    if (!image) title = s.label;
  }
  UIFont *font =
      [UIFont systemFontOfSize:17
                        weight:_style == UIBarButtonItemStyleDone ? UIFontWeightSemibold : UIFontWeightRegular];
  for (int k = 0; k < 2; k++) {
    UIControlState state = k ? UIControlStateDisabled : UIControlStateNormal;
    UIBarButtonItemStateAppearance *look = k ? appearance.disabled : appearance.normal;
    NSMutableDictionary *a = [NSMutableDictionary dictionary];
    a[NSFontAttributeName] = font;
    if (k) a[NSForegroundColorAttributeName] = UIColor.tertiaryLabelColor;
    [a addEntriesFromDictionary:look.titleTextAttributes ?: @{}];
    [a addEntriesFromDictionary:[self titleTextAttributesForState:state] ?: @{}];
    if (!a[NSForegroundColorAttributeName])
      a[NSForegroundColorAttributeName] = _tintColor ?: _owner.tintColor ?: UIColor.systemBlueColor;
    [b setAttributedTitle:title.length && !image ? [[NSAttributedString alloc] initWithString:title attributes:a] : nil
                 forState:state];
    [b setTitleColor:a[NSForegroundColorAttributeName] forState:state];
  }
  [b setImage:image forState:UIControlStateNormal];
  if (_symbolMove) [_symbolMove _apxPlayOn:b.imageView], _symbolMove = nil;
  for (NSNumber *state in _fills) [b setBackgroundImage:_fills[state] forState:state.unsignedIntegerValue];
  NSDictionary<NSNumber *, UIImage *> *styled = _styleFills[@(_style)];
  for (NSNumber *state in styled) [b setBackgroundImage:styled[state] forState:state.unsignedIntegerValue];
  b.titleEdgeInsets = UIEdgeInsetsMake(_titleShift.vertical, _titleShift.horizontal, -_titleShift.vertical, -_titleShift.horizontal);
  b.tintColor = _tintColor;
  b.enabled = self.enabled;
  b.selected = _selected;
  b.hidden = _hidden;
  b.menu = _menu;
  b.showsMenuAsPrimaryAction = _menu && !_action && !_primaryAction;
  b.accessibilityLabel = self.accessibilityLabel ?: self.title ?: s.label ?: image.accessibilityLabel;
  b.accessibilityHint = self.accessibilityHint;
  b.accessibilityValue = self.accessibilityValue ?: _badge.stringValue;
  [b setNeedsLayout];
  b.accessibilityIdentifier = self.accessibilityIdentifier;
  return b;
}
- (UIBarButtonItemGroup *)creatingFixedGroup { return [UIBarButtonItemGroup fixedGroupWithRepresentativeItem:nil items:@[ self ]]; }
- (UIBarButtonItemGroup *)creatingMovableGroupWithCustomizationIdentifier:(NSString *)identifier {
  return [UIBarButtonItemGroup movableGroupWithCustomizationIdentifier:identifier representativeItem:nil items:@[ self ]];
}
- (UIBarButtonItemGroup *)creatingOptionalGroupWithCustomizationIdentifier:(NSString *)identifier inDefaultCustomization:(BOOL)shown {
  return [UIBarButtonItemGroup optionalGroupWithCustomizationIdentifier:identifier inDefaultCustomization:shown representativeItem:nil items:@[ self ]];
}
// In a menu: what the app says, its own menu, or a line that does what a tap on the button does.
- (UIMenuElement *)_apxElement {
  if (_menuRepresentation) return _menuRepresentation;
  NSString *title = self.title.length ? self.title : [self _apxShownTitle] ?: self.accessibilityLabel ?: _primaryAction.title ?: @"";
  UIImage *image = self.image ?: _primaryAction.image;
  if (_menu && !_action && !_primaryAction) return [UIMenu menuWithTitle:title image:image identifier:nil options:0 children:_menu.children];
  __weak UIBarButtonItem *weak = self;
  UIAction *a = [UIAction actionWithTitle:title image:image identifier:nil handler:^(UIAction *action) { [weak _apxTapped:nil event:nil]; }];
  if (!self.enabled) a.attributes |= UIMenuElementAttributesDisabled;
  if (_selected) a.state = UIMenuElementStateOn;
  return a;
}
- (void)_apxTapped:(UIView *)button event:(UIEvent *)event {
  if (_primaryAction) [_primaryAction _apxPerformWithSender:self];
  else if (_action) [UIApplication.sharedApplication sendAction:_action to:_target from:self forEvent:event];
}
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p; title = '%@'>", [self class], self, [self _apxShownTitle] ?: @""];
}
@end

@implementation UIBarButtonItemGroup
- (instancetype)initWithBarButtonItems:(NSArray<UIBarButtonItem *> *)items representativeItem:(UIBarButtonItem *)item {
  if ((self = [super init])) _barButtonItems = [items copy], _representativeItem = item;
  return self;
}
+ (UIBarButtonItemGroup *)fixedGroupWithRepresentativeItem:(UIBarButtonItem *)item items:(NSArray<UIBarButtonItem *> *)items {
  return [[self alloc] initWithBarButtonItems:items representativeItem:item];
}
+ (UIBarButtonItemGroup *)movableGroupWithCustomizationIdentifier:(NSString *)identifier representativeItem:(UIBarButtonItem *)item
                                                            items:(NSArray<UIBarButtonItem *> *)items {
  UIBarButtonItemGroup *g = [[self alloc] initWithBarButtonItems:items representativeItem:item];
  g->_identifier = [identifier copy];
  return g;
}
+ (UIBarButtonItemGroup *)optionalGroupWithCustomizationIdentifier:(NSString *)identifier inDefaultCustomization:(BOOL)shown
                                                representativeItem:(UIBarButtonItem *)item items:(NSArray<UIBarButtonItem *> *)items {
  UIBarButtonItemGroup *g = [[self alloc] initWithBarButtonItems:items representativeItem:item];
  g->_identifier = [identifier copy];
  g->_isOptional = YES;
  g->_isExtra = g->_isLeftOut = !shown;
  return g;
}
- (NSString *)_apxIdentifier { return _identifier; }
// UNDOCUMENTED: when the items give way to the one that stands for them. Here they always have the room that they need.
- (BOOL)isDisplayingRepresentativeItem { return NO; }
- (void)setBarButtonItems:(NSArray<UIBarButtonItem *> *)items {
  _barButtonItems = [items copy];
  [_bar _apxChanged];
}
- (void)setHidden:(BOOL)hidden {
  if (hidden == _hidden) return;
  _hidden = hidden;
  [_bar _apxChanged];
}
- (UIMenuElement *)_apxElement {
  if (_menuRepresentation) return _menuRepresentation;
  NSMutableArray *all = [NSMutableArray array];
  for (UIBarButtonItem *i in _barButtonItems)
    if (!i.hidden && !i->_isSpace) [all addObject:[i _apxElement]];
  if (all.count == 1) return all[0];
  NSString *title = _representativeItem.title ?: @"";
  return [UIMenu menuWithTitle:title image:_representativeItem.image identifier:nil options:title.length || _representativeItem.image ? 0 : UIMenuOptionsDisplayInline children:all];
}
@end

// The bar has the items' style; the view that they are put into has the bar's coordinates.
double apx_place_items(UIView *bar, UIView *into, NSArray<UIBarButtonItem *> *items, UIBarButtonItemAppearance *plain,
                       UIBarButtonItemAppearance *done, double x, BOOL from_right, CGRect area) {
  BOOL first = YES;
  for (UIBarButtonItem *item in items) {
    item->_owner = bar;
    apx_apply_item_appearance(item, bar);
    if (item.hidden) continue;
    if (item->_isSpace) {
      x += from_right ? -item.width : item.width;
      continue;
    }
    UIView *view = [item _apxViewWithAppearance:item.style == UIBarButtonItemStyleDone && done ? done : plain];
    CGSize size = view.bounds.size;
    if (view != item.customView) {
      size = view.intrinsicContentSize;
    } else if (!view.translatesAutoresizingMaskIntoConstraints || size.width <= 0) {
      CGSize fit = [view systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
      CGSize own = view.intrinsicContentSize;
      size = CGSizeMake(MAX(fit.width, own.width), MAX(fit.height, own.height));
    }
    if (item.width > 0) size.width = item.width;
    // A bar without a row, while a search is on or out of sight, does not show them: an item keeps its own height, as a view that is squeezed there has no
    // size to come back with, or asks for its own for ever.
    if (area.size.height > 0) size.height = MIN(MAX(size.height, 0), area.size.height);
    if (!first) x += from_right ? -16 : 16;
    first = NO;
    if (from_right) x -= size.width;
    CGRect f = CGRectMake(apx_pixel(x), apx_pixel(CGRectGetMidY(area) - size.height / 2), size.width, size.height);
    if (view.superview != into) [into addSubview:view];
    if (view.translatesAutoresizingMaskIntoConstraints) {
      view.frame = f;
    } else {
      view.bounds = CGRectMake(0, 0, f.size.width, f.size.height);
      view.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
    }
    if (!from_right) x += size.width;
  }
  return x;
}

// ---- Tab bar items ----

// What iOS shows for the items of its own, by UITabBarSystemItem; nil for a value it does not have.
static NSString *tab_title(NSInteger system) {
  static NSString *const titles[] = {@"More",    @"Favorites", @"Featured",    @"Top Rated",
                                     @"Recents", @"Contacts",  @"History",     @"Bookmarks",
                                     @"Search",  @"Downloads", @"Most Recent", @"Most Viewed"};
  return system >= 0 && system < 12 ? apx_kit_string(titles[system]) : nil;
}
static UIImage *tab_picture(NSInteger system) {
  static NSString *const symbols[] = {@"ellipsis", @"star.fill", @"star.fill", @"star.fill", @"clock.fill",
                                      @"person.crop.circle.fill", @"clock.fill", @"book.fill", @"magnifyingglass",
                                      @"arrow.down.circle.fill", @"clock.fill", @"list.number"};
  return system >= 0 && system < 12 ? [UIImage systemImageNamed:symbols[system]] : nil;
}

@implementation UITabBarItem
- (instancetype)initWithTitle:(NSString *)title image:(UIImage *)image tag:(NSInteger)tag {
  if ((self = [self init])) self.title = title, self.image = image, self.tag = tag;
  return self;
}
- (instancetype)initWithTitle:(NSString *)title image:(UIImage *)image selectedImage:(UIImage *)selected {
  if ((self = [self initWithTitle:title image:image tag:0])) _selectedImage = selected;
  return self;
}
- (instancetype)initWithTabBarSystemItem:(UITabBarSystemItem)system tag:(NSInteger)tag {
  return [self initWithTitle:tab_title(system) image:tab_picture(system) tag:tag];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _selectedImage = [c decodeObjectForKey:@"UISelectedTemplateImage"] ?: [c decodeObjectForKey:@"UISelectedImage"];
    _badgeValue = [[c decodeObjectForKey:@"UIBadgeValue"] copy];
    _badgeColor = [c decodeObjectForKey:@"UIBadgeColor"];
    if ([c containsValueForKey:@"UITitlePositionAdjustment"]) {
      CGPoint shift = [c decodeCGPointForKey:@"UITitlePositionAdjustment"];
      _titlePositionAdjustment = UIOffsetMake(shift.x, shift.y);
    }
    // An item of the system's own has no title or picture in the nib, only which one it is.
    if ([c containsValueForKey:@"UISystemItem"] &&
        (![c containsValueForKey:@"UIIsSystemItem"] || [c decodeBoolForKey:@"UIIsSystemItem"])) {
      NSInteger system = [c decodeIntegerForKey:@"UISystemItem"];
      if (!self.title) self.title = tab_title(system);
      if (!self.image) self.image = tab_picture(system);
    }
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  if (_selectedImage) [c encodeObject:_selectedImage forKey:@"UISelectedImage"];
  if (_badgeValue) [c encodeObject:_badgeValue forKey:@"UIBadgeValue"];
  if (_badgeColor) [c encodeObject:_badgeColor forKey:@"UIBadgeColor"];
  [c encodeCGPoint:CGPointMake(_titlePositionAdjustment.horizontal, _titlePositionAdjustment.vertical) forKey:@"UITitlePositionAdjustment"];
}
CHANGE(UIImage *, setSelectedImage, _selectedImage)
// How iOS 5 and 6 took a tab's images. They are shown as they are, not tinted; iOS 7 has said so with rendering modes since.
- (void)setFinishedSelectedImage:(UIImage *)selected withFinishedUnselectedImage:(UIImage *)unselected {
  self.image = [unselected imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
  self.selectedImage = [selected imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}
- (UIImage *)finishedSelectedImage { return _selectedImage; }
- (UIImage *)finishedUnselectedImage { return self.image; }
- (UIView *)view {  // as a bar button item's: apps ask for it with key-value coding
  UIView *bar = _owner;
  return [bar isKindOfClass:[UITabBar class]] ? [(UITabBar *)bar _apxViewOf:self] : nil;
}
CHANGE(UIColor *, setBadgeColor, _badgeColor)
- (void)setBadgeValue:(NSString *)value {
  _badgeValue = [value copy];
  [self _apxChanged];
}
@end
