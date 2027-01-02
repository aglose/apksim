// TextKit 1 on the kit's own text layout (gfx/ApxTextLayout): a layout manager lays out its text storage into its
// containers, one ApxTextLayout each. Glyphs are characters.
#import "TextKit2_Private.h"
#import "UIKit/gfx/ApxTextShape.h"
#include "apx.h"
#include <objc/message.h>

NSNotificationName const NSTextStorageWillProcessEditingNotification = @"NSTextStorageWillProcessEditingNotification",
    NSTextStorageDidProcessEditingNotification = @"NSTextStorageDidProcessEditingNotification";

static const CGFloat UNLIMITED = 1e7;
static BOOL limited(CGFloat length) { return length > 0 && length < UNLIMITED; }

// ---- The text ----

@implementation NSMutableAttributedString (NSMutableAttributedStringKitAdditions)
- (void)fixAttributesInRange:(NSRange)range {}  // fonts are found for every character when the text is drawn
@end

@implementation NSTextStorage {
  NSMutableArray<NSLayoutManager *> *_managers;
  NSInteger _depth;
}
@synthesize editedMask = _editedMask, editedRange = _editedRange, changeInLength = _delta;

- (void)dealloc {
  for (NSLayoutManager *m in _managers) m.textStorage = nil;
}
- (NSArray<NSLayoutManager *> *)layoutManagers { return [_managers copy] ?: @[]; }
- (void)addLayoutManager:(NSLayoutManager *)manager {
  if (!manager || [_managers containsObject:manager]) return;
  if (!_managers) _managers = [NSMutableArray array];
  [manager.textStorage removeLayoutManager:manager];
  [_managers addObject:manager];
  manager.textStorage = self;
  [manager _apxInvalidate];
}
- (void)removeLayoutManager:(NSLayoutManager *)manager {
  if (![_managers containsObject:manager]) return;
  manager.textStorage = nil;
  [manager _apxInvalidate];
  [_managers removeObject:manager];
}

- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
  [super replaceCharactersInRange:range withString:string];
  [self edited:NSTextStorageEditedCharacters
               range:range
      changeInLength:(NSInteger)string.length - (NSInteger)range.length];
}
- (void)setAttributes:(NSDictionary<NSAttributedStringKey, id> *)attributes range:(NSRange)range {
  [super setAttributes:attributes range:range];
  [self edited:NSTextStorageEditedAttributes range:range changeInLength:0];
}
- (void)beginEditing {
  [super beginEditing];
  _depth++;
}
- (void)endEditing {
  [super endEditing];
  if (_depth == 1) [self _apxProcess];
  if (_depth > 0) _depth--;
}
// Still inside of the edit: what processEditing (an app's own, or the delegate) changes belongs to this one.
- (void)_apxProcess {
  if (!_editedMask) return;
  NSInteger depth = _depth;
  _depth = MAX(depth, 1);
  [self processEditing];
  _depth = depth;
}
- (void)edited:(NSTextStorageEditActions)mask range:(NSRange)range changeInLength:(NSInteger)delta {
  NSUInteger end = (NSUInteger)((NSInteger)NSMaxRange(range) + delta);
  if (!_editedMask) {
    _editedRange = NSMakeRange(range.location, end - range.location);
    _delta = delta;
  } else {
    // What was edited before moves with the text behind this change.
    NSUInteger start = MIN(range.location, _editedRange.location), old = NSMaxRange(_editedRange);
    if (old >= NSMaxRange(range)) end = MAX(end, (NSUInteger)((NSInteger)old + delta));
    _editedRange = NSMakeRange(start, end - start);
    _delta += delta;
  }
  _editedMask |= mask;
  if (!_depth) [self _apxProcess];
}
- (void)processEditing {
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  id<NSTextStorageDelegate> d = _delegate;
  [center postNotificationName:NSTextStorageWillProcessEditingNotification object:self];
  if ([d respondsToSelector:@selector(textStorage:willProcessEditing:range:changeInLength:)])
    [d textStorage:self willProcessEditing:_editedMask range:_editedRange changeInLength:_delta];
  [self fixAttributesInRange:_editedRange];
  [center postNotificationName:NSTextStorageDidProcessEditingNotification object:self];
  if ([d respondsToSelector:@selector(textStorage:didProcessEditing:range:changeInLength:)])
    [d textStorage:self didProcessEditing:_editedMask range:_editedRange changeInLength:_delta];
  NSTextStorageEditActions mask = _editedMask;
  NSRange range = _editedRange;
  NSInteger delta = _delta;
  _editedMask = 0;
  _editedRange = NSMakeRange(NSNotFound, 0);
  _delta = 0;
  for (NSLayoutManager *m in [_managers copy])
    [m processEditingForTextStorage:self edited:mask range:range changeInLength:delta invalidatedRange:range];
  [_textStorageObserver processEditingForTextStorage:self edited:mask range:range changeInLength:delta invalidatedRange:range];
}
- (BOOL)fixesAttributesLazily { return NO; }
- (void)invalidateAttributesInRange:(NSRange)range { [self fixAttributesInRange:range]; }
- (void)ensureAttributesAreFixedInRange:(NSRange)range {}
@end

