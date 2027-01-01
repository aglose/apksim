#import "../../frameworks/UIKit/gfx/ApxTextLayout.h"
#import "check.h"
#import <UIKit/UIKit.h>

static NSDictionary *with(UIFont *f) { return @{NSFontAttributeName : f}; }
static CGFloat width(NSString *s, UIFont *f) { return [s sizeWithAttributes:with(f)].width; }

static ApxTextLayout *layout(NSString *s, UIFont *f, CGFloat w, NSInteger lines, NSLineBreakMode mode) {
  ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:[[NSAttributedString alloc] initWithString:s
                                                                                                     attributes:with(f)]
                                                                size:CGSizeMake(w, CGFLOAT_MAX)];
  l.maximumNumberOfLines = lines;
  l.truncation = mode;
  return l;
}
static NSString *lines(ApxTextLayout *l) {  // "Hello |world"
  NSMutableArray *all = [NSMutableArray array];
  for (ApxTextLine *line in l.lines) [all addObject:[l.attributedString.string substringWithRange:line.range]];
  return [all componentsJoinedByString:@"|"];
}

static void metrics(void) {
  // Widths Xcode gives labels of these texts, in the real San Francisco: ours may be 2 % off.
  UIFont *f17 = [UIFont systemFontOfSize:17];
  NEAR(width(@"Label", f17), 41.5, 1, "width of Label");
  NEAR(width(@"Title", f17), 33.5, 1, "width of Title");
  NEAR(width(@"Button", [UIFont systemFontOfSize:15]), 46, 1, "width of Button");
  CGSize s = [@"Hello" sizeWithAttributes:with(f17)];
  NEAR(s.height, 20.287, 0.01, "height of one line");
  NEAR([@"a\nb" sizeWithAttributes:with(f17)].height, 2 * 20.287, 0.02, "height of two lines");
  NEAR(width(@"a b", f17), width(@"a", f17) + width(@" ", f17) + width(@"b", f17), 0.01, "widths add up");
  NEAR([@"" sizeWithAttributes:with(f17)].width, 0, 0, "empty string");
  NEAR(width(@"\U0001F468\u200D\U0001F469\u200D\U0001F467", f17), width(@"\U0001F468", f17), 0.5,
       "a family is one emoji wide");
  NEAR(width(@"e\u0301", f17), width(@"e", f17), 0.01, "combining accents take no room");
  NSDictionary *spaced = @{NSFontAttributeName : f17, NSKernAttributeName : @2};
  NEAR([@"abc" sizeWithAttributes:spaced].width, width(@"abc", f17) + 6, 0.01, "kern is added after every character");
  __block int wrong = 0;
  CGFloat w = width(@"The quick brown fox", f17);
  dispatch_apply(8, dispatch_get_global_queue(0, 0), ^(size_t i) {
    for (int k = 0; k < 20; k++)
      if (fabs(width(@"The quick brown fox", [UIFont systemFontOfSize:17]) - w) > 1e-9) wrong++;
  });
  CHECK(!wrong, "measuring on many threads", "%d differ", wrong);
}

