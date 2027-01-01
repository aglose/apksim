// TextKit 2: ranges, elements, layout, segments, lists and selection by themselves, and a UITextView with them.
#import <UIKit/UIKit.h>
#define CHECK(ok, what, ...) NSLog(@"%s " what, (ok) ? "ok" : "FAIL", ##__VA_ARGS__)

static NSString *const kText = @"The quick brown fox jumps over the lazy dog, and then it sleeps under a tree for a while.\n"
                                "Second one.\n\nFourth, which is again long enough for two lines at this width, or three.\n";
static NSAttributedString *styled(NSString *text) {
  NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
  p.lineSpacing = 3, p.paragraphSpacing = 7, p.paragraphSpacingBefore = 4, p.firstLineHeadIndent = 12, p.headIndent = 5;
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:text attributes:@{
    NSFontAttributeName : [UIFont systemFontOfSize:17], NSParagraphStyleAttributeName : p}];
  if (text.length > 20) [s addAttribute:NSFontAttributeName value:[UIFont boldSystemFontOfSize:24] range:NSMakeRange(4, 5)];
  return s;
}

// A text with a layout manager of each kind.
@interface Both : NSObject
@property NSTextContentStorage *content;
@property NSTextLayoutManager *layout;
@property NSTextStorage *oldText;
@property NSLayoutManager *old;
@property NSTextContainer *box;
@end
@implementation Both
+ (Both *)of:(NSAttributedString *)text width:(CGFloat)width around:(NSArray<UIBezierPath *> *)paths {
  Both *b = [Both new];
  b.content = [NSTextContentStorage new];
  b.layout = [NSTextLayoutManager new];
  [b.content addTextLayoutManager:b.layout];
  b.layout.textContainer = [[NSTextContainer alloc] initWithSize:CGSizeMake(width, 0)];
  b.layout.textContainer.exclusionPaths = paths ?: @[];
  b.content.attributedString = text;
  b.box = [[NSTextContainer alloc] initWithSize:CGSizeMake(width, CGFLOAT_MAX)];
  b.box.exclusionPaths = paths ?: @[];
  b.old = [NSLayoutManager new];
  [b.old addTextContainer:b.box];
  b.oldText = [[NSTextStorage alloc] initWithAttributedString:text];
  [b.oldText addLayoutManager:b.old];
  return b;
}
- (NSTextRange *)range:(NSUInteger)start :(NSUInteger)length {
  id<NSTextLocation> from = [_content locationFromLocation:_content.documentRange.location withOffset:start];
  return [[NSTextRange alloc] initWithLocation:from endLocation:[_content locationFromLocation:from withOffset:length]];
}
- (NSRange)plain:(NSTextRange *)r {
  NSInteger from = [_content offsetFromLocation:_content.documentRange.location toLocation:r.location];
  return NSMakeRange(from, [_content offsetFromLocation:r.location toLocation:r.endLocation]);
}
- (NSArray<NSTextLayoutFragment *> *)fragments {
  NSMutableArray *all = [NSMutableArray array];
  [_layout enumerateTextLayoutFragmentsFromLocation:nil options:NSTextLayoutFragmentEnumerationOptionsEnsuresLayout | NSTextLayoutFragmentEnumerationOptionsEnsuresExtraLineFragment
                                         usingBlock:^BOOL(NSTextLayoutFragment *f) { [all addObject:f]; return YES; }];
  return all;
}
// The lines are the same ones in the same places.
- (void)compare:(NSString *)what {
  NSMutableArray<NSString *> *new = [NSMutableArray array], *was = [NSMutableArray array];
  for (NSTextLayoutFragment *f in self.fragments) {
    NSUInteger start = [self plain:f.rangeInElement].location;
    for (NSTextLineFragment *l in f.textLineFragments) {
      if (!l.characterRange.length) continue;
      CGRect r = CGRectOffset(l.typographicBounds, f.layoutFragmentFrame.origin.x, f.layoutFragmentFrame.origin.y);
      [new addObject:[NSString stringWithFormat:@"%lu+%lu y%.1f h%.1f", start + l.characterRange.location, l.characterRange.length, r.origin.y, r.size.height]];
    }
  }
  [_old enumerateLineFragmentsForGlyphRange:[_old glyphRangeForTextContainer:_box]
                                 usingBlock:^(CGRect rect, CGRect used, NSTextContainer *c, NSRange glyphs, BOOL *stop) {
    NSRange r = [self->_old characterRangeForGlyphRange:glyphs actualGlyphRange:NULL];
    [was addObject:[NSString stringWithFormat:@"%lu+%lu y%.1f h%.1f", r.location, r.length, used.origin.y, used.size.height]];
  }];
  CHECK([new isEqual:was], "the lines of %@: %@ against %@", what, [new componentsJoinedByString:@", "], [was componentsJoinedByString:@", "]);
}
@end

