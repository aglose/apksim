#import "check.h"
#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>
#include <string.h>

static NSAttributedString *styled(NSString *s, id font) {
  return [[NSAttributedString alloc] initWithString:s attributes:@{(__bridge NSString *)kCTFontAttributeName : font}];
}
static CGRect ink(CGContextRef c) {  // from the bottom left
  int x0 = 1 << 20, y0 = 1 << 20, x1 = -1, y1 = -1, w = (int)CGBitmapContextGetWidth(c),
      h = (int)CGBitmapContextGetHeight(c);
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++)
      if (at(c, x, y).a > 100) x0 = MIN(x0, x), y0 = MIN(y0, h - y - 1), x1 = MAX(x1, x), y1 = MAX(y1, h - y - 1);
  return x1 < 0 ? CGRectNull : CGRectMake(x0, y0, x1 - x0 + 1, y1 - y0 + 1);
}

static void fonts(void) {
  CTFontRef f = CTFontCreateWithName(CFSTR("Courier"), 10, NULL);
  id keep = CFBridgingRelease(f);
  SAME(CFBridgingRelease(CTFontCopyPostScriptName(f)), @"Courier", "CTFontCopyPostScriptName");
  NEAR(CTFontGetSize(f), 10, 0, "CTFontGetSize");
  NEAR(CTFontGetAscent(f), 7.539, 0.01, "CTFontGetAscent");
  NEAR(CTFontGetDescent(f), 2.461, 0.01, "CTFontGetDescent is positive");
  CHECK([keep isKindOfClass:[UIFont class]], "a CTFont is a UIFont", "%s", object_getClassName(keep));
  CGGlyph glyphs[2];
  CGSize advances[2];
  CHECK(CTFontGetGlyphsForCharacters(f, (const UniChar[]){'a', 'b'}, glyphs, 2), "CTFontGetGlyphsForCharacters",
        "failed");
  NEAR(CTFontGetAdvancesForGlyphs(f, kCTFontOrientationDefault, glyphs, advances, 2), 12, 0.02,
       "CTFontGetAdvancesForGlyphs");
  NEAR(advances[1].width, 6, 0.01, "advance of one glyph");

  CTFontRef system = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 100, NULL);
  UniChar text[] = {'H', ' '};
  CTFontGetGlyphsForCharacters(system, text, glyphs, 2);
  CGPathRef p = CTFontCreatePathForGlyph(system, glyphs[0], NULL);
  CGRect box = CGPathGetPathBoundingBox(p);
  NEAR(box.origin.y, 0, 0.1, "the path of an H starts at the baseline");
  NEAR(CGRectGetMaxY(box), CTFontGetCapHeight(system), 0.5, "the path of an H goes up");
  CGPathRelease(p);
  p = CTFontCreatePathForGlyph(system, glyphs[1], NULL);
  CHECK(!p, "a space has no path", "it has");
  CGPathRelease(p);
  CTFontRef bold = CTFontCreateCopyWithSymbolicTraits(system, 0, NULL, kCTFontTraitBold, kCTFontTraitBold);
  CHECK(bold && CTFontGetSymbolicTraits(bold) & kCTFontTraitBold, "bold copy", "not bold");
  NEAR(CTFontGetSize(bold), 100, 0, "size 0 keeps the size");
  if (bold) CFRelease(bold);
  CFRelease(system);
}

