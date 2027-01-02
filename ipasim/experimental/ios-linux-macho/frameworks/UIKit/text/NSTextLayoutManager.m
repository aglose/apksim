// TextKit 2: a layout manager makes a fragment of every element, one below the other, as far as they are asked for.
#import "TextKit2_Private.h"
#include "apx.h"

static BOOL limited(CGFloat length) { return length > 0 && length < 1e7; }
static BOOL validating;  // an app's validator is giving a fragment its attributes

@implementation NSTextLayoutManager {
  NSMutableArray<NSTextLayoutFragment *> *_fragments;  // from the start of the document
  BOOL _complete, _busy;                               // no more to come; in the middle of asking for elements
  NSMutableAttributedString *_rendering;               // the rendering attributes, on as many characters as the document has; nil: none
  NSMapTable<NSTextAttachment *, NSTextAttachmentViewProvider *> *_providers;
}
@synthesize textViewportLayoutController = _viewport, textSelectionNavigation = _navigation;

- (instancetype)init {
  if ((self = [super init])) {
    _fragments = [NSMutableArray array];
    _usesFontLeading = _limitsLayoutForSuspiciousContents = YES;
    _textSelections = @[];
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) self.textContainer = [c decodeObjectOfClass:NSTextContainer.class forKey:@"apxContainer"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_textContainer forKey:@"apxContainer"]; }
- (NSTextViewportLayoutController *)textViewportLayoutController {
  if (!_viewport) _viewport = [[NSTextViewportLayoutController alloc] initWithTextLayoutManager:self];
  return _viewport;
}
- (NSTextSelectionNavigation *)textSelectionNavigation {
  if (!_navigation) _navigation = [[NSTextSelectionNavigation alloc] initWithDataSource:self];
  return _navigation;
}
- (void)setTextSelectionNavigation:(NSTextSelectionNavigation *)navigation { _navigation = navigation; }

// ---- What it is about
- (void)_apxSetManager:(NSTextContentManager *)manager {
  _textContentManager = manager;
  _rendering = nil;
  [self _apxEditedFrom:nil];
}
- (void)replaceTextContentManager:(NSTextContentManager *)manager {
  NSTextContentManager *old = _textContentManager;
  if (manager == old) return;
  NSArray *all = old.textLayoutManagers ?: @[ self ];
  for (NSTextLayoutManager *m in all) {
    [old removeTextLayoutManager:m];
    [manager addTextLayoutManager:m];
  }
}
- (void)setTextContainer:(NSTextContainer *)container {
  if (container == _textContainer) return;
  _textContainer._apxTextLayoutManager = nil;
  _textContainer = container;
  container._apxTextLayoutManager = self;
  [self _apxEditedFrom:nil];
}
- (void)_apxContainerChanged { [self _apxEditedFrom:nil]; }
- (void)setDelegate:(id<NSTextLayoutManagerDelegate>)delegate {
  _delegate = delegate;
  if ([delegate respondsToSelector:@selector(textLayoutManager:shouldBreakLineBeforeLocation:hyphenating:)])
    apx_gap("-[NSTextLayoutManagerDelegate textLayoutManager:shouldBreakLineBeforeLocation:hyphenating:] is not asked");
  [self _apxEditedFrom:nil];
}
#define SET(type, setter, ivar) \
  -(void)setter : (type)value { \
    if (ivar == value) return;  \
    ivar = value;               \
    [self _apxEditedFrom:nil];  \
  }
