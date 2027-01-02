// The text view: a scroll view over one container of a TextKit stack. What is on screen (and a little around it) is
// drawn by one subview, so an app's own drawRect: of the text view shows below the text, as on iOS.
#import "../drag/TextDrag_Private.h"
#import "TextEditing_Private.h"
#import "UIKit/gfx/UIFont_Private.h"
#import "TextKit2_Private.h"
#import "Find_Private.h"
#import <UIKit/UIGestureRecognizerSubclass.h>

NSNotificationName const UITextViewTextDidBeginEditingNotification = @"UITextViewTextDidBeginEditingNotification",
    UITextViewTextDidChangeNotification = @"UITextViewTextDidChangeNotification",
    UITextViewTextDidEndEditingNotification = @"UITextViewTextDidEndEditingNotification";

@interface ApxTextTap : UITapGestureRecognizer {  // every tap, which knows how many it is
 @package
  NSUInteger _count;
}
@end
@implementation ApxTextTap
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  _count = touches.anyObject.tapCount;
  [super touchesEnded:touches withEvent:event];
}
@end

// One stretch of typing or deleting, undone in one step: `length` characters at `location` stand where `old` was.
@interface ApxTyping : NSObject {
 @package
  NSUInteger _location, _length;
  NSAttributedString *_old;
}
@end
@implementation ApxTyping
@end

@interface UITextView () <ApxTextContainerOwner, UIGestureRecognizerDelegate, UITextSearching, UIFindInteractionDelegate>
- (void)_apxDrawText:(UIView *)into;
@end
@interface ApxTextContent : UIView
@end
@implementation ApxTextContent
- (void)drawRect:(CGRect)dirty { [(UITextView *)self.superview _apxDrawText:self]; }
@end

@interface NSDataDetector ()
+ (NSArray<NSValue *> *)_apxParcelsIn:(NSString *)s;
@end
NSAttributedStringKey const UITextItemTagAttributeName = @"UITextItemTagAttributeName";
@interface UITextItem () {
 @public
  UITextItemContentType _contentType;
  NSRange _range;
  NSURL *_link;
  NSTextAttachment *_textAttachment;
  NSString *_tagIdentifier;
}
@end
@implementation UITextItem
@end
@implementation UITextItemMenuPreview {
 @public
  UIView *_view;
}
+ (instancetype)defaultPreview { return [[self alloc] initWithView:nil]; }
- (instancetype)initWithView:(UIView *)view {
  if ((self = [super init])) _view = view;
  return self;
}
@end
@implementation UITextItemMenuConfiguration {
 @public
  UITextItemMenuPreview *_preview;
  UIMenu *_menu;
}
+ (instancetype)configurationWithMenu:(UIMenu *)menu { return [self configurationWithPreview:UITextItemMenuPreview.defaultPreview menu:menu]; }
+ (instancetype)configurationWithPreview:(UITextItemMenuPreview *)preview menu:(UIMenu *)menu {
  UITextItemMenuConfiguration *c = [[self alloc] init];
  c->_preview = preview, c->_menu = menu;
  return c;
}
@end

@implementation UITextView {
  BOOL _pressedItem, _pressedSelection;
  UILabel *_placeholderLabel;  // only key-value coding sets it, as on iOS: it shows while there is no text
  NSTextContainer *_container;
  NSLayoutManager *_layoutManager;
  NSTextStorage *_storage;
  NSTextLayoutManager *_newLayout;  // of TextKit 2, for the app: made when it is asked for, and none once layoutManager was
  NSTextContentStorage *_content2;
  BOOL _oldKit;
  NSArray<NSTextAttachmentViewProvider *> *_shownViews;
  NSMutableDictionary *_plain;  // the style of text typed into an empty view
  NSDictionary *_typing;        // set by the app, until the selection moves
  NSRange _sel;
  UITextInputTraits *_traits;
  ApxTextContent *_content;
  ApxTextTap *_tap;
  UILongPressGestureRecognizer *_press;
  NSUndoManager *_undo;
  ApxTyping *_run;
  CGSize _shownSize;
  NSMutableDictionary<NSValue *, NSNumber *> *_found;  // how what was found is decorated
  BOOL _findAgain;
  BOOL _editing, _forced, _replacing, _sizeKnown, _linksSet, _marking, _ownFragments;
  double _ownHeight;  // of the app's fragments, if there were any when the text was measured last
  NSRange _marked, _markedSel;
  NSDictionary *_markedStyle;
  NSArray<NSTextCheckingResult *> *_links;  // what dataDetectorTypes finds in the text; nil: to be looked for
}
@dynamic delegate;
@synthesize inputView = _inputView, inputAccessoryView = _inputAccessoryView, inputDelegate = _inputDelegate;

- (instancetype)initWithFrame:(CGRect)frame { return [self initWithFrame:frame textContainer:nil]; }
- (instancetype)initWithFrame:(CGRect)frame textContainer:(NSTextContainer *)container {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp:container];
  return self;
}
+ (instancetype)textViewUsingTextLayoutManager:(BOOL)uses {
  UITextView *v = [[self alloc] initWithFrame:CGRectZero textContainer:nil];
  v->_oldKit = !uses;
  return v;
}
- (void)_apxSetUp:(NSTextContainer *)container {
  _plain = [NSMutableDictionary dictionary];
  _editable = _selectable = YES;
  _textContainerInset = UIEdgeInsetsMake(8, 0, 8, 0);
  _autocapitalizationType = UITextAutocapitalizationTypeSentences;
  if (!container) {
    container = [[NSTextContainer alloc] initWithSize:CGSizeZero];
    container.widthTracksTextView = YES;
  } else if (container.size.width < 1e6) {
    // UNDOCUMENTED: apps give a text view a container of any width, never say that it follows the view, and it does.
    container.widthTracksTextView = YES;
  }
  _container = container;
  NSTextLayoutManager *given = container.textLayoutManager;
  _oldKit = [container _apxLayoutManager] && !given;
  _layoutManager = [container _apxLayoutManager] ?: [[NSLayoutManager alloc] init];
  if (![container _apxLayoutManager]) [_layoutManager addTextContainer:container];
  _storage = _layoutManager.textStorage;
  if (given) {
    _newLayout = given;
    NSTextContentManager *content = given.textContentManager;
    if ([content isKindOfClass:NSTextContentStorage.class]) _content2 = (NSTextContentStorage *)content;
    else if (content) apx_gap("a UITextView shows only the text of an NSTextContentStorage");
    if (_content2 && !_storage) _storage = _content2.textStorage;
    if (!given.textViewportLayoutController.delegate) given.textViewportLayoutController.delegate = self;
  }
  if (!_storage) _storage = [[NSTextStorage alloc] init];
  if (!_layoutManager.textStorage) [_storage addLayoutManager:_layoutManager];
  container._apxOwner = self;
  _linkTextAttributes = @{};
  self.backgroundColor = UIColor.systemBackgroundColor;
  _content = [[ApxTextContent alloc] initWithFrame:self.bounds];
  _content.opaque = NO;
  _content.userInteractionEnabled = NO;
  _content.contentMode = UIViewContentModeRedraw;
  [self addSubview:_content];
  _tap = [[ApxTextTap alloc] initWithTarget:self action:@selector(_apxTapped:)];
  _tap.delegate = self;
  [self addGestureRecognizer:_tap];
  _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPressed:)];
  _press.delegate = self;
  [self addGestureRecognizer:_press];
  [self _apxTintLinks];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp:[c decodeObjectForKey:@"NSTextContainer"]];
    UIFont *font = [c decodeObjectForKey:@"UIFont"];
    if (font) self.font = font;
    UIColor *color = [c decodeObjectForKey:@"UITextColor"];
    if (color) self.textColor = color;
    if ([c containsValueForKey:@"UITextAlignment"]) self.textAlignment = [c decodeIntegerForKey:@"UITextAlignment"];
    NSString *text = [c decodeObjectForKey:@"UIText"];
    if (text) self.text = text;
    NSAttributedString *rich = [c decodeObjectForKey:@"UIAttributedText"];
    if (rich) self.attributedText = rich;
    if ([c containsValueForKey:@"UIEditable"]) self.editable = [c decodeBoolForKey:@"UIEditable"];
    if ([c containsValueForKey:@"UISelectable"]) self.selectable = [c decodeBoolForKey:@"UISelectable"];
    self.dataDetectorTypes = (UIDataDetectorTypes)[c decodeIntegerForKey:@"UIDataDetectorTypes"];
    apx_nib_decode_text_traits(self, c);
    id delegate = [c decodeObjectForKey:@"UIDelegate"];
    if (delegate) self.delegate = delegate;
  }
  return self;
}
// By the getter, as iOS does: subclasses with a placeholder override it to hear of every change.
- (id<UITextViewDelegate>)_apxDelegate { return self.delegate; }

