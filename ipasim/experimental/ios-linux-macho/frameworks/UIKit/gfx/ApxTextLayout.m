#import "NSAdaptiveImageGlyph_Private.h"
#import "ApxTextLayout.h"
@class ApxListMarker;
#import <UIKit/NSShadow.h>
#import <UIKit/NSTextAttachment.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIGraphics.h>
#import "Bidi.h"
#import "CoreGraphics/CGPrivate.h"
#import "UIFont_Private.h"
#import "UIImage_Private.h"
#include "apx.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static const CGFloat UNLIMITED = 1e7, SLOP = 0.01;  // a width that came from measuring this text must fit it

typedef struct {
  NSUInteger start, end;
  ApxFont *font;
  CGFloat size, ascent, descent, leading, xHeight, kern, raise;
  __unsafe_unretained NSDictionary *attributes;  // kept by _keep
  __unsafe_unretained NSTextAttachment *attachment;
  CGRect box;  // of the attachment, y up from the baseline
  bool delegated;  // measured by a run delegate
  bool apart;      // every character is drawn by itself, in the middle of its place
  bool stands;     // and turned back, as the page is turned
  CGAffineTransform matrix;  // of its letters, y up
  int ruby;        // 1 + the annotation's place in _rubies, 0: none
} Run;

// Text with a ruby annotation, which may be of several runs.
typedef struct {
  NSUInteger start, end;
  ApxFont *font;
  CGFloat size, ascent, descent;
  uint16_t *text[4];                     // over and under it, a column beside it, and in its line
  NSUInteger length[4];
  CGFloat width[4];
  NSUInteger last;                       // its last character, whose place has what stands beside it too:
  CGFloat beside;                        // so much of it
  int alignment;
} Ruby;

typedef struct {
  NSUInteger start, end;        // with the trailing white space and newline
  NSUInteger visible;           // end of the text without the trailing white space
  NSUInteger drawn;             // end of what is drawn: white space at a paragraph's end has a background too
  NSUInteger cutStart, cutEnd;  // characters replaced by the ellipsis; equal when there is none
  CGFloat x, width;             // of the visible part
  CGFloat full;                 // with the trailing white space that measuring counts
  CGFloat top, height, baseline, ascent, descent, leading;
  CGFloat from, to;             // the stretch it stands in: the layout's width, or a part of it
  CGFloat ellipsis;             // its width
  int ellipsisRun;
  bool wrapped;                 // the paragraph goes on after this line
  CGFloat clip;                 // > 0: drawn only this far from the layout's left edge
  bool rtl;                     // its paragraph reads from right to left
  int row;                      // 1 + its place in _rows, 0: it is in no table
  CGFloat dots;                 // left edge of the ellipsis, and whether it is among right-to-left text (_level only)
  bool dotsRtl;
} Line;

// A row of a table: its cells' lines follow each other, each cell's from the row's top.
typedef struct {
  NSUInteger start, line;  // its first character and line
  CGFloat top, bottom, scale, right;  // with the edges of its table at the table's first and last row
  CGFloat reach;                      // the lowest bottom of its lines, those of a cell that goes on below it too, and of the rows before it
  __unsafe_unretained ApxTextCells *cells;  // nil: its cells are in _boxes
} TableRow;

// A block of text, a table's cell or a whole table, with the borders in it and the margins around it. Colours are kept by _keep; edges count as CGRectEdge does.
typedef struct {
  NSUInteger start, end, line, lines;  // its characters, its first line, and how many lines
  CGFloat x0, x1, y0, y1, text;   // text: the bottom of its last line
  CGFloat borders[4], after, margin;  // after: from the text to the bottom with the margin
  CGFloat moved;                      // how far its lines were moved down, to stand in the middle or at the bottom
  bool spans;                         // over more than one row
  __unsafe_unretained UIColor *back;
  __unsafe_unretained UIColor *colors[4];
  NSTextBlockVerticalAlignment stands;
  NSInteger lastRow;
} Box;
enum { MOST_COLUMNS = 64 };

@implementation ApxTextCells
@end

@interface ApxTextLine ()
@property(nonatomic) NSRange range, visibleRange;
@property(nonatomic) CGRect rect, usedRect;
@property(nonatomic) CGFloat baseline, ascent, descent, leading, hangsBefore, hangsAfter, rowTop, rowBottom;
@property(nonatomic) BOOL truncated, rightToLeft;
@end
@implementation ApxTextLine
- (NSString *)description {
  return [NSString stringWithFormat:@"<ApxTextLine %@ baseline %g%s>", NSStringFromRange(_range), _baseline,
                                    _truncated ? " truncated" : ""];
}
@end

// A row of a layout in a shape.
enum { ROW_ROOM = 32 };
typedef struct {
  CGFloat spans[ROW_ROOM][2], height;
  NSUInteger count, next, start, line;  // the stretch to fill next; the row's first character and line
} Row;

// ---- Characters ----

FOUNDATION_EXPORT BOOL APXBreaksBetween(uint32_t earlier, uint32_t before, uint32_t after);  // CFStringTokenizer.m

static bool is_space(uint16_t c) {
  return c == ' ' || c == '\t' || (c >= 0x2000 && c <= 0x200B && c != 0x2007) || c == 0x3000 || c == 0x1680;
}
static bool is_newline(uint16_t c) {
  return c == '\n' || c == '\r' || c == 0x2028 || c == 0x2029 || c == 0x85 || c == '\f' || c == '\v';
}
static bool is_letter(uint32_t c) {
  return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= 0xC0 && c < 0x2000 && c != 0xD7 && c != 0xF7);
}
static bool in(uint32_t c, const uint16_t *set) {
  for (; *set; set++)
    if (*set == c) return true;
  return false;
}
static bool hangs(uint32_t c) {  // "periods, commas, hyphens, dashes, quotation marks, and asterisks"
  static const uint16_t set[] = {'.', ',', '-', '\'', '"', '*', 0x2010, 0x2011, 0x2013, 0x2014, 0x2018, 0x2019, 0x201A, 0x201C, 0x201D, 0x201E, 0x2039, 0x203A, 0xAB, 0xBB,
                                 0x3001, 0x3002, 0xFF0C, 0xFF0E, 0};
  return in(c, set);
}

static uint32_t char_at(const uint16_t *t, NSUInteger i, NSUInteger n) {
  if ((t[i] & 0xFC00) == 0xD800 && i + 1 < n && (t[i + 1] & 0xFC00) == 0xDC00)
    return 0x10000 + ((t[i] & 0x3FF) << 10) + (t[i + 1] & 0x3FF);
  return t[i];
}

// What stands in front of a list's item.
@interface ApxListMarker : NSObject {
 @package
  ApxTextLayout *layout;
  CGFloat x;  // from the edge where the text begins
}
@end
@implementation ApxListMarker
@end

@implementation ApxTextLayout {
  uint16_t *_text;
  double *_advance;  // of a composed character at its first unit, 0 at the others
  bool *_inside;     // not the first unit of a composed character
  // Only for text that has right-to-left characters or is to be read that way; NULL otherwise, and then none of the
  // code for it runs.
  uint16_t *_shaped;  // the text with joined Arabic letters
  uint8_t *_level;    // UAX #9's embedding level, with 0x80 when the paragraph reads right to left
  double *_left;      // left edge of every character on its line
  NSUInteger _length;
  Run *_runs;
  int _runCount;
  Ruby *_rubies;
  int _rubyCount;
  Line *_lines;
  NSUInteger _lineCount, _lineRoom;
  TableRow *_rows;
  int _rowCount;
  Box *_boxes;
  int _boxCount, _boxRoom;
  // The table being laid out: where its columns are, up to where its paragraphs go, its own box, and the cells that go on in the next rows.
  __unsafe_unretained NSTextTable *_table;
  NSUInteger _tableEnd;
  CGFloat _columns_[MOST_COLUMNS + 1], _tableRight;  // with the table's own edge
  int _columnCount, _tableBox, _open[MOST_COLUMNS], _openCount;
  NSInteger _firstRow;
  NSMutableDictionary<NSNumber *, ApxListMarker *> *_markers;  // by the first character of their lines
  NSMutableArray *_keep;
  NSArray *_public;
  CGFloat _scale, _usedWidth, _usedHeight;
  BOOL _done, _cut, _brokeWord;
}

- (instancetype)initWithAttributedString:(NSAttributedString *)string size:(CGSize)size {
  if ((self = [super init])) {
    _attributedString = [string copy];
    _size = size;
    _scale = 1;
  }
  return self;
}
- (instancetype)init { return [self initWithAttributedString:nil size:CGSizeZero]; }
- (void)free_ {
  for (int i = 0; i < _rubyCount; i++) for (int k = 0; k < 4; k++) free(_rubies[i].text[k]);
  free(_rubies), _rubies = NULL, _rubyCount = 0;
  free(_text), free(_advance), free(_inside), free(_runs), free(_lines), free(_rows), free(_boxes), free(_shaped), free(_level), free(_left);
  _text = NULL, _advance = NULL, _inside = NULL, _runs = NULL, _lines = NULL, _rows = NULL;
  _rowCount = 0;
  _boxes = NULL, _boxCount = _boxRoom = _openCount = 0, _table = nil, _tableEnd = 0;
  _markers = nil;
  _shaped = NULL, _level = NULL, _left = NULL;
  _lineCount = _lineRoom = 0;
  _keep = nil;
}
- (void)dealloc { [self free_]; }

#define SETTER(type, name, Name) \
  -(void)set##Name : (type)v { \
    _##name = v; \
    _done = NO; \
  }
SETTER(CGSize, size, Size)
SETTER(NSInteger, maximumNumberOfLines, MaximumNumberOfLines)
SETTER(NSLineBreakMode, truncation, Truncation)
SETTER(BOOL, limitsToHeight, LimitsToHeight)
SETTER(BOOL, columns, Columns)
SETTER(BOOL, paragraphLineBreakModes, ParagraphLineBreakModes)
SETTER(CGFloat, minimumScaleFactor, MinimumScaleFactor)
SETTER(BOOL, secure, Secure)
SETTER(BOOL, lineAfterLastNewline, LineAfterLastNewline)
SETTER(BOOL, plainLinks, PlainLinks)
SETTER(BOOL, listMarkers, ListMarkers)
SETTER(UIFont *, defaultFont, DefaultFont)
SETTER(CGFloat, hyphenationFactor, HyphenationFactor)
- (void)setSpacing:(ApxTextSpacing)spacing {
  _spacing = [spacing copy];
  _done = NO;
}
- (void)setSpans:(ApxTextSpans)spans {
  _spans = [spans copy];
  _done = NO;
}
- (void)setAttributedString:(NSAttributedString *)string {
  _attributedString = [string copy];
  _done = NO;
}

// ---- Runs and advances ----

static void run_font(Run *r, UIFont *font, CGFloat scale) {
  ApxFontFace *f = font._apxFace;
  r->matrix = font ? font._apxMatrix : CGAffineTransformIdentity;
  r->matrix.tx *= scale, r->matrix.ty *= scale;
  r->font = f->font;
  r->size = font.pointSize * scale;
  CGFloat high = r->size * fabs(r->matrix.d);
  r->ascent = f->ascent * high;
  r->descent = f->descent * high;
  r->leading = f->leading * high;
  r->xHeight = f->xHeight * high;
}
// How much wider than its font's letters a run's are.
static CGFloat stretch_of(CGAffineTransform m) { return hypot(m.a, m.b); }

- (UIFont *)plainFont_ {
  static UIFont *helvetica;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ helvetica = [UIFont fontWithName:@"Helvetica" size:12]; });
  return _defaultFont ?: helvetica;
}

- (void)measure_ {
  [self free_];
  _keep = [NSMutableArray array];
  _length = _attributedString.length;
  _text = malloc((_length + 1) * sizeof *_text);
  _advance = calloc(_length + 1, sizeof *_advance);
  _inside = calloc(_length + 1, sizeof *_inside);
  if (!_text || !_advance || !_inside) abort();
  [_attributedString.string getCharacters:_text range:NSMakeRange(0, _length)];
  const uint16_t *text = _text;
  bool mixed = !_secure && apx_bidi_needed(_text, _length);
  if (mixed) {
    text = _shaped = malloc(_length * sizeof *_shaped);
    if (!_shaped) abort();
    apx_arabic_shapes(_text, _length, _shaped);
  }
  int room = 0, annotated = 0;
  bool directed = false;
  _runCount = 0;
  for (NSUInteger i = 0; i < _length;) {
    NSRange range;
    NSDictionary *a = [_attributedString attributesAtIndex:i effectiveRange:&range];
    NSUInteger end = NSMaxRange(range);
    if (end <= i) break;  // a broken NSAttributedString subclass
    if (a) [_keep addObject:a];
    NSTextAttachment *attachment = a[NSAttachmentAttributeName];
    if (!attachment && a[NSAdaptiveImageGlyphAttributeName]) {
      attachment = [a[NSAdaptiveImageGlyphAttributeName] _apxAttachmentFor:a[NSFontAttributeName] ?: [self plainFont_]];
      if (attachment) [_keep addObject:attachment];
    }
    bool upright = !_secure && (_columns || [a[@"CTVerticalForms"] boolValue]);
    for (NSUInteger from = i, to; from < end; from = to) {  // attachments are runs of one character
      bool attached = attachment && _text[from] == NSAttachmentCharacter;
      to = from + 1;
      bool stands = upright && !attached && apx_upright(char_at(_text, from, _length));
      while (!attached && to < end && !(attachment && _text[to] == NSAttachmentCharacter)) {
        // Marks stay with the letter that they are on.
        bool mark = (_text[to] & 0xFC00) == 0xDC00 || (_text[to] >= 0x300 && _text[to] < 0x370) || (_text[to] & 0xFFF0) == 0xFE00 || _text[to] == 0x200D || _text[to - 1] == 0x200D;
        if (upright && !mark && apx_upright(char_at(_text, to, _length)) != stands) break;
        to++;
      }
      if (_runCount == room) {
        room = room ? room * 2 : 4;
        _runs = realloc(_runs, room * sizeof *_runs);
        if (!_runs) abort();
      }
      Run *r = &_runs[_runCount++];
      memset(r, 0, sizeof *r);
      r->start = from, r->end = to;
      r->attributes = a;
      run_font(r, a[NSFontAttributeName] ?: [self plainFont_], _scale);
      directed |= a[NSWritingDirectionAttributeName] != nil;
      annotated += a[@"CTRubyAnnotation"] != nil;
      r->kern = ([a[NSKernAttributeName] doubleValue] + [a[NSTrackingAttributeName] doubleValue]) * _scale;
      r->raise = [a[NSBaselineOffsetAttributeName] doubleValue] * _scale;
      if (attached) {
        r->attachment = attachment;
        CGRect b = attachment.bounds;
        if (CGRectIsEmpty(b)) {
          b.size = attachment.image.size;
          b.origin.y = -attachment.image.baselineOffsetFromBottom;
        }
        r->box = CGRectMake(b.origin.x, b.origin.y, b.size.width * _scale, b.size.height * _scale);
        _advance[from] = r->box.size.width + 2 * attachment.lineLayoutPadding;
        continue;
      }
      id<ApxTextRunDelegate> delegate = a[@"CTRunDelegate"];
      if (delegate) {
        r->delegated = true;
        r->ascent = delegate.ascent, r->descent = delegate.descent, r->leading = 0;
        CGFloat width = delegate.width;
        for (NSUInteger k = from; k < to; k++) _advance[k] = width;
        continue;
      }
      double expansion = [a[NSExpansionAttributeName] doubleValue];  // the logarithm of a factor
      if (expansion != 0) {
        CGFloat wide = exp(fmin(fmax(expansion, -3), 3));
        r->matrix = CGAffineTransformConcat(r->matrix, CGAffineTransformMakeScale(wide, 1));
      }
      CGFloat stretch = stretch_of(r->matrix);
      r->stands = stands;
      r->apart = stands || r->matrix.b != 0 || r->matrix.a < 0;
      apx_text_width(r->font, r->size, text + from, to - from, _advance + from);
      double bullet = 0;
      if (_secure) {
        uint16_t dot = 0x2022;
        bullet = apx_text_width(r->font, r->size, &dot, 1, NULL) * stretch;
      }
      for (NSUInteger k = from; k < to; k++) {
        uint16_t c = _text[k];
        bool low = (c & 0xFC00) == 0xDC00 && k > 0 && (_text[k - 1] & 0xFC00) == 0xD800;
        _inside[k] =
            k > 0 &&
            (low || (_advance[k] == 0 && c >= 0x300 && c != 0x200B && !is_newline(_text[k - 1]) && !is_newline(c)));
        if (_inside[k] || is_newline(c)) _advance[k] = 0;
        else if ((c == '\t' || c == 0xAD) && !_secure) _advance[k] = 0;  // known when the line is laid out
        else _advance[k] = (_secure ? bullet : fmax(_advance[k] * stretch, stands ? r->size : 0)) + r->kern;
      }
    }
    i = end;
  }
  if (annotated && !_secure) [self annotate_:annotated];
  if (mixed || (directed && !_secure)) [self directions_];
}

