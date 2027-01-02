// Marked text, writing directions, detected links, what a layout manager and its delegate add to a layout, expansion, letterpress, ruby, tokens,
// fonts with a matrix, a width, features and axes, hanging punctuation, soft hyphens, and rich text. Checked in the process; the page has a text
// view whose detected links the test taps.
#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>

static int passed, failed;
static void check(BOOL ok, int line, NSString *what) {
  if (ok) passed++;
  else failed++, NSLog(@"FAIL main.m:%d: %@", line, what);
}
#define CHECK(ok) check((ok), __LINE__, @#ok)
#define SAME(a, b) ({ id x_ = (a), y_ = (b); check(x_ == y_ || [x_ isEqual:y_], __LINE__, [NSString stringWithFormat:@"%s is %@, not %@", #a, x_, y_]); })
#define NEAR(a, b, by) ({ double x_ = (a), y_ = (b); check(fabs(x_ - y_) <= (by), __LINE__, [NSString stringWithFormat:@"%s is %g, not %g", #a, x_, y_]); })
#define RANGE(a, at, n) ({ NSRange x_ = (a); check(NSEqualRanges(x_, NSMakeRange(at, n)), __LINE__, [NSString stringWithFormat:@"%s is %@, not {%d, %d}", #a, NSStringFromRange(x_), (int)(at), (int)(n)]); })

static NSRange range_in(id<UITextInput> t, UITextRange *r) {
  if (!r) return NSMakeRange(NSNotFound, 0);
  return NSMakeRange((NSUInteger)[t offsetFromPosition:t.beginningOfDocument toPosition:r.start], (NSUInteger)[t offsetFromPosition:r.start toPosition:r.end]);
}
static UITextRange *text_range(id<UITextInput> t, NSUInteger at, NSUInteger n) {
  UITextPosition *from = [t positionFromPosition:t.beginningOfDocument offset:(NSInteger)at];
  return [t textRangeFromPosition:from toPosition:[t positionFromPosition:from offset:(NSInteger)n]];
}
static NSAttributedString *styled(NSString *s, NSDictionary *a) {
  NSMutableDictionary *all = [@{NSFontAttributeName : [UIFont systemFontOfSize:40]} mutableCopy];
  [all addEntriesFromDictionary:a ?: @{}];
  return [[NSAttributedString alloc] initWithString:s attributes:all];
}

// The dark pixels of what a block draws on white, one pixel a point.
typedef struct { int left, top, right, bottom, count; } Ink;
static Ink ink_of(CGSize size, UIColor *paper, void (^draw)(void), uint8_t *(^look)(uint8_t *)) {
  int w = (int)size.width, h = (int)size.height;
  NSMutableData *all = [NSMutableData dataWithLength:(NSUInteger)(w * h * 4)];
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(all.mutableBytes, (size_t)w, (size_t)h, 8, (size_t)w * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  CGContextTranslateCTM(c, 0, h);
  CGContextScaleCTM(c, 1, -1);
  UIGraphicsPushContext(c);
  [paper setFill];
  UIRectFill(CGRectMake(0, 0, w, h));
  draw();
  UIGraphicsPopContext();
  CGContextRelease(c);
  uint8_t *p = all.mutableBytes;
  if (look) look(p);
  Ink ink = {w, h, -1, -1, 0};
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++)
      if (p[(y * w + x) * 4 + 1] < 128) {
        ink.left = MIN(ink.left, x), ink.right = MAX(ink.right, x), ink.top = MIN(ink.top, y), ink.bottom = MAX(ink.bottom, y);
        ink.count++;
      }
  return ink;
}
static Ink ink(NSAttributedString *s, CGRect r) {
  return ink_of(CGSizeMake(400, 200), UIColor.whiteColor, ^{ [s drawInRect:r]; }, nil);
}
static const CGRect PAGE = {{20, 40}, {360, 150}};

// ---- Marked text ----

@interface Listener : NSObject <UITextFieldDelegate, UITextViewDelegate, NSLayoutManagerDelegate> {
 @public
  NSMutableArray<NSString *> *heard;
  CGFloat line, before, after;
  NSMutableArray<NSNumber *> *glyphs;
}
@end
@implementation Listener
- (void)textViewDidChange:(UITextView *)t { [heard addObject:[NSString stringWithFormat:@"%@ %@", t.text, NSStringFromRange(range_in(t, t.markedTextRange))]]; }
- (CGFloat)layoutManager:(NSLayoutManager *)m lineSpacingAfterGlyphAtIndex:(NSUInteger)glyph withProposedLineFragmentRect:(CGRect)rect {
  [glyphs addObject:@(glyph)];
  [m lineFragmentRectForGlyphAtIndex:glyph effectiveRange:NULL];  // asked in the middle of a layout, it has no answer
  return line;
}
- (CGFloat)layoutManager:(NSLayoutManager *)m paragraphSpacingBeforeGlyphAtIndex:(NSUInteger)glyph withProposedLineFragmentRect:(CGRect)rect { return before; }
- (CGFloat)layoutManager:(NSLayoutManager *)m paragraphSpacingAfterGlyphAtIndex:(NSUInteger)glyph withProposedLineFragmentRect:(CGRect)rect { return after; }
@end

