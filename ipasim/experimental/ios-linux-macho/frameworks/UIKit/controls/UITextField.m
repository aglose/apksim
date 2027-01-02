#import "../drag/TextDrag_Private.h"
#import "TextEditing_Private.h"
#import "UIKit/gfx/UIFont_Private.h"

NSNotificationName const UITextFieldTextDidBeginEditingNotification = @"UITextFieldTextDidBeginEditingNotification",
    UITextFieldTextDidEndEditingNotification = @"UITextFieldTextDidEndEditingNotification",
    UITextFieldTextDidChangeNotification = @"UITextFieldTextDidChangeNotification";
NSString *const UITextFieldDidEndEditingReasonKey = @"UITextFieldDidEndEditingReasonKey";

// What draws the placeholder is the field, by this label's font and colour. Apps get hold of it by its name to change them.
@interface UITextFieldLabel : UILabel
@property(nonatomic, weak) UITextField *field;
@end
@implementation UITextFieldLabel
- (void)setTextColor:(UIColor *)color {
  [super setTextColor:color];
  [_field setNeedsDisplay];
}
- (void)setFont:(UIFont *)font {
  [super setFont:font];
  [_field setNeedsDisplay];
}
@end

@implementation UITextField {
  NSTimeInterval _touchedAt;
  NSMutableAttributedString *_storage;
  NSMutableDictionary *_attributes;  // defaultTextAttributes
  NSAttributedString *_placeholderRich;
  UITextFieldLabel *_placeholderLabel;  // nil until there is a placeholder
  NSRange _sel;
  UITextInputTraits *_traits;
  double _scroll;  // the text is shifted left by this to keep the caret in sight
  ApxTextLayout *_layout;
  UIButton *_clearButton;
  BOOL _forced, _willClear, _marking;
  NSRange _marked, _markedSel;
  NSDictionary *_markedStyle;
  NSWritingDirection _direction;
}
@synthesize inputView = _inputView, inputAccessoryView = _inputAccessoryView, inputDelegate = _inputDelegate;
- (BOOL)_apxActsOnTap { return YES; }

- (void)_apxSetUp {
  _storage = [[NSMutableAttributedString alloc] init];
  _attributes = [NSMutableDictionary dictionary];
  _attributes[NSFontAttributeName] = [UIFont systemFontOfSize:17];
  _attributes[NSForegroundColorAttributeName] = UIColor.labelColor;
  _textAlignment = NSTextAlignmentNatural;
  _direction = NSWritingDirectionNatural;
  _autocapitalizationType = UITextAutocapitalizationTypeSentences;
  self.contentMode = UIViewContentModeRedraw;
  self.opaque = NO;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    UIFont *font = [c decodeObjectForKey:@"UIFont"];
    if (font) self.font = font;
    UIColor *color = [c decodeObjectForKey:@"UITextColor"];
    if (color) self.textColor = color;
    if ([c containsValueForKey:@"UITextAlignment"]) self.textAlignment = [c decodeIntegerForKey:@"UITextAlignment"];
    _borderStyle = [c decodeIntegerForKey:@"UIBorderStyle"];
    self.placeholder = [c decodeObjectForKey:@"UIPlaceholder"];
    self.text = [c decodeObjectForKey:@"UIText"];
    _clearButtonMode = [c decodeIntegerForKey:@"UIClearButtonMode"];
    self.clearsOnBeginEditing = [c decodeBoolForKey:@"UIClearsOnBeginEditing"];
    apx_nib_decode_text_traits(self, c);
    self.delegate = [c decodeObjectForKey:@"UIDelegate"];
  }
  return self;
}

// ---- Text and attributes ----

