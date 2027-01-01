// Attributed strings as HTML: a paragraph is a p, a run of one look a span, both with their styles beside them. What AttributedDocuments.m reads again.
#import "RichText.h"
#import <UIKit/NSParagraphStyle.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIFont.h>
#include <math.h>

static void escape(NSMutableString *out, NSString *s, bool ascii) {
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i], low = i + 1 < s.length ? [s characterAtIndex:i + 1] : 0;
    if (c == '&') [out appendString:@"&amp;"];
    else if (c == '<') [out appendString:@"&lt;"];
    else if (c == '>') [out appendString:@"&gt;"];
    else if (c == '"') [out appendString:@"&quot;"];
    else if (c == 0x2028) [out appendString:@"<br>"];
    else if ((c < 32 && c != '\t') || c == 0x2029 || c == NSAttachmentCharacter) continue;
    else if (c < 128 || !ascii) [out appendFormat:@"%C", c];
    else if (c >= 0xD800 && c < 0xDC00 && low >= 0xDC00 && low < 0xE000) [out appendFormat:@"&#%u;", 0x10000 + ((c - 0xD800u) << 10) + (low - 0xDC00u)], i++;
    else [out appendFormat:@"&#%u;", c];
  }
}
static NSString *css_color(UIColor *c) {
  CGFloat r = 0, g = 0, b = 0, a = 1;
  if (![c isKindOfClass:UIColor.class] || ![c getRed:&r green:&g blue:&b alpha:&a]) return nil;
#define BYTE(v) (int)round(fmin(fmax(v, 0), 1) * 255)
  return a < 1 ? [NSString stringWithFormat:@"rgba(%d, %d, %d, %.3g)", BYTE(r), BYTE(g), BYTE(b), fmax(a, 0)] : [NSString stringWithFormat:@"#%02x%02x%02x", BYTE(r), BYTE(g), BYTE(b)];
#undef BYTE
}
static double sane(double v) { return isfinite(v) ? fmin(fmax(v, -10000), 10000) : 0; }
static NSString *paragraph_css(NSParagraphStyle *p) {
  static NSString *const how[] = {@"left", @"center", @"right", @"justify"};
  NSMutableString *s = [NSMutableString stringWithFormat:@"margin:%gpx %gpx %gpx %gpx", sane(p.paragraphSpacingBefore), p.tailIndent < 0 ? sane(-p.tailIndent) : 0, sane(p.paragraphSpacing), sane(p.headIndent)];
  if (p.firstLineHeadIndent != p.headIndent) [s appendFormat:@";text-indent:%gpx", sane(p.firstLineHeadIndent - p.headIndent)];
  if (p && p.alignment >= 0 && p.alignment < 4) [s appendFormat:@";text-align:%@", how[p.alignment]];
  if (p.lineHeightMultiple > 0) [s appendFormat:@";line-height:%g", sane(p.lineHeightMultiple)];
  else if (p.minimumLineHeight > 0) [s appendFormat:@";line-height:%gpx", sane(p.minimumLineHeight)];
  if (p.baseWritingDirection == NSWritingDirectionRightToLeft) [s appendString:@";direction:rtl"];
  return s;
}
static NSString *run_css(NSDictionary *a) {
  UIFont *f = a[NSFontAttributeName] ?: [UIFont fontWithName:@"Helvetica" size:12];
  NSDictionary *traits = [f.fontDescriptor objectForKey:UIFontDescriptorTraitsAttribute];
  UIFontDescriptorSymbolicTraits t = f.fontDescriptor.symbolicTraits;
  NSString *family = [f.familyName hasPrefix:@"."] || [f.fontName hasPrefix:@"."] ? @"-apple-system" : [NSString stringWithFormat:@"'%@'", [f.familyName stringByReplacingOccurrencesOfString:@"'" withString:@""]];
  static const struct { double weight; int css; } weights[] = {{-.7, 100}, {-.5, 200}, {-.35, 300}, {-.1, 400}, {.15, 500}, {.27, 600}, {.35, 700}, {.48, 800}, {2, 900}};
  double weight = [traits[UIFontWeightTrait] doubleValue];
  int css = t & UIFontDescriptorTraitBold ? 700 : 400;
  if (traits[UIFontWeightTrait]) for (int i = 0; i < 9; i++) if (weight <= weights[i].weight) { css = weights[i].css; break; }
  if (t & UIFontDescriptorTraitBold && css < 600) css = 700;
  NSMutableString *s = [NSMutableString stringWithFormat:@"font-family:%@;font-size:%gpx;font-weight:%d", family, sane(f.pointSize), css];
  if (t & UIFontDescriptorTraitItalic) [s appendString:@";font-style:italic"];
  NSString *color = css_color(a[NSForegroundColorAttributeName]), *back = css_color(a[NSBackgroundColorAttributeName]);
  [s appendFormat:@";color:%@", color ?: @"#000000"];
  if (back) [s appendFormat:@";background-color:%@", back];
  BOOL under = [a[NSUnderlineStyleAttributeName] integerValue] != 0, struck = [a[NSStrikethroughStyleAttributeName] integerValue] != 0;
  if (under || struck || a[NSLinkAttributeName]) [s appendFormat:@";text-decoration:%s", under && struck ? "underline line-through" : under ? "underline" : struck ? "line-through" : "none"];
  double raise = sane([a[NSBaselineOffsetAttributeName] doubleValue]), kern = sane([a[NSKernAttributeName] doubleValue]);
  if (raise) [s appendFormat:@";vertical-align:%gpx", raise];
  if (kern) [s appendFormat:@";letter-spacing:%gpx", kern];
  return s;
}

