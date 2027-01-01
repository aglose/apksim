// Core Text as text views that draw themselves use it: text in shapes, room for pictures, tokens, columns, font tables.
#import "check.h"
#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>

static NSAttributedString *courier(NSString *s, NSDictionary *more) {  // every letter is 6 wide, a line 10 high
  NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary:more];
  a[(__bridge id)kCTFontAttributeName] = [UIFont fontWithName:@"Courier" size:10];
  return [[NSAttributedString alloc] initWithString:s attributes:a];
}
static NSArray *lines_of(CTFrameRef f) { return (__bridge NSArray *)CTFrameGetLines(f); }
static NSString *text_of(NSString *s, id line) {
  CFRange r = CTLineGetStringRange((__bridge CTLineRef)line);
  return [s substringWithRange:NSMakeRange((NSUInteger)r.location, (NSUInteger)r.length)];
}
static CTFrameRef CF_RETURNS_RETAINED frame_in(CGPathRef path, NSAttributedString *s, NSDictionary *options) {
  CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)s);
  CTFrameRef f = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, (__bridge CFDictionaryRef)options);
  CFRelease(setter);
  return f;
}

static int deallocated;
static void gone(void *info) { deallocated++; }
static CGFloat ascent(void *info) { return ((CGFloat *)info)[0]; }
static CGFloat descent(void *info) { return ((CGFloat *)info)[1]; }
static CGFloat width(void *info) { return ((CGFloat *)info)[2]; }
static void delegates(void) {
  static CGFloat size[] = {30, 12, 40};
  CTRunDelegateCallbacks callbacks = {kCTRunDelegateVersion1, gone, ascent, descent, width};
  @autoreleasepool {
    CTRunDelegateRef d = CTRunDelegateCreate(&callbacks, size);
    CHECK(CTRunDelegateGetRefCon(d) == size, "CTRunDelegateGetRefCon", "not what was given");
    NSMutableAttributedString *s = [courier(@"ab\uFFFCcd", nil) mutableCopy];
    [s addAttribute:(__bridge id)kCTRunDelegateAttributeName value:CFBridgingRelease(d) range:NSMakeRange(2, 1)];
    CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)s);
    CGFloat a = 0, b = 0;
    NEAR(CTLineGetTypographicBounds(l, &a, &b, NULL), 24 + 40, 0.05, "a run delegate's width");
    NEAR(a, 30, 0, "a run delegate's ascent");
    NEAR(b, 12, 0, "a run delegate's descent");
    NEAR(CTLineGetOffsetForStringIndex(l, 3, NULL), 52, 0.03, "what follows a run delegate");
    NSArray *runs = (__bridge NSArray *)CTLineGetGlyphRuns(l);
    CHECK(runs.count == 3, "a run delegate has its own run", "%lu", (unsigned long)runs.count);
    if (runs.count == 3) {
      CTRunRef r = (__bridge CTRunRef)runs[1];
      NEAR(CTRunGetTypographicBounds(r, CFRangeMake(0, 0), &a, &b, NULL), 40, 0, "the width of its run");
      CHECK(a == 30 && b == 12, "its run's ascent and descent", "%g %g", a, b);
      CHECK(CFDictionaryGetValue(CTRunGetAttributes(r), kCTRunDelegateAttributeName), "its run knows the delegate",
            "no");
    }
    CFRelease(l);
    CHECK(!deallocated, "a run delegate lives as long as the text", "gone");
  }
  CHECK(deallocated == 1, "a run delegate's dealloc", "%d calls", deallocated);
}

