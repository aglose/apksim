// Tables of rich text: a cell's text is broken in its cell, and its borders and colour are drawn.
#import "check.h"

void tables(void) {
  // Cells of 60 and 100 points, with 5 at both ends of their text; then one that says nothing of borders.
  NSString *rtf = @"{\\rtf1{\\fonttbl\\f0 Helvetica;}{\\colortbl;\\red255\\green0\\blue0;\\red0\\green0\\blue255;}\\f0\\fs20 before\\par"
                   "\\trowd\\trgaph100\\trleft0\\clbrdrt\\brdrs\\brdrw40\\brdrcf1\\clbrdrl\\brdrs\\brdrw40\\brdrcf1\\clbrdrb\\brdrnone\\clcbpat2\\cellx1200\\clbrdrr\\brdrs\\brdrw80\\cellx3200"
                   "\\pard\\intbl one two three four\\cell\\qr right\\par more\\cell\\row\\pard after}";
  NSAttributedString *s = [[NSAttributedString alloc] initWithData:[rtf dataUsingEncoding:NSASCIIStringEncoding] options:@{NSDocumentTypeDocumentOption : NSRTFTextDocumentType} documentAttributes:nil error:nil];
  SAME(s.string, @"before\none two three four\tright\u2028more\nafter", "text");
  NSTextStorage *text = [[NSTextStorage alloc] initWithAttributedString:s];
  NSLayoutManager *m = [NSLayoutManager new];
  NSTextContainer *c = [[NSTextContainer alloc] initWithSize:CGSizeMake(300, 1000)];
  c.lineFragmentPadding = 0;
  [m addTextContainer:c];
  [text addLayoutManager:m];
  CGRect (^of)(NSString *) = ^(NSString *what) { return [m boundingRectForGlyphRange:[s.string rangeOfString:what] inTextContainer:c]; };
  CGRect before = of(@"before"), one = of(@"one"), four = of(@"four"), right = of(@"right"), more = of(@"more"), after = of(@"after");
  NEAR(one.origin.x, 5, .01, "first cell's left");
  CHECK(four.origin.y > one.origin.y + 10 && CGRectGetMaxX(four) <= 55.01, "broken in its cell", "%s", NSStringFromCGRect(four).UTF8String);
  NEAR(right.origin.y, one.origin.y, .01, "next cell's top");
  NEAR(CGRectGetMaxX(right), 155, .01, "aligned in its cell");
  NEAR(more.origin.y, CGRectGetMaxY(right), .01, "a paragraph in a cell");
  NEAR(one.origin.y, CGRectGetMaxY(before), .01, "row's top");
  NEAR(after.origin.y, CGRectGetMaxY(four), .01, "below the highest cell");
  NSUInteger (^hit)(CGFloat, CGFloat) = ^(CGFloat x, CGFloat y) { return [m characterIndexForPoint:CGPointMake(x, y) inTextContainer:c fractionOfDistanceBetweenInsertionPoints:NULL]; };
  NSUInteger t = hit(CGRectGetMidX(right), CGRectGetMidY(right)), f = hit(CGRectGetMinX(four) + 1, CGRectGetMidY(four));
  CHECK(NSLocationInRange(t, [s.string rangeOfString:@"right"]), "hit in the second cell", "%lu", (unsigned long)t);
  CHECK(f == [s.string rangeOfString:@"four"].location, "hit in the first cell's last line", "%lu", (unsigned long)f);
  CHECK(hit(150, CGRectGetMidY(four)) < [s.string rangeOfString:@"after"].location && hit(150, CGRectGetMidY(four)) >= [s.string rangeOfString:@"more"].location, "hit below the second cell's text", "%lu",
        (unsigned long)hit(150, CGRectGetMidY(four)));
  CHECK(hit(1, CGRectGetMidY(after)) == [s.string rangeOfString:@"after"].location, "hit below the table", "%lu", (unsigned long)hit(1, CGRectGetMidY(after)));
  UIImage *i = shown(CGSizeMake(200, 100), ^(CGContextRef g) { [s drawAtPoint:CGPointMake(10, 10)]; });
  int top = (int)(10 + one.origin.y), bottom = (int)(10 + CGRectGetMaxY(four));
  PIXEL(pixel(i.CGImage, 40, top), 255, 0, 0, 255, 2, "top border");
  PIXEL(pixel(i.CGImage, 10, top + 20), 255, 0, 0, 255, 2, "left border");
  PIXEL(pixel(i.CGImage, 13, bottom - 3), 0, 0, 255, 255, 2, "colour of a cell");
  PIXEL(pixel(i.CGImage, 90, bottom - 3), 0, 0, 0, 0, 0, "no colour in the next one");
  PIXEL(pixel(i.CGImage, 170, top + 20), 0, 0, 0, 255, 2, "right border");
  // Of a tall text, only what the rectangle meets is looked at, tables included.
  NSRange met = [m glyphRangeForBoundingRect:CGRectMake(0, one.origin.y + 1, 300, 2) inTextContainer:c];
  CHECK(NSLocationInRange([s.string rangeOfString:@"right"].location, met) && met.location == [s.string rangeOfString:@"one"].location && NSMaxRange(met) <= [s.string rangeOfString:@"more"].location, "a part of a row", "%s", NSStringFromRange(met).UTF8String);
  // A row with more tabs than cells is laid out as other text is; that is found out once, however many lines it has.
  NSMutableAttributedString *many = [NSMutableAttributedString new];
  NSDictionary *cell = [s attributesAtIndex:[s.string rangeOfString:@"one"].location effectiveRange:NULL];
  NSString *lines = [@"" stringByPaddingToLength:200000 withString:@"a\u2028" startingAtIndex:0];
  [many appendAttributedString:[[NSAttributedString alloc] initWithString:[lines stringByAppendingString:@"\t\t\tend"] attributes:cell]];
  NSDate *began = [NSDate date];
  CGFloat tall = [many boundingRectWithSize:CGSizeMake(300, 1e6) options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height;
  CHECK(tall > 500000 && -began.timeIntervalSinceNow < 10, "many lines of a row that is none", "%g points in %g s", tall, -began.timeIntervalSinceNow);
  // In a place that is too narrow all cells are; the text is longer then.
  CGRect wide = [s boundingRectWithSize:CGSizeMake(300, 1000) options:NSStringDrawingUsesLineFragmentOrigin context:nil], narrow = [s boundingRectWithSize:CGSizeMake(80, 1000) options:NSStringDrawingUsesLineFragmentOrigin context:nil];
  CHECK(narrow.size.width <= 80.01 && narrow.size.height > wide.size.height + 10, "narrow", "%s", NSStringFromCGRect(narrow).UTF8String);
}