// ---- The place ----

@implementation NSTextContainer
- (instancetype)init { return [self initWithSize:CGSizeZero]; }
- (instancetype)initWithSize:(CGSize)size {
  if ((self = [super init])) {
    _size = size;
    _lineFragmentPadding = 5;
    _exclusionPaths = @[];
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self initWithSize:CGSizeMake([c decodeDoubleForKey:@"NSWidth"], 0)])) {
    if ([c containsValueForKey:@"NSLineFragmentPadding"])
      _lineFragmentPadding = [c decodeDoubleForKey:@"NSLineFragmentPadding"];
    NSInteger flags = [c decodeIntegerForKey:@"NSTCFlags"];
    _widthTracksTextView = flags & 1;
    _heightTracksTextView = (flags & 2) != 0;
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeDouble:_size.width forKey:@"NSWidth"];
  [c encodeDouble:_lineFragmentPadding forKey:@"NSLineFragmentPadding"];
  [c encodeInteger:(_widthTracksTextView ? 1 : 0) | (_heightTracksTextView ? 2 : 0) forKey:@"NSTCFlags"];
}
- (void)replaceLayoutManager:(NSLayoutManager *)manager {
  NSLayoutManager *old = _layoutManager;
  if (manager == old) return;
  NSTextStorage *text = old.textStorage;
  for (NSTextContainer *c in [old.textContainers copy]) {
    [old removeTextContainerAtIndex:0];
    [manager addTextContainer:c];
  }
  if (!text) return;
  [text removeLayoutManager:old];
  [text addLayoutManager:manager];
}
- (void)_apxChanged {
  [_layoutManager textContainerChangedGeometry:self];
  [self._apxTextLayoutManager _apxContainerChanged];
}
- (NSLayoutManager *)_apxLayoutManager { return _layoutManager; }
- (NSLayoutManager *)layoutManager { return self._apxTextLayoutManager ? nil : _layoutManager; }
- (NSTextLayoutManager *)textLayoutManager { return self._apxTextLayoutManager; }
- (void)setSize:(CGSize)size {
  if (CGSizeEqualToSize(size, _size)) return;
  _size = size;
  [self _apxChanged];
}
- (void)setLineFragmentPadding:(CGFloat)padding {
  _lineFragmentPadding = padding;
  [self _apxChanged];
}
- (void)setMaximumNumberOfLines:(NSUInteger)lines {
  _maximumNumberOfLines = lines;
  [self _apxChanged];
}
- (void)setLineBreakMode:(NSLineBreakMode)mode {
  _lineBreakMode = mode;
  [self _apxChanged];
}
- (void)setExclusionPaths:(NSArray<UIBezierPath *> *)paths {
  _exclusionPaths = [paths copy] ?: @[];
  [self _apxChanged];
}
- (BOOL)isSimpleRectangularTextContainer { return !_exclusionPaths.count; }
- (void)setWidthTracksTextView:(BOOL)tracks {
  _widthTracksTextView = tracks;
  [self._apxOwner setNeedsLayout];
}
- (void)setHeightTracksTextView:(BOOL)tracks {
  _heightTracksTextView = tracks;
  [self._apxOwner setNeedsLayout];
}
@end

// ---- The layout ----

// One container's part of the text.
@interface ApxTextSlot : NSObject
@property(nonatomic, strong) NSTextContainer *container;
@property(nonatomic, strong) ApxTextLayout *layout;
@property(nonatomic) NSRange range;
@end
@implementation ApxTextSlot
@end