static void marks(UIResponder<UITextInput> *t, NSString * (^text)(void)) {
  [t insertText:@"ab"];
  [t setMarkedText:@"ni" selectedRange:NSMakeRange(2, 0)];
  SAME(text(), @"abni");
  RANGE(range_in(t, t.markedTextRange), 2, 2);
  RANGE(range_in(t, t.selectedTextRange), 4, 0);
  [t setMarkedText:@"nihao" selectedRange:NSMakeRange(1, 2)];
  SAME(text(), @"abnihao");
  RANGE(range_in(t, t.markedTextRange), 2, 5);
  RANGE(range_in(t, t.selectedTextRange), 3, 2);
  [t insertText:@"\u4F60\u597D"];
  SAME(text(), @"ab\u4F60\u597D");
  CHECK(!t.markedTextRange);
  RANGE(range_in(t, t.selectedTextRange), 4, 0);
  [t setMarkedText:@"xyz" selectedRange:NSMakeRange(9, 9)];
  RANGE(range_in(t, t.selectedTextRange), 7, 0);
  [t deleteBackward];
  RANGE(range_in(t, t.markedTextRange), 4, 2);
  [t replaceRange:text_range(t, 0, 1) withText:@""];
  RANGE(range_in(t, t.markedTextRange), 3, 2);
  [t unmarkText];
  CHECK(!t.markedTextRange);
  SAME(text(), @"b\u4F60\u597Dxy");
  [t setMarkedText:@"q" selectedRange:NSMakeRange(1, 0)];
  CHECK(t.markedTextRange);
  t.selectedTextRange = text_range(t, 3, 0);  // outside of it
  CHECK(!t.markedTextRange);
  [t setMarkedText:@"" selectedRange:NSMakeRange(0, 0)];
  CHECK(!t.markedTextRange);
  t.selectedTextRange = text_range(t, 0, text().length);
  [t setMarkedText:@"all" selectedRange:NSMakeRange(3, 0)];
  SAME(text(), @"all");
  [t setMarkedText:nil selectedRange:NSMakeRange(0, 0)];
  SAME(text(), @"");
  CHECK(!t.markedTextRange);
}
static int drawn(UIView *v) {
  return ink_of(v.bounds.size, UIColor.whiteColor, ^{ [v.layer renderInContext:UIGraphicsGetCurrentContext()]; }, nil).count;
}
static void marked_text(UIView *place) {
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 300, 60)];
  f.font = [UIFont systemFontOfSize:40];
  [place addSubview:f];
  marks(f, ^{ return f.text; });
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 300, 80)];
  v.font = [UIFont systemFontOfSize:40];
  [place addSubview:v];
  marks(v, ^{ return v.text; });
  for (UIView<UITextInput> *t in @[ f, v ]) {
    [t setMarkedText:@"nnn" selectedRange:NSMakeRange(3, 0)];
    int with = drawn(t);
    NSAttributedString *stored = t == f ? f.attributedText : v.attributedText;
    CHECK(![stored attribute:NSUnderlineStyleAttributeName atIndex:0 effectiveRange:NULL]);  // it is only shown so
    t.markedTextStyle = @{NSForegroundColorAttributeName : UIColor.whiteColor};
    int white = drawn(t);
    t.markedTextStyle = nil;
    [t unmarkText];
    int without = drawn(t);
    check(with > without + 30 && !white, __LINE__, [NSString stringWithFormat:@"%@: marked %d, white %d, plain %d", t.class, with, white, without]);
  }
  Listener *l = [Listener new];
  l->heard = [NSMutableArray array];
  v.text = @"a";
  v.delegate = l;
  [v setMarkedText:@"k" selectedRange:NSMakeRange(1, 0)];
  [v setMarkedText:@"ka" selectedRange:NSMakeRange(2, 0)];
  [v insertText:@"\u304B"];
  SAME(l->heard, (@[ @"ak {1, 1}", @"aka {1, 2}", @"a\u304B {9223372036854775807, 0}" ]));
  [v.undoManager undo];
  SAME(v.text, @"a");
  v.delegate = nil;
  [v setMarkedText:@"zz" selectedRange:NSMakeRange(2, 0)];
  [v.textStorage replaceCharactersInRange:NSMakeRange(0, 0) withString:@"--"];
  RANGE(range_in(v, v.markedTextRange), 3, 2);
  v.text = @"new";
  CHECK(!v.markedTextRange);
  [f removeFromSuperview], [v removeFromSuperview];
}

// ---- Writing direction ----

static CGFloat x_at(NSAttributedString *s, NSUInteger i) {
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)s);
  CGFloat x = CTLineGetOffsetForStringIndex(l, (CFIndex)i, NULL);
  CFRelease(l);
  return x;
}
static void directions(void) {
  NSMutableAttributedString *s = [styled(@"ab(cd)ef", nil) mutableCopy];
  CGFloat c = x_at(s, 3), d = x_at(s, 4);
  CHECK(c < d);
  [s addAttribute:NSWritingDirectionAttributeName value:@[ @(NSWritingDirectionRightToLeft | NSWritingDirectionOverride) ] range:NSMakeRange(2, 4)];
  // The four stand the other way round, those beside them where they were.
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)s);
  CFArrayRef runs = CTLineGetGlyphRuns(l);
  CHECK(CFArrayGetCount(runs) == 3);
  CTRunRef middle = CFArrayGetCount(runs) == 3 ? CFArrayGetValueAtIndex(runs, 1) : NULL;
  CHECK(middle && CTRunGetStatus(middle) & kCTRunStatusRightToLeft);
  CFIndex order[4] = {0};
  if (middle && CTRunGetGlyphCount(middle) == 4) CTRunGetStringIndices(middle, CFRangeMake(0, 4), order);
  CHECK(order[0] == 5 && order[3] == 2);
  CFRelease(l);
  // An embedding of Latin letters changes nothing about them, but where the full stop after them goes.
  NSMutableAttributedString *e = [styled(@"x abc. y", nil) mutableCopy];
  CGFloat stop = x_at(e, 5), a = x_at(e, 2);
  CHECK(stop > a);
  [e addAttribute:NSWritingDirectionAttributeName value:@[ @(NSWritingDirectionRightToLeft | NSWritingDirectionEmbedding) ] range:NSMakeRange(2, 4)];
  l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)e);
  CGFloat edge = 0;
  for (id run in (__bridge NSArray *)CTLineGetGlyphRuns(l)) {
    CFRange r = CTRunGetStringRange((__bridge CTRunRef)run);
    CGPoint at;
    CTRunGetPositions((__bridge CTRunRef)run, CFRangeMake(0, 1), &at);
    if (r.location == 5) edge = at.x;
  }
  CHECK(edge > 0 && edge < stop && fabs(edge - a) < 2);
  CFRelease(l);
  // More than the algorithm keeps.
  NSMutableArray *deep = [NSMutableArray array];
  for (int i = 0; i < 5000; i++) [deep addObject:@(i & 3)];
  [e addAttribute:NSWritingDirectionAttributeName value:deep range:NSMakeRange(1, 3)];
  CHECK([e size].width > 50);

  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 300, 200)];
  v.text = @"one\ntwo\nthree";
  CHECK([v baseWritingDirectionForPosition:v.beginningOfDocument inDirection:UITextStorageDirectionForward] == NSWritingDirectionLeftToRight);
  [v setBaseWritingDirection:NSWritingDirectionRightToLeft forRange:text_range(v, 5, 1)];
  CHECK([v baseWritingDirectionForPosition:text_range(v, 6, 0).start inDirection:UITextStorageDirectionForward] == NSWritingDirectionRightToLeft);
  CHECK([v caretRectForPosition:text_range(v, 1, 0).start].origin.x < 100 && [v caretRectForPosition:text_range(v, 5, 0).start].origin.x > 200);
  CHECK([v caretRectForPosition:text_range(v, 9, 0).start].origin.x < 100);
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 300, 40)];
  f.text = @"word";
  CHECK([f caretRectForPosition:f.beginningOfDocument].origin.x < 10);
  [f setBaseWritingDirection:NSWritingDirectionRightToLeft forRange:text_range(f, 0, 4)];
  CHECK([f caretRectForPosition:f.beginningOfDocument].origin.x > 200);
  CHECK([f baseWritingDirectionForPosition:f.beginningOfDocument inDirection:UITextStorageDirectionForward] == NSWritingDirectionRightToLeft);
}

