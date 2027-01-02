// Attributed strings from documents: plain text, and HTML as far as apps use it for short formatted texts.
#import <UIKit/NSAttributedString.h>
#import <UIKit/NSParagraphStyle.h>
#import <UIKit/UIColor.h>
#import <UIKit/NSTextAttachment.h>
#import <UIKit/UIFont.h>
#import <UIKit/UIImage.h>
#import "RichText.h"
#include "apx.h"
#include <math.h>
#include <stdlib.h>

NSAttributedStringDocumentType const NSPlainTextDocumentType = @"NSPlainText", NSRTFTextDocumentType = @"NSRTF",
                                     NSRTFDTextDocumentType = @"NSRTFD", NSHTMLTextDocumentType = @"NSHTML";
NSAttributedStringDocumentAttributeKey const NSDocumentTypeDocumentAttribute = @"DocumentType",
                                             NSCharacterEncodingDocumentAttribute = @"CharacterEncoding",
                                             NSDefaultAttributesDocumentAttribute = @"DefaultAttributes";
NSAttributedStringDocumentReadingOptionKey const NSDocumentTypeDocumentOption = @"DocumentType",
                                                 NSDefaultAttributesDocumentOption = @"DefaultAttributes",
                                                 NSCharacterEncodingDocumentOption = @"CharacterEncoding";

@interface ApxHtmlStyle : NSObject <NSCopying> {
 @public
  NSString *tag, *block, *family, *link;  // block: the innermost element that is a paragraph
  CGFloat size, raise, spread;
  CGFloat top, right, bottom, left, first, line;  // of the paragraph; NAN: the page does not say; line below 0: times the font's own
  int weight;
  BOOL italic, underline, strike, pre, rtl;
  UIColor *color, *back;
  NSTextAlignment align;
  int depth;           // of lists
  int item;            // the last number given in an ol; -1 in a ul
}
@end
@implementation ApxHtmlStyle
- (id)copyWithZone:(NSZone *)zone {
  ApxHtmlStyle *s = [[ApxHtmlStyle alloc] init];
  s->tag = tag, s->block = block, s->family = family, s->link = link, s->size = size, s->raise = raise,
  s->weight = weight, s->italic = italic;
  s->underline = underline, s->strike = strike, s->pre = pre, s->color = color, s->back = back, s->align = align,
  s->depth = depth, s->item = item;
  s->spread = spread, s->rtl = rtl, s->top = top, s->right = right, s->bottom = bottom, s->left = left, s->first = first, s->line = line;
  return s;
}
@end

@interface ApxHtmlReader : NSObject
@end
@implementation ApxHtmlReader {
  NSMutableAttributedString *_out;
  NSMutableArray<ApxHtmlStyle *> *_stack;
  NSMutableArray<NSArray *> *_rules;  // selector, declarations
  BOOL _space;    // a space is due before the next word
  BOOL _start;    // at the start of a line
  BOOL _broken;   // after a br
 @package
  NSString *_folder;  // of the document, nil: it is no file
  NSMutableDictionary<NSString *, id> *_pictures;  // by their src: the image and its file; NSNull: there is none
  unsigned long long _room;                        // bytes that its files may still have
}

static UIColor *color_named(NSString *s) {
  s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
  static NSDictionary *names;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    names = @{
      @"black" : @0x000000,
      @"white" : @0xFFFFFF,
      @"red" : @0xFF0000,
      @"green" : @0x008000,
      @"blue" : @0x0000FF,
      @"yellow" : @0xFFFF00,
      @"gray" : @0x808080,
      @"grey" : @0x808080,
      @"orange" : @0xFFA500,
      @"purple" : @0x800080,
      @"lime" : @0x00FF00,
      @"navy" : @0x000080,
      @"teal" : @0x008080,
      @"silver" : @0xC0C0C0,
      @"maroon" : @0x800000,
      @"olive" : @0x808000,
      @"aqua" : @0x00FFFF,
      @"cyan" : @0x00FFFF,
      @"fuchsia" : @0xFF00FF,
      @"magenta" : @0xFF00FF,
      @"pink" : @0xFFC0CB,
      @"brown" : @0xA52A2A,
      @"darkgray" : @0xA9A9A9,
      @"lightgray" : @0xD3D3D3
    };
  });
  unsigned v = 0;
  NSNumber *known = names[s];
  if (known) {
    v = known.unsignedIntValue;
  } else if ([s hasPrefix:@"#"] && (s.length == 7 || s.length == 4)) {
    v = (unsigned)strtoul([s substringFromIndex:1].UTF8String, NULL, 16);
    if (s.length == 4) v = (v >> 8 & 15) * 0x110000 | (v >> 4 & 15) * 0x1100 | (v & 15) * 0x11;
  } else if ([s hasPrefix:@"rgb"]) {
    const char *p = strchr(s.UTF8String, '(');
    CGFloat c[4] = {0, 0, 0, 1};
    for (int i = 0; p && i < 4 && (*p == '(' || *p == ','); i++) {
      char *end;
      c[i] = strtod(p + 1, &end);
      for (p = end; *p == ' '; p++) {}
    }
    return [UIColor colorWithRed:c[0] / 255 green:c[1] / 255 blue:c[2] / 255 alpha:c[3]];
  } else {
    return nil;
  }
  return [UIColor colorWithRed:(v >> 16) / 255.0 green:(v >> 8 & 255) / 255.0 blue:(v & 255) / 255.0 alpha:1];
}