// Who shapes text himself reads the font's tables, so a glyph has the number that it has there.
static unsigned u16(const uint8_t *p) { return (unsigned)p[0] << 8 | p[1]; }
static unsigned u32(const uint8_t *p) { return u16(p) << 16 | u16(p + 2); }
static unsigned mapped(NSData *cmap, unsigned c) {  // by the table's format 4
  const uint8_t *t = cmap.bytes, *m = NULL;
  for (unsigned i = 0; i < u16(t + 2); i++) if (u16(t + u32(t + 8 + 8 * i)) == 4) m = t + u32(t + 8 + 8 * i);
  if (!m) return 0;
  unsigned n = u16(m + 6);  // twice the number of segments
  for (unsigned i = 0; i < n; i += 2) {
    if (c > u16(m + 14 + i)) continue;
    const uint8_t *start = m + 16 + n + i, *offset = start + 2 * n;
    if (c < u16(start)) return 0;
    if (!u16(offset)) return (c + u16(start + n)) & 0xFFFF;
    unsigned g = u16(offset + u16(offset) + 2 * (c - u16(start)));
    return g ? (g + u16(start + n)) & 0xFFFF : 0;
  }
  return 0;
}
static void numbers(void) {
  for (NSString *name in @[@"Helvetica", @"Courier"]) for (int size = 10; size <= 40; size += 30) {
    id keep = CFBridgingRelease(CTFontCreateWithName((__bridge CFStringRef)name, size, NULL));
    CTFontRef f = (__bridge CTFontRef)keep;
    NSData *(^table)(CTFontTableTag) = ^(CTFontTableTag tag) { return (NSData *)CFBridgingRelease(CTFontCopyTable(f, tag, 0)); };
    NSData *cmap = table('cmap'), *hmtx = table('hmtx'), *maxp = table('maxp'), *head = table('head'), *hhea = table('hhea');
    CHECK(cmap && hmtx && maxp && head && hhea, "the tables of a font", "%s", name.UTF8String);
    CHECK(CTFontGetGlyphCount(f) == u16((const uint8_t *)maxp.bytes + 4) && CTFontGetUnitsPerEm(f) == u16((const uint8_t *)head.bytes + 18), "numbers of a font", "%ld glyphs, %u units",
          (long)CTFontGetGlyphCount(f), CTFontGetUnitsPerEm(f));
    UniChar text[] = {'a', 'W', 'i', 0xE9, '-'};
    CGGlyph g[5];
    CGSize advances[5];
    CHECK(CTFontGetGlyphsForCharacters(f, text, g, 5), "glyphs of a font", "missing");
    CTFontGetAdvancesForGlyphs(f, kCTFontOrientationDefault, g, advances, 5);
    unsigned wide = u16((const uint8_t *)hhea.bytes + 34);
    double w[5];
    for (int i = 0; i < 5; i++) {
      CHECK(g[i] == mapped(cmap, text[i]), "a glyph's number", "%d, and %u in the table", g[i], mapped(cmap, text[i]));
      w[i] = u16((const uint8_t *)hmtx.bytes + 4 * MIN(g[i], wide - 1));
    }
    // What the table says, and the same for every glyph on top. From 20 points on the system's font has a cut of its own.
    double unit = w[1] == w[2] ? 0 : (advances[1].width - advances[2].width) / (w[1] - w[2]);
    for (int i = 0; i < 5 && size < 20; i++) NEAR(advances[i].width, advances[1].width + (w[i] - w[1]) * unit, 0.01, "a glyph's advance");
  }
}
static void looking(void) {  // for fonts
  NSString *family = (__bridge NSString *)kCTFontFamilyNameAttribute, *traits = (__bridge NSString *)kCTFontTraitsAttribute, *symbolic = (__bridge NSString *)kCTFontSymbolicTrait;
  NSString *large = nil;
  for (NSString *each in [UIFont familyNames])
    for (NSString *n in [UIFont fontNamesForFamilyName:each]) if ([UIFont fontWithName:n size:12].fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold && [UIFont fontNamesForFamilyName:each].count > 1) large = each;
  CHECK(large, "a family with a bold font", "none");
  id d = CFBridgingRelease(CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)@{family: large, traits: @{symbolic: @(kCTFontTraitBold)}}));
  NSArray *all = CFBridgingRelease(CTFontDescriptorCreateMatchingFontDescriptors((__bridge CTFontDescriptorRef)d, NULL));
  CHECK(all.count >= 2, "the fonts of a family", "%lu", (unsigned long)all.count);
  for (id one in all) SAME([CFBridgingRelease(CTFontDescriptorCopyAttribute((__bridge CTFontDescriptorRef)one, kCTFontFamilyNameAttribute)) description], large, "the family of a match");
  id first = CFBridgingRelease(CTFontDescriptorCreateMatchingFontDescriptor((__bridge CTFontDescriptorRef)d, NULL));
  id font = CFBridgingRelease(CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)first, 12, NULL));
  CHECK(CTFontGetSymbolicTraits((__bridge CTFontRef)font) & kCTFontTraitBold, "the nearest match comes first", "it is not bold");
  id none = CFBridgingRelease(CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)@{family: @"No Such Family"}));
  CHECK(!CTFontDescriptorCreateMatchingFontDescriptor((__bridge CTFontDescriptorRef)none, NULL), "a family that is not there", "it was found");
  id every = CFBridgingRelease(CTFontCollectionCreateFromAvailableFonts(NULL)), some = CFBridgingRelease(CTFontCollectionCreateWithFontDescriptors((__bridge CFArrayRef)@[d, none], NULL));
  NSArray *found = CFBridgingRelease(CTFontCollectionCreateMatchingFontDescriptors((__bridge CTFontCollectionRef)every));
  NSArray *few = CFBridgingRelease(CTFontCollectionCreateMatchingFontDescriptors((__bridge CTFontCollectionRef)some));
  CHECK(found.count > few.count && few.count == all.count, "font collections", "%lu, %lu", (unsigned long)found.count, (unsigned long)few.count);
}