@interface Yellow : NSTextLayoutFragment
@end
@implementation Yellow
- (void)drawAtPoint:(CGPoint)point inContext:(CGContextRef)c {
  CGContextSaveGState(c);
  CGContextSetRGBFillColor(c, 1, 220 / 255., 0, 1);
  CGContextFillRect(c, CGRectMake(point.x, point.y, self.textLayoutManager.textContainer.size.width, self.layoutFragmentFrame.size.height));
  CGContextRestoreGState(c);
  [super drawAtPoint:point inContext:c];
}
@end
@interface Chip : NSTextAttachmentViewProvider
@end
@implementation Chip
- (void)loadView {
  self.tracksTextAttachmentViewBounds = YES;
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  __block int n = 0;
  __weak UIButton *weak = b;
  [b setTitle:@"chip 0" forState:UIControlStateNormal];
  [b addAction:[UIAction actionWithTitle:@"" image:nil identifier:nil handler:^(UIAction *a) {
    [weak setTitle:[NSString stringWithFormat:@"chip %d", ++n] forState:UIControlStateNormal];
  }] forControlEvents:UIControlEventTouchUpInside];
  self.view = b;
}
- (CGRect)attachmentBoundsForAttributes:(NSDictionary *)a location:(id<NSTextLocation>)l textContainer:(NSTextContainer *)c
                   proposedLineFragment:(CGRect)line position:(CGPoint)p {
  return CGRectMake(0, -8, 80, 30);
}
@end

@interface Delegate : NSObject <NSTextLayoutManagerDelegate, NSTextContentStorageDelegate, NSTextViewportLayoutControllerDelegate>
@property NSMutableArray<NSString *> *seen;
@property CGRect bounds;
@end
@implementation Delegate
- (NSTextLayoutFragment *)textLayoutManager:(NSTextLayoutManager *)m textLayoutFragmentForLocation:(id<NSTextLocation>)l inTextElement:(NSTextElement *)e {
  BOOL marked = [((NSTextParagraph *)e).attributedString.string hasPrefix:@"!"];
  return [[marked ? Yellow.class : NSTextLayoutFragment.class alloc] initWithTextElement:e range:e.elementRange];
}
- (NSTextParagraph *)textContentStorage:(NSTextContentStorage *)s textParagraphWithRange:(NSRange)r {
  NSAttributedString *own = [s.attributedString attributedSubstringFromRange:r];
  if (![own.string hasPrefix:@"Second"]) return nil;
  NSMutableAttributedString *big = [own mutableCopy];
  [big addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:40] range:NSMakeRange(0, r.length)];
  return [[NSTextParagraph alloc] initWithAttributedString:big];
}
- (BOOL)textContentManager:(NSTextContentManager *)m shouldEnumerateTextElement:(NSTextElement *)e options:(NSTextContentManagerEnumerationOptions)o {
  return ![((NSTextParagraph *)e).attributedString.string hasPrefix:@"Hidden"];
}
- (CGRect)viewportBoundsForTextViewportLayoutController:(NSTextViewportLayoutController *)c { return _bounds; }
- (void)textViewportLayoutControllerWillLayout:(NSTextViewportLayoutController *)c { _seen = [NSMutableArray array]; }
- (void)textViewportLayoutController:(NSTextViewportLayoutController *)c configureRenderingSurfaceForTextLayoutFragment:(NSTextLayoutFragment *)f {
  [_seen addObject:((NSTextParagraph *)f.textElement).attributedString.string];
}
@end

