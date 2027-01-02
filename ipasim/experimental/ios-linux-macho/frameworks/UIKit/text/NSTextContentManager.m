// TextKit 2: places and ranges, the elements that a text is made of, and what keeps them.
#import "TextKit2_Private.h"
#include "apx.h"

NSNotificationName const NSTextContentStorageUnsupportedAttributeAddedNotification = @"NSTextContentStorageUnsupportedAttributeAddedNotification";

// ---- Places ---------------------------------------------------------------------------------------------------------
@implementation ApxTextPlace
+ (instancetype)at:(NSInteger)index {
  ApxTextPlace *p = [[self alloc] init];
  p->_index = MAX(0, index);
  return p;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSComparisonResult)compare:(id<NSTextLocation>)other {
  if (![(id)other isKindOfClass:ApxTextPlace.class]) return NSOrderedSame;
  NSInteger o = ((ApxTextPlace *)other)->_index;
  return _index < o ? NSOrderedAscending : _index > o ? NSOrderedDescending : NSOrderedSame;
}
- (BOOL)isEqual:(id)o { return [o isKindOfClass:ApxTextPlace.class] && ((ApxTextPlace *)o)->_index == _index; }
- (NSUInteger)hash { return (NSUInteger)_index; }
- (NSString *)description { return [NSString stringWithFormat:@"%ld", (long)_index]; }
@end
BOOL apx_text_before(id<NSTextLocation> a, id<NSTextLocation> b) { return [a compare:b] == NSOrderedAscending; }
NSTextRange *apx_text_range(id<NSTextLocation> from, id<NSTextLocation> to) {
  return [[NSTextRange alloc] initWithLocation:from endLocation:to] ?: [[NSTextRange alloc] initWithLocation:from];
}

@implementation NSTextRange
- (instancetype)initWithLocation:(id<NSTextLocation>)location endLocation:(id<NSTextLocation>)end {
  if (!location || (end && apx_text_before(end, location))) return nil;
  if ((self = [super init])) {
    _location = location;
    _endLocation = end ?: location;
  }
  return self;
}
- (instancetype)initWithLocation:(id<NSTextLocation>)location { return [self initWithLocation:location endLocation:nil]; }
- (BOOL)isEmpty { return [_location compare:_endLocation] == NSOrderedSame; }
- (BOOL)isEqualToTextRange:(NSTextRange *)o {
  return o && [_location compare:o.location] == NSOrderedSame && [_endLocation compare:o.endLocation] == NSOrderedSame;
}
- (BOOL)isEqual:(id)o { return o == self || ([o isKindOfClass:NSTextRange.class] && [self isEqualToTextRange:o]); }
- (NSUInteger)hash { return _location.hash * 31 + _endLocation.hash; }
- (BOOL)containsLocation:(id<NSTextLocation>)l { return !apx_text_before(l, _location) && apx_text_before(l, _endLocation); }
- (BOOL)containsRange:(NSTextRange *)o { return !apx_text_before(o.location, _location) && !apx_text_before(_endLocation, o.endLocation); }
- (BOOL)intersectsWithTextRange:(NSTextRange *)o { return [self textRangeByIntersectingWithTextRange:o] != nil; }
// Two that only touch have nothing in common, as with NSRange; UNDOCUMENTED.
- (instancetype)textRangeByIntersectingWithTextRange:(NSTextRange *)o {
  id<NSTextLocation> from = apx_text_before(_location, o.location) ? o.location : _location;
  id<NSTextLocation> to = apx_text_before(_endLocation, o.endLocation) ? _endLocation : o.endLocation;
  return apx_text_before(from, to) ? [[self.class alloc] initWithLocation:from endLocation:to] : nil;
}
- (instancetype)textRangeByFormingUnionWithTextRange:(NSTextRange *)o {
  return [[self.class alloc] initWithLocation:apx_text_before(_location, o.location) ? _location : o.location
                                  endLocation:apx_text_before(_endLocation, o.endLocation) ? o.endLocation : _endLocation];
}
- (NSString *)description { return [NSString stringWithFormat:@"%@...%@", _location, _endLocation]; }
@end