- (NSString *)_apxString { return _storage.string; }
- (void)_apxTextChanged {
  _layout = nil;
  [self invalidateIntrinsicContentSize];
  [self setNeedsDisplay];
  [self setNeedsLayout];
}
- (NSDictionary *)_apxStyle {
  NSMutableDictionary *a = [_attributes mutableCopy];
  if (!a[NSParagraphStyleAttributeName]) {
    NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
    p.alignment = _textAlignment == NSTextAlignmentNatural && apx_right_to_left(self) ? NSTextAlignmentRight
                                                                                      : _textAlignment;
    p.lineBreakMode = NSLineBreakByClipping;
    a[NSParagraphStyleAttributeName] = p;
  }
  if (_direction != NSWritingDirectionNatural) {
    NSMutableParagraphStyle *p = [a[NSParagraphStyleAttributeName] mutableCopy];
    p.baseWritingDirection = _direction;
    if (_textAlignment == NSTextAlignmentNatural) p.alignment = NSTextAlignmentNatural;
    a[NSParagraphStyleAttributeName] = p;
  }
  return a;
}
- (NSWritingDirection)_apxDirectionAt:(NSUInteger)index { return _direction; }
- (void)_apxSetDirection:(NSWritingDirection)direction range:(NSRange)range {  // of the one paragraph there is
  _direction = direction;
  [self _apxTextChanged];
}
- (NSString *)text { return [_storage.string copy]; }
- (void)setText:(NSString *)text {
  text = text ?: @"";
  if ([text isEqualToString:_storage.string]) return;
  _storage = [[NSMutableAttributedString alloc] initWithString:text attributes:_attributes];
  _sel = NSMakeRange(text.length, 0);
  _marked = NSMakeRange(0, 0);
  _scroll = 0;
  _willClear = NO;
  [self _apxTextChanged];
}
- (NSAttributedString *)attributedText { return [_storage copy]; }
- (void)setAttributedText:(NSAttributedString *)text {
  _storage = text ? [text mutableCopy] : [[NSMutableAttributedString alloc] init];
  [text enumerateAttributesInRange:NSMakeRange(0, text.length) options:0
                        usingBlock:^(NSDictionary<NSAttributedStringKey, id> *a, NSRange range, BOOL *stop) {
    for (NSAttributedStringKey key in self->_attributes)
      if (!a[key]) [self->_storage addAttribute:key value:self->_attributes[key] range:range];
  }];
  _sel = NSMakeRange(_storage.length, 0);
  _marked = NSMakeRange(0, 0);
  [self _apxTextChanged];
}
- (void)_apxSet:(NSAttributedStringKey)key value:(id)value {
  if (value) {
    _attributes[key] = value;
    [_storage addAttribute:key value:value range:NSMakeRange(0, _storage.length)];
  } else {
    [_attributes removeObjectForKey:key];
    [_storage removeAttribute:key range:NSMakeRange(0, _storage.length)];
  }
  [self _apxTextChanged];
}
- (UIFont *)font { return _attributes[NSFontAttributeName]; }
- (void)setFont:(UIFont *)font {
  [self _apxSet:NSFontAttributeName value:font ?: [UIFont systemFontOfSize:17]];
  _placeholderLabel.font = self.font;
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  UITraitCollection *now = self.traitCollection;
  if (_adjustsFontForContentSizeCategory && apx_text_size_differs(previous, now))
    self.font = apx_font_for_traits(self.font, now);
}
- (UIColor *)textColor { return _attributes[NSForegroundColorAttributeName]; }
- (void)setTextColor:(UIColor *)color {
  [self _apxSet:NSForegroundColorAttributeName value:color ?: UIColor.labelColor];
}
- (void)setTextAlignment:(NSTextAlignment)alignment {
  _textAlignment = alignment;
  if (_attributes[NSParagraphStyleAttributeName]) [self _apxSet:NSParagraphStyleAttributeName value:nil];
  else [self _apxTextChanged];
}
- (NSDictionary<NSAttributedStringKey, id> *)defaultTextAttributes { return [_attributes copy]; }
- (void)setDefaultTextAttributes:(NSDictionary<NSAttributedStringKey, id> *)attributes {
  UIFont *font = self.font;
  UIColor *color = self.textColor;
  _attributes = [attributes mutableCopy] ?: [NSMutableDictionary dictionary];
  if (!_attributes[NSFontAttributeName]) _attributes[NSFontAttributeName] = font;
  if (!_attributes[NSForegroundColorAttributeName]) _attributes[NSForegroundColorAttributeName] = color;
  NSParagraphStyle *p = _attributes[NSParagraphStyleAttributeName];
  if (p) _textAlignment = p.alignment;
  [_storage setAttributes:_attributes range:NSMakeRange(0, _storage.length)];
  _placeholderLabel.font = self.font;
  [self _apxTextChanged];
}
- (NSString *)placeholder { return _placeholderRich.string; }
- (void)setPlaceholder:(NSString *)placeholder {
  self.attributedPlaceholder = placeholder ? [[NSAttributedString alloc] initWithString:placeholder] : nil;
}
- (NSAttributedString *)attributedPlaceholder { return _placeholderRich; }
- (void)setAttributedPlaceholder:(NSAttributedString *)placeholder {
  _placeholderRich = [placeholder copy];
  if (placeholder && !_placeholderLabel) {
    _placeholderLabel = [[UITextFieldLabel alloc] initWithFrame:CGRectZero];
    _placeholderLabel.font = self.font;
    _placeholderLabel.textColor = UIColor.placeholderTextColor;
    _placeholderLabel.field = self;
  }
  _placeholderLabel.text = placeholder.string;
  [self _apxTextChanged];
}
// By this name iOS 13 and later refuse it. The variable is there, and "placeholderLabel" finds it.
- (id)valueForKey:(NSString *)key {
  if ([key isEqualToString:@"_placeholderLabel"]) apx_forbidden_key(@"UITextField", key);
  return [super valueForKey:key];
}
- (NSAttributedString *)_apxShownPlaceholder {
  if (!_placeholderRich.length) return nil;
  NSMutableDictionary *base = [[self _apxStyle] mutableCopy];
  base[NSForegroundColorAttributeName] = _placeholderLabel.textColor;
  base[NSFontAttributeName] = _placeholderLabel.font;
  NSMutableParagraphStyle *p = [base[NSParagraphStyleAttributeName] mutableCopy];
  p.lineBreakMode = NSLineBreakByTruncatingTail;
  base[NSParagraphStyleAttributeName] = p;
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:_placeholderRich.string
                                                                        attributes:base];
  [_placeholderRich
      enumerateAttributesInRange:NSMakeRange(0, s.length)
                         options:0
                      usingBlock:^(NSDictionary<NSAttributedStringKey, id> *a, NSRange range, BOOL *stop) {
                        [s addAttributes:a range:range];
                      }];
  return s;
}
#define SET(type, setter, ivar) \
  -(void)setter : (type)value { \
    ivar = value;               \
    [self _apxTextChanged];     \
  }