- (NSTextContainer *)textContainer { return _container; }
// Whoever asks for the old layout manager works with glyphs, which TextKit 2 has none of: the new one goes, as on iOS.
- (NSLayoutManager *)layoutManager {
  if (!_oldKit) {
    _oldKit = YES;
    [_content2 removeTextLayoutManager:_newLayout];
    _newLayout.textContainer = nil;
    _newLayout = nil, _content2 = nil;
  }
  return _layoutManager;
}
- (NSTextLayoutManager *)textLayoutManager {
  if (_newLayout || _oldKit) return _newLayout;
  _newLayout = [[NSTextLayoutManager alloc] init];
  _newLayout._apxLinkAttributes = _layoutManager._apxLinkAttributes;
  _newLayout._apxEmptyFont = _layoutManager._apxEmptyFont;
  _content2 = [[NSTextContentStorage alloc] init];
  _content2.textStorage = _storage;
  [_content2 addTextLayoutManager:_newLayout];
  _newLayout.textContainer = _container;
  [self _apxMeasure];
  _newLayout.textViewportLayoutController.delegate = self;
  return _newLayout;
}
- (NSTextLayoutManager *)_apxNewLayout:(BOOL)views { return views ? self.textLayoutManager : _newLayout; }
- (void)_apxNeedsDrawing { [_content setNeedsDisplay]; }

// The viewport of its layout is what shows. The fragments are drawn with everything else (_apxDrawText:), not into surfaces of their own.
- (CGRect)viewportBoundsForTextViewportLayoutController:(NSTextViewportLayoutController *)controller {
  return CGRectOffset(self.bounds, -_textContainerInset.left, -_textContainerInset.top);
}
- (void)textViewportLayoutController:(NSTextViewportLayoutController *)controller configureRenderingSurfaceForTextLayoutFragment:(NSTextLayoutFragment *)f {}
- (void)textViewportLayoutControllerWillLayout:(NSTextViewportLayoutController *)controller {}
- (void)textViewportLayoutControllerDidLayout:(NSTextViewportLayoutController *)controller { [self _apxShowViews]; }
- (void)textViewportLayoutControllerReceivedSetNeedsLayout:(NSTextViewportLayoutController *)controller {
  [_content setNeedsDisplay];
  [self setNeedsLayout];
  if (_newLayout._apxLaysDifferently || _ownFragments) _sizeKnown = NO;  // the app's fragments may be of another height
}
// The views of the attachments near what shows.
- (void)_apxShowViews {
  NSMutableArray<NSTextAttachmentViewProvider *> *all = [NSMutableArray array];
  NSTextLayoutManager *m = _newLayout;
  NSTextRange *seen = m.textViewportLayoutController.viewportRange;
  if (seen)
    [m enumerateTextLayoutFragmentsFromLocation:seen.location options:0 usingBlock:^BOOL(NSTextLayoutFragment *f) {
      if (!apx_text_before(f.rangeInElement.location, seen.endLocation) && !f.rangeInElement.isEmpty) return NO;
      for (NSTextAttachmentViewProvider *p in f.textAttachmentViewProviders) {
        CGRect at = [f frameForTextAttachmentAtLocation:p.location], o = f.layoutFragmentFrame;
        if (!p.view) continue;
        p.view.frame = CGRectOffset(at, o.origin.x + self->_textContainerInset.left, o.origin.y + self->_textContainerInset.top);
        if (p.view.superview != self) [self insertSubview:p.view aboveSubview:self->_content];
        [all addObject:p];
      }
      return YES;
    }];
  for (NSTextAttachmentViewProvider *p in _shownViews) if (![all containsObject:p]) [p.view removeFromSuperview];
  _shownViews = all.count ? all : nil;
}
- (NSTextStorage *)textStorage { return _storage; }

// ---- Text and its style ----