@implementation NSLayoutManager {
  NSMutableArray<NSTextContainer *> *_containers;
  NSArray<ApxTextSlot *> *_slots;  // nil = to be laid out
  BOOL _asking;  // the delegate, in the middle of laying out: there are no lines to tell it of
}
- (instancetype)init {
  if ((self = [super init])) {
    _containers = [NSMutableArray array];
    _usesFontLeading = YES;
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    for (NSTextContainer *t in [c decodeObjectForKey:@"NSTextContainers"]) [self addTextContainer:t];
    _delegate = [c decodeObjectForKey:@"NSDelegate"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_containers forKey:@"NSTextContainers"]; }
- (void)dealloc {
  for (NSTextContainer *c in _containers) c.layoutManager = nil;
}

- (NSArray<NSTextContainer *> *)textContainers { return [_containers copy]; }
- (void)addTextContainer:(NSTextContainer *)container {
  [self insertTextContainer:container atIndex:_containers.count];
}
- (void)insertTextContainer:(NSTextContainer *)container atIndex:(NSUInteger)index {
  if (!container) return;
  [_containers insertObject:container atIndex:index];
  container.layoutManager = self;
  [self _apxInvalidate];
}
- (void)removeTextContainerAtIndex:(NSUInteger)index {
  NSTextContainer *c = _containers[index];
  [_containers removeObjectAtIndex:index];
  c.layoutManager = nil;
  [self _apxInvalidate];
}
- (void)textContainerChangedGeometry:(NSTextContainer *)container { [self _apxInvalidate]; }

- (void)_apxInvalidate {
  _slots = nil;
  for (NSTextContainer *c in _containers) [c._apxOwner _apxLayoutInvalidated];
  id<NSLayoutManagerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(layoutManagerDidInvalidateLayout:)]) [d layoutManagerDidInvalidateLayout:self];
}
#define SET(type, setter, ivar) \
  -(void)setter : (type)value { \
    ivar = value;               \
    [self _apxInvalidate];      \
  }
SET(NSDictionary *, set_apxLinkAttributes, __apxLinkAttributes)
SET(BOOL, set_apxSecure, __apxSecure)
- (void)set_apxEmptyFont:(UIFont *)font {
  if (font == __apxEmptyFont || [font isEqual:__apxEmptyFont]) return;
  __apxEmptyFont = font;
  [self _apxInvalidate];
}
SET(CGFloat, setHyphenationFactor, _hyphenationFactor)
SET(BOOL, setUsesDefaultHyphenation, _usesDefaultHyphenation)
SET(BOOL, setShowsInvisibleCharacters, _showsInvisibleCharacters)
- (void)set_apxMarked:(NSRange)marked {
  if (NSEqualRanges(marked, __apxMarked)) return;
  __apxMarked = marked;
  [self _apxInvalidate];
}
- (void)set_apxMarkedStyle:(NSDictionary *)style {
  if (style == __apxMarkedStyle || [style isEqual:__apxMarkedStyle]) return;
  __apxMarkedStyle = [style copy];
  [self _apxInvalidate];
}
- (void)setDelegate:(id<NSLayoutManagerDelegate>)delegate {
  BOOL spaced = [self _apxSpaced];
  _delegate = delegate;
  if (spaced || [self _apxSpaced]) [self _apxInvalidate];
}
static SEL spacing(ApxTextSpace which) {
  return which == ApxTextSpaceLine              ? @selector(layoutManager:lineSpacingAfterGlyphAtIndex:withProposedLineFragmentRect:)
         : which == ApxTextSpaceBeforeParagraph ? @selector(layoutManager:paragraphSpacingBeforeGlyphAtIndex:withProposedLineFragmentRect:)
                                                : @selector(layoutManager:paragraphSpacingAfterGlyphAtIndex:withProposedLineFragmentRect:);
}
- (BOOL)_apxSpaced {
  for (int i = 0; i < 3; i++)
    if ([_delegate respondsToSelector:spacing(i)]) return YES;
  return NO;
}
// What the delegate says of a space between lines takes the place of the paragraph style's.
- (ApxTextSpacing)_apxSpacingFrom:(NSUInteger)start in:(NSTextContainer *)container {
  if (![self _apxSpaced]) return nil;
  __weak NSLayoutManager *weak = self;
  CGFloat beside = container.lineFragmentPadding;
  return ^CGFloat(ApxTextSpace which, NSUInteger glyph, CGRect line, CGFloat own) {
    NSLayoutManager *m = weak;
    id<NSLayoutManagerDelegate> d = m.delegate;
    if (![d respondsToSelector:spacing(which)] || m->_asking) return own;
    line.size.width += 2 * beside;
    m->_asking = YES;
    CGFloat space = ((CGFloat (*)(id, SEL, NSLayoutManager *, NSUInteger, CGRect))objc_msgSend)(d, spacing(which), m, start + glyph, line);
    m->_asking = NO;
    return isfinite(space) ? MIN(MAX(space, 0), 1e6) : own;
  };
}