SET(UITextBorderStyle, setBorderStyle, _borderStyle)
SET(BOOL, setSecureTextEntry, _secureTextEntry)
SET(BOOL, setAdjustsFontSizeToFitWidth, _adjustsFontSizeToFitWidth)
SET(UIImage *, setBackground, _background)
SET(UIImage *, setDisabledBackground, _disabledBackground)
SET(UITextFieldViewMode, setClearButtonMode, _clearButtonMode)
SET(UITextFieldViewMode, setLeftViewMode, _leftViewMode)
SET(UITextFieldViewMode, setRightViewMode, _rightViewMode)
- (void)setLeftView:(UIView *)view {
  if (view != _leftView) [_leftView removeFromSuperview];
  _leftView = view;
  [self _apxTextChanged];
}
- (void)setRightView:(UIView *)view {
  if (view != _rightView) [_rightView removeFromSuperview];
  _rightView = view;
  [self _apxTextChanged];
}
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  [self setNeedsDisplay];
}
- (NSDictionary<NSAttributedStringKey, id> *)typingAttributes { return _typingAttributes ?: [_attributes copy]; }

// ---- Editing ----

- (BOOL)_apxMayReplace:(NSRange)range with:(NSString *)text {
  id<UITextFieldDelegate> d = _delegate;
  return ![d respondsToSelector:@selector(textField:shouldChangeCharactersInRange:replacementString:)] ||
         [d textField:self shouldChangeCharactersInRange:range replacementString:text];
}
- (BOOL)_apxMayEdit { return YES; }
- (BOOL)_apxMayFind:(SEL)action { return NO; }
- (BOOL)_apxMaySelect { return YES; }
- (NSString *)_apxPasted:(NSString *)text { return [text stringByReplacingOccurrencesOfString:@"\n" withString:@" "]; }
- (void)_apxTellSelection {
  id<UITextFieldDelegate> d = _delegate;
  if (_editing && [d respondsToSelector:@selector(textFieldDidChangeSelection:)]) [d textFieldDidChangeSelection:self];
}
- (void)_apxSelect:(NSRange)range {
  if (NSEqualRanges(range, _sel)) return;
  [_inputDelegate selectionWillChange:self];
  _sel = range;
  if (range.location < _marked.location || NSMaxRange(range) > NSMaxRange(_marked)) [self unmarkText];
  [self setNeedsDisplay];
  if (range.length) (void)self.textDragInteraction;  // there is something to drag now
  [_inputDelegate selectionDidChange:self];
  [self _apxTellSelection];
}
- (void)_apxShowMark { [self _apxTextChanged]; }
- (void)_apxReplace:(NSRange)range with:(NSString *)text {
  range = [self _apxClamp:range];
  [_inputDelegate textWillChange:self];
  [_storage replaceCharactersInRange:range
                withAttributedString:[[NSAttributedString alloc] initWithString:text attributes:self.typingAttributes]];
  [self _apxPlaced:range length:text.length];
  _willClear = NO;
  [self _apxTextChanged];
  [_inputDelegate textDidChange:self];
  [self _apxTellSelection];
  [self _apxTellChanged];
}
- (void)_apxRestyle:(NSRange)range as:(NSAttributedString *)new {
  [_storage replaceCharactersInRange:range withAttributedString:new];
  [self _apxTextChanged];
  [self _apxTellChanged];
}
- (void)_apxTellChanged {
  [self sendActionsForControlEvents:UIControlEventEditingChanged];
  [NSNotificationCenter.defaultCenter postNotificationName:UITextFieldTextDidChangeNotification object:self];
}
- (void)_apxKey:(NSString *)key {
  id<UITextFieldDelegate> d = _delegate;
  if ([self _apxKeyEndsMark:key]) return;
  if ([key isEqualToString:@"\n"]) {
    if (_enablesReturnKeyAutomatically && !_storage.length) return;
    if ([d respondsToSelector:@selector(textFieldShouldReturn:)] && ![d textFieldShouldReturn:self]) return;
    BOOL ends = (self.allControlEvents & UIControlEventEditingDidEndOnExit) != 0;
    [self sendActionsForControlEvents:UIControlEventEditingDidEndOnExit];
    [self sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    if (ends) [self resignFirstResponder];
    return;
  }
  NSRange all = NSMakeRange(0, _storage.length);
  if (_willClear || (_clearsOnInsertion && _sel.length == all.length)) _sel = all, _marked = NSMakeRange(0, 0);  // secure fields start over
  if ([key isEqualToString:@"\b"]) {
    NSRange r = [self _apxRangeToDelete];
    if (!r.length || [self _apxMayReplace:r with:@""]) [self deleteBackward];
  } else if ([self _apxMayReplace:_sel with:key]) {
    [self insertText:key];
  }
}

- (BOOL)canBecomeFirstResponder { return self.enabled; }
- (BOOL)becomeFirstResponder {
  if (self.isFirstResponder) return YES;
  if (![self canBecomeFirstResponder]) return NO;
  if (!self.window) return [super becomeFirstResponder];  // later
  id<UITextFieldDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(textFieldShouldBeginEditing:)] && ![d textFieldShouldBeginEditing:self])
    return NO;
  return [super becomeFirstResponder];
}
- (BOOL)resignFirstResponder {
  id<UITextFieldDelegate> d = _delegate;
  if (self.isFirstResponder && !_forced && [d respondsToSelector:@selector(textFieldShouldEndEditing:)] &&
      ![d textFieldShouldEndEditing:self])
    return NO;
  return [super resignFirstResponder];
}
- (void)_apxForceEnd {
  _forced = YES;
  [self resignFirstResponder];
  _forced = NO;
}
- (void)_apxBeganEditing {
  if (_editing) return;
  _editing = YES;
  _sel = NSMakeRange(_storage.length, 0);
  if (_clearsOnBeginEditing && _storage.length) {
    id<UITextFieldDelegate> d = _delegate;
    if (![d respondsToSelector:@selector(textFieldShouldClear:)] || [d textFieldShouldClear:self]) self.text = @"";
  }
  _willClear = _secureTextEntry && _storage.length;
  [self _apxTextChanged];
  id<UITextFieldDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(textFieldDidBeginEditing:)]) [d textFieldDidBeginEditing:self];
  [self sendActionsForControlEvents:UIControlEventEditingDidBegin];
  [NSNotificationCenter.defaultCenter postNotificationName:UITextFieldTextDidBeginEditingNotification object:self];
}
- (void)_apxEndedEditing {
  if (!_editing) return;
  _editing = NO;
  _marked = NSMakeRange(0, 0);
  _scroll = 0;
  [self _apxTextChanged];
  id<UITextFieldDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(textFieldDidEndEditing:reason:)])
    [d textFieldDidEndEditing:self reason:UITextFieldDidEndEditingReasonCommitted];
  else if ([d respondsToSelector:@selector(textFieldDidEndEditing:)])
    [d textFieldDidEndEditing:self];
  [self sendActionsForControlEvents:UIControlEventEditingDidEnd];
  [NSNotificationCenter.defaultCenter postNotificationName:UITextFieldTextDidEndEditingNotification object:self
                                                  userInfo:@{UITextFieldDidEndEditingReasonKey : @0}];
}
- (void)willMoveToWindow:(UIWindow *)window {
  [super willMoveToWindow:window];
  if (!window && self.isFirstResponder) [self _apxForceEnd];
}
- (void)reloadInputViews { apx_reload_input_views(self); }