- (NSString *)_apxString { return _storage.string; }
- (NSDictionary *)_apxAttributesAt:(NSUInteger)index {  // without what belongs to that one piece of text
  NSDictionary *a = [_storage attributesAtIndex:index effectiveRange:NULL];
  if (!a[NSLinkAttributeName] && !a[NSAttachmentAttributeName] && !a[NSAdaptiveImageGlyphAttributeName]) return a;
  NSMutableDictionary *m = [a mutableCopy];
  [m removeObjectsForKeys:@[ NSLinkAttributeName, NSAttachmentAttributeName, NSAdaptiveImageGlyphAttributeName ]];
  return m;
}
- (NSDictionary *)_apxFilled:(NSDictionary *)style {
  NSMutableDictionary *a = [style mutableCopy] ?: [NSMutableDictionary dictionary];
  if (!a[NSFontAttributeName]) a[NSFontAttributeName] = [UIFont fontWithName:@"Helvetica" size:12];
  if (!a[NSForegroundColorAttributeName]) a[NSForegroundColorAttributeName] = UIColor.labelColor;
  return a;
}
- (NSString *)text { return [_storage.string copy]; }
- (void)setText:(NSString *)text {
  NSMutableDictionary *style = [NSMutableDictionary dictionary];
  style[NSFontAttributeName] = self.font;
  style[NSForegroundColorAttributeName] = self.textColor;
  if (self.textAlignment != NSTextAlignmentNatural) {
    NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
    p.alignment = self.textAlignment;
    style[NSParagraphStyleAttributeName] = p;
  }
  if (!text.length) _plain = style;
  [self _apxSetAll:[[NSAttributedString alloc] initWithString:text ?: @"" attributes:[self _apxFilled:style]]];
}
- (NSAttributedString *)attributedText { return [_storage copy]; }
- (void)setAttributedText:(NSAttributedString *)text {
  [self _apxSetAll:text ?: [[NSAttributedString alloc] init]];
}
- (void)_apxSetAll:(NSAttributedString *)text {
  if (!text.length && _storage.length) _plain = [[self _apxAttributesAt:0] mutableCopy];
  _replacing = YES;
  [_storage setAttributedString:text];
  _replacing = NO;
  _typing = nil;
  _marked = NSMakeRange(0, 0);
  [self _apxForgetEdits];
  NSRange end = NSMakeRange(_storage.length, 0);
  BOOL moved = !NSEqualRanges(end, _sel);
  _sel = end;
  [self _apxTextChanged];
  if (moved) [self _apxTellSelection];
}
- (id)_apxStyle:(NSAttributedStringKey)key {
  return _storage.length ? [_storage attribute:key atIndex:0 effectiveRange:NULL] : (_typing ?: _plain)[key];
}
- (void)_apxSet:(NSAttributedStringKey)key value:(id)value {
  if (value) _plain[key] = value;
  else [_plain removeObjectForKey:key];
  if (_typing) {
    NSMutableDictionary *t = [_typing mutableCopy];
    t[key] = value;
    _typing = t;
  }
  NSRange all = NSMakeRange(0, _storage.length);
  if (!all.length) {
    [self _apxTextChanged];
    return;
  }
  if (value) [_storage addAttribute:key value:value range:all];
  else [_storage removeAttribute:key range:all];
}
- (UIFont *)font { return [self _apxStyle:NSFontAttributeName]; }
- (void)setFont:(UIFont *)font { [self _apxSet:NSFontAttributeName value:font]; }
- (UIColor *)textColor { return [self _apxStyle:NSForegroundColorAttributeName]; }
- (void)setTextColor:(UIColor *)color {
  [self _apxSet:NSForegroundColorAttributeName value:color ?: UIColor.labelColor];
}
- (NSTextAlignment)textAlignment {
  NSParagraphStyle *p = [self _apxStyle:NSParagraphStyleAttributeName];
  return p ? p.alignment : NSTextAlignmentNatural;
}
static NSParagraphStyle *aligned(NSParagraphStyle *style, NSTextAlignment alignment) {
  NSMutableParagraphStyle *p = style ? [style mutableCopy] : [[NSMutableParagraphStyle alloc] init];
  p.alignment = alignment;
  return p;
}
- (void)setTextAlignment:(NSTextAlignment)alignment {
  if (alignment == self.textAlignment && !_storage.length) return;
  _plain[NSParagraphStyleAttributeName] = aligned(_plain[NSParagraphStyleAttributeName], alignment);
  if (_typing) {
    NSMutableDictionary *t = [_typing mutableCopy];
    t[NSParagraphStyleAttributeName] = aligned(t[NSParagraphStyleAttributeName], alignment);
    _typing = t;
  }
  [_storage beginEditing];
  [_storage enumerateAttribute:NSParagraphStyleAttributeName
                       inRange:NSMakeRange(0, _storage.length)
                       options:0
                    usingBlock:^(NSParagraphStyle *p, NSRange range, BOOL *stop) {
                      [self->_storage addAttribute:NSParagraphStyleAttributeName
                                             value:aligned(p, alignment)
                                             range:range];
                    }];
  [_storage endEditing];
  [self _apxTextChanged];
}
- (NSDictionary<NSAttributedStringKey, id> *)typingAttributes { return [self _apxTypingFor:_sel]; }
- (NSDictionary *)_apxTypingFor:(NSRange)range {
  if (_typing && NSEqualRanges(range, _sel)) return _typing;
  if (!_storage.length) return [self _apxFilled:_plain];
  // As the first character that goes away, or as the one before.
  return [self
      _apxAttributesAt:range.length || !range.location ? MIN(range.location, _storage.length - 1) : range.location - 1];
}
- (void)setTypingAttributes:(NSDictionary<NSAttributedStringKey, id> *)attributes {
  if (_storage.length) _typing = [attributes copy];
  else _plain = [attributes mutableCopy] ?: [NSMutableDictionary dictionary];
  if (!_storage.length || !_sel.length) [self _apxTextChanged];
}
- (void)setLinkTextAttributes:(NSDictionary<NSAttributedStringKey, id> *)attributes {
  _linkTextAttributes = [attributes copy];
  _linksSet = YES;
  [self _apxTintLinks];
}
- (void)_apxTintLinks {
  if (!_linksSet) _linkTextAttributes = @{NSForegroundColorAttributeName : self.tintColor ?: UIColor.linkColor};
  _layoutManager._apxLinkAttributes = _linkTextAttributes ?: @{};
  _newLayout._apxLinkAttributes = _layoutManager._apxLinkAttributes;
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  [self _apxTintLinks];
  [_content setNeedsDisplay];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  [_content setNeedsDisplay];
  UITraitCollection *now = self.traitCollection;
  if (!_adjustsFontForContentSizeCategory || !apx_text_size_differs(previous, now)) return;
  UIFont *plain = _plain[NSFontAttributeName];
  if (plain) _plain[NSFontAttributeName] = apx_font_for_traits(plain, now);
  if (_typing[NSFontAttributeName]) {
    NSMutableDictionary *t = [_typing mutableCopy];
    t[NSFontAttributeName] = apx_font_for_traits(t[NSFontAttributeName], now);
    _typing = t;
  }
  NSAttributedString *text = apx_text_for_traits(_storage, now);
  if (text != _storage) [_storage setAttributedString:text];
  [_layoutManager _apxInvalidate];
}
- (void)setSecureTextEntry:(BOOL)secure {
  _secureTextEntry = secure;
  _layoutManager._apxSecure = secure;
}
- (void)setDataDetectorTypes:(UIDataDetectorTypes)types {
  if (types == _dataDetectorTypes) return;
  _dataDetectorTypes = types;
  // All of them is what apps say that do not ask for one of these.
  if (types != UIDataDetectorTypeAll && types & (UIDataDetectorTypeLookupSuggestion | UIDataDetectorTypeMoney | UIDataDetectorTypePhysicalValue))
    apx_gap("UITextView.dataDetectorTypes: no names of works and people, sums of money and physical values are found");
  [self _apxLinksChanged];
}
- (void)_apxLinksChanged {
  if (_dataDetectorTypes || _links.count) [_layoutManager _apxInvalidate];
  _links = nil;
}
// A text that is not edited shows what the detectors find in it like links of its own. UNDOCUMENTED: that attributedText is not told.
// UNDOCUMENTED: what the delegate gets for a find that has no address of its own. An address is a map link, as documented for Maps; a date, a flight and
// a parcel have a scheme of the kit's own, which nothing opens.
static NSURL *url_for(NSTextCheckingResult *found, NSString *text) {
  NSURL *(^own)(NSString *, NSString *) = ^(NSString *kind, NSString *value) {
    return [NSURL URLWithString:[NSString stringWithFormat:@"apx-detected://%@/%@", kind, [value stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet]]];
  };
  switch (found.resultType) {
    case NSTextCheckingTypePhoneNumber: {
      NSMutableString *digits = [NSMutableString stringWithString:@"tel:"];
      for (NSUInteger i = 0; i < found.phoneNumber.length; i++) {
        unichar c = [found.phoneNumber characterAtIndex:i];
        if ((c >= '0' && c <= '9') || (c == '+' && digits.length == 4)) [digits appendFormat:@"%C", c];
      }
      return [NSURL URLWithString:digits];
    }
    case NSTextCheckingTypeAddress: {
      NSURLComponents *c = [NSURLComponents componentsWithString:@"https://maps.apple.com/"];
      c.queryItems = @[ [NSURLQueryItem queryItemWithName:@"address" value:[text stringByReplacingOccurrencesOfString:@"\n" withString:@", "]] ];
      return c.URL;
    }
    case NSTextCheckingTypeDate: return own(@"date", text);
    case NSTextCheckingTypeTransitInformation: return own(@"flight", text);
    default: return found.URL;
  }
}
- (NSArray<NSTextCheckingResult *> *)_apxFoundLinks {
  if (_links || _editable || !_dataDetectorTypes) return _editable ? nil : _links;
  UIDataDetectorTypes t = _dataDetectorTypes;
  NSTextCheckingTypes types = (t & UIDataDetectorTypePhoneNumber ? NSTextCheckingTypePhoneNumber : 0) | (t & UIDataDetectorTypeLink ? NSTextCheckingTypeLink : 0) |
                              (t & UIDataDetectorTypeAddress ? NSTextCheckingTypeAddress : 0) | (t & UIDataDetectorTypeCalendarEvent ? NSTextCheckingTypeDate : 0) |
                              (t & UIDataDetectorTypeFlightNumber ? NSTextCheckingTypeTransitInformation : 0);
  NSMutableArray *all = [NSMutableArray array];
  NSString *text = _storage.string;
  NSMutableIndexSet *taken = [NSMutableIndexSet indexSet];
  [_storage enumerateAttribute:NSLinkAttributeName inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(id link, NSRange at, BOOL *end) { if (link) [taken addIndexesInRange:at]; }];
  void (^add)(NSRange, NSURL *) = ^(NSRange range, NSURL *url) {
    if (!url || [taken intersectsIndexesInRange:range]) return;  // the text has a link there itself
    [taken addIndexesInRange:range];
    [all addObject:[NSTextCheckingResult linkCheckingResultWithRange:range URL:url]];
  };
  // Before the telephone numbers, which some of a parcel's look like.
  if (t & UIDataDetectorTypeShipmentTrackingNumber)
    for (NSValue *v in [NSDataDetector _apxParcelsIn:text]) {
      NSString *number = [[text substringWithRange:v.rangeValue] stringByReplacingOccurrencesOfString:@" " withString:@""];
      add(v.rangeValue, [NSURL URLWithString:[@"apx-detected://parcel/" stringByAppendingString:number]]);
    }
  [[NSDataDetector dataDetectorWithTypes:types error:NULL] enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length)
                                                                         usingBlock:^(NSTextCheckingResult *found, NSMatchingFlags flags, BOOL *stop) {
    if (found) add(found.range, url_for(found, [text substringWithRange:found.range]));
  }];
  return _links = all;
}
- (NSAttributedString *)_apxLinked {
  if (!self._apxFoundLinks.count) return _storage;
  NSMutableAttributedString *s = [_storage mutableCopy];
  for (NSTextCheckingResult *found in _links) [s addAttribute:NSLinkAttributeName value:found.URL range:found.range];
  return s;
}

// ---- Size ----