// Measures the annotations. Where one is wider than its text, the text's characters stand further apart.
// UNDOCUMENTED: how much further, and Core Text also lets them hang over what stands beside them.
- (void)annotate_:(int)most {
  _rubies = calloc((size_t)most, sizeof *_rubies);
  if (!_rubies) abort();
  id<ApxTextRuby> last = nil;
  for (int i = 0; i < _runCount; i++) {
    Run *r = &_runs[i];
    id<ApxTextRuby> a = r->attributes[@"CTRubyAnnotation"];
    if (a && a == last && _rubies[_rubyCount - 1].end == r->start) {
      _rubies[_rubyCount - 1].end = r->end;
      r->ruby = _rubyCount;
      continue;
    }
    last = nil;
    if (![a respondsToSelector:@selector(_apxRubyText:)]) continue;
    last = a;
    Ruby *y = &_rubies[_rubyCount++];
    r->ruby = _rubyCount;
    y->start = r->start, y->end = r->end;
    y->font = r->font;
    CGFloat factor = a._apxRubyFactor;
    y->size = r->size * (factor > 0 && factor <= 4 ? factor : 0.5);
    y->ascent = r->size > 0 ? r->ascent / r->size * y->size : 0;
    y->descent = r->size > 0 ? r->descent / r->size * y->size : 0;
    y->alignment = a._apxRubyAlignment;
    for (int from = 0; from < 4; from++) {
      NSString *text = [a _apxRubyText:from];
      int k = from == 2 && _columns ? 0 : from;  // to the right of the text is over it, on a page that lies
      if (!text.length || y->length[k]) continue;
      y->length[k] = text.length;
      y->text[k] = malloc(text.length * sizeof **y->text);
      if (!y->text[k]) abort();
      [text getCharacters:y->text[k] range:NSMakeRange(0, text.length)];
      if (k != 2) y->width[k] = apx_text_width(y->font, k == 3 ? r->size : y->size, y->text[k], y->length[k], NULL);
      for (NSUInteger at = 0, n; k == 2 && at < text.length; at += n) {  // as wide as its widest letter
        n = char_at(y->text[k], at, text.length) > 0xFFFF ? 2 : 1;
        y->width[k] = fmax(y->width[k], apx_text_width(y->font, y->size, y->text[k] + at, n, NULL));
      }
    }
  }
  for (int i = 0; i < _runCount; i++) {
    Run *r = &_runs[i];
    if (!r->ruby || r->start != _rubies[r->ruby - 1].start) continue;
    Ruby *y = &_rubies[r->ruby - 1];
    CGFloat own = 0, wide = fmax(y->width[0], y->width[1]);
    NSUInteger count = 0;
    for (NSUInteger k = y->start; k < y->end; k++) own += _advance[k], count += !_inside[k] && !is_newline(_text[k]) && _text[k] != '\t';
    if (wide > own && count) {
      for (NSUInteger k = y->start; k < y->end; k++)
        if (!_inside[k] && !is_newline(_text[k]) && _text[k] != '\t') _advance[k] += (wide - own) / count;
      for (int j = i; j < _runCount && _runs[j].ruby == r->ruby; j++) _runs[j].apart = true;
    }
    y->last = NSNotFound;
    for (NSUInteger k = y->start; k < y->end; k++) if (!_inside[k] && !is_newline(_text[k]) && _text[k] != '\t') y->last = k;
    if (y->last != NSNotFound) _advance[y->last] += y->beside = y->width[2] + y->width[3];
  }
}

// The levels of a paragraph [start, end) with NSWritingDirectionAttributeName: its embeddings and overrides are what the bidirectional algorithm's
// control characters say, which are put into a copy of the text.
- (int)levels_:(NSUInteger)start to:(NSUInteger)end base:(int)base {
  static const uint16_t controls[] = {0x202A, 0x202B, 0x202D, 0x202E};  // by NSWritingDirection | NSWritingDirectionFormatType
  enum { DEEPEST = 60, POP = 0x202C };
  int first = [self runAt_:start], last = [self runAt_:end - 1];
  bool any = false;
  for (int i = first; i <= last && !any; i++) any = _runs[i].attributes[NSWritingDirectionAttributeName] != nil;
  if (!any) return apx_bidi_levels(_text + start, end - start, base, _level + start);
  size_t room = end - start + (size_t)(last - first + 1) * 2 * DEEPEST, n = 0;
  uint16_t *text = malloc(room * sizeof *text);
  uint8_t *levels = malloc(room);
  if (!text || !levels) abort();
  int open[DEEPEST], depth = 0;
  for (int i = first; i <= last; i++) {
    NSArray<NSNumber *> *want = _runs[i].attributes[NSWritingDirectionAttributeName];
    int count = [want isKindOfClass:[NSArray class]] ? (int)MIN(want.count, (NSUInteger)DEEPEST) : 0, same = 0;
    while (same < count && same < depth && (want[(NSUInteger)same].intValue & 3) == open[same]) same++;
    for (; depth > same; depth--) text[n++] = POP;
    for (; depth < count; depth++) text[n++] = controls[open[depth] = want[(NSUInteger)depth].intValue & 3];
    NSUInteger from = MAX(_runs[i].start, start), to = MIN(_runs[i].end, end);
    memcpy(text + n, _text + from, (to - from) * sizeof *text);
    n += to - from;
  }
  int level = apx_bidi_levels(text, n, base, levels);
  size_t at = 0;
  depth = 0;
  for (int i = first; i <= last; i++) {  // the same walk again, to leave them out
    NSArray<NSNumber *> *want = _runs[i].attributes[NSWritingDirectionAttributeName];
    int count = [want isKindOfClass:[NSArray class]] ? (int)MIN(want.count, (NSUInteger)DEEPEST) : 0, same = 0;
    while (same < count && same < depth && (want[(NSUInteger)same].intValue & 3) == open[same]) same++;
    at += (size_t)(depth - same) + (size_t)(count - same);
    for (depth = same; depth < count; depth++) open[depth] = want[(NSUInteger)depth].intValue & 3;
    NSUInteger from = MAX(_runs[i].start, start), to = MIN(_runs[i].end, end);
    memcpy(_level + from, levels + at, to - from);
    at += to - from;
  }
  free(text), free(levels);
  return level;
}

// Finds the level of every character, paragraph by paragraph.
- (void)directions_ {
  _level = malloc(_length + 1);
  _left = calloc(_length + 1, sizeof *_left);
  if (!_level || !_left) abort();
  for (NSUInteger start = 0, end; start < _length; start = end + 1) {
    for (end = start; end < _length && (!is_newline(_text[end]) || _text[end] == 0x2028);) end++;
    NSWritingDirection direction = [self styleAt_:start].baseWritingDirection;
    int base = direction == NSWritingDirectionNatural ? -1 : (int)direction;
    bool rtl = end > start ? [self levels_:start to:end base:base] : apx_bidi_levels(_text + start, 0, base, _level + start);
    _level[end] = rtl;
    for (NSUInteger i = start; i <= end; i++) {
      if (i > start && _inside[i]) _level[i] = _level[i - 1];
      else _level[i] |= rtl << 7;
    }
  }
}
- (int)level_:(NSUInteger)i in:(Line *)l { return i >= l->visible ? l->rtl : _level[i] & 0x7F; }

- (int)runAt_:(NSUInteger)index {
  int lo = 0, hi = _runCount - 1;
  while (lo < hi) {
    int mid = (lo + hi + 1) / 2;
    if (_runs[mid].start <= index) lo = mid; else hi = mid - 1;
  }
  return lo;
}

// ---- Breaking ----

- (bool)canBreakBefore_:(NSUInteger)i {
  if (_inside[i]) return false;
  if (_rubyCount) {
    Run *r = &_runs[[self runAt_:i]];
    if (r->ruby && i > _rubies[r->ruby - 1].start) return false;  // the small text stands over all of it
  }
  NSUInteger before = i - 1;
  while (before > 0 && _inside[before]) before--;
  uint32_t p = char_at(_text, before, _length), c = char_at(_text, i, _length);
  return APXBreaksBetween(i > 1 ? _text[i - 2] : 0, p, c);
}

// The width of the tab at i, which begins at x: to the next stop, less what stands before the stop of what follows.
- (CGFloat)tab_:(NSUInteger)i from:(CGFloat)x to:(NSUInteger)end style:(NSParagraphStyle *)style {
  for (NSTextTab *stop in style.tabStops)
    if (stop.location > x + SLOP) {
      bool centred = stop.alignment == NSTextAlignmentCenter;
      if (!centred && stop.alignment != NSTextAlignmentRight) return stop.location - x;
      NSCharacterSet *ends = stop.options[NSTabColumnTerminatorsAttributeName];  // the point of a column of numbers
      CGFloat width = 0;
      for (NSUInteger k = i + 1; k < end && _text[k] != '\t' && ![ends characterIsMember:_text[k]]; k++)
        width += _advance[k];
      return fmax(0, stop.location - x - (centred ? width / 2 : width));
    }
  CGFloat step = style.defaultTabInterval > 0 ? style.defaultTabInterval : 28;
  return (floor(x / step + SLOP) + 1) * step - x;
}

- (Line *)newLine_ {
  if (_lineCount == _lineRoom) {
    _lineRoom = _lineRoom ? _lineRoom * 2 : 4;
    _lines = realloc(_lines, _lineRoom * sizeof *_lines);
    if (!_lines) abort();
  }
  Line *l = &_lines[_lineCount++];
  memset(l, 0, sizeof *l);
  return l;
}

// Ascent, descent and height of the characters [from, to) into the line, with its paragraph's limits.
- (CGFloat)heighten_:(Line *)l from:(NSUInteger)from to:(NSUInteger)to style:(NSParagraphStyle *)style {
  CGFloat ascent = 0, descent = 0, leading = 0;
  if (_runCount) {
    int last = to > from ? [self runAt_:to - 1] : [self runAt_:from < _length ? from : _length - 1];
    for (int i = [self runAt_:from < _length ? from : _length - 1]; i <= last; i++) {
      Run *r = &_runs[i];
      CGFloat up = r->ascent, down = r->descent;
      if (r->ruby) {
        Ruby *y = &_rubies[r->ruby - 1];
        if (y->length[0]) up += y->ascent + y->descent;
        if (y->length[1]) down += y->ascent + y->descent;
      }
      if (r->attachment) {
        up = fmax(up, CGRectGetMaxY(r->box));
        down = fmax(down, -r->box.origin.y);
      }
      CGFloat raise = style._apxLineBounds & ApxLineBoundsNoShifts ? 0 : r->raise;
      ascent = fmax(ascent, up + fmax(raise, 0));
      descent = fmax(descent, down - fmin(raise, 0));
      leading = fmax(leading, r->leading);
    }
  }
  if (!_runCount || (from >= _length && _defaultFont)) {
    Run r;
    run_font(&r, [self plainFont_], _scale);
    ascent = r.ascent, descent = r.descent, leading = r.leading;
  }
  if (style._apxLineBounds & ApxLineBoundsNoLeading) leading = 0;
  l->ascent = ascent;
  l->descent = descent;
  l->leading = leading;
  CGFloat natural = ascent + descent + leading, height = natural;
  if (style.lineHeightMultiple > 0) height *= style.lineHeightMultiple;
  if (style.maximumLineHeight > 0) height = fmin(height, style.maximumLineHeight);
  height = fmax(height, style.minimumLineHeight);
  l->height = height;
  return height - descent - leading;  // extra or missing height is above the text
}

- (NSParagraphStyle *)styleAt_:(NSUInteger)i {
  NSParagraphStyle *s =
      _runCount && i <= _length
          ? _runs[[self runAt_:i < _length ? i : _length - 1]].attributes[NSParagraphStyleAttributeName]
          : nil;
  return s ?: [NSParagraphStyle defaultParagraphStyle];
}