- (UIMenu *)_apxEditMenu:(NSArray<UIMenuElement *> *)suggested {
  id<UITextFieldDelegate> d = _delegate;
  if (![d respondsToSelector:@selector(textField:editMenuForCharactersInRange:suggestedActions:)]) return nil;
  return [d textField:self editMenuForCharactersInRange:_sel suggestedActions:suggested];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  _touchedAt = touch.timestamp;
  return [super beginTrackingWithTouch:touch withEvent:event];
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  [super endTrackingWithTouch:touch withEvent:event];
  if (!self.touchInside) return;
  BOOL was = _editing;
  if (!was && ![self becomeFirstResponder]) return;
  if (!_editing) return;
  CGPoint p = [touch locationInView:self];
  BOOL held = touch.timestamp - _touchedAt >= 0.5;
  NSRange caret = NSMakeRange([self _apxIndexOf:[self closestPositionToPoint:p]], 0);
  if (touch.tapCount == 2) {
    [self select:nil];
    [self _apxShowMenu];
  } else if (was || held) {
    BOOL again = NSEqualRanges(caret, _sel);
    [self setSelectedTextRange:[self _apxRange:caret]];
    if (held || again) [self _apxShowMenu];
  }
}

// ---- Rectangles ----

- (BOOL)_apxShows:(UITextFieldViewMode)mode {
  return mode == UITextFieldViewModeAlways || (mode == UITextFieldViewModeWhileEditing && _editing) ||
         (mode == UITextFieldViewModeUnlessEditing && !_editing);
}
- (BOOL)_apxShowsClear { return _storage.length && self.enabled && [self _apxShows:_clearButtonMode]; }
- (BOOL)_apxShowsRight { return _rightView && [self _apxShows:_rightViewMode] && ![self _apxShowsClear]; }
- (BOOL)_apxShowsLeft { return _leftView && [self _apxShows:_leftViewMode]; }
- (UIEdgeInsets)_apxBorderInsets {
  switch (_borderStyle) {
    case UITextBorderStyleRoundedRect: case UITextBorderStyleBezel: return UIEdgeInsetsMake(2, 7, 2, 7);
    case UITextBorderStyleLine: return UIEdgeInsetsMake(1, 2, 1, 2);
    case UITextBorderStyleNone: break;
  }
  return UIEdgeInsetsZero;
}
- (CGRect)borderRectForBounds:(CGRect)bounds { return bounds; }
- (CGRect)_apxTextRect:(CGRect)bounds {
  UIEdgeInsets i = [self _apxBorderInsets];
  CGRect r = UIEdgeInsetsInsetRect(bounds, i);
  BOOL rtl = apx_right_to_left(self);
  double left = CGRectGetMinX(r), right = CGRectGetMaxX(r);
  CGRect lead = [self _apxShowsLeft] ? [self leftViewRectForBounds:bounds] : CGRectNull;
  CGRect trail = [self _apxShowsClear] ? [self clearButtonRectForBounds:bounds]
                 : [self _apxShowsRight] ? [self rightViewRectForBounds:bounds] : CGRectNull;
  if (rtl) {
    CGRect t = lead;
    lead = trail, trail = t;
  }
  if (!CGRectIsNull(lead))
    left = MAX(left, CGRectGetMaxX(lead) + (_borderStyle == UITextBorderStyleRoundedRect ? 4 : 0));
  if (!CGRectIsNull(trail))
    right = MIN(right, CGRectGetMinX(trail) - (_borderStyle == UITextBorderStyleRoundedRect ? 4 : 0));
  return CGRectMake(left, r.origin.y, MAX(0, right - left), r.size.height);
}
- (CGRect)textRectForBounds:(CGRect)bounds { return [self _apxTextRect:bounds]; }
- (CGRect)editingRectForBounds:(CGRect)bounds { return [self _apxTextRect:bounds]; }
- (CGRect)placeholderRectForBounds:(CGRect)bounds {
  return _editing ? [self editingRectForBounds:bounds] : [self textRectForBounds:bounds];
}
- (CGRect)_apxSide:(CGSize)size in:(CGRect)bounds right:(BOOL)right margin:(double)margin {
  double y = bounds.origin.y + (bounds.size.height - size.height) / 2;
  if (apx_right_to_left(self)) right = !right;
  return CGRectMake(right ? CGRectGetMaxX(bounds) - size.width - margin : bounds.origin.x + margin, floor(y),
                    size.width, size.height);
}
- (CGSize)_apxSizeOf:(UIView *)view {
  CGSize s = view.bounds.size;
  return s.width > 0 && view.translatesAutoresizingMaskIntoConstraints
             ? s
             : [view systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
}
- (CGRect)clearButtonRectForBounds:(CGRect)bounds {
  return [self _apxSide:CGSizeMake(19, 19) in:bounds right:YES margin:_borderStyle == UITextBorderStyleNone ? 0 : 5];
}
- (CGRect)leftViewRectForBounds:(CGRect)bounds {
  return [self _apxSide:[self _apxSizeOf:_leftView] in:bounds right:NO margin:0];
}
- (CGRect)rightViewRectForBounds:(CGRect)bounds {
  return [self _apxSide:[self _apxSizeOf:_rightView] in:bounds right:YES margin:0];
}

- (CGSize)_apxWanted {
  NSAttributedString *s = _storage.length ? [self _apxShownText] : [self _apxShownPlaceholder];
  double w = 0;
  if (s) {
    ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:s size:CGSizeZero];
    l.secure = _secureTextEntry && _storage.length;
    w = l.usedSize.width;
  }
  UIEdgeInsets i = [self _apxBorderInsets];
  double line = ceil(self.font.lineHeight) + 1, extra = _borderStyle == UITextBorderStyleNone ? 0 : 12;
  if ([self _apxShowsLeft]) w += [self _apxSizeOf:_leftView].width;
  if ([self _apxShowsRight]) w += [self _apxSizeOf:_rightView].width;
  else if (_clearButtonMode != UITextFieldViewModeNever) w += 24;
  return CGSizeMake(apx_ceil(w + i.left + i.right), line + extra);
}
- (CGSize)intrinsicContentSize { return [self _apxWanted]; }
- (CGSize)sizeThatFits:(CGSize)size { return [self _apxWanted]; }
- (CGFloat)_apxFirstBaseline {
  UIFont *f = self.font;
  return ([self _apxWanted].height - f.lineHeight) / 2 + f.ascender;
}
- (CGFloat)_apxLastBaseline { return [self _apxWanted].height - [self _apxFirstBaseline]; }
- (CGFloat)_apxTextPlace {
  UIControlContentVerticalAlignment a = self.contentVerticalAlignment;
  return a == UIControlContentVerticalAlignmentTop ? 0 : a == UIControlContentVerticalAlignmentBottom ? 1 : 0.5;
}