- (void)_apxLayoutInvalidated {
  _sizeKnown = NO;
  [_content setNeedsDisplay];
  [self setNeedsLayout];
  if (!self.scrollEnabled) [self invalidateIntrinsicContentSize];
}
- (void)_apxTextChanged {
  UIFont *font = _storage.length ? [self _apxAttributesAt:_storage.length - 1][NSFontAttributeName]
                                 : [self _apxFilled:_plain][NSFontAttributeName];
  _layoutManager._apxEmptyFont = font;
  _newLayout._apxEmptyFont = font;
  _placeholderLabel.hidden = _storage.length > 0;
  [self _apxShowMark];
  [self _apxLayoutInvalidated];
  [self _apxFindAgain];
}
- (void)_apxStorageEdited:(NSTextStorageEditActions)mask range:(NSRange)range changeInLength:(NSInteger)delta {
  _links = nil;
  if (_replacing) return;
  if (mask & NSTextStorageEditedCharacters) {  // by the app: the selection stays on its text
    NSUInteger end = NSMaxRange(range), before = (NSUInteger)((NSInteger)end - delta);
    if (_sel.location >= before) _sel.location = (NSUInteger)((NSInteger)_sel.location + delta);
    else if (_sel.location > range.location) _sel = NSMakeRange(end, 0);
    _sel = [self _apxClamp:_sel];
    if (_marked.length) {
      [self _apxMoveMark:NSMakeRange(range.location, before - range.location) length:range.length];
      [self _apxShowMark];
    }
    [self _apxForgetEdits];
    [self _apxFindAgain];
  }
  _layoutManager._apxEmptyFont = [self _apxTypingFor:NSMakeRange(_storage.length, 0)][NSFontAttributeName];
}
- (double)_apxTextWidth {
  UIEdgeInsets i = _textContainerInset, a = self.adjustedContentInset;
  return MAX(0, self.bounds.size.width - i.left - i.right - a.left - a.right);
}
- (void)_apxMeasure {
  if (_sizeKnown) return;
  CGSize b = self.bounds.size, s = _container.size;
  UIEdgeInsets i = _textContainerInset;
  if (_container.widthTracksTextView) s.width = [self _apxTextWidth];
  if (_container.heightTracksTextView) s.height = MAX(0, b.height - i.top - i.bottom);
  if (_container.widthTracksTextView && s.width <= 0) return;  // no place yet
  _container.size = s;
  _sizeKnown = YES;
  CGSize text = [_layoutManager _apxLayoutFor:_container].usedSize;
  BOOL own = _newLayout._apxLaysDifferently;
  if (own) text.height = [self _apxFragmentsHeight];
  if (own != _ownFragments || (own && text.height != _ownHeight)) {
    _ownFragments = own, _ownHeight = text.height;
    if (!self.scrollEnabled) [self invalidateIntrinsicContentSize];
  }
  double width = _container.widthTracksTextView ? s.width : text.width + 2 * _container.lineFragmentPadding;
  self.contentSize = CGSizeMake(width + i.left + i.right, apx_ceil(text.height + i.top + i.bottom));
}
- (BOOL)_apxSizesOwnContent {
  return YES;
}
- (CGSize)contentSize {
  [self _apxMeasure];
  return [super contentSize];
}
- (void)setTextContainerInset:(UIEdgeInsets)inset {
  _textContainerInset = inset;
  [self _apxLayoutInvalidated];
}
- (void)adjustedContentInsetDidChange {
  [super adjustedContentInsetDidChange];
  if (_container.widthTracksTextView && _container.size.width != [self _apxTextWidth]) [self _apxLayoutInvalidated];
}
- (void)setScrollEnabled:(BOOL)on {
  if (on == self.scrollEnabled) return;
  [super setScrollEnabled:on];
  [self invalidateIntrinsicContentSize];
}
- (CGSize)_apxSizeForWidth:(CGFloat)width {
  UIEdgeInsets i = _textContainerInset;
  if (width >= 1e7) width = 0;
  CGSize s = [_layoutManager _apxSizeOf:_container forWidth:width > 0 ? MAX(1, width - i.left - i.right) : 0];
  // Fragments of the app's are known only in the width that the container has now, which is as good as any that no line fills.
  double now = _container.size.width;
  if (_newLayout._apxLaysDifferently && now > 0 && (width > 0 ? fabs(width - i.left - i.right - now) < 0.01 : s.width <= now + 0.01)) s.height = [self _apxFragmentsHeight];
  return CGSizeMake(apx_ceil(s.width + i.left + i.right), apx_ceil(s.height + i.top + i.bottom));
}
- (CGFloat)_apxFragmentsHeight { return CGRectGetMaxY(_newLayout.usageBoundsForTextContainer); }
- (CGSize)sizeThatFits:(CGSize)size { return [self _apxSizeForWidth:size.width]; }
- (BOOL)_apxSizeDependsOnWidth { return !self.scrollEnabled; }
- (CGSize)intrinsicContentSize {
  return self.scrollEnabled ? CGSizeMake(UIViewNoIntrinsicMetric, UIViewNoIntrinsicMetric) : [self _apxSizeForWidth:0];
}
- (CGFloat)_apxFirstBaseline {
  return _textContainerInset.top + [_layoutManager _apxLayoutFor:_container].firstBaseline;
}
- (CGFloat)_apxLastBaseline {
  ApxTextLayout *l = [_layoutManager _apxLayoutFor:_container];
  return _textContainerInset.bottom + l.usedSize.height - l.lastBaseline;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  if (_container.widthTracksTextView && _container.size.width != [self _apxTextWidth]) _sizeKnown = NO;
  if (_container.heightTracksTextView &&
      _container.size.height != b.size.height - _textContainerInset.top - _textContainerInset.bottom)
    _sizeKnown = NO;
  [self _apxMeasure];
  if (_editing && !CGSizeEqualToSize(b.size, _shownSize)) [self _apxReveal:_sel];
  _shownSize = b.size;
  [self _apxPlaceContent];
  [_newLayout.textViewportLayoutController layoutViewport];
  if (!_placeholderLabel) return;
  double beside = _container.lineFragmentPadding, w = MAX(0, [self _apxTextWidth] - 2 * beside);
  if (_placeholderLabel.superview != self) [self addSubview:_placeholderLabel];
  _placeholderLabel.frame = CGRectMake(_textContainerInset.left + beside, _textContainerInset.top, w,
                                       [_placeholderLabel sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)].height);
  _placeholderLabel.hidden = _storage.length > 0;
}
- (void)_apxPlaceContent {
  // Drawn half a screen further than what shows, so that not every step of scrolling draws again.
  CGRect b = self.bounds, all = CGRectUnion(b, (CGRect){CGPointZero, [super contentSize]}), now = _content.frame;
  if (CGRectContainsRect(now, b) && !CGRectIsEmpty(b) && now.size.height <= b.size.height * 2 + 2 &&
      now.size.width <= MAX(b.size.width, all.size.width) && CGRectGetMaxY(now) <= CGRectGetMaxY(all) + 1)
    return;
  CGRect r = CGRectIntersection(CGRectInset(b, 0, -b.size.height / 2), all);
  if (CGRectIsNull(r)) r = b;
  double top = apx_pixel(r.origin.y), left = apx_pixel(r.origin.x);
  _content.frame = CGRectMake(left, top, apx_ceil(CGRectGetMaxX(r) - left), apx_ceil(CGRectGetMaxY(r) - top));
  [_content setNeedsDisplay];
}

// ---- Drawing ----