- (NSAttributedString *)_apxShown {
  NSTextStorage *text = _textStorage;
  if (!text) return [[NSAttributedString alloc] init];
  id<ApxTextContainerOwner> owner = _containers.firstObject._apxOwner;
  NSTextLayoutManager *new = [owner _apxNewLayout:NO];
  NSTextContentManager *content = new.textContentManager;
  NSAttributedString *displayed = [content isKindOfClass:NSTextContentStorage.class] ? [(NSTextContentStorage *)content _apxDisplayed] : nil;
  __block NSMutableAttributedString *shown = [displayed mutableCopy];
  NSRange all = NSMakeRange(0, text.length), marked = NSIntersectionRange(all, __apxMarked);
  if (__apxLinkAttributes) {
    [text enumerateAttribute:NSLinkAttributeName inRange:all options:0 usingBlock:^(id link, NSRange range, BOOL *stop) {
      if (!link) return;
      if (!shown) shown = [text mutableCopy];
      [shown addAttributes:self->__apxLinkAttributes range:range];
    }];
    for (NSTextCheckingResult *found in [_containers.firstObject._apxOwner _apxFoundLinks]) {
      if (NSMaxRange(found.range) > all.length) break;
      if (!shown) shown = [text mutableCopy];
      [shown addAttributes:__apxLinkAttributes range:found.range];
    }
  }
  if (__apxMarkedStyle && marked.length) {
    if (!shown) shown = [text mutableCopy];
    [shown addAttributes:__apxMarkedStyle range:marked];
  }
  __block BOOL views = NO, attached = NO;
  [text enumerateAttribute:NSAttachmentAttributeName inRange:all options:0 usingBlock:^(NSTextAttachment *a, NSRange range, BOOL *stop) {
    if (!a) return;
    attached = YES;
    if (owner && !new && [NSTextAttachment _apxMayHaveViews:a]) views = *stop = YES;
  }];
  if (!attached) return shown ?: text;
  return apx_fit_attachments(shown ?: text, _containers.firstObject, views ? [owner _apxNewLayout:YES] : new, 0);
}
ApxTextSpans apx_container_spans(NSTextContainer *c, CGFloat room, CGFloat top) {
  if (!c.exclusionPaths.count) return nil;
  ApxTextShape *shape = [[ApxTextShape alloc] init];
  CGAffineTransform map = CGAffineTransformMakeTranslation(-c.lineFragmentPadding, 0);
  for (UIBezierPath *p in c.exclusionPaths)  // the padding is at both ends of every piece of a line
    [shape addPath:p.CGPath map:map evenOdd:p.usesEvenOddFillRule hole:YES margin:CGSizeMake(c.lineFragmentPadding, 0)];
  ApxTextSpans spans = [shape spansInWidth:room];
  if (!top) return spans;
  return ^NSUInteger(CGFloat y, CGFloat height, CGFloat (*into)[2], NSUInteger most) { return spans(top + y, height, into, most); };
}
- (ApxTextLayout *)_apxLay:(NSAttributedString *)text from:(NSUInteger)start in:(NSTextContainer *)c width:(CGFloat)width {
  double room = limited(width) ? MAX(1, width - 2 * c.lineFragmentPadding) : 0;
  ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:text size:CGSizeMake(room, c.size.height)];
  l.maximumNumberOfLines = (NSInteger)c.maximumNumberOfLines;
  l.truncation = c.lineBreakMode;
  l.limitsToHeight = limited(c.size.height);
  l.paragraphLineBreakModes = YES;
  l.lineAfterLastNewline = YES;
  l.plainLinks = __apxLinkAttributes != nil;
  l.defaultFont = __apxEmptyFont;
  l.secure = __apxSecure;
  l.listMarkers = c._apxOwner && !NSTextList.includesTextListMarkers;
  l.showsInvisibles = _showsInvisibleCharacters;
  l.hyphenationFactor = _usesDefaultHyphenation ? 1 : _hyphenationFactor;
  l.spacing = [self _apxSpacingFrom:start in:c];
  if (room) l.spans = apx_container_spans(c, room, 0);
  return l;
}
- (CGSize)_apxSizeOf:(NSTextContainer *)c forWidth:(CGFloat)width {
  CGSize s = CGSizeZero;
  if (limited(width) && width == c.size.width && c == _containers.firstObject) s = [self _apxLayoutFor:c].usedSize;
  else s = [self _apxLay:[self _apxShown] from:0 in:c width:width].usedSize;
  s.width += 2 * c.lineFragmentPadding;
  return s;
}
- (void)_apxLayOut {
  if (_slots || _asking) return;
  NSMutableArray *slots = [NSMutableArray array];
  NSAttributedString *text = [self _apxShown];
  NSUInteger start = 0, length = text.length;
  for (NSTextContainer *c in _containers) {
    ApxTextSlot *slot = [[ApxTextSlot alloc] init];
    NSUInteger taken = 0;
    if (start < length || !start) {
      NSAttributedString *part =
          start ? [text attributedSubstringFromRange:NSMakeRange(start, length - start)] : text;
      slot.layout = [self _apxLay:part from:start in:c width:c.size.width];
      BOOL whole = !limited(c.size.height) && !c.maximumNumberOfLines;
      taken = whole ? length - start : NSMaxRange(slot.layout.lines.lastObject.range);
    }
    slot.container = c;
    slot.range = NSMakeRange(start, taken);
    start += taken;
    [slots addObject:slot];
  }
  _slots = slots;
  id<NSLayoutManagerDelegate> d = _delegate;
  if (![d respondsToSelector:@selector(layoutManager:didCompleteLayoutForTextContainer:atEnd:)]) return;
  for (ApxTextSlot *slot in slots) {
    BOOL last = NSMaxRange(slot.range) >= length;
    [d layoutManager:self didCompleteLayoutForTextContainer:slot.container atEnd:last];
    if (last) break;
  }
}
- (ApxTextSlot *)_apxSlotOf:(NSTextContainer *)container {
  if (_asking) return nil;
  [self _apxLayOut];
  for (ApxTextSlot *s in _slots)
    if (s.container == container) return s;
  return nil;
}
- (ApxTextSlot *)_apxSlotAt:(NSUInteger)index {  // the one with the character, or the last that has any
  if (_asking) return nil;
  [self _apxLayOut];
  ApxTextSlot *found = nil;
  for (ApxTextSlot *s in _slots) {
    if (s.layout) found = s;
    if (index < NSMaxRange(s.range)) break;
  }
  return found;
}
- (ApxTextLayout *)_apxLayoutFor:(NSTextContainer *)container { return [self _apxSlotOf:container].layout; }

