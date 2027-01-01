// The search field's tokens: they stand before the text, and the delete key takes the last one when the caret is at the start.
#import "Bars_Private.h"
#import "SearchBar_Private.h"
#import "TextEditing_Private.h"
#import "Controls_Private.h"

@interface UITextField (ApxTokens)
- (BOOL)_apxShows:(UITextFieldViewMode)mode;
- (BOOL)_apxShowsClear;
- (void)_apxTellChanged;
- (void)_apxClearTokens;
- (void)_apxTellSelection;
- (void)_apxSelect:(NSRange)range;
- (void)_apxReplace:(NSRange)range with:(NSString *)text;
- (NSUInteger)_apxLead;
- (NSRange)_apxRangeOf:(UITextRange *)range;
@end

@implementation UISearchToken {
 @package
  UIImage *_icon;
  NSString *_text;
}
+ (UISearchToken *)tokenWithIcon:(UIImage *)icon text:(NSString *)text {
  UISearchToken *t = [super new];
  t->_icon = icon;
  t->_text = [text copy] ?: @"";
  return t;
}
@end

@implementation UISearchSuggestionItem {
  NSString *_plain;
  NSAttributedString *_styled;
}
@synthesize localizedDescription = _localizedDescription, iconImage = _iconImage, representedObject = _representedObject;
- (instancetype)initWithLocalizedSuggestion:(NSString *)s { return [self initWithLocalizedSuggestion:s localizedDescription:nil iconImage:nil]; }
- (instancetype)initWithLocalizedSuggestion:(NSString *)s localizedDescription:(NSString *)d { return [self initWithLocalizedSuggestion:s localizedDescription:d iconImage:nil]; }
- (instancetype)initWithLocalizedSuggestion:(NSString *)s localizedDescription:(NSString *)d iconImage:(UIImage *)image {
  if ((self = [super init])) _plain = [s copy], _localizedDescription = [d copy], _iconImage = image;
  return self;
}
- (instancetype)initWithLocalizedAttributedSuggestion:(NSAttributedString *)s { return [self initWithLocalizedAttributedSuggestion:s localizedDescription:nil iconImage:nil]; }
- (instancetype)initWithLocalizedAttributedSuggestion:(NSAttributedString *)s localizedDescription:(NSString *)d {
  return [self initWithLocalizedAttributedSuggestion:s localizedDescription:d iconImage:nil];
}
- (instancetype)initWithLocalizedAttributedSuggestion:(NSAttributedString *)s localizedDescription:(NSString *)d iconImage:(UIImage *)image {
  if ((self = [self initWithLocalizedSuggestion:s.string localizedDescription:d iconImage:image])) _styled = [s copy];
  return self;
}
- (NSString *)localizedSuggestion { return _plain; }
- (NSAttributedString *)localizedAttributedSuggestion { return _styled ?: _plain ? [[NSAttributedString alloc] initWithString:_plain] : nil; }
@end