- (ApxTextLayout *)_apxLaidOut {
  [self _apxMeasure];
  return [_layoutManager _apxLayoutFor:_container];
}
// Where the app lays out through TextKit 2 (fragments of its own, paragraphs that it hides) places are asked of the fragments, which are what is drawn; else of the
// layout of TextKit 1, which is the same and does not have to be made again from the edit on.
static CGPoint corner_of(NSTextLayoutFragment *f, NSTextContainer *c) {
  CGPoint o = f.layoutFragmentFrame.origin;
  return CGPointMake(o.x + f.leadingPadding - c.lineFragmentPadding, o.y + f.topMargin);
}
- (NSTextLayoutFragment *)_apxFragmentFor:(NSUInteger)index at:(NSInteger *)at {  // nil: TextKit 1 is to be asked
  [self _apxMeasure];
  id<NSTextLocation> l = _newLayout._apxLaysDifferently ? [_newLayout _apxFrom:nil by:(NSInteger)index] : nil;
  NSTextLayoutFragment *f = l ? [_newLayout _apxFragmentNear:l] : nil;
  if (f) *at = [f _apxIndexOf:l];
  return f;
}
- (CGRect)_apxCaretAt:(NSUInteger)index {
  NSInteger at;
  NSTextLayoutFragment *f = [self _apxFragmentFor:index at:&at];
  if (!f) return [[self _apxLaidOut] caretRectForIndex:index];
  CGPoint o = corner_of(f, _container);
  return CGRectOffset([f._apxLayout caretRectForIndex:(NSUInteger)at], o.x, o.y);
}
- (NSArray<NSValue *> *)_apxRectsOf:(NSRange)range {
  NSInteger at;
  NSTextLayoutFragment *first = range.length ? [self _apxFragmentFor:range.location at:&at] : nil;
  id<NSTextLocation> from = first ? [_newLayout _apxFrom:nil by:(NSInteger)range.location] : nil, to = first ? [_newLayout _apxFrom:nil by:(NSInteger)NSMaxRange(range)] : nil;
  if (!to) return [[self _apxLaidOut] rectsForRange:range];
  NSMutableArray *all = [NSMutableArray array];
  [_newLayout enumerateTextLayoutFragmentsFromLocation:first.rangeInElement.location options:0 usingBlock:^BOOL(NSTextLayoutFragment *f) {
    if (!apx_text_before(f.rangeInElement.location, to)) return NO;
    NSInteger a = apx_text_before(f.rangeInElement.location, from) ? [f _apxIndexOf:from] : (NSInteger)f._apxMarker, b = [f _apxIndexOf:to];
    CGPoint o = corner_of(f, self->_container);
    if (a < b)
      for (NSValue *v in [f._apxLayout rectsForRange:NSMakeRange((NSUInteger)a, (NSUInteger)(b - a))]) [all addObject:[NSValue valueWithCGRect:CGRectOffset(v.CGRectValue, o.x, o.y)]];
    return YES;
  }];
  return all;
}
- (NSUInteger)_apxNearest:(CGPoint)p {
  [self _apxMeasure];
  NSTextLayoutFragment *f = _newLayout._apxLaysDifferently ? [_newLayout _apxFragmentNearY:p.y] : nil;
  if (!f) return [[self _apxLaidOut] closestIndexToPoint:p];
  CGPoint o = corner_of(f, _container);
  NSUInteger at = [f._apxLayout closestIndexToPoint:CGPointMake(p.x - o.x, p.y - o.y)];
  return (NSUInteger)MAX(0, [_newLayout _apxOffset:[f _apxPlaceOf:(NSInteger)at]]);
}
- (NSUInteger)_apxCharacterOn:(CGPoint)p {
  [self _apxMeasure];
  if (!_newLayout._apxLaysDifferently) return [[self _apxLaidOut] characterIndexAtPoint:p];
  NSTextLayoutFragment *f = [_newLayout textLayoutFragmentForPosition:CGPointMake(0, p.y)];
  if (!f) return NSNotFound;
  CGPoint o = corner_of(f, _container);
  NSUInteger at = [f._apxLayout characterIndexAtPoint:CGPointMake(p.x - o.x, p.y - o.y)];
  return at == NSNotFound || at < f._apxMarker ? NSNotFound : (NSUInteger)MAX(0, [_newLayout _apxOffset:[f _apxPlaceOf:(NSInteger)at]]);
}
- (CGPoint)_apxTextOrigin {
  return CGPointMake(_textContainerInset.left + _container.lineFragmentPadding, _textContainerInset.top);
}
- (void)_apxDrawText:(UIView *)content {
  [self _apxMeasure];
  CGPoint o = content.frame.origin;
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c);
  CGContextTranslateCTM(c, -o.x, -o.y);
  BOOL active = self.isFirstResponder && _selectable;
  if (active && _sel.length) {
    [[self.tintColor colorWithAlphaComponent:0.2] setFill];
    for (UITextSelectionRect *s in [self selectionRectsForRange:self.selectedTextRange])
      UIRectFillUsingBlendMode(s.rect, kCGBlendModeNormal);
  }
  for (NSValue *v in _found) {  // UNDOCUMENTED: the colours
    BOOL now = _found[v].integerValue == UITextSearchFoundTextStyleHighlighted;
    [[UIColor.systemYellowColor colorWithAlphaComponent:now ? 0.9 : 0.35] setFill];
    for (UITextSelectionRect *s in [self selectionRectsForRange:[ApxTextRange range:[self _apxClamp:v.rangeValue]]])
      if (CGRectIntersectsRect(s.rect, content.frame)) UIRectFillUsingBlendMode(s.rect, kCGBlendModeNormal);
  }
  CGPoint at = CGPointMake(_textContainerInset.left, _textContainerInset.top);
  CGRect seen = CGRectOffset(content.frame, -at.x, -at.y);
  NSRange glyphs = [_layoutManager glyphRangeForBoundingRect:seen inTextContainer:_container];
  if (_newLayout._apxDrawsDifferently) {
    [_newLayout ensureLayoutForBounds:seen];
    NSTextLayoutFragment *first = [_newLayout textLayoutFragmentForPosition:CGPointMake(0, MAX(0, seen.origin.y))];
    if (first)
      [_newLayout enumerateTextLayoutFragmentsFromLocation:first.rangeInElement.location options:0 usingBlock:^BOOL(NSTextLayoutFragment *f) {
        CGRect r = f.layoutFragmentFrame;
        if (r.origin.y >= CGRectGetMaxY(seen)) return NO;
        [f drawAtPoint:CGPointMake(at.x + r.origin.x, at.y + r.origin.y) inContext:c];
        return YES;
      }];
  } else if (glyphs.length) {
    [_layoutManager drawBackgroundForGlyphRange:glyphs atPoint:at];
    [_layoutManager drawGlyphsForGlyphRange:glyphs atPoint:at];
  }
  if (active && _editing && !_sel.length) {
    [_traits.insertionPointColor ?: self.tintColor setFill];
    UIRectFill([self caretRectForPosition:[self _apxAt:_sel.location]]);
  }
  CGContextRestoreGState(c);
}

// ---- Editing ----

- (NSRange)selectedRange { return _sel; }
- (void)setSelectedRange:(NSRange)range { [self _apxSelect:[self _apxClamp:range]]; }
- (void)_apxTellSelection {
  id<UITextViewDelegate> d = [self _apxDelegate];
  if ([d respondsToSelector:@selector(textViewDidChangeSelection:)]) [d textViewDidChangeSelection:self];
}
- (void)_apxSelect:(NSRange)range {
  if (NSEqualRanges(range, _sel)) return;
  [_inputDelegate selectionWillChange:self];
  _sel = range;
  if (range.location < _marked.location || NSMaxRange(range) > NSMaxRange(_marked)) [self unmarkText];
  _typing = nil;
  _run = nil;
  [_content setNeedsDisplay];
  if (range.length) (void)self.textDragInteraction;  // there is something to drag now
  [_inputDelegate selectionDidChange:self];
  [self _apxTellSelection];
}
- (void)_apxRestyle:(NSRange)range as:(NSAttributedString *)new {
  [self _apxReplace:range with:new];
  [self _apxSelect:range];
}
- (BOOL)_apxMayReplace:(NSRange)range with:(NSString *)text {
  id<UITextViewDelegate> d = [self _apxDelegate];
  return ![d respondsToSelector:@selector(textView:shouldChangeTextInRange:replacementText:)] ||
         [d textView:self shouldChangeTextInRange:range replacementText:text];
}
- (BOOL)_apxMayEdit { return _editable; }
- (BOOL)_apxMayFind:(SEL)action {
  if (action == @selector(findAndReplace:)) return _findInteraction && _editable;
  return _findInteraction && (action == @selector(find:) || _findInteraction.activeFindSession);
}
- (BOOL)_apxMaySelect { return _selectable; }
- (NSString *)_apxPasted:(NSString *)text { return text; }
- (void)_apxShowMark {
  _layoutManager._apxMarkedStyle = _marked.length ? _markedStyle ?: apx_marked_style() : nil;
  _layoutManager._apxMarked = _marked;
}
- (NSWritingDirection)_apxDirectionAt:(NSUInteger)index {
  NSUInteger n = _storage.length;
  NSParagraphStyle *p = index < n ? [_storage attribute:NSParagraphStyleAttributeName atIndex:index effectiveRange:NULL] : self.typingAttributes[NSParagraphStyleAttributeName];
  return p ? p.baseWritingDirection : NSWritingDirectionNatural;
}
static NSParagraphStyle *directed(NSParagraphStyle *style, NSWritingDirection direction) {
  NSMutableParagraphStyle *p = style ? [style mutableCopy] : [[NSMutableParagraphStyle alloc] init];
  p.baseWritingDirection = direction;
  return p;
}
- (void)_apxSetDirection:(NSWritingDirection)direction range:(NSRange)range {
  NSRange all = [_storage.string paragraphRangeForRange:range];
  if (all.length) {
    [_storage beginEditing];
    [_storage.copy enumerateAttribute:NSParagraphStyleAttributeName inRange:all options:0 usingBlock:^(NSParagraphStyle *p, NSRange at, BOOL *stop) {
      [self->_storage addAttribute:NSParagraphStyleAttributeName value:directed(p, direction) range:at];
    }];
    [_storage endEditing];
  }
  if (_storage.length && NSMaxRange(_sel) < all.location) return;
  if (_storage.length && _sel.location > NSMaxRange(all)) return;
  NSMutableDictionary *next = [self.typingAttributes mutableCopy];  // of what is typed there
  next[NSParagraphStyleAttributeName] = directed(next[NSParagraphStyleAttributeName], direction);
  self.typingAttributes = next;
}
@synthesize supportsAdaptiveImageGlyph = _supportsGlyphs;
- (void)insertAdaptiveImageGlyph:(NSAdaptiveImageGlyph *)glyph replacementRange:(UITextRange *)range {
  NSRange r = [self _apxClamp:range_of(range)];
  if (!glyph || !_supportsGlyphs || ![self _apxMayReplace:r with:@"\uFFFC"]) return;
  [self _apxReplace:r with:[NSAttributedString attributedStringWithAdaptiveImageGlyph:glyph attributes:[self _apxTypingFor:r]]];
}
- (void)_apxReplace:(NSRange)range with:(id)text {
  range = [self _apxClamp:range];
  NSAttributedString *new = text;
  if (![text isKindOfClass:[NSAttributedString class]])
    new = [[NSAttributedString alloc] initWithString:text attributes:[self _apxTypingFor:range]];
  [self _apxRecord:range length:new.length];
  [self _apxSwap:range with:new];
}
- (void)_apxSwap:(NSRange)range with:(NSAttributedString *)new {
  [_inputDelegate textWillChange:self];
  if (range.length && range.length == _storage.length && !new.length) _plain = [[self _apxAttributesAt:0] mutableCopy];
  NSUInteger before = _sel.location;
  _replacing = YES;
  [_storage replaceCharactersInRange:range withAttributedString:new];
  _replacing = NO;
  if (_sel.length || range.location != before || new.length != 1) _typing = nil;
  [self _apxPlaced:range length:new.length];
  [self _apxTextChanged];
  [_inputDelegate textDidChange:self];
  [self _apxTellSelection];
  id<UITextViewDelegate> d = [self _apxDelegate];
  if ([d respondsToSelector:@selector(textViewDidChange:)]) [d textViewDidChange:self];
  [NSNotificationCenter.defaultCenter postNotificationName:UITextViewTextDidChangeNotification object:self];
  if (self.isFirstResponder) [self _apxReveal:_sel];
}
- (void)_apxKey:(NSString *)key {
  if (!_editable || [self _apxKeyEndsMark:key]) return;
  if (_enablesReturnKeyAutomatically && !_storage.length && [key isEqualToString:@"\n"]) return;
  if ([key isEqualToString:@"\b"]) {
    NSRange r = [self _apxRangeToDelete];
    if (r.length && [self _apxMayReplace:r with:@""]) [self _apxReplace:r with:@""];
    return;
  }
  NSRange r = _sel;
  if (_clearsOnInsertion) r = NSMakeRange(0, _storage.length);
  if (![self _apxMayReplace:r with:key]) return;
  _clearsOnInsertion = NO;
  [self _apxReplace:r with:key];
}

