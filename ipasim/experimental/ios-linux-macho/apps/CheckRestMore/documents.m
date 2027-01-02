// Rich text: pictures and tables of RTF, RTFD, and HTML that is written.
#import "Check.h"

static NSData *picture(BOOL jpeg) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(8, 4), YES, 1);
  [UIColor.redColor setFill];
  UIRectFill(CGRectMake(0, 0, 8, 4));
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return jpeg ? UIImageJPEGRepresentation(i, .9) : UIImagePNGRepresentation(i);
}
static NSString *hex(NSData *d) {
  NSMutableString *s = [NSMutableString string];
  for (NSUInteger i = 0; i < d.length; i++) [s appendFormat:@"%02X%s", ((const uint8_t *)d.bytes)[i], i % 30 ? "" : "\r\n"];
  return s;
}
static NSAttributedString *rtf(NSString *body) {
  return [[NSAttributedString alloc] initWithData:[body dataUsingEncoding:NSISOLatin1StringEncoding] options:@{} documentAttributes:nil error:nil];
}
static NSArray<NSTextAttachment *> *attachments(NSAttributedString *s) {
  NSMutableArray *all = [NSMutableArray array];
  [s enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, s.length) options:0 usingBlock:^(id a, NSRange r, BOOL *stop) { if (a) [all addObject:a]; }];
  return all;
}
static id at(NSAttributedString *s, NSAttributedStringKey key, NSString *text) {
  NSRange r = [s.string rangeOfString:text];
  return r.length ? [s attribute:key atIndex:r.location effectiveRange:NULL] : nil;
}
static NSData *as(NSAttributedString *s, NSString *type) { return [s dataFromRange:NSMakeRange(0, s.length) documentAttributes:@{NSDocumentTypeDocumentAttribute : type} error:nil]; }

static void pictures(void) {
  NSData *png = picture(NO), *jpeg = picture(YES);
  NSAttributedString *s = rtf([NSString stringWithFormat:@"{\\rtf1 a{\\*\\shppict{\\pict{\\*\\blipuid 00112233}\\pngblip\\picw8\\pich4\\picwgoal800\\pichgoal400\\picscalex50\\picscaley50 %@}}"
                                                         @"{\\nonshppict{\\pict\\wmetafile8 0102}}b{\\pict\\jpegblip %@}c}", hex(png), hex(jpeg)]);
  SAME(s.string, @"a\uFFFCb\uFFFCc");
  NSArray<NSTextAttachment *> *all = attachments(s);
  SAME(all[0].contents, png);
  SAME(all[1].contents, jpeg);
  CHECK(CGSizeEqualToSize(all[0].bounds.size, CGSizeMake(20, 10)) && CGSizeEqualToSize(all[1].image.size, CGSizeMake(8, 4)));
  // As bytes, not digits.
  NSMutableData *raw = [[[NSString stringWithFormat:@"{\\rtf1 {\\pict\\pngblip\\bin%d ", (int)png.length] dataUsingEncoding:NSASCIIStringEncoding] mutableCopy];
  [raw appendData:png];
  [raw appendData:[@"}z}" dataUsingEncoding:NSASCIIStringEncoding]];
  NSAttributedString *binary = [[NSAttributedString alloc] initWithData:raw options:@{} documentAttributes:nil error:nil];
  SAME(binary.string, @"\uFFFCz");
  SAME(attachments(binary)[0].contents, png);
  // Out and in again.
  NSAttributedString *back = [[NSAttributedString alloc] initWithData:as(s, NSRTFTextDocumentType) options:@{} documentAttributes:nil error:nil];
  SAME(back.string, s.string);
  SAME(attachments(back)[0].contents, png);
  SAME(attachments(back)[1].contents, jpeg);
  CHECK(CGSizeEqualToSize(attachments(back)[0].bounds.size, CGSizeMake(20, 10)));
  // Broken ones end.
  SAME(rtf(@"{\\rtf1 a{\\pict\\pngblip 8").string, @"a");
  SAME(rtf(@"{\\rtf1 a{\\pict\\pngblip{{{\\pict 89}}}}b}").string, @"ab");
  SAME(rtf(@"{\\rtf1 a{\\pict\\pngblip\\bin99999999 x").string, @"a");
}