SET(BOOL, setUsesFontLeading, _usesFontLeading)
SET(BOOL, setUsesHyphenation, _usesHyphenation)
SET(UIFont *, set_apxEmptyFont, __apxEmptyFont)
- (void)set_apxLinkAttributes:(NSDictionary *)attributes {
  __apxLinkAttributes = [attributes copy];
  for (NSTextLayoutFragment *f in _fragments) [f _apxRepaint];
}
- (NSTextRange *)documentRange { return _textContentManager.documentRange ?: [[NSTextRange alloc] initWithLocation:[ApxTextPlace at:0]]; }
- (NSInteger)_apxOffset:(id<NSTextLocation>)location {
  NSTextContentManager *m = _textContentManager;
  return location && [m respondsToSelector:@selector(offsetFromLocation:toLocation:)] ? [m offsetFromLocation:m.documentRange.location toLocation:location] : 0;
}
- (id<NSTextLocation>)_apxFrom:(id<NSTextLocation>)location by:(NSInteger)offset {
  NSTextContentManager *m = _textContentManager;
  return [m respondsToSelector:@selector(locationFromLocation:withOffset:)] ? [m locationFromLocation:location ?: m.documentRange.location withOffset:offset] : nil;
}
- (BOOL)_apxLaysDifferently {
  return [_delegate respondsToSelector:@selector(textLayoutManager:textLayoutFragmentForLocation:inTextElement:)] ||
         [_textContentManager.delegate respondsToSelector:@selector(textContentManager:shouldEnumerateTextElement:options:)];
}
- (BOOL)_apxDrawsDifferently { return _rendering || _renderingAttributesValidator || [self _apxLaysDifferently]; }
- (NSTextAttachmentViewProvider *)_apxProviderFor:(NSTextAttachment *)attachment at:(id<NSTextLocation>)location {
  NSTextAttachmentViewProvider *p = [_providers objectForKey:attachment];
  if (p) return p;
  UIView *parent = _textContainer._apxOwner;
  id<NSTextViewportLayoutControllerDelegate> d = _viewport.delegate;
  if (!parent && [(id)d isKindOfClass:UIView.class]) parent = (UIView *)d;
  p = [attachment viewProviderForParentView:parent location:location textContainer:_textContainer];
  if (!p) return nil;
  if (!_providers) _providers = [NSMapTable weakToStrongObjectsMapTable];
  [_providers setObject:p forKey:attachment];
  return p;
}

// ---- Laying out
- (void)_apxEditedFrom:(id<NSTextLocation>)location {
  [self willChangeValueForKey:@"usageBoundsForTextContainer"];
  if (!location) [_fragments removeAllObjects];
  else
    while (_fragments.count && apx_text_before(location, _fragments.lastObject.rangeInElement.endLocation)) [_fragments removeLastObject];
  // The last one before may have been the end of the document, which has no space below it.
  if (location && _complete && _fragments.count) [_fragments removeLastObject];
  _complete = NO;
  [self didChangeValueForKey:@"usageBoundsForTextContainer"];
  id<NSTextViewportLayoutControllerDelegate> d = _viewport.delegate;
  if ([d respondsToSelector:@selector(textViewportLayoutControllerReceivedSetNeedsLayout:)]) [d textViewportLayoutControllerReceivedSetNeedsLayout:_viewport];
}
- (void)_apxAdd:(NSTextElement *)element {
  id<NSTextLayoutManagerDelegate> d = _delegate;
  NSTextRange *document = self.documentRange, *whole = element.elementRange;
  id<NSTextLocation> at = whole.location ?: document.location;
  for (int guard = 0; guard < 100000; guard++) {
    NSTextLayoutFragment *f = nil, *before = _fragments.lastObject;
    if ([d respondsToSelector:@selector(textLayoutManager:textLayoutFragmentForLocation:inTextElement:)])
      f = [d textLayoutManager:self textLayoutFragmentForLocation:at inTextElement:element];
    if (!f) f = [[NSTextLayoutFragment alloc] initWithTextElement:element range:whole];
    NSUInteger lines = 0;
    if (_textContainer.maximumNumberOfLines)
      for (NSTextLayoutFragment *b in _fragments) lines += b.textLineFragments.count;
    id<NSTextLocation> end = f.rangeInElement.endLocation;
    [f _apxPut:self element:element y:before ? CGRectGetMaxY(before.layoutFragmentFrame) : 0 first:!before
          last:!apx_text_before(end, document.endLocation) linesBefore:lines];
    [_fragments addObject:f];
    if (!whole || !apx_text_before(end, whole.endLocation) || !apx_text_before(at, end)) return;
    at = end;  // the delegate parts the element
  }
}
// Goes on for as long as more says so of the last fragment.
- (void)_apxLayWhile:(BOOL (NS_NOESCAPE ^)(NSTextLayoutFragment *last))more {
  if (_complete || _busy || !_textContentManager) return;
  if (_fragments.count && !more(_fragments.lastObject)) return;
  _busy = YES;
  NSUInteger most = _textContainer.maximumNumberOfLines;
  __block BOOL stopped = NO;
  [_textContentManager enumerateTextElementsFromLocation:_fragments.lastObject.rangeInElement.endLocation options:0 usingBlock:^BOOL(NSTextElement *e) {
    [self _apxAdd:e];
    if (limited(self->_textContainer.size.height) && CGRectGetMaxY(self->_fragments.lastObject.layoutFragmentFrame) >= self->_textContainer.size.height) return NO;
    if (most) {
      NSUInteger lines = 0;
      for (NSTextLayoutFragment *f in self->_fragments) lines += f.textLineFragments.count;
      if (lines >= most) return NO;
    }
    stopped = !more(self->_fragments.lastObject);
    return !stopped;
  }];
  _busy = NO;
  if (!stopped) _complete = YES;
}
- (void)_apxLayAll { [self _apxLayWhile:^BOOL(NSTextLayoutFragment *f) { return YES; }]; }
- (void)ensureLayoutForRange:(NSTextRange *)range {
  id<NSTextLocation> end = range.endLocation;
  [self _apxLayWhile:^BOOL(NSTextLayoutFragment *f) { return !apx_text_before(end, f.rangeInElement.endLocation); }];
}
- (void)ensureLayoutForBounds:(CGRect)bounds {
  [self _apxLayWhile:^BOOL(NSTextLayoutFragment *f) { return CGRectGetMaxY(f.layoutFragmentFrame) < CGRectGetMaxY(bounds); }];
}
- (void)invalidateLayoutForRange:(NSTextRange *)range { [self _apxEditedFrom:range.location]; }
- (CGRect)usageBoundsForTextContainer {
  [self _apxLayAll];
  if (!_fragments.count) return CGRectZero;
  CGFloat left = INFINITY, right = 0;
  for (NSTextLayoutFragment *f in _fragments)
    for (NSTextLineFragment *line in f.textLineFragments) {
      left = MIN(left, line.typographicBounds.origin.x - f.leadingPadding);
      right = MAX(right, CGRectGetMaxX(line.typographicBounds) + f.trailingPadding);
    }
  if (left > right) left = right;
  return CGRectMake(left, 0, right - left, CGRectGetMaxY(_fragments.lastObject.layoutFragmentFrame));
}