static CGFloat length_of(NSString *v, ApxHtmlStyle *s) {
  CGFloat n = v.doubleValue;
  if (!isfinite(n)) return 0;
  n = fmin(fmax(n, -10000), 10000);
  return [v.lowercaseString hasSuffix:@"em"] ? n * s->size : n;
}
static void declare(ApxHtmlStyle *s, NSString *css) {
  for (NSString *each in [css componentsSeparatedByString:@";"]) {
    NSRange colon = [each rangeOfString:@":"];
    if (!colon.length) continue;
    NSCharacterSet *blank = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *key = [[each substringToIndex:colon.location] stringByTrimmingCharactersInSet:blank].lowercaseString;
    NSString *value = [[each substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:blank],
             *low = value.lowercaseString;
    if ([key isEqualToString:@"color"]) {
      s->color = color_named(value) ?: s->color;
    } else if ([key isEqualToString:@"background-color"] || [key isEqualToString:@"background"]) {
      s->back = color_named(value) ?: s->back;
    } else if ([key isEqualToString:@"font-size"]) {
      CGFloat n = value.doubleValue;
      if (n > 0) s->size = [low hasSuffix:@"em"] ? s->size * n : [low hasSuffix:@"%"] ? s->size * n / 100 : n;
    } else if ([key isEqualToString:@"font-family"]) {
      NSString *first = [value componentsSeparatedByString:@","].firstObject;
      s->family = [first stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" '\"\n"]];
    } else if ([key isEqualToString:@"font-weight"]) {
      s->weight = [low hasPrefix:@"bold"]           ? 700
                  : [low isEqualToString:@"normal"] ? 400
                  : value.intValue >= 100           ? value.intValue
                                                    : s->weight;
    } else if ([key isEqualToString:@"font-style"]) {
      s->italic = [low isEqualToString:@"italic"] || [low isEqualToString:@"oblique"];
    } else if ([key hasPrefix:@"text-decoration"]) {
      s->underline = [low rangeOfString:@"underline"].length > 0;
      s->strike = [low rangeOfString:@"line-through"].length > 0;
    } else if ([key isEqualToString:@"margin"]) {
      NSMutableArray *v = [[low componentsSeparatedByCharactersInSet:blank] mutableCopy];
      [v removeObject:@""];
      if (!v.count || v.count > 4) continue;
      s->top = length_of(v[0], s), s->right = length_of(v.count > 1 ? v[1] : v[0], s), s->bottom = length_of(v.count > 2 ? v[2] : v[0], s);
      s->left = v.count > 3 ? length_of(v[3], s) : s->right;
    } else if ([key isEqualToString:@"margin-top"]) s->top = length_of(low, s);
    else if ([key isEqualToString:@"margin-right"]) s->right = length_of(low, s);
    else if ([key isEqualToString:@"margin-bottom"]) s->bottom = length_of(low, s);
    else if ([key isEqualToString:@"margin-left"]) s->left = length_of(low, s);
    else if ([key isEqualToString:@"text-indent"]) s->first = length_of(low, s);
    else if ([key isEqualToString:@"line-height"]) {
      CGFloat n = length_of(low, s);
      s->line = n <= 0 ? NAN : [low hasSuffix:@"%"] ? -n / 100 : [low hasSuffix:@"px"] || [low hasSuffix:@"pt"] || [low hasSuffix:@"em"] ? n : -n;
    } else if ([key isEqualToString:@"letter-spacing"]) s->spread = length_of(low, s);
    else if ([key isEqualToString:@"vertical-align"] && [low hasSuffix:@"px"]) s->raise = length_of(low, s);
    else if ([key isEqualToString:@"direction"]) s->rtl = [low isEqualToString:@"rtl"];
    else if ([key isEqualToString:@"white-space"]) s->pre = [low hasPrefix:@"pre"] && ![low isEqualToString:@"pre-line"];
    else if ([key isEqualToString:@"text-align"]) {
      s->align = [low isEqualToString:@"center"]    ? NSTextAlignmentCenter
                 : [low isEqualToString:@"right"]   ? NSTextAlignmentRight
                 : [low isEqualToString:@"justify"] ? NSTextAlignmentJustified
                                                    : NSTextAlignmentLeft;
    }
  }
}