// The next row at or below y that has a place for text of its height. false: the shape has no more.
- (bool)findRow_:(Row *)row from:(CGFloat *)y {
  CGFloat bottom = _size.height > 0 && _size.height < UNLIMITED ? _size.height + SLOP : *y + 1e5;
  for (row->next = 0; *y + row->height <= bottom; *y += 1)
    if ((row->count = _spans(*y, row->height, row->spans, ROW_ROOM))) return true;
  return false;
}
// Whether the text at i, up to where a line may end, would fit in a line of the whole width.
- (bool)wordFits_:(NSUInteger)i end:(NSUInteger)end style:(NSParagraphStyle *)style first:(bool)first {
  CGFloat right = style.tailIndent > 0 ? fmin(style.tailIndent, _size.width) : _size.width + style.tailIndent;
  CGFloat room = right - (first ? style.firstLineHeadIndent : style.headIndent), x = _advance[i];
  while (++i < end && ![self canBreakBefore_:i]) x += _advance[i];
  return x <= room;
}
// The row's lines stand on one baseline, and are as high as the highest. Its height.
- (CGFloat)closeRow_:(Row *)row {
  CGFloat drop = 0, height = 0;
  for (NSUInteger i = row->line; i < _lineCount; i++) {
    drop = fmax(drop, _lines[i].baseline - _lines[i].top);
    height = fmax(height, _lines[i].height);
  }
  for (NSUInteger i = row->line; i < _lineCount; i++) {
    _lines[i].baseline = _lines[i].top + drop;
    _lines[i].height = height;
  }
  row->count = row->next = 0;
  return height;
}

// The width of the hyphen that a soft one at i shows as at the end of a line.
- (CGFloat)hyphen_:(NSUInteger)i {
  static const uint16_t hyphen = '-';
  Run *r = &_runs[[self runAt_:i]];
  return apx_text_width(r->font, r->size, &hyphen, 1, NULL) * stretch_of(r->matrix);
}
- (CGFloat)spacing_:(ApxTextSpace)which after:(Line *)l own:(CGFloat)own {
  if (l->end <= l->start) return own;
  CGFloat left = _spans ? l->from : 0, right = isinf(l->to) ? l->x + l->width : l->to;
  return _spacing(which, l->end - 1, CGRectMake(left, l->top, right - left, l->height), own);
}
// The paragraphs [at, cellEnd) of a cell between two edges from y on; the bottom of the last one. indent: what the table's left edge counts in their
// indents, which count from the text's edge here; it is in them for who lays such a row out with tabs.
- (CGFloat)cell_:(NSUInteger)at to:(NSUInteger)cellEnd next:(NSUInteger)cellNext from:(CGFloat)from to:(CGFloat)to y:(CGFloat)below indent:(CGFloat)table {
  for (bool more = true; more;) {  // paragraphs in the cell
    NSUInteger stop = at;
    while (stop < cellEnd && !is_newline(_text[stop])) stop++;
    NSUInteger after = stop < cellEnd ? stop + 1 : cellNext;
    if (stop + 1 < cellEnd && _text[stop] == '\r' && _text[stop + 1] == '\n') after = stop + 2;
    more = stop < cellEnd;
    NSParagraphStyle *style = [self styleAt_:at];
    CGFloat own = fmax(0, style.headIndent - table), ownFirst = fmax(0, style.firstLineHeadIndent - table);
    below += style.paragraphSpacingBefore;
    NSUInteger begins = at;
    do {
      CGFloat x = 0, indent = at == begins ? ownFirst : own, room = fmax(1, to + fmin(style.tailIndent, 0) - from - indent);
      NSUInteger i = at, breakAt = at, cut = stop;
      for (; i < stop; i++) {
        if (_text[i] == 0xAD) _advance[i] = 0;
        if (_text[i] == '\t') _advance[i] = [self tab_:i from:indent + x to:stop style:style];
        if (i > at && [self canBreakBefore_:i] && (_text[i - 1] != 0xAD || x + [self hyphen_:i - 1] <= room + SLOP)) breakAt = i;
        x += _advance[i];
        if (x <= room + SLOP || is_space(_text[i]) || _inside[i]) continue;
        cut = breakAt > at ? breakAt : i;
        while (cut > at && _inside[cut]) cut--;
        if (cut == at) for (cut = at + 1; cut < stop && _inside[cut];) cut++;
        if (_text[cut - 1] == 0xAD) _advance[cut - 1] = [self hyphen_:cut - 1];
        break;
      }
      Line *l = [self newLine_];
      CGFloat drop = [self heighten_:l from:at to:cut < stop ? cut : after style:style];
      l->start = at, l->end = cut < stop ? cut : after, l->wrapped = cut < stop;
      l->top = below, l->baseline = below + drop;
      l->x = from + indent, l->from = from, l->to = to;
      l->rtl = _level && at < _length ? _level[at] >> 7 : style.baseWritingDirection == NSWritingDirectionRightToLeft;
      l->row = _rowCount;
      [self finish_:l room:room style:style paragraphEnd:stop];
      below += l->height + (cut < stop || more ? style.lineSpacing : 0);
      at = cut;
    } while (at < stop);
    below += style.paragraphSpacing;
    at = after;
  }
  return below;
}
// The table's row [start, end) from y on; next: after its newline. Its height, or -1: it has more tabs than cells.
- (CGFloat)row_:(ApxTextCells *)cells from:(NSUInteger)start to:(NSUInteger)end next:(NSUInteger)next y:(CGFloat)y width:(CGFloat)width {
  int tabs = 0;
  for (NSUInteger i = start; i < end; i++) tabs += _text[i] == '\t';
  if (tabs >= cells->count) return -1;
  [self roomForRow_];
  CGFloat edge = cells->right[cells->count - 1], bottom = y, left = cells->left;
  // UNDOCUMENTED: a table that is wider than its place is made narrower, all cells alike.
  CGFloat scale = edge > width && width > left ? (width - left) / (edge - left) : 1;
  NSUInteger first = _lineCount, at = start;
  _rowCount++;
  for (int c = 0; c <= tabs; c++) {
    NSUInteger cellEnd = at;
    while (cellEnd < end && _text[cellEnd] != '\t') cellEnd++;
    NSUInteger cellNext = cellEnd < end ? cellEnd + 1 : next;
    if (cellEnd < end) _advance[cellEnd] = 0;
    CGFloat from = cells->left + ((c ? cells->right[c - 1] : cells->left) - cells->left) * scale + cells->gap;
    CGFloat to = fmax(from + 1, cells->left + (cells->right[c] - cells->left) * scale - cells->gap), below;
    below = [self cell_:at to:cellEnd next:cellNext from:from to:to y:y indent:fmax(0, cells->left)];
    at = cellNext;
    bottom = fmax(bottom, below);
  }
  _rows[_rowCount - 1] = (TableRow){start, first, y, bottom, scale, fmin(edge, width), 0, cells};
  return bottom - y;
}
- (void)roomForRow_ {
  TableRow *rows = _rowCount & (_rowCount - 1) ? _rows : realloc(_rows, (size_t)MAX(2 * _rowCount, 1) * sizeof *rows);
  if (!rows) abort();
  _rows = rows;
}

// ---- Blocks and tables of paragraph styles ----

- (NSUInteger)afterParagraph_:(NSUInteger)i {
  while (i < _length && (!is_newline(_text[i]) || _text[i] == 0x2028)) i++;
  if (i + 1 < _length && _text[i] == '\r' && _text[i + 1] == '\n') i++;
  return i < _length ? i + 1 : i;
}
- (NSTextTableBlock *)cellAt_:(NSUInteger)i {
  NSTextBlock *b = i < _length ? [self styleAt_:i].textBlocks.firstObject : nil;
  return [b isKindOfClass:NSTextTableBlock.class] ? (NSTextTableBlock *)b : nil;
}
static CGFloat of_total(CGFloat v, NSTextBlockValueType type, CGFloat total) { return type == NSTextBlockValueTypePercentage ? v * total / 100 : v; }
static CGFloat layer_of(NSTextBlock *b, NSTextBlockLayer layer, CGRectEdge edge, CGFloat total) {
  CGFloat v = of_total([b widthForLayer:layer rectEdge:edge], [b widthValueTypeForLayer:layer rectEdge:edge], total);
  return layer == NSTextBlockLayerMargin ? v : fmax(v, 0);
}
static CGFloat edge_of(NSTextBlock *b, CGRectEdge edge, CGFloat total) {
  return layer_of(b, NSTextBlockLayerPadding, edge, total) + layer_of(b, NSTextBlockLayerBorder, edge, total) + layer_of(b, NSTextBlockLayerMargin, edge, total);
}
// What the block wants to be wide with its edges, 0: it does not say.
static CGFloat width_of(NSTextBlock *b, CGFloat total) {
  CGFloat edges = edge_of(b, CGRectMinXEdge, total) + edge_of(b, CGRectMaxXEdge, total), all = 0;
  CGFloat own = [b valueForDimension:NSTextBlockDimensionWidth], least = [b valueForDimension:NSTextBlockDimensionMinimumWidth], most = [b valueForDimension:NSTextBlockDimensionMaximumWidth];
  if (own > 0) all = [b valueTypeForDimension:NSTextBlockDimensionWidth] == NSTextBlockValueTypePercentage ? own * total / 100 : own + edges;
  if (least > 0) all = fmax(all, of_total(least, [b valueTypeForDimension:NSTextBlockDimensionMinimumWidth], total) + edges);
  if (most > 0 && all > 0) all = fmin(all, of_total(most, [b valueTypeForDimension:NSTextBlockDimensionMaximumWidth], total) + edges);
  return all;
}
- (Box *)newBox_:(NSTextBlock *)b total:(CGFloat)total {
  if (_boxCount == _boxRoom) {
    _boxRoom = MAX(16, 2 * _boxRoom);
    _boxes = realloc(_boxes, (size_t)_boxRoom * sizeof *_boxes);
    if (!_boxes) abort();
  }
  Box *box = &_boxes[_boxCount++];
  *box = (Box){0};
  if ((box->back = b.backgroundColor)) [_keep addObject:box->back];
  for (int e = 0; e < 4; e++) {
    box->borders[e] = layer_of(b, NSTextBlockLayerBorder, (CGRectEdge)e, total);
    if ((box->colors[e] = [b borderColorForRectEdge:(CGRectEdge)e])) [_keep addObject:box->colors[e]];
  }
  box->stands = b.verticalAlignment;
  return box;
}
// The columns of the table whose first paragraph is at start, and its own box from y on; where its rows begin, or -1: it has more columns than there is room for.
- (CGFloat)table_:(NSTextTable *)table from:(NSUInteger)start y:(CGFloat)y width:(CGFloat)width {
  CGFloat widths[MOST_COLUMNS] = {0};
  NSInteger count = MAX(1, table.numberOfColumns);
  _table = table, _openCount = 0, _firstRow = [self cellAt_:start].startingRow;
  // UNDOCUMENTED: a column of 100 points where the text's width has no limit and the table does not say its own.
  CGFloat place = isinf(width) ? 100 * (CGFloat)MIN(count, MOST_COLUMNS) : width, whole = fmin(width_of(table, place), isinf(width) ? UNLIMITED : place);
  CGFloat left = edge_of(table, CGRectMinXEdge, place), total = fmax(1, (whole > 0 ? whole : place) - left - edge_of(table, CGRectMaxXEdge, place));
  NSTextTableBlock *before = nil;
  NSUInteger i = start;
  for (NSTextTableBlock *b; (b = [self cellAt_:i]) && b.table == table; i = [self afterParagraph_:i]) {
    if (b == before) continue;
    before = b;
    NSInteger c = b.startingColumn, span = MAX(1, b.columnSpan);
    if (c < 0 || c >= MOST_COLUMNS || span > MOST_COLUMNS - c) count = MOST_COLUMNS + 1;
    else count = MAX(count, c + span);
    if (count <= MOST_COLUMNS && span == 1) widths[c] = fmax(widths[c], width_of(b, total));
  }
  _tableEnd = i, _columnCount = count > MOST_COLUMNS ? 0 : (int)count;
  if (!_columnCount) return -1;
  // UNDOCUMENTED: columns that do not say their width share what is left alike, and columns that are too wide together are made narrower alike,
  // but not where the algorithm is the fixed one. Both algorithms are the same otherwise; the text of a cell does not make its column wider.
  CGFloat sum = 0;
  int open = 0;
  for (int c = 0; c < count; c++) sum += widths[c], open += widths[c] <= 0;
  CGFloat share = open ? fmax((total - sum) / open, 20) : 0, all = sum + open * share;
  CGFloat scale = all > total && table.layoutAlgorithm != NSTextTableLayoutAlgorithmFixed ? total / all : 1;
  _columns_[0] = left;
  for (int c = 0; c < count; c++) _columns_[c + 1] = _columns_[c] + (widths[c] > 0 ? widths[c] : share) * scale;
  _tableBox = _boxCount;
  Box *box = [self newBox_:table total:place];
  box->start = start, box->end = i;
  _tableRight = _columns_[count] + edge_of(table, CGRectMaxXEdge, place);
  box->x0 = layer_of(table, NSTextBlockLayerMargin, CGRectMinXEdge, place), box->y0 = box->y1 = y + layer_of(table, NSTextBlockLayerMargin, CGRectMinYEdge, place);
  box->x1 = _tableRight - layer_of(table, NSTextBlockLayerMargin, CGRectMaxXEdge, place);
  box->margin = layer_of(table, NSTextBlockLayerMargin, CGRectMaxYEdge, place), box->after = edge_of(table, CGRectMaxYEdge, place);
  return y + edge_of(table, CGRectMinYEdge, place);
}
// The box ends at `bottom`, and its lines stand in it as they should. line: the baseline of its row, for those that begin in it.
- (void)stand_:(Box *)box bottom:(CGFloat)bottom line:(CGFloat)line {
  box->y1 = bottom - box->margin;
  CGFloat spare = fmax(0, bottom - box->after - box->text), by = 0;
  if (!box->lines) return;
  if (box->stands == NSTextBlockVerticalAlignmentMiddle) by = spare / 2;
  if (box->stands == NSTextBlockVerticalAlignmentBottom) by = spare;
  if (box->stands == NSTextBlockVerticalAlignmentBaseline) by = line > 0 ? fmax(0, fmin(line - (_lines[box->line].baseline - box->moved), spare)) : fmin(box->moved, spare);
  for (NSUInteger i = box->line; i < box->line + box->lines; i++) _lines[i].top += by - box->moved, _lines[i].baseline += by - box->moved;
  box->moved = by;
}
// The paragraphs of one block, or those of a table's row, from y on; *next: after them. The bottom, or -INFINITY: they are laid out as other text is.
- (CGFloat)blocks_:(NSUInteger)start next:(NSUInteger *)next y:(CGFloat)y width:(CGFloat)width {
  NSTextBlock *block = [self styleAt_:start].textBlocks.firstObject;
  NSTextTableBlock *cell = [self cellAt_:start];
  CGFloat outer = y;
  if (!cell) {
    _table = nil, _tableEnd = 0, _openCount = 0;
    CGFloat place = isinf(width) ? 300 : width, own = fmin(width_of(block, place), isinf(width) ? UNLIMITED : place);
    _columns_[0] = 0, _columns_[1] = own > 0 ? own : place, _columnCount = 1, _tableRight = _columns_[1];
  } else if (cell.table != _table || start >= _tableEnd) {
    y = [self table_:cell.table from:start y:y width:width];
  }
  if (!_columnCount) return -INFINITY;
  CGFloat total = _columns_[_columnCount] - _columns_[0], bottom = y, line = 0;
  NSTextTable *table = cell.table;
  NSInteger rowNumber = cell.startingRow;
  int firstBox = _boxCount;
  NSUInteger first = _lineCount, at = start;
  [self roomForRow_];
  _rowCount++;
  for (NSTextBlock *b = block; b;) {
    NSUInteger end = at, after = at;
    do end = after, after = [self afterParagraph_:after]; while (after < _length && [self styleAt_:after].textBlocks.firstObject == b);
    while (end < after && !(is_newline(_text[end]) && _text[end] != 0x2028)) end++;  // of the last paragraph, without its newline
    NSTextTableBlock *c = cell ? (NSTextTableBlock *)b : nil;
    int column = (int)c.startingColumn, last = column + (int)MAX(1, c.columnSpan);
    Box *box = [self newBox_:b total:total];
    CGFloat margins[4], insets[4];
    for (int e = 0; e < 4; e++) margins[e] = layer_of(b, NSTextBlockLayerMargin, (CGRectEdge)e, total), insets[e] = edge_of(b, (CGRectEdge)e, total);
    box->start = at, box->end = after, box->line = _lineCount, box->lastRow = rowNumber > NSIntegerMax / 2 ? rowNumber : rowNumber + MIN(MAX(1, c.rowSpan), 1 << 20) - 1;
    box->x0 = _columns_[column] + margins[CGRectMinXEdge], box->x1 = _columns_[last] - margins[CGRectMaxXEdge], box->y0 = y + margins[CGRectMinYEdge];
    box->after = insets[CGRectMaxYEdge], box->margin = margins[CGRectMaxYEdge];
    if (table.collapsesBorders) {  // cells next to each other have one border together
      if (column > 0) box->x0 -= box->borders[CGRectMinXEdge];
      if (rowNumber > _firstRow) box->y0 -= box->borders[CGRectMinYEdge];
    }
    if (table.hidesEmptyCells && end == at) box->back = nil, memset(box->borders, 0, sizeof box->borders);
    CGFloat from = _columns_[column] + insets[CGRectMinXEdge], to = fmax(from + 1, _columns_[last] - insets[CGRectMaxXEdge]), top = y + insets[CGRectMinYEdge];
    int index = _boxCount - 1;
    CGFloat text = [self cell_:at to:end next:after from:from to:to y:top indent:0];
    box = &_boxes[index];
    box->text = text, box->lines = _lineCount - box->line;
    CGFloat least = 0;
    for (int d = NSTextBlockDimensionHeight; d <= NSTextBlockDimensionMinimumHeight; d++)
      if ([b valueTypeForDimension:d] == NSTextBlockValueTypeAbsolute) least = fmax(least, [b valueForDimension:d]);
    if (box->lines && box->stands == NSTextBlockVerticalAlignmentBaseline) line = fmax(line, _lines[box->line].baseline);
    if (box->lastRow == rowNumber || _openCount == MOST_COLUMNS) box->lastRow = rowNumber, bottom = fmax(bottom, fmax(text, top + least) + box->after);
    else _open[_openCount++] = index, box->spans = true;
    at = after;
    c = cell ? [self cellAt_:at] : nil;
    b = c && c.table == table && c.startingRow == rowNumber && at < _tableEnd ? c : nil;
  }
  // Cells of rows before this one that end here make it higher if their text needs it.
  bool ends = !cell || at >= _tableEnd;
  NSInteger following = ends ? 0 : [self cellAt_:at].startingRow;
  int kept = 0, closing = 0, closed[MOST_COLUMNS];
  for (int i = 0; i < _openCount; i++) {
    Box *box = &_boxes[_open[i]];
    if (!ends && following <= box->lastRow && following > rowNumber) _open[kept++] = _open[i];
    else closed[closing++] = _open[i], bottom = fmax(bottom, box->text + box->after);
  }
  _openCount = kept;
  for (int i = firstBox; i < _boxCount + closing; i++) {
    Box *box = &_boxes[i < _boxCount ? i : closed[i - _boxCount]];
    if (i < _boxCount && box->lastRow != rowNumber) box->y1 = bottom - box->margin;  // until its last row is known
    else [self stand_:box bottom:bottom line:box->line >= first ? line : 0];
  }
  if (cell) {
    Box *whole = &_boxes[_tableBox];
    whole->y1 = bottom + whole->after - whole->margin;
    if (ends) bottom += whole->after, _table = nil;
  }
  _rows[_rowCount - 1] = (TableRow){start, first, outer, bottom, 1, _tableRight, 0, nil};
  *next = at;
  return bottom;
}