// ---- Layout and drawing ----

- (NSAttributedString *)_apxShownText {
  NSMutableAttributedString *s = [_storage mutableCopy];
  NSDictionary *style = [self _apxStyle];
  NSRange all = NSMakeRange(0, s.length);
  if (all.length) [s addAttribute:NSParagraphStyleAttributeName value:style[NSParagraphStyleAttributeName] range:all];
  if (!self.enabled && all.length)
    [s addAttribute:NSForegroundColorAttributeName value:UIColor.tertiaryLabelColor range:all];
  if (!all.length) return [[NSAttributedString alloc] initWithString:@"" attributes:style];
  if (_marked.length) [s addAttributes:_markedStyle ?: apx_marked_style() range:_marked];
  return s;
}
- (CGRect)_apxCurrentRect {
  return _editing ? [self editingRectForBounds:self.bounds] : [self textRectForBounds:self.bounds];
}
- (CGRect)_apxCaretAt:(NSUInteger)index { return [[self _apxLaidOut] caretRectForIndex:index]; }
- (NSArray<NSValue *> *)_apxRectsOf:(NSRange)range { return [[self _apxLaidOut] rectsForRange:range]; }
- (NSUInteger)_apxNearest:(CGPoint)point { return [[self _apxLaidOut] closestIndexToPoint:point]; }
- (NSUInteger)_apxCharacterOn:(CGPoint)point { return [[self _apxLaidOut] characterIndexAtPoint:point]; }  // NSNotFound beside the text
- (ApxTextLayout *)_apxLaidOut {
  if (_layout) return _layout;
  double room = [self _apxCurrentRect].size.width;
  NSAttributedString *text = [self _apxShownText];
  _layout = [[ApxTextLayout alloc] initWithAttributedString:text size:CGSizeZero];
  _layout.maximumNumberOfLines = 1;
  _layout.secure = _secureTextEntry;
  if (_layout.usedSize.width <= room) {
    _layout.size = CGSizeMake(room, 0);  // aligned in the room there is
  } else if (_adjustsFontSizeToFitWidth) {
    double least = self.font.pointSize > 0 ? _minimumFontSize / self.font.pointSize : 1;
    _layout.size = CGSizeMake(room, 0);
    _layout.minimumScaleFactor = MAX(0.01, MIN(1, least));
    if (_layout.truncated && _editing) _layout.size = CGSizeZero;
  } else if (!_editing) {
    _layout.size = CGSizeMake(room, 0);
    _layout.truncation = NSLineBreakByTruncatingTail;
  }
  _layout.paragraphLineBreakModes = NO;
  return _layout;
}
- (double)_apxTop:(double)height in:(CGRect)rect {
  double y = rect.origin.y;
  switch (self.contentVerticalAlignment) {
    case UIControlContentVerticalAlignmentTop: break;
    case UIControlContentVerticalAlignmentBottom: y += rect.size.height - height; break;
    default: y += (rect.size.height - height) / 2; break;
  }
  return apx_pixel(y);
}
- (CGPoint)_apxTextOrigin {
  CGRect r = [self _apxCurrentRect];
  return CGPointMake(r.origin.x - _scroll, [self _apxTop:[self _apxLaidOut].usedSize.height in:r]);
}
- (void)_apxFollowCaret {
  CGRect r = [self _apxCurrentRect];
  double width = [self _apxLaidOut].usedSize.width;
  if (!_editing || width <= r.size.width) {
    _scroll = 0;
    return;
  }
  double x = [[self _apxLaidOut] caretRectForIndex:NSMaxRange(_sel)].origin.x;
  if (x - _scroll > r.size.width - 2) _scroll = x - r.size.width + 2;
  if (x - _scroll < 0) _scroll = MAX(0, x - r.size.width / 4);
  _scroll = MAX(0, MIN(_scroll, width - r.size.width + 2));
}

