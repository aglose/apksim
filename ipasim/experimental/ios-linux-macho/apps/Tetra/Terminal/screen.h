// The scrollback and how it is drawn: CoreText lines on a character grid, in C.
#ifndef TETRA_SCREEN_H
#define TETRA_SCREEN_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreText/CoreText.h>
#include "engine.h"

typedef struct Screen Screen;

Screen *screen_create(CGFloat font_size);
void screen_free(Screen *screen);
void screen_append(Screen *screen, const char *utf8, TetraStyle style);
void screen_clear(Screen *screen);
void screen_set_title(Screen *screen, const char *utf8);
CFIndex screen_line_count(const Screen *screen);
CGFloat screen_row_height(const Screen *screen);
CTFontRef screen_font(const Screen *screen);

// Draws what fits into bounds, the newest lines at the bottom above the prompt, in a context whose origin is top left.
// input is the text being typed, cursor its caret in UTF-16 units, or -1 for none.
void screen_draw(Screen *screen, CGContextRef context, CGRect bounds, CFStringRef input, CFIndex cursor);

// The rows of the last drawing, from the top: their text and where they are.
typedef void (*RowFunction)(void *context, CFStringRef text, CGRect frame);
void screen_each_row(const Screen *screen, RowFunction function, void *context);
CGRect screen_caret(const Screen *screen);
CFIndex screen_index_at(const Screen *screen, CFStringRef input, CGFloat x);  // the caret for a touch on the prompt
#endif
