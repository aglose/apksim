#import "Check.h"

@interface CTStorage
    : NSTextStorage  // the usual kind of app storage: its own backing, and a style applied as text is typed
@end
@implementation CTStorage {
  NSMutableAttributedString *_text;
}
- (instancetype)init {
  if ((self = [super init])) _text = [[NSMutableAttributedString alloc] init];
  return self;
}
- (NSString *)string { return _text.string; }
- (NSDictionary *)attributesAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range {
  return [_text attributesAtIndex:index effectiveRange:range];
}
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
  [self beginEditing];
  [_text replaceCharactersInRange:range withString:string];
  [self edited:NSTextStorageEditedCharacters | NSTextStorageEditedAttributes range:range
      changeInLength:(NSInteger)string.length - (NSInteger)range.length];
  [self endEditing];
}
- (void)setAttributes:(NSDictionary *)attributes range:(NSRange)range {
  [self beginEditing];
  [_text setAttributes:attributes range:range];
  [self edited:NSTextStorageEditedAttributes range:range changeInLength:0];
  [self endEditing];
}
- (void)processEditing {
  NSRange line = [_text.string lineRangeForRange:self.editedRange];
  [_text.string enumerateSubstringsInRange:line options:NSStringEnumerationByWords
                                usingBlock:^(NSString *word, NSRange range, NSRange enclosing, BOOL *stop) {
    [self addAttribute:NSForegroundColorAttributeName
                 value:[word isEqualToString:@"red"] ? UIColor.redColor : UIColor.blackColor range:range];
  }];
  [super processEditing];
}
@end

@interface CTStorageDelegate : NSObject <NSTextStorageDelegate, NSLayoutManagerDelegate>
@property (nonatomic, strong) NSMutableArray *calls;
@end
@implementation CTStorageDelegate
- (instancetype)init {
  if ((self = [super init])) _calls = [NSMutableArray array];
  return self;
}
- (void)textStorage:(NSTextStorage *)s
    willProcessEditing:(NSTextStorageEditActions)mask
                 range:(NSRange)r
        changeInLength:(NSInteger)d {
  [_calls addObject:[NSString stringWithFormat:@"will %lu %@ %ld", (unsigned long)mask, NSStringFromRange(r), (long)d]];
}
- (void)textStorage:(NSTextStorage *)s
    didProcessEditing:(NSTextStorageEditActions)mask
                range:(NSRange)r
       changeInLength:(NSInteger)d {
  [_calls addObject:[NSString stringWithFormat:@"did %lu %@ %ld", (unsigned long)mask, NSStringFromRange(r), (long)d]];
}
@end

// A bill: the prices end at one stop, a word is centred on another, and the points of a column stand below each other.
static void check_tabs(void) {
  NSMutableParagraphStyle *stops = [[NSMutableParagraphStyle alloc] init];
  NSDictionary *points = @{NSTabColumnTerminatorsAttributeName : [NSTextTab columnTerminatorsForLocale:nil]};
  stops.tabStops = @[
    [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentCenter location:100 options:@{}],
    [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentRight location:200 options:@{}],
    [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentRight location:250 options:points]
  ];
  NSDictionary *style = @{NSFontAttributeName : [UIFont systemFontOfSize:12], NSParagraphStyleAttributeName : stops};
  NSTextStorage *text = [[NSTextStorage alloc] initWithString:@"Tea\tcup\t2,50\t1.255\n" attributes:style];
  NSLayoutManager *manager = [[NSLayoutManager alloc] init];
  NSTextContainer *box = [[NSTextContainer alloc] initWithSize:CGSizeMake(300, CGFLOAT_MAX)];
  box.lineFragmentPadding = 0;
  [manager addTextContainer:box];
  [text addLayoutManager:manager];
  CGRect (^of)(NSString *) = ^(NSString *part) {
    return [manager boundingRectForGlyphRange:[text.string rangeOfString:part] inTextContainer:box];
  };
  NEAR(CGRectGetMinX(of(@"Tea")), 0);
  NEAR(CGRectGetMidX(of(@"cup")), 100);
  NEAR(CGRectGetMaxX(of(@"2,50")), 200);
  NEAR(CGRectGetMinX(of(@".255")), 250);
}