- (void)layoutSubviews {
  [super layoutSubviews];
  _layout = nil;
  CGRect b = self.bounds;
  BOOL left = [self _apxShowsLeft], right = [self _apxShowsRight], clear = [self _apxShowsClear];
  if (left) {
    _leftView.frame = [self leftViewRectForBounds:b];
    if (_leftView.superview != self) [self addSubview:_leftView];
  } else {
    [_leftView removeFromSuperview];
  }
  if (right) {
    _rightView.frame = [self rightViewRectForBounds:b];
    if (_rightView.superview != self) [self addSubview:_rightView];
  } else {
    [_rightView removeFromSuperview];
  }
  if (clear) {
    self._clearButton.frame = [self clearButtonRectForBounds:b];
    if (_clearButton.superview != self) [self addSubview:_clearButton];
  } else {
    [_clearButton removeFromSuperview];
  }
  [self setNeedsDisplay];
}
- (UIButton *)_clearButton {  // apps ask for it with key-value coding, also before it is shown, to give it a picture
  if (_clearButton) return _clearButton;
  _clearButton = [UIButton buttonWithType:UIButtonTypeCustom];
  [_clearButton setImage:apx_glyph(ApxGlyphClear, 17) forState:UIControlStateNormal];
  _clearButton.tintColor = UIColor.systemGray3Color;
  _clearButton.accessibilityLabel = apx_kit_string(@"Clear text");
  [_clearButton addTarget:self action:@selector(_apxClear) forControlEvents:UIControlEventTouchUpInside];
  return _clearButton;
}
- (void)_apxClear {
  id<UITextFieldDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(textFieldShouldClear:)] && ![d textFieldShouldClear:self]) return;
  [self _apxClearTokens];
  [self _apxReplace:NSMakeRange(0, _storage.length) with:@""];
}