// ---- Markers of lists ----

// The marker of the item that the paragraph at start is, and the style that has room for it. numbers: those that the lists of the paragraph before have reached.
- (NSParagraphStyle *)markerAt_:(NSUInteger)start style:(NSParagraphStyle *)style numbers:(NSMapTable *)numbers {
  NSArray<NSTextList *> *lists = style.textLists;
  for (NSTextList *l in numbers.keyEnumerator.allObjects) if ([lists indexOfObjectIdenticalTo:l] == NSNotFound) [numbers removeObjectForKey:l];
  NSTextList *list = lists.lastObject;
  if (!list) return style;
  NSNumber *before = [numbers objectForKey:list];
  NSInteger number = before ? before.integerValue + 1 : [_attributedString itemNumberInTextList:list atIndex:start];
  [numbers setObject:@(number) forKey:list];
  NSString *text = [list markerForItemNumber:number];
  for (NSUInteger i = lists.count - 1; i > 0 && list.listOptions & NSTextListPrependEnclosingMarker && i + 16 > lists.count; i--) {
    list = lists[i - 1];
    text = [[list markerForItemNumber:[([numbers objectForKey:list] ?: @(list.startingItemNumber)) integerValue]] stringByAppendingString:text];
  }
  // Text that brings its markers along, as a list in HTML does, has a tab, the marker and a tab in front of it.
  if (_text[start] == '\t' && [_attributedString.string rangeOfString:text options:NSAnchoredSearch range:NSMakeRange(start + 1, _length - start - 1)].length) return style;
  NSMutableParagraphStyle *p = [style mutableCopy];
  CGFloat place;
  if (style.headIndent == 0) {  // UNDOCUMENTED: as the elements of TextKit 2 do it, 36 points for each level
    CGFloat in = 36 * (CGFloat)MIN(lists.count, 64);
    p.headIndent = in, place = in - 25;
    p.tabStops = @[ [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:in options:@{}] ];
  } else {
    place = style.firstLineHeadIndent + [self tab_:start from:style.firstLineHeadIndent to:start style:style];
  }
  NSMutableDictionary *a = [[_attributedString attributesAtIndex:start effectiveRange:NULL] mutableCopy];
  [a removeObjectsForKeys:@[ NSAttachmentAttributeName, NSLinkAttributeName, NSParagraphStyleAttributeName, NSUnderlineStyleAttributeName, NSStrikethroughStyleAttributeName, NSBackgroundColorAttributeName ]];
  ApxListMarker *m = [ApxListMarker new];
  m->layout = [[ApxTextLayout alloc] initWithAttributedString:[[NSAttributedString alloc] initWithString:text attributes:a] size:CGSizeZero];
  m->layout.defaultFont = _defaultFont;
  m->x = place;
  if (!_markers) _markers = [NSMutableDictionary dictionary];
  _markers[@(start)] = m;
  CGFloat after = place + m->layout.usedSize.width;
  p.firstLineHeadIndent = after + [self tab_:start from:after to:start style:p];
  return p;
}
- (void)drawMarkers_:(NSRange)range atPoint:(CGPoint)origin color:(UIColor *)color from:(CGFloat)above to:(CGFloat)below {
  for (NSUInteger i = 0; i < _lineCount && _lines[i].top <= below; i++) {
    Line *l = &_lines[i];
    if (l->top + l->height < above || !NSLocationInRange(l->start, range)) continue;
    ApxListMarker *m = l->end > l->start || !i || l->start >= _length ? _markers[@(l->start)] : nil;
    if (!m) continue;
    CGFloat edge = isinf(l->to) ? _usedWidth : l->to, x = l->rtl ? edge - m->x - m->layout.usedSize.width : l->from + m->x;
    [m->layout drawRange:NSMakeRange(0, NSUIntegerMax / 2) atPoint:CGPointMake(origin.x + x, origin.y + l->baseline - m->layout.firstBaseline) color:color];
  }
}
- (void)layoutAtScale_:(CGFloat)scale {
  apx_count(APX_COUNT_texts);
  _scale = scale;
  _cut = _brokeWord = NO;
  [self measure_];
  CGFloat width = _size.width > 0 && _size.width < UNLIMITED ? _size.width : INFINITY;
  CGFloat bottom = _limitsToHeight && _size.height > 0 && _size.height < UNLIMITED ? _size.height + SLOP : INFINITY;
  NSUInteger max = _maximumNumberOfLines > 0 ? _maximumNumberOfLines : NSUIntegerMax;
  CGFloat y = 0;
  bool full = false;
  _usedWidth = 0;
  Row row = {0};
  NSUInteger refused = 0;  // the end of a table's row that is laid out as other text is
  NSParagraphStyle *item = nil;  // of the lines of a list's item after a line break in it
  NSMapTable *numbers = _listMarkers && !_secure && !_spans ? [NSMapTable strongToStrongObjectsMapTable] : nil;
  for (NSUInteger start = 0; !full;) {  // paragraphs
    if (start >= _length && start > 0 && !(_lineAfterLastNewline && is_newline(_text[_length - 1]))) break;
    NSUInteger end = start;
    while (end < _length && !is_newline(_text[end])) end++;
    NSUInteger next = end < _length ? end + 1 : end;
    if (end + 1 < _length && _text[end] == '\r' && _text[end + 1] == '\n') next = end + 2;
    bool sameParagraph = end < _length && _text[end] == 0x2028;
    NSParagraphStyle *style = [self styleAt_:start];
    ApxTextCells *cells = start >= _length || start < refused || _spans || _secure || max != NSUIntegerMax ? nil : style._apxCells;
    if (cells) {
      NSUInteger rowEnd = start;
      while (rowEnd < _length && (!is_newline(_text[rowEnd]) || _text[rowEnd] == 0x2028)) rowEnd++;
      NSUInteger after = rowEnd < _length ? rowEnd + 1 : rowEnd, lines = _lineCount;
      CGFloat height = [self row_:cells from:start to:rowEnd next:after y:y width:width];
      if (height >= 0) {
        if (lines && y + height > bottom) {  // all of it goes on with the next page
          _lineCount = lines, _rowCount--;
          break;
        }
        y += height;
        if (after <= start || (after >= _length && after == rowEnd)) break;
        start = after;
        continue;
      }
      refused = rowEnd;
    }
    if (start < _length && start >= refused && !_spans && !_secure && max == NSUIntegerMax && style.textBlocks.count) {
      NSUInteger after = start, lines = _lineCount;
      int rows = _rowCount, boxes = _boxCount;
      CGFloat tableEnd = _tableBox < boxes ? _boxes[_tableBox].y1 : 0;
      CGFloat bottomNow = [self blocks_:start next:&after y:y width:width];
      if (!isinf(bottomNow) && after > start) {
        if (lines && bottomNow > bottom) {
          _lineCount = lines, _rowCount = rows, _boxCount = boxes;
          if (_tableBox < boxes) _boxes[_tableBox].y1 = tableEnd;
          for (int i = 0; i < boxes && rows; i++)  // those that would have gone on in it end with the row before it
            if (_boxes[i].spans && _boxes[i].y1 + _boxes[i].margin > _rows[rows - 1].bottom + SLOP) [self stand_:&_boxes[i] bottom:_rows[rows - 1].bottom line:0];
          break;
        }
        y = bottomNow;
        if (after >= _length && !is_newline(_text[after - 1])) break;
        start = after;
        continue;
      }
      refused = _tableEnd > start ? _tableEnd : after;
    }
    if (numbers && start < _length) {
      uint16_t before = start ? _text[start - 1] : '\n';
      if (before == '\n' || before == '\r' || before == 0x2029) {
        NSParagraphStyle *own = style;
        style = [self markerAt_:start style:style numbers:numbers];
        NSMutableParagraphStyle *rest = style == own ? nil : [style mutableCopy];
        rest.firstLineHeadIndent = rest.headIndent;
        item = rest;
      } else if (item) {
        style = item;
      }
    }
    CGFloat hyphenated = style.hyphenationFactor > 0 ? style.hyphenationFactor : style.usesDefaultHyphenation ? 1 : _hyphenationFactor;
    bool rtlStyle = style.baseWritingDirection == NSWritingDirectionRightToLeft;
    if (rtlStyle && !_level && _length && !_secure) [self directions_];
    bool rtl = _level && start < _length ? _level[start] >> 7 : rtlStyle;
    bool oneLine = _paragraphLineBreakModes && style.lineBreakMode >= NSLineBreakByClipping;
    bool hanging = style._apxLineBounds & ApxLineBoundsHang && !rtl && !_secure;
    bool byCharacter = style.lineBreakMode == NSLineBreakByCharWrapping || _truncation == NSLineBreakByCharWrapping;
    if (start > 0 && !_spacing) y += style.paragraphSpacingBefore;
    else if (start > 0) y += _spacing(ApxTextSpaceBeforeParagraph, start, CGRectMake(0, y, isinf(width) ? 0 : width, 0), style.paragraphSpacingBefore);
    NSUInteger at = start;
    do {
      CGFloat from = 0, to = width;
      if (_spans) {
        if (row.next == row.count) {
          Line first = {0};
          [self heighten_:&first from:at to:at < end ? at + 1 : next style:style];
          row.height = first.height;
          row.start = at, row.line = _lineCount;
          if (![self findRow_:&row from:&y]) {
            full = true;
            break;
          }
        }
        from = row.spans[row.next][0], to = row.spans[row.next][1];
      }
      CGFloat left = from + (at == start ? style.firstLineHeadIndent : style.headIndent);
      CGFloat right = style.tailIndent > 0 ? fmin(from + style.tailIndent, to) : to + style.tailIndent;
      CGFloat room = right - left, x = 0, lastX = 0;
      NSUInteger i = at, breakAt = at, stop = end;
      bool overflow = false;
      for (; i < end; i++) {
        if (_text[i] == '\t' && !_secure) _advance[i] = [self tab_:i from:left + x to:end style:style];
        if (_text[i] == 0xAD && !_secure) _advance[i] = 0;
        // After a soft hyphen only if there is room for the hyphen that then shows.
        if (i > at && [self canBreakBefore_:i] && (_text[i - 1] != 0xAD || x + [self hyphen_:i - 1] <= room + SLOP)) breakAt = i, lastX = x;
        x += _advance[i];
        if (x <= room + SLOP || is_space(_text[i]) || _inside[i]) continue;
        if (hanging && x - _advance[i] <= room + SLOP && hangs(_text[i])) continue;  // over the edge; not another one after it
        overflow = true;
        if (oneLine) {  // the rest matters for a cut at the head or in the middle, and its tabs do not
          i = end;
          break;
        }
        if (_spans && !byCharacter && breakAt == at && [self wordFits_:at end:end style:style first:at == start]) {
          stop = at;  // too narrow a place: the word goes into the next one
        } else if (byCharacter || breakAt == at) {
          if (!byCharacter) _brokeWord = YES;
          stop = i;
          while (stop > at && _inside[stop]) stop--;
          if (stop == at)  // at least one character on every line
            for (stop = at + 1; stop < end && _inside[stop];) stop++;
        } else {
          stop = breakAt;
          if (_text[stop - 1] == 0xAD && !_secure) _advance[stop - 1] = [self hyphen_:stop - 1];
        }
        break;
      }
      if (_spans && stop == at && at < end) {
        if (++row.next == row.count) y += row.line < _lineCount ? [self closeRow_:&row] + style.lineSpacing : 1;
        continue;
      }
      Line probe = {0};
      CGFloat drop = [self heighten_:&probe from:at to:stop < end ? stop : next style:style];
      if (_spans && probe.height > row.height + SLOP) {  // higher than its places were looked for: again from the left
        row.height = probe.height;
        _lineCount = row.line, at = row.start;
        if (![self findRow_:&row from:&y]) {
          full = true;
          break;
        }
        if (at < end) continue;
      }
      if (_lineCount && y + probe.height > bottom) {  // no room: the line before was the last
        full = true;
        break;
      }
      Line *l = [self newLine_];
      *l = probe;
      l->start = at;
      l->end = stop < end ? stop : next;
      l->wrapped = stop < end;
      l->top = y;
      l->baseline = y + drop;
      l->x = left;
      l->from = from, l->to = to;
      l->rtl = rtl;
      bool rowDone = !_spans || ++row.next == row.count || !l->wrapped;
      if (!_spans) y += l->height;
      [self finish_:l room:room style:style paragraphEnd:end];
      if (l->wrapped && l->width < room * fmin(hyphenated, 1) && is_letter(_text[stop]) && _text[stop - 1] != 0xAD)
        apx_gap("hyphenationFactor: words are broken at soft hyphens (U+00AD) only, there is no dictionary for other places");
      bool more = l->wrapped || (next < _length || (_lineAfterLastNewline && next > end));
      if (oneLine && overflow) {
        [self cut_:l room:room style:style mode:style.lineBreakMode paragraphEnd:end force:NO];
      }
      if (more && _lineCount >= max) full = true;
      at = stop;
      if (_spans && rowDone) y += [self closeRow_:&row];
      if (rowDone && (stop < end || more)) y += _spacing ? [self spacing_:ApxTextSpaceLine after:l own:style.lineSpacing] : style.lineSpacing;
    } while (at < end && !full);
    if (next <= start || (next >= _length && next == end)) break;
    if (!sameParagraph) y += _spacing && _lineCount ? [self spacing_:ApxTextSpaceAfterParagraph after:&_lines[_lineCount - 1] own:style.paragraphSpacing] : style.paragraphSpacing;
    start = next;
  }

  if (!_lineCount)
    [self heighten_:[self newLine_] from:0 to:0 style:[self styleAt_:0]];  // a shape without a place for it
  Line *last = &_lines[_lineCount - 1];
  bool leftOver = last->end < _length && !(last->end == _length - 1 && is_newline(_text[last->end]));
  if (leftOver) {
    _cut = YES;
    if (_truncation >= NSLineBreakByTruncatingHead || _truncation == NSLineBreakByClipping) {
      NSUInteger end = last->start;
      while (end < _length && !is_newline(_text[end])) end++;
      NSParagraphStyle *style = [self styleAt_:last->start];
      CGFloat right =
          style.tailIndent > 0 ? fmin(last->from + style.tailIndent, last->to) : last->to + style.tailIndent;
      bool first = last->start == 0 || is_newline(_text[last->start - 1]);
      CGFloat left = last->from + (first ? style.firstLineHeadIndent : style.headIndent);
      [self cut_:last room:right - left style:style mode:_truncation paragraphEnd:end force:YES];
    }
  }
  for (NSUInteger i = 0; i < _lineCount; i++) _usedWidth = fmax(_usedWidth, _lines[i].x + _lines[i].full);
  for (int i = 0; i < _rowCount; i++) _usedWidth = fmax(_usedWidth, _rows[i].right);
  _usedHeight = last->row ? _rows[last->row - 1].bottom : last->top + last->height;
  for (NSUInteger i = 0; i < _lineCount; i++) if (_lines[i].row) _rows[_lines[i].row - 1].reach = fmax(_rows[_lines[i].row - 1].reach, _lines[i].top + _lines[i].height);
  for (int i = 0; i < _rowCount; i++) _rows[i].reach = fmax(fmax(_rows[i].reach, _rows[i].bottom), i ? _rows[i - 1].reach : 0);
  // Alignment is relative to the widest line when the width has no limit.
  for (NSUInteger i = 0; i < _lineCount; i++) {
    [self align_:&_lines[i] width:width];
    if (_level) [self place_:&_lines[i]];
  }
}