static void ranges(void) {
  Both *b = [Both of:styled(kText) width:200 around:nil];
  NSTextRange *all = b.content.documentRange, *r = [b range:4:5], *s = [b range:7:10], *none = [b range:4:0];
  CHECK([b plain:all].length == kText.length, "the document is as long as its text");
  CHECK([b plain:[r textRangeByIntersectingWithTextRange:s]].length == 2, "ranges meet");
  CHECK(NSEqualRanges([b plain:[r textRangeByFormingUnionWithTextRange:s]], NSMakeRange(4, 13)), "ranges join");
  CHECK([all containsRange:r] && ![r containsRange:s] && [r containsLocation:r.location] && ![r containsLocation:r.endLocation], "what is in a range");
  CHECK(none.empty && !r.empty && [r isEqualToTextRange:[b range:4:5]], "an empty range");
  CHECK([[NSTextRange alloc] initWithLocation:r.endLocation endLocation:r.location] == nil, "no range backwards");
  CHECK([b.content locationFromLocation:r.location withOffset:1000] == nil, "no place after the end");
  NSMutableArray *parts = [NSMutableArray array];
  [b.content enumerateTextElementsFromLocation:nil options:0 usingBlock:^BOOL(NSTextElement *e) {
    NSTextParagraph *p = (NSTextParagraph *)e;
    [parts addObject:[NSString stringWithFormat:@"%lu+%lu/%lu", [b plain:p.elementRange].location, [b plain:p.paragraphContentRange].length, [b plain:p.paragraphSeparatorRange].length]];
    return YES;
  }];
  CHECK([[parts componentsJoinedByString:@" "] isEqual:@"0+89/1 90+11/1 102+0/1 103+73/1"], "the paragraphs: %@", [parts componentsJoinedByString:@" "]);
  parts = [NSMutableArray array];
  [b.content enumerateTextElementsFromLocation:[b range:95:0].location options:NSTextContentManagerEnumerationOptionsReverse usingBlock:^BOOL(NSTextElement *e) {
    [parts addObject:@([b plain:e.elementRange].location).stringValue];
    return YES;
  }];
  CHECK([[parts componentsJoinedByString:@" "] hasSuffix:@"0"] && parts.count <= 2, "backwards: %@", [parts componentsJoinedByString:@" "]);
}
static void layout(void) {
  Both *b = [Both of:styled(kText) width:200 around:nil];
  [b compare:@"a text"];
  CGRect used = b.layout.usageBoundsForTextContainer, was = [b.old usedRectForTextContainer:b.box];
  CHECK(fabs(CGRectGetMaxY(used) - CGRectGetMaxY(was)) < 0.6, "how high it is: %.1f, %.1f", CGRectGetMaxY(used), CGRectGetMaxY(was));
  UIBezierPath *hole = [UIBezierPath bezierPathWithRect:CGRectMake(110, 30, 90, 70)];
  [[Both of:styled(kText) width:200 around:@[ hole ]] compare:@"a text around a hole"];
  // An edit in the middle, told to both.
  NSUInteger before = b.fragments.count;
  [b.content performEditingTransactionUsingBlock:^{
    [b.content.textStorage replaceCharactersInRange:NSMakeRange(94, 2) withString:@"XX and very many more words\nand a line"];
  }];
  [b.oldText replaceCharactersInRange:NSMakeRange(94, 2) withString:@"XX and very many more words\nand a line"];
  CHECK(b.fragments.count == before + 1, "one fragment more");
  [b compare:@"an edited text"];
  b.layout.textContainer.size = CGSizeMake(150, 0), b.box.size = CGSizeMake(150, CGFLOAT_MAX);
  [b compare:@"a narrower text"];
  [b.layout replaceContentsInRange:[b range:0:4] withAttributedString:styled(@"A ")];
  CHECK([b.content.attributedString.string hasPrefix:@"A quick"], "contents replaced");
  // Where things are.
  NSTextLayoutFragment *f = [b.layout textLayoutFragmentForLocation:[b range:92:0].location];
  CHECK([b plain:f.rangeInElement].location == 88, "the fragment at a place: %lu", [b plain:f.rangeInElement].location);
  CHECK([b.layout textLayoutFragmentForPosition:CGPointMake(20, CGRectGetMidY(f.layoutFragmentFrame))] == f, "the fragment at a point");
  NSTextLineFragment *line = [f textLineFragmentForVerticalOffset:2 requiresExactMatch:NO];
  CGPoint at = [line locationForCharacterAtIndex:line.characterRange.location + 3];
  CHECK([line characterIndexForPoint:CGPointMake(at.x + 2, at.y)] == (NSInteger)line.characterRange.location + 3, "the character at a point");
}
static void segments(void) {
  Both *b = [Both of:styled(kText) width:200 around:nil];
  NSMutableArray<NSValue *> *all = [NSMutableArray array];
  __block NSUInteger characters = 0;
  [b.layout enumerateTextSegmentsInRange:[b range:10:60] type:NSTextLayoutManagerSegmentTypeStandard options:0
                              usingBlock:^BOOL(NSTextRange *r, CGRect frame, CGFloat baseline, NSTextContainer *c) {
    [all addObject:@(frame)];
    characters += [b plain:r].length;
    return YES;
  }];
  CHECK(characters == 60 && all.count >= 3, "%lu segments with %lu characters", all.count, characters);
  CGRect one = [b.old boundingRectForGlyphRange:NSMakeRange(10, 1) inTextContainer:b.box];
  CHECK(fabs(all[0].CGRectValue.origin.x - one.origin.x) < 0.6, "the first starts at its character: %.1f %.1f", all[0].CGRectValue.origin.x, one.origin.x);
  __block CGRect caret = CGRectNull;
  [b.layout enumerateTextSegmentsInRange:[b range:10:0] type:NSTextLayoutManagerSegmentTypeStandard options:0
                              usingBlock:^BOOL(NSTextRange *r, CGRect frame, CGFloat baseline, NSTextContainer *c) { caret = frame; return NO; }];
  CHECK(caret.size.width == 0 && fabs(caret.origin.x - one.origin.x) < 0.6, "an empty range has a segment");
}
static void selection(void) {
  Both *b = [Both of:styled(kText) width:200 around:nil];
  NSTextSelectionNavigation *n = b.layout.textSelectionNavigation;
  NSTextSelection *at = [[NSTextSelection alloc] initWithLocation:[b range:6:0].location affinity:NSTextSelectionAffinityDownstream];
  NSRange (^go)(NSTextSelectionNavigationDirection, NSTextSelectionNavigationDestination, BOOL) = ^(NSTextSelectionNavigationDirection d, NSTextSelectionNavigationDestination to, BOOL extend) {
    return [b plain:[n destinationSelectionForTextSelection:at direction:d destination:to extending:extend confined:NO].textRanges.firstObject];
  };
  CHECK(NSEqualRanges(go(0, NSTextSelectionNavigationDestinationCharacter, NO), NSMakeRange(7, 0)), "a character on");
  CHECK(NSEqualRanges(go(1, NSTextSelectionNavigationDestinationCharacter, YES), NSMakeRange(5, 1)), "a character back is chosen");
  CHECK(NSEqualRanges(go(0, NSTextSelectionNavigationDestinationWord, NO), NSMakeRange(9, 0)), "the end of the word: %@", NSStringFromRange(go(0, NSTextSelectionNavigationDestinationWord, NO)));
  CHECK(NSEqualRanges(go(1, NSTextSelectionNavigationDestinationWord, NO), NSMakeRange(4, 0)), "the start of the word");
  CHECK(NSEqualRanges(go(0, NSTextSelectionNavigationDestinationParagraph, YES), NSMakeRange(6, 84)), "the end of the paragraph: %@", NSStringFromRange(go(0, NSTextSelectionNavigationDestinationParagraph, YES)));
  CHECK(NSEqualRanges(go(0, NSTextSelectionNavigationDestinationDocument, YES), NSMakeRange(6, kText.length - 6)), "the end of the text");
  NSUInteger down = go(NSTextSelectionNavigationDirectionDown, NSTextSelectionNavigationDestinationCharacter, NO).location;
  NSRange second;
  [b.old lineFragmentRectForGlyphAtIndex:6 effectiveRange:&second];
  CHECK(down >= NSMaxRange(second), "a line down is %lu", down);
  NSTextSelection *word = [n textSelectionForSelectionGranularity:NSTextSelectionGranularityWord enclosingTextSelection:at];
  CHECK(NSEqualRanges([b plain:word.textRanges[0]], NSMakeRange(4, 5)), "the word around");
  CGRect glyph = [b.old boundingRectForGlyphRange:NSMakeRange(12, 1) inTextContainer:b.box];
  NSTextSelection *tapped = [n textSelectionsInteractingAtPoint:CGPointMake(CGRectGetMinX(glyph) + 1, CGRectGetMidY(glyph)) inContainerAtLocation:b.content.documentRange.location
                                                        anchors:@[] modifiers:0 selecting:NO bounds:CGRectZero].firstObject;
  CHECK([b plain:tapped.textRanges[0]].location == 12, "a tap: %@", NSStringFromRange([b plain:tapped.textRanges[0]]));
  NSArray<NSTextRange *> *gone = [n deletionRangesForTextSelection:at direction:NSTextSelectionNavigationDirectionBackward destination:NSTextSelectionNavigationDestinationCharacter allowsDecomposition:NO];
  CHECK(NSEqualRanges([b plain:gone.firstObject], NSMakeRange(5, 1)), "what delete takes");
}
static void lists(void) {
  NSTextList *roman = [[NSTextList alloc] initWithMarkerFormat:NSTextListMarkerLowercaseRoman options:0 startingItemNumber:1];
  NSTextList *letters = [[NSTextList alloc] initWithMarkerFormat:[NSTextListMarkerUppercaseAlpha stringByAppendingString:@")"] options:0 startingItemNumber:1];
  CHECK([[roman markerForItemNumber:14] isEqual:@"xiv"] && [[letters markerForItemNumber:28] isEqual:@"AB)"], "markers: %@ %@", [roman markerForItemNumber:14], [letters markerForItemNumber:28]);
  CHECK(roman.ordered && ![[NSTextList alloc] initWithMarkerFormat:NSTextListMarkerDisc options:0].ordered, "in order or not");
  NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
  p.textLists = @[ roman ];
  NSAttributedString *text = [[NSAttributedString alloc] initWithString:@"one\ntwo\nthree\n" attributes:@{NSParagraphStyleAttributeName : p, NSFontAttributeName : [UIFont systemFontOfSize:17]}];
  CHECK([text itemNumberInTextList:roman atIndex:9] == 3 && NSEqualRanges([text rangeOfTextList:roman atIndex:5], NSMakeRange(0, 14)), "the third item");
  Both *b = [Both of:text width:200 around:nil];
  NSMutableArray *items = [NSMutableArray array];
  [b.content enumerateTextElementsFromLocation:nil options:0 usingBlock:^BOOL(NSTextElement *e) {
    [items addObject:[NSString stringWithFormat:@"%@ %@", NSStringFromClass(e.class), [e isKindOfClass:NSTextListElement.class] ? ((NSTextListElement *)e).contents.string : @"-"]];
    return YES;
  }];
  CHECK(items.count == 3 && [items[1] hasPrefix:@"NSTextListElement two"], "elements of a list: %@", [items componentsJoinedByString:@","]);
}
static void told(void) {
  Delegate *d = [Delegate new];
  NSAttributedString *text = styled(@"First\nSecond\nHidden\n!Fourth\nFifth\nSixth\nSeventh");
  Both *b = [Both of:styled(@"") width:300 around:nil];
  b.content.delegate = d, b.layout.delegate = d;
  b.content.attributedString = text;
  NSArray<NSTextLayoutFragment *> *all = b.fragments;
  CHECK(all.count == 6, "a paragraph is left out: %lu", all.count);
  CHECK(all.count > 2 && all[1].layoutFragmentFrame.size.height > 40, "a paragraph shows in its own way");
  CHECK(all.count > 2 && [all[2] isKindOfClass:Yellow.class], "a fragment of the app's");
  NSTextViewportLayoutController *v = b.layout.textViewportLayoutController;
  v.delegate = d;
  d.bounds = CGRectMake(0, 0, 300, 40);
  [v layoutViewport];
  CHECK(d.seen.count >= 2 && d.seen.count < 5 && [d.seen[0] hasPrefix:@"First"], "in the viewport: %@", [d.seen componentsJoinedByString:@","]);
  // The colour of a rendering attribute is not in the text, and counts for nothing in its layout.
  [b.layout addRenderingAttribute:NSForegroundColorAttributeName value:UIColor.redColor forTextRange:[b range:0:3]];
  __block NSRange red = {0, 0};
  [b.layout enumerateRenderingAttributesFromLocation:b.content.documentRange.location reverse:NO usingBlock:^BOOL(NSTextLayoutManager *m, NSDictionary *a, NSTextRange *r) {
    if (a[NSForegroundColorAttributeName]) red = [b plain:r];
    return YES;
  }];
  CHECK(NSEqualRanges(red, NSMakeRange(0, 3)) && ![b.content.attributedString attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL], "a rendering attribute");
}
static void views(void) {
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)];
  v.text = @"abc\ndef";
  NSTextLayoutManager *m = v.textLayoutManager;
  CHECK(m && m.textContainer == v.textContainer && v.textContainer.textLayoutManager == m, "a text view has a text layout manager");
  CHECK([((NSTextContentStorage *)m.textContentManager).attributedString.string isEqual:@"abc\ndef"], "over the same text");
  CHECK(v.layoutManager && !v.textLayoutManager, "and none once the old one was asked for");
  CHECK([UITextView textViewUsingTextLayoutManager:NO].textLayoutManager == nil && [UITextView textViewUsingTextLayoutManager:YES].textLayoutManager, "as it is made");
  Both *b = [Both of:styled(kText) width:200 around:nil];
  UITextView *own = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 200, 200) textContainer:b.layout.textContainer];
  CHECK(own.textLayoutManager == b.layout && [own.text isEqual:kText], "a text view for a container with one");
  own.text = @"other";
  CHECK([b.content.attributedString.string isEqual:@"other"], "whose text it changes");
}