// ---- Finding fragments
- (NSUInteger)_apxFragmentAt:(id<NSTextLocation>)location {  // the one with the place, or the last when it is the end
  [self _apxLayWhile:^BOOL(NSTextLayoutFragment *f) { return !apx_text_before(location, f.rangeInElement.endLocation); }];
  NSUInteger low = 0, high = _fragments.count;
  while (low < high) {
    NSUInteger mid = (low + high) / 2;
    if (apx_text_before(location, _fragments[mid].rangeInElement.endLocation)) high = mid;
    else low = mid + 1;
  }
  if (low < _fragments.count) return apx_text_before(location, _fragments[low].rangeInElement.location) ? NSNotFound : low;
  NSTextRange *last = _fragments.lastObject.rangeInElement;
  return last && [last.endLocation compare:location] == NSOrderedSame ? _fragments.count - 1 : NSNotFound;
}
- (NSTextLayoutFragment *)textLayoutFragmentForLocation:(id<NSTextLocation>)location {
  NSUInteger i = location ? [self _apxFragmentAt:location] : NSNotFound;
  return i == NSNotFound ? nil : _fragments[i];
}
- (NSTextLayoutFragment *)_apxFragmentNear:(id<NSTextLocation>)location {
  NSUInteger i = [self _apxFragmentAt:location];
  if (i == NSNotFound)
    for (i = 0; i + 1 < _fragments.count && !apx_text_before(location, _fragments[i].rangeInElement.location);) i++;
  return i < _fragments.count ? _fragments[i] : nil;
}
- (NSTextLayoutFragment *)_apxFragmentNearY:(CGFloat)y {
  NSUInteger i = [self _apxFragmentAtY:MAX(0, y)];
  if (i == NSNotFound) return nil;
  NSTextLayoutFragment *f = _fragments[i];
  return i && y < f.layoutFragmentFrame.origin.y + f.topMargin ? _fragments[i - 1] : f;
}
- (NSUInteger)_apxFragmentAtY:(CGFloat)y {  // the nearest
  [self ensureLayoutForBounds:CGRectMake(0, y, 1, 1)];
  NSUInteger low = 0, high = _fragments.count;
  while (low < high) {
    NSUInteger mid = (low + high) / 2;
    if (y < CGRectGetMaxY(_fragments[mid].layoutFragmentFrame)) high = mid;
    else low = mid + 1;
  }
  return _fragments.count ? MIN(low, _fragments.count - 1) : NSNotFound;
}
- (NSTextLayoutFragment *)textLayoutFragmentForPosition:(CGPoint)p {
  NSUInteger i = [self _apxFragmentAtY:p.y];
  if (i == NSNotFound || p.y < 0 || p.y >= CGRectGetMaxY(_fragments[i].layoutFragmentFrame)) return nil;
  return _fragments[i];
}
- (id<NSTextLocation>)enumerateTextLayoutFragmentsFromLocation:(id<NSTextLocation>)location options:(NSTextLayoutFragmentEnumerationOptions)options
                                                    usingBlock:(BOOL (NS_NOESCAPE ^)(NSTextLayoutFragment *))block {
  if (options & NSTextLayoutFragmentEnumerationOptionsReverse) {
    [self _apxLayAll];
    NSUInteger at = _fragments.count;
    if (location) while (at && apx_text_before(location, _fragments[at - 1].rangeInElement.endLocation)) at--;
    id<NSTextLocation> edge = nil;
    for (NSArray *all = [_fragments copy]; at-- > 0;) {
      NSTextLayoutFragment *f = all[at];
      edge = f.rangeInElement.location;
      if (!block(f)) break;
    }
    return edge;
  }
  if (!location) location = self.documentRange.location;
  id<NSTextLocation> edge = nil;
  for (NSUInteger i = [self _apxFragmentAt:location]; i != NSNotFound;) {
    if (i >= _fragments.count) {
      NSUInteger had = _fragments.count;
      __block BOOL one = NO;
      [self _apxLayWhile:^BOOL(NSTextLayoutFragment *f) { BOOL first = !one; one = YES; return first; }];
      if (_fragments.count <= had) break;
    }
    NSTextLayoutFragment *f = _fragments[i];
    // From the end of a text there is nothing further on.
    if (edge == nil && ![f.rangeInElement containsLocation:location] && !f.rangeInElement.isEmpty) break;
    edge = f.rangeInElement.endLocation;
    if (!block(f)) break;
    i++;
  }
  return edge;
}

