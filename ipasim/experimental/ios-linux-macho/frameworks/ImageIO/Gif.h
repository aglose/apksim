// Files of one or more pictures, GIF, PNG and WebP. Reading one only finds out which frames there are and where they are in
// the file: a small file can hold many large ones. The pixels of a frame are made when they are asked for, composed
// over the frames before it.
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "CoreGraphics/CGCairo.h"
// What becomes of a frame's place before the next one is drawn.
typedef enum { APX_KEEP, APX_CLEAR, APX_RESTORE } ApxAfter;
typedef struct {
  double delay;     // seconds, as in the file
  size_t from, to;  // its data in the file
  int x, y, w, h;   // its place, which in a GIF may go over the edges
  int clear;        // GIF: the colour that is not drawn, or -1
  uint8_t colours;  // GIF: the bits of its own table of colours, which is before its data; 0 = the common one
  uint8_t after;    // ApxAfter
  bool interlaced, blend;
  bool whole;   // all of its data is there
  bool opaque;  // the picture has no clear pixels; before ApxMovieAdd: neither has the data
  bool fresh;   // there is nothing on the canvas before it, or nothing of that stays
} ApxFrame;
typedef struct { int left, top, right, bottom; } ApxBox;
typedef struct {
  const uint8_t *data;  // borrowed
  size_t length;
  bool png, webp, animated;
  int width, height, count, loops;  // loops: 0 = for ever, -1 = no loop count in the file
  ApxFrame *frames;
  bool colours;           // GIF: there is a common table
  uint32_t palette[256];  // straight ARGB
  // PNG: bits, 0 gray 2 RGB 3 palette 4 gray and alpha 6 RGBA, colours in the palette, the colour that is clear or -1
  int depth, kind, entries, key[3];
  bool interlaced;
  bool crushed;      // PNG: as Xcode puts it into an app: no zlib header, blue first, premultiplied
  uint32_t *canvas;  // the picture as frame `at` leaves it
  ApxBox used;       // where there may be something on it
  bool costly;       // the last ApxMovieDraw gave up as it had done APX_REPLAY
  int at, room;
  bool full, empty;  // whether the canvas after the last frame has no clear pixel, or nothing else
} ApxMovie;

// Pixels, as in runtime/gfx.c. A picture beyond that is not drawn.
enum { APX_PICTURE_SIDE = 32767, APX_PICTURE_AREA = 100 << 20 };
// What one ApxMovieDraw does at most for the frames before the one that is asked for, in pixels that a GIF draws: a few
// seconds, while a file of 100 KB can ask for minutes. Real files stay far below: it is 1000 whole frames of
// 1920 x 1080 that lie over each other, or 250 in a PNG. tests/resources.py sets a small one.
#ifndef APX_REPLAY
#define APX_REPLAY (2ul << 30)
#endif

// NULL for what is none of them, or has no frame. The data has to last as long as the movie.
ApxMovie *ApxMovieRead(const uint8_t *data, size_t length);
void ApxMovieFree(ApxMovie *movie);
// More of the same file has come: takes the canvas over from what was read of it before.
void ApxMovieGoOn(ApxMovie *movie, ApxMovie *before);
// Frame i as width x height premultiplied ARGB, with clear pixels, or those of the frames before, where data is
// missing. It costs least for one frame after the other. False when there is nothing to see, no memory for it, or, with
// `costly`, too much to draw before it: the next call goes on where this one ended.
bool ApxMovieDraw(ApxMovie *movie, int i, uint32_t *pixels);

// Where the header of a PNG has its body, whose first 8 bytes are there; 0 = nowhere. It is the first chunk, or in a
// file of Xcode's the second, after one of its own.
size_t ApxPngHeader(const uint8_t *data, size_t length);

// The chunk of that name of a WebP file, whose first 12 bytes are there.
const uint8_t *ApxWebpChunk(const uint8_t *data, size_t length, const char *name, size_t *size);

// Between Movie.c, Gif.c, Png.c and Webp.c. The last three draw over what there is. They return how many rows of the frame, from
// its first one, have all the pixels that came: 0 when there was none, and -1 when there was no memory for all of them.
void ApxGifScan(ApxMovie *movie);
void ApxPngScan(ApxMovie *movie);
void ApxWebpScan(ApxMovie *movie);
bool ApxMovieAdd(ApxMovie *movie, const ApxFrame *frame);
int ApxGifFrameDraw(const ApxMovie *movie, const ApxFrame *frame, uint32_t *canvas);
int ApxPngFrameDraw(const ApxMovie *movie, const ApxFrame *frame, uint32_t *canvas);
int ApxWebpFrameDraw(const ApxMovie *movie, const ApxFrame *frame, uint32_t *canvas);
static inline uint32_t ApxPremultiplied(uint32_t c) {
  uint32_t a = c >> 24, out = a << 24;
  if (a == 255) return c;
  for (int s = 0; s < 24; s += 8) out |= ((c >> s & 255) * a + 127) / 255 << s;
  return out;
}
static inline uint32_t ApxOver(uint32_t c, uint32_t under) {
  uint32_t left = 255 - (c >> 24), sum = 0;
  if (!left) return c;
  for (int s = 0; s < 32; s += 8) {
    uint32_t v = (c >> s & 255) + ((under >> s & 255) * left + 127) / 255;
    sum |= (v > 255 ? 255 : v) << s;
  }
  return sum;
}

// Writing: malloc'ed files, NULL when there is no memory for one or a frame is NULL.
typedef struct {
  int width, height, count, loops;
  const double *delays;  // seconds
  uint32_t *(*frame)(void *context, int i);  // malloc'ed premultiplied ARGB, asked for one after the other
  void *context;
} ApxFilm;
// At most 255 colours a frame, a pixel is there or it is not, delays in 1/100 s; loops -1 = none is written.
uint8_t *ApxGifEncode(const ApxFilm *film, size_t *length);
uint8_t *ApxPngEncode(const ApxFilm *film, size_t *length);  // an animation, delays in ms
