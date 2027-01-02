#import "Bars_Private.h"
#import "SearchBar_Private.h"
#import "TextEditing_Private.h"

// iOS's names for the parts, which are two levels down: apps go through them to change or remove one.
@interface UISearchBarTextField : UISearchTextField {
 @package
  UIOffset _iconOffsets[UISearchBarIconResultsList + 1], _textOffset;
  UISearchBarIcon _rightIcon;  // the bookmark, or what opens the list of results
  __weak UIView *_ownRight;    // the view of it; the app may have put another in its place
}
@end
@implementation UISearchBarTextField
// The text follows the glass: apps move the glass to have both in the middle.
- (CGRect)leftViewRectForBounds:(CGRect)bounds {
  return [self _apxMoved:[super leftViewRectForBounds:bounds] icon:UISearchBarIconSearch];
}
- (CGRect)clearButtonRectForBounds:(CGRect)bounds {
  return [self _apxMoved:[super clearButtonRectForBounds:bounds] icon:UISearchBarIconClear];
}
- (CGRect)rightViewRectForBounds:(CGRect)bounds {
  CGRect r = [super rightViewRectForBounds:bounds];
  return _ownRight && self.rightView == _ownRight ? [self _apxMoved:r icon:_rightIcon] : r;
}
- (CGRect)_apxMoved:(CGRect)r icon:(UISearchBarIcon)icon { return CGRectOffset(r, _iconOffsets[icon].horizontal, _iconOffsets[icon].vertical); }
- (CGRect)textRectForBounds:(CGRect)bounds { return [self _apxMoved:[super textRectForBounds:bounds]]; }
- (CGRect)editingRectForBounds:(CGRect)bounds { return [self _apxMoved:[super editingRectForBounds:bounds]]; }
- (CGRect)_apxMoved:(CGRect)r {
  return CGRectMake(r.origin.x + _textOffset.horizontal, r.origin.y + _textOffset.vertical,
                    fmax(0, r.size.width - _textOffset.horizontal), r.size.height);
}
@end
@interface UISearchBarBackground : UIView
@end
@implementation UISearchBarBackground
@end
@interface _UISearchBarSearchContainerView : UIView
@end
@implementation _UISearchBarSearchContainerView
@end
@interface UINavigationButton : UIButton
@end
@implementation UINavigationButton
@end

// What UIKit does not tell a delegate: SwiftUI's searchSelection asks for it.
@protocol ApxSearchBarSelection
- (void)_apxSearchBarDidChangeSelection:(UISearchBar *)bar;
@end
@interface UISearchBar () <UITextFieldDelegate>
@end
@interface UITextField (ApxClear)
- (UIButton *)_clearButton;
@end
@implementation UISearchBar {
  NSMutableDictionary<NSNumber *, NSMutableDictionary<NSNumber *, UIImage *> *> *_icons;  // the app's, by icon and state
  UISearchTextField *_searchField;
  UIButton *_cancelButton, *_bookmark;
  UISegmentedControl *_scopes;
  UILabel *_promptLabel;
  UIView *_holder, *_backdrop, *_row;
  NSString *_cancelButtonText;
  __weak id<ApxSearchBarOwner> _owner;
  UIView *_accessory;
}
@dynamic tintColor;