// ---- The layout manager ----

static void layout_manager(void) {
  NSTextStorage *s = [[NSTextStorage alloc] initWithString:@"one\ntwo three" attributes:@{NSFontAttributeName : [UIFont systemFontOfSize:20]}];
  NSLayoutManager *m = [NSLayoutManager new];
  NSTextContainer *c = [[NSTextContainer alloc] initWithSize:CGSizeMake(70, 1000)];
  [m addTextContainer:c];
  [s addLayoutManager:m];
  CGFloat plain = [m usedRectForTextContainer:c].size.height;
  CGFloat second = [m lineFragmentRectForGlyphAtIndex:4 effectiveRange:NULL].origin.y;
  Listener *l = [Listener new];
  l->line = 10, l->before = 5, l->after = 7;
  l->glyphs = [NSMutableArray array];
  m.delegate = l;
  NEAR([m lineFragmentRectForGlyphAtIndex:4 effectiveRange:NULL].origin.y, second + 22, 0.01);
  NEAR([m usedRectForTextContainer:c].size.height, plain + 32, 0.01);
  SAME(l->glyphs, (@[ @3, @7 ]));
  l->line = NAN;
  [m invalidateLayoutForCharacterRange:NSMakeRange(0, s.length) actualCharacterRange:NULL];
  NEAR([m usedRectForTextContainer:c].size.height, plain + 12, 0.01);
  m.delegate = nil;
  NEAR([m usedRectForTextContainer:c].size.height, plain, 0.01);

  int (^dots)(void) = ^{ return ink_of(CGSizeMake(100, 100), UIColor.whiteColor, ^{ [m drawGlyphsForGlyphRange:NSMakeRange(0, s.length) atPoint:CGPointZero]; }, nil).count; };
  [s setAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:20], NSForegroundColorAttributeName : UIColor.blackColor} range:NSMakeRange(0, s.length)];
  [s replaceCharactersInRange:NSMakeRange(0, s.length) withString:@" \t\n \n"];
  CHECK(dots() == 0);
  m.showsInvisibleCharacters = YES;
  CHECK(ink_of(CGSizeMake(100, 100), UIColor.whiteColor, ^{ [m drawGlyphsForGlyphRange:NSMakeRange(0, s.length) atPoint:CGPointZero]; }, ^uint8_t *(uint8_t *p) {
    for (int i = 0; i < 40000; i++) p[i] = p[i] < 250 ? 0 : 255;  // they are pale
    return p;
  }).count > 30);
  m.showsInvisibleCharacters = NO;
  CHECK(dots() == 0);
}

// ---- Attributes ----

static void attributes(void) {
  CGFloat w = styled(@"HHH", nil).size.width, twice = styled(@"HHH", @{NSExpansionAttributeName : @(log(2))}).size.width;
  NEAR(twice, 2 * w, 0.1);
  Ink one = ink(styled(@"HHH", nil), PAGE), two = ink(styled(@"HHH", @{NSExpansionAttributeName : @(log(2))}), PAGE);
  NEAR(two.right - 20, 2 * (one.right - 20), 3);
  NEAR(two.bottom, one.bottom, 0);
  CHECK(isfinite(styled(@"HHH", @{NSExpansionAttributeName : @1e300}).size.width));

  __block int light = 0;
  uint8_t *(^count)(uint8_t *) = ^uint8_t *(uint8_t *p) {
    light = 0;
    for (int i = 0; i < 400 * 200; i++) light += p[i * 4 + 1] > 150;
    return p;
  };
  UIColor *gray = [UIColor colorWithWhite:0.5 alpha:1];
  Ink pressed = ink_of(CGSizeMake(400, 200), gray, ^{ [styled(@"HHH", @{NSTextEffectAttributeName : NSTextEffectLetterpressStyle}) drawInRect:PAGE]; }, count);
  int edges = light;
  Ink flat = ink_of(CGSizeMake(400, 200), gray, ^{ [styled(@"HHH", nil) drawInRect:PAGE]; }, count);
  check(edges > 20 && !light && pressed.right == flat.right, __LINE__, [NSString stringWithFormat:@"letterpress: %d light pixels, %d without", edges, light]);
}

static NSAttributedString *with_ruby(NSString *base, NSString *small, CTRubyAlignment how, CTRubyPosition place) {
  CTRubyAnnotationRef r = CTRubyAnnotationCreateWithAttributes(how, kCTRubyOverhangNone, place, (__bridge CFStringRef)small, NULL);
  NSMutableAttributedString *s = [styled(base, nil) mutableCopy];
  [s addAttribute:(__bridge NSString *)kCTRubyAnnotationAttributeName value:(__bridge id)r range:NSMakeRange(0, base.length)];
  CFRelease(r);
  return s;
}
static void ruby(void) {
  UIFont *f = [UIFont systemFontOfSize:40];
  NSAttributedString *over = with_ruby(@"HHHH", @"nn", kCTRubyAlignmentCenter, kCTRubyPositionBefore), *plain = styled(@"HHHH", nil);
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)over);
  CGFloat ascent = 0, descent = 0;
  double w = CTLineGetTypographicBounds(l, &ascent, &descent, NULL);
  NEAR(ascent, f.ascender + f.lineHeight / 2, 0.1);
  NEAR(descent, -f.descender, 0.1);
  NEAR(w, plain.size.width, 0.1);
  CFRelease(l);
  // The text stands lower by the small line, which is over the middle of it.
  Ink a = ink(over, PAGE), b = ink(plain, PAGE);
  NEAR(a.bottom, b.bottom + f.lineHeight / 2, 1);
  CHECK(a.count > b.count + 50);
  Ink (^top)(CTRubyAlignment) = ^(CTRubyAlignment how) {
    return ink_of(CGSizeMake(400, 200), UIColor.whiteColor, ^{
      [with_ruby(@"HHHH", @"nn", how, kCTRubyPositionBefore) drawInRect:PAGE];
      [UIColor.whiteColor setFill];
      UIRectFill(CGRectMake(0, a.bottom - 32, 400, 100));
    }, nil);
  };
  Ink start = top(kCTRubyAlignmentStart), middle = top(kCTRubyAlignmentCenter), end = top(kCTRubyAlignmentEnd), wide = top(kCTRubyAlignmentDistributeLetter);
  CHECK(start.count > 50);
  CHECK(start.left < middle.left && middle.left < end.left);
  CHECK(wide.left == start.left && abs(wide.right - end.right) <= 1);
  NEAR(middle.left - 20, 20 + w - (middle.right + 1), 2);
  NSAttributedString *under = with_ruby(@"HHHH", @"nn", kCTRubyAlignmentCenter, kCTRubyPositionAfter);
  NEAR(ink(under, PAGE).top, b.top, 0);
  CHECK(ink(under, PAGE).bottom > b.bottom + 10);
  // Wider than its text, it takes its place; and no line ends in the middle of it.
  NSAttributedString *much = with_ruby(@"\u6F22\u5B57", @"abcdefghijk", kCTRubyAlignmentAuto, kCTRubyPositionBefore);
  NEAR(much.size.width, [@"abcdefghijk" sizeWithAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:20]}].width, 0.1);
  NSMutableAttributedString *line = [styled(@"\u4E00\u4E00", nil) mutableCopy];
  [line appendAttributedString:with_ruby(@"\u6F22\u5B57", @"a", kCTRubyAlignmentAuto, kCTRubyPositionBefore)];
  CTTypesetterRef t = CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)line);
  CHECK(CTTypesetterSuggestLineBreak(t, 0, styled(@"\u4E00\u4E00\u4E00", nil).size.width + 5) == 2);
  CFRelease(t);
}