// ---- Undo ----

- (NSUndoManager *)undoManager {
  if (!_undo) _undo = [[NSUndoManager alloc] init];
  return _undo;
}
- (void)_apxForgetEdits {
  _run = nil;
  [_undo removeAllActionsWithTarget:self];
}
// `length` new characters are about to stand where `range` is.
- (void)_apxRecord:(NSRange)range length:(NSUInteger)length {
  NSUndoManager *undo = self.undoManager;
  if (_run && !undo.undoing && !undo.redoing) {
    NSUInteger end = _run->_location + _run->_length;
    if (_marked.length && range.location >= _run->_location && NSMaxRange(range) == end) {  // all of a composition is one step
      _run->_length = _run->_length - range.length + length;
      return;
    }
    if (!range.length && range.location == end) {
      _run->_length += length;
      return;
    }
    if (!length && NSMaxRange(range) == end && range.length <= _run->_length) {
      _run->_length -= range.length;
      return;
    }
    if (!length && !_run->_length && NSMaxRange(range) == end) {
      NSMutableAttributedString *more = [[_storage attributedSubstringFromRange:range] mutableCopy];
      [more appendAttributedString:_run->_old];
      _run->_old = more;
      _run->_location = range.location;
      return;
    }
  }
  ApxTyping *t = [[ApxTyping alloc] init];
  t->_location = range.location;
  t->_length = length;
  t->_old = [_storage attributedSubstringFromRange:range];
  [undo registerUndoWithTarget:self handler:^(UITextView *view) { [view _apxUndo:t]; }];
  if (!undo.undoing && !undo.redoing) {
    [undo setActionName:@"Typing"];
    _run = t;
  }
}
- (void)_apxUndo:(ApxTyping *)t {
  _run = nil;
  NSRange range = [self _apxClamp:NSMakeRange(t->_location, t->_length)];
  [self _apxRecord:range length:t->_old.length];
  [self _apxSwap:range with:t->_old];
}

// ---- Being edited ----

- (void)setEditable:(BOOL)editable {
  if (editable == _editable) return;
  _editable = editable;
  [self _apxLinksChanged];
  if (self.isFirstResponder) {
    if (editable) [self _apxBeganEditing];
    else [self _apxEndedEditing];
    apx_reload_input_views(self);
  }
}
- (void)setSelectable:(BOOL)selectable {
  _selectable = selectable;
  if (!selectable && self.isFirstResponder) [self _apxForceEnd];
}
- (BOOL)canBecomeFirstResponder { return _editable || _selectable; }
- (BOOL)becomeFirstResponder {
  if (self.isFirstResponder) return YES;
  if (![self canBecomeFirstResponder]) return NO;
  if (!self.window) return [super becomeFirstResponder];  // later
  id<UITextViewDelegate> d = [self _apxDelegate];
  if (_editable && [d respondsToSelector:@selector(textViewShouldBeginEditing:)] &&
      ![d textViewShouldBeginEditing:self])
    return NO;
  return [super becomeFirstResponder];
}
- (BOOL)resignFirstResponder {
  id<UITextViewDelegate> d = [self _apxDelegate];
  if (self.isFirstResponder && _editing && !_forced && [d respondsToSelector:@selector(textViewShouldEndEditing:)] &&
      ![d textViewShouldEndEditing:self])
    return NO;
  return [super resignFirstResponder];
}
- (void)_apxForceEnd {
  _forced = YES;
  [self resignFirstResponder];
  _forced = NO;
}
- (void)_apxBeganEditing {
  [_content setNeedsDisplay];
  if (_editing || !_editable) return;
  _editing = YES;
  id<UITextViewDelegate> d = [self _apxDelegate];
  if ([d respondsToSelector:@selector(textViewDidBeginEditing:)]) [d textViewDidBeginEditing:self];
  [NSNotificationCenter.defaultCenter postNotificationName:UITextViewTextDidBeginEditingNotification object:self];
  if (_editing) [self _apxReveal:_sel];
}
- (void)_apxEndedEditing {
  [_content setNeedsDisplay];
  _run = nil;
  [self unmarkText];
  if (!_editing) return;
  _editing = NO;
  id<UITextViewDelegate> d = [self _apxDelegate];
  if ([d respondsToSelector:@selector(textViewDidEndEditing:)]) [d textViewDidEndEditing:self];
  [NSNotificationCenter.defaultCenter postNotificationName:UITextViewTextDidEndEditingNotification object:self];
}
- (void)willMoveToWindow:(UIWindow *)window {
  [super willMoveToWindow:window];
  if (!window && self.isFirstResponder) [self _apxForceEnd];
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (self.window) [self _apxTintLinks];
  else [_findInteraction dismissFindNavigator];
}
- (void)reloadInputViews { apx_reload_input_views(self); }

- (void)scrollRangeToVisible:(NSRange)range { [self _apxReveal:range]; }
- (void)_apxReveal:(NSRange)range {
  if (!self.scrollEnabled || self.bounds.size.height <= 0) return;
  [self _apxMeasure];
  range = [self _apxClamp:range];
  CGRect r = [self caretRectForPosition:[self _apxAt:range.location]];
  if (range.length) r = CGRectUnion(r, [self caretRectForPosition:[self _apxAt:NSMaxRange(range)]]);
  CGFloat height = _newLayout._apxLaysDifferently ? [self _apxFragmentsHeight] : [self _apxLaidOut].usedSize.height;
  if (CGRectGetMaxY(r) >= _textContainerInset.top + height - 1) r.size.height += _textContainerInset.bottom;
  if (CGRectGetMinY(r) <= _textContainerInset.top + 1) r.size.height += r.origin.y, r.origin.y = 0;
  r.origin.x = self.bounds.origin.x;
  r.size.width = 1;
  [self scrollRectToVisible:r animated:NO];
}

// ---- Finding text ----