static void breaking(void) {
  UIFont *f = [UIFont fontWithName:@"Courier" size:10];  // every character is 6 points wide
  CGFloat c = width(@"x", f);
  NEAR(c, 6, 0.02, "Courier's width");
  SAME(lines(layout(@"Hello brave new world", f, 11 * c, 0, 0)), @"Hello brave |new world",
       "breaks at spaces, which hang over the edge");
  SAME(lines(layout(@"Hello brave new world", f, 10.5 * c, 0, 0)), @"Hello |brave new |world",
       "breaks before the word that does not fit");
  SAME(lines(layout(@"abcdefghij", f, 4 * c, 0, 0)), @"abcd|efgh|ij", "a long word is cut");
  SAME(lines(layout(@"ab cdefghij", f, 4 * c, 0, 0)), @"ab |cdef|ghij", "a long word starts on its own line");
  SAME(lines(layout(@"well-known fact", f, 6 * c, 0, 0)), @"well-|known |fact", "breaks after a hyphen");
  SAME(lines(layout(@"one\ntwo\r\nthree\n\nx", f, 100, 0, 0)), @"one\n|two\r\n|three\n|\n|x", "newlines");
  SAME(lines(layout(@"one\n", f, 100, 0, 0)), @"one\n", "a last newline adds no line");
  SAME(lines(layout(@"Hello world", f, 7 * c, 0, NSLineBreakByCharWrapping)), @"Hello w|orld",
       "NSLineBreakByCharWrapping");
  SAME(lines(layout(@"a\u00A0b\u00A0c d", f, 3 * c, 0, 0)), @"a\u00A0b|\u00A0c |d", "no-break spaces");
  SAME(lines(layout(@"\u4F60\u597D\uFF0C\u4E16\u754C", f, 2.2 * width(@"\u4F60", f), 0, 0)),
       @"\u4F60|\u597D\uFF0C|\u4E16\u754C", "Chinese: not before a comma");

  ApxTextLayout *l = layout(@"Hello brave new world", f, 11 * c, 1, NSLineBreakByTruncatingTail);
  ApxTextLine *first = l.lines[0];
  CHECK(l.lines.count == 1 && l.truncated && first.truncated, "truncated", "%lu lines", (unsigned long)l.lines.count);
  CHECK(NSEqualRanges(first.visibleRange, NSMakeRange(0, 10)), "tail truncation", "%s",
        NSStringFromRange(first.visibleRange).UTF8String);
  CHECK(l.usedSize.width <= 11 * c + 0.1, "truncated width", "%g", l.usedSize.width);
  l = layout(@"Hello brave new world", f, 11 * c, 2, NSLineBreakByTruncatingTail);
  CHECK(l.lines.count == 2 && !l.truncated, "two lines hold it", "%s", lines(l).UTF8String);
  l = layout(@"Hello brave new world", f, 11 * c, 1, NSLineBreakByTruncatingHead);
  CHECK(NSEqualRanges([l.lines[0] visibleRange], NSMakeRange(12, 9)), "head truncation", "%s",
        NSStringFromRange([l.lines[0] visibleRange]).UTF8String);
  l = layout(@"one\ntwo", f, 100, 1, NSLineBreakByTruncatingTail);
  CHECK(l.truncated && l.usedSize.width > 3.5 * c, "later paragraphs are left out with an ellipsis", "%g",
        l.usedSize.width);

  l = layout(@"Hello brave new world", f, 60, 1, NSLineBreakByTruncatingTail);
  l.minimumScaleFactor = 0.4;
  CHECK(!l.truncated && l.actualScaleFactor < 0.5 && l.actualScaleFactor > 0.44, "minimumScaleFactor", "%g",
        l.actualScaleFactor);

  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  p.lineSpacing = 5;
  p.paragraphSpacing = 7;
  NSDictionary *a = @{NSFontAttributeName : f, NSParagraphStyleAttributeName : p};
  CGFloat h = f.lineHeight;
  NEAR([@"a\nb" sizeWithAttributes:a].height, 2 * h + 12, 0.01, "line and paragraph spacing");
  p.lineSpacing = p.paragraphSpacing = 0;
  p.minimumLineHeight = 30;
  a = @{NSFontAttributeName : f, NSParagraphStyleAttributeName : [p copy]};
  NEAR([@"a\nb" sizeWithAttributes:a].height, 60, 0.01, "minimumLineHeight");
  p.minimumLineHeight = 0;
  p.lineHeightMultiple = 2;
  a = @{NSFontAttributeName : f, NSParagraphStyleAttributeName : [p copy]};
  NEAR([@"a" sizeWithAttributes:a].height, 2 * h, 0.01, "lineHeightMultiple");

  CGRect box = [@"Hello brave new world" boundingRectWithSize:CGSizeMake(11 * c, CGFLOAT_MAX)
                                                      options:NSStringDrawingUsesLineFragmentOrigin
                                                   attributes:with(f)
                                                      context:nil];
  RECT(box, 0, 0, 11 * c, 2 * h, 0.05, "boundingRectWithSize:");
  box = [@"Hello brave new world" boundingRectWithSize:CGSizeMake(11 * c, CGFLOAT_MAX)
                                               options:0
                                            attributes:with(f)
                                               context:nil];
  NEAR(box.size.height, h, 0.05, "boundingRectWithSize: without a line fragment origin is one line");

  NSMutableAttributedString *mixed =
      [[NSMutableAttributedString alloc] initWithString:@"small BIG" attributes:with([UIFont systemFontOfSize:10])];
  [mixed addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:40] range:NSMakeRange(6, 3)];
  NEAR(mixed.size.height, [UIFont systemFontOfSize:40].lineHeight, 0.01, "the tallest font gives the line's height");
  NEAR(mixed.size.width, width(@"small ", [UIFont systemFontOfSize:10]) + width(@"BIG", [UIFont systemFontOfSize:40]),
       0.01, "runs of two fonts");
}