// Whichever glyphs of a run are asked for, they are the same: apps go through them one by one.
static void parts(CTRunRef run, const char *name) {
  CGGlyph all[32], some[32];
  CFIndex n = MIN(CTRunGetGlyphCount(run), 32), wrong = 0;
  CTRunGetGlyphs(run, CFRangeMake(0, n), all);
  for (CFIndex from = 0; from < n; from++)
    for (CFIndex length = 1; length <= n - from; length++) {
      CTRunGetGlyphs(run, CFRangeMake(from, length), some);
      wrong += memcmp(some, all + from, length * sizeof *all) != 0;
    }
  CHECK(!wrong, name, "%ld parts of %ld glyphs differ", (long)wrong, (long)n);
}

// A character beyond U+FFFF is one glyph; one that the font lacks is none, and another font has it.
static void glyphs(void) {
  id keep = CFBridgingRelease(CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 40, NULL));
  CTFontRef system = (__bridge CTFontRef)keep;
  CFStringRef text = CFSTR("a\U0001F600b");
  UniChar units[4];
  CGGlyph g[4] = {9, 9, 9, 9};
  CFStringGetCharacters(text, CFRangeMake(0, 4), units);
  CHECK(!CTFontGetGlyphsForCharacters(system, units, g, 4) && g[0] && !g[1] && !g[2] && g[3],
        "glyphs of a text with an emoji the font lacks", "%d %d %d %d", g[0], g[1], g[2], g[3]);
  UniChar none = 0xE123;  // for private use
  CHECK(!CTFontGetGlyphsForCharacters(system, &none, g, 1) && !g[0], "the glyph of a character the font lacks", "%d",
        g[0]);

  id same = CFBridgingRelease(CTFontCreateForString(system, text, CFRangeMake(0, 1)));
  CHECK(same == keep, "CTFontCreateForString: the font itself", "another");
  id other = CFBridgingRelease(CTFontCreateForString(system, text, CFRangeMake(0, 4)));
  CTFontRef emoji = (__bridge CTFontRef)other;
  CHECK(other != keep && CTFontGetSize(emoji) == 40, "CTFontCreateForString: another font for the emoji", "%g",
        CTFontGetSize(emoji));
  CHECK(CTFontGetGlyphsForCharacters(emoji, units + 1, g, 2) && g[0] && !g[1], "glyphs of an emoji in its font",
        "%d %d", g[0], g[1]);
  CGSize advances[2];
  CGFloat width = [@"\U0001F600" sizeWithAttributes:@{NSFontAttributeName : other}].width;
  NEAR(CTFontGetAdvancesForGlyphs(emoji, kCTFontOrientationDefault, g, advances, 2), width, 0.01, "an emoji's advance");
  NEAR(advances[1].width, 0, 0, "no advance for the second half");
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(NULL, 120, 60, 8, 0, rgb,
                                         (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(rgb);
  CTFontDrawGlyphs(emoji, g, (CGPoint[]){{10, 15}, {70, 15}}, 2, c);
  CGRect r = ink(c);
  CHECK(r.origin.x >= 9 && CGRectGetMaxX(r) < 65 && r.size.width > 30 && r.size.height > 30, "an emoji is drawn once",
        "%g...%g, %g high", r.origin.x, CGRectGetMaxX(r), r.size.height);
  Px p = at(c, (int)CGRectGetMidX(r), (int)(60 - CGRectGetMidY(r)));
  CHECK(p.a == 255 && p.b > p.r + 60, "an emoji is drawn in colour", "%d,%d,%d,%d", p.b, p.g, p.r, p.a);  // BGRA
  CGContextRelease(c);

  // A run's glyphs, drawn one by one, give what drawing the line gives.
  UIFont *f = [UIFont systemFontOfSize:20];
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)styled(
      @"a\U0001F1EB\U0001F1F7b\U0001F468\u200D\U0001F469\u200D\U0001F467\u2764\uFE0F", f));
  CGContextRef whole = bitmap(120, 40), single = bitmap(120, 40);
  CGContextSetTextPosition(whole, 5, 10);
  CTLineDraw(l, whole);
  for (id run in (__bridge NSArray *)CTLineGetGlyphRuns(l)) {
    CGGlyph all[32];
    CGPoint places[32];
    CFIndex n = MIN(CTRunGetGlyphCount((__bridge CTRunRef)run), 32);
    CTRunGetGlyphs((__bridge CTRunRef)run, CFRangeMake(0, n), all);
    CTRunGetPositions((__bridge CTRunRef)run, CFRangeMake(0, n), places);
    for (CFIndex i = 0; i < n; i++) places[i].x += 5, places[i].y += 10;
    CTFontDrawGlyphs((__bridge CTFontRef)f, all, places, n, single);
    parts((__bridge CTRunRef)run, "a part of a run has the glyphs of the whole");
  }
  int differ = 0;
  for (int y = 0; y < 40; y++)
    for (int x = 0; x < 120; x++) {
      Px a = at(whole, x, y), b = at(single, x, y);
      differ += abs(a.r - b.r) > 40 || abs(a.g - b.g) > 40 || abs(a.b - b.b) > 40 || abs(a.a - b.a) > 40;
    }
  CHECK(differ < 20 && ink(whole).size.width > 80, "a run's glyphs drawn one by one", "%d pixels differ", differ);
  CGRect box = CTLineGetImageBounds(l, NULL), drawn = ink(whole);
  NEAR(CGRectGetMaxX(box) + 5, CGRectGetMaxX(drawn), 2.5, "CTLineGetImageBounds of a line that ends with an emoji");
  CGContextRelease(whole);
  CGContextRelease(single);
  CFRelease(l);

  l = CTLineCreateWithAttributedString(
      (__bridge CFAttributedStringRef)styled(@"\u05D0\U0001F468\u200D\U0001F469\u05D1", f));
  CFArrayRef runs = CTLineGetGlyphRuns(l);
  CHECK(CFArrayGetCount(runs) == 1 && CTRunGetStatus(CFArrayGetValueAtIndex(runs, 0)) & kCTRunStatusRightToLeft,
        "an emoji between Hebrew letters", "%ld runs", (long)CFArrayGetCount(runs));
  for (id run in (__bridge NSArray *)runs)
    parts((__bridge CTRunRef)run, "a part of a run from right to left has the glyphs of the whole");
  CFRelease(l);
  // Half an emoji in another colour is a run of its own, and draws what its characters are without the others.
  NSMutableAttributedString *two = [styled(@"\U0001F468\u200D\U0001F469", f) mutableCopy];
  [two addAttribute:NSForegroundColorAttributeName value:[UIColor redColor] range:NSMakeRange(3, 2)];
  l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)two);
  runs = CTLineGetGlyphRuns(l);
  CGGlyph second[2] = {0, 9};
  if (CFArrayGetCount(runs) == 2) CTRunGetGlyphs(CFArrayGetValueAtIndex(runs, 1), CFRangeMake(0, 0), second);
  CHECK(second[0] && !second[1], "a run that begins inside an emoji", "%d %d", second[0], second[1]);
  CFRelease(l);
  // A hand is a character below U+FFFF, and its skin tone one beyond.
  l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)styled(@"\u270C\U0001F3FD", f));
  CGGlyph hand[3] = {0, 9, 9};
  CTRunGetGlyphs(CFArrayGetValueAtIndex(CTLineGetGlyphRuns(l), 0), CFRangeMake(0, 0), hand);
  CHECK(hand[0] && !hand[1] && !hand[2], "a hand with a skin tone is one glyph", "%d %d %d", hand[0], hand[1], hand[2]);
  NEAR(CTFontGetAdvancesForGlyphs((__bridge CTFontRef)f, kCTFontOrientationDefault, hand, NULL, 3),
       CTLineGetTypographicBounds(l, NULL, NULL, NULL), 0.01, "the advance of a hand with a skin tone");
  CFRelease(l);
}