// The visible part of a line and its width.
- (void)finish_:(Line *)l room:(CGFloat)room style:(NSParagraphStyle *)style paragraphEnd:(NSUInteger)end {
  NSUInteger textEnd = l->end < end ? l->end : end, visible = textEnd;
  while (visible > l->start && is_space(_text[visible - 1])) visible--;
  CGFloat x = 0;
  for (NSUInteger i = l->start; i < visible; i++) x += _advance[i];
  l->visible = visible;
  l->cutStart = l->cutEnd = visible;
  l->width = x;
  l->drawn = visible;
  if (!l->wrapped)
    for (NSUInteger i = visible; i < textEnd; i++) {
      x += _advance[i];
      if (x <= room + SLOP) l->drawn = i + 1;
    }
  l->full = fmin(x, fmax(room, l->width));
}

// Shortens [l->start, end) to the room with an ellipsis. force: there is more text than this, so an ellipsis even if it
// fits.
- (void)cut_:(Line *)l
            room:(CGFloat)room
           style:(NSParagraphStyle *)style
            mode:(NSLineBreakMode)mode
    paragraphEnd:(NSUInteger)end
           force:(BOOL)force {
  static const uint16_t dots = 0x2026;
  CGFloat whole = 0;
  for (NSUInteger i = l->start; i < end; i++) {
    if (_text[i] == '\t' && !_secure) _advance[i] = [self tab_:i from:l->x + whole to:end style:style];
    if (_text[i] == 0xAD && !_secure) _advance[i] = 0;  // the line may have been broken here before it was cut
    whole += _advance[i];
  }
  _cut = YES;
  l->end = end < _length ? end + 1 : end;
  l->wrapped = false;
  if (mode == NSLineBreakByClipping) {
    l->visible = l->drawn = l->cutStart = l->cutEnd = end;
    l->width = whole;
    l->full = fmin(whole, room);
    l->clip = whole > room ? l->x + room : 0;
    return;
  }
  int runIndex = _runCount ? [self runAt_:l->start] : 0;
  if (!_runCount) return;
  CGFloat ellipsis = apx_text_width(_runs[runIndex].font, _runs[runIndex].size, &dots, 1, NULL) * stretch_of(_runs[runIndex].matrix);
  if (whole + (force ? ellipsis : 0) <= room + SLOP) {
    l->cutStart = l->cutEnd = end;
    if (force) {  // later paragraphs were left out: "First…"
      while (l->cutStart > l->start && is_space(_text[l->cutStart - 1])) whole -= _advance[--l->cutStart];
      l->cutEnd = l->end;
      l->ellipsis = ellipsis;
      l->ellipsisRun = l->cutStart > l->start ? [self runAt_:l->cutStart - 1] : runIndex;
      whole += ellipsis;
    }
    l->visible = l->drawn = end;
    l->width = l->full = whole;
    return;
  }
  CGFloat available = fmax(room - ellipsis, 0), head = 0, tail = 0;
  NSUInteger from = l->start, to = end;
  CGFloat headRoom = mode == NSLineBreakByTruncatingTail   ? available
                     : mode == NSLineBreakByTruncatingHead ? 0
                                                           : available / 2;
  while (from < end && head + _advance[from] <= headRoom + SLOP) head += _advance[from++];
  while (from > l->start && _inside[from]) from--;  // the cluster did not fit whole
  if (mode != NSLineBreakByTruncatingTail) {
    while (to > from && tail + _advance[to - 1] <= available - head + SLOP) tail += _advance[--to];
    while (to < end && _inside[to]) to++;
    while (to < end && is_space(_text[to])) tail -= _advance[to++];
  }
  while (from > l->start && is_space(_text[from - 1])) head -= _advance[--from];
  if (mode == NSLineBreakByTruncatingTail && from == l->start && from < end) {
    // One character always shows, however narrow the line.
    do head += _advance[from++]; while (from < end && _inside[from]);
  }
  l->cutStart = from;
  l->cutEnd = mode == NSLineBreakByTruncatingTail ? l->end : to;
  l->visible = l->drawn = end;
  l->ellipsisRun = from > l->start ? [self runAt_:from - 1] : runIndex;
  l->ellipsis = ellipsis;
  l->width = l->full = head + ellipsis + tail;
}

- (CGFloat)hangBefore_:(Line *)l { return l->visible > l->start && hangs(_text[l->start]) ? _advance[l->start] : 0; }
- (CGFloat)hangAfter_:(Line *)l {
  if (l->visible < l->start + 2) return 0;
  uint16_t last = _text[l->visible - 1];
  return hangs(last) || (last == 0xAD && _advance[l->visible - 1] > 0) ? _advance[l->visible - 1] : 0;
}
- (void)align_:(Line *)l width:(CGFloat)width {
  NSParagraphStyle *style = [self styleAt_:l->start];  // but for the indents, which the line has
  NSTextAlignment how = style.alignment;
  if (how == NSTextAlignmentNatural || (how == NSTextAlignmentJustified && !l->wrapped))
    how = l->rtl ? NSTextAlignmentRight : NSTextAlignmentLeft;
  if (l->row) width = l->to;
  CGFloat total = isinf(width) ? _usedWidth : l->to;
  CGFloat right =
      style.tailIndent > 0 ? fmin(l->from + style.tailIndent, total) : total + (isinf(width) ? 0 : style.tailIndent);
  if (l->rtl) {  // indents count from the right
    CGFloat lead = l->x - l->from;
    l->x = l->from + total - right;
    right = total - lead;
    if (l->clip > 0) l->clip = right;
    if (l->width > right - l->x) l->x = right - l->width;  // what does not fit is over the left edge
  }
  CGFloat before = 0, after = 0;
  if (style._apxLineBounds & ApxLineBoundsHang && !l->rtl && l->ellipsis <= 0 && l->clip <= 0) before = [self hangBefore_:l], after = [self hangAfter_:l];
  CGFloat spare = fmax(right - l->x - (l->width - before - after), 0);
  l->x -= before;
  if (how == NSTextAlignmentCenter) l->x += spare / 2;
  if (how == NSTextAlignmentRight) l->x += spare;
  if (how == NSTextAlignmentJustified && spare > 0) {
    NSUInteger spaces = 0;
    for (NSUInteger i = l->start; i < l->visible; i++) spaces += _text[i] == ' ' || _text[i] == 0xA0;
    if (!spaces) {
      if (l->rtl) l->x += spare;
      return;
    }
    for (NSUInteger i = l->start; i < l->visible; i++)
      if (_text[i] == ' ' || _text[i] == 0xA0) _advance[i] += spare / spaces;
    l->width += spare;
    l->full = l->width;
  }
}

// Where every character of a line stands when directions are mixed (UAX #9, L2), in whole composed characters.
- (void)place_:(Line *)l {
  typedef struct { NSUInteger at; CGFloat width; int level; } Item;
  Item *items = malloc((l->visible - l->start + 1) * sizeof *items);
  if (!items) abort();
  int count = 0, highest = 0;
  bool dots = l->ellipsis > 0;
  for (NSUInteger i = l->start; i < l->visible || (dots && i == l->cutStart);) {
    if (dots && i == l->cutStart) {
      int before = i > l->start ? [self level_:i - 1 in:l] : l->rtl;
      int after = l->cutEnd < l->visible ? [self level_:l->cutEnd in:l] : l->rtl;
      int level = l->cutEnd >= l->visible || i == l->start ? l->rtl : before < after ? before : after;
      items[count++] = (Item){NSNotFound, l->ellipsis, level};
      dots = false;
      i = l->cutEnd;
    } else {
      items[count++] = (Item){i, _advance[i], [self level_:i in:l]};
      for (i++; i < l->visible && _inside[i] && !(dots && i == l->cutStart);) i++;
    }
    highest = MAX(highest, items[count - 1].level);
  }
  for (int level = highest; level > 0; level--)
    for (int i = 0; i < count;) {
      int j = i;
      while (j < count && items[j].level >= level) j++;
      for (int a = i, b = j - 1; a < b; a++, b--) {
        Item t = items[a];
        items[a] = items[b], items[b] = t;
      }
      i = MAX(j, i + 1);
    }
  CGFloat x = l->x;
  for (int i = 0; i < count; i++) {
    if (items[i].at == NSNotFound) l->dots = x, l->dotsRtl = items[i].level & 1;
    else _left[items[i].at] = x;
    x += items[i].width;
  }
  free(items);
  for (NSUInteger i = l->start + 1; i < l->visible; i++)
    if (_inside[i]) _left[i] = _left[i - 1];
  // The white space at the end hangs over the edge that the paragraph runs to.
  x = l->rtl ? l->x : l->x + l->width;
  for (NSUInteger i = l->visible; i < l->end; i++) {
    if (l->rtl) x -= _advance[i];
    _left[i] = x;
    if (!l->rtl) x += _advance[i];
  }
}