- (BOOL)isFindInteractionEnabled { return _findInteraction != nil; }
- (void)setFindInteractionEnabled:(BOOL)enabled {
  if (enabled == (_findInteraction != nil)) return;
  if (enabled) {
    [self addInteraction:_findInteraction = [[UIFindInteraction alloc] initWithSessionDelegate:self]];
  } else {
    [_findInteraction dismissFindNavigator];
    [self removeInteraction:_findInteraction];
    _findInteraction = nil;
  }
}
- (UIFindSession *)findInteraction:(UIFindInteraction *)interaction sessionForView:(UIView *)view {
  return [[UITextSearchingFindSession alloc] initWithSearchableObject:self];
}
- (NSArray<UIKeyCommand *> *)keyCommands {
  NSArray *own = [super keyCommands];
  if (!_findInteraction) return own;
  return [own ?: @[] arrayByAddingObjectsFromArray:apx_find_commands(YES)];
}
- (void)find:(id)sender { [_findInteraction presentFindNavigatorShowingReplace:NO]; }
- (void)findAndReplace:(id)sender { [_findInteraction presentFindNavigatorShowingReplace:YES]; }
- (void)useSelectionForFind:(id)sender {
  _findInteraction.searchText = [self _apxString].length >= NSMaxRange(_sel) ? [[self _apxString] substringWithRange:_sel] : nil;
}
- (void)findNext:(id)sender { [_findInteraction findNext]; }
- (void)findPrevious:(id)sender { [_findInteraction findPrevious]; }
// The text is another one: what was found in it no longer holds.
- (void)_apxFindAgain {
  if (_findAgain || !_findInteraction.activeFindSession) return;
  _findAgain = YES;
  dispatch_async(dispatch_get_main_queue(), ^{
    self->_findAgain = NO;
    UIFindSession *s = self->_findInteraction.activeFindSession;
    if ([s isKindOfClass:[UITextSearchingFindSession class]]) [(UITextSearchingFindSession *)s _apxAgain];
  });
}
static NSRange range_of(UITextRange *r) { return ((ApxTextRange *)r).range; }
- (NSComparisonResult)compareFoundRange:(UITextRange *)a toRange:(UITextRange *)b inDocument:(UITextSearchDocumentIdentifier)document {
  NSUInteger x = range_of(a).location, y = range_of(b).location;
  return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
}
- (NSArray<NSValue *> *)_apxAll:(NSString *)query options:(UITextSearchOptions *)options {
  NSString *text = _storage.string;
  NSMutableArray *all = [NSMutableArray array];
  NSCharacterSet *inside = NSCharacterSet.alphanumericCharacterSet;
  BOOL (^word)(NSUInteger) = ^(NSUInteger at) { return (BOOL)(at < text.length && [inside characterIsMember:[text characterAtIndex:at]]); };
  NSStringCompareOptions how = options.stringCompareOptions & ~(NSUInteger)(NSBackwardsSearch | NSAnchoredSearch);
  for (NSUInteger at = 0; query.length && at < text.length;) {
    NSRange r = [text rangeOfString:query options:how range:NSMakeRange(at, text.length - at)];
    if (r.location == NSNotFound || !r.length) break;
    at = NSMaxRange(r);
    if (options.wordMatchMethod != UITextSearchMatchMethodContains && r.location && word(r.location - 1) && word(r.location)) continue;
    if (options.wordMatchMethod == UITextSearchMatchMethodFullWord && word(at) && word(at - 1)) continue;
    [all addObject:[NSValue valueWithRange:r]];
  }
  return all;
}
- (void)performTextSearchWithQueryString:(NSString *)string usingOptions:(UITextSearchOptions *)options
                        resultAggregator:(id<UITextSearchAggregator>)aggregator {
  for (NSValue *v in [self _apxAll:string options:options])
    [aggregator foundRange:[ApxTextRange range:v.rangeValue] forSearchString:string inDocument:nil];
  [aggregator finishedSearching];
}
- (void)decorateFoundTextRange:(UITextRange *)range inDocument:(UITextSearchDocumentIdentifier)document
                    usingStyle:(UITextSearchFoundTextStyle)style {
  if (!_found) _found = [NSMutableDictionary dictionary];
  _found[[NSValue valueWithRange:range_of(range)]] = style == UITextSearchFoundTextStyleNormal ? nil : @(style);
  [_content setNeedsDisplay];
}
- (void)clearAllDecoratedFoundText {
  _found = nil;
  [_content setNeedsDisplay];
}
- (void)scrollRangeToVisible:(UITextRange *)range inDocument:(UITextSearchDocumentIdentifier)document {
  [self _apxReveal:range_of(range)];
}
- (BOOL)supportsTextReplacement { return _editable; }
- (void)replaceFoundTextInRange:(UITextRange *)range inDocument:(UITextSearchDocumentIdentifier)document withText:(NSString *)text {
  NSRange r = [self _apxClamp:range_of(range)];
  _run = nil;  // a step of its own to undo
  if ([self _apxMayReplace:r with:text]) [self _apxReplace:r with:text];
  _run = nil;
}
// UNDOCUMENTED: that it is one change, for the delegate and to undo.
- (void)replaceAllOccurrencesOfQueryString:(NSString *)query usingOptions:(UITextSearchOptions *)options withText:(NSString *)text {
  NSArray<NSValue *> *all = [self _apxAll:query options:options];
  if (!all.count) return;
  NSRange whole = NSUnionRange(all.firstObject.rangeValue, all.lastObject.rangeValue);
  NSMutableAttributedString *new = [[_storage attributedSubstringFromRange:whole] mutableCopy];
  for (NSValue *v in all.reverseObjectEnumerator)
    [new replaceCharactersInRange:NSMakeRange(v.rangeValue.location - whole.location, v.rangeValue.length) withString:text];
  _run = nil;
  if ([self _apxMayReplace:whole with:new.string]) [self _apxReplace:whole with:new];
  _run = nil;
}

// ---- Fingers ----