- (UIFont *)fontFor:(ApxHtmlStyle *)s {
  UIFont *f = nil;
  if (s->family) {
    NSString *low = s->family.lowercaseString;
    if ([low hasPrefix:@"-apple-system"] || [low hasPrefix:@".sf"] || [low isEqualToString:@"system-ui"])
      f = [UIFont systemFontOfSize:s->size];
    else f = [UIFont fontWithName:s->family size:s->size];
  }
  if (!f) f = [UIFont fontWithName:@"Times New Roman" size:s->size] ?: [UIFont systemFontOfSize:s->size];
  UIFontDescriptorSymbolicTraits t = f.fontDescriptor.symbolicTraits, want = t;
  if (s->weight >= 600) want |= UIFontDescriptorTraitBold;
  if (s->italic) want |= UIFontDescriptorTraitItalic;
  if (want == t) return f;
  UIFontDescriptor *d = [f.fontDescriptor fontDescriptorWithSymbolicTraits:want];
  return d ? [UIFont fontWithDescriptor:d size:s->size] : f;
}
- (NSDictionary *)attributesFor:(ApxHtmlStyle *)s {
  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  p.alignment = s->align;
  if ([s->block isEqualToString:@"p"] || [s->block hasPrefix:@"h"]) p.paragraphSpacing = s->size;
  if (s->depth) {
    CGFloat in = 36 * s->depth;
    p.headIndent = in;
    p.tabStops = @[ [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:in - 25 options:nil],
                    [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:in options:nil] ];
  }
  if (s->block.length && !s->depth) {
    if (!isnan(s->top)) p.paragraphSpacingBefore = fmax(s->top, 0);
    if (!isnan(s->left)) p.headIndent = p.firstLineHeadIndent = fmax(s->left, 0);
    if (!isnan(s->right) && s->right > 0) p.tailIndent = -s->right;
    if (!isnan(s->first)) p.firstLineHeadIndent = fmax(p.headIndent + s->first, 0);
  }
  if (s->block.length && !isnan(s->bottom)) p.paragraphSpacing = fmax(s->bottom, 0);
  if (s->line > 0) p.minimumLineHeight = p.maximumLineHeight = s->line;
  else if (s->line < 0) p.lineHeightMultiple = -s->line;
  if (s->rtl) p.baseWritingDirection = NSWritingDirectionRightToLeft;
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[NSFontAttributeName] = [self fontFor:s];
  a[NSParagraphStyleAttributeName] = p;
  a[NSForegroundColorAttributeName] = s->color;
  if (s->back) a[NSBackgroundColorAttributeName] = s->back;
  if (s->underline) a[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
  if (s->strike) a[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
  if (s->raise) a[NSBaselineOffsetAttributeName] = @(s->raise);
  if (s->spread) a[NSKernAttributeName] = @(s->spread);
  if (s->link) a[NSLinkAttributeName] = [NSURL URLWithString:s->link] ?: s->link;
  return a;
}
- (void)put:(NSString *)text {
  if (text.length)
    [_out appendAttributedString:[[NSAttributedString alloc] initWithString:text
                                                                 attributes:[self attributesFor:_stack.lastObject]]];
}
- (void)endLine {  // a block starts or ends: what is there closes its line
  if (!_start && [_out.string hasSuffix:@" "]) [_out deleteCharactersInRange:NSMakeRange(_out.length - 1, 1)];
  if (!_start) [self put:@"\n"];
  else if (_broken && [_out.string hasSuffix:@"\u2028"]) [_out.mutableString replaceCharactersInRange:NSMakeRange(_out.length - 1, 1) withString:@"\n"];  // a br at a block's end
  _broken = NO;
  _start = YES;
  _space = NO;
}
- (void)words:(NSString *)text {
  if (_stack.lastObject->pre) {
    [self put:text];
    if (text.length) _start = [text hasSuffix:@"\n"];
    return;
  }
  NSMutableString *run = [NSMutableString string];
  for (NSUInteger i = 0; i < text.length; i++) {
    unichar c = [text characterAtIndex:i];
    if (c == ' ' || c == '\n' || c == '\t' || c == '\r') {
      _space = !_start;
      continue;
    }
    if (_space) [run appendString:@" "];
    [run appendFormat:@"%C", c];
    _space = _start = NO;
  }
  if (_space && run.length) [run appendString:@" "], _space = NO, _start = NO;
  else if (_space && _out.length && !run.length) [run appendString:@" "], _space = NO;
  // A space already there takes the place of one more.
  if ([run hasPrefix:@" "] && [_out.string hasSuffix:@" "]) [run deleteCharactersInRange:NSMakeRange(0, 1)];
  [self put:run];
}

static NSString *entities(NSString *s) {
  if (![s rangeOfString:@"&"].length) return s;
  static NSDictionary *names;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    names = @{
      @"amp" : @"&",
      @"lt" : @"<",
      @"gt" : @">",
      @"quot" : @"\"",
      @"apos" : @"'",
      @"nbsp" : @"\u00A0",
      @"copy" : @"\u00A9",
      @"reg" : @"\u00AE",
      @"trade" : @"\u2122",
      @"hellip" : @"\u2026",
      @"mdash" : @"\u2014",
      @"ndash" : @"\u2013",
      @"lsquo" : @"\u2018",
      @"rsquo" : @"\u2019",
      @"ldquo" : @"\u201C",
      @"rdquo" : @"\u201D",
      @"bull" : @"\u2022",
      @"euro" : @"\u20AC",
      @"pound" : @"\u00A3",
      @"deg" : @"\u00B0",
      @"times" : @"\u00D7",
      @"middot" : @"\u00B7",
      @"laquo" : @"\u00AB",
      @"raquo" : @"\u00BB",
      @"yen" : @"\u00A5",
      @"cent" : @"\u00A2"
    };
  });
  NSMutableString *out = [NSMutableString string];
  NSUInteger i = 0;
  while (i < s.length) {
    NSRange amp = [s rangeOfString:@"&" options:0 range:NSMakeRange(i, s.length - i)];
    if (!amp.length) break;
    [out appendString:[s substringWithRange:NSMakeRange(i, amp.location - i)]];
    NSUInteger from = amp.location + 1, room = MIN((NSUInteger)10, s.length - from);
    NSRange semi = [s rangeOfString:@";" options:0 range:NSMakeRange(from, room)];
    NSString *name = semi.length ? [s substringWithRange:NSMakeRange(from, semi.location - from)] : nil,
             *is = name ? names[name] : nil;
    if (!is && [name hasPrefix:@"#"] && name.length > 1) {
      bool hex = [name hasPrefix:@"#x"] || [name hasPrefix:@"#X"];
      uint32_t c = (uint32_t)strtoul([name substringFromIndex:hex ? 2 : 1].UTF8String, NULL, hex ? 16 : 10);
      if (c >= 0x10000 && c < 0x110000)
        is = [NSString
            stringWithFormat:@"%C%C", (unichar)(0xD800 + ((c - 0x10000) >> 10)), (unichar)(0xDC00 + (c & 0x3FF))];
      else if (c && c < 0x10000) is = [NSString stringWithFormat:@"%C", (unichar)c];
    }
    [out appendString:is ?: @"&"];
    i = is ? NSMaxRange(semi) : from;
  }
  if (i < s.length) [out appendString:[s substringFromIndex:i]];
  return out;
}