- (void)_apxSetUp {
  _enabled = _translucent = YES;
  _holder = [[UIView alloc] initWithFrame:self.bounds];
  [self addSubview:_holder];
  _backdrop = [[UISearchBarBackground alloc] initWithFrame:self.bounds];
  _backdrop.userInteractionEnabled = NO;
  [_holder addSubview:_backdrop];
  _row = [[_UISearchBarSearchContainerView alloc] initWithFrame:self.bounds];
  [_holder addSubview:_row];
  _searchField = [[UISearchBarTextField alloc] initWithFrame:CGRectZero];
  _searchField.font = [UIFont systemFontOfSize:17];
  _searchField.backgroundColor = UIColor.tertiarySystemFillColor;
  _searchField.layer.cornerRadius = 10;
  _searchField.clipsToBounds = YES;
  _searchField.returnKeyType = UIReturnKeySearch;
  _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
  _searchField.enablesReturnKeyAutomatically = YES;
  UIImageView *glass = [[UIImageView alloc] initWithImage:apx_glyph(ApxGlyphSearch, 17)];
  glass.tintColor = UIColor.secondaryLabelColor;
  glass.contentMode = UIViewContentModeCenter;
  glass.frame = CGRectMake(0, 0, 30, 30);
  _searchField.leftView = glass;
  _searchField.leftViewMode = UITextFieldViewModeAlways;
  _searchField.placeholder = apx_kit_string(@"Search");
  _searchField.delegate = self;
  [_searchField addTarget:self action:@selector(_apxTextChanged) forControlEvents:UIControlEventEditingChanged];
  [_row addSubview:_searchField];
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    NSString *text = [c decodeObjectForKey:@"UIText"], *placeholder = [c decodeObjectForKey:@"UIPlaceholder"];
    if (text) self.text = text;
    if (placeholder) self.placeholder = placeholder;
    self.showsCancelButton = [c decodeBoolForKey:@"UIShowsCancelButton"];
    self.scopeButtonTitles = [c decodeObjectForKey:@"UIScopeButtonTitles"];
    self.showsScopeBar = [c decodeBoolForKey:@"UIShowsScopeBar"];
    apx_nib_decode_text_traits(self, c);
  }
  return self;
}
- (id<ApxSearchBarOwner>)_apxOwner { return _owner; }
- (void)set_apxOwner:(id<ApxSearchBarOwner>)owner { _owner = owner; }
- (UISearchTextField *)searchTextField { return _searchField; }
- (UISearchTextField *)_searchBarTextField { return _searchField; }
// Apps get at the parts with key-value coding. iOS 13 and later refuse the names that begin with a line.
static void check_key(NSString *key) {
  if ([@[ @"_searchField", @"_cancelButton", @"_cancelButtonText" ] containsObject:key]) apx_forbidden_key(@"UISearchBar", key);
}
- (id)valueForKey:(NSString *)key {
  check_key(key);
  return [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
  check_key(key);
  [super setValue:value forKey:key];
}
- (void)_setCancelButtonText:(NSString *)text {
  _cancelButtonText = [text copy];
  [_cancelButton setTitle:text ?: apx_kit_string(@"Cancel") forState:UIControlStateNormal];
  [self setNeedsLayout];
}
- (UIBarPosition)barPosition {
  id<UISearchBarDelegate> d = _delegate;
  return [d respondsToSelector:@selector(positionForBar:)] ? [d positionForBar:self] : UIBarPositionAny;
}
- (NSString *)text { return _searchField.text; }
- (void)setText:(NSString *)text {
  NSString *before = _searchField.text;
  _searchField.text = text;
  // Setting it in code tells the delegate as well.
  if (![before isEqualToString:_searchField.text ?: @""]) [self _apxTextChanged];
}
- (NSString *)placeholder { return _searchField.placeholder; }
- (void)setPlaceholder:(NSString *)placeholder { _searchField.placeholder = placeholder; }
- (void)setPrompt:(NSString *)prompt {
  _prompt = [prompt copy];
  if (prompt.length && !_promptLabel) {
    _promptLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _promptLabel.font = [UIFont systemFontOfSize:12];
    _promptLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_promptLabel];
  }
  _promptLabel.text = prompt;
  apx_invalidate_content(self);
  [self setNeedsLayout];
}
- (void)setShowsCancelButton:(BOOL)shows { [self setShowsCancelButton:shows animated:NO]; }
- (void)setShowsCancelButton:(BOOL)shows animated:(BOOL)animated {
  if (shows == _showsCancelButton) return;
  _showsCancelButton = shows;
  if (shows && !_cancelButton) {
    _cancelButton = [UINavigationButton buttonWithType:UIButtonTypeSystem];
    [_cancelButton setTitle:_cancelButtonText ?: apx_kit_string(@"Cancel") forState:UIControlStateNormal];
    _cancelButton.titleLabel.font = [UIFont systemFontOfSize:17];
    [_cancelButton addTarget:self action:@selector(_apxCancelTapped) forControlEvents:UIControlEventTouchUpInside];
  }
  if (shows) [_row addSubview:_cancelButton];
  else [_cancelButton removeFromSuperview];
  [self setNeedsLayout];
  if (animated && self.window) [UIView animateWithDuration:0.25 animations:^{ [self layoutIfNeeded]; }];
}
- (void)setShowsBookmarkButton:(BOOL)shows {
  _showsBookmarkButton = shows;
  [self _apxRightButton];
}
- (void)setShowsSearchResultsButton:(BOOL)shows {
  _showsSearchResultsButton = shows;
  [self _apxRightButton];
}
- (void)_apxRightButton {
  if (!_showsBookmarkButton && !_showsSearchResultsButton) {
    _searchField.rightView = nil;
    return;
  }
  _bookmark = [UIButton buttonWithType:UIButtonTypeSystem];
  [_bookmark setImage:[UIImage systemImageNamed:_showsBookmarkButton ? @"book" : @"chevron.down"]
                          ?: apx_glyph(ApxGlyphChevronDown, 15)
             forState:UIControlStateNormal];
  UISearchBarIcon icon = _showsBookmarkButton ? UISearchBarIconBookmark : UISearchBarIconResultsList;
  [_icons[@(icon)] enumerateKeysAndObjectsUsingBlock:^(NSNumber *state, UIImage *image, BOOL *stop) {
    // The app's picture keeps its colours, as the other icons do. UNDOCUMENTED.
    BOOL plain = image.renderingMode == UIImageRenderingModeAutomatic && !image.symbolImage;
    [self->_bookmark setImage:plain ? [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] : image forState:state.unsignedIntegerValue];
  }];
  ((UISearchBarTextField *)_searchField)->_rightIcon = icon;
  ((UISearchBarTextField *)_searchField)->_ownRight = _bookmark;
  _bookmark.frame = CGRectMake(0, 0, 30, 30);
  _bookmark.accessibilityLabel = _showsBookmarkButton ? @"Bookmark" : @"Search results";
  [_bookmark addTarget:self action:@selector(_apxBookmarkTapped) forControlEvents:UIControlEventTouchUpInside];
  _searchField.rightView = _bookmark;
  _searchField.rightViewMode = UITextFieldViewModeUnlessEditing;
}
- (void)setScopeButtonTitles:(NSArray<NSString *> *)titles {
  _scopeButtonTitles = [titles copy];
  [_scopes removeFromSuperview];
  _scopes = nil;
  if (titles.count) {
    _scopes = [[UISegmentedControl alloc] initWithItems:titles];
    _scopes.selectedSegmentIndex = MIN(_selectedScopeButtonIndex, (NSInteger)titles.count - 1);
    [_scopes addTarget:self action:@selector(_apxScopeChanged) forControlEvents:UIControlEventValueChanged];
    if (_showsScopeBar) [self addSubview:_scopes];
  }
  apx_invalidate_content(self);
  [self setNeedsLayout];
}
- (void)setShowsScopeBar:(BOOL)shows {
  if (shows == _showsScopeBar) return;
  _showsScopeBar = shows;
  if (shows && _scopes) [self addSubview:_scopes];
  else [_scopes removeFromSuperview];
  apx_invalidate_content(self);
  [self setNeedsLayout];
}
- (void)setSelectedScopeButtonIndex:(NSInteger)index {
  _selectedScopeButtonIndex = index;
  _scopes.selectedSegmentIndex = index;
}
- (void)setEnabled:(BOOL)enabled {
  _enabled = enabled;
  _searchField.enabled = enabled;
  _cancelButton.enabled = enabled;
}
- (UIView *)inputAccessoryView { return _accessory; }
- (void)setInputAccessoryView:(UIView *)view {
  _accessory = view;
  _searchField.inputAccessoryView = view;
}
- (void)setBarTintColor:(UIColor *)color {
  _barTintColor = color;
  [self setNeedsLayout];
}
- (void)setBackgroundImage:(UIImage *)image {
  _backgroundImage = image;
  [self setNeedsLayout];
}
- (void)setSearchBarStyle:(UISearchBarStyle)style {
  _searchBarStyle = style;
  [self setNeedsLayout];
}
// UNDOCUMENTED: nil is the bar's own picture again.
- (void)setImage:(UIImage *)image forSearchBarIcon:(UISearchBarIcon)icon state:(UIControlState)state {
  if (icon < UISearchBarIconSearch || icon > UISearchBarIconResultsList) return;
  if (!_icons) _icons = [NSMutableDictionary dictionary];
  if (!_icons[@(icon)]) _icons[@(icon)] = [NSMutableDictionary dictionary];
  _icons[@(icon)][@(state)] = image;
  if (icon == UISearchBarIconSearch) {
    if (state == UIControlStateNormal) ((UIImageView *)_searchField.leftView).image = image ?: apx_glyph(ApxGlyphSearch, 17);
  } else if (icon == UISearchBarIconClear) {
    [_searchField._clearButton setImage:image ?: (state == UIControlStateNormal ? apx_glyph(ApxGlyphClear, 17) : nil) forState:state];
  } else {
    [self _apxRightButton];
  }
}
- (UIImage *)imageForSearchBarIcon:(UISearchBarIcon)icon state:(UIControlState)state { return _icons[@(icon)][@(state)]; }
- (void)setPositionAdjustment:(UIOffset)adjustment forSearchBarIcon:(UISearchBarIcon)icon {
  if (icon < UISearchBarIconSearch || icon > UISearchBarIconResultsList) return;
  ((UISearchBarTextField *)_searchField)->_iconOffsets[icon] = adjustment;
  [_searchField setNeedsLayout];
  [_searchField setNeedsDisplay];
}
- (UIOffset)positionAdjustmentForSearchBarIcon:(UISearchBarIcon)icon {
  if (icon < UISearchBarIconSearch || icon > UISearchBarIconResultsList) return UIOffsetZero;
  return ((UISearchBarTextField *)_searchField)->_iconOffsets[icon];
}
- (void)setSearchTextPositionAdjustment:(UIOffset)adjustment {
  ((UISearchBarTextField *)_searchField)->_textOffset = adjustment;
  [_searchField setNeedsLayout];
  [_searchField setNeedsDisplay];
}
- (UIOffset)searchTextPositionAdjustment { return ((UISearchBarTextField *)_searchField)->_textOffset; }
- (void)setSearchFieldBackgroundImage:(UIImage *)image forState:(UIControlState)state {
  if (state == UIControlStateNormal)
    _searchField.background = image, _searchField.backgroundColor = image ? nil : UIColor.tertiarySystemFillColor;
}
#define FORWARD(type, get, set)              \
  -(type)get { return _searchField.get; } \
  -(void)set : (type)value { _searchField.get = value; }