static void line(void) {
  id f = CFBridgingRelease(CTFontCreateWithName(CFSTR("Courier"), 10, NULL));
  CTLineRef l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)styled(@"Hello  ", f));
  CGFloat a = 0, d = 0, g = 0;
  NEAR(CTLineGetTypographicBounds(l, &a, &d, &g), 42, 0.05, "a line's width counts trailing spaces");
  NEAR(CTLineGetTrailingWhitespaceWidth(l), 12, 0.05, "CTLineGetTrailingWhitespaceWidth");
  NEAR(a, 7.539, 0.01, "a line's ascent");
  NEAR(d, 2.461, 0.01, "a line's descent");
  NEAR(CTLineGetOffsetForStringIndex(l, 2, NULL), 12, 0.03, "CTLineGetOffsetForStringIndex");
  CHECK(CTLineGetStringIndexForPosition(l, CGPointMake(13, 0)) == 2, "CTLineGetStringIndexForPosition", "%ld",
        (long)CTLineGetStringIndexForPosition(l, CGPointMake(13, 0)));
  CHECK(CTLineGetGlyphCount(l) == 7, "CTLineGetGlyphCount", "%ld", (long)CTLineGetGlyphCount(l));
  CFRelease(l);

  NSMutableAttributedString *two = [styled(@"abc", f) mutableCopy];
  [two addAttribute:@"mine" value:@1 range:NSMakeRange(1, 2)];
  l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)two);
  NSArray *runs = (__bridge NSArray *)CTLineGetGlyphRuns(l);
  CHECK(runs.count == 2, "a run for each set of attributes", "%lu", (unsigned long)runs.count);
  if (runs.count == 2) {
    CTRunRef r = (__bridge CTRunRef)runs[1];
    CFRange range = CTRunGetStringRange(r);
    CHECK(range.location == 1 && range.length == 2, "CTRunGetStringRange", "%ld %ld", (long)range.location,
          (long)range.length);
    CHECK(CFDictionaryGetValue(CTRunGetAttributes(r), (__bridge const void *)@"mine"), "CTRunGetAttributes",
          "not there");
    CGPoint at[2];
    CTRunGetPositions(r, CFRangeMake(0, 0), at);
    NEAR(at[1].x, 12, 0.03, "CTRunGetPositions");
    NEAR(CTRunGetTypographicBounds(r, CFRangeMake(0, 0), NULL, NULL, NULL), 12, 0.03, "CTRunGetTypographicBounds");
  }
  CFRelease(l);

  UIFont *big = [UIFont systemFontOfSize:50];
  l = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)styled(@"H", big));
  CGContextRef c = bitmap(100, 100);
  CGContextSetTextPosition(c, 10, 20);
  CTLineDraw(l, c);
  CGRect r = ink(c);
  NEAR(r.origin.y, 20, 1, "CTLineDraw puts the baseline at the text position");
  NEAR(r.size.height, big.capHeight, 1.1, "CTLineDraw does not turn letters over");
  CHECK(r.origin.x >= 11 && r.origin.x < 18, "CTLineDraw starts at the text position", "%g", r.origin.x);
  CHECK(CGContextGetTextPosition(c).x > 40, "CTLineDraw moves the text position", "%g", CGContextGetTextPosition(c).x);
  CGContextRelease(c);
  CFRelease(l);

  CTTypesetterRef t =
      CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)styled(@"Hello brave world", f));
  CHECK(CTTypesetterSuggestLineBreak(t, 0, 67) == 12, "CTTypesetterSuggestLineBreak", "%ld",
        (long)CTTypesetterSuggestLineBreak(t, 0, 67));
  CHECK(CTTypesetterSuggestLineBreak(t, 12, 67) == 5, "CTTypesetterSuggestLineBreak from the middle", "%ld",
        (long)CTTypesetterSuggestLineBreak(t, 12, 67));
  CHECK(CTTypesetterSuggestClusterBreak(t, 0, 50) == 8, "CTTypesetterSuggestClusterBreak", "%ld",
        (long)CTTypesetterSuggestClusterBreak(t, 0, 50));
  l = CTTypesetterCreateLine(t, CFRangeMake(12, 5));
  CHECK(CTLineGetStringRange(l).location == 12, "CTLineGetStringRange of a typesetter's line", "%ld",
        (long)CTLineGetStringRange(l).location);
  CFRelease(l);
  CFRelease(t);
}