// ---- Tokens ----

static void tokens(void) {
  UISearchTextField *f = [[UISearchTextField alloc] initWithFrame:CGRectMake(0, 0, 360, 40)];
  UISearchToken *a = [UISearchToken tokenWithIcon:nil text:@"One"], *b = [UISearchToken tokenWithIcon:nil text:@"Two"], *c = [UISearchToken tokenWithIcon:nil text:@"Three"];
  f.text = @"hello world";
  f.tokens = @[ a, b ];
  [f layoutIfNeeded];
  CHECK([f offsetFromPosition:f.beginningOfDocument toPosition:f.endOfDocument] == 13);
  RANGE(range_in(f, f.textualRange), 2, 11);
  SAME([f textInRange:f.textualRange], @"hello world");
  CHECK([f comparePosition:[f positionOfTokenAtIndex:1] toPosition:text_range(f, 1, 0).start] == NSOrderedSame);
  SAME([f tokensInRange:text_range(f, 1, 4)], @[ b ]);
  SAME([f tokensInRange:f.textualRange], @[]);
  SAME([f textInRange:text_range(f, 0, 7)], @"hello");
  UITextRange *word = [f.tokenizer rangeEnclosingPosition:text_range(f, 9, 0).start withGranularity:UITextGranularityWord inDirection:UITextStorageDirectionForward];
  RANGE(range_in(f, word), 8, 5);
  CGFloat x0 = [f caretRectForPosition:[f positionOfTokenAtIndex:0]].origin.x, x1 = [f caretRectForPosition:[f positionOfTokenAtIndex:1]].origin.x,
          text = [f caretRectForPosition:f.textualRange.start].origin.x;
  check(x0 + 20 < x1 && x1 + 20 < text, __LINE__, [NSString stringWithFormat:@"tokens at %g and %g, text at %g", x0, x1, text]);
  f.selectedTextRange = text_range(f, 1, 1);
  SAME([f tokensInRange:f.selectedTextRange], @[ b ]);
  [f deleteBackward];
  SAME(f.tokens, @[ a ]);
  SAME(f.text, @"hello world");
  [f replaceTextualPortionOfRange:text_range(f, 1, 6) withToken:c atIndex:1];
  SAME(f.tokens, (@[ a, c ]));
  SAME(f.text, @"world");
  RANGE(range_in(f, f.selectedTextRange), 1, 1);
  f.selectedTextRange = text_range(f, 2, 0);
  [f deleteBackward];  // the caret before the text takes the last token
  SAME(f.tokens, @[ a ]);
  [f insertText:@"my "];
  SAME(f.text, @"my world");
  f.selectedTextRange = text_range(f, 0, 4);  // the token and "my "
  RANGE(range_in(f, f.selectedTextRange), 0, 4);
  [f insertText:@"x"];
  SAME(f.text, @"xworld");
  CHECK(!f.tokens.count);
  // Whatever takes the place of selected text takes that of the selected tokens before it, and text that the app sets leaves none selected.
  UIPasteboard.generalPasteboard.string = @"y";
  f.tokens = @[ a, b ];
  f.selectedTextRange = text_range(f, 1, 2);
  [f paste:nil];
  SAME(f.tokens, @[ a ]);
  SAME(f.text, @"yworld");
  f.selectedTextRange = text_range(f, 0, 1);
  f.text = @"new";
  CHECK(![f tokensInRange:f.selectedTextRange].count);
  [f insertText:@"!"];
  SAME(f.tokens, @[ a ]);
}

// ---- Fonts ----