static void tokens(void) {
  NSString *text = @"Hello brave new world";
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)courier(text, nil)),
            token = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)courier(
                @"[more]",
                @{@"mine" : @1}));
  CTLineRef cut = CTLineCreateTruncatedLine(l, 80, kCTLineTruncationEnd, token);
  CHECK(cut && CTLineGetTypographicBounds(cut, NULL, NULL, NULL) <= 80, "a cut line's width", "%g",
        cut ? CTLineGetTypographicBounds(cut, NULL, NULL, NULL) : -1);
  if (cut) {
    CTRunRef last = (__bridge CTRunRef)[(__bridge NSArray *)CTLineGetGlyphRuns(cut) lastObject];
    CHECK(CFDictionaryGetValue(CTRunGetAttributes(last), (__bridge void *)@"mine"), "the token is at the end",
          "it is not");
    CHECK(CTLineGetGlyphCount(cut) == 13, "as much as there is room for", "%ld", (long)CTLineGetGlyphCount(cut));
    CFRelease(cut);
  }
  cut = CTLineCreateTruncatedLine(l, 80, kCTLineTruncationStart, token);
  if (cut) {
    CTRunRef first = (__bridge CTRunRef)[(__bridge NSArray *)CTLineGetGlyphRuns(cut) firstObject];
    CHECK(CFDictionaryGetValue(CTRunGetAttributes(first), (__bridge void *)@"mine"), "the token is at the start",
          "it is not");
    CFRelease(cut);
  }
  cut = CTLineCreateTruncatedLine(l, 20, kCTLineTruncationEnd, token);
  CHECK(!cut, "a line without room for the token", "there is one");
  if (cut) CFRelease(cut);
  cut = CTLineCreateTruncatedLine(l, 200, kCTLineTruncationEnd, token);
  CHECK(cut && CTLineGetGlyphCount(cut) == 21, "a line that fits stays", "it does not");
  if (cut) CFRelease(cut);
  cut = CTLineCreateTruncatedLine(l, 80, kCTLineTruncationEnd, NULL);
  CHECK(cut && CTLineGetGlyphCount(cut) == 13, "a line cut without a token", "%ld",
        cut ? (long)CTLineGetGlyphCount(cut) : -1);
  if (cut) CFRelease(cut);
  cut = CTLineCreateJustifiedLine(l, 1, 200);
  NEAR(cut ? CTLineGetTypographicBounds(cut, NULL, NULL, NULL) : 0, 200, 0.1, "a justified line is as wide as asked");
  if (cut) CFRelease(cut);
  CFRelease(token);
  CFRelease(l);
}

static void paths(void) {
  NSString *text = [@"" stringByPaddingToLength:400 withString:@"abcd " startingAtIndex:0];
  // 150 x 100 with a hole from 60 to 90, between 20 and 60 from the bottom.
  CGMutablePathRef path = CGPathCreateMutable();
  CGPathAddRect(path, NULL, CGRectMake(0, 0, 150, 100));
  CGPathAddRect(path, NULL, CGRectMake(60, 20, 30, 40));
  CTFrameRef f = frame_in(path, courier(text, nil), nil);
  NSArray *lines = lines_of(f);
  CGPoint at[64];
  CTFrameGetLineOrigins(f, CFRangeMake(0, 0), at);
  NSUInteger left = 0, right = 0, whole = 0, inside = 0;
  for (NSUInteger i = 0; i < lines.count && i < 64; i++) {
    CGFloat w = CTLineGetTypographicBounds((__bridge CTLineRef)lines[i], NULL, NULL, NULL) -
                CTLineGetTrailingWhitespaceWidth((__bridge CTLineRef)lines[i]);
    BOOL beside = at[i].y - 2.4 < 60 && at[i].y + 7.5 > 20;
    if (beside && at[i].x < 60 && at[i].x + w > 60.01) inside++;
    if (at[i].x >= 90) right++;
    else if (beside) left++;
    else whole++;
  }
  CHECK(left >= 3 && left == right && !inside, "text goes around a hole", "%lu left, %lu right, %lu in it",
        (unsigned long)left, (unsigned long)right, (unsigned long)inside);
  CHECK(whole >= 5, "above and below the hole lines are whole", "%lu", (unsigned long)whole);
  CFRelease(f);
  // With both of the winding rule's rectangles in the same direction there is no hole.
  f = frame_in(
      path, courier(text, nil),
      @{(__bridge id)kCTFramePathFillRuleAttributeName : @(kCTFramePathFillWindingNumber)});
  CHECK(lines_of(f).count == 10, "the winding rule", "%lu lines", (unsigned long)lines_of(f).count);
  CFRelease(f);
  CGPathRelease(path);

  CGPathRef disc = CGPathCreateWithEllipseInRect(CGRectMake(0, 0, 200, 200), NULL);
  f = frame_in(disc, courier([text stringByAppendingString:text], nil), nil);
  lines = lines_of(f);
  CTFrameGetLineOrigins(f, CFRangeMake(0, 0), at);
  CHECK(lines.count > 10 && at[0].x > at[lines.count / 2].x + 30 && at[lines.count - 1].x > at[lines.count / 2].x + 30,
        "lines in a disc begin at its edge", "%lu lines, %g %g %g", (unsigned long)lines.count, at[0].x,
        at[lines.count / 2].x, at[lines.count - 1].x);
  CFRelease(f);
  CGPathRelease(disc);

  CGPathRef box = CGPathCreateWithRect(CGRectMake(0, 0, 100, 67), NULL);
  text = @"Hello brave new world";
  f = frame_in(box, courier(text, @{(__bridge id)kCTVerticalFormsAttributeName : @YES}),
               @{(__bridge id)kCTFrameProgressionAttributeName : @(kCTFrameProgressionRightToLeft)});
  lines = lines_of(f);
  CTFrameGetLineOrigins(f, CFRangeMake(0, 0), at);
  CHECK(lines.count == 2 && [text_of(text, lines[0]) isEqualToString:@"Hello brave "],
        "columns as long as the box is high", "%lu", (unsigned long)lines.count);
  CHECK(at[0].x > 90 && at[0].x < 100 && at[0].x - at[1].x > 8 && at[0].y == 67, "columns begin at the top right",
        "%g %g, %g %g", at[0].x, at[0].y, at[1].x, at[1].y);
  CFRelease(f);
  CGPathRelease(box);
}