- (void)invalidateLayoutForCharacterRange:(NSRange)range actualCharacterRange:(NSRangePointer)actual {
  if (actual) *actual = range;
  [self _apxInvalidate];
}
- (void)invalidateGlyphsForCharacterRange:(NSRange)range
                           changeInLength:(NSInteger)delta
                     actualCharacterRange:(NSRangePointer)actual {
  if (actual) *actual = range;
  [self _apxInvalidate];
}
- (void)invalidateDisplayForCharacterRange:(NSRange)range {
  for (NSTextContainer *c in _containers) [c._apxOwner setNeedsLayout], [c._apxOwner _apxLayoutInvalidated];
}
- (void)invalidateDisplayForGlyphRange:(NSRange)range { [self invalidateDisplayForCharacterRange:range]; }
- (void)processEditingForTextStorage:(NSTextStorage *)storage
                              edited:(NSTextStorageEditActions)mask
                               range:(NSRange)range
                      changeInLength:(NSInteger)delta
                    invalidatedRange:(NSRange)invalidated {
  for (NSTextContainer *c in _containers) [c._apxOwner _apxStorageEdited:mask range:range changeInLength:delta];
  [self _apxInvalidate];
}
- (void)ensureGlyphsForCharacterRange:(NSRange)range {}
- (void)ensureGlyphsForGlyphRange:(NSRange)range {}
- (void)ensureLayoutForCharacterRange:(NSRange)range { [self _apxLayOut]; }
- (void)ensureLayoutForGlyphRange:(NSRange)range { [self _apxLayOut]; }
- (void)ensureLayoutForTextContainer:(NSTextContainer *)container { [self _apxLayOut]; }
- (void)ensureLayoutForBoundingRect:(CGRect)bounds inTextContainer:(NSTextContainer *)container { [self _apxLayOut]; }
- (BOOL)hasNonContiguousLayout { return NO; }

// ---- Glyphs and characters ----

- (NSUInteger)numberOfGlyphs { return _textStorage.length; }
- (BOOL)isValidGlyphIndex:(NSUInteger)index { return index < _textStorage.length; }
- (NSUInteger)characterIndexForGlyphAtIndex:(NSUInteger)index { return index; }
- (NSUInteger)glyphIndexForCharacterAtIndex:(NSUInteger)index { return index; }
- (NSRange)glyphRangeForCharacterRange:(NSRange)range actualCharacterRange:(NSRangePointer)actual {
  range = [self _apxClamp:range];
  if (actual) *actual = range;
  return range;
}
- (NSRange)characterRangeForGlyphRange:(NSRange)range actualGlyphRange:(NSRangePointer)actual {
  return [self glyphRangeForCharacterRange:range actualCharacterRange:actual];
}
- (NSRange)_apxClamp:(NSRange)range {
  NSUInteger n = _textStorage.length;
  if (range.location > n) range.location = n;
  range.length = MIN(range.length, n - range.location);
  return range;
}
- (NSUInteger)firstUnlaidCharacterIndex {
  [self _apxLayOut];
  return _slots.count && !_asking ? NSMaxRange(_slots.lastObject.range) : 0;
}
- (NSUInteger)firstUnlaidGlyphIndex { return [self firstUnlaidCharacterIndex]; }