// ---- Rendering attributes
- (void)_apxText:(NSRange)range became:(NSUInteger)length {
  if (!_rendering || NSMaxRange(range) > _rendering.length) return;
  NSString *blank = [@"" stringByPaddingToLength:length withString:@" " startingAtIndex:0];
  [_rendering replaceCharactersInRange:range withAttributedString:[[NSAttributedString alloc] initWithString:blank]];
}
- (NSRange)_apxClamped:(NSTextRange *)range {
  NSInteger from = [self _apxOffset:range.location], to = [self _apxOffset:range.endLocation], n = [self _apxOffset:self.documentRange.endLocation];
  from = MAX(0, MIN(from, n)), to = MAX(from, MIN(to, n));
  return NSMakeRange((NSUInteger)from, (NSUInteger)(to - from));
}
- (void)_apxRender:(NSTextRange *)range with:(void (NS_NOESCAPE ^)(NSMutableAttributedString *, NSRange))change {
  NSRange r = [self _apxClamped:range];
  NSUInteger n = (NSUInteger)MAX(0, [self _apxOffset:self.documentRange.endLocation]);
  if (!r.length) return;
  if (_rendering.length != n)
    _rendering = [[NSMutableAttributedString alloc] initWithString:[@"" stringByPaddingToLength:n withString:@" " startingAtIndex:0]];
  change(_rendering, r);
  if (!validating) [self _apxRepaint:range];
}
- (void)_apxRepaint:(NSTextRange *)range {
  for (NSTextLayoutFragment *f in _fragments)
    if ([f.rangeInElement intersectsWithTextRange:range]) [f _apxRepaint];
  [_textContainer._apxOwner _apxNeedsDrawing];
}
- (void)setRenderingAttributes:(NSDictionary *)attributes forTextRange:(NSTextRange *)range {
  [self _apxRender:range with:^(NSMutableAttributedString *s, NSRange r) { [s setAttributes:attributes ?: @{} range:r]; }];
}
- (void)addRenderingAttribute:(NSAttributedStringKey)key value:(id)value forTextRange:(NSTextRange *)range {
  [self _apxRender:range with:^(NSMutableAttributedString *s, NSRange r) {
    if (value) [s addAttribute:key value:value range:r];
    else [s removeAttribute:key range:r];
  }];
}
- (void)removeRenderingAttribute:(NSAttributedStringKey)key forTextRange:(NSTextRange *)range { [self addRenderingAttribute:key value:nil forTextRange:range]; }
- (void)invalidateRenderingAttributesForTextRange:(NSTextRange *)range {
  if (_rendering) [self _apxRender:range with:^(NSMutableAttributedString *s, NSRange r) { [s setAttributes:@{} range:r]; }];
  [self _apxRepaint:range];
}
- (void)_apxValidate:(NSTextLayoutFragment *)fragment {
  if (!_renderingAttributesValidator || validating) return;
  validating = YES;
  _renderingAttributesValidator(self, fragment);
  validating = NO;
}
- (NSDictionary *)_apxRenderingAt:(NSInteger)offset range:(NSRange *)range {
  *range = NSMakeRange(0, 0);
  return _rendering && offset >= 0 && offset < (NSInteger)_rendering.length ? [_rendering attributesAtIndex:(NSUInteger)offset effectiveRange:range] : nil;
}
- (void)enumerateRenderingAttributesFromLocation:(id<NSTextLocation>)location reverse:(BOOL)reverse
                                      usingBlock:(BOOL (NS_NOESCAPE ^)(NSTextLayoutManager *, NSDictionary *, NSTextRange *))block {
  NSInteger n = [self _apxOffset:self.documentRange.endLocation], at = MAX(0, MIN([self _apxOffset:location], n));
  while (reverse ? at > 0 : at < n) {
    NSRange r;
    NSDictionary *a = [self _apxRenderingAt:reverse ? at - 1 : at range:&r];
    if (!r.length) r = NSMakeRange(0, (NSUInteger)n);
    NSInteger from = reverse ? (NSInteger)r.location : at, to = reverse ? at : (NSInteger)NSMaxRange(r);
    if (!block(self, a ?: @{}, apx_text_range([self _apxFrom:nil by:from], [self _apxFrom:nil by:to]))) return;
    at = reverse ? from : to;
  }
}
+ (NSDictionary *)linkRenderingAttributes {
  return @{NSForegroundColorAttributeName : UIColor.linkColor, NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle)};
}
- (NSDictionary *)renderingAttributesForLink:(id)link atLocation:(id<NSTextLocation>)location {
  NSDictionary *own = __apxLinkAttributes ?: self.class.linkRenderingAttributes;
  id<NSTextLayoutManagerDelegate> d = _delegate;
  if (![d respondsToSelector:@selector(textLayoutManager:renderingAttributesForLink:atLocation:defaultAttributes:)]) return own;
  return [d textLayoutManager:self renderingAttributesForLink:link atLocation:location defaultAttributes:own] ?: @{};
}