// ---- Elements -------------------------------------------------------------------------------------------------------
@implementation NSTextElement
- (instancetype)init { return [self initWithTextContentManager:nil]; }
- (instancetype)initWithTextContentManager:(NSTextContentManager *)manager {
  if ((self = [super init])) _textContentManager = manager;
  return self;
}
- (NSArray *)childElements { return @[]; }
- (NSTextElement *)parentElement { return nil; }
- (BOOL)isRepresentedElement { return YES; }
- (NSUInteger)_apxMarkerLength { return 0; }
@end

@implementation NSTextParagraph {
  NSAttributedString *_text;
}
- (instancetype)initWithAttributedString:(NSAttributedString *)string {
  if ((self = [super initWithTextContentManager:nil])) _text = [string copy] ?: [[NSAttributedString alloc] init];
  return self;
}
- (NSAttributedString *)attributedString { return _text; }
- (NSUInteger)_apxSeparator {  // the length of the end of the paragraph
  NSUInteger start, end, content;
  NSString *s = _text.string;
  if (!s.length) return 0;
  [s getParagraphStart:&start end:&end contentsEnd:&content forRange:NSMakeRange(s.length - 1, 0)];
  return end - content;
}
- (id<NSTextLocation>)_apxContentEnd {
  NSTextContentManager *m = self.textContentManager;
  NSUInteger n = [self _apxSeparator];
  if (!n || ![m respondsToSelector:@selector(locationFromLocation:withOffset:)]) return self.elementRange.endLocation;
  return [m locationFromLocation:self.elementRange.endLocation withOffset:-(NSInteger)n] ?: self.elementRange.endLocation;
}
- (NSTextRange *)paragraphContentRange { return self.elementRange ? apx_text_range(self.elementRange.location, [self _apxContentEnd]) : nil; }
- (NSTextRange *)paragraphSeparatorRange { return self.elementRange ? apx_text_range([self _apxContentEnd], self.elementRange.endLocation) : nil; }
@end