static void frame(void) {
  CTTextAlignment right = kCTTextAlignmentRight;
  CTParagraphStyleSetting setting = {kCTParagraphStyleSpecifierAlignment, sizeof right, &right};
  CTParagraphStyleRef style = CTParagraphStyleCreate(&setting, 1);
  CTTextAlignment back = 99;
  CHECK(CTParagraphStyleGetValueForSpecifier(style, kCTParagraphStyleSpecifierAlignment, sizeof back, &back) &&
            back == right,
        "CTParagraphStyle alignment", "%d", back);
  CHECK([(__bridge NSParagraphStyle *)style alignment] == NSTextAlignmentRight,
        "a CTParagraphStyle is an NSParagraphStyle", "not right");
  UIFont *f = [UIFont fontWithName:@"Courier" size:10];
  NSMutableAttributedString *s = [styled(@"Hello brave new world", f) mutableCopy];
  CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)s);
  CGPathRef path = CGPathCreateWithRect(CGRectMake(5, 5, 67, 50), NULL);
  CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, NULL);
  NSArray *lines = (__bridge NSArray *)CTFrameGetLines(frame);
  CHECK(lines.count == 2, "a frame's lines", "%lu", (unsigned long)lines.count);
  CGPoint origins[2] = {{0}};
  CTFrameGetLineOrigins(frame, CFRangeMake(0, 2), origins);
  NEAR(origins[0].y, 50 - f.ascender, 0.6, "line origins are from the bottom");
  NEAR(origins[0].y - origins[1].y, f.lineHeight, 0.6, "distance of line origins");
  CGPathRelease(path);
  CFRelease(frame);
  path = CGPathCreateWithRect(CGRectMake(0, 0, 67, 11), NULL);
  frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, NULL);
  CHECK(CTFrameGetVisibleStringRange(frame).length == 12, "text that does not fit is left out", "%ld",
        (long)CTFrameGetVisibleStringRange(frame).length);
  CGContextRef c = bitmap(70, 40);
  CTFrameDraw(frame, c);
  CGRect r = ink(c);
  CHECK(r.origin.y >= 0 && CGRectGetMaxY(r) <= 12, "CTFrameDraw draws in the box", "%g to %g", r.origin.y,
        CGRectGetMaxY(r));
  CGContextRelease(c);
  CGPathRelease(path);
  CFRelease(frame);
  CFRange fit = {0};
  CGSize size =
      CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRangeMake(0, 0), NULL, CGSizeMake(67, CGFLOAT_MAX), &fit);
  NEAR(size.height, 20, 1, "suggested height");
  CHECK(fit.length == 21, "the range that fits", "%ld", (long)fit.length);
  CFRelease(setter);
  CFRelease(style);
}