FORWARD(UITextAutocapitalizationType, autocapitalizationType, setAutocapitalizationType)
FORWARD(UITextAutocorrectionType, autocorrectionType, setAutocorrectionType)
FORWARD(UITextSpellCheckingType, spellCheckingType, setSpellCheckingType)
FORWARD(UITextSmartQuotesType, smartQuotesType, setSmartQuotesType)
FORWARD(UITextSmartDashesType, smartDashesType, setSmartDashesType)
FORWARD(UITextSmartInsertDeleteType, smartInsertDeleteType, setSmartInsertDeleteType)
FORWARD(UITextContentType, textContentType, setTextContentType)
FORWARD(UIKeyboardType, keyboardType, setKeyboardType)
FORWARD(UIKeyboardAppearance, keyboardAppearance, setKeyboardAppearance)
FORWARD(UIReturnKeyType, returnKeyType, setReturnKeyType)
FORWARD(BOOL, enablesReturnKeyAutomatically, setEnablesReturnKeyAutomatically)
- (BOOL)isSecureTextEntry { return _searchField.isSecureTextEntry; }
- (void)setSecureTextEntry:(BOOL)secure { _searchField.secureTextEntry = secure; }

- (BOOL)canBecomeFirstResponder { return _enabled; }
- (BOOL)becomeFirstResponder { return [_searchField becomeFirstResponder]; }
- (BOOL)resignFirstResponder { return [_searchField resignFirstResponder]; }
- (BOOL)isFirstResponder { return _searchField.isFirstResponder; }