static NSDictionary *attributes_of(NSString *s) {  // of a tag: name="value"
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  NSUInteger n = s.length, i = 0;
#define C [s characterAtIndex:i]
#define BLANK(c) ((c) == ' ' || (c) == '\n' || (c) == '\t' || (c) == '\r' || (c) == '/')
  while (i < n) {
    while (i < n && BLANK(C)) i++;
    NSUInteger from = i;
    while (i < n && C != '=' && !BLANK(C)) i++;
    NSString *name = [s substringWithRange:NSMakeRange(from, i - from)].lowercaseString, *value = @"";
    while (i < n && BLANK(C)) i++;
    if (i < n && C == '=') {
      i++;
      while (i < n && BLANK(C) && C != '/') i++;
      unichar quote = i < n && (C == '"' || C == '\'') ? C : 0;
      if (quote) i++;
      from = i;
      while (i < n && (quote ? C != quote : !(BLANK(C) && C != '/'))) i++;
      value = [s substringWithRange:NSMakeRange(from, i - from)];
      if (quote) i++;
    }
    if (name.length) all[name] = entities(value);
  }
#undef C
  return all;
}

- (void)sheet:(NSString *)css {
  for (NSString *rule in [css componentsSeparatedByString:@"}"]) {
    NSRange open = [rule rangeOfString:@"{"];
    if (!open.length) continue;
    for (NSString *one in [[rule substringToIndex:open.location] componentsSeparatedByString:@","])
      [_rules addObject:@[
        [one stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]],
        [rule substringFromIndex:open.location + 1]
      ]];
  }
}