// The caret and the selection of a text view stand where the app's fragments are.
@interface Low : NSTextLayoutFragment
@end
@implementation Low
- (CGFloat)topMargin { return super.topMargin + 40; }
@end
@interface Lowering : NSObject <NSTextLayoutManagerDelegate, NSTextContentManagerDelegate>
@property BOOL lowers;
@end
@implementation Lowering
- (NSTextLayoutFragment *)textLayoutManager:(NSTextLayoutManager *)m textLayoutFragmentForLocation:(id<NSTextLocation>)l inTextElement:(NSTextElement *)e {
  BOOL marked = _lowers && [((NSTextParagraph *)e).attributedString.string hasPrefix:@"!"];
  return [[marked ? Low.class : NSTextLayoutFragment.class alloc] initWithTextElement:e range:e.elementRange];
}
@end
@interface Hiding : NSObject <NSTextContentStorageDelegate>
@property BOOL shows;  // nothing is left out
@end
@implementation Hiding
- (BOOL)textContentManager:(NSTextContentManager *)m shouldEnumerateTextElement:(NSTextElement *)e options:(NSTextContentManagerEnumerationOptions)o {
  return _shows || ![((NSTextParagraph *)e).attributedString.string hasPrefix:@"!"];
}
@end
static CGRect caret(UITextView *v, NSInteger at) { return [v caretRectForPosition:[v positionFromPosition:v.beginningOfDocument offset:at]]; }
static CGRect chosen(UITextView *v, NSInteger from, NSInteger to) {
  CGRect all = CGRectNull;
  UITextRange *r = [v textRangeFromPosition:[v positionFromPosition:v.beginningOfDocument offset:from] toPosition:[v positionFromPosition:v.beginningOfDocument offset:to]];
  for (UITextSelectionRect *s in [v selectionRectsForRange:r]) all = CGRectUnion(all, s.rect);
  return all;
}
static NSInteger nearest(UITextView *v, CGFloat x, CGFloat y) { return [v offsetFromPosition:v.beginningOfDocument toPosition:[v closestPositionToPoint:CGPointMake(x, y)]]; }
static BOOL alike(CGRect a, CGRect b) { return CGRectEqualToRect(a, b) || (fabs(a.origin.x - b.origin.x) < 0.1 && fabs(a.origin.y - b.origin.y) < 0.1 && fabs(a.size.width - b.size.width) < 0.1 && fabs(a.size.height - b.size.height) < 0.1); }
static void places(void) {
  NSString *text = @"one two\n!three four five six seven eight nine ten eleven\nthe end\n";
  NSInteger n = (NSInteger)text.length, end = (NSInteger)[text rangeOfString:@"the end"].location;
  UITextView *plain = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 200, 300)], *v = [[UITextView alloc] initWithFrame:plain.frame];
  plain.attributedText = v.attributedText = styled(text);
  Lowering *d = [Lowering new];
  v.textLayoutManager.delegate = d;
  int wrong = 0;
  for (NSInteger i = 0; i <= n; i++) wrong += !alike(caret(plain, i), caret(v, i)) || !alike(chosen(plain, i / 2, i), chosen(v, i / 2, i));
  for (int y = -10; y < 200; y += 7) for (int x = -5; x < 210; x += 23) wrong += nearest(plain, x, y) != nearest(v, x, y);
  CHECK(!wrong && fabs(plain.contentSize.height - v.contentSize.height) < 0.6, "fragments as they are give the same places: %d others, %@ %@", wrong, NSStringFromCGSize(plain.contentSize), NSStringFromCGSize(v.contentSize));
  d.lowers = YES;
  [v.textLayoutManager invalidateLayoutForRange:v.textLayoutManager.documentRange];
  CHECK(alike(caret(v, 3), caret(plain, 3)), "above a lower one");
  CHECK(alike(caret(v, end + 2), CGRectOffset(caret(plain, end + 2), 0, 40)) && alike(caret(v, 9), CGRectOffset(caret(plain, 9), 0, 40)), "in and below it: %@ %@", NSStringFromCGRect(caret(v, end + 2)), NSStringFromCGRect(caret(plain, end + 2)));
  CHECK(alike(chosen(v, 9, 12), CGRectOffset(chosen(plain, 9, 12), 0, 40)), "a selection in it");
  CGRect at = caret(v, end + 4);
  CHECK(nearest(v, at.origin.x + 1, CGRectGetMidY(at)) == end + 4, "the letter under a finger");
  CHECK(fabs(v.contentSize.height - plain.contentSize.height - 40) < 0.6, "the content is higher");
  [v.textStorage insertAttributedString:styled(@"new\n") atIndex:0];
  CHECK(caret(v, end + 4).origin.y > caret(plain, end).origin.y + 45, "after an edit");
  UITextView *folded = [[UITextView alloc] initWithFrame:plain.frame];
  folded.attributedText = styled(text);
  Hiding *h = [Hiding new];
  folded.textLayoutManager.textContentManager.delegate = h;
  [folded.textLayoutManager invalidateLayoutForRange:folded.textLayoutManager.documentRange];
  CHECK(caret(folded, end).origin.y < caret(plain, end).origin.y - 20 && folded.contentSize.height < plain.contentSize.height - 20, "a paragraph that is left out takes no room");
  CHECK(alike(caret(folded, 12), caret(folded, end)), "a place in it is that of what comes after it");
}
// A view that does not scroll is as high as its text, however the app lays that out and whenever that changes.
static void fitted(UIView *host) {
  for (NSNumber *width in @[@320, @110]) {  // the text fits, and is wrapped
    UITextView *v = [UITextView new], *plain = [UITextView new];
    Hiding *h = [Hiding new];
    for (UITextView *one in @[v, plain]) {
      one.scrollEnabled = NO, one.translatesAutoresizingMaskIntoConstraints = NO;
      one.attributedText = styled(@"one two three four\n!five six seven eight\nthe end");
      [host addSubview:one];
      [NSLayoutConstraint activateConstraints:@[[one.topAnchor constraintEqualToAnchor:host.topAnchor], [one.leadingAnchor constraintEqualToAnchor:host.leadingAnchor], [one.widthAnchor constraintEqualToConstant:width.doubleValue]]];
    }
    v.textLayoutManager.textContentManager.delegate = h;
    [host layoutIfNeeded];
    CGFloat folded = v.frame.size.height, whole = plain.frame.size.height;
    CHECK(folded < whole - 10 && fabs(folded - v.contentSize.height) < 0.6, "%@ wide without a paragraph: %g high, its content %g, all of it %g", width, folded, v.contentSize.height, whole);
    h.shows = YES;
    [v.textLayoutManager invalidateLayoutForRange:v.textLayoutManager.documentRange];
    [host layoutIfNeeded];
    CHECK(fabs(v.frame.size.height - whole) < 1.1, "unfolded: %g", v.frame.size.height);
    h.shows = NO;
    [v.textLayoutManager invalidateLayoutForRange:v.textLayoutManager.documentRange];
    [host layoutIfNeeded];
    CHECK(fabs(v.frame.size.height - folded) < 0.6, "and folded again: %g", v.frame.size.height);
    v.attributedText = styled(@"!nothing\n!of this");
    [host layoutIfNeeded];
    CHECK(fabs(v.frame.size.height - v.contentSize.height) < 0.6 && v.contentSize.height < folded - 20, "all of it left out: %g, %g", v.frame.size.height, v.contentSize.height);
    [v removeFromSuperview], [plain removeFromSuperview];
  }
  // Another width, in which the lines that show stay as they are.
  UITextView *v = [UITextView new];
  Hiding *h = [Hiding new];
  v.scrollEnabled = NO, v.translatesAutoresizingMaskIntoConstraints = NO;
  v.attributedText = styled(@"one\n!two three four five six seven eight\nend");
  v.textLayoutManager.textContentManager.delegate = h;
  [host addSubview:v];
  NSLayoutConstraint *wide = [v.widthAnchor constraintEqualToConstant:120];
  [NSLayoutConstraint activateConstraints:@[[v.topAnchor constraintEqualToAnchor:host.topAnchor], [v.leadingAnchor constraintEqualToAnchor:host.leadingAnchor], wide]];
  [host layoutIfNeeded];
  CGFloat first = v.frame.size.height;
  for (NSNumber *width in @[@330, @110, @340]) {  // the text that is left out would be in one line, in several, in one
    wide.constant = width.doubleValue;
    [host layoutIfNeeded];
    CHECK(!h.shows && fabs(v.frame.size.height - first) < 0.6 && fabs(first - v.contentSize.height) < 0.6, "%@ wide: %g high as before, %g, its content %g", width, first, v.frame.size.height, v.contentSize.height);
  }
  [v removeFromSuperview];
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate {
  Delegate *_delegate;
}
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  UIViewController *c = self.window.rootViewController = [UIViewController new];
  c.view.backgroundColor = UIColor.whiteColor;
  [self.window makeKeyAndVisible];
  ranges(), layout(), segments(), selection(), lists(), told(), views(), places(), fitted(c.view);

  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(20, 160, 320, 300)];
  v.accessibilityLabel = @"text";
  v.isAccessibilityElement = NO;
  v.editable = NO;
  v.backgroundColor = [UIColor colorWithWhite:0.95 alpha:1];
  [NSTextAttachment registerTextAttachmentViewProviderClass:Chip.class forFileType:@"dev.apksim.chip"];
  NSMutableAttributedString *text = [styled(@"Look at this ") mutableCopy];
  [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:[[NSTextAttachment alloc] initWithData:[NSData data] ofType:@"dev.apksim.chip"]]];
  [text appendAttributedString:styled(@" in the text, which goes on for a line or two.\n!On a yellow ground\nThe end.")];
  v.attributedText = text;
  _delegate = [Delegate new];
  NSTextLayoutManager *m = v.textLayoutManager;
  m.delegate = _delegate;
  [m invalidateLayoutForRange:m.documentRange];
  NSTextRange *red = [[NSTextRange alloc] initWithLocation:m.documentRange.location endLocation:[m locationFromLocation:m.documentRange.location withOffset:12]];
  [m setRenderingAttributes:@{NSForegroundColorAttributeName : [UIColor colorWithRed:1 green:0 blue:0 alpha:1]} forTextRange:red];
  [c.view addSubview:v];
  UIButton *(^button)(NSString *, CGFloat, void (^)(void)) = ^(NSString *title, CGFloat x, void (^does)(void)) {
    UIButton *b = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *a) { does(); }]];
    b.frame = CGRectMake(x, 100, 120, 40);
    [c.view addSubview:b];
    return b;
  };
  button(@"more text", 20, ^{ [v.textStorage insertAttributedString:styled(@"A line before it.\n") atIndex:0]; });
  button(@"plain", 160, ^{ [m invalidateRenderingAttributesForTextRange:m.documentRange]; });
  UILabel *done = [[UILabel alloc] initWithFrame:CGRectMake(20, 60, 300, 30)];
  done.text = @"Layout done";
  [c.view addSubview:done];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