static void names(void) {
  CTFontRef f = CTFontCreateWithName(CFSTR("Courier-Bold"), 20, NULL);
  SAME(CFBridgingRelease(CTFontCopyName(f, kCTFontFamilyNameKey)), @"Courier", "a font's family name");
  SAME(CFBridgingRelease(CTFontCopyName(f, kCTFontPostScriptNameKey)), @"Courier-Bold", "a font's PostScript name");
  CFRelease(f);
  f = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 20, NULL);
  NSData *head = CFBridgingRelease(CTFontCopyTable(f, kCTFontTableHead, 0));
  const uint8_t *b = head.bytes;
  CHECK(head.length >= 54 && b[12] == 0x5F && b[13] == 0x0F && b[14] == 0x3C && b[15] == 0xF5, "a font's head table",
        "%lu bytes", (unsigned long)head.length);
  if (head.length >= 20) NEAR(b[18] << 8 | b[19], CTFontGetUnitsPerEm(f), 0, "units per em are those of the table");
  NSArray *tags = CFBridgingRelease(CTFontCopyAvailableTables(f, 0));
  bool cmap = false;
  for (CFIndex i = 0; i < CFArrayGetCount((__bridge CFArrayRef)tags); i++)
    cmap |= (uint32_t)(uintptr_t)CFArrayGetValueAtIndex((__bridge CFArrayRef)tags, i) == kCTFontTableCmap;
  CHECK(cmap, "the list of a font's tables", "without cmap");
  CHECK(CTFontGetGlyphCount(f) > 200, "CTFontGetGlyphCount", "%ld", (long)CTFontGetGlyphCount(f));
  NSCharacterSet *set = CFBridgingRelease(CTFontCopyCharacterSet(f));
  CHECK([set characterIsMember:'a'] && ![set characterIsMember:0xE123], "CTFontCopyCharacterSet", "not right");
  CFRelease(f);

  // The families for Chinese, Japanese and Korean that every iPhone has, and the names that stand for them since iOS 9.
  for (NSString *name in @[
         @"PingFangSC-Regular", @"PingFangTC-Semibold", @"HiraginoSans-W3", @"AppleSDGothicNeo-Bold",
         @"AppleColorEmoji", @"Heiti SC", @"STHeitiSC-Light"
       ])
    CHECK([UIFont fontWithName:name size:12].pointSize == 12, "a font that every iPhone has", "%s", name.UTF8String);
  SAME([UIFont fontWithName:@"PingFangSC-Regular" size:12].familyName, @"PingFang SC", "PingFang's family");
  CHECK([[UIFont familyNames] containsObject:@"PingFang SC"] && ![[UIFont familyNames] containsObject:@"Heiti SC"],
        "the family list has the names of today", "it does not");
}