// ---- What happens in it ----

- (void)_apxTextChanged {
  id<UISearchBarDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(searchBar:textDidChange:)]) [d searchBar:self textDidChange:_searchField.text ?: @""];
  [_owner _apxSearchBarChanged:self];
}
- (void)_apxCancelTapped {
  id<UISearchBarDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(searchBarCancelButtonClicked:)]) [d searchBarCancelButtonClicked:self];
  [_owner _apxSearchBarCancelled:self];
}
- (void)_apxBookmarkTapped {
  id<UISearchBarDelegate> d = _delegate;
  if (_showsBookmarkButton) {
    if ([d respondsToSelector:@selector(searchBarBookmarkButtonClicked:)]) [d searchBarBookmarkButtonClicked:self];
  } else if ([d respondsToSelector:@selector(searchBarResultsListButtonClicked:)]) {
    [d searchBarResultsListButtonClicked:self];
  }
}
- (void)_apxScopeChanged {
  _selectedScopeButtonIndex = _scopes.selectedSegmentIndex;
  id<UISearchBarDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(searchBar:selectedScopeButtonIndexDidChange:)])
    [d searchBar:self selectedScopeButtonIndexDidChange:_selectedScopeButtonIndex];
  [_owner _apxSearchBarChanged:self];
}
- (BOOL)textFieldShouldBeginEditing:(UITextField *)field {
  id<UISearchBarDelegate> d = _delegate;
  return ![d respondsToSelector:@selector(searchBarShouldBeginEditing:)] || [d searchBarShouldBeginEditing:self];
}
- (void)textFieldDidBeginEditing:(UITextField *)field {
  id<UISearchBarDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(searchBarTextDidBeginEditing:)]) [d searchBarTextDidBeginEditing:self];
  [_owner _apxSearchBarBegan:self];
}
- (BOOL)textFieldShouldEndEditing:(UITextField *)field {
  id<UISearchBarDelegate> d = _delegate;
  return ![d respondsToSelector:@selector(searchBarShouldEndEditing:)] || [d searchBarShouldEndEditing:self];
}
- (void)textFieldDidEndEditing:(UITextField *)field {
  id<UISearchBarDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(searchBarTextDidEndEditing:)]) [d searchBarTextDidEndEditing:self];
}
- (void)textFieldDidChangeSelection:(UITextField *)field {
  id d = _delegate;
  if ([d respondsToSelector:@selector(_apxSearchBarDidChangeSelection:)]) [d _apxSearchBarDidChangeSelection:self];
}
- (BOOL)textField:(UITextField *)field shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)text {
  id<UISearchBarDelegate> d = _delegate;
  return ![d respondsToSelector:@selector(searchBar:shouldChangeTextInRange:replacementText:)] ||
         [d searchBar:self shouldChangeTextInRange:range replacementText:text];
}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
  id<UISearchBarDelegate> d = _delegate;
  // With a search controller the keyboard goes and the search stays on.
  if ([d respondsToSelector:@selector(searchBarSearchButtonClicked:)]) [d searchBarSearchButtonClicked:self];
  if (_owner) [_searchField resignFirstResponder];
  return NO;
}