- (NSUInteger)_apxCharacterAt:(CGPoint)p {  // NSNotFound beside the text
  CGPoint o = [self _apxTextOrigin];
  return [self _apxCharacterOn:CGPointMake(p.x - o.x, p.y - o.y)];
}
- (id)_apxTarget:(CGPoint)p key:(NSAttributedStringKey)key range:(NSRange *)range {
  NSUInteger at = [self _apxCharacterAt:p];
  if (at == NSNotFound || at >= _storage.length) return nil;
  if (key == NSLinkAttributeName)
    for (NSTextCheckingResult *found in self._apxFoundLinks)
      if (NSLocationInRange(at, found.range)) {
        *range = found.range;
        return found.URL;
      }
  return [_storage attribute:key atIndex:at longestEffectiveRange:range inRange:NSMakeRange(0, _storage.length)];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (g != _tap && g != _press) return [super gestureRecognizerShouldBegin:g];
  if (!_selectable) return NO;
  if (g == _press || _editable || _sel.length || _tap->_count > 1) return YES;
  CGPoint p = [g locationInView:self];
  NSRange range;
  return [self _apxTarget:p key:NSLinkAttributeName range:&range] || [self _apxTarget:p key:NSAttachmentAttributeName range:&range] ||
         [self _apxTarget:p key:UITextItemTagAttributeName range:&range];
}
- (NSUInteger)_apxWordEdge:(CGPoint)p {  // where a tap puts the caret: at the nearer end of a word
  NSUInteger at = [self _apxIndexOf:[self closestPositionToPoint:p]];
  NSString *text = _storage.string;
  NSCharacterSet *inside = NSCharacterSet.alphanumericCharacterSet;
  NSUInteger a = at, b = at, n = text.length;
  while (a > 0 && [inside characterIsMember:[text characterAtIndex:a - 1]]) a--;
  while (b < n && [inside characterIsMember:[text characterAtIndex:b]]) b++;
  return at - a < b - at ? a : b;
}
- (UIMenu *)_apxEditMenu:(NSArray<UIMenuElement *> *)suggested {
  id<UITextViewDelegate> d = [self _apxDelegate];
  if (![d respondsToSelector:@selector(textView:editMenuForTextInRange:suggestedActions:)]) return nil;
  return [d textView:self editMenuForTextInRange:_sel suggestedActions:suggested];
}
- (void)_apxTapped:(ApxTextTap *)tap {
  CGPoint p = [tap locationInView:self];
  if (!_editable) {
    if (tap->_count > 1) {
      if ([self becomeFirstResponder]) {
        [self _apxSelectAt:p by:UITextGranularityWord];
        if (_sel.length) [self _apxShowMenu];
      }
    } else if (![self _apxOpenAt:p]) {
      [self _apxSelect:NSMakeRange(_sel.location, 0)];
    }
    return;
  }
  BOOL was = self.isFirstResponder;
  if (!was && ![self becomeFirstResponder]) return;
  if (!self.isFirstResponder) return;
  if (tap->_count == 2) [self _apxSelectAt:p by:UITextGranularityWord];
  else if (tap->_count == 3) [self _apxSelectAt:p by:UITextGranularityParagraph];
  NSRange caret = NSMakeRange([self _apxWordEdge:p], 0);
  if (tap->_count == 2 || tap->_count == 3 || (was && NSEqualRanges(caret, _sel))) return [self _apxShowMenu];
  [self _apxSelect:caret];
}
- (void)_apxSelectAt:(CGPoint)p by:(UITextGranularity)unit {
  UITextRange *r = [self.tokenizer rangeEnclosingPosition:[self closestPositionToPoint:p]
                                          withGranularity:unit
                                              inDirection:UITextStorageDirectionBackward];
  if (r) [self _apxSelect:((ApxTextRange *)r).range];
}
// What a tap or a long press at the point is about: a tag of the app's, a link or an attachment.
- (UITextItem *)_apxItemAt:(CGPoint)p {
  if (_editable) return nil;
  UITextItem *i = [UITextItem alloc];
  id v;
  if ([v = [self _apxTarget:p key:UITextItemTagAttributeName range:&i->_range] isKindOfClass:NSString.class]) {
    i->_contentType = UITextItemContentTypeTag, i->_tagIdentifier = v;
  } else if ((v = [self _apxTarget:p key:NSLinkAttributeName range:&i->_range])) {
    i->_contentType = UITextItemContentTypeLink, i->_link = [v isKindOfClass:NSURL.class] ? v : [NSURL URLWithString:[v description]];
    if (!i->_link) return nil;
  } else if ((v = [self _apxTarget:p key:NSAttachmentAttributeName range:&i->_range])) {
    i->_contentType = UITextItemContentTypeTextAttachment, i->_textAttachment = v;
  } else {
    return nil;
  }
  return i;
}
// UNDOCUMENTED: what the menu has when the app does not say. A tag has nothing of its own.
- (UIMenu *)_apxDefaultMenu:(UITextItem *)item {
  NSURL *link = item->_link;
  NSTextAttachment *a = item->_textAttachment;
  NSMutableArray *all = [NSMutableArray array];
  if (link) {
    [all addObject:[UIAction actionWithTitle:apx_kit_string(@"Open Link") image:[UIImage systemImageNamed:@"safari"] identifier:nil handler:^(UIAction *x) {
      [UIApplication.sharedApplication openURL:link options:@{} completionHandler:nil];
    }]];
    [all addObject:[UIAction actionWithTitle:apx_kit_string(@"Copy Link") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *x) {
      UIPasteboard.generalPasteboard.URL = link;
    }]];
  } else if (a.image) {
    [all addObject:[UIAction actionWithTitle:apx_kit_string(@"Copy Image") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *x) {
      UIPasteboard.generalPasteboard.image = a.image;
    }]];
  }
  return [UIMenu menuWithTitle:@"" children:all];
}
- (BOOL)_apxShowMenuOf:(UITextItem *)item {
  id<UITextViewDelegate> d = [self _apxDelegate];
  UIMenu *menu = [self _apxDefaultMenu:item];
  if ([d respondsToSelector:@selector(textView:menuConfigurationForTextItem:defaultMenu:)]) {
    UITextItemMenuConfiguration *c = [d textView:self menuConfigurationForTextItem:item defaultMenu:menu];
    if (!c) return YES;  // documented: nil shows no menu
    menu = c->_menu;
    if (c->_preview && c->_preview->_view) apx_gap("the menu of a text item shows no preview");
  } else if (item->_link && [d respondsToSelector:@selector(textView:shouldInteractWithURL:inRange:interaction:)]) {
    if (![d textView:self shouldInteractWithURL:item->_link inRange:item->_range interaction:UITextItemInteractionPresentActions]) return YES;
  } else if (item->_textAttachment && [d respondsToSelector:@selector(textView:shouldInteractWithTextAttachment:inRange:interaction:)]) {
    if (![d textView:self shouldInteractWithTextAttachment:item->_textAttachment inRange:item->_range interaction:UITextItemInteractionPresentActions]) return YES;
  }
  if (!menu.children.count) return NO;
  CGRect at = CGRectNull;
  for (UITextSelectionRect *r in [self selectionRectsForRange:[ApxTextRange range:item->_range]]) if (!CGRectIsEmpty(r.rect)) at = CGRectUnion(at, r.rect);
  apx_show_menu_beside(menu, self, CGRectIsNull(at) ? self.bounds : at, ^(BOOL shows, id<UIContextMenuInteractionAnimating> animator) {
    if (shows && [d respondsToSelector:@selector(textView:textItemMenuWillDisplayForTextItem:animator:)])
      [d textView:self textItemMenuWillDisplayForTextItem:item animator:animator];
    if (!shows && [d respondsToSelector:@selector(textView:textItemMenuWillEndForTextItem:animator:)])
      [d textView:self textItemMenuWillEndForTextItem:item animator:animator];
  });
  return YES;
}
- (void)_apxPressed:(UILongPressGestureRecognizer *)press {
  CGPoint p = [press locationInView:self];
  if (press.state == UIGestureRecognizerStateBegan) {
    UITextItem *item = [self _apxItemAt:p];
    _pressedItem = item && [self _apxShowMenuOf:item];
  }
  if (press.state == UIGestureRecognizerStateBegan) _pressedSelection = !_pressedItem && apx_text_drags_at((id)self, p);
  if (_pressedSelection) {  // it is dragged; let go where it was, it has a menu
    if (press.state == UIGestureRecognizerStateEnded && _sel.length && !self.textDragActive) [self _apxShowMenu];
    return;
  }
  if (_pressedItem) return;
  if (press.state == UIGestureRecognizerStateBegan && !self.isFirstResponder && ![self becomeFirstResponder]) return;
  if (!self.isFirstResponder) return;
  if (!_editable) {
    if (press.state == UIGestureRecognizerStateBegan) [self _apxSelectAt:p by:UITextGranularityWord];
  } else if (press.state == UIGestureRecognizerStateBegan || press.state == UIGestureRecognizerStateChanged) {
    [self _apxSelect:NSMakeRange([self _apxIndexOf:[self closestPositionToPoint:p]], 0)];
  }
  if (press.state == UIGestureRecognizerStateEnded) [self _apxShowMenu];
}
// A tap on a link or an attachment. NO when there is none.
- (BOOL)_apxOpenAt:(CGPoint)p {
  NSRange range;
  id<UITextViewDelegate> d = [self _apxDelegate];
  UITextItem *item = [self _apxItemAt:p];
  if (item && [d respondsToSelector:@selector(textView:primaryActionForTextItem:defaultAction:)]) {
    NSURL *to = item->_link;
    UIAction *standard = [UIAction actionWithTitle:to ? apx_kit_string(@"Open Link") : @"" image:nil identifier:nil handler:^(UIAction *a) {
      if (to) [UIApplication.sharedApplication openURL:to options:@{} completionHandler:nil];
    }];
    UIAction *action = [d textView:self primaryActionForTextItem:item defaultAction:standard];
    if (action) [action _apxPerformWithSender:self];
    else [self _apxShowMenuOf:item];  // documented: without an action the menu comes at once
    return YES;
  }
  if (item && item->_tagIdentifier) return [self _apxShowMenuOf:item];
  NSTextAttachment *attachment = [self _apxTarget:p key:NSAttachmentAttributeName range:&range];
  if (attachment) {
    if ([d respondsToSelector:@selector(textView:shouldInteractWithTextAttachment:inRange:interaction:)])
      [d textView:self shouldInteractWithTextAttachment:attachment inRange:range
                                            interaction:UITextItemInteractionInvokeDefaultAction];
    else if ([d respondsToSelector:@selector(textView:shouldInteractWithTextAttachment:inRange:)])
      [d textView:self shouldInteractWithTextAttachment:attachment inRange:range];
  }
  id link = [self _apxTarget:p key:NSLinkAttributeName range:&range];
  if (!link) return attachment != nil;
  NSURL *url = [link isKindOfClass:[NSURL class]] ? link : [NSURL URLWithString:[link description]];
  if (!url) return YES;
  if ([d respondsToSelector:@selector(textView:shouldInteractWithURL:inRange:interaction:)]) {
    if (![d textView:self shouldInteractWithURL:url inRange:range interaction:UITextItemInteractionInvokeDefaultAction])
      return YES;
  } else if ([d respondsToSelector:@selector(textView:shouldInteractWithURL:inRange:)]) {
    if (![d textView:self shouldInteractWithURL:url inRange:range]) return YES;
  }
  [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
  return YES;
}

// ---- Accessibility ----

- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityValue {
  NSString *own = [super accessibilityValue];
  return own || !_storage.length ? own : self.text;
}
// The links, for those who cannot see them.
- (NSArray *)accessibilityElements {
  NSArray *own = [super accessibilityElements];
  if (own || _editable || !_selectable) return own;
  NSMutableArray *links = [NSMutableArray array];
  [self._apxLinked enumerateAttribute:NSLinkAttributeName
                       inRange:NSMakeRange(0, _storage.length)
                       options:0
                    usingBlock:^(id link, NSRange range, BOOL *stop) {
                      NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
                      NSString *all = self->_storage.string;
                      for (; range.length && [space characterIsMember:[all characterAtIndex:range.location]];
                           range.length--)
                        range.location++;
                      if (!link || !range.length) return;
                      UIAccessibilityElement *e = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:self];
                      e.accessibilityLabel = [[all substringWithRange:range] stringByTrimmingCharactersInSet:space];
                      e.accessibilityTraits = UIAccessibilityTraitLink;
                      e.accessibilityFrameInContainerSpace = [self firstRectForRange:[ApxTextRange range:range]];
                      [links addObject:e];
                    }];
  return links.count ? links : nil;
}
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p; frame = %@; text = '%@'; contentOffset: %@; contentSize: %@>",
                                    [self class], self, NSStringFromCGRect(self.frame), self.text,
                                    NSStringFromCGPoint(self.contentOffset), NSStringFromCGSize([super contentSize])];
}

#include "TextInput.inc.h"
@end