void check_textkit(void) {
  check_tabs();
  UIFont *font = [UIFont systemFontOfSize:17];
  NSDictionary *style = @{NSFontAttributeName : font};
  NSTextStorage *text = [[NSTextStorage alloc] initWithString:@"One two three four five six seven" attributes:style];
  NSLayoutManager *manager = [[NSLayoutManager alloc] init];
  NSTextContainer *box = [[NSTextContainer alloc] initWithSize:CGSizeMake(110, CGFLOAT_MAX)];
  NEAR(box.lineFragmentPadding, 5);
  CHECK(!box.widthTracksTextView && box.maximumNumberOfLines == 0);
  [manager addTextContainer:box];
  [text addLayoutManager:manager];
  CHECK(manager.textStorage == text && box.layoutManager == manager && text.layoutManagers.count == 1);
  CHECK(manager.numberOfGlyphs == text.length);
  [manager ensureLayoutForTextContainer:box];
  CGRect used = [manager usedRectForTextContainer:box];
  NSMutableArray *lines = [NSMutableArray array];
  [manager
      enumerateLineFragmentsForGlyphRange:NSMakeRange(0, manager.numberOfGlyphs)
                               usingBlock:^(CGRect rect, CGRect usedRect, NSTextContainer *c, NSRange r, BOOL *stop) {
                                 CHECK(c == box && rect.size.width == 110 && usedRect.size.width <= 110);
                                 [lines addObject:[text.string substringWithRange:r]];
                               }];
  SAME([lines componentsJoinedByString:@""], text.string);
  CHECK(lines.count >= 3 && lines.count <= 4);
  NEAR(used.size.height, lines.count * font.lineHeight);
  CHECK(used.size.width > 60 && used.size.width <= 110);
  NEAR(used.origin.x, 0);
  // A word's rectangle, and back from its middle to a character of it.
  NSRange word = [text.string rangeOfString:@"two"];
  CGRect r = [manager boundingRectForGlyphRange:word inTextContainer:box];
  NEAR(r.origin.x, 5 + [@"One " sizeWithAttributes:style].width);
  NEAR(r.size.width, [@"two" sizeWithAttributes:style].width);
  NEAR(r.origin.y, 0);
  CGFloat fraction = -1;
  NSUInteger at = [manager characterIndexForPoint:CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)) inTextContainer:box
         fractionOfDistanceBetweenInsertionPoints:&fraction];
  CHECK(NSLocationInRange(at, word) && fraction >= 0 && fraction <= 1);
  at = [manager characterIndexForPoint:CGPointMake(5000, 5000)
                               inTextContainer:box
      fractionOfDistanceBetweenInsertionPoints:&fraction];
  CHECK(at == text.length - 1 && fraction == 1);
  CHECK([manager glyphIndexForPoint:CGPointMake(0, 0) inTextContainer:box] == 0);
  NSRange line;
  CGRect second = [manager lineFragmentRectForGlyphAtIndex:[lines[0] length] effectiveRange:&line];
  RANGE(line, [lines[0] length], [lines[1] length]);
  NEAR(second.origin.y, font.lineHeight);
  CGPoint place = [manager locationForGlyphAtIndex:word.location];
  NEAR(place.x, r.origin.x);
  NEAR(place.y, font.ascender);
  RANGE([manager glyphRangeForBoundingRect:CGRectMake(0, 0, 110, font.lineHeight - 1) inTextContainer:box], 0,
        [lines[0] length]);
  // Truncated to one line.
  box.maximumNumberOfLines = 1;
  box.lineBreakMode = NSLineBreakByTruncatingTail;
  NEAR([manager usedRectForTextContainer:box].size.height, font.lineHeight);
  CHECK([manager truncatedGlyphRangeInLineFragmentForGlyphAtIndex:0].location != NSNotFound);
  box.maximumNumberOfLines = 0;
  box.lineBreakMode = NSLineBreakByWordWrapping;
  box.lineFragmentPadding = 0;
  NEAR([manager boundingRectForGlyphRange:NSMakeRange(0, 3) inTextContainer:box].origin.x, 0);
  // The empty line at the end.
  [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:style]];
  CHECK(manager.extraLineFragmentRect.size.height > 0 && manager.extraLineFragmentTextContainer == box);
  // Two containers: the text goes on in the second.
  [text setAttributedString:[[NSAttributedString alloc] initWithString:@"a\nb\nc\nd\ne" attributes:style]];
  box.size = CGSizeMake(110, font.lineHeight * 2 + 1);
  NSTextContainer *next = [[NSTextContainer alloc] initWithSize:CGSizeMake(110, 0)];
  [manager addTextContainer:next];
  RANGE([manager glyphRangeForTextContainer:box], 0, 4);
  RANGE([manager glyphRangeForTextContainer:next], 4, 5);
  CHECK([manager textContainerForGlyphAtIndex:5 effectiveRange:NULL] == next);
  NEAR([manager boundingRectForGlyphRange:NSMakeRange(4, 1) inTextContainer:next].origin.y, 0);

  // What the storage reports about its edits.
  CTStorageDelegate *d = [[CTStorageDelegate alloc] init];
  NSTextStorage *s = [[NSTextStorage alloc] initWithString:@"0123456789"];
  s.delegate = d;
  [s replaceCharactersInRange:NSMakeRange(2, 3) withString:@"x"];
  SAME(s.string, @"01x56789");
  SAME(([d.calls componentsJoinedByString:@", "]), @"will 2 {2, 1} -2, did 2 {2, 1} -2");
  [d.calls removeAllObjects];
  [s beginEditing];
  [s replaceCharactersInRange:NSMakeRange(0, 1) withString:@"abc"];
  [s addAttribute:NSFontAttributeName value:font range:NSMakeRange(5, 2)];
  CHECK(s.editedMask == (NSTextStorageEditedCharacters | NSTextStorageEditedAttributes));
  RANGE(s.editedRange, 0, 7);
  CHECK(s.changeInLength == 2 && !d.calls.count);
  [s endEditing];
  CHECK(d.calls.count == 2 && s.editedMask == 0);
  // An app's own storage.
  CTStorage *own = [[CTStorage alloc] init];
  [own replaceCharactersInRange:NSMakeRange(0, 0) withString:@"blue red blue"];
  SAME([own attribute:NSForegroundColorAttributeName atIndex:5 effectiveRange:NULL], UIColor.redColor);
  SAME([own attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL], UIColor.blackColor);
}