@implementation NSTextListElement {
  NSAttributedString *_contents, *_shown;
  NSArray<NSTextListElement *> *_children;
  __weak NSTextListElement *_parent;
  NSUInteger _markerLength;
  NSInteger _number;  // of the item, 0: from its place among its parent's children
}
@dynamic attributedString, childElements, parentElement;
- (instancetype)initWithParentElement:(NSTextListElement *)parent textList:(NSTextList *)list contents:(NSAttributedString *)contents
                     markerAttributes:(NSDictionary *)attributes childElements:(NSArray<NSTextListElement *> *)children {
  if ((self = [super initWithAttributedString:nil])) {
    _textList = list;
    _contents = [contents copy];
    _markerAttributes = [attributes copy];
    _children = [children copy] ?: @[];
    _parent = parent;
    for (NSTextListElement *c in _children) c->_parent = self, c->_shown = nil;
  }
  return self;
}
+ (instancetype)textListElementWithContents:(NSAttributedString *)contents markerAttributes:(NSDictionary *)attributes textList:(NSTextList *)list
                              childElements:(NSArray<NSTextListElement *> *)children {
  return [[self alloc] initWithParentElement:nil textList:list contents:contents markerAttributes:attributes childElements:children];
}
+ (instancetype)textListElementWithChildElements:(NSArray<NSTextListElement *> *)children textList:(NSTextList *)list nestingLevel:(NSInteger)level {
  if (!children.count || level < 0 || level > 64) return nil;
  NSTextListElement *e = [[self alloc] initWithParentElement:nil textList:list contents:nil markerAttributes:nil childElements:children];
  for (NSInteger i = 0; i < level; i++)
    e = [[self alloc] initWithParentElement:nil textList:list contents:nil markerAttributes:nil childElements:@[ e ]];
  return e;
}
- (NSArray<NSTextListElement *> *)childElements { return _children; }
- (NSTextListElement *)parentElement { return _parent; }
- (NSAttributedString *)contents { return _contents; }
- (void)_apxNumber:(NSInteger)number { _number = number, _shown = nil; }
- (NSUInteger)_apxMarkerLength { return self.attributedString ? _markerLength : 0; }
// UNDOCUMENTED: a tab, the marker and a tab stand in front of the text, as in the documentation of the lists of attributed strings.
- (NSAttributedString *)attributedString {
  if (_shown) return _shown;
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] init];
  NSUInteger depth = 0;
  for (NSTextListElement *p = _parent; p && depth < 64; p = p->_parent) depth++;
  if (_contents) {
    NSDictionary *own = _contents.length ? [_contents attributesAtIndex:0 effectiveRange:NULL] : @{};
    NSMutableDictionary *a = [own mutableCopy];
    [a removeObjectsForKeys:@[ NSAttachmentAttributeName, NSLinkAttributeName ]];
    [a addEntriesFromDictionary:_markerAttributes ?: @{}];
    NSInteger number = _number;
    if (!number) {
      NSUInteger at = _parent ? [_parent->_children indexOfObjectIdenticalTo:self] : 0;
      number = _textList.startingItemNumber + (at == NSNotFound ? 0 : (NSInteger)at);
    }
    NSString *marker = [NSString stringWithFormat:@"\t%@\t", [_textList markerForItemNumber:number]];
    _markerLength = marker.length;
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:marker attributes:a]];
    [s appendAttributedString:_contents];
    NSParagraphStyle *style = own[NSParagraphStyleAttributeName] ?: NSParagraphStyle.defaultParagraphStyle;
    if (style.headIndent == 0) {  // UNDOCUMENTED: an item whose style has no indent gets one of 36 points for each level
      NSMutableParagraphStyle *p = [style mutableCopy];
      double in = 36 * (double)(MAX(depth, MAX(1, style.textLists.count) - 1) + 1);
      p.headIndent = in;
      p.tabStops = @[ [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:in - 25 options:@{}],
                      [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:in options:@{}] ];
      [s addAttribute:NSParagraphStyleAttributeName value:p range:NSMakeRange(0, s.length)];
    }
  }
  if (depth < 64)
    for (NSTextListElement *c in _children) {
      if (s.length && ![s.string hasSuffix:@"\n"]) [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
      [s appendAttributedString:c.attributedString];
    }
  return _shown = s;
}
@end

