#import "RichText.h"
#import <UIKit/NSParagraphStyle.h>
#import <UIKit/NSTextAttachment.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIFont.h>
#import <UIKit/UIImage.h>
#import "ApxTextLayout.h"
#include "apx.h"
#include <ctype.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

// ---- Reading ----
//
// Files come from anywhere: no number in one is used before it is within bounds, and its text changes its look at most MOST_LOOKS times.

enum { LARGEST = 64 << 20, DEEPEST = 200, MOST_TABS = 32, MOST_COLORS = 4096, MOST_LOOKS = 100000, MOST_ATTACHED = 10000 };
typedef enum { Text, Skip, Fonts, Colors, Instruction, Picture, File } Destination;

// What a brace keeps, and a closing one brings back.
typedef struct {
  Destination to;
  int font, half, color, back, link;  // half: the size in half points; link: 1 + its place in _links
  int underline, raise, spread;       // spread: twips between letters
  int unicodeSkip;                    // how many characters stand after \u for those who do not know it
  bool bold, italic, strike, hidden;
  // Of the paragraph, in twips.
  int align, first, left, right, before, after, line, tabs, tab[MOST_TABS];
  bool exactly, multiple, rtl, table;
} State;

@interface ApxRtfReader : NSObject
@end
@implementation ApxRtfReader {
  const uint8_t *_p;
  size_t _n, _at;
  State _s, *_stack;
  int _depth;
  size_t _beyond;  // braces open that were too many to keep
  int _standard, _skip;  // the document's font; characters to leave out after \u
  NSStringEncoding _encoding;  // of the document
  NSMutableDictionary<NSNumber *, NSNumber *> *_encodings;  // of fonts that have one of their own
  NSDictionary *_look;  // of the last run
  int _looks, _attached;
  NSMutableAttributedString *_out;
  NSMutableString *_run, *_name;  // of the state _s; the name of a font, or a field's instruction
  NSMutableData *_bytes;          // of _run, not yet read as characters
  NSMutableDictionary<NSNumber *, NSString *> *_fonts;
  NSMutableDictionary<NSString *, UIFont *> *_made;
  NSMutableArray *_colors, *_links;
  int _rgb[3];
  bool _colored;
  // The picture that is being read, or the name of a file of an RTFD.
  NSMutableData *_picture;
  int _digit;  // the first of two hexadecimal ones, -1: none
  int _kind;   // of the picture; 0: neither PNG nor JPEG
  double _wide, _high, _scaleX, _scaleY;
  int _cells, _cell[MOST_TABS], _rowLeft, _gap;  // of the row, in twips: where each cell ends
  struct { int width, color; } _borders[MOST_TABS][4];  // top, left, bottom, right; twips; 0: none
  int _backs[MOST_TABS], _side;                         // colours; the border that the next words are about, -1: none of a cell's
  ApxTextCells *_row;                                   // the same for the layout, once there is text for it
 @package
  NSDictionary<NSString *, NSFileWrapper *> *_files;
}

static int hex(uint8_t c) { return isdigit(c) ? c - '0' : isxdigit(c) ? tolower(c) - 'a' + 10 : -1; }
static int within(long v, int least, int most) { return v < least ? least : v > most ? most : (int)v; }