// How far the ink of a letter leans to the right from its foot to its head, in pixels.
static double lean(CGContextRef c, int w, int h) {
  double first = -1, last = -1;
  for (int y = 0; y < h; y++) {
    double ink = 0, sum = 0;
    for (int x = 0; x < w; x++) {
      int a = at(c, x, y).a;
      ink += a, sum += a * x;
    }
    if (ink > 200) last = sum / ink, first = first < 0 ? last : first;
  }
  CGContextRelease(c);
  return first - last;
}
// Chinese text is slanted by a font's matrix, because its fonts have no italics.
static void slanted(void) {
  CGAffineTransform m = CGAffineTransformMake(1, 0, 0.5, 1, 0, 0);
  UIFontDescriptor *d = [UIFontDescriptor fontDescriptorWithName:@"Helvetica" matrix:m];
  UIFont *f = [UIFont fontWithDescriptor:d size:40], *upright = [UIFont fontWithName:@"Helvetica" size:40];
  CHECK(d.matrix.c == 0.5 && f.fontDescriptor.matrix.c == 0.5 && [f fontWithSize:12].fontDescriptor.matrix.c == 0.5 &&
            CGAffineTransformIsIdentity(upright.fontDescriptor.matrix) && ![f isEqual:upright] &&
            CTFontGetMatrix((__bridge CTFontRef)f).c == 0.5,
        "a font keeps its matrix", "%g", f.fontDescriptor.matrix.c);
  NEAR([@"l" sizeWithAttributes:@{NSFontAttributeName : f}].width,
       [@"l" sizeWithAttributes:@{NSFontAttributeName : upright}].width, 0.01, "and its letters their widths");
  double leans[3];
  for (int i = 0; i < 3; i++) {
    CGContextRef c = bitmap(60, 60);
    CTFontRef made = CTFontCreateWithName(CFSTR("Helvetica"), 40, i ? &m : NULL);
    if (i < 2) {
      CGGlyph l = 0;
      CTFontGetGlyphsForCharacters(made, (const UniChar[]){'l'}, &l, 1);
      CTFontDrawGlyphs(made, &l, &(CGPoint){10, 15}, 1, c);
    } else {
      CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc]
          initWithString:@"l" attributes:@{NSFontAttributeName : (__bridge id)made}]);
      CGContextSetTextPosition(c, 10, 15);
      CTLineDraw(line, c);
      CFRelease(line);
    }
    CFRelease(made);
    leans[i] = lean(c, 60, 60);
  }
  NEAR(leans[0], 0, 0.1, "an upright letter");
  NEAR(leans[1], 14.5, 1.5, "a slanted glyph");
  NEAR(leans[2], leans[1], 0.3, "a slanted line");
}

// A label with an outline: a subclass sets the mode and has the label draw the text again.
@interface Outlined : UILabel
@end
@implementation Outlined
- (void)drawTextInRect:(CGRect)rect {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSetTextDrawingMode(c, kCGTextStroke);
  CGContextSetLineWidth(c, 2);
  [super drawTextInRect:rect];
}
@end
static void outlined(void) {
  Px middle[2];
  int red[2] = {0, 0};
  for (int i = 0; i < 2; i++) {
    UILabel *l = [[i ? [Outlined class] : [UILabel class] alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
    l.font = [UIFont boldSystemFontOfSize:90];
    l.textAlignment = NSTextAlignmentCenter;
    l.textColor = UIColor.redColor;
    l.text = @"I";
    CGContextRef c = bitmap(100, 100);
    [l.layer renderInContext:c];
    middle[i] = at(c, 50, 50);
    for (int x = 0; x < 100; x++) red[i] += at(c, x, 50).a > 100 && at(c, x, 50).r > 200;
    CGContextRelease(c);
  }
  PIXEL(middle[0], 255, 0, 0, 255, 1, "a letter is filled");
  PIXEL(middle[1], 0, 0, 0, 0, 1, "one with an outline is not");
  CHECK(red[1] >= 3 && red[1] <= 6 && red[0] > 2 * red[1], "its outline has the text's colour", "%d of %d", red[1],
        red[0]);
}

static int links(void) {  // whether Core Text draws a link in blue: it knows no links
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)
      courier(@"HHHH", @{NSLinkAttributeName : @"x:", NSForegroundColorAttributeName : UIColor.redColor}));
  CGContextRef c = bitmap(40, 20);
  CGContextSetTextPosition(c, 2, 6);
  CTLineDraw(l, c);
  int blue = 0, red = 0;
  for (int y = 0; y < 20; y++)
    for (int x = 0; x < 40; x++) {
      Px p = at(c, x, y);
      blue += p.a > 100 && p.b > p.r;
      red += p.a > 100 && p.r > 200;
    }
  CGContextRelease(c);
  CFRelease(l);
  return red > 10 ? blue : -1;
}

void shapes(void) {
  slanted();
  outlined();
  delegates();
  tokens();
  paths();
  names();
  CHECK(!links(), "Core Text draws a link as its attributes say", "%d", links());
}