@implementation UISearchTextField {
  NSArray<UISearchToken *> *_tokens;
  UIView *_row;  // of the chips, which it clips
  NSArray<UIView *> *_chips;
  UIColor *_tokenColor;
  BOOL _keepsTokens;
  NSRange _picked;  // the selected tokens
}
- (void)setSearchSuggestions:(NSArray<id<UISearchSuggestion>> *)all {
  _searchSuggestions = [all copy];
  for (UIView *v = self.superview; v; v = v.superview) if ([v isKindOfClass:UISearchBar.class]) [((UISearchBar *)v)._apxOwner _apxSuggestionsChanged];
}
- (NSArray<UISearchToken *> *)tokens { return _tokens ?: @[]; }
- (void)setTokens:(NSArray<UISearchToken *> *)tokens {
  if ([self.tokens isEqualToArray:tokens ?: @[]]) return;
  _tokens = [tokens copy];
  _picked = NSMakeRange(0, 0);
  [_chips makeObjectsPerformSelector:@selector(removeFromSuperview)];
  if (!_row) {
    _row = [[UIView alloc] initWithFrame:CGRectZero];
    _row.clipsToBounds = YES;
    _row.userInteractionEnabled = NO;
    [self addSubview:_row];
  }
  NSMutableArray *chips = [NSMutableArray new];
  for (UISearchToken *t in _tokens) {
    UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
    chip.userInteractionEnabled = NO;
    [chip setTitle:t->_text forState:UIControlStateNormal];
    [chip setImage:t->_icon forState:UIControlStateNormal];
    chip.titleLabel.font = [UIFont systemFontOfSize:15];
    chip.tintColor = UIColor.whiteColor;
    chip.backgroundColor = self.tokenBackgroundColor;
    chip.layer.cornerRadius = 5;
    [_row addSubview:chip];
    [chips addObject:chip];
  }
  _chips = chips;
  [self setNeedsLayout];
  [self setNeedsDisplay];
}
- (void)insertToken:(UISearchToken *)token atIndex:(NSInteger)index {
  NSMutableArray *all = [self.tokens mutableCopy];
  [all insertObject:token atIndex:(NSUInteger)index];
  self.tokens = all;
}
- (void)removeTokenAtIndex:(NSInteger)index {
  NSMutableArray *all = [self.tokens mutableCopy];
  [all removeObjectAtIndex:(NSUInteger)index];
  self.tokens = all;
}
// UNDOCUMENTED: that nothing asks the delegate. There is no undo in a field here.
- (void)replaceTextualPortionOfRange:(UITextRange *)range withToken:(UISearchToken *)token atIndex:(NSUInteger)index {
  NSRange text = [self _apxRangeOf:range];
  [self unmarkText];
  _picked = NSMakeRange(0, 0);  // only text goes
  if (text.length) [self _apxReplace:text with:@""];
  [self insertToken:token atIndex:(NSInteger)index];
  UITextPosition *at = [self positionOfTokenAtIndex:(NSInteger)index];
  self.selectedTextRange = [self textRangeFromPosition:at toPosition:[self positionFromPosition:at offset:1]];
}

// ---- Positions: one for each token, then those of the text ----

- (NSUInteger)_apxLead { return _tokens.count; }
- (UITextRange *)textualRange { return [self textRangeFromPosition:[ApxTextPosition at:_tokens.count] toPosition:self.endOfDocument]; }
- (UITextPosition *)positionOfTokenAtIndex:(NSInteger)index { return [ApxTextPosition at:MIN((NSUInteger)MAX(index, 0), _tokens.count)]; }
- (NSRange)_apxTokensIn:(UITextRange *)range {
  NSRange r = NSIntersectionRange(((ApxTextRange *)range).range, NSMakeRange(0, _tokens.count));
  return r.length ? r : NSMakeRange(0, 0);
}
- (NSArray<UISearchToken *> *)tokensInRange:(UITextRange *)range { return [self.tokens subarrayWithRange:[self _apxTokensIn:range]]; }
- (UITextRange *)selectedTextRange {
  UITextRange *text = [super selectedTextRange];
  if (!_picked.length) return text;
  NSRange all = _picked, r = ((ApxTextRange *)text).range;
  if (r.length && NSMaxRange(_picked) == r.location) all.length += r.length;  // on into the text
  return [ApxTextRange range:all];
}
- (void)setSelectedTextRange:(UITextRange *)range {
  if (!range) return;
  NSRange picked = [self _apxTokensIn:range], was = _picked;
  UITextRange *before = [super selectedTextRange];
  [super setSelectedTextRange:range];
  _picked = picked;
  [self _apxShowPicked];
  if (!NSEqualRanges(was, picked) && [before isEqual:[super selectedTextRange]]) [self _apxTellSelection];
}
- (void)_apxSelect:(NSRange)range {
  _picked = NSMakeRange(0, 0);
  [super _apxSelect:range];
  [self _apxShowPicked];
}
- (void)_apxShowPicked {  // UNDOCUMENTED: how a selected token looks
  for (NSUInteger i = 0; i < _chips.count; i++) _chips[i].alpha = NSLocationInRange(i, _picked) ? 0.6 : 1;
  [self setNeedsDisplay];
}
- (CGRect)caretRectForPosition:(UITextPosition *)position {
  NSUInteger at = ((ApxTextPosition *)position).index;
  if (at >= _chips.count) return [super caretRectForPosition:position];
  [self layoutIfNeeded];
  CGRect r = [self convertRect:_chips[at].frame fromView:_row];
  return CGRectMake(apx_right_to_left(self) ? CGRectGetMaxX(r) : CGRectGetMinX(r) - 2, r.origin.y, 2, r.size.height);
}
// What takes the place of the selected text takes that of the selected tokens before it too.
- (void)_apxReplace:(NSRange)range with:(NSString *)text {
  if (_picked.length && NSEqualRanges(range, [self _apxRangeOf:[super selectedTextRange]])) [self _apxDropPicked];
  _picked = NSMakeRange(0, 0);
  [super _apxReplace:range with:text];
}
- (void)setText:(NSString *)text {
  _picked = NSMakeRange(0, 0);
  [super setText:text];
  [self _apxShowPicked];
}
- (void)setAttributedText:(NSAttributedString *)text {
  _picked = NSMakeRange(0, 0);
  [super setAttributedText:text];
  [self _apxShowPicked];
}
- (void)insertText:(NSString *)text {
  [self _apxDropPicked];
  [super insertText:text];
}
- (BOOL)_apxDropPicked {
  if (!_picked.length || _keepsTokens) return NO;
  NSMutableArray *all = [self.tokens mutableCopy];
  [all removeObjectsInRange:_picked];
  self.tokens = all;
  return YES;
}
- (UIColor *)tokenBackgroundColor { return _tokenColor ?: UIColor.systemBlueColor; }
- (void)setTokenBackgroundColor:(UIColor *)color {
  _tokenColor = color;
  for (UIView *chip in _chips) chip.backgroundColor = self.tokenBackgroundColor;
}
- (BOOL)allowsDeletingTokens { return !_keepsTokens; }
- (void)setAllowsDeletingTokens:(BOOL)allows { _keepsTokens = !allows; }