// ---- Content managers -----------------------------------------------------------------------------------------------
@implementation NSTextContentManager {
  NSMutableArray<NSTextLayoutManager *> *_managers;
  NSInteger _depth;
}
- (instancetype)init {
  if ((self = [super init])) {
    _managers = [NSMutableArray array];
    _automaticallySynchronizesTextLayoutManagers = _automaticallySynchronizesToBackingStore = YES;
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (NSArray<NSTextLayoutManager *> *)textLayoutManagers { return [_managers copy]; }
- (void)addTextLayoutManager:(NSTextLayoutManager *)manager {
  if (!manager || [_managers indexOfObjectIdenticalTo:manager] != NSNotFound) return;
  [manager.textContentManager removeTextLayoutManager:manager];
  [_managers addObject:manager];
  [manager _apxSetManager:self];
  if (!_primaryTextLayoutManager) self.primaryTextLayoutManager = manager;
}
- (void)removeTextLayoutManager:(NSTextLayoutManager *)manager {
  if (!manager || [_managers indexOfObjectIdenticalTo:manager] == NSNotFound) return;
  if (_primaryTextLayoutManager == manager) _primaryTextLayoutManager = nil;
  [manager _apxSetManager:nil];
  [_managers removeObjectIdenticalTo:manager];
}
- (void)dealloc {
  for (NSTextLayoutManager *m in _managers) [m _apxSetManager:nil];
}
- (void)synchronizeTextLayoutManagers:(void (^)(NSError *))done {  // they hear of an edit at once
  if (done) done(nil);
}
- (void)synchronizeToBackingStore:(void (^)(NSError *))done {
  if (done) done(nil);
}
- (BOOL)hasEditingTransaction { return _depth > 0; }
- (void)performEditingTransactionUsingBlock:(void (NS_NOESCAPE ^)(void))transaction {
  [self willChangeValueForKey:@"hasEditingTransaction"];
  _depth++;
  [self didChangeValueForKey:@"hasEditingTransaction"];
  if (transaction) transaction();
  [self willChangeValueForKey:@"hasEditingTransaction"];
  _depth--;
  [self didChangeValueForKey:@"hasEditingTransaction"];
  if (_depth) return;
  if (_automaticallySynchronizesToBackingStore) [self synchronizeToBackingStore:nil];
  if (_automaticallySynchronizesTextLayoutManagers) [self synchronizeTextLayoutManagers:nil];
}
- (void)recordEditActionInRange:(NSTextRange *)from newTextRange:(NSTextRange *)to {
  for (NSTextLayoutManager *m in [_managers copy]) [m _apxEditedFrom:apx_text_before(from.location, to.location) ? from.location : to.location];
}
// What a subclass has to say itself; without it the document is empty.
- (NSTextRange *)documentRange { return [[NSTextRange alloc] initWithLocation:[ApxTextPlace at:0]]; }
- (id<NSTextLocation>)enumerateTextElementsFromLocation:(id<NSTextLocation>)location options:(NSTextContentManagerEnumerationOptions)options
                                             usingBlock:(BOOL (NS_NOESCAPE ^)(NSTextElement *))block {
  return nil;
}
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(NSArray<NSTextElement *> *)elements {}
- (NSArray<NSTextElement *> *)textElementsForRange:(NSTextRange *)range {
  NSMutableArray *all = [NSMutableArray array];
  [self enumerateTextElementsFromLocation:range.location options:0 usingBlock:^BOOL(NSTextElement *e) {
    if (e.elementRange && !apx_text_before(e.elementRange.location, range.endLocation) && all.count) return NO;
    [all addObject:e];
    return !e.elementRange || apx_text_before(e.elementRange.endLocation, range.endLocation);
  }];
  return all;
}
@end

@implementation NSTextContentStorage {
  NSTextStorage *_storage;
  NSMutableDictionary<NSNumber *, NSTextElement *> *_elements;  // by where they begin, as long as the text is what it was
}
@dynamic delegate;
- (instancetype)init {
  if ((self = [super init])) {
    _elements = [NSMutableDictionary dictionary];
    _includesTextListMarkers = NSTextList.includesTextListMarkers;
    self.textStorage = [[NSTextStorage alloc] init];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    NSAttributedString *text = [c decodeObjectOfClass:NSAttributedString.class forKey:@"apxText"];
    if (text) self.attributedString = text;
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:[[NSAttributedString alloc] initWithAttributedString:_storage] forKey:@"apxText"]; }
- (NSString *)_apxString { return _storage.string ?: @""; }
- (void)setDelegate:(id<NSTextContentStorageDelegate>)delegate {
  [super setDelegate:delegate];
  [self _apxAgain];
}
- (id<NSTextContentStorageDelegate>)delegate { return (id<NSTextContentStorageDelegate>)[super delegate]; }
- (void)_apxAgain {  // every element, and all layouts
  [_elements removeAllObjects];
  for (NSTextLayoutManager *m in self.textLayoutManagers) [m _apxEditedFrom:[ApxTextPlace at:0]];
}
- (void)setIncludesTextListMarkers:(BOOL)includes {
  _includesTextListMarkers = includes;
  [self _apxAgain];
}

- (NSTextStorage *)textStorage { return _storage; }
- (void)setTextStorage:(NSTextStorage *)storage {
  if (storage == _storage) return;
  if (_storage.textStorageObserver == self) _storage.textStorageObserver = nil;
  _storage = storage;
  storage.textStorageObserver = self;
  [self _apxAgain];
}
- (NSAttributedString *)attributedString { return _storage; }
- (void)setAttributedString:(NSAttributedString *)string {
  if (string == _storage) return;
  if (!string) string = [[NSAttributedString alloc] init];
  if (!_storage) self.textStorage = [[NSTextStorage alloc] init];
  [_storage setAttributedString:string];
}
- (void)performEditingTransactionUsingBlock:(void (NS_NOESCAPE ^)(void))transaction {
  NSTextStorage *s = _storage;
  [super performEditingTransactionUsingBlock:^{
    [s beginEditing];
    if (transaction) transaction();
    [s endEditing];
  }];
}
- (void)performEditingTransactionForTextStorage:(NSTextStorage *)storage usingBlock:(void (NS_NOESCAPE ^)(void))transaction {
  [self performEditingTransactionUsingBlock:transaction];
}
- (void)processEditingForTextStorage:(NSTextStorage *)storage edited:(NSTextStorageEditActions)mask range:(NSRange)range
                      changeInLength:(NSInteger)delta invalidatedRange:(NSRange)invalidated {
  if (storage != _storage) return;
  // From the start of the paragraph before: a line end typed or deleted there parts or joins them.
  NSUInteger from = MIN(range.location, _storage.length);
  if (from) from = [_storage.string paragraphRangeForRange:NSMakeRange(from - 1, 0)].location;
  for (NSNumber *at in _elements.allKeys)
    if (at.unsignedIntegerValue >= from) [_elements removeObjectForKey:at];
  NSRange before = NSMakeRange(range.location, (NSUInteger)((NSInteger)range.length - delta));
  for (NSTextLayoutManager *m in self.textLayoutManagers) {
    if (delta || mask & NSTextStorageEditedCharacters) [m _apxText:before became:range.length];
    [m _apxEditedFrom:[ApxTextPlace at:(NSInteger)from]];
  }
}

- (NSTextRange *)documentRange { return apx_text_range([ApxTextPlace at:0], [ApxTextPlace at:(NSInteger)_storage.length]); }
static NSInteger index_of(id<NSTextLocation> l) { return [(id)l isKindOfClass:ApxTextPlace.class] ? ((ApxTextPlace *)l).index : 0; }
- (id<NSTextLocation>)locationFromLocation:(id<NSTextLocation>)location withOffset:(NSInteger)offset {
  NSInteger to = index_of(location) + offset;
  return to < 0 || to > (NSInteger)_storage.length ? nil : [ApxTextPlace at:to];
}
- (NSInteger)offsetFromLocation:(id<NSTextLocation>)from toLocation:(id<NSTextLocation>)to { return index_of(to) - index_of(from); }
- (NSTextRange *)adjustedRangeFromRange:(NSTextRange *)range forEditingTextSelection:(BOOL)selection {  // to whole characters
  NSInteger n = (NSInteger)_storage.length, from = MIN(index_of(range.location), n), to = MIN(index_of(range.endLocation), n);
  NSRange whole = from < to ? [_storage.string rangeOfComposedCharacterSequencesForRange:NSMakeRange((NSUInteger)from, (NSUInteger)(to - from))]
                            : NSMakeRange((NSUInteger)from, 0);
  return apx_text_range([ApxTextPlace at:(NSInteger)whole.location], [ApxTextPlace at:(NSInteger)NSMaxRange(whole)]);
}

- (NSTextElement *)_apxElement:(NSRange)range {
  NSNumber *key = @(range.location);
  NSTextElement *e = _elements[key];
  if (e) return e;
  id<NSTextContentStorageDelegate> d = self.delegate;
  ApxTextPlace *at = [ApxTextPlace at:(NSInteger)range.location];
  if ([d respondsToSelector:@selector(textContentManager:textElementAtLocation:)]) e = [d textContentManager:self textElementAtLocation:at];
  if (!e && [d respondsToSelector:@selector(textContentStorage:textParagraphWithRange:)])
    e = [d textContentStorage:self textParagraphWithRange:range];
  if (!e) {
    NSAttributedString *text = [_storage attributedSubstringFromRange:range];
    NSParagraphStyle *style = range.length ? [text attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] : nil;
    NSTextList *list = _includesTextListMarkers ? nil : style.textLists.lastObject;
    if (list) {
      NSTextListElement *item = [[NSTextListElement alloc] initWithParentElement:nil textList:list contents:text markerAttributes:nil childElements:nil];
      [item _apxNumber:[_storage itemNumberInTextList:list atIndex:range.location]];
      e = item;
    } else {
      e = [[NSTextParagraph alloc] initWithAttributedString:text];
    }
  }
  if (!e.textContentManager) e.textContentManager = self;
  if (!e.elementRange) e.elementRange = apx_text_range(at, [ApxTextPlace at:(NSInteger)NSMaxRange(range)]);
  _elements[key] = e;
  return e;
}
// UNDOCUMENTED: a document without text has one empty paragraph, so that it has a line for the caret.
- (id<NSTextLocation>)enumerateTextElementsFromLocation:(id<NSTextLocation>)location options:(NSTextContentManagerEnumerationOptions)options
                                             usingBlock:(BOOL (NS_NOESCAPE ^)(NSTextElement *))block {
  BOOL back = (options & NSTextContentManagerEnumerationOptionsReverse) != 0;
  NSUInteger n = _storage.length, at = location ? (NSUInteger)MIN(index_of(location), (NSInteger)n) : back ? n : 0;
  id<NSTextContentStorageDelegate> d = self.delegate;
  BOOL asks = [d respondsToSelector:@selector(textContentManager:shouldEnumerateTextElement:options:)];
  id<NSTextLocation> edge = nil;
  if (!n) {
    if (location && index_of(location) == 0 && !back) return nil;
    block([self _apxElement:NSMakeRange(0, 0)]);
    return [ApxTextPlace at:0];
  }
  if (back && at < n) at = [_storage.string paragraphRangeForRange:NSMakeRange(at, 0)].location;
  while (back ? at > 0 : at < n) {
    NSRange range = [_storage.string paragraphRangeForRange:NSMakeRange(back ? at - 1 : at, 0)];
    if (!range.length) break;
    NSTextElement *e = [self _apxElement:range];
    at = back ? range.location : NSMaxRange(range);
    edge = [ApxTextPlace at:(NSInteger)at];
    if (asks && ![d textContentManager:self shouldEnumerateTextElement:e options:options]) continue;
    if (!block(e)) break;
    n = _storage.length;
  }
  return edge;
}
- (void)replaceContentsInRange:(NSTextRange *)range withTextElements:(NSArray<NSTextElement *> *)elements {
  NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
  for (NSTextElement *e in elements) [text appendAttributedString:[self attributedStringForTextElement:e] ?: [[NSAttributedString alloc] init]];
  NSInteger n = (NSInteger)_storage.length, from = MIN(index_of(range.location), n), to = MIN(index_of(range.endLocation), n);
  [_storage replaceCharactersInRange:NSMakeRange((NSUInteger)from, (NSUInteger)(to - from)) withAttributedString:text];
}
- (NSAttributedString *)attributedStringForTextElement:(NSTextElement *)element {
  if ([element isKindOfClass:NSTextListElement.class]) {
    NSTextListElement *item = (NSTextListElement *)element;
    if (!_includesTextListMarkers && item.contents && !item.childElements.count) return item.contents;
  }
  return [element isKindOfClass:NSTextParagraph.class] ? ((NSTextParagraph *)element).attributedString : nil;
}
- (NSTextElement *)textElementForAttributedString:(NSAttributedString *)string {
  return string ? [[NSTextParagraph alloc] initWithAttributedString:string] : nil;
}
- (NSAttributedString *)_apxDisplayed {
  id<NSTextContentStorageDelegate> d = self.delegate;
  if (![d respondsToSelector:@selector(textContentStorage:textParagraphWithRange:)]) return nil;
  NSMutableAttributedString *all = [[NSMutableAttributedString alloc] initWithAttributedString:_storage];
  for (NSUInteger at = 0; at < all.length;) {
    NSRange range = [_storage.string paragraphRangeForRange:NSMakeRange(at, 0)];
    NSTextElement *e = [self _apxElement:range];
    if ([e isKindOfClass:NSTextParagraph.class] && ![e _apxMarkerLength] && ((NSTextParagraph *)e).attributedString.length == range.length)
      [all replaceCharactersInRange:range withAttributedString:((NSTextParagraph *)e).attributedString];
    at = NSMaxRange(range);
  }
  return all;
}
@end
