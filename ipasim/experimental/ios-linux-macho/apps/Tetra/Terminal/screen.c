#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "screen.h"

enum { kScrollback = 400 };
static const CGFloat kMargin = 10, kTitleHeight = 34;

typedef struct {
  CTLineRef line;
  CFStringRef text;
  CGPoint baseline;
  CGRect frame;
} Row;

struct Screen {
  CTFontRef font, bold;
  CGFloat ascent, descent, row_height;
  CGColorRef colors[4];  // by TetraStyle
  CFMutableArrayRef lines;  // CFAttributedString, not wrapped yet
  CFStringRef title;
  Row *rows;
  size_t row_count, row_capacity;
  CGRect caret;
};

Screen *screen_create(CGFloat size) {
  static const CGFloat colors[4][4] = {{0.80, 0.90, 0.80, 1}, {1.00, 0.80, 0.30, 1}, {1.00, 0.45, 0.40, 1}, {0.50, 0.60, 0.50, 1}};
  Screen *screen = calloc(1, sizeof *screen);
  screen->font = CTFontCreateWithName(CFSTR("Menlo-Regular"), size, NULL);
  screen->bold = CTFontCreateCopyWithSymbolicTraits(screen->font, 0, NULL, kCTFontBoldTrait, kCTFontBoldTrait);
  if (!screen->bold) screen->bold = (CTFontRef)CFRetain(screen->font);
  screen->ascent = CTFontGetAscent(screen->font);
  screen->descent = CTFontGetDescent(screen->font);
  screen->row_height = ceil(screen->ascent + screen->descent + CTFontGetLeading(screen->font) + 2);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  for (int i = 0; i < 4; i++) screen->colors[i] = CGColorCreate(space, colors[i]);
  CGColorSpaceRelease(space);
  screen->lines = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
  return screen;
}

static void clear_rows(Screen *screen) {
  for (size_t i = 0; i < screen->row_count; i++) {
    CFRelease(screen->rows[i].line);
    CFRelease(screen->rows[i].text);
  }
  screen->row_count = 0;
}

void screen_free(Screen *screen) {
  clear_rows(screen);
  free(screen->rows);
  for (int i = 0; i < 4; i++) CGColorRelease(screen->colors[i]);
  CFRelease(screen->lines);
  if (screen->title) CFRelease(screen->title);
  CFRelease(screen->font);
  CFRelease(screen->bold);
  free(screen);
}

static CFAttributedStringRef styled(const Screen *screen, CFStringRef text, TetraStyle style) {
  const void *keys[] = {kCTFontAttributeName, kCTForegroundColorAttributeName};
  const void *values[] = {style == kStyleTitle ? screen->bold : screen->font, screen->colors[style]};
  CFDictionaryRef attributes = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2, &kCFTypeDictionaryKeyCallBacks,
                                                  &kCFTypeDictionaryValueCallBacks);
  CFAttributedStringRef result = CFAttributedStringCreate(kCFAllocatorDefault, text, attributes);
  CFRelease(attributes);
  return result;
}

void screen_append(Screen *screen, const char *utf8, TetraStyle style) {
  CFStringRef text = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
  if (!text) text = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingISOLatin1);
  CFAttributedStringRef line = styled(screen, text, style);
  CFArrayAppendValue(screen->lines, line);
  CFRelease(line);
  CFRelease(text);
  if (CFArrayGetCount(screen->lines) > kScrollback) CFArrayRemoveValueAtIndex(screen->lines, 0);
}

void screen_clear(Screen *screen) { CFArrayRemoveAllValues(screen->lines); }

void screen_set_title(Screen *screen, const char *utf8) {
  if (screen->title) CFRelease(screen->title);
  screen->title = CFStringCreateWithCString(kCFAllocatorDefault, utf8, kCFStringEncodingUTF8);
}

CFIndex screen_line_count(const Screen *screen) { return CFArrayGetCount(screen->lines); }
CGFloat screen_row_height(const Screen *screen) { return screen->row_height; }
CTFontRef screen_font(const Screen *screen) { return screen->font; }
CGRect screen_caret(const Screen *screen) { return screen->caret; }

static void add_row(Screen *screen, CTLineRef line, CFStringRef text, CGRect frame) {
  if (screen->row_count == screen->row_capacity) {
    screen->row_capacity = screen->row_capacity ? screen->row_capacity * 2 : 32;
    screen->rows = realloc(screen->rows, screen->row_capacity * sizeof *screen->rows);
  }
  Row *row = &screen->rows[screen->row_count++];
  row->line = (CTLineRef)CFRetain(line);
  row->text = CFRetain(text);
  row->frame = frame;
  row->baseline = CGPointMake(frame.origin.x, frame.origin.y + 1 + screen->ascent);
}

// Breaks one logical line into rows that end at y; returns the y above them.
static CGFloat wrap_above(Screen *screen, CFAttributedStringRef text, CGFloat left, CGFloat width, CGFloat y, CGFloat top) {
  CTTypesetterRef typesetter = CTTypesetterCreateWithAttributedString(text);
  CFIndex length = CFAttributedStringGetLength(text), start = 0, count = 0;
  CFRange ranges[64];
  do {
    CFIndex taken = CTTypesetterSuggestLineBreak(typesetter, start, width);
    if (taken <= 0) break;
    ranges[count++] = CFRangeMake(start, taken);
    start += taken;
  } while (start < length && count < 64);
  if (length == 0) count = 0, y -= screen->row_height;  // an empty line takes its room
  while (count-- > 0 && y - screen->row_height >= top) {
    y -= screen->row_height;
    CTLineRef line = CTTypesetterCreateLine(typesetter, ranges[count]);
    CFStringRef part = CFStringCreateWithSubstring(kCFAllocatorDefault, CFAttributedStringGetString(text), ranges[count]);
    double drawn = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    add_row(screen, line, part, CGRectMake(left, y, drawn, screen->row_height));
    CFRelease(part);
    CFRelease(line);
  }
  CFRelease(typesetter);
  return y;
}