NSString *apx_html_write(NSAttributedString *text, bool ascii) {
  NSMutableString *out = [NSMutableString stringWithString:@"<!DOCTYPE html>\n<html>\n<head>\n<meta http-equiv=\"Content-Type\" content=\"text/html; charset=UTF-8\">\n"
                                                           @"<style type=\"text/css\">\np { white-space: pre-wrap }\n</style>\n</head>\n<body>\n"];
  NSString *all = text.string;
  for (NSUInteger at = 0; at < all.length;) {
    NSUInteger end, inner;
    [all getParagraphStart:NULL end:&end contentsEnd:&inner forRange:NSMakeRange(at, 0)];
    [out appendFormat:@"<p style=\"%@\">", paragraph_css([text attribute:NSParagraphStyleAttributeName atIndex:at effectiveRange:NULL])];
    // An empty line has the height of its font.
    if (inner == at) [out appendFormat:@"<span style=\"%@\"><br></span>", run_css([text attributesAtIndex:at effectiveRange:NULL])];
    else [text enumerateAttributesInRange:NSMakeRange(at, inner - at) options:0 usingBlock:^(NSDictionary *a, NSRange r, BOOL *stop) {
      id link = a[NSLinkAttributeName];
      NSString *address = [link isKindOfClass:NSURL.class] ? [link absoluteString] : [link description];
      if (address) {
        [out appendString:@"<a href=\""];
        escape(out, address, ascii);
        [out appendString:@"\">"];
      }
      [out appendFormat:@"<span style=\"%@\">", run_css(a)];
      bool jpeg = false;
      CGSize size = CGSizeZero;
      NSData *picture = a[NSAttachmentAttributeName] ? apx_attachment_picture(a[NSAttachmentAttributeName], &jpeg, &size) : nil;
      NSString *s = [all substringWithRange:r];
      if (picture) {
        NSString *img = [NSString stringWithFormat:@"<img src=\"data:image/%s;base64,%@\" width=\"%g\" height=\"%g\">", jpeg ? "jpeg" : "png", [picture base64EncodedStringWithOptions:0], sane(size.width), sane(size.height)];
        for (NSUInteger i = 0; i < s.length; i++)
          if ([s characterAtIndex:i] == NSAttachmentCharacter) [out appendString:img];
          else escape(out, [s substringWithRange:NSMakeRange(i, 1)], ascii);
      } else {
        escape(out, s, ascii);
      }
      [out appendString:address ? @"</span></a>" : @"</span>"];
    }];
    [out appendString:@"</p>\n"];
    at = end;
  }
  [out appendString:@"</body>\n</html>\n"];
  return out;
}