static NSData *pixels_of(UIFont *f, NSString *s) {
  __block NSData *all;
  ink_of(CGSizeMake(400, 200), UIColor.whiteColor, ^{ [s drawAtPoint:CGPointMake(20, 40) withAttributes:@{NSFontAttributeName : f}]; }, ^uint8_t *(uint8_t *p) {
    all = [NSData dataWithBytes:p length:400 * 200 * 4];
    return p;
  });
  return all;
}
static UIFont *featured(UIFont *f, NSDictionary *setting) {
  return [UIFont fontWithDescriptor:[f.fontDescriptor fontDescriptorByAddingAttributes:@{UIFontDescriptorFeatureSettingsAttribute : @[ setting ]}] size:0];
}
static void fonts(void) {
  UIFont *f = [UIFont systemFontOfSize:40];
  CGFloat (^wide)(UIFont *, NSString *) = ^CGFloat(UIFont *g, NSString *s) { return [s sizeWithAttributes:@{NSFontAttributeName : g}].width; };
  // A matrix.
  UIFont *big = [UIFont fontWithDescriptor:[f.fontDescriptor fontDescriptorWithMatrix:CGAffineTransformMakeScale(2, 0.5)] size:0];
  NEAR(wide(big, @"HH"), 2 * wide(f, @"HH"), 0.1);
  NEAR(big.ascender, f.ascender / 2, 0.01);
  NEAR(big.lineHeight, f.lineHeight / 2, 0.01);
  Ink a = ink([[NSAttributedString alloc] initWithString:@"HH" attributes:@{NSFontAttributeName : f}], PAGE),
      b = ink([[NSAttributedString alloc] initWithString:@"HH" attributes:@{NSFontAttributeName : big}], PAGE);
  NEAR(b.bottom - b.top, (a.bottom - a.top) / 2, 2);
  NEAR(b.right - 20, 2 * (a.right - 20), 3);
  UIFont *mirrored = [UIFont fontWithDescriptor:[f.fontDescriptor fontDescriptorWithMatrix:CGAffineTransformMakeScale(-1, 1)] size:0];
  NEAR(wide(mirrored, @"LL"), wide(f, @"LL"), 0.1);
  Ink right = ink_of(CGSizeMake(200, 100), UIColor.whiteColor, ^{ [@"L" drawAtPoint:CGPointMake(20, 10) withAttributes:@{NSFontAttributeName : f}]; }, nil),
      left = ink_of(CGSizeMake(200, 100), UIColor.whiteColor, ^{ [@"L" drawAtPoint:CGPointMake(20, 10) withAttributes:@{NSFontAttributeName : mirrored}]; }, nil);
  NEAR(left.left - 20, 20 + wide(f, @"L") - right.right, 2);
  UIFont *nothing = [UIFont fontWithDescriptor:[f.fontDescriptor fontDescriptorWithMatrix:CGAffineTransformMakeScale(0, 0)] size:0];
  CHECK(ink([[NSAttributedString alloc] initWithString:@"HH" attributes:@{NSFontAttributeName : nothing}], PAGE).count == 0);
  CGAffineTransform m = CGAffineTransformMakeScale(3, 1);
  CTFontRef ct = CTFontCreateWithName((__bridge CFStringRef)f.fontName, 40, &m), usual = CTFontCreateWithName((__bridge CFStringRef)f.fontName, 40, NULL);
  UniChar h = 'H';
  CGGlyph g = 0;
  CTFontGetGlyphsForCharacters(ct, &h, &g, 1);
  NEAR(CTFontGetAdvancesForGlyphs(ct, kCTFontOrientationDefault, &g, NULL, 1), 3 * CTFontGetAdvancesForGlyphs(usual, kCTFontOrientationDefault, &g, NULL, 1), 0.1);
  CGPathRef p = CTFontCreatePathForGlyph(ct, g, NULL), q = CTFontCreatePathForGlyph(usual, g, NULL);
  NEAR(CGPathGetPathBoundingBox(p).size.width, 3 * CGPathGetPathBoundingBox(q).size.width, 0.1);
  NEAR(CGPathGetPathBoundingBox(p).size.height, CGPathGetPathBoundingBox(q).size.height, 0.1);
  CGPathRelease(p), CGPathRelease(q);
  CFRelease(ct), CFRelease(usual);

  // A width.
  UIFont *widths[] = {[UIFont systemFontOfSize:40 weight:UIFontWeightRegular width:UIFontWidthCompressed], [UIFont systemFontOfSize:40 weight:UIFontWeightRegular width:UIFontWidthCondensed],
                      f, [UIFont systemFontOfSize:40 weight:UIFontWeightRegular width:UIFontWidthExpanded]};
  for (int i = 0; i < 3; i++) CHECK(wide(widths[i], @"Hello 12") < wide(widths[i + 1], @"Hello 12") - 5);
  CHECK([UIFont systemFontOfSize:40 weight:UIFontWeightRegular width:UIFontWidthStandard] == f || [[UIFont systemFontOfSize:40 weight:UIFontWeightRegular width:0] isEqual:f]);
  NEAR(widths[0].lineHeight, f.lineHeight, 0.01);
  NEAR([[widths[1].fontDescriptor objectForKey:UIFontDescriptorTraitsAttribute][UIFontWidthTrait] doubleValue], UIFontWidthCondensed, 0.001);
  CHECK(widths[1].fontDescriptor.symbolicTraits & UIFontDescriptorTraitCondensed);
  UIFont *asked = [UIFont fontWithDescriptor:[f.fontDescriptor fontDescriptorByAddingAttributes:@{UIFontDescriptorTraitsAttribute : @{UIFontWidthTrait : @(UIFontWidthCondensed)}}] size:0];
  SAME(asked, widths[1]);
  UIFont *bold = [UIFont fontWithDescriptor:[widths[1].fontDescriptor fontDescriptorWithSymbolicTraits:widths[1].fontDescriptor.symbolicTraits | UIFontDescriptorTraitBold] size:0];
  SAME(bold, [UIFont systemFontOfSize:40 weight:UIFontWeightBold width:UIFontWidthCondensed]);
  Ink narrow = ink([[NSAttributedString alloc] initWithString:@"HH" attributes:@{NSFontAttributeName : widths[1]}], PAGE);
  NEAR(narrow.right - 20, wide(widths[1], @"HH"), 6);
  CHECK(narrow.right < a.right - 5);

  // Features: zeros with a slash, by both kinds of setting.
  UIFont *slashed = featured(f, @{UIFontFeatureTypeIdentifierKey : @14, UIFontFeatureSelectorIdentifierKey : @4});
  UIFont *tagged = featured(f, @{(__bridge NSString *)kCTFontOpenTypeFeatureTag : @"zero", (__bridge NSString *)kCTFontOpenTypeFeatureValue : @1});
  CHECK(![pixels_of(slashed, @"0") isEqual:pixels_of(f, @"0")]);
  SAME(pixels_of(tagged, @"0"), pixels_of(slashed, @"0"));
  SAME(pixels_of(slashed, @"H\u4E00"), pixels_of(f, @"H\u4E00"));
  NEAR(wide(slashed, @"Hello, world"), wide(f, @"Hello, world"), 0.1);
  UIFont *digits = featured(f, @{UIFontFeatureTypeIdentifierKey : @6, UIFontFeatureSelectorIdentifierKey : @0});
  NEAR(wide(digits, @"1111"), wide(digits, @"0000"), 0.1);
  SAME([UIFont fontWithDescriptor:slashed.fontDescriptor size:0], slashed);
  SAME(pixels_of([slashed fontWithSize:40], @"0"), pixels_of(slashed, @"0"));
  featured(f, @{UIFontFeatureTypeIdentifierKey : @5000, UIFontFeatureSelectorIdentifierKey : @1});  // a gap

  // A variable font: its letter is a box of 500 units, and of 800 at the end of the axis.
  UIFont *boxes = [UIFont fontWithName:@"Boxes-Regular" size:100];
  CHECK(boxes);
  if (!boxes) return;
  NEAR(wide(boxes, @"AA"), 100, 0.5);
  uint32_t axis = 'wdth';
  UIFont *(^varied)(double) = ^(double v) {
    return [UIFont fontWithDescriptor:[boxes.fontDescriptor fontDescriptorByAddingAttributes:@{(__bridge NSString *)kCTFontVariationAttribute : @{@(axis) : @(v), @7 : @1}}] size:0];
  };
  NEAR(wide(varied(200), @"AA"), 160, 0.5);
  NEAR(wide(varied(150), @"AA"), 130, 0.5);
  NEAR(wide(varied(900), @"AA"), 160, 0.5);
  SAME(varied(100), boxes);
  for (int i = 0; i < 2; i++) {  // the one does not change the other
    NEAR(ink([[NSAttributedString alloc] initWithString:@"A" attributes:@{NSFontAttributeName : boxes}], PAGE).count, 50 * 70, 80);
    NEAR(ink([[NSAttributedString alloc] initWithString:@"A" attributes:@{NSFontAttributeName : varied(200)}], PAGE).count, 80 * 70, 80);
  }
  NSDictionary *set = CFBridgingRelease(CTFontCopyVariation((__bridge CTFontRef)varied(150)));
  SAME(set, @{@(axis) : @150});
  CHECK(!CTFontCopyVariation((__bridge CTFontRef)boxes));
  for (int i = 0; i < 3000; i++) wide(varied(100 + i / 31.0), @"A");  // an animation
  NEAR(wide(varied(200), @"AA"), 160, 0.5);  // and there is still room for another font
  for (int i = 0; i < 2000; i++) [UIFont systemFontOfSize:17 weight:UIFontWeightRegular width:-0.2 + i / 5000.0];
  CHECK(wide([UIFont systemFontOfSize:40 weight:UIFontWeightBold width:UIFontWidthExpanded], @"wide") > wide([UIFont boldSystemFontOfSize:40], @"wide") * 1.05);
}