static bool one_of(NSString *t, NSString *list) {
  return [list rangeOfString:[NSString stringWithFormat:@" %@ ", t]].length > 0;
}
#define BLOCKS @" p div h1 h2 h3 h4 h5 h6 ul ol li blockquote pre section article table tr "
#define EMPTY @" br img hr meta link input "

// What an img shows: data: addresses, and files in the document's own folder. Nothing is fetched, and nothing read from elsewhere.
- (NSData *)source:(NSString *)src {
  NSString *low = [src substringToIndex:MIN(src.length, (NSUInteger)8)].lowercaseString;
  if ([low hasPrefix:@"data:"]) {
    NSRange comma = [src rangeOfString:@","];
    if (!comma.length) return nil;
    NSString *kind = [src substringToIndex:comma.location].lowercaseString, *rest = [src substringFromIndex:comma.location + 1];
    rest = rest.stringByRemovingPercentEncoding ?: rest;
    return [kind hasSuffix:@";base64"] ? [[NSData alloc] initWithBase64EncodedString:rest options:NSDataBase64DecodingIgnoreUnknownCharacters]
                                       : [rest dataUsingEncoding:NSISOLatin1StringEncoding];
  }
  if ([low hasPrefix:@"http:"] || [low hasPrefix:@"https:"] || [low hasPrefix:@"//"]) {
    apx_gap("NSHTMLTextDocumentType: images are not fetched from the network");
    return nil;
  }
  if (!_folder) return nil;
  NSString *path = [low hasPrefix:@"file:"] ? [NSURL URLWithString:src].path : src.stringByRemovingPercentEncoding ?: src;
  if (!path.length) return nil;
  if (!path.isAbsolutePath) path = [_folder stringByAppendingPathComponent:path];
  path = path.stringByResolvingSymlinksInPath;  // and its ".."
  if (![path hasPrefix:[_folder.stringByResolvingSymlinksInPath stringByAppendingString:@"/"]]) return nil;
  NSDictionary *about = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
  if (![about.fileType isEqualToString:NSFileTypeRegular] || about.fileSize > _room) return nil;
  _room -= about.fileSize;
  return [NSData dataWithContentsOfFile:path];
}
- (void)image:(NSDictionary *)a {
  NSString *src = a[@"src"] ?: @"";
  if (!_pictures) _pictures = [NSMutableDictionary dictionary], _room = 64 << 20;
  NSArray *known = _pictures[src];  // one that stands there a thousand times is read once
  if (!known) {
    NSData *data = [self source:src];
    UIImage *read = data ? [UIImage imageWithData:data] : nil;
    known = _pictures[src] = read ? @[ read, data ] : (id)NSNull.null;
  }
  UIImage *image = known == (id)NSNull.null ? nil : known[0];
  CGSize own = image.size, size = own;
  if (own.width <= 0 || own.height <= 0) return;
  double w = [a[@"width"] doubleValue], h = [a[@"height"] doubleValue];
  if (w > 0 && h > 0) size = CGSizeMake(w, h);
  else if (w > 0) size = CGSizeMake(w, own.height * w / own.width);
  else if (h > 0) size = CGSizeMake(own.width * h / own.height, h);
  NSTextAttachment *attachment = [[NSTextAttachment alloc] initWithData:known[1] ofType:nil];
  attachment.image = image;
  attachment.bounds = CGRectMake(0, 0, fmin(size.width, 4096), fmin(size.height, 4096));
  NSMutableDictionary *how = [[self attributesFor:_stack.lastObject] mutableCopy];
  how[NSAttachmentAttributeName] = attachment;
  if (_space && !_start && ![_out.string hasSuffix:@" "]) [self put:@" "];
  [_out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\uFFFC" attributes:how]];
  _space = _start = NO;
}

- (void)open:(NSString *)t with:(NSDictionary *)a {
  if (one_of(t, BLOCKS)) [self endLine];
  if ([t isEqualToString:@"br"]) {
    NSString *b = _stack.lastObject->block;
    [self put:[b isEqualToString:@"p"] || [b isEqualToString:@"li"] || [b hasPrefix:@"h"] ? @"\u2028" : @"\n"];
    _start = _broken = YES;
    _space = NO;
    return;
  }
  if ([t isEqualToString:@"img"]) [self image:a];
  if (one_of(t, EMPTY)) return;
  ApxHtmlStyle *s = [_stack.lastObject copy];
  if (one_of(t, BLOCKS)) s->block = t, s->top = s->right = s->bottom = s->left = NAN;  // what is around a block is not around those in it
  static const CGFloat scale[] = {2, 1.5, 1.17, 1, 0.83, 0.67};
  if (one_of(t, @" b strong th ")) s->weight = 700;
  else if (one_of(t, @" i em cite ")) s->italic = YES;
  else if (one_of(t, @" u ins ")) s->underline = YES;
  else if (one_of(t, @" s strike del ")) s->strike = YES;
  else if (one_of(t, @" code tt kbd samp pre ")) s->family = @"Courier";
  else if ([t isEqualToString:@"small"]) s->size *= 0.83;
  else if ([t isEqualToString:@"big"]) s->size *= 1.2;
  else if ([t isEqualToString:@"center"]) s->align = NSTextAlignmentCenter;
  else if ([t isEqualToString:@"sup"]) s->raise = s->size / 3, s->size *= 0.83;
  else if ([t isEqualToString:@"sub"]) s->raise = -s->size / 5, s->size *= 0.83;
  else if (t.length == 2 && [t hasPrefix:@"h"] && [t characterAtIndex:1] >= '1' && [t characterAtIndex:1] <= '6') {
    s->size *= scale[[t characterAtIndex:1] - '1'];
    s->weight = 700;
  } else if ([t isEqualToString:@"ul"] || [t isEqualToString:@"ol"]) {
    s->depth++;
    s->item = [t isEqualToString:@"ul"] ? -1 : 0;
  } else if ([t isEqualToString:@"a"] && a[@"href"]) {
    s->link = a[@"href"];
    s->underline = YES;
    s->color = [UIColor colorWithRed:0 green:0 blue:0.933 alpha:1];
  }
  if ([t isEqualToString:@"pre"]) s->pre = YES;
  if ([t isEqualToString:@"font"]) {
    if (a[@"color"]) s->color = color_named(a[@"color"]) ?: s->color;
    if (a[@"face"]) s->family = a[@"face"];
    static const CGFloat sizes[] = {10, 13, 16, 18, 24, 32, 48};
    int n = [a[@"size"] intValue];
    if (n >= 1 && n <= 7) s->size = sizes[n - 1] * 0.75;
  }
  if (a[@"align"]) declare(s, [@"text-align:" stringByAppendingString:a[@"align"]]);
  NSArray *classes = [a[@"class"] componentsSeparatedByString:@" "];
  for (NSArray *rule in _rules) {
    NSString *selector = rule[0];
    NSRange dot = [selector rangeOfString:@"."];
    NSString *of = dot.length ? [selector substringToIndex:dot.location] : selector;
    bool fits = !of.length || [of isEqualToString:@"*"] || [of caseInsensitiveCompare:t] == NSOrderedSame;
    if (dot.length) fits = fits && [classes containsObject:[selector substringFromIndex:dot.location + 1]];
    if ([of hasPrefix:@"#"]) fits = [[of substringFromIndex:1] isEqualToString:a[@"id"] ?: @""];
    if (fits) declare(s, rule[1]);
  }
  if (a[@"style"]) declare(s, a[@"style"]);
  if ([t isEqualToString:@"li"] && s->depth) {
    ApxHtmlStyle *list = _stack.lastObject;
    [_stack addObject:s];
    [self put:list->item < 0 ? @"\t\u2022\t" : [NSString stringWithFormat:@"\t%d.\t", ++list->item]];
    [_stack removeLastObject];
    _start = NO;
  }
  s->tag = t;
  [_stack addObject:s];
}
- (void)close:(NSString *)t {
  NSUInteger i = _stack.count;
  while (i > 1 && ![_stack[i - 1]->tag isEqualToString:t]) i--;
  if (i <= 1) return;  // was never opened
  if (one_of(t, BLOCKS)) {
    [_stack removeObjectsInRange:NSMakeRange(i, _stack.count - i)];
    [self endLine];
  }
  [_stack removeObjectsInRange:NSMakeRange(i - 1, _stack.count - i + 1)];
}

- (NSAttributedString *)read:(NSString *)html {
  _out = [[NSMutableAttributedString alloc] init];
  _rules = [NSMutableArray array];
  _start = YES;
  ApxHtmlStyle *base = [[ApxHtmlStyle alloc] init];
  base->tag = base->block = @"";
  base->size = 12;
  base->weight = 400;
  base->top = base->right = base->bottom = base->left = base->first = base->line = NAN;
  base->color = [UIColor colorWithRed:0 green:0 blue:0 alpha:1];
  base->align = NSTextAlignmentNatural;
  _stack = [NSMutableArray arrayWithObject:base];
  // Rules for the body hold without a <body> tag too.
  bool body = [html rangeOfString:@"<body" options:NSCaseInsensitiveSearch].length > 0;
  NSUInteger n = html.length, i = 0;
  while (i < n) {
    NSRange lt = [html rangeOfString:@"<" options:0 range:NSMakeRange(i, n - i)];
    NSUInteger end = lt.length ? lt.location : n;
    if (end > i) [self words:entities([html substringWithRange:NSMakeRange(i, end - i)])];
    if (!lt.length) break;
    if ([html compare:@"<!--" options:0 range:NSMakeRange(end, MIN((NSUInteger)4, n - end))] == NSOrderedSame) {
      NSRange close = [html rangeOfString:@"-->" options:0 range:NSMakeRange(end, n - end)];
      i = close.length ? NSMaxRange(close) : n;
      continue;
    }
    NSRange gt = [html rangeOfString:@">" options:0 range:NSMakeRange(end, n - end)];
    if (!gt.length) break;
    NSString *inside = [html substringWithRange:NSMakeRange(end + 1, gt.location - end - 1)];
    i = NSMaxRange(gt);
    bool closing = [inside hasPrefix:@"/"];
    if (closing) inside = [inside substringFromIndex:1];
    NSRange blank = [inside rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" \n\t\r/"]];
    NSString *t = (blank.length ? [inside substringToIndex:blank.location] : inside).lowercaseString;
    if (!t.length || [t hasPrefix:@"!"] || [t hasPrefix:@"?"]) continue;
    if (!closing && one_of(t, @" style script title ")) {
      NSRange close = [html rangeOfString:[@"</" stringByAppendingString:t]
                                  options:NSCaseInsensitiveSearch
                                    range:NSMakeRange(i, n - i)];
      NSUInteger stop = close.length ? close.location : n;
      if ([t isEqualToString:@"style"]) {
        [self sheet:[html substringWithRange:NSMakeRange(i, stop - i)]];
        if (!body)
          for (NSArray *rule in _rules)
            if ([@[ @"body", @"html", @"*" ] containsObject:rule[0]]) declare(base, rule[1]);
      }
      i = stop;
      continue;
    }
    if (closing) [self close:t];
    else [self open:t with:blank.length ? attributes_of([inside substringFromIndex:blank.location]) : @{}];
  }
  return _out;
}
@end