// ---- Segments
- (void)enumerateTextSegmentsInRange:(NSTextRange *)range type:(NSTextLayoutManagerSegmentType)type options:(NSTextLayoutManagerSegmentOptions)options
                          usingBlock:(BOOL (NS_NOESCAPE ^)(NSTextRange *, CGRect, CGFloat, NSTextContainer *))block {
  NSTextContainer *c = _textContainer;
  if (!range || !c) return;
  BOOL named = !(options & NSTextLayoutManagerSegmentOptionsRangeNotRequired);
  [self ensureLayoutForRange:range];
  NSUInteger i = [self _apxFragmentAt:range.location];
  if (i == NSNotFound) return;
  if (range.isEmpty) {
    NSTextLayoutFragment *f = _fragments[i];
    NSUInteger at = (NSUInteger)[f _apxIndexOf:range.location];
    NSTextLineFragment *line = [f textLineFragmentForTextLocation:range.location isUpstreamAffinity:(options & NSTextLayoutManagerSegmentOptionsUpstreamAffinity) != 0];
    CGRect b = line.typographicBounds;
    CGFloat x = at > line.characterRange.location && at >= NSMaxRange(line.characterRange) && line != f.textLineFragments.lastObject
                    ? CGRectGetMaxX(b) : f.leadingPadding + [f._apxLayout caretRectForIndex:at].origin.x;
    block(named ? range : nil, CGRectMake(x, f.layoutFragmentFrame.origin.y + b.origin.y, 0, b.size.height), line.glyphOrigin.y, c);
    return;
  }
  // What there is of each line first: which one is the last has to be known before the others are told.
  NSMutableArray<NSArray *> *lines = [NSMutableArray array];
  for (; i < _fragments.count; i++) {
    NSTextLayoutFragment *f = _fragments[i];
    if (!apx_text_before(f.rangeInElement.location, range.endLocation)) break;
    NSUInteger from = apx_text_before(f.rangeInElement.location, range.location) ? (NSUInteger)[f _apxIndexOf:range.location] : 0;
    NSUInteger to = apx_text_before(range.endLocation, f.rangeInElement.endLocation) ? (NSUInteger)[f _apxIndexOf:range.endLocation] : f._apxLayout.attributedString.length;
    for (NSTextLineFragment *line in f.textLineFragments) {
      NSUInteger a = MAX(from, line.characterRange.location), b = MIN(to, NSMaxRange(line.characterRange));
      if (a < b) [lines addObject:@[ f, line, [NSValue valueWithRange:NSMakeRange(a, b - a)] ]];
    }
  }
  CGFloat width = limited(c.size.width) ? c.size.width : self.usageBoundsForTextContainer.size.width;
  for (NSUInteger k = 0; k < lines.count; k++) {
    BOOL first = k == 0, last = k + 1 == lines.count;
    if (options & NSTextLayoutManagerSegmentOptionsMiddleFragmentsExcluded && !first && !last) continue;
    NSTextLayoutFragment *f = lines[k][0];
    NSTextLineFragment *line = lines[k][1];
    NSRange r = ((NSValue *)lines[k][2]).rangeValue;
    CGRect b = CGRectOffset(line.typographicBounds, 0, f.layoutFragmentFrame.origin.y);
    BOOL rtl = [f._apxLayout.lines[[f._apxLayout lineIndexForCharacterIndex:r.location]] rightToLeft];
    NSArray<NSValue *> *rects = [f._apxLayout rectsForRange:r];
    NSArray<NSValue *> *sorted = [rects sortedArrayUsingComparator:^NSComparisonResult(NSValue *x, NSValue *y) {
      return x.CGRectValue.origin.x < y.CGRectValue.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (NSUInteger s = 0; s < MAX(1, sorted.count); s++) {
      CGRect part = s < sorted.count ? CGRectOffset(sorted[s].CGRectValue, f.leadingPadding, 0) : CGRectMake(b.origin.x, 0, 0, 0);
      CGFloat left = part.origin.x, right = MIN(CGRectGetMaxX(part), MAX(CGRectGetMaxX(b), left));
      BOOL goesOn = (type == NSTextLayoutManagerSegmentTypeSelection && !last) || (last && options & NSTextLayoutManagerSegmentOptionsTailSegmentExtended);
      BOOL comesOn = first && options & NSTextLayoutManagerSegmentOptionsHeadSegmentExtended;
      if ((rtl ? comesOn : goesOn) && s + 1 >= sorted.count) right = MAX(right, width - f.trailingPadding);
      if ((rtl ? goesOn : comesOn) && s == 0) left = MIN(left, f.leadingPadding);
      NSTextRange *of = named ? apx_text_range([f _apxPlaceOf:(NSInteger)r.location], [f _apxPlaceOf:(NSInteger)NSMaxRange(r)]) : nil;
      if (!block(of, CGRectMake(left, b.origin.y, right - left, b.size.height), line.glyphOrigin.y, c)) return;
    }
  }
}

// ---- Editing
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(NSArray<NSTextElement *> *)elements {
  NSTextContentManager *m = _textContentManager;
  [m performEditingTransactionUsingBlock:^{ [m replaceContentsInRange:range withTextElements:elements]; }];
}
- (void)replaceContentsInRange:(NSTextRange *)range withAttributedString:(NSAttributedString *)string {
  [self replaceContentsInRange:range withTextElements:@[ [[NSTextParagraph alloc] initWithAttributedString:string] ]];
}

// ---- For selections
- (NSString *)_apxString {
  NSTextContentManager *m = _textContentManager;
  if ([m isKindOfClass:NSTextContentStorage.class]) return ((NSTextContentStorage *)m)._apxString;
  NSMutableString *s = [NSMutableString string];
  [m enumerateTextElementsFromLocation:nil options:0 usingBlock:^BOOL(NSTextElement *e) {
    if ([e isKindOfClass:NSTextParagraph.class]) [s appendString:((NSTextParagraph *)e).attributedString.string];
    return YES;
  }];
  return s;
}
- (NSTextRange *)_apxRange:(NSRange)r {
  id<NSTextLocation> a = [self _apxFrom:nil by:(NSInteger)r.location], b = [self _apxFrom:nil by:(NSInteger)NSMaxRange(r)];
  return a && b ? apx_text_range(a, b) : nil;
}
- (void)enumerateSubstringsFromLocation:(id<NSTextLocation>)location options:(NSStringEnumerationOptions)options
                             usingBlock:(void (NS_NOESCAPE ^)(NSString *, NSTextRange *, NSTextRange *, BOOL *))block {
  NSString *s = [self _apxString];
  NSUInteger at = MIN((NSUInteger)MAX(0, [self _apxOffset:location]), s.length);
  NSRange all = options & NSStringEnumerationReverse ? NSMakeRange(0, at) : NSMakeRange(at, s.length - at);
  [s enumerateSubstringsInRange:all options:options usingBlock:^(NSString *part, NSRange r, NSRange around, BOOL *stop) {
    NSTextRange *of = [self _apxRange:r];
    if (of) block(part, of, [self _apxRange:around], stop);
  }];
}
- (NSTextRange *)textRangeForSelectionGranularity:(NSTextSelectionGranularity)granularity enclosingLocation:(id<NSTextLocation>)location {
  NSString *s = [self _apxString];
  NSUInteger n = s.length, at = MIN((NSUInteger)MAX(0, [self _apxOffset:location]), n);
  if (!n) return self.documentRange;
  NSUInteger i = MIN(at, n - 1);
  if (granularity == NSTextSelectionGranularityCharacter) return at >= n ? nil : [self _apxRange:[s rangeOfComposedCharacterSequenceAtIndex:i]];
  NSRange paragraph = [s paragraphRangeForRange:NSMakeRange(at, 0)];
  if (granularity == NSTextSelectionGranularityParagraph) return [self _apxRange:paragraph];
  if (granularity == NSTextSelectionGranularityLine) {
    NSTextLayoutFragment *f = [self textLayoutFragmentForLocation:location];
    NSTextLineFragment *line = [f textLineFragmentForTextLocation:location isUpstreamAffinity:NO];
    if (!line) return nil;
    return apx_text_range([f _apxPlaceOf:(NSInteger)line.characterRange.location], [f _apxPlaceOf:(NSInteger)NSMaxRange(line.characterRange)]);
  }
  if (!paragraph.length) paragraph = [s paragraphRangeForRange:NSMakeRange(i, 0)];
  __block NSRange found = NSMakeRange(NSNotFound, 0);
  NSStringEnumerationOptions by = granularity == NSTextSelectionGranularityWord ? NSStringEnumerationByWords : NSStringEnumerationBySentences;
  [s enumerateSubstringsInRange:paragraph options:by | NSStringEnumerationSubstringNotRequired usingBlock:^(NSString *part, NSRange r, NSRange around, BOOL *stop) {
    if (i >= r.location && i < NSMaxRange(r)) found = r, *stop = YES;
    else if (r.location > i) *stop = YES;
  }];
  if (found.location == NSNotFound) found = [s rangeOfComposedCharacterSequenceAtIndex:i];  // a space, a comma
  return [self _apxRange:found];
}
- (id<NSTextLocation>)locationFromLocation:(id<NSTextLocation>)location withOffset:(NSInteger)offset { return [self _apxFrom:location by:offset]; }
- (NSInteger)offsetFromLocation:(id<NSTextLocation>)from toLocation:(id<NSTextLocation>)to { return [self _apxOffset:to] - [self _apxOffset:from]; }
- (NSTextSelectionNavigationWritingDirection)baseWritingDirectionAtLocation:(id<NSTextLocation>)location {
  NSTextLayoutFragment *f = [self textLayoutFragmentForLocation:location];
  return f._apxLayout.lines.firstObject.rightToLeft ? NSTextSelectionNavigationWritingDirectionRightToLeft : NSTextSelectionNavigationWritingDirectionLeftToRight;
}
- (void)enumerateCaretOffsetsInLineFragmentAtLocation:(id<NSTextLocation>)location
                                           usingBlock:(void (NS_NOESCAPE ^)(CGFloat, id<NSTextLocation>, BOOL, BOOL *))block {
  NSTextLayoutFragment *f = [self textLayoutFragmentForLocation:location];
  NSTextLineFragment *line = [f textLineFragmentForTextLocation:location isUpstreamAffinity:NO];
  if (!line) return;
  ApxTextLayout *l = f._apxLayout;
  NSString *s = l.attributedString.string;
  NSRange r = line.characterRange;
  NSUInteger start = MAX(r.location, f._apxMarker), end = NSMaxRange(r);
  while (end > start && [NSCharacterSet.newlineCharacterSet characterIsMember:[s characterAtIndex:end - 1]]) end--;
  NSMutableArray<NSArray *> *all = [NSMutableArray array];
  for (NSUInteger i = start; i < end; i = NSMaxRange([s rangeOfComposedCharacterSequenceAtIndex:i]))
    [all addObject:@[ @(f.leadingPadding + [l caretRectForIndex:i].origin.x), @(i), @YES ]];
  BOOL rtl = l.lines[[l lineIndexForCharacterIndex:r.location]].rightToLeft;
  CGFloat last = end == start ? f.leadingPadding + [l caretRectForIndex:start].origin.x : rtl ? line.typographicBounds.origin.x : CGRectGetMaxX(line.typographicBounds);
  [all addObject:@[ @(last), @(end), @NO ]];
  [all sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
  BOOL stop = NO;
  for (NSArray *one in all) {
    block([one[0] doubleValue], [f _apxPlaceOf:[one[1] integerValue]], [one[2] boolValue], &stop);
    if (stop) return;
  }
}
- (NSTextRange *)lineFragmentRangeForPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)location {
  NSUInteger i = [self _apxFragmentAtY:point.y];
  if (i == NSNotFound) return nil;
  NSTextLayoutFragment *f = _fragments[i];
  NSTextLineFragment *line = [f textLineFragmentForVerticalOffset:point.y - f.layoutFragmentFrame.origin.y requiresExactMatch:NO];
  return line ? apx_text_range([f _apxPlaceOf:(NSInteger)line.characterRange.location], [f _apxPlaceOf:(NSInteger)NSMaxRange(line.characterRange)]) : nil;
}
- (BOOL)_apxBeside:(id<NSTextLocation>)location up:(BOOL)up point:(CGPoint *)point {
  NSTextLayoutFragment *f = [self textLayoutFragmentForLocation:location];
  NSTextLineFragment *line = [f textLineFragmentForTextLocation:location isUpstreamAffinity:NO];
  if (!line) return NO;
  NSUInteger i = [f.textLineFragments indexOfObjectIdenticalTo:line];
  if (up ? i == 0 : i + 1 >= f.textLineFragments.count) {
    if (!up) [self ensureLayoutForBounds:CGRectMake(0, CGRectGetMaxY(f.layoutFragmentFrame) + 1, 1, 1)];
    NSUInteger k = [_fragments indexOfObjectIdenticalTo:f];
    if (k == NSNotFound || (up ? k == 0 : k + 1 >= _fragments.count)) return NO;
    f = _fragments[up ? k - 1 : k + 1];
    line = up ? f.textLineFragments.lastObject : f.textLineFragments.firstObject;
  } else {
    line = f.textLineFragments[up ? i - 1 : i + 1];
  }
  point->y = f.layoutFragmentFrame.origin.y + CGRectGetMidY(line.typographicBounds);
  return YES;
}
- (void)enumerateContainerBoundariesFromLocation:(id<NSTextLocation>)location reverse:(BOOL)reverse
                                      usingBlock:(void (NS_NOESCAPE ^)(id<NSTextLocation>, BOOL *))block {
  BOOL stop = NO;
  block(reverse ? self.documentRange.location : self.documentRange.endLocation, &stop);
}
- (NSTextSelectionNavigationLayoutOrientation)textLayoutOrientationAtLocation:(id<NSTextLocation>)location { return NSTextSelectionNavigationLayoutOrientationHorizontal; }
@end

// ---- The viewport ---------------------------------------------------------------------------------------------------
@implementation NSTextViewportLayoutController {
  CGFloat _shift;  // of the next layout
}
- (instancetype)initWithTextLayoutManager:(NSTextLayoutManager *)manager {
  if ((self = [super init])) _textLayoutManager = manager;
  return self;
}
- (void)layoutViewport {
  id<NSTextViewportLayoutControllerDelegate> d = _delegate;
  NSTextLayoutManager *m = _textLayoutManager;
  if (!d || !m) return;
  if ([d respondsToSelector:@selector(textViewportLayoutControllerWillLayout:)]) [d textViewportLayoutControllerWillLayout:self];
  _viewportBounds = CGRectOffset([d viewportBoundsForTextViewportLayoutController:self], 0, _shift);
  _shift = 0;
  _viewportRange = nil;
  CGFloat bottom = CGRectGetMaxY(_viewportBounds);
  NSTextLayoutFragment *first = [m textLayoutFragmentForPosition:CGPointMake(0, MAX(0, _viewportBounds.origin.y))];
  if (first)
    [m enumerateTextLayoutFragmentsFromLocation:first.rangeInElement.location options:NSTextLayoutFragmentEnumerationOptionsEnsuresLayout
                                     usingBlock:^BOOL(NSTextLayoutFragment *f) {
      if (f.layoutFragmentFrame.origin.y >= bottom) return NO;
      self->_viewportRange = self->_viewportRange ? [self->_viewportRange textRangeByFormingUnionWithTextRange:f.rangeInElement] : f.rangeInElement;
      [d textViewportLayoutController:self configureRenderingSurfaceForTextLayoutFragment:f];
      return YES;
    }];
  if ([d respondsToSelector:@selector(textViewportLayoutControllerDidLayout:)]) [d textViewportLayoutControllerDidLayout:self];
}
// The text goes there: what it returns is how far down that is. UNDOCUMENTED: the view scrolls, not the controller.
- (CGFloat)relocateViewportToTextLocation:(id<NSTextLocation>)location {
  NSTextLayoutFragment *f = [_textLayoutManager textLayoutFragmentForLocation:location];
  if (!f) return _viewportBounds.origin.y;
  NSTextLineFragment *line = [f textLineFragmentForTextLocation:location isUpstreamAffinity:NO];
  CGFloat y = f.layoutFragmentFrame.origin.y + line.typographicBounds.origin.y;
  _viewportBounds.origin.y = y;
  return y;
}
- (void)adjustViewportByVerticalOffset:(CGFloat)offset {
  _shift += offset;
  _viewportBounds.origin.y += offset;
}
@end