static void positions(void) {
  UIFont *f = [UIFont fontWithName:@"Courier" size:10];
  CGFloat c = width(@"x", f), h = f.lineHeight;
  ApxTextLayout *l = layout(@"Hello brave new world", f, 11 * c, 0, 0);
  CHECK([l closestIndexToPoint:CGPointMake(2.4 * c, 2)] == 2 && [l closestIndexToPoint:CGPointMake(2.6 * c, 2)] == 3,
        "closestIndexToPoint:", "%lu", (unsigned long)[l closestIndexToPoint:CGPointMake(2.4 * c, 2)]);
  CHECK([l closestIndexToPoint:CGPointMake(-5, h * 1.5)] == 12, "second line's start", "wrong");
  CHECK([l closestIndexToPoint:CGPointMake(500, 500)] == 21, "below and right: the end", "wrong");
  CHECK([l characterIndexAtPoint:CGPointMake(2.6 * c, 2)] == 2 &&
            [l characterIndexAtPoint:CGPointMake(10.5 * c, h * 1.5)] == NSNotFound,
        "characterIndexAtPoint:", "wrong");
  RECT([l caretRectForIndex:14], 2 * c, h, 0, h, 1, "caretRectForIndex:");
  NSArray *r = [l rectsForRange:NSMakeRange(6, 9)];
  CHECK(r.count == 2, "rectsForRange:", "%lu rects", (unsigned long)r.count);
  RECT([r[1] CGRectValue], 0, h, 3 * c, h, 0.1, "rectsForRange: second line");
  l = layout(@"ab\n", f, 100, 0, 0);
  RECT([l caretRectForIndex:3], 0, h, 0, h, 1, "caret after the last newline");
  l.lineAfterLastNewline = YES;
  CHECK(l.lines.count == 2, "lineAfterLastNewline", "%lu lines", (unsigned long)l.lines.count);
  l = layout(@"a\U0001F600b", f, 100, 0, 0);
  CGFloat e = [l caretRectForIndex:3].origin.x;
  CHECK([l closestIndexToPoint:CGPointMake(e - 1, 2)] == 3 &&
            [l caretRectForIndex:2].origin.x == [l caretRectForIndex:1].origin.x,
        "never inside an emoji", "wrong");
}