static void draw_line(CGContextRef context, CTLineRef line, CGPoint baseline) {
  // CoreText draws upwards; the text matrix turns the glyphs over again.
  CGContextSetTextMatrix(context, CGAffineTransformMakeScale(1, -1));
  CGContextSetTextPosition(context, baseline.x, baseline.y);
  CTLineDraw(line, context);
}

static void draw_title(Screen *screen, CGContextRef context, CGRect bounds) {
  CGRect band = CGRectMake(bounds.origin.x, bounds.origin.y, bounds.size.width, kTitleHeight);
  CGFloat components[] = {0.16, 0.34, 0.24, 1, 0.08, 0.16, 0.12, 1};
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, 2);
  CGContextSaveGState(context);
  CGContextClipToRect(context, band);
  CGContextDrawLinearGradient(context, gradient, band.origin, CGPointMake(band.origin.x, CGRectGetMaxY(band)), 0);
  CGContextRestoreGState(context);
  CGGradientRelease(gradient);
  CGColorSpaceRelease(space);
  if (!screen->title) return;

  // Centred through a paragraph style, laid out by a framesetter in a flipped space.
  CTTextAlignment alignment = kCTTextAlignmentCenter;
  CTLineBreakMode mode = kCTLineBreakByTruncatingTail;
  CTParagraphStyleSetting settings[] = {{kCTParagraphStyleSpecifierAlignment, sizeof alignment, &alignment},
                                        {kCTParagraphStyleSpecifierLineBreakMode, sizeof mode, &mode}};
  CTParagraphStyleRef paragraph = CTParagraphStyleCreate(settings, 2);
  CFAttributedStringRef base = styled(screen, screen->title, kStyleTitle);
  CFMutableAttributedStringRef text = CFAttributedStringCreateMutableCopy(kCFAllocatorDefault, 0, base);
  CFAttributedStringSetAttribute(text, CFRangeMake(0, CFAttributedStringGetLength(text)), kCTParagraphStyleAttributeName, paragraph);
  CTFramesetterRef framesetter = CTFramesetterCreateWithAttributedString(text);
  CGPathRef path = CGPathCreateWithRect(CGRectMake(0, 0, band.size.width, screen->row_height), NULL);
  CTFrameRef frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, 0), path, NULL);
  CGContextSaveGState(context);
  CGContextTranslateCTM(context, band.origin.x, CGRectGetMidY(band) + screen->row_height / 2);
  CGContextScaleCTM(context, 1, -1);
  CGContextSetTextMatrix(context, CGAffineTransformIdentity);
  CTFrameDraw(frame, context);
  CGContextRestoreGState(context);
  CFRelease(frame);
  CGPathRelease(path);
  CFRelease(framesetter);
  CFRelease(text);
  CFRelease(base);
  CFRelease(paragraph);
}

void screen_draw(Screen *screen, CGContextRef context, CGRect bounds, CFStringRef input, CFIndex cursor) {
  clear_rows(screen);
  CGContextSetRGBFillColor(context, 0.05, 0.09, 0.07, 1);
  CGContextFillRect(context, bounds);
  CGFloat left = bounds.origin.x + kMargin, width = bounds.size.width - 2 * kMargin, top = bounds.origin.y + kTitleHeight + 4;

  // The prompt, on the last row. It scrolls nothing: the end is cut off.
  CFStringRef prompt = CFStringCreateWithFormat(kCFAllocatorDefault, NULL, CFSTR("> %@"), input);
  CFAttributedStringRef text = styled(screen, prompt, kStyleTitle);
  CTLineRef line = CTLineCreateWithAttributedString(text);
  CGFloat y = floor(CGRectGetMaxY(bounds) - kMargin - screen->row_height);
  add_row(screen, line, prompt, CGRectMake(left, y, CTLineGetTypographicBounds(line, NULL, NULL, NULL), screen->row_height));
  if (cursor >= 0) {
    CGFloat x = left + CTLineGetOffsetForStringIndex(line, cursor + 2, NULL);
    screen->caret = CGRectMake(floor(x), y + 1, 2, screen->row_height - 2);
    CGContextSetFillColorWithColor(context, screen->colors[kStyleTitle]);
    CGContextFillRect(context, screen->caret);
  }
  CFRelease(line);
  CFRelease(text);
  CFRelease(prompt);

  for (CFIndex i = CFArrayGetCount(screen->lines); i-- > 0 && y - screen->row_height >= top;) {
    y = wrap_above(screen, CFArrayGetValueAtIndex(screen->lines, i), left, width, y, top);
  }
  for (size_t i = 0; i < screen->row_count; i++) draw_line(context, screen->rows[i].line, screen->rows[i].baseline);
  draw_title(screen, context, bounds);
}

void screen_each_row(const Screen *screen, RowFunction function, void *context) {
  for (size_t i = screen->row_count; i-- > 0;) function(context, screen->rows[i].text, screen->rows[i].frame);
}

CFIndex screen_index_at(const Screen *screen, CFStringRef input, CGFloat x) {
  if (screen->row_count == 0) return 0;
  const Row *prompt = &screen->rows[0];
  CFIndex index = CTLineGetStringIndexForPosition(prompt->line, CGPointMake(x - prompt->frame.origin.x, 0)) - 2;
  return index < 0 ? 0 : index > CFStringGetLength(input) ? CFStringGetLength(input) : index;
}