- (void)layout_ {
  if (_done) return;
  _done = YES;
  _public = nil;
  [self layoutAtScale_:1];
  if (!(_minimumScaleFactor > 0 && _minimumScaleFactor < 1) || !(_cut || _brokeWord)) return;
  CGFloat lo = _minimumScaleFactor, hi = 1;
  if (_maximumNumberOfLines == 1 && _size.width > 0 && _size.width < UNLIMITED) {
    CGFloat whole = 0;
    for (NSUInteger i = 0; i < _length && !is_newline(_text[i]); i++) whole += _advance[i];
    CGFloat guess = whole > 0 ? _size.width / whole : lo;
    if (guess >= 1) return;  // it is another line that does not fit
    for (int i = 0; i < 6 && guess > lo; i++, guess *= 0.99) {
      [self layoutAtScale_:guess];
      if (!_cut) return;
    }
  } else {
    for (int i = 0; i < 7; i++) {
      CGFloat mid = (lo + hi) / 2;
      [self layoutAtScale_:mid];
      if (_cut || _brokeWord) hi = mid; else lo = mid;
    }
  }
  [self layoutAtScale_:lo];
}

// ---- Results ----

- (CGFloat)actualScaleFactor {
  [self layout_];
  return _scale;
}
- (CGSize)usedSize {
  [self layout_];
  return CGSizeMake(_usedWidth, _usedHeight);
}
- (CGFloat)firstBaseline {
  [self layout_];
  return _lines[0].baseline;
}
- (CGFloat)lastBaseline {
  [self layout_];
  return _lines[_lineCount - 1].baseline;
}
- (BOOL)truncated {
  [self layout_];
  return _cut;
}
- (NSArray<ApxTextLine *> *)lines {
  [self layout_];
  if (_public) return _public;
  NSMutableArray *all = [NSMutableArray arrayWithCapacity:_lineCount];
  CGFloat width = _size.width > 0 && _size.width < UNLIMITED ? _size.width : _usedWidth;
  for (NSUInteger i = 0; i < _lineCount; i++) {
    Line *l = &_lines[i];
    ApxTextLine *line = [[ApxTextLine alloc] init];
    bool dots = l->ellipsis > 0;
    line.range = NSMakeRange(l->start, l->end - l->start);
    NSUInteger from = l->start, to = l->visible;
    if (dots && l->cutEnd >= l->visible) to = l->cutStart;
    else if (dots && l->cutStart == l->start) from = l->cutEnd;
    line.visibleRange = NSMakeRange(from, to - from);
    line.rect =
        _spans || l->row ? CGRectMake(l->from, l->top, l->to - l->from, l->height) : CGRectMake(0, l->top, width, l->height);
    line.usedRect = CGRectMake(l->x, l->top, l->width, l->height);
    line.rowTop = l->row ? _rows[l->row - 1].top : l->top;
    line.rowBottom = l->row ? _rows[l->row - 1].bottom : l->top + l->height;
    line.baseline = l->baseline;
    line.ascent = l->ascent;
    line.descent = l->descent;
    line.leading = l->leading;
    if (!l->rtl && !dots) line.hangsBefore = [self hangBefore_:l], line.hangsAfter = [self hangAfter_:l];
    line.truncated = dots;
    line.rightToLeft = l->rtl;
    [all addObject:line];
  }
  return _public = all;
}

// ---- Drawing ----

static void rule(CGContextRef c, CGFloat x0, CGFloat x1, CGFloat y, CGFloat thick, NSInteger style) {
  CGContextSaveGState(c);
  CGContextSetLineWidth(c, thick);
  CGContextSetLineCap(c, kCGLineCapButt);
  static const CGFloat patterns[][6] = {{0}, {3, 3}, {10, 5}, {10, 3, 3, 3}, {10, 3, 3, 3, 3, 3}};
  static const int counts[] = {0, 2, 2, 4, 6};
  int p = (style >> 8) & 7;
  if (p > 0 && p < 5) {
    CGFloat dash[6];
    for (int i = 0; i < counts[p]; i++) dash[i] = patterns[p][i] * thick;
    CGContextSetLineDash(c, 0, dash, counts[p]);
  }
  CGContextBeginPath(c);
  CGContextMoveToPoint(c, x0, y);
  CGContextAddLineToPoint(c, x1, y);
  if ((style & 0xF) == NSUnderlineStyleDouble) {
    CGContextMoveToPoint(c, x0, y + 2 * thick);
    CGContextAddLineToPoint(c, x1, y + 2 * thick);
  }
  CGContextStrokePath(c);
  CGContextRestoreGState(c);
}

static CGColorRef color_of(id v, UIColor *otherwise) {
  if ([v isKindOfClass:[UIColor class]]) return [(UIColor *)v CGColor];
  return v ? (__bridge CGColorRef)v : otherwise.CGColor;
}

// The characters [from, to) of right-to-left text as they stand from left to right. To be freed.
- (uint16_t *)reversed_:(NSUInteger)from to:(NSUInteger)to {
  const uint16_t *text = _shaped ?: _text;
  uint16_t *out = malloc((to - from) * sizeof *out), *at = out + (to - from);
  if (!out) abort();
  for (NSUInteger i = from, j; i < to; i = j) {
    for (j = i + 1; j < to && _inside[j];) j++;
    at -= j - i;
    memcpy(at, text + i, (j - i) * sizeof *at);
    *at = apx_bidi_mirror(*at);
  }
  return out;
}

// Characters [from, to) of one run and one line, which start at x. rtl: from right to left, ending at x + width.
- (void)drawRun_:(Run *)r
            from:(NSUInteger)from
              to:(NSUInteger)to
               x:(CGFloat)x
           width:(CGFloat)width
             rtl:(bool)rtl
        baseline:(CGFloat)y
           color:(UIColor *)override
            dots:(BOOL)dots {
  CGContextRef c = UIGraphicsGetCurrentContext();
  NSDictionary *a = r->attributes;
  BOOL link = a[NSLinkAttributeName] && !_plainLinks;
  // Core Text's attribute has a CGColor.
  id own = link ? [UIColor linkColor] : a[NSForegroundColorAttributeName] ?: a[@"CTForegroundColor"];
  if (!own && [a[@"CTForegroundColorFromContext"] boolValue]) own = (__bridge id)ApxCGContextGetFillColor(c);
  CGColorRef color = override ? override.CGColor : own ? color_of(own, nil) : [UIColor blackColor].CGColor;
  y -= r->raise;
  CGContextSaveGState(c);
  NSShadow *shadow = a[NSShadowAttributeName];
  if (shadow && !override && (shadow.shadowBlurRadius > 0 || !CGSizeEqualToSize(shadow.shadowOffset, CGSizeZero)))
    CGContextSetShadowWithColor(c, shadow.shadowOffset, shadow.shadowBlurRadius, color_of(shadow.shadowColor, nil));
  CGContextSetFillColorWithColor(c, color);
  if (r->attachment && !dots) {
    CGRect at = CGRectMake(x + r->attachment.lineLayoutPadding + r->box.origin.x, y - CGRectGetMaxY(r->box),
                           r->box.size.width, r->box.size.height);
    ApxDrawImage(r->attachment.image, at, [UIColor colorWithCGColor:color]);
    CGContextRestoreGState(c);
    return;
  }
  CGFloat stroke = [a[NSStrokeWidthAttributeName] doubleValue];
  if (stroke != 0) {
    CGContextSetLineWidth(c, fabs(stroke) * r->size / 100);
    CGContextSetStrokeColorWithColor(
        c, override ? color : color_of(a[NSStrokeColorAttributeName], [UIColor colorWithCGColor:color]));
  }
  // Without a stroke width in the text, the context says how: labels with an outline set its mode and line width, and
  // give the outline's colour as the text's.
  bool fills = stroke <= 0, strokes = stroke != 0;
  if (!strokes) {
    ApxCGContextGetTextMode(c, &fills, &strokes);
    if (strokes) CGContextSetStrokeColorWithColor(c, color);
  }
  // UNDOCUMENTED: how letterpress looks. The letters are pressed into the paper: light falls on their lower edges.
  if ([a[NSTextEffectAttributeName] isEqual:NSTextEffectLetterpressStyle] && !override && !shadow)
    CGContextSetShadowWithColor(c, CGSizeMake(0, 1), 0, [UIColor colorWithWhite:1 alpha:0.6].CGColor);
  CGAffineTransform letters = r->matrix;
  letters = CGAffineTransformConcat(letters, CGAffineTransformMake(1, 0, [a[NSObliquenessAttributeName] doubleValue], 1, 0, 0));
  bool shaped = !CGAffineTransformIsIdentity(letters);
  if (shaped && fabs(letters.a * letters.d - letters.b * letters.c) < 1e-6) fills = strokes = false;  // flat: nothing to see
  CGFloat stretch = stretch_of(r->matrix), kern = stretch > 0 ? r->kern / stretch : 0;
  CGFloat x1 = x;
  static const uint16_t dot = 0x2022, ellipsis = 0x2026, hyphen = '-';
  // The part of the place of the character i that its annotation has.
  CGFloat (^beside)(NSUInteger, NSUInteger) = ^CGFloat(NSUInteger i, NSUInteger j) {
    Ruby *y = r->ruby ? &self->_rubies[r->ruby - 1] : NULL;
    return y && y->last >= i && y->last < j ? y->beside : 0;
  };
#define PUT(text, n, at) \
  do { \
    CGFloat px = at, py = y; \
    if (shaped) { \
      CGContextSaveGState(c); \
      CGContextConcatCTM(c, CGAffineTransformMake(letters.a, -letters.b, -letters.c, letters.d, px + letters.tx, py - letters.ty)); \
      px = py = 0; \
    } \
    if (fills) ApxCGContextDrawText(c, r->font, r->size, text, n, px, py, kern, false); \
    if (strokes) ApxCGContextDrawText(c, r->font, r->size, text, n, px, py, kern, true); \
    ApxCGContextClipText(c, r->font, r->size, text, n, px, py, kern); \
    if (shaped) CGContextRestoreGState(c); \
  } while (0)
  if (dots) {
    PUT(&ellipsis, 1, x);
    x1 += apx_text_width(r->font, r->size, &ellipsis, 1, NULL) * stretch;
  } else if (_secure) {
    for (NSUInteger i = from; i < to; i++) {
      if (_inside[i]) continue;
      PUT(&dot, 1, x1);
      x1 += _advance[i];
    }
  } else if (r->delegated) {  // each in its own place, and what stands for a picture in none
    for (NSUInteger i = from; i < to; x1 += _advance[i++])
      if (_text[i] != NSAttachmentCharacter) PUT((_shaped ?: _text) + i, 1, x1);
  } else if (r->apart) {
    const uint16_t *text = _shaped ?: _text;
    if (rtl) x1 += width;
    for (NSUInteger i = from, j; i < to; i = j) {
      CGFloat w = _advance[i];
      for (j = i + 1; j < to && _inside[j];) j++;
      if (rtl) x1 -= w;
      uint16_t *one = rtl ? [self reversed_:i to:j] : NULL;
      const uint16_t *put = one ?: text + i;
      CGFloat own = apx_text_width(r->font, r->size, put, j - i, NULL), more = beside(i, j), spare = w - own * stretch - r->kern - more;
      // A mirrored letter goes to the left from where it starts, and a turned one up or down.
      CGFloat begin = x1 + (rtl ? more : 0) + spare / 2 + (letters.a < 0 ? -letters.a * own : 0);
      if (r->stands) {
        // About the middle of its square. The points that end a phrase stand in the corner that is right and up.
        CGPoint middle = {begin + own * stretch / 2, y - (r->ascent - r->descent) / 2};
        bool point = _text[i] == 0x3001 || _text[i] == 0x3002 || _text[i] == 0xFF0C || _text[i] == 0xFF0E;
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, middle.x, middle.y);
        CGContextRotateCTM(c, -M_PI_2);
        CGContextTranslateCTM(c, (point ? r->size / 2 : 0) - middle.x, (point ? -r->size / 2 : 0) - middle.y);
        PUT(put, j - i, begin);
        CGContextRestoreGState(c);
      } else if (_text[i] != '\t') {
        PUT(put, j - i, begin);
      }
      free(one);
      if (!rtl) x1 += w;
    }
    if (rtl) x1 = x + width;
  } else {
    // Whole stretches between tabs; between spaces too when justification has widened them.
    bool words = [((NSParagraphStyle *)a[NSParagraphStyleAttributeName]) alignment] == NSTextAlignmentJustified;
    const uint16_t *text = _shaped ?: _text;
    if (rtl) x1 += width;
    for (NSUInteger i = from; i < to;) {
      NSUInteger j = i;
      CGFloat w = 0;
      while (j < to && _text[j] != '\t' && !(words && (_text[j] == ' ' || _text[j] == 0xA0))) w += _advance[j++];
      if (rtl) {
        x1 -= w;
        uint16_t *turned = [self reversed_:i to:j];
        if (j > i) PUT(turned, j - i, x1 + beside(i, j));
        free(turned);
        if (j < to) x1 -= _advance[j++];
      } else {
        if (j > i) PUT(text + i, j - i, x1);
        x1 += w;
        if (j < to) x1 += _advance[j++];
      }
      i = j;
    }
    if (rtl) x1 = x + width;
  }
  if (!dots && !_secure && to > from && _text[to - 1] == 0xAD && _advance[to - 1] > 0) PUT(&hyphen, 1, rtl ? x : x1 - _advance[to - 1]);