// Several characters that show as one picture are one for measuring, breaking and carets.
static void emoji(void) {
  UIFont *f = [UIFont systemFontOfSize:20];
  CGFloat one = width(@"\U0001F600", f);
  NSString *flag = @"\U0001F1EB\U0001F1F7", *other = @"\U0001F1EF\U0001F1F5";
  struct {
    const char *name;
    NSString *text;
  } all[] = {
      {"a flag", flag},
      {"a flag made of tags", @"\U0001F3F4\U000E0067\U000E0062\U000E0073\U000E0063\U000E0074\U000E007F"},
      {"a skin tone", @"\U0001F44D\U0001F3FD"},
      {"a skin tone of an older character", @"\u270C\U0001F3FD"},
      {"a family", @"\U0001F468\u200D\U0001F469\u200D\U0001F467"},
      {"a heart on fire", @"\u2764\uFE0F\u200D\U0001F525"},
      {"a keycap", @"7\uFE0F\u20E3"},
  };
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
    NSString *t = all[i].text, *two = [t stringByAppendingString:t];
    NEAR(width(t, f), one, 0.01, all[i].name);
    SAME(lines(layout(two, f, one * 1.5, 0, 0)), ([NSString stringWithFormat:@"%@|%@", t, t]), all[i].name);
    ApxTextLayout *l = layout(two, f, 1000, 0, 0);
    CGFloat last = [l caretRectForIndex:t.length - 1].origin.x;
    CHECK(last == [l caretRectForIndex:0].origin.x, all[i].name, "a caret inside, at %g", last);
    CHECK([l closestIndexToPoint:CGPointMake(one * 0.9, 5)] == t.length, all[i].name, "closest index: %lu",
          (unsigned long)[l closestIndexToPoint:CGPointMake(one * 0.9, 5)]);
  }
  NSString *three = [NSString stringWithFormat:@"%@%@\U0001F1E9", flag, other];
  SAME(lines(layout(three, f, one * 1.2, 0, 0)), ([NSString stringWithFormat:@"%@|%@|\U0001F1E9", flag, other]),
       "flags are pairs from the left");
  // No country XX: its letters, one character all the same.
  NSString *unknown = @"\U0001F1FD\U0001F1FD";
  NEAR(width(unknown, f), 2 * width(@"\U0001F1FD", f), 0.01, "an unknown flag is its letters");
  CHECK([layout(unknown, f, 1000, 0, 0) caretRectForIndex:2].origin.x == 0, "an unknown flag", "a caret inside");
  SAME(lines(layout([unknown stringByAppendingString:@"a"], f, one * 1.5, 0, 0)),
       ([NSString stringWithFormat:@"%@|a", unknown]), "an unknown flag does not break");
}

static CGRect ink(CGImageRef image, int threshold) {  // of pixels darker than white
  int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image), x0 = w, y0 = h, x1 = -1, y1 = -1;
  CGContextRef c = bitmap(w, h);
  CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++)
      if (at(c, x, y).a > threshold) x0 = MIN(x0, x), y0 = MIN(y0, y), x1 = MAX(x1, x), y1 = MAX(y1, y);
  CGContextRelease(c);
  return x1 < 0 ? CGRectNull : CGRectMake(x0, y0, x1 - x0 + 1, y1 - y0 + 1);
}
static UIImage *render(CGSize s, void (^draw)(void)) {
  UIGraphicsBeginImageContextWithOptions(s, NO, 1);
  draw();
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return i;
}

// Compare coverage rather than a particular font's outlines.
static int text_coverage(UIFontWeight weight) {
  UIImage *image = render(CGSizeMake(64, 64), ^{
    CGContextSetAlpha(UIGraphicsGetCurrentContext(), 0.5);
    [@"H" drawAtPoint:CGPointZero withAttributes:@{
      NSFontAttributeName : [UIFont systemFontOfSize:48 weight:weight],
      NSForegroundColorAttributeName : [UIColor colorWithWhite:0 alpha:0.5]
    }];
  });
  CGContextRef c = bitmap(64, 64);
  CGContextDrawImage(c, CGRectMake(0, 0, 64, 64), image.CGImage);
  int peak = 0, sum = 0;
  for (int y = 0; y < 64; y++)
    for (int x = 0; x < 64; x++) {
      int a = at(c, x, y).a;
      peak = MAX(peak, a);
      sum += a;
    }
  CGContextRelease(c);
  NEAR(peak, 64, 1, "text combines foreground and context alpha");
  return sum;
}