// ---- What the user does ----

- (void)deleteBackward {
  UITextRange *at = self.selectedTextRange;
  if ([self _apxDropPicked]) {
    if ([super selectedTextRange].empty) [self _apxTellChanged];
    else [super deleteBackward];
  } else if (_tokens.count && !_keepsTokens && (!at || (at.empty && ![self offsetFromPosition:self.textualRange.start toPosition:at.start]))) {
    [self removeTokenAtIndex:(NSInteger)_tokens.count - 1];
    [self _apxTellChanged];
  } else {
    [super deleteBackward];
  }
}
- (BOOL)_apxShowsClear {
  return [super _apxShowsClear] || (_tokens.count && !_keepsTokens && self.enabled && [self _apxShows:self.clearButtonMode]);
}
- (void)_apxClearTokens {
  if (!_keepsTokens) self.tokens = @[];
}

- (NSString *)accessibilityValue {
  NSString *text = [super accessibilityValue];
  if (!_tokens.count) return text;
  NSMutableArray *all = [NSMutableArray new];
  for (UISearchToken *t in _tokens) [all addObject:t->_text];
  if (text.length) [all addObject:text];
  return [all componentsJoinedByString:@", "];
}

// ---- Layout ----

- (double)_apxChipWidth:(UIView *)chip { return MIN(ceil([chip sizeThatFits:CGSizeZero].width) + 12, self.bounds.size.width / 2); }
- (double)_apxChipsWidth {
  double w = 0;
  for (UIView *chip in _chips) w += [self _apxChipWidth:chip] + 4;
  return w;
}
// UNDOCUMENTED: what becomes of tokens that do not fit. The text keeps a third of the field, and the last tokens, which the delete key takes,
// stay in sight: the others are cut off at the start.
- (CGRect)_apxBesideChips:(CGRect)r {
  double w = MIN([self _apxChipsWidth], floor(r.size.width * 2 / 3));
  return CGRectMake(r.origin.x + (apx_right_to_left(self) ? 0 : w), r.origin.y, r.size.width - w, r.size.height);
}
- (CGRect)textRectForBounds:(CGRect)bounds { return [self _apxBesideChips:[super textRectForBounds:bounds]]; }
- (CGRect)editingRectForBounds:(CGRect)bounds { return [self _apxBesideChips:[super editingRectForBounds:bounds]]; }
- (void)drawPlaceholderInRect:(CGRect)rect {
  if (!_tokens.count) [super drawPlaceholderInRect:rect];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect r = [super textRectForBounds:self.bounds];
  BOOL rtl = apx_right_to_left(self);
  double room = r.size.width - [self _apxBesideChips:r].size.width, x = room - [self _apxChipsWidth];
  _row.frame = CGRectMake(rtl ? CGRectGetMaxX(r) - room : r.origin.x, CGRectGetMidY(r) - 12, room, 24);
  _row.hidden = !_chips.count;
  for (UIView *chip in _chips) {
    double w = [self _apxChipWidth:chip];
    chip.frame = CGRectMake(rtl ? room - x - w : x, 0, w, 24);
    x += w + 4;
  }
}
@end