static void tables(void) {
  NSAttributedString *s = rtf(@"{\\rtf1 before\\par\\trowd\\trleft100\\cellx2000\\cellx4000\\cellx6000\\pard\\intbl one\\cell two\\par lines\\cell three\\cell\\row"
                              @"\\trowd\\cellx3000\\cellx5000\\intbl four\\cell five\\cell\\row\\pard after}");
  SAME(s.string, @"before\none\ttwo\u2028lines\tthree\nfour\tfive\nafter");
  NSParagraphStyle *p = at(s, NSParagraphStyleAttributeName, @"one");
  SAME([p.tabStops valueForKey:@"location"], (@[ @100, @200 ]));
  NEAR(p.headIndent, 5, 0);
  SAME([[at(s, NSParagraphStyleAttributeName, @"five") tabStops] valueForKey:@"location"], @[ @150 ]);
  SAME([at(s, NSParagraphStyleAttributeName, @"after") tabStops], [at(s, NSParagraphStyleAttributeName, @"before") tabStops]);
}

static NSAttributedString *sample(void) {
  NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
  p.alignment = NSTextAlignmentCenter, p.headIndent = 36, p.firstLineHeadIndent = 18, p.paragraphSpacing = 7, p.paragraphSpacingBefore = 3;
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"Two  spaces\t<b>&\"\n\nH\u00E9llo \U0001F600 link raised\u2028next "
                                                                        attributes:@{NSFontAttributeName : [UIFont fontWithName:@"Helvetica" size:14], NSForegroundColorAttributeName : [UIColor colorWithRed:0 green:.2 blue:1 alpha:1]}];
  NSRange (^of)(NSString *) = ^(NSString *t) { return [s.string rangeOfString:t]; };
  [s addAttribute:NSParagraphStyleAttributeName value:p range:NSMakeRange(of(@"H\u00E9llo").location, s.length - of(@"H\u00E9llo").location)];
  [s addAttributes:@{NSFontAttributeName : [UIFont fontWithName:@"Georgia-BoldItalic" size:20], NSUnderlineStyleAttributeName : @1, NSBackgroundColorAttributeName : [UIColor colorWithRed:1 green:1 blue:0 alpha:1]} range:of(@"H\u00E9llo")];
  [s addAttribute:NSLinkAttributeName value:[NSURL URLWithString:@"https://apksim.dev/?a=1&b=2"] range:of(@"link")];
  [s addAttributes:@{NSBaselineOffsetAttributeName : @5, NSKernAttributeName : @2, NSStrikethroughStyleAttributeName : @1} range:of(@"raised")];
  NSTextAttachment *a = [[NSTextAttachment alloc] initWithData:picture(NO) ofType:@"public.png"];
  a.bounds = CGRectMake(0, 0, 16, 8);
  [s appendAttributedString:[NSAttributedString attributedStringWithAttachment:a]];
  return s;
}
static void alike(NSAttributedString *back, NSAttributedString *s) {
  for (NSString *each in @[ @"Two", @"H\u00E9llo", @"link", @"raised", @"next" ])
    for (NSAttributedStringKey key in @[ NSFontAttributeName, NSForegroundColorAttributeName, NSBackgroundColorAttributeName, NSUnderlineStyleAttributeName, NSLinkAttributeName, NSKernAttributeName,
                                         NSStrikethroughStyleAttributeName, NSBaselineOffsetAttributeName ])
      SAME(at(back, key, each), at(s, key, each));
  NSParagraphStyle *p = at(back, NSParagraphStyleAttributeName, @"next");
  CHECK(p.alignment == NSTextAlignmentCenter && p.headIndent == 36 && p.firstLineHeadIndent == 18 && p.paragraphSpacing == 7 && p.paragraphSpacingBefore == 3);
  SAME([attachments(back) valueForKey:@"contents"], [attachments(s) valueForKey:@"contents"]);
  CHECK(CGSizeEqualToSize(attachments(back)[0].bounds.size, CGSizeMake(16, 8)));
}
static void html(void) {
  NSAttributedString *s = sample();
  NSData *data = as(s, NSHTMLTextDocumentType);
  NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  CHECK([text hasPrefix:@"<!DOCTYPE html>"] && [text containsString:@"&lt;b&gt;&amp;&quot;"] && [text containsString:@"href=\"https://apksim.dev/?a=1&amp;b=2\""]);
  NSAttributedString *back = [[NSAttributedString alloc] initWithData:data options:@{NSDocumentTypeDocumentOption : NSHTMLTextDocumentType} documentAttributes:nil error:nil];
  SAME(back.string, [s.string stringByAppendingString:@"\n"]);
  alike(back, s);
  // In ASCII, with numbers for the rest.
  data = [s dataFromRange:NSMakeRange(0, s.length) documentAttributes:@{NSDocumentTypeDocumentAttribute : NSHTMLTextDocumentType, NSCharacterEncodingDocumentAttribute : @(NSASCIIStringEncoding)} error:nil];
  CHECK([[[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding] containsString:@"H&#233;llo"]);
  back = [[NSAttributedString alloc] initWithData:data options:@{NSDocumentTypeDocumentOption : NSHTMLTextDocumentType} documentAttributes:nil error:nil];
  SAME(back.string, [s.string stringByAppendingString:@"\n"]);
  // Margins of a page.
  back = [[NSAttributedString alloc] initWithData:[@"<style>p{margin:0 0 4px 1em}</style><p>a</p><p>b<br></p><p><br></p><p style='line-height:1.5'>c" dataUsingEncoding:NSUTF8StringEncoding] options:@{NSDocumentTypeDocumentOption : NSHTMLTextDocumentType} documentAttributes:nil error:nil];
  SAME(back.string, @"a\nb\n\nc");
  NSParagraphStyle *p = at(back, NSParagraphStyleAttributeName, @"c");
  CHECK(p.paragraphSpacing == 4 && p.headIndent == 12 && p.lineHeightMultiple == 1.5);
}

static void folders(void) {
  NSMutableAttributedString *s = [sample() mutableCopy];
  NSTextAttachment *other = [[NSTextAttachment alloc] init];
  other.fileWrapper = [[NSFileWrapper alloc] initRegularFileWithContents:[@"any file" dataUsingEncoding:NSUTF8StringEncoding]];
  other.fileWrapper.preferredFilename = @"n\u00F6tes.txt";
  [s appendAttributedString:[NSAttributedString attributedStringWithAttachment:other]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@" end"]];
  NSDictionary *how = @{NSDocumentTypeDocumentAttribute : NSRTFDTextDocumentType}, *about = nil;
  NSFileWrapper *folder = [s fileWrapperFromRange:NSMakeRange(0, s.length) documentAttributes:how error:nil];
  SAME([folder.fileWrappers.allKeys sortedArrayUsingSelector:@selector(compare:)], (@[ @"Attachment.png", @"TXT.rtf", @"n\u00F6tes.txt" ]));
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"doc.rtfd"]];
  CHECK([folder writeToURL:url options:0 originalContentsURL:nil error:nil]);
  NSAttributedString *back = [[NSAttributedString alloc] initWithURL:url options:@{} documentAttributes:&about error:nil];
  SAME(back.string, s.string);
  SAME(about[NSDocumentTypeDocumentAttribute], NSRTFDTextDocumentType);
  alike(back, s);
  SAME(attachments(back)[1].fileWrapper.preferredFilename, @"n\u00F6tes.txt");
  // And as one piece of data.
  back = [[NSAttributedString alloc] initWithData:as(s, NSRTFDTextDocumentType) options:how documentAttributes:nil error:nil];
  SAME(back.string, s.string);
  alike(back, s);
  NSError *error = nil;
  CHECK(![[NSAttributedString alloc] initWithData:[@"rtfd" dataUsingEncoding:NSUTF8StringEncoding] options:how documentAttributes:nil error:&error] && error);
  // A name that leads out of the folder names nothing.
  // What is archived may name a file outside of its folder, or be no file at all.
  for (NSDictionary *children in @[ @{@"../../x" : [[NSFileWrapper alloc] initRegularFileWithContents:NSData.data]}, @{@"TXT.rtf" : @"text"} ]) {
    NSFileWrapper *hostile = [[NSFileWrapper alloc] initDirectoryWithFileWrappers:@{}];
    [hostile setValue:[children mutableCopy] forKey:@"children"];
    NSData *packed = hostile.serializedRepresentation;
    CHECK(packed.length && ![[NSFileWrapper alloc] initWithSerializedRepresentation:packed]);
    CHECK(![[NSAttributedString alloc] initWithData:packed options:how documentAttributes:nil error:nil]);
  }
  NSFileWrapper *bad = [[NSFileWrapper alloc] initDirectoryWithFileWrappers:@{@"TXT.rtf" : [[NSFileWrapper alloc] initRegularFileWithContents:[@"{\\rtf1 a{{\\NeXTGraphic ../../x.png \\width10}\\'ac}b}" dataUsingEncoding:NSASCIIStringEncoding]]}];
  back = [[NSAttributedString alloc] initWithData:bad.serializedRepresentation options:how documentAttributes:nil error:nil];
  SAME(back.string, @"ab");
}
void documents(void) { pictures(), tables(), html(), folders(); }