// ---- Layout ----

- (double)_apxHeight { return 56 + (_showsScopeBar && _scopes ? 44 : 0) + (_prompt.length ? 19 : 0); }
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, [self _apxHeight]); }
- (CGSize)sizeThatFits:(CGSize)size {
  return CGSizeMake(size.width > 0 && size.width < 1e6 ? size.width : self.superview.bounds.size.width,
                    [self _apxHeight]);
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  _holder.frame = _backdrop.frame = _row.frame = b;
  // In a navigation bar it has no background of its own, below the title or as the title.
  BOOL below = [self.superview isKindOfClass:[UINavigationBar class]],
       plain = below || [self.superview isKindOfClass:[_UINavigationBarContentView class]] ||
               _searchBarStyle == UISearchBarStyleMinimal;
  UIColor *back = plain ? nil : (_barTintColor ?: UIColor.systemGroupedBackgroundColor);
  if (_backgroundImage) back = _backgroundImage.size.width > 1 ? [UIColor colorWithPatternImage:_backgroundImage] : nil;
  _backdrop.backgroundColor = back;
  UIEdgeInsets safe = self.safeAreaInsets;
  double scope = _showsScopeBar && _scopes ? 44 : 0, top = _prompt.length ? 19 : 0, side = 8;
  // Below the title it keeps to the top; as the title itself it is in the middle.
  if (below) side = apx_side_margin(b.size.width);
  _promptLabel.frame = CGRectMake(8, 4, b.size.width - 16, top ? 15 : 0);
  BOOL rtl = apx_right_to_left(self);  // then all of it is worked out from the right, and seen in a mirror
  if (rtl) safe = UIEdgeInsetsMake(safe.top, safe.right, safe.bottom, safe.left);
  double row = b.size.height - scope - top, h = MIN(36, row), left = safe.left + side,
         right = b.size.width - safe.right - side;
  if (below) row = MIN(row, 38);
  if (_showsCancelButton) {
    double w = _cancelButton.intrinsicContentSize.width;
    _cancelButton.frame = CGRectMake(right - w, top + (row - 36) / 2, w, 36);
    right -= w + 8;
  }
  _searchField.frame = CGRectMake(left, top + (row - h) / 2, MAX(0, right - left), h);
  _scopes.frame = CGRectMake(left, b.size.height - 38, b.size.width - safe.left - safe.right - 2 * side, 31);
  if (!rtl) return;
  for (UIView *v in _showsCancelButton ? @[ _searchField, _cancelButton ] : @[ _searchField ])
    v.frame = CGRectMake(b.size.width - CGRectGetMaxX(v.frame), v.frame.origin.y, v.frame.size.width, v.frame.size.height);
  if (_scopes)
    _scopes.frame = CGRectOffset(_scopes.frame, safe.right - safe.left, 0);
}
@end