@interface CTDelegate : NSObject <UITextViewDelegate>
@property (nonatomic, strong) NSMutableArray *calls;
@property (nonatomic) BOOL refuses;
@end
@implementation CTDelegate
- (instancetype)init {
  if ((self = [super init])) _calls = [NSMutableArray array];
  return self;
}
- (NSString *)take {
  NSString *all = [_calls componentsJoinedByString:@" "];
  [_calls removeAllObjects];
  return all;
}
- (BOOL)textViewShouldBeginEditing:(UITextView *)v { return [_calls addObject:@"should-begin"], YES; }
- (void)textViewDidBeginEditing:(UITextView *)v { [_calls addObject:@"began"]; }
- (BOOL)textViewShouldEndEditing:(UITextView *)v { return [_calls addObject:@"should-end"], !_refuses; }
- (void)textViewDidEndEditing:(UITextView *)v { [_calls addObject:@"ended"]; }
- (BOOL)textView:(UITextView *)v shouldChangeTextInRange:(NSRange)r replacementText:(NSString *)t {
  [_calls addObject:[NSString
                        stringWithFormat:@"change{%lu,%lu}%@", (unsigned long)r.location, (unsigned long)r.length, t]];
  return YES;
}
- (void)textViewDidChange:(UITextView *)v { [_calls addObject:@"changed"]; }
- (void)textViewDidChangeSelection:(UITextView *)v { [_calls addObject:@"selection"]; }
@end