- (void)_apxClearTokens {}  // UISearchTextField

- (void)drawRect:(CGRect)dirty {
  CGRect b = self.bounds, border = [self borderRectForBounds:b];
  UIImage *image = !self.enabled && _disabledBackground ? _disabledBackground : _background;
  if (image && _borderStyle != UITextBorderStyleRoundedRect) {
    [image drawInRect:border];
  } else if (_borderStyle != UITextBorderStyleNone) {
    BOOL round = _borderStyle == UITextBorderStyleRoundedRect;
    double hair = round ? 1 / (self.contentScaleFactor ?: 1) : 1;
    CGRect r = CGRectInset(border, hair / 2, hair / 2);
    UIBezierPath *path =
        round ? [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:6] : [UIBezierPath bezierPathWithRect:r];
    if (round && !self.backgroundColor) {
      [(self.enabled ? UIColor.systemBackgroundColor : UIColor.secondarySystemBackgroundColor) setFill];
      [path fill];
    }
    [(round ? UIColor.systemGray4Color : UIColor.labelColor) setStroke];
    path.lineWidth = hair;
    [path stroke];
  }
  if (!_storage.length && _placeholderRich.length) [self drawPlaceholderInRect:[self placeholderRectForBounds:b]];
  if (_storage.length || _editing) {
    [self _apxFollowCaret];
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect r = [self _apxCurrentRect];
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectInset(r, -2, 0));
    if (_editing && _sel.length) {
      [[self.tintColor colorWithAlphaComponent:0.2] setFill];
      for (UITextSelectionRect *s in [self selectionRectsForRange:self.selectedTextRange]) UIRectFill(s.rect);
    }
    if (_storage.length) [self drawTextInRect:r];
    if (_editing && !_sel.length && (![self _apxLead] || self.selectedTextRange.empty)) {
      [_traits.insertionPointColor ?: self.tintColor setFill];
      UIRectFill([self caretRectForPosition:[self _apxAt:_sel.location]]);
    }
    CGContextRestoreGState(c);
  }
}
- (void)drawTextInRect:(CGRect)rect {
  ApxTextLayout *l = [self _apxLaidOut];
  [l drawAtPoint:CGPointMake(rect.origin.x - _scroll, [self _apxTop:l.usedSize.height in:rect])];
}
- (void)drawPlaceholderInRect:(CGRect)rect {
  ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:[self _apxShownPlaceholder] size:rect.size];
  l.maximumNumberOfLines = 1;
  l.truncation = NSLineBreakByTruncatingTail;
  [l drawAtPoint:CGPointMake(rect.origin.x, [self _apxTop:l.usedSize.height in:rect])];
}

- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel {
  return [super accessibilityLabel] ?: _storage.length ? nil : _placeholderRich.string;
}
- (NSString *)accessibilityValue {
  NSString *own = [super accessibilityValue];
  if (own || !_storage.length) return own;
  return _secureTextEntry ? [@"" stringByPaddingToLength:_storage.length withString:@"\u2022" startingAtIndex:0]
                          : self.text;
}

#include "TextInput.inc.h"
@end