#undef PUT
  NSInteger under = [a[NSUnderlineStyleAttributeName] integerValue],
            through = [a[NSStrikethroughStyleAttributeName] integerValue];
  if (link && !under) under = NSUnderlineStyleSingle;
  for (int k = 0; k < 2; k++) {
    NSInteger style = k ? through : under;
    if (!(style & 0xF)) continue;
    UIColor *own = a[k ? NSStrikethroughColorAttributeName : NSUnderlineColorAttributeName];
    CGContextSetStrokeColorWithColor(c, own && !override ? color_of(own, nil) : color);
    CGFloat thick = fmax(r->size * 0.05, 0.5) * ((style & 0xF) == NSUnderlineStyleThick ? 2 : 1);
    CGFloat at = k ? y - r->xHeight / 2 : y + r->size * 0.12;
    if ((style & NSUnderlineStyleByWord) && !dots) {
      CGFloat p = rtl ? x1 : x, begin = p, sign = rtl ? -1 : 1;
      for (NSUInteger i = from; i <= to; i++) {
        if (i == to || is_space(_text[i])) {
          if (p != begin) rule(c, fmin(begin, p), fmax(begin, p), at, thick, style);
          begin = p + (i < to ? sign * _advance[i] : 0);
        }
        if (i < to) p += sign * _advance[i];
      }
    } else {
      rule(c, x, x1, at, thick, style);
    }
  }
  CGContextRestoreGState(c);
}

// What stands beside the last character of an annotated text: a column of small letters about the middle of the line, and text like its own.
// UNDOCUMENTED: that a column which is higher than the line reaches out of it.
- (void)drawBeside_:(Ruby *)y of:(Run *)r x:(CGFloat)x rtl:(bool)rtl baseline:(CGFloat)base color:(UIColor *)override {
  CGContextRef c = UIGraphicsGetCurrentContext();
  id own = r->attributes[NSForegroundColorAttributeName] ?: r->attributes[@"CTForegroundColor"];
  CGContextSaveGState(c);
  CGContextSetFillColorWithColor(c, override ? override.CGColor : color_of(own, UIColor.blackColor));
  if (y->length[2]) {
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < y->length[2]; i++) n += (y->text[2][i] & 0xFC00) != 0xDC00;
    CGFloat step = y->size, line = base - (r->ascent - r->descent) / 2 - step * n / 2 + (step + y->ascent - y->descent) / 2, left = rtl ? x + y->width[3] : x;
    for (NSUInteger i = 0, one; i < y->length[2]; i += one, line += step) {
      one = char_at(y->text[2], i, y->length[2]) > 0xFFFF ? 2 : 1;
      CGFloat w = apx_text_width(y->font, y->size, y->text[2] + i, one, NULL);
      ApxCGContextDrawText(c, y->font, y->size, y->text[2] + i, one, left + (y->width[2] - w) / 2, line, 0, false);
    }
  }
  if (y->length[3]) ApxCGContextDrawText(c, r->font, r->size, y->text[3], y->length[3], rtl ? x : x + y->width[2], base, 0, false);
  CGContextRestoreGState(c);
}

// The small text of an annotation whose first run is r, over text that starts at x.
- (void)drawRuby_:(Run *)r in:(Line *)l x:(CGFloat)x width:(CGFloat)width rtl:(bool)rtl baseline:(CGFloat)y color:(UIColor *)override {
  Ruby *ruby = &_rubies[r->ruby - 1];
  if (l->ellipsis > 0 && l->cutStart < ruby->end && l->cutEnd > ruby->start) return;
  CGFloat all = 0, up = 0, down = 0;
  for (NSUInteger i = ruby->start; i < MIN(ruby->end, l->visible); i++) all += _advance[i];
  for (Run *each = r; each < _runs + _runCount && each->ruby == r->ruby; each++) up = fmax(up, each->ascent + each->raise), down = fmax(down, each->descent - each->raise);
  if (rtl) x += width - all;
  if (ruby->beside > 0 && ruby->last < l->visible) {
    CGFloat at = rtl ? x : x + all - ruby->beside;
    all -= ruby->beside;
    if (rtl) x += ruby->beside;
    [self drawBeside_:ruby of:r x:at rtl:rtl baseline:y - r->raise color:override];
  }
  CGContextRef c = UIGraphicsGetCurrentContext();
  id own = r->attributes[NSForegroundColorAttributeName] ?: r->attributes[@"CTForegroundColor"];
  if (!own && [r->attributes[@"CTForegroundColorFromContext"] boolValue]) own = (__bridge id)ApxCGContextGetFillColor(c);
  CGContextSaveGState(c);
  CGContextSetFillColorWithColor(c, override ? override.CGColor : color_of(own, UIColor.blackColor));
  for (int k = 0; k < 2; k++) {
    if (!ruby->length[k]) continue;
    CGFloat spare = fmax(all - ruby->width[k], 0), at = x + spare / 2, kern = 0;
    NSUInteger n = ruby->length[k];
    switch (ruby->alignment) {
      case 1: at = rtl ? x + spare : x; break;                               // start
      case 3: at = rtl ? x : x + spare; break;                               // end
      case 4: if (n > 1) at = x, kern = spare / (n - 1); break;              // the first and last letters at the edges
      case 5: kern = spare / n, at = x + kern / 2; break;                    // half as much beside them as between them
    }
    CGFloat line = k ? y + down + ruby->ascent : y - up - ruby->descent;
    if (!_columns) {
      ApxCGContextDrawText(c, ruby->font, ruby->size, ruby->text[k], n, at, line, kern, false);
      continue;
    }
    for (NSUInteger i = 0, one; i < n; i += one) {  // in a column some of its letters stand
      uint32_t letter = char_at(ruby->text[k], i, n);
      one = letter > 0xFFFF ? 2 : 1;
      CGFloat w = apx_text_width(ruby->font, ruby->size, ruby->text[k] + i, one, NULL);
      CGPoint middle = {at + w / 2, line - (ruby->ascent - ruby->descent) / 2};
      CGContextSaveGState(c);
      if (apx_upright(letter)) {
        CGContextTranslateCTM(c, middle.x, middle.y);
        CGContextRotateCTM(c, -M_PI_2);
        CGContextTranslateCTM(c, -middle.x, -middle.y);
      }
      ApxCGContextDrawText(c, ruby->font, ruby->size, ruby->text[k] + i, one, at, line, 0, false);
      CGContextRestoreGState(c);
      at += w + kern;
    }
  }
  CGContextRestoreGState(c);
}

// UNDOCUMENTED: which signs stand for the characters that do not show.
- (void)drawInvisibles_:(Line *)l range:(NSRange)range atPoint:(CGPoint)origin color:(UIColor *)override {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGFloat x = l->x;
  NSUInteger end = MIN(l->end, NSMaxRange(range));
  for (NSUInteger i = l->start; i < end; x += _advance[i++]) {
    if (l->ellipsis > 0 && i == l->cutStart) {
      if (l->cutEnd >= end) return;
      x += l->ellipsis;
      i = l->cutEnd;
    }
    uint16_t t = _text[i], sign = t == ' ' || t == 0xA0 ? 0xB7 : t == '\t' ? 0x2192 : t == 0x2028 ? 0x21B5 : is_newline(t) ? 0xB6 : 0;
    if (!sign || i < range.location || (t == '\r' && i + 1 < _length && _text[i + 1] == '\n')) continue;
    Run *r = &_runs[[self runAt_:i]];
    CGFloat at = _level ? _left[i] : x, w = apx_text_width(r->font, r->size, &sign, 1, NULL);
    CGContextSaveGState(c);
    CGContextSetFillColorWithColor(c, [override ?: [UIColor colorWithCGColor:color_of(r->attributes[NSForegroundColorAttributeName], UIColor.blackColor)] colorWithAlphaComponent:0.4].CGColor);
    ApxCGContextDrawText(c, r->font, r->size, &sign, 1, origin.x + at + (sign == 0xB7 ? (_advance[i] - w) / 2 : 0), origin.y + l->baseline, 0, false);
    CGContextRestoreGState(c);
  }
}

typedef void (^Piece)(Run *r, NSUInteger from, NSUInteger to, CGFloat x, CGFloat width, BOOL dots);
// The same for a line of mixed directions: a piece for every stretch of one run and level.
- (void)mixedLine_:(Line *)l range:(NSRange)range each:(Piece)piece {
  NSUInteger hi = MIN(NSMaxRange(range), l->drawn), j;
  bool dots = l->ellipsis > 0;
  if (dots && l->cutStart < NSMaxRange(range) && l->cutEnd > range.location)
    piece(&_runs[l->ellipsisRun], l->cutStart, l->cutStart, l->dots, l->ellipsis, YES);
  for (NSUInteger i = MAX(range.location, l->start); i < hi; i = j) {
    if (dots && i >= l->cutStart && i < l->cutEnd) {
      j = l->cutEnd;
      continue;
    }
    Run *r = &_runs[[self runAt_:i]];
    int level = [self level_:i in:l];
    CGFloat x = _left[i], w = 0;
    for (j = i; j < hi && j < r->end && !(dots && j == l->cutStart) && [self level_:j in:l] == level; j++) {
      x = fmin(x, _left[j]);
      w += _advance[j];
    }
    piece(r, i, j, x, w, NO);
  }
}
// Every run's part of a line within [lo, hi), in order, with its position. The ellipsis belongs to the text before it.
- (void)line_:(Line *)l range:(NSRange)range each:(Piece)piece {
  NSUInteger lo = range.location, hi = NSMaxRange(range);
  CGFloat x = l->x;
  bool dots = l->ellipsis > 0, dotsDone = !dots;
  NSUInteger i = l->start;
  if (!_runCount) return;
  if (_level) {
    [self mixedLine_:l range:range each:piece];
    return;
  }
  for (int k = [self runAt_:l->start]; k < _runCount; k++) {
    Run *r = &_runs[k];
    for (NSUInteger limit; i < r->end && i < l->drawn; i = limit) {
      if (!dotsDone && i >= l->cutStart) {
        dotsDone = true;
        if (l->cutStart < hi && l->cutEnd > lo)
          piece(&_runs[l->ellipsisRun], l->cutStart, l->cutStart, x, l->ellipsis, YES);
        x += l->ellipsis;
        i = limit = l->cutEnd;
        while (k + 1 < _runCount && i >= _runs[k].end) k++;
        r = &_runs[k];
        continue;
      }
      limit = r->end < l->drawn ? r->end : l->drawn;
      if (!dotsDone && l->cutStart < limit) limit = l->cutStart;
      CGFloat skip = 0, w = 0;
      NSUInteger from = i, to = i;
      for (NSUInteger j = i; j < limit; j++) {
        if (j < lo) skip += _advance[j], from = to = j + 1;
        else if (j < hi) w += _advance[j], to = j + 1;
        x += _advance[j];
      }
      CGFloat all = 0;
      if (to > from) {
        for (NSUInteger j = i; j < limit; j++) all += _advance[j];
        piece(r, from, to, x - all + skip, w, NO);
      }
    }
    if (i >= l->drawn) break;
  }
  if (!dotsDone && l->cutStart < hi && l->cutEnd > lo)
    piece(&_runs[l->ellipsisRun], l->cutStart, l->cutStart, x, l->ellipsis, YES);
}