static void html(void) {
  NSString *source =
      @"<html><head><style>.x{color:#00ff00}</style></head><body><p>One <b>two</b> &amp;\n  <i class='x'>three</i></p>"
      @"<p>A<br>B</p><ul><li>item</li></ul><a href=\"https://example.com\">link</a></body></html>";
  NSError *error = nil;
  NSAttributedString *s =
      [[NSAttributedString alloc] initWithData:[source dataUsingEncoding:NSUTF8StringEncoding]
                                       options:@{
                                         NSDocumentTypeDocumentAttribute : NSHTMLTextDocumentType,
                                         NSCharacterEncodingDocumentAttribute : @(NSUTF8StringEncoding)
                                       }
                            documentAttributes:nil
                                         error:&error];
  SAME(s.string, @"One two & three\nA\u2028B\n\t\u2022\titem\nlink", "text of an HTML string");
  if (s.length < 15) return;
  UIFont *b = [s attribute:NSFontAttributeName atIndex:5 effectiveRange:NULL], *r = [s attribute:NSFontAttributeName
                                                                                          atIndex:0
                                                                                   effectiveRange:NULL];
  CHECK(b.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold, "<b> is bold", "it is not");
  CHECK(!(r.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold), "text before <b> is not bold", "it is");
  NEAR(r.pointSize, 12, 0, "HTML text without a size is 12 point");
  UIColor *green = [s attribute:NSForegroundColorAttributeName atIndex:11 effectiveRange:NULL];
  CGFloat rr = 0, g = 0, bb = 0;
  [green getRed:&rr green:&g blue:&bb alpha:NULL];
  CHECK(g == 1 && !rr && !bb, "colour from a class", "%g %g %g", rr, g, bb);
  NSAttributedString *bad =
      [[NSAttributedString alloc] initWithData:[@"no rich text" dataUsingEncoding:NSUTF8StringEncoding]
                                       options:@{NSDocumentTypeDocumentOption : NSRTFTextDocumentType}
                            documentAttributes:nil
                                         error:&error];
  CHECK(!bad && error, "what is no RTF is refused with an error", "it is not");
}

void core_text(void) {
  fonts();
  numbers();
  looking();
  glyphs();
  line();
  frame();
  html();
}
