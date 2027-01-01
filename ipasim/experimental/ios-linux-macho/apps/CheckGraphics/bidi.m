// Text that reads from right to left: its order on the line (the examples of the Unicode bidirectional algorithm,
// UAX #9, where capitals stand for right-to-left letters), the joined shapes of Arabic, and carets, selections and Core
// Text's runs in it.
#import "../../frameworks/UIKit/gfx/ApxTextLayout.h"
#import "check.h"
#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>

// Capitals become Hebrew letters, from alef on.
static NSString *hebrew(NSString *s) {
  NSMutableString *out = [NSMutableString string];
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    [out appendFormat:@"%C", (unichar)(c >= 'A' && c <= 'Z' ? c - 'A' + 0x5D0 : c)];
  }
  return out;
}
static ApxTextLayout *layout(NSString *s, NSWritingDirection direction, NSTextAlignment alignment, CGFloat width) {
  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  p.baseWritingDirection = direction;
  p.alignment = alignment;
  NSDictionary *a = @{NSFontAttributeName : [UIFont systemFontOfSize:20], NSParagraphStyleAttributeName : p};
  return [[ApxTextLayout alloc] initWithAttributedString:[[NSAttributedString alloc] initWithString:s attributes:a]
                                                    size:CGSizeMake(width, CGFLOAT_MAX)];
}
static CGRect box(ApxTextLayout *l, NSUInteger i) {
  return [l rectsForRange:NSMakeRange(i, 1)].firstObject.CGRectValue;
}
// What stands on the line from left to right, as it is drawn, with the Hebrew letters as capitals again.
static NSString *seen(ApxTextLayout *l) {
  NSUInteger n = l.attributedString.length;
  NSMutableArray *order = [NSMutableArray array];
  for (NSUInteger i = 0; i < n; i++)
    if (box(l, i).size.width > 0 && !(i && CGRectEqualToRect(box(l, i), box(l, i - 1)))) [order addObject:@(i)];
  [order sortUsingComparator:^(NSNumber *a, NSNumber *b) {
    return [@(box(l, a.unsignedIntegerValue).origin.x) compare:@(box(l, b.unsignedIntegerValue).origin.x)];
  }];
  NSMutableString *out = [NSMutableString string];
  for (NSNumber *i in order) {
    unichar c;
    [l getCharacters:&c range:NSMakeRange(i.unsignedIntegerValue, 1)];
    [out appendFormat:@"%C", (unichar)(c >= 0x5D0 && c < 0x5EA ? c - 0x5D0 + 'A' : c)];
  }
  return out;
}
static NSString *shown(NSString *s, NSWritingDirection direction) {
  return seen(layout(hebrew(s), direction, NSTextAlignmentNatural, 0));
}

static void order(void) {
  NSWritingDirection natural = NSWritingDirectionNatural, ltr = NSWritingDirectionLeftToRight,
                     rtl = NSWritingDirectionRightToLeft;
  SAME(shown(@"car means CAR.", natural), @"car means RAC.", "a word in left-to-right text");
  SAME(shown(@"car MEANS CAR.", rtl), @".RAC SNAEM car", "a right-to-left paragraph");
  SAME(shown(@"CAR MEANS car.", natural), @".car SNAEM RAC", "the first letter gives the direction");
  SAME(shown(@"CAR MEANS car.", ltr), @"SNAEM RAC car.", "the style's direction goes before the first letter");
  SAME(shown(@"he said \u201C\u2067car MEANS CAR\u2069.\u201D \u201C\u2067IT DOES\u2069,\u201D she agreed.", natural),
       @"he said \u201CRAC SNAEM car.\u201D \u201CSEOD TI,\u201D she agreed.", "isolates");
  SAME(shown(@"AB(CD[&ef]!)gh", rtl), @"gh(![ef&]DC)BA", "brackets are turned and keep their pairs");
  SAME(shown(@"PRICE 12.50, 7%", natural), @"7% ,12.50 ECIRP", "numbers read left to right");
  SAME(shown(@"ab A1 cd", natural), @"ab 1A cd", "a number after a right-to-left letter");
  SAME(shown(@"a.", rtl), @".a", "Latin text in a right-to-left paragraph");
  SAME(shown(@"b A!\u200F c", natural), @"b !A c", "a right-to-left mark holds the sign before it");
  CHECK(![layout(@"abc", natural, NSTextAlignmentNatural, 0) rightToLeftAtIndex:1], "Latin text", "is right to left");
}

