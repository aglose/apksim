#import "Collection_Private.h"

const CGFloat UICellAccessoryStandardDimension = -1;  // -[UICellAccessory _apxWidth:] gives it a meaning

@implementation UICellAccessory
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) _displayedState = [self _apxShownFirst];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    _displayedState = [c decodeIntegerForKey:@"displayedState"];
    _hidden = [c decodeBoolForKey:@"hidden"];
    _reservedLayoutWidth = [c decodeDoubleForKey:@"reservedLayoutWidth"];
    _tintColor = [c decodeObjectOfClass:[UIColor class] forKey:@"tintColor"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInteger:_displayedState forKey:@"displayedState"];
  [c encodeBool:_hidden forKey:@"hidden"];
  [c encodeDouble:_reservedLayoutWidth forKey:@"reservedLayoutWidth"];
  [c encodeObject:_tintColor forKey:@"tintColor"];
}
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessory *a = [[[self class] alloc] init];
  a->_displayedState = _displayedState, a->_hidden = _hidden, a->_reservedLayoutWidth = _reservedLayoutWidth;
  a->_tintColor = _tintColor;
  return a;
}
- (UICellAccessoryDisplayedState)_apxShownFirst { return UICellAccessoryDisplayedAlways; }
- (BOOL)_apxLeads { return NO; }
- (double)_apxWidth:(double)own {
  return _reservedLayoutWidth == UICellAccessoryStandardDimension ? 28 : MAX(_reservedLayoutWidth, own);
}
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  return nil;
}
- (void (^)(void))_apxAction { return nil; }
- (NSString *)_apxLabel { return nil; }
// A mark in an image view: the last one is used again, so that it does not blink when the state changes.
static UIImageView *mark(UIView *old, ApxGlyph glyph, double size, CGSize box, UIColor *tint, UIColor *fill) {
  UIImageView *v = (UIImageView *)old ?: [[UIImageView alloc] initWithFrame:(CGRect){CGPointZero, box}];
  v.contentMode = UIViewContentModeCenter;
  v.image = glyph == (ApxGlyph)-1 ? nil : apx_glyph(glyph, size);
  v.tintColor = tint;
  v.backgroundColor = fill;
  if (fill) v.layer.cornerRadius = box.height / 2;
  return v;
}
@end

@implementation UICellAccessoryDisclosureIndicator
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  return mark(old, ApxGlyphChevronForward, 14, CGSizeMake(12, 22), self.tintColor ?: UIColor.tertiaryLabelColor, nil);
}
@end
@implementation UICellAccessoryDetail
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessoryDetail *a = [super copyWithZone:zone];
  a->_actionHandler = _actionHandler;
  return a;
}
- (void (^)(void))_apxAction { return _actionHandler; }
- (NSString *)_apxLabel { return apx_kit_string(@"More Info"); }
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  return mark(old, ApxGlyphInfo, 20, CGSizeMake(22, 22), self.tintColor, nil);
}
@end
@implementation UICellAccessoryCheckmark
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  return mark(old, ApxGlyphCheck, 14, CGSizeMake(18, 22), self.tintColor, nil);
}
@end

@implementation UICellAccessoryDelete
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessoryDelete *a = [super copyWithZone:zone];
  a->_backgroundColor = _backgroundColor, a->_actionHandler = _actionHandler;
  return a;
}
- (UICellAccessoryDisplayedState)_apxShownFirst { return UICellAccessoryDisplayedWhenEditing; }
- (BOOL)_apxLeads { return YES; }
- (void (^)(void))_apxAction { return _actionHandler; }
- (NSString *)_apxLabel { return apx_kit_string(@"Remove"); }
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  return mark(old, ApxGlyphMinus, 13, CGSizeMake(22, 22), self.tintColor ?: UIColor.whiteColor,
              _backgroundColor ?: UIColor.systemRedColor);
}
@end
@implementation UICellAccessoryInsert
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessoryInsert *a = [super copyWithZone:zone];
  a->_backgroundColor = _backgroundColor, a->_actionHandler = _actionHandler;
  return a;
}
- (UICellAccessoryDisplayedState)_apxShownFirst { return UICellAccessoryDisplayedWhenEditing; }
- (BOOL)_apxLeads { return YES; }
- (void (^)(void))_apxAction { return _actionHandler; }
- (NSString *)_apxLabel { return apx_kit_string(@"Insert"); }
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  return mark(old, ApxGlyphPlus, 13, CGSizeMake(22, 22), self.tintColor ?: UIColor.whiteColor,
              _backgroundColor ?: UIColor.systemGreenColor);
}
@end
@implementation UICellAccessoryReorder
- (instancetype)init {
  if ((self = [super init])) _showsVerticalSeparator = YES;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessoryReorder *a = [super copyWithZone:zone];
  a->_showsVerticalSeparator = _showsVerticalSeparator;
  return a;
}
- (UICellAccessoryDisplayedState)_apxShownFirst { return UICellAccessoryDisplayedWhenEditing; }
- (NSString *)_apxLabel { return apx_kit_string(@"Reorder"); }
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  return mark(old, ApxGlyphReorder, 22, CGSizeMake(28, 44), self.tintColor ?: UIColor.tertiaryLabelColor, nil);
}
@end
@implementation UICellAccessoryMultiselect
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessoryMultiselect *a = [super copyWithZone:zone];
  a->_backgroundColor = _backgroundColor;
  return a;
}
- (UICellAccessoryDisplayedState)_apxShownFirst { return UICellAccessoryDisplayedWhenEditing; }
- (BOOL)_apxLeads { return YES; }
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  BOOL on = state.selected;
  UIView *v = mark(old, on ? ApxGlyphCheck : (ApxGlyph)-1, 13, CGSizeMake(22, 22), self.tintColor ?: UIColor.whiteColor,
                   on ? _backgroundColor ?: cell.tintColor : UIColor.clearColor);
  v.layer.borderWidth = on ? 0 : 1.5;
  v.layer.borderColor = UIColor.tertiaryLabelColor.CGColor;
  return v;
}
@end
@implementation UICellAccessoryOutlineDisclosure
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessoryOutlineDisclosure *a = [super copyWithZone:zone];
  a->_style = _style, a->_actionHandler = _actionHandler;
  return a;
}
- (NSString *)_apxLabel { return apx_kit_string(@"Expand"); }
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  UIView *v = mark(old, ApxGlyphChevronForward, 14, CGSizeMake(22, 22), self.tintColor, nil);
  double turn = state.expanded ? apx_right_to_left(cell) ? -M_PI_2 : M_PI_2 : 0;
  CGAffineTransform t = CGAffineTransformMakeRotation(turn);
  if (!CGAffineTransformEqualToTransform(v.transform, t)) {
    if (old) [UIView animateWithDuration:0.25 animations:^{ v.transform = t; }];
    else v.transform = t;
  }
  return v;
}
@end
@implementation UICellAccessoryLabel
- (instancetype)initWithText:(NSString *)text {
  if ((self = [super init])) {
    _text = [text copy];
    _font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _adjustsFontForContentSizeCategory = YES;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _text = [c decodeObjectOfClass:[NSString class] forKey:@"text"];
    _font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeObject:_text forKey:@"text"];
}
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessoryLabel *a = [super copyWithZone:zone];
  a->_text = _text, a->_font = _font, a->_adjustsFontForContentSizeCategory = _adjustsFontForContentSizeCategory;
  return a;
}
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  UILabel *l = (UILabel *)old ?: [[UILabel alloc] initWithFrame:CGRectZero];
  l.text = _text;
  l.font = _font;
  l.textColor = self.tintColor ?: UIColor.secondaryLabelColor;
  [l sizeToFit];
  return l;
}
@end