static NSRange range_of(UITextView *v, UITextRange *r) {
  return NSMakeRange((NSUInteger)[v offsetFromPosition:v.beginningOfDocument toPosition:r.start],
                     (NSUInteger)[v offsetFromPosition:r.start toPosition:r.end]);
}

// Text beside a picture: the lines that would touch it are shorter, or begin after it.
static void check_exclusion(void) {
  NSTextStorage *text = [[NSTextStorage alloc]
      initWithString:[@"" stringByPaddingToLength:300 withString:@"word " startingAtIndex:0]
          attributes:@{NSFontAttributeName : [UIFont systemFontOfSize:17]}];
  NSLayoutManager *manager = [[NSLayoutManager alloc] init];
  NSTextContainer *box = [[NSTextContainer alloc] initWithSize:CGSizeMake(300, CGFLOAT_MAX)];
  [manager addTextContainer:box];
  [text addLayoutManager:manager];
  CGFloat plain = [manager usedRectForTextContainer:box].size.height;
  box.exclusionPaths = @[ [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, 120, 50)] ];
  CHECK([manager usedRectForTextContainer:box].size.height > plain);
  CGFloat x = [manager lineFragmentUsedRectForGlyphAtIndex:0 effectiveRange:NULL].origin.x,
          last = [manager lineFragmentUsedRectForGlyphAtIndex:299 effectiveRange:NULL].origin.x;
  CHECK(x >= 120 && last < 1);
  // A word that is too long for a line with its indent is broken, and not carried on below for ever.
  NSMutableParagraphStyle *indented = [[NSMutableParagraphStyle alloc] init];
  indented.firstLineHeadIndent = indented.headIndent = 100;
  [text addAttribute:NSParagraphStyleAttributeName value:indented range:NSMakeRange(0, 300)];
  UIFont *font = [text attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
  NSString *a = @"a", *word = [@"" stringByPaddingToLength:(NSUInteger)(250 / [a sizeWithAttributes:@{
                                                             NSFontAttributeName : font
                                                           }].width)
                                                withString:a
                                           startingAtIndex:0];
  [text replaceCharactersInRange:NSMakeRange(5, 5) withString:word];
  CHECK([manager usedRectForTextContainer:box].size.height > plain);
  [text replaceCharactersInRange:NSMakeRange(5, word.length) withString:@"word "];
  [text removeAttribute:NSParagraphStyleAttributeName range:NSMakeRange(0, 300)];
  box.exclusionPaths = @[];
  NEAR([manager usedRectForTextContainer:box].size.height, plain);
}