// ---- Core Text's paragraph ----

static NSAttributedString *paragraph(NSString *text, CTTextAlignment how, CTLineBoundsOptions options) {
  CTParagraphStyleSetting s[] = {{kCTParagraphStyleSpecifierAlignment, sizeof how, &how}, {kCTParagraphStyleSpecifierLineBoundsOptions, sizeof options, &options}};
  CTParagraphStyleRef p = CTParagraphStyleCreate(s, 2);
  CTLineBoundsOptions told = 0;
  CHECK(CTParagraphStyleGetValueForSpecifier(p, kCTParagraphStyleSpecifierLineBoundsOptions, sizeof told, &told) && told == options);
  return styled(text, @{NSParagraphStyleAttributeName : CFBridgingRelease(p)});
}
static CGFloat origin(NSAttributedString *s, CGFloat width) {
  CTFramesetterRef f = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)s);
  CGPathRef box = CGPathCreateWithRect(CGRectMake(0, 0, width, 400), NULL);
  CTFrameRef frame = CTFramesetterCreateFrame(f, CFRangeMake(0, 0), box, NULL);
  CGPoint at = CGPointZero;
  CTFrameGetLineOrigins(frame, CFRangeMake(0, 1), &at);
  CFRelease(frame), CFRelease(f), CGPathRelease(box);
  return at.x;
}
static void bounds(void) {
  NSAttributedString *text = styled(@"\u201CHello.", nil);
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
  CGFloat quote = styled(@"\u201C", nil).size.width, stop = styled(@".", nil).size.width;
  CGRect all = CTLineGetBoundsWithOptions(l, 0), in = CTLineGetBoundsWithOptions(l, kCTLineBoundsUseHangingPunctuation), ink = CTLineGetBoundsWithOptions(l, kCTLineBoundsUseGlyphPathBounds);
  NEAR(in.origin.x, quote, 0.1);
  NEAR(in.size.width, all.size.width - quote - stop, 0.1);
  CHECK(CGRectEqualToRect(ink, CTLineGetImageBounds(l, NULL)) && ink.size.height < all.size.height);
  CFRelease(l);
  NSMutableAttributedString *raised = [styled(@"ab", nil) mutableCopy];
  [raised addAttribute:NSBaselineOffsetAttributeName value:@20 range:NSMakeRange(1, 1)];
  l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)raised);
  NEAR(CTLineGetBoundsWithOptions(l, 0).size.height - CTLineGetBoundsWithOptions(l, kCTLineBoundsExcludeTypographicShifts).size.height, 20, 0.1);
  CFRelease(l);
  NEAR(origin(paragraph(@"\u201CHello.", kCTTextAlignmentLeft, kCTLineBoundsUseHangingPunctuation), 300), -quote, 0.1);
  NEAR(origin(paragraph(@"Hello.", kCTTextAlignmentRight, kCTLineBoundsUseHangingPunctuation), 300), origin(paragraph(@"Hello.", kCTTextAlignmentRight, 0), 300) + stop, 0.1);
  // A full stop that has no room any more does not take its word along.
  CGFloat room = styled(@"one two", nil).size.width + 1;
  for (int i = 0; i < 2; i++) {
    CTTypesetterRef t = CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)paragraph(@"one two. three", kCTTextAlignmentLeft, i ? kCTLineBoundsUseHangingPunctuation : 0));
    CFIndex n = CTTypesetterSuggestLineBreak(t, 0, room);
    check(n == (i ? 9 : 4), __LINE__, [NSString stringWithFormat:@"the line has %d characters", (int)n]);
    CFRelease(t);
  }
}

static void hyphens(void) {
  NSString *word = @"extra\u00ADordinary";
  CGFloat first = styled(@"extra", nil).size.width, hyphen = styled(@"-", nil).size.width, whole = styled(@"extraordinary", nil).size.width;
  NEAR(styled(word, nil).size.width, whole, 0.5);
  CTTypesetterRef t = CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)styled(word, nil));
  CHECK(CTTypesetterSuggestLineBreak(t, 0, first + hyphen + 1) == 6);
  CFRelease(t);
  CGRect narrow = {{20, 10}, {first + hyphen + 2, 180}};
  int lines = (int)round([styled(word, nil) boundingRectWithSize:CGSizeMake(first + hyphen + 2, 1000) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height / [UIFont systemFontOfSize:40].lineHeight);
  CHECK(lines >= 2);
  // The hyphen is there to see, at the end of the first line.
  Ink (^line)(NSAttributedString *, CGRect) = ^(NSAttributedString *s, CGRect r) {
    return ink_of(CGSizeMake(400, 200), UIColor.whiteColor, ^{
      UIRectClip(CGRectMake(0, 10, 400, [UIFont systemFontOfSize:40].lineHeight));
      [s drawInRect:r];
    }, nil);
  };
  Ink broken = line(styled(word, nil), narrow), alike = line(styled(@"extra-", nil), narrow);
  NEAR(broken.right, alike.right, 1);
  NEAR(broken.count, alike.count, 20);
  // A line that is cut has no room for the hyphen where it was broken.
  UILabel *(^cut)(NSString *) = ^(NSString *text) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, first + hyphen + 2, 60)];
    l.font = [UIFont systemFontOfSize:40];
    l.text = text;
    return l;
  };
  Ink (^shown)(UILabel *) = ^(UILabel *l) { return ink_of(CGSizeMake(400, 200), UIColor.whiteColor, ^{ [l.layer renderInContext:UIGraphicsGetCurrentContext()]; }, nil); };
  Ink soft = shown(cut(word)), none = shown(cut([word stringByReplacingOccurrencesOfString:@"\u00AD" withString:@""]));
  NEAR(soft.count, none.count, 20);
  NEAR(soft.right, none.right, 1);
  NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
  p.hyphenationFactor = 1;
  [styled(@"a incomprehensibilities", @{NSParagraphStyleAttributeName : p}) boundingRectWithSize:CGSizeMake(390, 1000) options:NSStringDrawingUsesLineFragmentOrigin context:nil];  // no gap: it fits
  [styled(@"wwww incomprehensibilities", @{NSParagraphStyleAttributeName : p}) boundingRectWithSize:CGSizeMake(420, 1000) options:NSStringDrawingUsesLineFragmentOrigin context:nil];  // a gap
}