static void arabic(void) {
  // Kaf, teh, alef, beh: before another, between, after, alone (alef reaches nothing after it).
  NSString *(^drawn)(NSString *) = ^(NSString *s) {
    return seen(layout(s, NSWritingDirectionNatural, NSTextAlignmentNatural, 0));
  };
  SAME(drawn(@"\u0643\u062A\u0627\u0628"), @"\uFE8F\uFE8E\uFE98\uFEDB", "joined letters");
  SAME(drawn(@"\u0633\u0644\u0627\u0645"), @"\uFEE1\uFEFC\uFEB3", "lam and alef are one sign, joined to the seen");
  SAME(drawn(@"\u0644\u0627"), @"\uFEFB", "lam and alef alone");
  SAME(drawn(@"\u0645\u064E\u062F"), @"\uFEAA\uFEE3", "a vowel sign does not part letters");
  SAME(drawn(@"\u0628 \u0628"), @"\uFE8F \uFE8F", "a space does");
  SAME(drawn(@"\u0628\u200C\u0628"), @"\uFE8F\uFE8F", "a zero-width non-joiner does");
  SAME(drawn(@"\u067E\u06CC"), @"\uFBFD\uFB58", "Persian letters");
  NSMutableAttributedString *two = [layout(@"\u0628\u0628", -1, 0, 0).attributedString mutableCopy];
  [two addAttribute:NSForegroundColorAttributeName value:[UIColor redColor] range:NSMakeRange(1, 1)];
  SAME(seen([[ApxTextLayout alloc] initWithAttributedString:two size:CGSizeZero]), @"\uFE90\uFE91",
       "letters of two colours are joined");
  ApxTextLayout *l = layout(@"\u0633\u0644\u0627\u0645", -1, NSTextAlignmentNatural, 0);
  CHECK([l caretRectForIndex:2].origin.x == [l caretRectForIndex:1].origin.x, "no caret inside lam-alef", "%g",
        [l caretRectForIndex:2].origin.x);

  UIGraphicsBeginImageContextWithOptions(CGSizeMake(200, 80), NO, 1);
  [@"\u0633\u0633\u0633" drawAtPoint:CGPointMake(10, 0)
                      withAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:40]}];
  UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  CGContextRef c = bitmap(200, 80);
  CGContextDrawImage(c, CGRectMake(0, 0, 200, 80), image.CGImage);
  int first = -1, last = -1, empty = 0;
  for (int pass = 0; pass < 2; pass++)
    for (int x = 0; x < 200; x++) {
      bool ink = false;
      for (int y = 0; y < 80 && !ink; y++) ink = at(c, x, y).a > 60;
      if (!pass && ink) first = first < 0 ? x : first, last = x;
      if (pass && x > first && x < last) empty += !ink;
    }
  CGContextRelease(c);
  CHECK(last - first > 40 && !empty, "joined letters touch", "%d empty columns in %d to %d", empty, first, last);
}