- (UIFont *)font {
  NSString *name = _fonts[@(_s.font)] ?: _fonts[@(_standard)] ?: @"Times New Roman";
  double size = _s.half > 0 ? _s.half / 2.0 : 12;
  NSString *key = [NSString stringWithFormat:@"%@ %g %d %d", name, size, _s.bold, _s.italic];
  UIFont *f = _made[key];
  if (f) return f;
  f = [UIFont fontWithName:name size:size] ?: [UIFont fontWithName:@"Helvetica" size:size];
  UIFontDescriptorSymbolicTraits had = f.fontDescriptor.symbolicTraits,
                                 want = had | (_s.bold ? UIFontDescriptorTraitBold : 0) | (_s.italic ? UIFontDescriptorTraitItalic : 0);
  UIFontDescriptor *d = want == had ? nil : [f.fontDescriptor fontDescriptorWithSymbolicTraits:want];
  if (d) f = [UIFont fontWithDescriptor:d size:size];
  if (_made.count < 1000) _made[key] = f;
  return f;
}
- (UIColor *)color:(int)i { return i > 0 && i < (int)_colors.count && _colors[(NSUInteger)i] != NSNull.null ? _colors[(NSUInteger)i] : nil; }
- (ApxTextCells *)row {
  if (_row) return _row;
  ApxTextCells *r = [ApxTextCells new];
  r->left = _rowLeft / 20.0, r->gap = _gap / 20.0;
  double right = r->left;
  for (int i = 0; i < _cells && i < ApxMostCells; i++) {
    r->right[r->count] = right = fmax(right, _cell[i] / 20.0);
    r->back[r->count] = [self color:_backs[i]];
    for (int k = 0; k < 4; k++) r->borders[r->count][k] = _borders[i][k].width / 20.0, r->colors[r->count][k] = [self color:_borders[i][k].color];
    r->count++;
  }
  return _row = r;
}
- (NSDictionary *)attributes {
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[NSFontAttributeName] = [self font];
  a[NSForegroundColorAttributeName] = [self color:_s.color];
  a[NSBackgroundColorAttributeName] = [self color:_s.back];
  if (_s.underline) a[NSUnderlineStyleAttributeName] = @(_s.underline);
  if (_s.strike) a[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
  if (_s.raise) a[NSBaselineOffsetAttributeName] = @(_s.raise / 2.0);
  if (_s.spread) a[NSKernAttributeName] = @(_s.spread / 20.0);
  if (_s.link) a[NSLinkAttributeName] = _links[(NSUInteger)_s.link - 1];
  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  p.alignment = (NSTextAlignment)_s.align;
  p.headIndent = _s.left / 20.0;
  p.firstLineHeadIndent = MAX(0, _s.left + _s.first) / 20.0;
  p.tailIndent = -_s.right / 20.0;
  p.paragraphSpacingBefore = _s.before / 20.0;
  p.paragraphSpacing = _s.after / 20.0;
  if (_s.line && _s.multiple) p.lineHeightMultiple = abs(_s.line) / 240.0;
  else if (_s.line) p.minimumLineHeight = abs(_s.line) / 20.0;
  if (_s.exactly && !_s.multiple) p.maximumLineHeight = p.minimumLineHeight;
  if (_s.rtl) p.baseWritingDirection = NSWritingDirectionRightToLeft;
  if (_s.table && _cells) {  // a column begins where the cell before it ends
    NSMutableArray *stops = [NSMutableArray array];
    for (int i = 0; i + 1 < _cells; i++)
      if (!i || _cell[i] > _cell[i - 1]) [stops addObject:[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:(_cell[i] + _s.left) / 20.0 options:nil]];
    p.firstLineHeadIndent = p.headIndent = MAX(0, _rowLeft + _s.left) / 20.0;
    p.tabStops = stops;
    p._apxCells = [self row];
  } else if (_s.tabs) {
    NSMutableArray *stops = [NSMutableArray array];
    for (int i = 0; i < _s.tabs; i++) [stops addObject:[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:_s.tab[i] / 20.0 options:nil]];
    p.tabStops = stops;
  }
  a[NSParagraphStyleAttributeName] = p;
  return a;
}

// Bytes of the document's code page, which may take more than one for a character.
- (void)decode {
  if (!_bytes.length) return;
  NSNumber *own = _encodings[@(_s.font)];
  NSString *s = [[NSString alloc] initWithData:_bytes encoding:own ? own.unsignedIntegerValue : _encoding] ?: [[NSString alloc] initWithData:_bytes encoding:NSISOLatin1StringEncoding];
  [_run appendString:s ?: @""];
  _bytes.length = 0;
}
- (void)flush {  // what was read so far has the state that is about to change
  if (!_run.length && !_bytes.length) return;
  @autoreleasepool {
    [self decode];
    if (_looks < MOST_LOOKS) _looks++, _look = [self attributes];
    if (_run.length) [_out appendAttributedString:[[NSAttributedString alloc] initWithString:_run attributes:_look]];
    [_run setString:@""];
  }
}
- (void)byte:(uint8_t)c {
  if (_skip > 0) {
    _skip--;
    return;
  }
  switch (_s.to) {
    case Text:
      if (!_s.hidden) [_bytes appendBytes:&c length:1];
      break;
    case Fonts:
      if (c == ';') [self nameFont];
      else if (_name.length < 200) [_name appendFormat:@"%c", c];
      break;
    case Colors:
      if (c != ';') break;
      if (_colors.count < MOST_COLORS)
        [_colors addObject:_colored ? [UIColor colorWithRed:_rgb[0] / 255.0 green:_rgb[1] / 255.0 blue:_rgb[2] / 255.0 alpha:1] : (id)NSNull.null];
      _colored = false, _rgb[0] = _rgb[1] = _rgb[2] = 0;
      break;
    case Instruction:
      if (_name.length < 4096) [_name appendFormat:@"%c", c];
      break;
    case File:
      if (_name.length < 1024) [_name appendFormat:@"%c", c];
      break;
    case Picture:
    case Skip: break;
  }
}
// The hexadecimal digits of a picture from here on.
- (void)digits {
  uint8_t some[4096];
  size_t n = 0;
  for (; _at < _n && _p[_at] != '{' && _p[_at] != '}' && _p[_at] != '\\'; _at++) {
    int v = hex(_p[_at]);
    if (v < 0) continue;
    if (_digit < 0) { _digit = v; continue; }
    some[n++] = (uint8_t)(_digit << 4 | v), _digit = -1;
    if (n == sizeof some) [_picture appendBytes:some length:n], n = 0;
  }
  [_picture appendBytes:some length:n];
}
// A picture stands in the text as an attachment.
- (void)attach:(NSTextAttachment *)a {
  if (_wide > 0 && _high > 0) a.bounds = CGRectMake(0, 0, fmin(_wide, 4096), fmin(_high, 4096));
  _wide = _high = 0;
  if (_s.hidden) return;
  if (_attached == MOST_ATTACHED) return apx_gap("RTF: more than 10000 attachments (the others are left out)");
  _attached++;
  NSMutableDictionary *how = [[self attributes] mutableCopy];
  how[NSAttachmentAttributeName] = a;
  [_out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\uFFFC" attributes:how]];
}
- (void)nameFont {
  NSString *name = [_name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (name.length && _fonts.count < 4096) _fonts[@(_s.font)] = name;
  [_name setString:@""];
}
- (void)character:(unichar)c {
  if (_s.to == Fonts || _s.to == Instruction || _s.to == File) {
    if (_name.length < 4096) [_name appendFormat:@"%C", c];
  } else if (_s.to == Text && !_s.hidden) {
    [self decode];
    [_run appendFormat:@"%C", c];
  }
}

- (void)open {
  _skip = 0;
  if (_depth == DEEPEST) {
    _beyond++;
    return;
  }
  [self flush];
  _stack[_depth++] = _s;
}
- (void)close {
  _skip = 0;
  if (_beyond) {
    _beyond--;
    return;
  }
  if (!_depth) return;
  [self flush];
  State was = _s;
  _s = _stack[--_depth];
  if (was.to == Fonts) [self nameFont];
  if (was.to == Picture && _s.to == Text) {
    if (_picture.length && _kind) {
      _wide *= _scaleX, _high *= _scaleY;
      [self attach:[[NSTextAttachment alloc] initWithData:_picture ofType:_kind == 1 ? @"public.png" : @"public.jpeg"]];
    } else if (_picture.length) apx_gap("RTF: pictures that are neither PNG nor JPEG are left out");
    _picture = nil;
  }
  if (was.to == File && _s.to == Text) {
    NSFileWrapper *file = _files[[_name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    [_name setString:@""];
    if (file.isRegularFile) {
      NSTextAttachment *a = [[NSTextAttachment alloc] init];
      a.fileWrapper = file;
      [self attach:a];
    }
    _skip = 1;  // the character that stands for it to who does not know files
    return;
  }
  if (was.to != Instruction || _s.to == Instruction) return;
  // HYPERLINK "address", for the group after this one: the field's result.
  NSString *want = [_name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  NSRange from = [want rangeOfString:@"\""], to = [want rangeOfString:@"\"" options:NSBackwardsSearch];
  if ([want.uppercaseString hasPrefix:@"HYPERLINK"] && from.length && to.location > from.location) {
    NSString *address = [want substringWithRange:NSMakeRange(from.location + 1, to.location - from.location - 1)];
    [_links addObject:[NSURL URLWithString:address] ?: address];
    _s.link = (int)_links.count;
  }
  [_name setString:@""];
}

- (void)plain {
  State fresh = {.to = _s.to, .font = _standard, .link = _s.link, .unicodeSkip = _s.unicodeSkip};
  fresh.align = _s.align, fresh.first = _s.first, fresh.left = _s.left, fresh.right = _s.right, fresh.before = _s.before, fresh.after = _s.after;
  fresh.table = _s.table, fresh.line = _s.line, fresh.tabs = _s.tabs, fresh.exactly = _s.exactly, fresh.multiple = _s.multiple, fresh.rtl = _s.rtl;
  memcpy(fresh.tab, _s.tab, sizeof fresh.tab);
  _s = fresh;
}
- (void)newParagraphStyle {
  _s.align = NSTextAlignmentNatural;
  _s.first = _s.left = _s.right = _s.before = _s.after = _s.line = _s.tabs = 0;
  _s.exactly = _s.multiple = _s.rtl = _s.table = false;
}

// The code page of a font's character set. 0 for one whose page is not read here: its text is taken to be in the document's.
static long page_of_set(long set) {
  static const short pages[][2] = {{77, 10000}, {128, 932}, {161, 1253}, {162, 1254}, {204, 1251}, {238, 1250}};
  for (size_t i = 0; i < sizeof pages / sizeof *pages; i++)
    if (pages[i][0] == set) return pages[i][1];
  return 0;
}
static NSStringEncoding page(long number) {
  switch (number) {
    case 1250: return NSWindowsCP1250StringEncoding;
    case 1251: return NSWindowsCP1251StringEncoding;
    case 1252: return NSWindowsCP1252StringEncoding;
    case 1253: return NSWindowsCP1253StringEncoding;
    case 1254: return NSWindowsCP1254StringEncoding;
    case 932: return NSShiftJISStringEncoding;
    case 10000: return NSMacOSRomanStringEncoding;
    case 65001: return NSUTF8StringEncoding;
  }
  apx_gap("RTF: a code page that is none of Windows' 932 and 1250 to 1254, the Mac's or UTF-8");
  return NSWindowsCP1252StringEncoding;
}

- (void)word:(const char *)w number:(long)v has:(bool)has starred:(bool)starred {
#define IS(name) !strcmp(w, name)
  // Where the text goes.
  if (IS("fonttbl")) { _s.to = Fonts; return; }
  if (IS("colortbl")) { _s.to = Colors; return; }
  if (IS("fldinst")) { [_name setString:@""]; _s.to = Instruction; return; }
  if (IS("bin")) {
    size_t length = (size_t)MAX(v, 0) > _n - _at ? _n - _at : (size_t)MAX(v, 0);
    if (_s.to == Picture) [_picture appendBytes:_p + _at length:length];
    _at += length;
    return;
  }
  static const char *const left[] = {"stylesheet", "info", "header", "headerl", "headerr", "headerf", "footer", "footerl", "footerr", "footerf",
                                     "footnote", "annotation", "object", "listtext", "pntext", "xe", "tc", "nonshppict", "themedata", "datastore"};
  if (IS("pict")) {
    if (_s.to != Text) { _s.to = Skip; return; }
    [self flush];
    _s.to = Picture, _picture = [NSMutableData data], _digit = -1, _kind = 0, _wide = _high = 0, _scaleX = _scaleY = 1;
    return;
  }
  if (IS("NeXTGraphic") && _s.to == Text) {  // an RTFD's: the name of a file follows
    [self flush];
    [_name setString:@""];
    _s.to = File, _wide = _high = 0;
    return;
  }
  for (size_t i = 0; i < sizeof left / sizeof *left; i++)
    if (IS(left[i])) { _s.to = Skip; return; }
  if (starred && _s.to != Skip && !IS("shppict")) { _s.to = Skip; return; }  // \*: whoever does not know it leaves it out
  if (_s.to == Skip) return;
  if (_s.to == Picture || _s.to == File) {
    double points = within(v, 0, 1 << 20) / 20.0;
    if (IS("pngblip")) _kind = 1;
    else if (IS("jpegblip")) _kind = 2;
    else if (IS("picwgoal") || IS("width")) _wide = points;
    else if (IS("pichgoal") || IS("height")) _high = points;
    else if (IS("picscalex")) _scaleX = within(v, 1, 1000) / 100.0;
    else if (IS("picscaley")) _scaleY = within(v, 1, 1000) / 100.0;
    if (!IS("u") && !IS("uc")) return;
  }
  if (IS("ansicpg")) { _encoding = page(v); return; }
  if (IS("mac")) { _encoding = NSMacOSRomanStringEncoding; return; }
  if (IS("deff")) { _s.font = _standard = within(v, 0, 1 << 20); return; }
  if (IS("uc")) { _s.unicodeSkip = within(v, 0, 32); return; }
  if (IS("u")) {
    [self character:(unichar)(v & 0xFFFF)];
    _skip = _s.unicodeSkip;
    return;
  }
  if (_s.to == Colors) {
    int k = IS("red") ? 0 : IS("green") ? 1 : IS("blue") ? 2 : -1;
    if (k >= 0) _rgb[k] = within(v, 0, 255), _colored = true;
    return;
  }
  if (_s.to == Fonts) {
    if (IS("f")) _s.font = within(v, 0, 1 << 20);
    else if (IS("fcharset") && page_of_set(v) && _encodings.count < 4096) _encodings[@(_s.font)] = @(page(page_of_set(v)));
    return;
  }
  // Characters.
  static const struct { const char *word; unichar c; } characters[] = {
      {"par", '\n'},      {"sect", '\n'},     {"line", 0x2028},      {"tab", '\t'},         {"page", '\f'},   {"emdash", 0x2014}, {"endash", 0x2013},
      {"bullet", 0x2022}, {"lquote", 0x2018}, {"rquote", 0x2019},    {"ldblquote", 0x201C}, {"rdblquote", 0x201D}, {"emspace", 0x2003},
      {"enspace", 0x2002}, {"zwj", 0x200D},   {"zwnj", 0x200C},      {"ltrmark", 0x200E},   {"rtlmark", 0x200F}, {"cell", '\t'}, {"nestcell", '\t'}, {"nestrow", 0x2028}, {"row", '\n'}};
  for (size_t i = 0; i < sizeof characters / sizeof *characters; i++)
    if (IS(characters[i].word)) {
      if (_skip > 0) { _skip--; return; }
      if (IS("row") && _s.to == Text) {  // the last cell ends with its row
        [self flush];
        if ([_out.string hasSuffix:@"\t"]) [_out deleteCharactersInRange:NSMakeRange(_out.length - 1, 1)];
        _s.table = true;
      }
      bool inside = _s.table && _s.to == Text;  // a row is one paragraph, whose tabs part its cells
      [self character:inside && IS("par") ? 0x2028 : inside && IS("tab") ? 0x2003 : characters[i].c];
      return;
    }
  // How they look: from here on.
  if (_s.to != Text) return;
  [self flush];
  static const char *const sides[] = {"clbrdrt", "clbrdrl", "clbrdrb", "clbrdrr"};
  int side = -1;
  for (int i = 0; i < 4; i++) if (IS(sides[i])) side = i;
  if (IS("trowd")) {
    _cells = _rowLeft = _gap = 0, _side = -1, _row = nil;
    memset(_borders, 0, sizeof _borders), memset(_backs, 0, sizeof _backs);
  } else if (IS("trleft")) _rowLeft = within(v, -20000, 20000), _row = nil;
  else if (IS("trgaph")) _gap = within(v, 0, 2000), _row = nil;
  else if (IS("cellx") && _cells < MOST_TABS) _cell[_cells++] = within(v, 0, 40000), _side = -1, _row = nil;
  else if (IS("intbl")) _s.table = true;
  else if (IS("clcbpat") && _cells < MOST_TABS) _backs[_cells] = within(v, 0, MOST_COLORS), _row = nil;
  else if (side >= 0 && _cells < MOST_TABS) _side = side;
  else if (IS("cellx") || !strncmp(w, "trbrdr", 6) || !strncmp(w, "cl", 2)) _side = -1;
  else if (!strncmp(w, "brdr", 4)) {
    if (IS("brdrt") || IS("brdrb") || IS("brdrl") || IS("brdrr") || IS("brdrbtw") || IS("brdrbar")) _side = -1;  // a paragraph's
    if (_side < 0 || _cells >= MOST_TABS) return;
    // Dots, dashes and double lines are drawn as one line. UNDOCUMENTED: half a point wide where no width is given.
    if (IS("brdrnone") || IS("brdrnil") || IS("brdrtbl")) _borders[_cells][_side].width = 0;
    else if (IS("brdrw")) _borders[_cells][_side].width = within(v, 0, 255);
    else if (IS("brdrcf")) _borders[_cells][_side].color = within(v, 0, MOST_COLORS);
    else if (!IS("brdrsp") && !_borders[_cells][_side].width) _borders[_cells][_side].width = 10;
    _row = nil;
    return;
  }
  bool on = !has || v != 0;
  int twips = within(v, -20000, 20000);
  if (IS("plain")) [self plain];
  else if (IS("pard")) [self newParagraphStyle];
  else if (IS("f")) _s.font = within(v, 0, 1 << 20);
  else if (IS("fs")) _s.half = within(v, 0, 3276);
  else if (IS("b")) _s.bold = on;
  else if (IS("i")) _s.italic = on;
  else if (IS("ul") || IS("uld") || IS("uldash") || IS("ulw")) {
    _s.underline = !on ? 0 : NSUnderlineStyleSingle | (IS("uld") ? NSUnderlineStylePatternDot : IS("uldash") ? NSUnderlineStylePatternDash : IS("ulw") ? NSUnderlineStyleByWord : 0);
  } else if (IS("uldb")) _s.underline = on ? NSUnderlineStyleDouble : 0;
  else if (IS("ulth")) _s.underline = on ? NSUnderlineStyleThick : 0;
  else if (IS("ulnone")) _s.underline = 0;
  else if (IS("strike") || IS("striked")) _s.strike = on;
  else if (IS("v")) _s.hidden = on;
  else if (IS("cf")) _s.color = within(v, 0, MOST_COLORS);
  else if (IS("cb") || IS("highlight") || IS("chcbpat")) _s.back = within(v, 0, MOST_COLORS);
  else if (IS("up")) _s.raise = has ? within(v, 0, 1000) : 6;
  else if (IS("dn")) _s.raise = has ? -within(v, 0, 1000) : -6;
  else if (IS("super")) _s.raise = (_s.half ?: 24) / 3;
  else if (IS("sub")) _s.raise = -(_s.half ?: 24) / 5;
  else if (IS("nosupersub")) _s.raise = 0;
  else if (IS("expndtw")) _s.spread = twips;
  else if (IS("ql")) _s.align = NSTextAlignmentLeft;
  else if (IS("qr")) _s.align = NSTextAlignmentRight;
  else if (IS("qc")) _s.align = NSTextAlignmentCenter;
  else if (IS("qj")) _s.align = NSTextAlignmentJustified;
  else if (IS("qnatural")) _s.align = NSTextAlignmentNatural;
  else if (IS("fi")) _s.first = twips;
  else if (IS("li")) _s.left = MAX(twips, 0);
  else if (IS("ri")) _s.right = MAX(twips, 0);
  else if (IS("sb")) _s.before = MAX(twips, 0);
  else if (IS("sa")) _s.after = MAX(twips, 0);
  else if (IS("sl")) _s.line = twips, _s.exactly = v < 0;
  else if (IS("slmult")) _s.multiple = on;
  else if (IS("rtlpar")) _s.rtl = true;
  else if (IS("ltrpar")) _s.rtl = false;
  else if (IS("tx") && _s.tabs < MOST_TABS) _s.tab[_s.tabs++] = MAX(twips, 0);
#undef IS
}

- (NSAttributedString *)read:(NSData *)data {
  _p = data.bytes, _n = data.length;
  _out = [[NSMutableAttributedString alloc] init];
  _run = [NSMutableString string], _name = [NSMutableString string], _bytes = [NSMutableData data];
  _fonts = [NSMutableDictionary dictionary], _made = [NSMutableDictionary dictionary];
  _encodings = [NSMutableDictionary dictionary];
  _colors = [NSMutableArray array], _links = [NSMutableArray array];
  _encoding = NSWindowsCP1252StringEncoding;
  _s.unicodeSkip = 1, _side = -1;
  _s.align = NSTextAlignmentNatural;
  _stack = malloc(DEEPEST * sizeof *_stack);
  if (!_stack) abort();
  bool starred = false, ended = false;
  while (_at < _n && !ended) {
    uint8_t c = _p[_at++];
    if (_beyond && c != '{' && c != '}' && c != '\\') continue;
    if (_s.to == Picture && !_beyond && c != '{' && c != '}' && c != '\\') {
      _at--;
      [self digits];
      continue;
    }
    if (c == '{') [self open];
    else if (c == '}') [self close], ended = !_depth && !_beyond;
    else if (c == '\\' && _at < _n) {
      c = _p[_at];
      if (!isalpha(c)) {
        _at++;
        if (c == '\'') {
          int a = _at < _n ? hex(_p[_at]) : -1, b = _at + 1 < _n ? hex(_p[_at + 1]) : -1;
          if (a < 0 || b < 0) continue;
          _at += 2;
          if (!_beyond) [self byte:(uint8_t)(a << 4 | b)];
        } else if (_beyond) continue;
        else if (c == '*') {
          starred = true;
          continue;
        } else if (c == '\\' || c == '{' || c == '}') [self byte:c];
        else if (_skip > 0) _skip--;
        else if (c == '\n' || c == '\r') [self character:'\n'];
        else if (c == '~') [self character:0xA0];
        else if (c == '_') [self character:0x2011];
        else if (c == '-') [self character:0xAD];
        starred = false;
        continue;
      }
      char word[33];
      size_t k = 0;
      for (; _at < _n && isalpha(_p[_at]); _at++)
        if (k < 32) word[k++] = (char)_p[_at];
      word[k] = 0;
      bool minus = _at + 1 < _n && _p[_at] == '-' && isdigit(_p[_at + 1]), has = false;
      if (minus) _at++;
      long v = 0;
      for (; _at < _n && isdigit(_p[_at]); _at++, has = true)
        if (v < 100000000) v = v * 10 + (_p[_at] - '0');
      if (_at < _n && _p[_at] == ' ') _at++;
      if (!_beyond) [self word:word number:minus ? -v : v has:has starred:starred];
      starred = false;
    } else if (c != '\n' && c != '\r' && c != 0) {
      [self byte:c];
    }
  }
  [self flush];
  free(_stack);
  return _out;
}
@end

NSAttributedString *apx_rtf_read(NSData *data) {
  if (data.length < 6 || data.length > LARGEST || memcmp(data.bytes, "{\\rtf", 5)) return nil;
  return [[[ApxRtfReader alloc] init] read:data];
}
// UNDOCUMENTED: that a folder with one RTF file of another name is read too.
NSAttributedString *apx_rtfd_read(NSFileWrapper *folder) {
  if (!folder.isDirectory) return nil;
  NSDictionary<NSString *, NSFileWrapper *> *files = folder.fileWrappers;
  NSFileWrapper *text = files[@"TXT.rtf"];
  for (NSString *name in files) if (!text && [name.pathExtension.lowercaseString isEqual:@"rtf"]) text = files[name];
  NSData *data = text.isRegularFile ? text.regularFileContents : nil;
  if (data.length < 6 || data.length > LARGEST || memcmp(data.bytes, "{\\rtf", 5)) return nil;
  ApxRtfReader *reader = [[ApxRtfReader alloc] init];
  reader->_files = files;
  return [reader read:data];
}

// ---- Writing ----

static NSUInteger place(NSMutableArray *list, id thing) {
  NSUInteger i = [list indexOfObject:thing];
  if (i == NSNotFound) i = list.count, [list addObject:thing];
  return i;
}
static void put(NSMutableString *out, NSString *text, NSString *object);  // object: what an attachment is written as
static NSString *color_entry(UIColor *c) {
  CGFloat r = 0, g = 0, b = 0, a = 1;  // the form has no alpha: what shines through is mixed with white paper
  if (![c isKindOfClass:[UIColor class]] || ![c getRed:&r green:&g blue:&b alpha:&a]) return nil;
#define BYTE(v) (int)round(fmin(fmax(1 - a + a * (v), 0), 1) * 255)
  return [NSString stringWithFormat:@"\\red%d\\green%d\\blue%d;", BYTE(r), BYTE(g), BYTE(b)];
#undef BYTE
}
static bool clear(UIColor *c) { return [c isKindOfClass:[UIColor class]] && CGColorGetAlpha(c.CGColor) == 0; }
NSData *apx_attachment_picture(NSTextAttachment *a, bool *isJPEG, CGSize *size) {
  if (![a isKindOfClass:NSTextAttachment.class]) return nil;
  NSData *data = a.contents;
  const uint8_t *b = data.bytes;
  bool png = data.length > 8 && !memcmp(b, "\x89PNG", 4), jpeg = data.length > 3 && b[0] == 0xFF && b[1] == 0xD8;
  if (!png && !jpeg) data = a.image ? UIImagePNGRepresentation(a.image) : nil;
  *isJPEG = jpeg;
  *size = a.bounds.size;
  if (size->width <= 0 || size->height <= 0) *size = a.image.size;
  return data;
}
// How an attachment is written: as a picture in the text, or as a file of the folder with its name.
static NSString *attached(NSTextAttachment *a, NSFileWrapper *folder) {
  bool jpeg = false;
  CGSize size = CGSizeZero;
  NSData *data = apx_attachment_picture(a, &jpeg, &size);
#define TWIPS(v) (int)round(fmin(fmax(v, -4096), 4096) * 20)
  if (folder) {
    NSData *file = a.contents ?: data;
    if (!file) return @"";
    NSString *name = a.fileWrapper.preferredFilename.lastPathComponent;
    if (!name.length || [name hasPrefix:@"."] || [name isEqual:@"TXT.rtf"]) name = !data ? @"Attachment" : jpeg ? @"Attachment.jpg" : @"Attachment.png";
    NSString *key = [folder addRegularFileWithContents:file preferredFilename:name];
    NSMutableString *out = [NSMutableString stringWithString:@"{{\\NeXTGraphic "];
    put(out, key, nil);
    if (size.width > 0 && size.height > 0) [out appendFormat:@" \\width%d \\height%d", TWIPS(size.width), TWIPS(size.height)];
    [out appendString:@"}\\'ac}"];
    return out;
  }
  if (!data) {
    apx_gap("RTF: an attachment that is no picture is not written (RTFD has it as a file)");
    return @"";
  }
  CGSize pixels = CGSizeMake(a.image.size.width * a.image.scale, a.image.size.height * a.image.scale);
  NSMutableString *out = [NSMutableString stringWithFormat:@"{\\*\\shppict{\\pict\\%s\\picw%d\\pich%d\\picwgoal%d\\pichgoal%d\n", jpeg ? "jpegblip" : "pngblip", (int)fmin(pixels.width, 32767),
                                                           (int)fmin(pixels.height, 32767), TWIPS(size.width), TWIPS(size.height)];
#undef TWIPS
  const uint8_t *b = data.bytes;
  size_t n = data.length;
  char *digits = malloc(n * 2 + n / 64 + 2), *d = digits;
  if (!digits) return @"";
  for (size_t i = 0; i < n; i++) {
    *d++ = "0123456789abcdef"[b[i] >> 4], *d++ = "0123456789abcdef"[b[i] & 15];
    if (i % 64 == 63) *d++ = '\n';
  }
  [out appendString:[[NSString alloc] initWithBytes:digits length:(NSUInteger)(d - digits) encoding:NSASCIIStringEncoding]];
  free(digits);
  [out appendString:@"}}"];
  return out;
}
static void put(NSMutableString *out, NSString *text, NSString *object) {
  for (NSUInteger i = 0; i < text.length; i++) {
    unichar c = [text characterAtIndex:i];
    if (c == '\\' || c == '{' || c == '}') [out appendFormat:@"\\%C", c];
    else if (c == '\n' || c == 0x2029) [out appendString:@"\\par\n"];
    else if (c == 0x2028) [out appendString:@"\\line "];
    else if (c == '\t') [out appendString:@"\\tab "];
    else if (c == '\f') [out appendString:@"\\page "];
    else if (c == NSAttachmentCharacter) [out appendString:object ?: @""];
    else if (c < 128) [out appendFormat:@"%C", c];
    else [out appendFormat:@"\\u%d ", (int16_t)c];
  }
}
static void put_paragraph(NSMutableString *out, NSParagraphStyle *p) {
  [out appendString:@"\\pard"];
  if (!p) return;
  static const char *const how[] = {"\\ql", "\\qc", "\\qr", "\\qj"};  // natural is what no word says
#define TWIPS(v) (int)round(fmin(fmax(v, -1000), 1000) * 20)
  if (p.alignment >= 0 && p.alignment < 4) [out appendFormat:@"%s", how[p.alignment]];
  if (p.headIndent) [out appendFormat:@"\\li%d", TWIPS(p.headIndent)];
  if (p.firstLineHeadIndent != p.headIndent) [out appendFormat:@"\\fi%d", TWIPS(p.firstLineHeadIndent - p.headIndent)];
  if (p.tailIndent < 0) [out appendFormat:@"\\ri%d", TWIPS(-p.tailIndent)];
  if (p.paragraphSpacingBefore) [out appendFormat:@"\\sb%d", TWIPS(p.paragraphSpacingBefore)];
  if (p.paragraphSpacing) [out appendFormat:@"\\sa%d", TWIPS(p.paragraphSpacing)];
  if (p.lineHeightMultiple > 0) [out appendFormat:@"\\sl%d\\slmult1", (int)round(fmin(p.lineHeightMultiple, 80) * 240)];
  else if (p.minimumLineHeight > 0) [out appendFormat:@"\\sl%d", TWIPS(p.minimumLineHeight) * (p.maximumLineHeight == p.minimumLineHeight ? -1 : 1)];
  if (p.baseWritingDirection == NSWritingDirectionRightToLeft) [out appendString:@"\\rtlpar"];
  if (p.tabStops != NSParagraphStyle.defaultParagraphStyle.tabStops)
    for (NSTextTab *t in p.tabStops) [out appendFormat:@"\\tx%d", TWIPS(t.location)];
}

static NSData *write_rtf(NSAttributedString *text, NSFileWrapper *folder) {
  NSMutableArray<NSString *> *fonts = [NSMutableArray array], *colors = [NSMutableArray arrayWithObject:@";"];
  NSMutableString *body = [NSMutableString string];
  UIFont *usual = [UIFont fontWithName:@"Helvetica" size:12];
  __block NSParagraphStyle *before = nil;
  __block BOOL begins = YES;
  [text enumerateAttributesInRange:NSMakeRange(0, text.length) options:0 usingBlock:^(NSDictionary *a, NSRange range, BOOL *stop) {
    // A paragraph's style is that of its first character.
    NSString *s = [text.string substringWithRange:range];
    NSParagraphStyle *p = a[NSParagraphStyleAttributeName];
    if (begins || !(p == before || [p isEqual:before])) put_paragraph(body, p);
    before = p;
    begins = [s hasSuffix:@"\n"];
    UIFont *f = a[NSFontAttributeName] ?: usual;
    UIFontDescriptorSymbolicTraits t = f.fontDescriptor.symbolicTraits;
    [body appendFormat:@"\\plain\\f%d\\fs%d", (int)place(fonts, f.fontName), (int)round(fmin(f.pointSize, 1638) * 2)];
    if (t & UIFontDescriptorTraitBold) [body appendString:@"\\b"];
    if (t & UIFontDescriptorTraitItalic) [body appendString:@"\\i"];
    NSString *color = color_entry(a[NSForegroundColorAttributeName]), *back = clear(a[NSBackgroundColorAttributeName]) ? nil : color_entry(a[NSBackgroundColorAttributeName]);
    if (color) [body appendFormat:@"\\cf%d", (int)place(colors, color)];
    if (back) [body appendFormat:@"\\cb%d", (int)place(colors, back)];
    NSInteger under = [a[NSUnderlineStyleAttributeName] integerValue];
    if (under & 15) [body appendString:(under & 15) == NSUnderlineStyleDouble ? @"\\uldb" : (under & 15) == NSUnderlineStyleThick ? @"\\ulth" : @"\\ul"];
    if ([a[NSStrikethroughStyleAttributeName] integerValue]) [body appendString:@"\\strike"];
    double raise = [a[NSBaselineOffsetAttributeName] doubleValue], kern = [a[NSKernAttributeName] doubleValue];
    if (raise) [body appendFormat:@"\\%s%d", raise > 0 ? "up" : "dn", (int)round(fmin(fabs(raise), 500) * 2)];
    if (kern) [body appendFormat:@"\\expndtw%d", TWIPS(kern)];
    id link = a[NSLinkAttributeName];
    NSString *address = [link isKindOfClass:[NSURL class]] ? [link absoluteString] : [link description];
    if (address) {
      [body appendString:@"{\\field{\\*\\fldinst{HYPERLINK \""];
      put(body, [address stringByReplacingOccurrencesOfString:@"\"" withString:@"%22"], nil);
      [body appendString:@"\"}}{\\fldrslt "];
    } else {
      [body appendString:@" "];
    }
    put(body, s, a[NSAttachmentAttributeName] ? attached(a[NSAttachmentAttributeName], folder) : nil);
    if (address) [body appendString:@"}}"];
  }];
#undef TWIPS
  NSMutableString *out = [NSMutableString stringWithString:@"{\\rtf1\\ansi\\ansicpg1252\\deff0\\uc0\n{\\fonttbl"];
  if (!fonts.count) [fonts addObject:usual.fontName];
  for (NSUInteger i = 0; i < fonts.count; i++) {
    [out appendFormat:@"\\f%d\\fnil\\fcharset0 ", (int)i];
    put(out, [fonts[i] stringByReplacingOccurrencesOfString:@";" withString:@""], nil);
    [out appendString:@";"];
  }
  [out appendFormat:@"}\n{\\colortbl%@}\n%@}", [colors componentsJoinedByString:@""], body];
  return [out dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:YES];
}
NSData *apx_rtf_write(NSAttributedString *text) { return write_rtf(text, nil); }
NSFileWrapper *apx_rtfd_write(NSAttributedString *text) {
  NSFileWrapper *folder = [[NSFileWrapper alloc] initDirectoryWithFileWrappers:@{}];
  NSData *data = write_rtf(text, folder);
  [folder addRegularFileWithContents:data preferredFilename:@"TXT.rtf"];
  return folder;
}