// The cells' colours, and over them their borders: solid lines on the edges, half on each side.
- (void)drawRow_:(TableRow *)row atPoint:(CGPoint)origin {
  CGContextRef c = UIGraphicsGetCurrentContext();
  ApxTextCells *cells = row->cells;
  CGContextSaveGState(c);
  for (int pass = 0; pass < 2; pass++)
    for (int i = 0; i < cells->count; i++) {
      CGFloat x0 = origin.x + cells->left + ((i ? cells->right[i - 1] : cells->left) - cells->left) * row->scale;
      CGFloat x1 = origin.x + cells->left + (cells->right[i] - cells->left) * row->scale, y0 = origin.y + row->top, y1 = origin.y + row->bottom;
      if (!pass) {
        if (!cells->back[i]) continue;
        CGContextSetFillColorWithColor(c, cells->back[i].CGColor);
        CGContextFillRect(c, CGRectMake(x0, y0, x1 - x0, y1 - y0));
        continue;
      }
      for (int side = 0; side < 4; side++) {
        CGFloat w = cells->borders[i][side], h = w / 2;
        if (w <= 0) continue;
        CGContextSetFillColorWithColor(c, (cells->colors[i][side] ?: UIColor.blackColor).CGColor);
        CGContextFillRect(c, side % 2 ? CGRectMake((side == 1 ? x0 : x1) - h, y0 - h, w, y1 - y0 + w) : CGRectMake(x0 - h, (side ? y1 : y0) - h, x1 - x0 + w, w));
      }
    }
  CGContextRestoreGState(c);
}
// From where to where the rows and lines go that begin in the range. Colours and borders belong to them: they are drawn with the first line of a row, whichever
// cell that is in, and not again with the others, whose text they would cover.
- (bool)bandOf_:(NSRange)range top:(CGFloat *)top bottom:(CGFloat *)bottom {
  if (!range.length || (range.location >= _length && _length)) return false;
  NSUInteger i = [self lineIndexForCharacterIndex:range.location], last = [self lineIndexForCharacterIndex:MIN(NSMaxRange(range), MAX(_length, 1)) - 1];
  for (int row = _lines[i].row; i <= last && (_lines[i].start < range.location || (row && _lines[i].row == row && _rows[row - 1].start < range.location));) i++;
  if (i > last) return false;
  *top = [self top_:i], *bottom = _lines[last].row ? _rows[_lines[last].row - 1].bottom : _lines[last].top + _lines[last].height;
  return true;
}
// The colours of the blocks, and over them their borders. Of one that goes on before or after the range only the part beside it.
- (void)drawBoxes_:(NSRange)range atPoint:(CGPoint)origin from:(CGFloat)above to:(CGFloat)below {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGFloat top, bottom;
  if (!(_boxCount || _rowCount) || ![self bandOf_:range top:&top bottom:&bottom]) return;
  for (int i = 0; i < _rowCount && _rows[i].top <= below; i++)
    if (_rows[i].cells && _rows[i].bottom >= above && _rows[i].bottom > top && _rows[i].top < bottom) [self drawRow_:&_rows[i] atPoint:origin];
  for (int pass = 0; pass < 2; pass++)
    for (int i = 0; i < _boxCount; i++) {
      Box *b = &_boxes[i];
      if (b->y1 < above || b->y0 > below || b->x1 <= b->x0 || b->y1 <= b->y0 || b->y1 <= top || b->y0 >= bottom) continue;
      CGRect r = CGRectMake(origin.x + b->x0, origin.y + b->y0, b->x1 - b->x0, b->y1 - b->y0);
      CGContextSaveGState(c);
      CGFloat y0 = b->start < range.location ? fmax(b->y0, top) : b->y0, y1 = b->end > NSMaxRange(range) ? fmin(b->y1, bottom) : b->y1;
      if (y0 > b->y0 || y1 < b->y1) CGContextClipToRect(c, CGRectMake(r.origin.x, origin.y + y0, r.size.width, y1 - y0));
      if (!pass && b->back) {
        CGContextSetFillColorWithColor(c, b->back.CGColor);
        CGContextFillRect(c, r);
      }
      for (int e = 0; pass && e < 4; e++) {
        if (b->borders[e] <= 0) continue;
        CGRect side, rest;
        CGRectDivide(r, &side, &rest, b->borders[e], (CGRectEdge)e);
        CGContextSetFillColorWithColor(c, (b->colors[e] ?: UIColor.blackColor).CGColor);
        CGContextFillRect(c, side);
      }
      CGContextRestoreGState(c);
    }
}
- (void)drawAtPoint:(CGPoint)origin { [self drawRange:NSMakeRange(0, NSUIntegerMax / 2) atPoint:origin color:nil]; }
- (void)drawRange:(NSRange)range atPoint:(CGPoint)origin color:(UIColor *)color {
  [self layout_];
  CGContextRef c = UIGraphicsGetCurrentContext();
  if (!c) return;
  ApxCGContextBeginText(c);
  CGRect clip = CGContextGetClipBoundingBox(c);
  CGFloat above = CGRectGetMinY(clip) - origin.y, below = CGRectGetMaxY(clip) - origin.y;
  // Lines are in order of y: find the first that may show.
  NSUInteger lo = 0, hi = _lineCount;
  while (lo < hi) {
    NSUInteger mid = (lo + hi) / 2;
    Line *l = &_lines[mid];
    if ((l->row ? _rows[l->row - 1].reach : l->top + l->height) + l->height < above) lo = mid + 1; else hi = mid;
  }
  if (!color) [self drawBoxes_:range atPoint:origin from:above to:below];
  for (NSUInteger i = lo; i < _lineCount; i++) {
    Line *l = &_lines[i];
    if ((l->row ? _rows[l->row - 1].top : l->top) - l->height > below || l->start >= NSMaxRange(range)) break;
    if (l->end <= range.location) continue;
    CGFloat y = origin.y + l->baseline;
    if (l->clip > 0) {
      CGContextSaveGState(c);
      CGContextClipToRect(c, CGRectMake(origin.x, CGRectGetMinY(clip), l->clip, clip.size.height));
    }
    if (!color)
      [self line_:l range:range each:^(Run *r, NSUInteger from, NSUInteger to, CGFloat x, CGFloat w, BOOL dots) {
        UIColor *back = r->attributes[NSBackgroundColorAttributeName];
        if (!back) return;
        CGContextSaveGState(c);
        CGContextSetFillColorWithColor(c, color_of(back, nil));
        CGContextFillRect(c, CGRectMake(origin.x + x, y - l->ascent, w, l->ascent + l->descent));
        CGContextRestoreGState(c);
      }];
    [self line_:l range:range each:^(Run *r, NSUInteger from, NSUInteger to, CGFloat x, CGFloat w, BOOL dots) {
      bool rtl = !dots && _level && [self level_:from in:l] & 1;
      [self drawRun_:r from:from to:to x:origin.x + x width:w rtl:rtl baseline:y color:color dots:dots];
      if (r->ruby && !dots && from == self->_rubies[r->ruby - 1].start) [self drawRuby_:r in:l x:origin.x + x width:w rtl:rtl baseline:y color:color];
    }];
    if (_showsInvisibles && !_secure) [self drawInvisibles_:l range:range atPoint:origin color:color];
    if (l->clip > 0) CGContextRestoreGState(c);
  }
  ApxCGContextEndText(c);
  if (_markers) [self drawMarkers_:range atPoint:origin color:color from:above to:below];
}

// ---- Index and position ----

// Among mixed directions: the edge of the character (or ellipsis) at index where it begins, or where it ends.
- (CGFloat)edge_:(NSUInteger)i in:(Line *)l after:(bool)after {
  while (i > l->start && _inside[i]) i--;
  CGFloat x = _left[i], w = _advance[i];
  bool rtl = [self level_:i in:l] & 1;
  if (l->ellipsis > 0 && i >= l->cutStart && i < l->cutEnd) x = l->dots, w = l->ellipsis, rtl = l->dotsRtl;
  return rtl != after ? x + w : x;
}
// Left edge of the character at index in the line; the ellipsis stands for every character it replaces.
- (CGFloat)xOf_:(NSUInteger)index in:(Line *)l {
  if (_level && l->end > l->start)
    return [self edge_:MAX(MIN(index, l->end - 1), l->start) in:l after:index >= l->end];
  CGFloat x = l->x;
  bool dots = l->ellipsis > 0;
  for (NSUInteger i = l->start; i < index && i < l->end; i++) {
    if (dots && i == l->cutStart) {
      if (index < l->cutEnd) return x;
      x += l->ellipsis;
      if (l->cutEnd >= l->visible) return x;
      i = l->cutEnd - 1;
      continue;
    }
    x += _advance[i];
  }
  return x;
}
- (CGFloat)top_:(NSUInteger)i { return _lines[i].row ? _rows[_lines[i].row - 1].top : _lines[i].top; }
- (Line *)lineAt_:(CGPoint)p {
  CGFloat y = p.y;
  NSUInteger lo = 0, hi = _lineCount - 1;
  while (lo < hi) {
    NSUInteger mid = (lo + hi) / 2;
    if (y < [self top_:mid + 1]) hi = mid; else lo = mid + 1;
  }
  for (int i = 0; _lines[lo].row && i < _boxCount; i++) {  // a cell over several rows has its lines in the first of them
    Box *b = &_boxes[i];
    if (!b->spans || !b->lines || p.x < b->x0 || p.x >= b->x1 || y < b->y0 || y >= b->y1) continue;
    NSUInteger at = b->line + b->lines - 1;
    while (at > b->line && y < _lines[at].top) at--;
    return &_lines[at];
  }
  int row = _lines[lo].row;  // of the cell at or before the point, and the last of its lines that is not below it
  while (row && lo > _rows[row - 1].line && p.x < _lines[lo].from) lo--;
  while (row && lo > _rows[row - 1].line && y < _lines[lo].top && _lines[lo - 1].from == _lines[lo].from) lo--;
  while (_spans && lo > 0 && _lines[lo - 1].top == _lines[lo].top && p.x < _lines[lo].from) lo--;
  return &_lines[lo];
}
- (NSUInteger)closestIndexToPoint:(CGPoint)p {
  [self layout_];
  Line *l = [self lineAt_:p];
  CGFloat x = l->x;
  bool dots = l->ellipsis > 0;
  NSUInteger end = l->end;  // not after the newline
  if (end > l->start && is_newline(_text[end - 1])) end--;
  if (end > l->start && end < _length && _text[end] == '\n' && _text[end - 1] == '\r') end--;
  if (l->row && end > l->start && _text[end - 1] == '\t') end--;
  if (l->wrapped) end = l->visible > l->start && l->visible < end ? l->visible : end;
  if (_level) {
    NSUInteger best = l->start;
    CGFloat distance = INFINITY;
    for (NSUInteger i = l->start, next; i < end; i = next) {
      bool cut = dots && i == l->cutStart, rtl = cut ? l->dotsRtl : [self level_:i in:l] & 1;
      CGFloat left = cut ? l->dots : _left[i], w = cut ? l->ellipsis : _advance[i];
      next = cut ? MIN(MAX(l->cutEnd, i + 1), end) : i + 1;
      while (next < end && _inside[next]) next++;
      CGFloat away = fmax(fmax(left - p.x, p.x - left - w), 0);
      if (away >= distance) continue;
      distance = away;
      best = (p.x < left + w / 2) != rtl ? i : next;
    }
    return best;
  }
  for (NSUInteger i = l->start; i < end;) {
    CGFloat w = _advance[i];
    NSUInteger next = i + 1;
    if (dots && i == l->cutStart) w = l->ellipsis, next = l->cutEnd < end ? l->cutEnd : end;
    while (next < end && _inside[next]) next++;
    if (p.x < x + w / 2) return i;
    x += w;
    i = next;
  }
  return end;
}
- (NSUInteger)characterIndexAtPoint:(CGPoint)p {
  [self layout_];
  Line *l = [self lineAt_:p];
  if (p.y < l->top || p.y >= l->top + l->height || p.x < l->x || p.x >= l->x + l->width) return NSNotFound;
  CGFloat x = l->x;
  bool dots = l->ellipsis > 0;
  for (NSUInteger i = l->start; i < l->visible; i++) {
    if (_level) {
      bool cut = dots && i >= l->cutStart && i < l->cutEnd;
      CGFloat left = cut ? l->dots : _left[i];
      if (p.x >= left && p.x < left + (cut ? l->ellipsis : _advance[i])) return i;
      continue;
    }
    if (dots && i == l->cutStart) {
      x += l->ellipsis;
      if (p.x < x) return i;
      i = l->cutEnd - 1;
      continue;
    }
    x += _advance[i];
    if (p.x < x) return i;
  }
  return NSNotFound;
}
- (NSUInteger)lineIndexForCharacterIndex:(NSUInteger)index {
  [self layout_];
  NSUInteger lo = 0, hi = _lineCount - 1;
  while (lo < hi) {
    NSUInteger mid = (lo + hi + 1) / 2;
    if (_lines[mid].start <= index) lo = mid; else hi = mid - 1;
  }
  return lo;
}
- (NSUInteger)lineIndexAtPoint:(CGPoint)point {
  [self layout_];
  return (NSUInteger)([self lineAt_:point] - _lines);
}
- (CGRect)caretRectForIndex:(NSUInteger)index {
  [self layout_];
  if (index > _length) index = _length;
  while (index > 0 && index < _length && _inside[index]) index--;
  Line *l = &_lines[[self lineIndexForCharacterIndex:index]];
  CGFloat top = l->baseline - l->ascent, height = l->ascent + l->descent;
  if (index == _length && index > 0 && index > l->start && is_newline(_text[index - 1])) {
    NSParagraphStyle *style = [self styleAt_:_length - 1];
    CGFloat width = _size.width > 0 && _size.width < UNLIMITED ? _size.width : _usedWidth;
    bool rtl = style.baseWritingDirection == NSWritingDirectionRightToLeft;
    bool natural = style.alignment > NSTextAlignmentRight;
    CGFloat x = style.alignment == NSTextAlignmentCenter  ? width / 2
                : natural && rtl                          ? width - style.firstLineHeadIndent
                : style.alignment == NSTextAlignmentRight ? width
                                                          : style.firstLineHeadIndent;
    return CGRectMake(x, (l->row ? _rows[l->row - 1].bottom : l->top + l->height) + style.lineSpacing + style.paragraphSpacing, 0, height);
  }
  CGFloat x = [self xOf_:index in:l];
  if (l->rtl) x = fmax(x, fmin(0, l->x));
  else if (l->wrapped && _size.width > 0) x = fmin(x, fmax(_size.width, l->x));  // among spaces that hang over the edge
  return CGRectMake(x, top, 0, height);
}
- (CGFloat)advanceAtIndex:(NSUInteger)index {
  [self layout_];
  return index < _length ? _advance[index] : 0;
}
- (BOOL)rightToLeftAtIndex:(NSUInteger)index {
  [self layout_];
  if (!_level || index >= _length) return NO;
  return [self level_:index in:&_lines[[self lineIndexForCharacterIndex:index]]] & 1;
}
- (void)getCharacters:(uint16_t *)out range:(NSRange)range {
  [self layout_];
  memcpy(out, (_shaped ?: _text) + range.location, range.length * sizeof *out);
  for (NSUInteger i = 0; _level && i < range.length; i++)
    if (_level[range.location + i] & 1) out[i] = apx_bidi_mirror(out[i]);
}
// The places of [from, to) on a line of mixed directions, those that touch as one, left to right.
- (void)mixedRects_:(NSMutableArray *)all from:(NSUInteger)from to:(NSUInteger)to in:(Line *)l {
  if (from >= to) return;
  CGFloat (*spans)[2] = malloc((to - from + 1) * sizeof *spans);
  if (!spans) abort();
  int count = 0;
  for (NSUInteger i = from; i < to; i++) {
    CGFloat a = [self edge_:i in:l after:false], b = [self edge_:i in:l after:true];
    CGFloat left = fmin(a, b), right = fmax(a, b);
    int k = 0;  // insertion into spans in order; text gives few of them
    while (k < count && spans[k][1] < left - SLOP) k++;
    int last = k;
    while (last < count && spans[last][0] <= right + SLOP) {
      left = fmin(left, spans[last][0]), right = fmax(right, spans[last][1]);
      last++;
    }
    memmove(spans + k + 1, spans + last, (count - last) * sizeof *spans);
    count += k + 1 - last;
    spans[k][0] = left, spans[k][1] = right;
  }
  for (int k = 0; k < count; k++)
    if (count == 1 || spans[k][1] > spans[k][0])
      [all addObject:[NSValue valueWithCGRect:CGRectMake(spans[k][0], l->top, spans[k][1] - spans[k][0], l->height)]];
  free(spans);
}
- (NSArray<NSValue *> *)rectsForRange:(NSRange)range {
  [self layout_];
  NSMutableArray *all = [NSMutableArray array];
  NSUInteger end = NSMaxRange(range);
  if (!range.length) return all;
  for (NSUInteger i = [self lineIndexForCharacterIndex:range.location]; i < _lineCount && _lines[i].start < end; i++) {
    Line *l = &_lines[i];
    if (_level) {
      [self mixedRects_:all from:MAX(range.location, l->start) to:MIN(end, l->end) in:l];
      continue;
    }
    CGFloat x0 = [self xOf_:range.location > l->start ? range.location : l->start in:l],
            x1 = [self xOf_:end < l->end ? end : l->end in:l];
    [all addObject:[NSValue valueWithCGRect:CGRectMake(x0, l->top, x1 - x0, l->height)]];
  }
  return all;
}
@end
