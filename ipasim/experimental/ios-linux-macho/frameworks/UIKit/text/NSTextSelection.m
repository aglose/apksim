// TextKit 2: selections, and where they go with keys, taps and drags, from what the data source says of the text.
#import "TextKit2_Private.h"

@implementation NSTextSelection {
 @package
  id<NSTextLocation> _anchor;  // the end that stays when it is extended
  BOOL _hasX;                  // anchorPositionOffset is the column of moves up and down
}
- (instancetype)initWithRanges:(NSArray<NSTextRange *> *)ranges affinity:(NSTextSelectionAffinity)affinity granularity:(NSTextSelectionGranularity)granularity {
  if ((self = [super init])) {
    _textRanges = [ranges copy];
    _affinity = affinity;
    _granularity = granularity;
    _logical = YES;
    _typingAttributes = @{};
  }
  return self;
}
- (instancetype)initWithRange:(NSTextRange *)range affinity:(NSTextSelectionAffinity)affinity granularity:(NSTextSelectionGranularity)granularity {
  return [self initWithRanges:range ? @[ range ] : @[] affinity:affinity granularity:granularity];
}
- (instancetype)initWithLocation:(id<NSTextLocation>)location affinity:(NSTextSelectionAffinity)affinity {
  return [self initWithRange:[[NSTextRange alloc] initWithLocation:location] affinity:affinity granularity:NSTextSelectionGranularityCharacter];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSMutableArray *ranges = [NSMutableArray array];
  NSArray *numbers = [c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, nil] forKey:@"apxRanges"];
  for (NSUInteger i = 0; i + 1 < numbers.count; i += 2)
    [ranges addObject:apx_text_range([ApxTextPlace at:[numbers[i] integerValue]], [ApxTextPlace at:[numbers[i + 1] integerValue]])];
  return [self initWithRanges:ranges affinity:[c decodeIntegerForKey:@"apxAffinity"] granularity:[c decodeIntegerForKey:@"apxGranularity"]];
}
- (void)encodeWithCoder:(NSCoder *)c {
  NSMutableArray *numbers = [NSMutableArray array];
  for (NSTextRange *r in _textRanges)
    for (id l in @[ r.location, r.endLocation ]) [numbers addObject:@([l isKindOfClass:ApxTextPlace.class] ? ((ApxTextPlace *)l).index : 0)];
  [c encodeObject:numbers forKey:@"apxRanges"];
  [c encodeInteger:_affinity forKey:@"apxAffinity"];
  [c encodeInteger:_granularity forKey:@"apxGranularity"];
}
- (NSTextSelection *)textSelectionWithTextRanges:(NSArray<NSTextRange *> *)ranges {
  NSTextSelection *s = [[NSTextSelection alloc] initWithRanges:ranges affinity:_affinity granularity:_granularity];
  s.logical = _logical;
  s.typingAttributes = _typingAttributes;
  s.anchorPositionOffset = _anchorPositionOffset;
  return s;
}
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:NSTextSelection.class] && [((NSTextSelection *)o).textRanges isEqual:_textRanges] &&
         ((NSTextSelection *)o).affinity == _affinity && ((NSTextSelection *)o).granularity == _granularity;
}
- (NSUInteger)hash { return _textRanges.firstObject.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<NSTextSelection %@>", [_textRanges componentsJoinedByString:@", "]]; }
@end

typedef NSTextSelectionNavigationDirection Direction;
typedef NSTextSelectionNavigationDestination Destination;
@implementation NSTextSelectionNavigation
- (instancetype)initWithDataSource:(id<NSTextSelectionDataSource>)source {
  if ((self = [super init])) _textSelectionDataSource = source;
  return self;
}
- (void)flushLayoutCache {}  // it keeps none

- (id<NSTextLocation>)_apxWordFrom:(id<NSTextLocation>)at by:(NSStringEnumerationOptions)by back:(BOOL)back {
  __block id<NSTextLocation> found = nil;
  [_textSelectionDataSource enumerateSubstringsFromLocation:at options:by | NSStringEnumerationSubstringNotRequired | (back ? NSStringEnumerationReverse : 0)
                                                 usingBlock:^(NSString *s, NSTextRange *r, NSTextRange *around, BOOL *stop) {
    found = back ? r.location : r.endLocation;
    *stop = YES;
  }];
  NSTextRange *all = _textSelectionDataSource.documentRange;
  return found ?: back ? all.location : all.endLocation;
}
- (id<NSTextLocation>)_apxNearest:(CGPoint)point line:(NSTextRange *)line {
  __block id<NSTextLocation> best = nil;
  __block CGFloat least = INFINITY;
  [_textSelectionDataSource enumerateCaretOffsetsInLineFragmentAtLocation:line.location usingBlock:^(CGFloat x, id<NSTextLocation> at, BOOL leading, BOOL *stop) {
    if (fabs(x - point.x) >= least) return;
    least = fabs(x - point.x);
    best = at;
  }];
  return best ?: line.location;
}
- (CGFloat)_apxXOf:(id<NSTextLocation>)place {
  __block CGFloat x = 0;
  [_textSelectionDataSource enumerateCaretOffsetsInLineFragmentAtLocation:place usingBlock:^(CGFloat offset, id<NSTextLocation> at, BOOL leading, BOOL *stop) {
    if ([at compare:place] == NSOrderedSame) x = offset, *stop = YES;
  }];
  return x;
}
- (id<NSTextLocation>)_apxFrom:(id<NSTextLocation>)at to:(Destination)destination back:(BOOL)back {
  id<NSTextSelectionDataSource> d = _textSelectionDataSource;
  NSTextRange *all = d.documentRange, *r = nil;
  id<NSTextLocation> limit = back ? all.location : all.endLocation;
  if ([at compare:limit] == NSOrderedSame) return nil;
  id<NSTextLocation> before = back ? [d locationFromLocation:at withOffset:-1] : at;
  switch (destination) {
    case NSTextSelectionNavigationDestinationCharacter: r = [d textRangeForSelectionGranularity:NSTextSelectionGranularityCharacter enclosingLocation:before]; break;
    case NSTextSelectionNavigationDestinationWord: return [self _apxWordFrom:at by:NSStringEnumerationByWords back:back];
    case NSTextSelectionNavigationDestinationSentence: r = [d textRangeForSelectionGranularity:NSTextSelectionGranularitySentence enclosingLocation:before]; break;
    case NSTextSelectionNavigationDestinationParagraph: r = [d textRangeForSelectionGranularity:NSTextSelectionGranularityParagraph enclosingLocation:before]; break;
    case NSTextSelectionNavigationDestinationLine: {
      __block id<NSTextLocation> low = nil, high = nil;
      [d enumerateCaretOffsetsInLineFragmentAtLocation:at usingBlock:^(CGFloat x, id<NSTextLocation> l, BOOL leading, BOOL *stop) {
        if (!low || apx_text_before(l, low)) low = l;
        if (!high || apx_text_before(high, l)) high = l;
      }];
      return back ? low ?: at : high ?: at;
    }
    default: return limit;
  }
  return r ? (back ? r.location : r.endLocation) : limit;
}

- (NSTextSelection *)destinationSelectionForTextSelection:(NSTextSelection *)selection direction:(Direction)direction destination:(Destination)destination
                                                extending:(BOOL)extending confined:(BOOL)confined {
  id<NSTextSelectionDataSource> d = _textSelectionDataSource;
  NSTextRange *first = selection.textRanges.firstObject, *last = selection.textRanges.lastObject;
  if (!d || !first) return nil;
  BOOL up = direction == NSTextSelectionNavigationDirectionUp, vertical = up || direction == NSTextSelectionNavigationDirectionDown;
  BOOL back = direction == NSTextSelectionNavigationDirectionBackward || up;
  if (direction == NSTextSelectionNavigationDirectionLeft || direction == NSTextSelectionNavigationDirectionRight)
    back = (direction == NSTextSelectionNavigationDirectionLeft) ==
           ([d baseWritingDirectionAtLocation:first.location] == NSTextSelectionNavigationWritingDirectionLeftToRight);
  NSTextRange *whole = apx_text_range(first.location, last.endLocation);
  id<NSTextLocation> anchor = selection->_anchor ?: back ? whole.endLocation : whole.location;
  if (![anchor isEqual:whole.location] && ![anchor isEqual:whole.endLocation]) anchor = back ? whole.endLocation : whole.location;
  id<NSTextLocation> from = [anchor compare:whole.location] == NSOrderedSame ? whole.endLocation : whole.location, to = nil;
  if (!extending) from = back ? whole.location : whole.endLocation;
  CGFloat x = 0;
  BOOL stands = vertical && (destination == NSTextSelectionNavigationDestinationCharacter || destination == NSTextSelectionNavigationDestinationLine ||
                             destination == NSTextSelectionNavigationDestinationWord);
  if (stands) {
    CGPoint point = CGPointZero;
    if (![(id)d isKindOfClass:NSTextLayoutManager.class]) return nil;  // others do not say where a line stands
    x = point.x = selection->_hasX ? selection.anchorPositionOffset : [self _apxXOf:from];
    if ([(NSTextLayoutManager *)d _apxBeside:from up:up point:&point]) {
      NSTextRange *line = [d lineFragmentRangeForPoint:point inContainerAtLocation:from];
      to = line ? [self _apxNearest:point line:line] : nil;
    } else {
      to = up ? d.documentRange.location : d.documentRange.endLocation;
    }
  } else if (!extending && !whole.isEmpty && destination == NSTextSelectionNavigationDestinationCharacter) {
    to = from;  // to the end of what was selected
  } else {
    to = [self _apxFrom:from to:destination back:back];
  }
  if (!to) return nil;
  if (confined) {
    NSTextRange *paragraph = [d textRangeForSelectionGranularity:NSTextSelectionGranularityParagraph enclosingLocation:from];
    if (apx_text_before(to, paragraph.location)) to = paragraph.location;
    if (paragraph && !apx_text_before(to, paragraph.endLocation) && !back) to = [self _apxLineEndOf:paragraph];
  }
  NSTextSelection *s;
  if (extending) {
    BOOL ahead = apx_text_before(anchor, to);
    s = [[NSTextSelection alloc] initWithRange:ahead ? apx_text_range(anchor, to) : apx_text_range(to, anchor)
                                      affinity:ahead ? NSTextSelectionAffinityUpstream : NSTextSelectionAffinityDownstream granularity:selection.granularity];
    s->_anchor = anchor;
  } else {
    s = [[NSTextSelection alloc] initWithLocation:to affinity:NSTextSelectionAffinityDownstream];
  }
  if (stands) s.anchorPositionOffset = x, s->_hasX = YES;
  return s;
}
- (id<NSTextLocation>)_apxLineEndOf:(NSTextRange *)paragraph {  // before its line end
  id<NSTextLocation> last = [_textSelectionDataSource locationFromLocation:paragraph.endLocation withOffset:-1];
  if (!last || apx_text_before(last, paragraph.location)) return paragraph.endLocation;
  __block BOOL breaks = NO;
  [_textSelectionDataSource enumerateSubstringsFromLocation:last options:NSStringEnumerationByComposedCharacterSequences
                                                 usingBlock:^(NSString *s, NSTextRange *r, NSTextRange *around, BOOL *stop) {
    breaks = s.length && [NSCharacterSet.newlineCharacterSet characterIsMember:[s characterAtIndex:0]];
    *stop = YES;
  }];
  return breaks ? last : paragraph.endLocation;
}

- (id<NSTextLocation>)_apxAt:(CGPoint)point container:(id<NSTextLocation>)container {
  id<NSTextSelectionDataSource> d = _textSelectionDataSource;
  if ([d respondsToSelector:@selector(convertInteractionPoint:toContainerAtLocation:)]) point = [d convertInteractionPoint:point toContainerAtLocation:container];
  NSTextRange *line = [d lineFragmentRangeForPoint:point inContainerAtLocation:container];
  return line ? [self _apxNearest:point line:line] : nil;
}
- (NSArray<NSTextSelection *> *)textSelectionsInteractingAtPoint:(CGPoint)point inContainerAtLocation:(id<NSTextLocation>)container
                                                         anchors:(NSArray<NSTextSelection *> *)anchors modifiers:(NSTextSelectionNavigationModifier)modifiers
                                                       selecting:(BOOL)selecting bounds:(CGRect)bounds {
  id<NSTextLocation> at = [self _apxAt:point container:container];
  if (!at) return @[];
  NSTextSelection *anchor = anchors.lastObject;
  if (!anchor.textRanges.count || !(selecting || modifiers & NSTextSelectionNavigationModifierExtend)) {
    NSTextSelection *s = [[NSTextSelection alloc] initWithLocation:at affinity:NSTextSelectionAffinityDownstream];
    s->_anchor = at;
    BOOL more = modifiers & NSTextSelectionNavigationModifierMultiple && _allowsNonContiguousRanges;
    return more ? [anchors ?: @[] arrayByAddingObject:s] : @[ s ];
  }
  // From the end that stays to the point; by words or paragraphs when that is how it was begun.
  NSTextRange *had = apx_text_range(anchor.textRanges.firstObject.location, anchor.textRanges.lastObject.endLocation);
  id<NSTextLocation> fixed = anchor->_anchor ?: had.location;
  NSTextRange *start = selecting && anchor.granularity != NSTextSelectionGranularityCharacter ? had : [[NSTextRange alloc] initWithLocation:fixed];
  NSTextRange *here = anchor.granularity == NSTextSelectionGranularityCharacter ? nil
      : [_textSelectionDataSource textRangeForSelectionGranularity:anchor.granularity enclosingLocation:at];
  NSTextRange *range = [start textRangeByFormingUnionWithTextRange:here ?: [[NSTextRange alloc] initWithLocation:at]];
  NSTextSelection *s = [[NSTextSelection alloc] initWithRange:range affinity:apx_text_before(at, fixed) ? NSTextSelectionAffinityDownstream : NSTextSelectionAffinityUpstream
                                                  granularity:anchor.granularity];
  s->_anchor = fixed;
  return anchors.count > 1 && _allowsNonContiguousRanges ? [[anchors subarrayWithRange:NSMakeRange(0, anchors.count - 1)] arrayByAddingObject:s] : @[ s ];
}
- (NSTextSelection *)textSelectionForSelectionGranularity:(NSTextSelectionGranularity)granularity enclosingTextSelection:(NSTextSelection *)selection {
  id<NSTextSelectionDataSource> d = _textSelectionDataSource;
  NSMutableArray *ranges = [NSMutableArray array];
  for (NSTextRange *r in selection.textRanges) {
    NSTextRange *a = [d textRangeForSelectionGranularity:granularity enclosingLocation:r.location] ?: r, *b = a;
    id<NSTextLocation> last = r.isEmpty ? nil : [d locationFromLocation:r.endLocation withOffset:-1];
    if (last) b = [d textRangeForSelectionGranularity:granularity enclosingLocation:last] ?: r;
    [ranges addObject:[a textRangeByFormingUnionWithTextRange:b]];
  }
  return [[NSTextSelection alloc] initWithRanges:ranges affinity:selection.affinity granularity:granularity];
}
- (NSTextSelection *)textSelectionForSelectionGranularity:(NSTextSelectionGranularity)granularity enclosingPoint:(CGPoint)point
                                    inContainerAtLocation:(id<NSTextLocation>)container {
  id<NSTextSelectionDataSource> d = _textSelectionDataSource;
  id<NSTextLocation> at = [self _apxAt:point container:container];
  if (!at) return nil;
  // The letter under the point, which the caret nearest to it may stand behind.
  if (granularity != NSTextSelectionGranularityCharacter && [self _apxXOf:at] > point.x) {
    id<NSTextLocation> before = [d locationFromLocation:at withOffset:-1];
    NSTextRange *line = [d textRangeForSelectionGranularity:NSTextSelectionGranularityLine enclosingLocation:at];
    if (before && [line containsLocation:before]) at = before;
  }
  NSTextRange *r = granularity == NSTextSelectionGranularityCharacter ? [[NSTextRange alloc] initWithLocation:at]
                                                                      : [d textRangeForSelectionGranularity:granularity enclosingLocation:at];
  if (!r) return nil;
  NSTextSelection *s = [[NSTextSelection alloc] initWithRange:r affinity:NSTextSelectionAffinityDownstream granularity:granularity];
  s->_anchor = r.location;
  return s;
}
- (id<NSTextLocation>)resolvedInsertionLocationForTextSelection:(NSTextSelection *)selection
                                               writingDirection:(NSTextSelectionNavigationWritingDirection)direction {
  id<NSTextLocation> first = selection.textRanges.firstObject.location, second = selection.secondarySelectionLocation;
  if (!second || !first) return first;
  return [_textSelectionDataSource baseWritingDirectionAtLocation:first] == direction ? first : second;
}
- (NSArray<NSTextRange *> *)deletionRangesForTextSelection:(NSTextSelection *)selection direction:(Direction)direction destination:(Destination)destination
                                       allowsDecomposition:(BOOL)decomposes {
  NSMutableArray *ranges = [NSMutableArray array];
  for (NSTextRange *r in selection.textRanges) if (!r.isEmpty) [ranges addObject:r];
  if (ranges.count || !selection.textRanges.count) return ranges;
  NSTextSelection *s = [self destinationSelectionForTextSelection:selection direction:direction destination:destination extending:YES confined:NO];
  for (NSTextRange *r in s.textRanges) if (!r.isEmpty) [ranges addObject:r];
  return ranges;
}
@end