static void pixels(void) {
  int regular = text_coverage(UIFontWeightRegular), bold = text_coverage(UIFontWeightBold);
  CHECK(bold > regular, "bold H covers more pixels", "bold %d, regular %d", bold, regular);
  UIFont *f = [UIFont systemFontOfSize:50];
  UIImage *i = render(CGSizeMake(200, 100), ^{ [@"H" drawAtPoint:CGPointMake(20, 10) withAttributes:with(f)]; });
  CGRect r = ink(i.CGImage, 100);
  NEAR(CGRectGetMaxY(r), 10 + f.ascender, 1.1, "an H stands on the baseline");
  NEAR(r.size.height, f.capHeight, 1.1, "an H is capHeight high");
  CHECK(r.origin.x > 20 && r.origin.x < 28, "an H starts at the point", "%g", r.origin.x);
  UIFont *f20 = [UIFont systemFontOfSize:20];
  i = render(CGSizeMake(40, 30), ^{
    [@"\U0001F1EB\U0001F1F7" drawAtPoint:CGPointZero withAttributes:with(f20)];
  });
  r = ink(i.CGImage, 200);
  int y = (int)CGRectGetMidY(r);
  Px left = pixel(i.CGImage, (int)(r.origin.x + r.size.width * 0.17), y);
  Px middle = pixel(i.CGImage, (int)CGRectGetMidX(r), y);
  Px right = pixel(i.CGImage, (int)(r.origin.x + r.size.width * 0.83), y);
  CHECK(left.b > left.r + 60 && middle.r > 200 && middle.g > 200 && middle.b > 200 && right.r > right.b + 60,
        "the flag of France", "%d,%d,%d  %d,%d,%d  %d,%d,%d", left.r, left.g, left.b, middle.r, middle.g, middle.b,
        right.r, right.g, right.b);
  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  p.alignment = NSTextAlignmentRight;
  i = render(CGSizeMake(200, 100), ^{
    [@"H" drawInRect:CGRectMake(0, 0, 200, 100)
        withAttributes:@{NSFontAttributeName : f, NSParagraphStyleAttributeName : p}];
  });
  CHECK(CGRectGetMaxX(ink(i.CGImage, 100)) > 190, "right alignment", "ends at %g", CGRectGetMaxX(ink(i.CGImage, 100)));
  p = [p mutableCopy];
  p.alignment = NSTextAlignmentCenter;
  i = render(CGSizeMake(200, 100), ^{
    [@"H" drawInRect:CGRectMake(0, 0, 200, 100)
        withAttributes:@{NSFontAttributeName : f, NSParagraphStyleAttributeName : p}];
  });
  NEAR(CGRectGetMidX(ink(i.CGImage, 100)), 100, 1.5, "centre alignment");
  CATextLayer *layer = [CATextLayer layer];  // one that has attributed text says itself where that stands
  layer.frame = CGRectMake(0, 0, 200, 100);
  layer.string = [[NSAttributedString alloc] initWithString:@"H" attributes:with(f)];
  for (int k = 0; k < 2; k++) {
    layer.alignmentMode = k ? kCAAlignmentRight : kCAAlignmentCenter;
    i = render(CGSizeMake(200, 100), ^{ [layer renderInContext:UIGraphicsGetCurrentContext()]; });
    r = ink(i.CGImage, 100);
    CHECK(k ? CGRectGetMaxX(r) > 190 : fabs(CGRectGetMidX(r) - 100) < 1.5, "alignmentMode", "%g to %g", r.origin.x,
          CGRectGetMaxX(r));
  }

  i = render(CGSizeMake(100, 60), ^{
    [@" " drawAtPoint:CGPointZero
        withAttributes:@{NSFontAttributeName : f, NSBackgroundColorAttributeName : [UIColor redColor]}];
  });
  PIXEL(pixel(i.CGImage, 4, 30), 255, 0, 0, 255, 0, "background colour");
  i = render(CGSizeMake(100, 80), ^{
    [@"    " drawAtPoint:CGPointZero
          withAttributes:@{
            NSFontAttributeName : f,
            NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle),
            NSUnderlineColorAttributeName : [UIColor blueColor]
          }];
  });
  r = ink(i.CGImage, 100);
  CHECK(r.origin.y > f.ascender && r.size.height < 5, "underline", "%g high at %g", r.size.height, r.origin.y);
  PIXEL(pixel(i.CGImage, 20, (int)CGRectGetMidY(r)), 0, 0, 255, 255, 2, "underline colour");
  i = render(CGSizeMake(100, 80), ^{
    [@"M" drawAtPoint:CGPointZero
        withAttributes:@{
          NSFontAttributeName : [UIFont boldSystemFontOfSize:60],
          NSForegroundColorAttributeName : [UIColor greenColor]
        }];
  });
  bool green = false;
  for (int x = 0; x < 60; x++) {
    Px q = pixel(i.CGImage, x, 40);
    if (q.a > 250) green = q.g == 255 && q.r == 0;
  }
  CHECK(green, "foreground colour", "no solid green");

  NSTextAttachment *t = [[NSTextAttachment alloc] init];
  t.image = render(CGSizeMake(10, 10), ^{ [[UIColor redColor] setFill], UIRectFill(CGRectMake(0, 0, 10, 10)); });
  NSAttributedString *s = [NSAttributedString attributedStringWithAttachment:t];
  NEAR(s.size.width, 10, 0.01, "attachment width");
  i = render(CGSizeMake(30, 30), ^{ [s drawAtPoint:CGPointZero]; });
  RECT(ink(i.CGImage, 100), 0, [UIFont fontWithName:@"Helvetica" size:12].ascender - 10, 10, 10, 1.1,
       "attachment stands on the baseline");
}