// ---- Documents ----

static NSAttributedString *rtf(NSString *body) {
  return [[NSAttributedString alloc] initWithData:[body dataUsingEncoding:NSISOLatin1StringEncoding] options:@{} documentAttributes:nil error:nil];
}
static id at(NSAttributedString *s, NSAttributedStringKey key, NSString *text) {
  NSRange r = [s.string rangeOfString:text];
  return r.length ? [s attribute:key atIndex:r.location effectiveRange:NULL] : nil;
}
static void rich(void) {
  NSDictionary *about = nil;
  NSString *body = @"{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0\\fswiss Helvetica;}{\\f1\\froman Georgia;}}{\\colortbl;\\red255\\green0\\blue0;\\red0\\green0\\blue255;}"
                   @"{\\*\\generator nobody;}{\\info{\\title secret}}\\f0\\fs48 Big \\b bold\\b0  {\\i slanted} \\f1\\fs24\\cf1 red\\cf0\\ul line\\ulnone\\par\n"
                   @"\\pard\\qc\\li720\\fi-360\\sa200 caf\\'e9 \\u8364? \\u-10179?\\u-8704? \\{x\\}\\~\\emdash\\line y\\par\\pard "
                   @"{\\field{\\*\\fldinst{HYPERLINK \"https://apksim.dev/a\"}}{\\fldrslt link}} H{\\sub 2}O{\\v hidden}{\\strike gone}}trailing";
  NSData *data = [body dataUsingEncoding:NSISOLatin1StringEncoding];
  NSAttributedString *s = [[NSAttributedString alloc] initWithData:data options:@{} documentAttributes:&about error:nil];
  SAME(s.string, @"Big bold slanted redline\ncaf\u00E9 \u20AC \U0001F600 {x}\u00A0\u2014\u2028y\nlink H2Ogone");
  SAME(about[NSDocumentTypeDocumentAttribute], NSRTFTextDocumentType);
  UIFont *big = at(s, NSFontAttributeName, @"Big"), *bold = at(s, NSFontAttributeName, @"bold"), *slanted = at(s, NSFontAttributeName, @"slanted"), *red = at(s, NSFontAttributeName, @"red");
  SAME(big.fontName, @"Helvetica");
  NEAR(big.pointSize, 24, 0);
  SAME(bold.fontName, @"Helvetica-Bold");
  SAME(slanted.fontName, @"Helvetica-Oblique");
  SAME(red.fontName, @"Georgia");
  NEAR(red.pointSize, 12, 0);
  SAME(at(s, NSForegroundColorAttributeName, @"red"), [UIColor colorWithRed:1 green:0 blue:0 alpha:1]);
  CHECK(!at(s, NSForegroundColorAttributeName, @"line"));
  SAME(at(s, NSUnderlineStyleAttributeName, @"line"), @1);
  NSParagraphStyle *p = at(s, NSParagraphStyleAttributeName, @"caf");
  CHECK(p.alignment == NSTextAlignmentCenter && p.headIndent == 36 && p.firstLineHeadIndent == 18 && p.paragraphSpacing == 10);
  SAME(at(s, NSLinkAttributeName, @"link"), [NSURL URLWithString:@"https://apksim.dev/a"]);
  CHECK(!at(s, NSLinkAttributeName, @"H2") && [at(s, NSBaselineOffsetAttributeName, @"2") doubleValue] < 0);
  CHECK(at(s, NSStrikethroughStyleAttributeName, @"gone"));

  // Out and in again.
  NSData *out = [s dataFromRange:NSMakeRange(0, s.length) documentAttributes:@{NSDocumentTypeDocumentAttribute : NSRTFTextDocumentType} error:nil];
  NSAttributedString *back = [[NSAttributedString alloc] initWithData:out options:@{} documentAttributes:nil error:nil];
  SAME(back.string, s.string);
  for (NSString *each in @[ @"Big", @"bold", @"slanted", @"red", @"line", @"caf", @"link", @"2", @"gone" ])
    for (NSAttributedStringKey key in @[ NSFontAttributeName, NSForegroundColorAttributeName, NSUnderlineStyleAttributeName, NSLinkAttributeName, NSParagraphStyleAttributeName,
                                         NSStrikethroughStyleAttributeName, NSBaselineOffsetAttributeName ])
      SAME(at(back, key, each), at(s, key, each));
  // The form has no alpha: nothing is no colour, and what shines through is mixed with white.
  NSMutableAttributedString *faint = [[NSMutableAttributedString alloc] initWithString:@"clearhalf"];
  [faint addAttribute:NSBackgroundColorAttributeName value:UIColor.clearColor range:NSMakeRange(0, 5)];
  [faint addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithRed:1 green:0 blue:0 alpha:0.5] range:NSMakeRange(5, 4)];
  back = [[NSAttributedString alloc] initWithData:[faint dataFromRange:NSMakeRange(0, 9) documentAttributes:@{NSDocumentTypeDocumentAttribute : NSRTFTextDocumentType} error:nil]
                                          options:@{} documentAttributes:nil error:nil];
  CHECK(!at(back, NSBackgroundColorAttributeName, @"clear"));
  CGFloat full = 0, half = 0;
  [(UIColor *)at(back, NSForegroundColorAttributeName, @"half") getRed:&full green:&half blue:NULL alpha:NULL];
  CHECK(full == 1 && fabs(half - 0.5) < 0.01);
  SAME(rtf(@"{\\rtf1\\ansicpg1252{\\fonttbl{\\f0 Arial;}{\\f1\\fcharset204 Arial;}}\\f0\\'e4\\f1\\'e4}").string, @"\u00E4\u0434");  // a font with a code page
  NSError *error = nil;
  SAME([s dataFromRange:NSMakeRange(0, 3) documentAttributes:@{NSDocumentTypeDocumentAttribute : NSPlainTextDocumentType} error:nil], [@"Big" dataUsingEncoding:NSUTF8StringEncoding]);
  CHECK(![s dataFromRange:NSMakeRange(0, 3) documentAttributes:@{NSDocumentTypeDocumentAttribute : @"nothing"} error:&error] && error);

  // Broken and hostile ones end, with what could be read.
  SAME(rtf(@"{\\rtf1 a{{{b").string, @"ab");
  SAME(rtf(@"{\\rtf1 a\\bin99999999999 b}").string, @"a");
  SAME(rtf(@"{\\rtf1 a\\'").string, @"a");
  SAME(rtf(@"{\\rtf1\\f-5\\fs99999999999\\cf77777\\li-99999999 a\\u99999999999999?b}").string.length ? @1 : @0, @1);
  NSString *deep = [@"{\\rtf1 " stringByAppendingString:[@"" stringByPaddingToLength:100000 withString:@"{" startingAtIndex:0]];
  SAME(rtf([deep stringByAppendingString:@"x"]).string, @"");
  SAME(rtf([[deep stringByAppendingString:[@"" stringByPaddingToLength:100000 withString:@"}" startingAtIndex:0]] stringByAppendingString:@"y}"]).string, @"y");
  uint8_t noise[4096];
  uint32_t r = 7;
  static const char most[] = "{}\\\\{}abfu'*0-9; \n";
  for (int round = 0; round < 60; round++) {
    memcpy(noise, "{\\rtf1 ", 7);
    for (size_t i = 7; i < sizeof noise; i++) r = r * 1103515245 + 12345, noise[i] = r >> 16 & 7 ? (uint8_t)most[(r >> 20) % (sizeof most - 1)] : (uint8_t)(r >> 24);
    CHECK([[NSAttributedString alloc] initWithData:[NSData dataWithBytes:noise length:sizeof noise] options:@{} documentAttributes:nil error:nil]);
  }

  // The images of HTML.
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(8, 4), YES, 1);
  [UIColor.redColor setFill];
  UIRectFill(CGRectMake(0, 0, 8, 4));
  NSData *png = UIImagePNGRepresentation(UIGraphicsGetImageFromCurrentImageContext());
  UIGraphicsEndImageContext();
  NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:@"page"], *outside = [NSTemporaryDirectory() stringByAppendingPathComponent:@"outside.png"];
  [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
  [png writeToFile:outside atomically:YES];
  [png writeToFile:[folder stringByAppendingPathComponent:@"in side.png"] atomically:YES];
  [NSFileManager.defaultManager createSymbolicLinkAtPath:[folder stringByAppendingPathComponent:@"way.png"] withDestinationPath:outside error:nil];
  NSString *html = [NSString stringWithFormat:@"<p>a <img src=\"data:image/png;base64,%@\" width=40> b<img src='in%%20side.png'><img src='../outside.png'><img src='way.png'><img src='%@'>"
                                              @"<img src='https://127.0.0.1/x.png'>c</p>", [png base64EncodedStringWithOptions:0], outside];
  NSString *page = [folder stringByAppendingPathComponent:@"page.html"];
  [html writeToFile:page atomically:YES encoding:NSUTF8StringEncoding error:nil];
  s = [[NSAttributedString alloc] initWithURL:[NSURL fileURLWithPath:page] options:@{} documentAttributes:&about error:nil];
  SAME(s.string, @"a \uFFFC b\uFFFCc\n");
  NSTextAttachment *first = [s attribute:NSAttachmentAttributeName atIndex:2 effectiveRange:NULL], *second = [s attribute:NSAttachmentAttributeName atIndex:5 effectiveRange:NULL];
  CHECK(CGSizeEqualToSize(first.bounds.size, CGSizeMake(40, 20)) && CGSizeEqualToSize(second.bounds.size, CGSizeMake(8, 4)) && second.image);
  // From data there is no folder.
  s = [[NSAttributedString alloc] initWithData:[html dataUsingEncoding:NSUTF8StringEncoding] options:@{NSDocumentTypeDocumentOption : NSHTMLTextDocumentType} documentAttributes:nil error:nil];
  SAME(s.string, @"a \uFFFC bc\n");
}