@implementation NSAttributedString (NSAttributedStringDocumentFormats)
static NSError *document_error(NSInteger code) { return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:nil]; }
enum { INAPPLICABLE_TO_READ = 65806, INAPPLICABLE_TO_WRITE = 66062 };  // NSTextReadInapplicableDocumentTypeError, NSTextWriteInapplicableDocumentTypeError
- (instancetype)initWithData:(NSData *)data
                     options:(NSDictionary *)options
          documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> **)found
                       error:(NSError **)error {
  return [self _apxInitWithData:data in:nil options:options documentAttributes:found error:error];
}
- (instancetype)initWithURL:(NSURL *)url
                    options:(NSDictionary *)options
         documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> **)found
                      error:(NSError **)error {
  if (url.isFileURL && [url.pathExtension.lowercaseString isEqualToString:@"rtfd"]) {
    NSFileWrapper *folder = [[NSFileWrapper alloc] initWithURL:url options:0 error:error];
    if (folder.isDirectory) return [self _apxInitWithFolder:folder documentAttributes:found error:error];
    if (!folder) return nil;
  }
  NSData *data = url.isFileURL ? [NSData dataWithContentsOfURL:url options:0 error:error] : nil;
  if (!url.isFileURL) {
    apx_gap("-[NSAttributedString initWithURL:options:documentAttributes:error:]: only files are read");
    if (error) *error = document_error(NSFileReadUnsupportedSchemeError);
  }
  if (!data) return nil;
  NSMutableDictionary *how = [options mutableCopy] ?: [NSMutableDictionary dictionary];
  NSString *kind = url.pathExtension.lowercaseString;
  if (!how[NSDocumentTypeDocumentOption] && ([kind isEqualToString:@"html"] || [kind isEqualToString:@"htm"])) how[NSDocumentTypeDocumentOption] = NSHTMLTextDocumentType;
  return [self _apxInitWithData:data in:url.path.stringByDeletingLastPathComponent options:how documentAttributes:found error:error];
}
- (instancetype)_apxInitWithFolder:(NSFileWrapper *)folder
                documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> **)found
                             error:(NSError **)error __attribute__((objc_method_family(init))) {
  NSAttributedString *read = apx_rtfd_read(folder);
  if (!read) {
    if (error) *error = document_error(INAPPLICABLE_TO_READ);
    return nil;
  }
  if (found) *found = @{NSDocumentTypeDocumentAttribute : NSRTFDTextDocumentType};
  return [self initWithAttributedString:read];
}
- (instancetype)_apxInitWithData:(NSData *)data
                              in:(NSString *)folder
                         options:(NSDictionary *)options
              documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> **)found
                           error:(NSError **)error __attribute__((objc_method_family(init))) {
  NSString *type = options[NSDocumentTypeDocumentOption];
  const char *b = data.bytes;
  if (!type)
    type = data.length > 5 && !strncmp(b, "{\\rtf", 5) ? NSRTFTextDocumentType
           : data.length && b[0] == '<'                ? NSHTMLTextDocumentType
                                                       : NSPlainTextDocumentType;
  if (data && [type isEqualToString:NSRTFDTextDocumentType]) return [self _apxInitWithFolder:[[NSFileWrapper alloc] initWithSerializedRepresentation:data] documentAttributes:found error:error];
  BOOL rich = [type isEqualToString:NSRTFTextDocumentType];
  NSAttributedString *read = rich ? apx_rtf_read(data) : nil;
  if (!data || (rich && !read)) {
    if (error) *error = document_error(INAPPLICABLE_TO_READ);
    return nil;
  }
  if (rich) {
    if (found) *found = @{NSDocumentTypeDocumentAttribute : type};
    return [self initWithAttributedString:read];
  }
  NSNumber *encoding = options[NSCharacterEncodingDocumentOption];
  // Without an encoding, HTML is Latin-1 on iOS, which every app learns to avoid: valid UTF-8 is read as that here.
  NSString *text = [[NSString alloc] initWithData:data
                                         encoding:encoding ? encoding.unsignedIntegerValue : NSUTF8StringEncoding]
                       ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
  if (found)
    *found = @{
      NSDocumentTypeDocumentAttribute : type,
      NSCharacterEncodingDocumentAttribute : encoding ?: @(NSUTF8StringEncoding)
    };
  if (![type isEqualToString:NSHTMLTextDocumentType])
    return [self initWithString:text ?: @"" attributes:options[NSDefaultAttributesDocumentOption]];
  ApxHtmlReader *reader = [[ApxHtmlReader alloc] init];
  reader->_folder = folder;
  return [self initWithAttributedString:[reader read:text ?: @""]];
}
- (NSData *)dataFromRange:(NSRange)range
       documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> *)attributes
                    error:(NSError **)error {
  NSAttributedString *part = [self attributedSubstringFromRange:range];
  NSString *type = attributes[NSDocumentTypeDocumentAttribute];
  if ([type isEqualToString:NSRTFTextDocumentType]) return apx_rtf_write(part);
  if ([type isEqualToString:NSPlainTextDocumentType]) {
    NSNumber *encoding = attributes[NSCharacterEncodingDocumentAttribute];
    return [part.string dataUsingEncoding:encoding ? encoding.unsignedIntegerValue : NSUTF8StringEncoding allowLossyConversion:YES];
  }
  if ([type isEqualToString:NSRTFDTextDocumentType]) return apx_rtfd_write(part).serializedRepresentation;
  if ([type isEqualToString:NSHTMLTextDocumentType]) {
    NSNumber *encoding = attributes[NSCharacterEncodingDocumentAttribute];
    bool plain = encoding && encoding.unsignedIntegerValue != NSUTF8StringEncoding;  // the page says that it is UTF-8: ASCII is
    return [apx_html_write(part, plain) dataUsingEncoding:plain ? NSASCIIStringEncoding : NSUTF8StringEncoding allowLossyConversion:YES];
  }
  if (error) *error = document_error(INAPPLICABLE_TO_WRITE);
  return nil;
}
- (NSFileWrapper *)fileWrapperFromRange:(NSRange)range
                     documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> *)attributes
                                  error:(NSError **)error {
  if ([attributes[NSDocumentTypeDocumentAttribute] isEqualToString:NSRTFDTextDocumentType]) return apx_rtfd_write([self attributedSubstringFromRange:range]);
  NSData *data = [self dataFromRange:range documentAttributes:attributes error:error];
  return data ? [[NSFileWrapper alloc] initRegularFileWithContents:data] : nil;
}
@end