static int strongest(NSString *s, CGFloat colour, CGFloat context) {  // the largest alpha of its pixels
  CGContextRef c = bitmap(40, 40);
  UIGraphicsPushContext(c);
  CGContextSetAlpha(c, context);
  [s drawAtPoint:CGPointMake(4, 4) withAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:24], NSForegroundColorAttributeName : [UIColor colorWithWhite:0 alpha:colour]}];
  UIGraphicsPopContext();
  int most = 0;
  for (int i = 0; i < 40 * 40; i++) most = MAX(most, at(c, i % 40, i / 40).a);
  CGContextRelease(c);
  return most;
}
static void faded(void) {  // as on the simulator: an emoji takes the alpha of the context, but not that of its colour, unless it is 0
  NSString *face = @"\U0001F600";
  // Destination-out needs the existing backdrop even when a run may contain emoji.
  CGContextRef c = bitmap(64, 48);
  CGContextFillRect(c, CGRectMake(0, 0, 64, 48));
  UIGraphicsPushContext(c);
  CGContextSetAlpha(c, 0.5);
  CGContextSetBlendMode(c, kCGBlendModeDestinationOut);
  [@"H…" drawAtPoint:CGPointMake(4, 4) withAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:24]}];
  UIGraphicsPopContext();
  int least = 255;
  for (int i = 0; i < 64 * 48; i++) least = MIN(least, at(c, i % 64, i / 64).a);
  NEAR(least, 127, 2, "destination-out text");
  CGContextRelease(c);
  NEAR(strongest(face, 1, 1), 255, 0, "an emoji");
  NEAR(strongest(face, 0.25, 1), 255, 0, "an emoji in a faint colour");
  NEAR(strongest(face, 0, 1), 0, 0, "an emoji in a clear colour");
  NEAR(strongest(face, 1, 0.5), 128, 2, "an emoji in a faint context");
  NEAR(strongest(@"H", 0.5, 0.5), 64, 2, "a letter in both");
}

void text(void) {
  metrics();
  breaking();
  positions();
  emoji();
  faded();
  pixels();
}