// ---- Lines ----

static CGRect in_container(CGRect r, ApxTextSlot *slot) {
  return CGRectOffset(r, slot.container.lineFragmentPadding, 0);
}
static CGRect fragment(ApxTextLine *line, ApxTextSlot *slot, BOOL used) {
  CGRect r = used ? line.usedRect : line.rect;
  double width = r.size.width + 2 * slot.container.lineFragmentPadding;
  if (!used && limited(slot.container.size.width)) width = slot.container.size.width;
  return CGRectMake(r.origin.x, r.origin.y, width, r.size.height);
}
- (ApxTextLine *)_apxLineOf:(NSUInteger)index in:(ApxTextSlot *)slot {
  if (!slot.layout) return nil;
  NSUInteger i = [slot.layout lineIndexForCharacterIndex:index - MIN(index, slot.range.location)];
  return slot.layout.lines[i];
}
- (NSTextContainer *)textContainerForGlyphAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range {
  ApxTextSlot *slot = [self _apxSlotAt:index];
  if (!slot || index >= MAX(1, _textStorage.length) || !NSLocationInRange(index, slot.range)) return nil;
  if (range) *range = slot.range;
  return slot.container;
}
- (NSTextContainer *)textContainerForGlyphAtIndex:(NSUInteger)index
                                   effectiveRange:(NSRangePointer)range
                          withoutAdditionalLayout:(BOOL)flag {
  return [self textContainerForGlyphAtIndex:index effectiveRange:range];
}
- (CGRect)_apxFragment:(NSUInteger)index range:(NSRangePointer)range used:(BOOL)used {
  NSUInteger n = _textStorage.length;
  if (index >= n)
    [NSException raise:NSRangeException format:@"-[NSLayoutManager lineFragmentRectForGlyphAtIndex:effectiveRange:]: "
                                               @"Range or index out of bounds"];
  ApxTextSlot *slot = [self _apxSlotAt:index];
  ApxTextLine *line = NSLocationInRange(index, slot.range) ? [self _apxLineOf:index in:slot] : nil;
  if (range)
    *range =
        line ? NSMakeRange(line.range.location + slot.range.location, line.range.length) : NSMakeRange(NSNotFound, 0);
  return line ? fragment(line, slot, used) : CGRectZero;
}
- (CGRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range {
  return [self _apxFragment:index range:range used:NO];
}
- (CGRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)index
                           effectiveRange:(NSRangePointer)range
                  withoutAdditionalLayout:(BOOL)flag {
  return [self _apxFragment:index range:range used:NO];
}
- (CGRect)lineFragmentUsedRectForGlyphAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range {
  return [self _apxFragment:index range:range used:YES];
}
- (CGRect)lineFragmentUsedRectForGlyphAtIndex:(NSUInteger)index
                               effectiveRange:(NSRangePointer)range
                      withoutAdditionalLayout:(BOOL)flag {
  return [self _apxFragment:index range:range used:YES];
}
// The empty line after a last newline, or the one of an empty text.
- (ApxTextLine *)_apxExtraLine:(ApxTextSlot **)slot {
  *slot = [self _apxSlotAt:_textStorage.length];
  ApxTextLine *last = *slot ? (*slot).layout.lines.lastObject : nil;
  return last && !last.range.length ? last : nil;
}
- (CGRect)extraLineFragmentRect {
  ApxTextSlot *slot;
  ApxTextLine *line = [self _apxExtraLine:&slot];
  return line ? fragment(line, slot, NO) : CGRectZero;
}
- (CGRect)extraLineFragmentUsedRect {
  ApxTextSlot *slot;
  ApxTextLine *line = [self _apxExtraLine:&slot];
  return line ? fragment(line, slot, YES) : CGRectZero;
}
- (NSTextContainer *)extraLineFragmentTextContainer {
  ApxTextSlot *slot;
  return [self _apxExtraLine:&slot] ? slot.container : nil;
}
- (CGPoint)locationForGlyphAtIndex:(NSUInteger)index {
  ApxTextSlot *slot = [self _apxSlotAt:index];
  ApxTextLine *line = [self _apxLineOf:index in:slot];
  if (!line) return CGPointZero;
  CGRect caret = in_container([slot.layout caretRectForIndex:index - slot.range.location], slot);
  return CGPointMake(caret.origin.x - fragment(line, slot, NO).origin.x, line.baseline - line.rect.origin.y);
}
- (NSRange)truncatedGlyphRangeInLineFragmentForGlyphAtIndex:(NSUInteger)index {
  ApxTextSlot *slot = [self _apxSlotAt:index];
  ApxTextLine *line = [self _apxLineOf:index in:slot];
  if (!line.truncated) return NSMakeRange(NSNotFound, 0);
  NSRange all = line.range, seen = line.visibleRange;
  NSRange cut = seen.location > all.location ? NSMakeRange(all.location, seen.location - all.location)
                                             : NSMakeRange(NSMaxRange(seen), NSMaxRange(all) - NSMaxRange(seen));
  cut.location += slot.range.location;
  return cut;
}
- (void)enumerateLineFragmentsForGlyphRange:(NSRange)range
                                 usingBlock:(void (^)(CGRect, CGRect, NSTextContainer *, NSRange, BOOL *))block {
  if (_asking) return;
  [self _apxLayOut];
  BOOL stop = NO;
  for (ApxTextSlot *slot in _slots) {
    for (ApxTextLine *line in slot.layout.lines) {
      NSRange r = NSMakeRange(line.range.location + slot.range.location, line.range.length);
      if (!r.length || NSMaxRange(r) <= range.location) continue;
      if (r.location >= NSMaxRange(range)) return;
      block(fragment(line, slot, NO), fragment(line, slot, YES), slot.container, r, &stop);
      if (stop) return;
    }
  }
}

// ---- Rectangles and points ----

- (CGRect)usedRectForTextContainer:(NSTextContainer *)container {
  ApxTextSlot *slot = [self _apxSlotOf:container];
  if (!slot.layout) return CGRectZero;
  double left = INFINITY, right = 0;
  for (ApxTextLine *line in slot.layout.lines) {
    left = MIN(left, line.usedRect.origin.x);
    right = MAX(right, CGRectGetMaxX(line.usedRect));
  }
  return CGRectMake(left, 0, right - left + 2 * container.lineFragmentPadding, slot.layout.usedSize.height);
}
- (NSRange)glyphRangeForTextContainer:(NSTextContainer *)container {
  ApxTextSlot *slot = [self _apxSlotOf:container];
  return slot.range;
}
- (NSArray<NSValue *> *)_apxRects:(NSRange)range in:(ApxTextSlot *)slot {
  if (!slot.layout) return @[];
  range = NSIntersectionRange(range, slot.range);
  range.location -= MIN(range.location, slot.range.location);
  return [slot.layout rectsForRange:range];
}
- (CGRect)boundingRectForGlyphRange:(NSRange)range inTextContainer:(NSTextContainer *)container {
  ApxTextSlot *slot = [self _apxSlotOf:container];
  CGRect all = CGRectNull;
  if (!slot.layout) return CGRectZero;
  for (NSValue *v in [self _apxRects:range in:slot]) all = CGRectUnion(all, v.CGRectValue);
  if (!CGRectIsNull(all)) return in_container(all, slot);
  if (range.length || range.location > NSMaxRange(slot.range)) return CGRectZero;
  return in_container([slot.layout caretRectForIndex:range.location - slot.range.location], slot);
}
- (void)enumerateEnclosingRectsForGlyphRange:(NSRange)range
                    withinSelectedGlyphRange:(NSRange)selected
                             inTextContainer:(NSTextContainer *)container
                                  usingBlock:(void (^)(CGRect, BOOL *))block {
  ApxTextSlot *slot = [self _apxSlotOf:container];
  BOOL stop = NO;
  for (NSValue *v in [self _apxRects:range in:slot]) {
    block(in_container(v.CGRectValue, slot), &stop);
    if (stop) return;
  }
}
- (NSRange)glyphRangeForBoundingRect:(CGRect)bounds inTextContainer:(NSTextContainer *)container {
  ApxTextSlot *slot = [self _apxSlotOf:container];
  NSRange all = NSMakeRange(NSNotFound, 0);
  CGFloat rowTop = NAN;
  for (ApxTextLine *line in slot.layout.lines) {
    if (line.rowTop >= CGRectGetMaxY(bounds)) break;
    // The lines that show, and the first one of each table's row that does: the row's colours and borders are drawn with it.
    BOOL shows = CGRectGetMaxY(line.rect) > CGRectGetMinY(bounds) && CGRectGetMinY(line.rect) < CGRectGetMaxY(bounds);
    BOOL begins = line.rowTop != rowTop && line.rowBottom > CGRectGetMinY(bounds);
    rowTop = line.rowTop;
    if (!shows && !begins) continue;
    all = all.location == NSNotFound ? line.range : NSUnionRange(all, line.range);
  }
  if (all.location == NSNotFound) return NSMakeRange(slot ? NSMaxRange(slot.range) : 0, 0);
  all.location += slot.range.location;
  return all;
}
- (NSRange)glyphRangeForBoundingRectWithoutAdditionalLayout:(CGRect)bounds
                                            inTextContainer:(NSTextContainer *)container {
  return [self glyphRangeForBoundingRect:bounds inTextContainer:container];
}
NSUInteger apx_character_at(ApxTextLayout *l, NSUInteger index, CGFloat x, NSString *text, NSUInteger start, CGFloat *fraction) {
  ApxTextLine *in = l.lines[index];
  NSRange line = in.range;
  // The insertion point nearest to it, then the character on the side of the point.
  NSUInteger at = [l closestIndexToPoint:CGPointMake(x, CGRectGetMidY(in.rect))];
  CGFloat caret = [l caretRectForIndex:at].origin.x;
  BOOL rtl = [l rightToLeftAtIndex:at < NSMaxRange(line) ? at : NSMaxRange(line) - 1];
  BOOL before = at > line.location && (at >= NSMaxRange(line) || (rtl ? x > caret : x < caret));
  NSRange c = [text rangeOfComposedCharacterSequenceAtIndex:MIN(start + at - (before ? 1 : 0), text.length - 1)];
  if (fraction) {
    CGRect r = [l rectsForRange:NSMakeRange(c.location - start, c.length)].firstObject.CGRectValue;
    *fraction = r.size.width > 0 ? MAX(0, MIN(1, (x - r.origin.x) / r.size.width)) : 0;
    if (rtl && r.size.width > 0) *fraction = 1 - *fraction;
  }
  return c.location;
}
- (NSUInteger)characterIndexForPoint:(CGPoint)point
                             inTextContainer:(NSTextContainer *)container
    fractionOfDistanceBetweenInsertionPoints:(CGFloat *)fraction {
  if (fraction) *fraction = 0;
  ApxTextSlot *slot = [self _apxSlotOf:container];
  if (!slot.range.length) return slot ? slot.range.location : 0;
  NSArray<ApxTextLine *> *lines = slot.layout.lines;
  NSUInteger low = [slot.layout lineIndexAtPoint:CGPointMake(point.x - container.lineFragmentPadding, point.y)];
  if (!lines[low].range.length && low) low--;  // the empty last line has no characters
  return apx_character_at(slot.layout, low, point.x - container.lineFragmentPadding, _textStorage.string, slot.range.location, fraction);
}
- (NSUInteger)glyphIndexForPoint:(CGPoint)point
                  inTextContainer:(NSTextContainer *)container
    fractionOfDistanceThroughGlyph:(CGFloat *)fraction {
  return [self characterIndexForPoint:point
                               inTextContainer:container
      fractionOfDistanceBetweenInsertionPoints:fraction];
}
- (NSUInteger)glyphIndexForPoint:(CGPoint)point inTextContainer:(NSTextContainer *)container {
  return [self characterIndexForPoint:point inTextContainer:container fractionOfDistanceBetweenInsertionPoints:NULL];
}
- (CGFloat)fractionOfDistanceThroughGlyphForPoint:(CGPoint)point inTextContainer:(NSTextContainer *)container {
  CGFloat fraction;
  [self characterIndexForPoint:point inTextContainer:container fractionOfDistanceBetweenInsertionPoints:&fraction];
  return fraction;
}

// ---- Drawing ----

- (void)drawBackgroundForGlyphRange:(NSRange)range atPoint:(CGPoint)origin {
  // NSBackgroundColorAttributeName is drawn line by line with the glyphs. For subclasses that draw something here.
}
- (void)drawGlyphsForGlyphRange:(NSRange)range atPoint:(CGPoint)origin {
  if (_asking) return;
  [self _apxLayOut];
  for (ApxTextSlot *slot in _slots) {
    NSRange part = NSIntersectionRange(range, slot.range);
    if (!part.length) continue;
    part.location -= slot.range.location;
    CGPoint at = CGPointMake(origin.x + slot.container.lineFragmentPadding, origin.y);
    [slot.layout drawRange:part atPoint:at color:nil];
    break;  // a call draws one container's glyphs
  }
}
@end