// ---- Links that are found ----

static UITextView *detecting(void) {
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(20, 200, 340, 120)];
  v.font = [UIFont systemFontOfSize:20];
  v.editable = NO;
  v.scrollEnabled = NO;
  v.dataDetectorTypes = UIDataDetectorTypeAll;
  v.text = @"Call +1 (555) 010-9999 or\nsee apksim.dev soon";
  return v;
}
static void detectors(UITextView *v) {
  NSArray<UIAccessibilityElement *> *links = v.accessibilityElements;
  SAME([links valueForKey:@"accessibilityLabel"], (@[ @"+1 (555) 010-9999", @"apksim.dev" ]));
  CHECK(![v.attributedText attribute:NSLinkAttributeName atIndex:6 effectiveRange:NULL]);
  v.dataDetectorTypes = UIDataDetectorTypeLink;
  SAME([v.accessibilityElements valueForKey:@"accessibilityLabel"], @[ @"apksim.dev" ]);
  v.editable = YES;
  CHECK(!v.accessibilityElements.count);
  v.editable = NO;
  NSString *old = v.text;
  [v.textStorage replaceCharactersInRange:NSMakeRange(0, v.textStorage.length) withString:@"www.example.com"];
  SAME([v.accessibilityElements valueForKey:@"accessibilityLabel"], @[ @"www.example.com" ]);
  v.dataDetectorTypes = UIDataDetectorTypeNone;
  CHECK(!v.accessibilityElements.count);
  v.dataDetectorTypes = UIDataDetectorTypeAll;
  v.text = old;
}

@interface AppDelegate : UIResponder <UIApplicationDelegate, UITextViewDelegate>
@property(strong, nonatomic) UIWindow *window;
@property(strong, nonatomic) UILabel *said;
@end
@implementation AppDelegate
- (BOOL)textView:(UITextView *)t shouldInteractWithURL:(NSURL *)url inRange:(NSRange)range interaction:(UITextItemInteraction)i {
  self.said.text = [NSString stringWithFormat:@"%@ %@", url.absoluteString, NSStringFromRange(range)];
  return NO;
}
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  UIViewController *page = [UIViewController new];
  page.view.backgroundColor = UIColor.whiteColor;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = page;
  [self.window makeKeyAndVisible];
  UITextView *v = detecting();
  v.delegate = self;
  v.accessibilityIdentifier = @"found";
  [page.view addSubview:v];
  self.said = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, 340, 40)];
  self.said.text = @"nothing yet";
  [page.view addSubview:self.said];
  marked_text(page.view);
  directions();
  detectors(v);
  layout_manager();
  attributes();
  ruby();
  tokens();
  fonts();
  bounds();
  hyphens();
  rich();
  NSLog(@"%d passed, %d failed", passed, failed);
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