// Two chevrons; a touch anywhere in the cell is theirs.
@interface ApxPopUpMark : UIControl {
 @public
  UICellAccessoryPopUpMenu *_accessory;
}
@end
@implementation ApxPopUpMark
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame]))
    for (int i = 0; i < 2; i++) {
      UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(0, i ? 11 : 3, 14, 8)];
      v.contentMode = UIViewContentModeCenter;
      v.image = apx_glyph(i ? ApxGlyphChevronDown : ApxGlyphChevronUp, 9);
      [self addSubview:v];
    }
  return self;
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event { return [self.superview pointInside:[self convertPoint:p toView:self.superview] withEvent:event]; }
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  UICellAccessoryPopUpMenu *a = _accessory;
  UIMenu *menu = a.menu;
  apx_show_menu(menu, self, ^(UIAction *action) {
    if ([menu.children indexOfObjectIdenticalTo:action] != NSNotFound)
      for (UIMenuElement *e in menu.children) if ([e isKindOfClass:UIAction.class]) ((UIAction *)e).state = e == action ? UIMenuElementStateOn : UIMenuElementStateOff;
    if (a.selectedElementDidChangeHandler) a.selectedElementDidChangeHandler(menu);
  });
  return NO;
}
@end
@implementation UICellAccessoryPopUpMenu
- (instancetype)initWithMenu:(UIMenu *)menu {
  if ((self = [super init])) _menu = menu;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessoryPopUpMenu *a = [super copyWithZone:zone];
  a->_menu = _menu, a->_selectedElementDidChangeHandler = _selectedElementDidChangeHandler;
  return a;
}
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  ApxPopUpMark *m = (ApxPopUpMark *)old ?: [[ApxPopUpMark alloc] initWithFrame:CGRectMake(0, 0, 14, 22)];
  m->_accessory = self;
  m.tintColor = self.tintColor ?: UIColor.tertiaryLabelColor;
  m.isAccessibilityElement = YES, m.accessibilityLabel = _menu.title, m.accessibilityTraits = UIAccessibilityTraitButton;
  return m;
}
@end

UICellAccessoryPosition UICellAccessoryPositionBeforeAccessoryOfClass(Class of) {
  return ^NSUInteger(NSArray<UICellAccessory *> *all) {
    for (NSUInteger i = 0; i < all.count; i++)
      if ([all[i] isKindOfClass:of]) return i;
    return all.count;
  };
}
UICellAccessoryPosition UICellAccessoryPositionAfterAccessoryOfClass(Class of) {
  return ^NSUInteger(NSArray<UICellAccessory *> *all) {
    for (NSUInteger i = all.count; i > 0; i--)
      if ([all[i - 1] isKindOfClass:of]) return i;
    return all.count;
  };
}
@implementation UICellAccessoryCustomView
- (instancetype)initWithCustomView:(UIView *)view placement:(UICellAccessoryPlacement)placement {
  if (!view)
    [NSException raise:NSInvalidArgumentException format:@"Invalid parameter not satisfying: customView != nil"];
  if ((self = [super init])) _customView = view, _placement = placement;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UICellAccessoryCustomView *a = [super copyWithZone:zone];
  a->_customView = _customView, a->_placement = _placement, a->_position = _position;
  a->_maintainsFixedSize = _maintainsFixedSize;
  return a;
}
- (BOOL)_apxLeads { return _placement == UICellAccessoryPlacementLeading; }
- (UIView *)_apxView:(UIView *)old state:(UICellConfigurationState *)state cell:(UICollectionViewListCell *)cell {
  if (self.tintColor) _customView.tintColor = self.tintColor;
  return _customView;
}
@end