static void check_find(UIView *place) {
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)];
  [place addSubview:v];
  v.text = @"one, one more and Someone";
  v.selectedRange = NSMakeRange(0, 0);
  CHECK(!v.findInteractionEnabled && !v.findInteraction);
  v.findInteractionEnabled = YES;
  UIFindInteraction *f = v.findInteraction;
  CHECK(f && f.view == v && !f.findNavigatorVisible && !f.activeFindSession);
  __block NSUInteger offered = 0;
  f.optionsMenuProvider = ^UIMenu *(NSArray<UIMenuElement *> *all) { offered = all.count; return [UIMenu menuWithChildren:all]; };
  f.searchText = @"ONE";
  f.replacementText = @"two";
  [f presentFindNavigatorShowingReplace:YES];
  UIFindSession *s = f.activeFindSession;
  CHECK(f.findNavigatorVisible && offered == 2 && s.supportsReplacement && s.allowsReplacementForCurrentlyHighlightedResult);
  CHECK(s.resultCount == 3 && s.highlightedResultIndex == 0 && s.searchResultDisplayStyle == UIFindSessionSearchResultDisplayStyleCurrentAndTotal);
  [f findPrevious];
  CHECK(s.highlightedResultIndex == 2);
  [f findNext];
  [s performSingleReplacementWithSearchQuery:@"one" replacementString:@"two" options:nil];
  SAME(v.text, @"two, one more and Someone");
  CHECK(s.resultCount == 2 && s.highlightedResultIndex == 0);
  [s replaceAllInstancesOfSearchQuery:@"one" withReplacementString:@"1" options:nil];
  SAME(v.text, @"two, 1 more and Some1");
  CHECK(s.resultCount == 0 && !s.allowsReplacementForCurrentlyHighlightedResult);
  [v.undoManager undo];  // of both, which are of one event
  SAME(v.text, @"one, one more and Someone");
  v.editable = NO;
  CHECK(!s.supportsReplacement);
  double room = v.contentInset.bottom;
  [f dismissFindNavigator];
  CHECK(!f.findNavigatorVisible && !f.activeFindSession && s.resultCount == 0 && v.contentInset.bottom <= room && v.contentInset.bottom == 0);
  v.findInteractionEnabled = NO;
  CHECK(!v.findInteraction);
  [v removeFromSuperview];
}
void check_text_view(UIView *place) {
  check_find(place);
  check_exclusion();
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)];
  CTDelegate *d = [[CTDelegate alloc] init];
  SAME(v.text, @"");
  CHECK(v.font == nil && v.editable && v.selectable && v.scrollEnabled && v.textAlignment == NSTextAlignmentNatural);
  CHECK(UIEdgeInsetsEqualToEdgeInsets(v.textContainerInset, UIEdgeInsetsMake(8, 0, 8, 0)));
  CHECK(v.textContainer.widthTracksTextView && v.textContainer.layoutManager == v.layoutManager &&
        v.layoutManager.textStorage == v.textStorage);
  [place addSubview:v];
  UIFont *font = [UIFont systemFontOfSize:17];
  v.font = font;
  SAME(v.font, font);
  double line = font.lineHeight;
  NEAR([v sizeThatFits:CGSizeMake(200, CGFLOAT_MAX)].height, line + 16);
  v.text = @"Hello";
  SAME(v.font, font);
  RANGE(v.selectedRange, 5, 0);
  NEAR([v sizeThatFits:CGSizeMake(200, CGFLOAT_MAX)].width,
       [@"Hello" sizeWithAttributes:@{NSFontAttributeName : font}].width + 10);
  NEAR(v.contentSize.height, line + 16);
  NEAR(v.contentSize.width, 200);
  v.text = @"One\ntwo\n";
  NEAR(v.contentSize.height, 3 * line + 16);
  v.textContainerInset = UIEdgeInsetsMake(10, 20, 30, 40);
  NEAR(v.contentSize.height, 3 * line + 40);
  NEAR(v.textContainer.size.width, 140);
  v.textContainerInset = UIEdgeInsetsMake(8, 0, 8, 0);
  v.text = nil;
  SAME(v.text, @"");

  // Attributes: the setters are about all of the text, the getters about its first character.
  v.textColor = UIColor.redColor;
  v.text = @"abcdef";
  SAME([v.attributedText attribute:NSForegroundColorAttributeName atIndex:3 effectiveRange:NULL], UIColor.redColor);
  [v.textStorage addAttribute:NSForegroundColorAttributeName value:UIColor.blueColor range:NSMakeRange(3, 3)];
  SAME(v.textColor, UIColor.redColor);
  SAME(v.typingAttributes[NSForegroundColorAttributeName], UIColor.blueColor);
  v.selectedRange = NSMakeRange(2, 0);
  SAME(v.typingAttributes[NSForegroundColorAttributeName], UIColor.redColor);
  v.typingAttributes = @{NSFontAttributeName : font, NSForegroundColorAttributeName : UIColor.greenColor};
  [v insertText:@"X"];
  SAME(v.text, @"abXcdef");
  SAME([v.attributedText attribute:NSForegroundColorAttributeName atIndex:2 effectiveRange:NULL], UIColor.greenColor);
  v.textAlignment = NSTextAlignmentCenter;
  CHECK(v.textAlignment == NSTextAlignmentCenter);
  CHECK([[v.attributedText attribute:NSParagraphStyleAttributeName atIndex:0
                      effectiveRange:NULL] alignment] == NSTextAlignmentCenter);
  v.attributedText =
      [[NSAttributedString alloc] initWithString:@"rich"
                                      attributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:20]}];
  SAME(v.font, [UIFont boldSystemFontOfSize:20]);
  v.text = @"plain";
  SAME(v.font, [UIFont boldSystemFontOfSize:20]);
  v.font = font;
  v.textAlignment = NSTextAlignmentNatural;

  // Callbacks. Only what the user does is asked about; setting text tells of the selection at most.
  v.delegate = d;
  CHECK([v becomeFirstResponder]);
  SAME(d.take, @"should-begin began");
  v.text = @"abc";
  SAME(d.take, @"selection");
  v.text = @"abd";
  SAME(d.take, @"");
  [v insertText:@"!"];
  SAME(d.take, @"selection changed");
  SAME(v.text, @"abd!");
  [v deleteBackward];
  SAME(d.take, @"selection changed");
  v.selectedRange = NSMakeRange(1, 1);
  SAME(d.take, @"selection");
  v.selectedRange = NSMakeRange(1, 1);
  SAME(d.take, @"");
  [v insertText:@"--"];
  SAME(v.text, @"a--d");
  RANGE(v.selectedRange, 3, 0);
  // The app changes the storage itself: the selection stays where it was in the text.
  [d take];
  [v.textStorage replaceCharactersInRange:NSMakeRange(0, 1) withString:@"xyz"];
  RANGE(v.selectedRange, 5, 0);
  SAME(d.take, @"");
  UIPasteboard.generalPasteboard.string = @"12\n3";
  [v paste:nil];
  SAME(d.take, @"change{5,0}12\n3 selection changed");
  SAME(v.text, @"xyz--12\n3d");
  d.refuses = YES;
  CHECK(![v resignFirstResponder] && v.isFirstResponder);
  SAME(d.take, @"should-end");
  [place endEditing:YES];
  SAME(d.take, @"should-end ended");
  CHECK(!v.isFirstResponder);
  d.refuses = NO;

  // Undo: a stretch of typing goes at once, and comes back.
  v.text = @"";
  CHECK(!v.undoManager.canUndo);
  for (NSString *c in @[ @"o", @"n", @"e" ]) [v insertText:c];
  [v deleteBackward];
  CHECK(v.undoManager.canUndo);
  [v.undoManager undo];
  SAME(v.text, @"");
  [v.undoManager redo];
  SAME(v.text, @"on");
  v.selectedRange = NSMakeRange(0, 2);
  [v insertText:@"off"];
  [v.undoManager undo];
  SAME(v.text, @"on");
  v.delegate = nil;

  // UITextInput.
  v.text = @"The quick fox\njumps";
  v.selectedTextRange = [v textRangeFromPosition:[v positionFromPosition:v.beginningOfDocument offset:4]
                                      toPosition:[v positionFromPosition:v.beginningOfDocument offset:9]];
  RANGE(v.selectedRange, 4, 5);
  SAME([v textInRange:v.selectedTextRange], @"quick");
  [v replaceRange:v.selectedTextRange withText:@"slow"];
  SAME(v.text, @"The slow fox\njumps");
  UITextPosition *end = v.endOfDocument;
  CHECK([v comparePosition:v.beginningOfDocument toPosition:end] == NSOrderedAscending);
  CHECK([v positionFromPosition:end offset:1] == nil);
  CGRect caret = [v caretRectForPosition:v.beginningOfDocument];
  NEAR(caret.origin.x, 4);
  NEAR(caret.origin.y, 8);
  NEAR([v caretRectForPosition:end].origin.y, 8 + line);
  RANGE(range_of(v, [v.tokenizer rangeEnclosingPosition:[v positionFromPosition:v.beginningOfDocument offset:5]
                                         withGranularity:UITextGranularityWord inDirection:0]), 4, 4);
  CHECK([v selectionRectsForRange:[v textRangeFromPosition:v.beginningOfDocument toPosition:end]].count >= 2);
  CGRect first = [v firstRectForRange:[v textRangeFromPosition:v.beginningOfDocument
                                                    toPosition:[v positionFromPosition:v.beginningOfDocument
                                                                                offset:3]]];
  RANGE(range_of(v, [v characterRangeAtPoint:CGPointMake(CGRectGetMinX(first) + 2, CGRectGetMidY(first))]), 0, 1);
  CHECK([v markedTextRange] == nil);
  UITextPosition *(^at)(NSInteger) = ^(NSInteger i) { return [v positionFromPosition:v.beginningOfDocument offset:i]; };
  id<UITextInputTokenizer> tokens = v.tokenizer;
  UITextDirection forward = UITextStorageDirectionForward, backward = UITextStorageDirectionBackward;
  CHECK([tokens isPosition:at(4) atBoundary:UITextGranularityWord inDirection:backward]);
  CHECK(![tokens isPosition:at(5) atBoundary:UITextGranularityWord inDirection:backward]);
  CHECK([tokens isPosition:at(8) atBoundary:UITextGranularityWord inDirection:forward]);
  CHECK([tokens isPosition:at(6) withinTextUnit:UITextGranularityWord inDirection:forward]);
  SAME([tokens positionFromPosition:at(5) toBoundary:UITextGranularityWord inDirection:forward], at(8));
  SAME([tokens positionFromPosition:at(6) toBoundary:UITextGranularityWord inDirection:backward], at(4));
  SAME([tokens positionFromPosition:at(6) toBoundary:UITextGranularityDocument inDirection:forward], end);
  UITextRange *slow = [v textRangeFromPosition:at(4) toPosition:at(8)];
  SAME([v closestPositionToPoint:CGPointMake(0, 0) withinRange:slow], at(4));
  SAME([v positionWithinRange:slow farthestInDirection:UITextLayoutDirectionRight], at(8));
  CHECK([v baseWritingDirectionForPosition:at(0)
                               inDirection:UITextStorageDirectionForward] != NSWritingDirectionRightToLeft);
  UITextSelectionRect *whole = [v selectionRectsForRange:slow].firstObject;
  CHECK(whole.rect.size.width > 20 && !whole.isVertical);

  // Only to be read: what is selected can be copied, and nothing in the edit menu changes the text.
  v.text = @"terms of use";
  UIPasteboard.generalPasteboard.string = @"kept";
  BOOL (^can)(SEL) = ^BOOL(SEL action) { return [v canPerformAction:action withSender:nil]; };
  v.selectedRange = NSMakeRange(0, 5);
  CHECK(can(@selector(copy:)) && can(@selector(cut:)) && can(@selector(paste:)) && can(@selector(delete:)));
  v.editable = NO;
  CHECK(can(@selector(copy:)) && can(@selector(selectAll:)));
  CHECK(!can(@selector(cut:)));
  CHECK(!can(@selector(paste:)));
  CHECK(!can(@selector(delete:)));
  [v paste:nil];
  SAME(v.text, @"terms of use");
  v.selectedRange = NSMakeRange(0, 5);
  [v delete:nil];
  SAME(v.text, @"terms of use");
  v.selectedRange = NSMakeRange(0, 5);
  [v cut:nil];
  SAME(v.text, @"terms of use");
  SAME(UIPasteboard.generalPasteboard.string, @"kept");
  v.selectable = NO;
  v.selectedRange = NSMakeRange(0, 0);
  CHECK(!can(@selector(select:)) && !can(@selector(selectAll:)));
  v.editable = v.selectable = YES;

  // Not scrolling: as high as its text.
  UITextView *grows = [[UITextView alloc] init];
  grows.font = font;
  grows.scrollEnabled = NO;
  grows.translatesAutoresizingMaskIntoConstraints = NO;
  [place addSubview:grows];
  [grows.widthAnchor constraintEqualToConstant:120].active = YES;
  [grows.topAnchor constraintEqualToAnchor:place.topAnchor].active = YES;
  [grows.leadingAnchor constraintEqualToAnchor:place.leadingAnchor].active = YES;
  [place layoutIfNeeded];
  NEAR(grows.bounds.size.height, line + 16);
  [grows insertText:@"a few words that need lines"];
  [place layoutIfNeeded];
  double lines = round((grows.bounds.size.height - 16) / line);
  CHECK(lines >= 2 && lines <= 4);
  NEAR(grows.bounds.size.height, lines * line + 16);
  NEAR(grows.contentSize.height, grows.bounds.size.height);
  grows.scrollEnabled = YES;
  CHECK(grows.intrinsicContentSize.height == UIViewNoIntrinsicMetric);

  // Scrolling.
  NSMutableString *many = [NSMutableString string];
  for (int i = 0; i < 100; i++) [many appendFormat:@"%d\n", i];
  v.text = many;
  [v layoutIfNeeded];
  NEAR(v.contentOffset.y, 0);
  CHECK(v.contentSize.height > 100 * line);
  [v scrollRangeToVisible:[many rangeOfString:@"50"]];
  CGRect shown = [v caretRectForPosition:[v positionFromPosition:v.beginningOfDocument
                                                          offset:(NSInteger)[many rangeOfString:@"50"].location]];
  CHECK(CGRectContainsRect(CGRectInset(v.bounds, -5, -1), shown));
  // A stack of the app's own.
  CTStorage *own = [[CTStorage alloc] init];
  NSLayoutManager *manager = [[NSLayoutManager alloc] init];
  NSTextContainer *box = [[NSTextContainer alloc] initWithSize:CGSizeMake(200, CGFLOAT_MAX)];
  box.widthTracksTextView = YES;
  [own addLayoutManager:manager];
  [manager addTextContainer:box];
  UITextView *custom = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 200, 80) textContainer:box];
  [place addSubview:custom];
  CHECK(custom.textStorage == own && custom.textContainer == box);
  custom.font = font;
  [custom insertText:@"blue red"];
  SAME(own.string, @"blue red");
  SAME([own attribute:NSForegroundColorAttributeName atIndex:6 effectiveRange:NULL], UIColor.redColor);
  // One with a container that nobody told to follow the view.
  NSTextStorage *words = [[NSTextStorage alloc] initWithString:@"a text of quite a few words, for more than one line"];
  NSLayoutManager *lines2 = [[NSLayoutManager alloc] init];
  NSTextContainer *wide = [[NSTextContainer alloc] initWithSize:CGSizeMake(600, CGFLOAT_MAX)];
  [words addLayoutManager:lines2];
  [lines2 addTextContainer:wide];
  UITextView *follows = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 150, 80) textContainer:wide];
  [place addSubview:follows];
  [follows layoutIfNeeded];
  CHECK(wide.widthTracksTextView);
  NEAR(wide.size.width, 150);
}