static void places(void) {
  NSWritingDirection natural = NSWritingDirectionNatural;
  NSString *word = hebrew(@"ABC");
  ApxTextLayout *l = layout(word, natural, NSTextAlignmentNatural, 200);
  CGRect used = l.lines[0].usedRect;
  NEAR(CGRectGetMaxX(used), 200, 0.01, "natural alignment is to the right");
  CHECK(l.lines[0].rightToLeft, "the line's direction", "left to right");
  NEAR([l caretRectForIndex:0].origin.x, 200, 0.01, "the caret before the first letter is at its right");
  NEAR([l caretRectForIndex:3].origin.x, used.origin.x, 0.01, "and after the last at the left");
  CHECK([l closestIndexToPoint:CGPointMake(300, 5)] == 0 && [l closestIndexToPoint:CGPointMake(5, 5)] == 3,
        "closestIndexToPoint: beside the text", "%lu, %lu", (unsigned long)[l closestIndexToPoint:CGPointMake(300, 5)],
        (unsigned long)[l closestIndexToPoint:CGPointMake(5, 5)]);
  CHECK([l characterIndexAtPoint:CGPointMake(199, 5)] == 0, "characterIndexAtPoint:", "%lu",
        (unsigned long)[l characterIndexAtPoint:CGPointMake(199, 5)]);
  used = layout(word, natural, NSTextAlignmentLeft, 200).lines[0].usedRect;
  NEAR(used.origin.x, 0, 0.01, "left alignment stays left");
  l = layout([word stringByAppendingString:@"  "], natural, NSTextAlignmentNatural, 200);
  NEAR(CGRectGetMaxX(l.lines[0].usedRect), 200, 0.01, "trailing spaces hang over the left edge");
  CHECK([l caretRectForIndex:5].origin.x < l.lines[0].usedRect.origin.x - 5, "and the caret goes with them", "%g",
        [l caretRectForIndex:5].origin.x);

  // "abc ABC": from the c to the A is c, the space, and the A at the far right.
  l = layout(hebrew(@"abc ABC"), natural, NSTextAlignmentNatural, 0);
  NSArray<NSValue *> *r = [l rectsForRange:NSMakeRange(2, 3)];
  CHECK(r.count == 2, "a selection over both directions is two rectangles", "%lu", (unsigned long)r.count);
  if (r.count == 2) {
    NEAR(r[0].CGRectValue.origin.x, box(l, 2).origin.x, 0.01, "the first begins at the c");
    NEAR(CGRectGetMaxX(r[1].CGRectValue), l.usedSize.width, 0.01, "the second ends with the line");
  }
  CHECK([l rectsForRange:NSMakeRange(0, 7)].count == 1, "all of it is one", "%lu",
        (unsigned long)[l rectsForRange:NSMakeRange(0, 7)].count);

  l = layout(hebrew(@"ABCD EFGH IJKL MNOP"), natural, NSTextAlignmentNatural, 100);
  l.maximumNumberOfLines = 1;
  l.truncation = NSLineBreakByTruncatingTail;
  NSUInteger cut = l.lines[0].visibleRange.length;
  CHECK(l.truncated && cut > 3 && cut < 19, "truncated", "%lu", (unsigned long)cut);
  NEAR(CGRectGetMaxX(box(l, 0)), 100, 0.01, "a cut text begins at the right");
  CHECK(CGRectGetMaxX(box(l, cut)) <= box(l, cut - 1).origin.x + 0.01, "its ellipsis is at the left", "%g",
        box(l, cut).origin.x);

  CGFloat less = [layout(hebrew(@"ABC DE"), natural, 0, 0) usedSize].width;
  l = layout(hebrew(@"ABC DEF"), natural, NSTextAlignmentNatural, less);
  CHECK(l.lines.count == 2 && box(l, 0).origin.y < box(l, 4).origin.y, "lines are broken in reading order", "%lu lines",
        (unsigned long)l.lines.count);
}

static void core_text_runs(void) {
  NSAttributedString *s =
      [[NSAttributedString alloc] initWithString:hebrew(@"ab CDE 12")
                                      attributes:@{NSFontAttributeName : [UIFont systemFontOfSize:20]}];
  CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)s);
  NSArray *runs = (__bridge NSArray *)CTLineGetGlyphRuns(line);
  // "ab 12 EDC"
  CHECK(runs.count == 3, "a run for every direction", "%lu", (unsigned long)runs.count);
  CFIndex want[] = {0, 7, 3}, status[] = {0, 0, 1};
  CGFloat x = 0;
  for (NSUInteger i = 0; i < runs.count && i < 3; i++) {
    CTRunRef r = (__bridge CTRunRef)runs[i];
    CHECK(CTRunGetStringRange(r).location == want[i] && (CTRunGetStatus(r) & kCTRunStatusRightToLeft) == status[i],
          "runs from left to right", "run %lu from %ld", (unsigned long)i, (long)CTRunGetStringRange(r).location);
    CFIndex indexes[9];
    CGPoint at[9];
    CTRunGetStringIndices(r, CFRangeMake(0, 0), indexes);
    CTRunGetPositions(r, CFRangeMake(0, 0), at);
    NEAR(at[0].x, x, 0.01, "a run begins where the one before ends");
    x += CTRunGetTypographicBounds(r, CFRangeMake(0, 0), NULL, NULL, NULL);
    if (i == 2) {
      CHECK(indexes[0] == 6 && indexes[3] == 3, "a right-to-left run's glyphs go left to right", "%ld",
            (long)indexes[0]);
      CHECK(at[0].x < at[1].x && at[1].x < at[2].x, "and so do their positions", "%g %g", at[0].x, at[1].x);
    }
  }
  NEAR(x, CTLineGetTypographicBounds(line, NULL, NULL, NULL), 0.01, "the runs fill the line");
  CFRelease(line);
}

// Any mixture of letters, marks, numbers, spaces, isolates and emoji, broken, cut and aligned in every way: characters
// fill their line, in whatever order, and points and carets stay in the text.
static void random_texts(void) {
  NSArray *pieces = @[
    @"a", @"Bc", @" ", @"  ", @"\u05D0", @"\u05D1\u05B7", @"\u0644\u0627", @"\u0628", @"\u0645\u064E", @"12", @"\u0663",
    @".", @"(", @")", @"\n", @"\t", @"\u2067", @"\u2069", @"\u200F", @"\U0001F600", @"\u200C", @"-", @"\u2028"
  ];
  unsigned seed = 7;
  int wrong = 0;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(80, 60), NO, 1);
  for (int k = 0; k < 400 && wrong < 5; k++) {
    NSMutableString *s = [NSMutableString string];
    for (int n = rand_r(&seed) % 24; n >= 0; n--) [s appendString:pieces[rand_r(&seed) % pieces.count]];
    CGFloat width = rand_r(&seed) % 3 ? 20 + rand_r(&seed) % 120 : 0;
    ApxTextLayout *l = layout(s, (NSWritingDirection)(rand_r(&seed) % 3) - 1, rand_r(&seed) % 5, width);
    l.maximumNumberOfLines = rand_r(&seed) % 3;
    l.truncation = rand_r(&seed) % 6;
    [l drawAtPoint:CGPointZero];
    [l drawRange:NSMakeRange(rand_r(&seed) % s.length, 3) atPoint:CGPointZero color:[UIColor redColor]];
    for (ApxTextLine *line in l.lines) {
      CGFloat filled = 0;
      NSUInteger end = NSMaxRange(line.range), text = NSMaxRange(line.visibleRange);
      for (NSValue *v in [l rectsForRange:line.visibleRange]) filled += v.CGRectValue.size.width;
      bool whole = !line.truncated && fabs(filled - line.usedRect.size.width) > 0.02;
      NSUInteger at = [l closestIndexToPoint:CGPointMake(rand_r(&seed) % 100, CGRectGetMidY(line.rect))];
      bool astray = at < line.range.location || at > end;
      for (NSUInteger i = line.range.location; i < text && !line.truncated; i++) {
        CGFloat x = [l caretRectForIndex:i].origin.x - line.usedRect.origin.x;
        if (x < -0.02 || x > line.usedRect.size.width + 0.02) astray = true;
      }
      if (!whole && !astray) continue;
      wrong++;
      printf("random text %d: %s, %g of %g\n", k, astray ? "a caret outside" : "a line not filled", filled,
             line.usedRect.size.width);
    }
  }
  UIGraphicsEndImageContext();
  CHECK(!wrong, "random texts", "%d wrong", wrong);
}

void right_to_left(void) {
  order();
  arabic();
  places();
  core_text_runs();
  random_texts();
}
