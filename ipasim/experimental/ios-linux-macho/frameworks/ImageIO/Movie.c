// What GIF, PNG and WebP have in common: the list of the frames, and one picture composed over the other.
#include <stdlib.h>
#include <string.h>
#include "Gif.h"

static bool covers(const ApxMovie *m, const ApxFrame *f) {
  return !f->x && !f->y && f->w >= m->width && f->h >= m->height;
}

bool ApxMovieAdd(ApxMovie *m, const ApxFrame *frame) {
  if (m->count == m->room) {
    int room = m->room ? m->room * 2 : 16;
    ApxFrame *bigger = realloc(m->frames, (size_t)room * sizeof *bigger);
    if (!bigger) return false;
    m->frames = bigger, m->room = room;
  }
  ApxFrame *f = &m->frames[m->count];
  *f = *frame;
  f->fresh = m->empty || (!f->blend && covers(m, f) && f->after != APX_RESTORE);
  f->opaque = (frame->opaque && covers(m, f)) || (m->full && (frame->opaque || f->blend));
  if (f->after == APX_KEEP) m->full = f->opaque, m->empty = false;
  if (f->after == APX_CLEAR) m->full = false, m->empty = f->fresh || covers(m, f);
  m->count++;
  return true;
}

ApxMovie *ApxMovieRead(const uint8_t *data, size_t length) {
  bool gif = length >= 13 && !memcmp(data, "GIF8", 4), png = length >= 33 && !memcmp(data, "\x89PNG\r\n\x1a\n", 8),
       webp = length >= 30 && !memcmp(data, "RIFF", 4) && !memcmp(data + 8, "WEBP", 4);
  ApxMovie *m = gif || png || webp ? calloc(1, sizeof *m) : NULL;
  if (!m) return NULL;
  m->data = data, m->length = length, m->png = png, m->webp = webp, m->loops = m->at = -1, m->empty = true;
  if (png) ApxPngScan(m);
  else if (webp) ApxWebpScan(m);
  else ApxGifScan(m);
  if (m->count && m->width > 0 && m->height > 0) return m;
  ApxMovieFree(m);
  return NULL;
}

void ApxMovieFree(ApxMovie *m) {
  if (!m) return;
  free(m->frames), free(m->canvas), free(m);
}

void ApxMovieGoOn(ApxMovie *m, ApxMovie *before) {
  if (m->canvas || m->width != before->width || m->height != before->height || before->at >= m->count) return;
  m->canvas = before->canvas, m->used = before->used, m->at = before->at;
  before->canvas = NULL, before->at = -1;
}

static int least(int a, int b) { return a < b ? a : b; }
static int most(int a, int b) { return a > b ? a : b; }
static bool nothing(ApxBox b) { return b.left >= b.right || b.top >= b.bottom; }
// The first rows of a frame, where they are on the canvas.
static ApxBox place(const ApxMovie *m, const ApxFrame *f, int rows) {
  return (ApxBox){f->x, f->y, least(f->x + f->w, m->width), least(f->y + rows, m->height)};
}
// In the unit of APX_REPLAY: a row costs something however short it is.
static size_t work(int width, int rows) { return ((size_t)width + 8) * (size_t)rows; }

// Clears a part of the canvas, or of a copy of it, as far as there is something. Returns how much work it was.
static size_t wipe(ApxMovie *m, ApxBox b, uint32_t *canvas) {
  ApxBox *u = &m->used;
  b = (ApxBox){most(b.left, u->left), most(b.top, u->top), least(b.right, u->right), least(b.bottom, u->bottom)};
  if (nothing(b)) return 0;
  for (int y = b.top; y < b.bottom; y++)
    memset(canvas + (size_t)y * m->width + b.left, 0, (size_t)(b.right - b.left) * 4);
  if (canvas == m->canvas) {
    bool wide = b.left == u->left && b.right == u->right, high = b.top == u->top && b.bottom == u->bottom;
    if (wide && b.top == u->top) u->top = b.bottom;
    else if (wide && b.bottom == u->bottom) u->bottom = b.top;
    else if (high && b.left == u->left) u->left = b.right;
    else if (high && b.right == u->right) u->right = b.left;
  }
  return work(b.right - b.left, b.bottom - b.top);
}

static int paint(const ApxMovie *m, const ApxFrame *f, uint32_t *pixels) {
  return m->png ? ApxPngFrameDraw(m, f, pixels) : m->webp ? ApxWebpFrameDraw(m, f, pixels) : ApxGifFrameDraw(m, f, pixels);
}
// Onto the canvas or a copy of it. Adds to *done how much work it was.
static int draw(ApxMovie *m, const ApxFrame *f, uint32_t *canvas, size_t *done) {
  if (!f->blend) *done += wipe(m, place(m, f, f->h), canvas);
  int rows = paint(m, f, canvas);
  if (rows > 0) *done += work(f->w, rows) * (m->png || m->webp ? 4 : 1);  // about what a pixel of each costs
  ApxBox b = place(m, f, rows < 0 ? f->h : rows), *u = &m->used;
  if (canvas != m->canvas || nothing(b)) return rows;
  if (nothing(*u)) *u = b;
  *u = (ApxBox){least(b.left, u->left), least(b.top, u->top), most(b.right, u->right), most(b.bottom, u->bottom)};
  return rows;
}

bool ApxMovieDraw(ApxMovie *m, int i, uint32_t *pixels) {
  size_t area = (size_t)m->width * m->height, done = 0;
  m->costly = false;
  if (i < 0 || i >= m->count || m->width > APX_PICTURE_SIDE || m->height > APX_PICTURE_SIDE || area > APX_PICTURE_AREA)
    return false;
  const ApxFrame *f = &m->frames[i];
  // A frame that goes away again, and one that is not all there yet, is drawn beside the canvas, which stays as it is.
  bool beside = f->after == APX_RESTORE || !f->whole;
  int rows, from = i;
  if (m->count == 1 || (beside && f->fresh)) {  // no other needs a canvas, or it needs none
    memset(pixels, 0, area * 4);
    rows = paint(m, f, pixels);
    return rows > 0 || (!rows && i);
  }
  while (!m->frames[from].fresh && from != m->at + 1) from--;
  if (!m->canvas && !(m->canvas = calloc(area, 4))) return false;
  if (m->frames[from].fresh) wipe(m, (ApxBox){0, 0, m->width, m->height}, m->canvas);
  for (; from < i; from++) {
    const ApxFrame *old = &m->frames[from];
    if (done > APX_REPLAY) return m->at = from - 1, m->costly = true, false;
    if (old->after == APX_KEEP && draw(m, old, m->canvas, &done) < 0) return m->at = -1, false;
    if (old->after == APX_CLEAR) done += wipe(m, place(m, old, old->h), m->canvas);
  }
  m->at = i - 1;
  if (beside) {
    memcpy(pixels, m->canvas, area * 4);
    rows = draw(m, f, pixels, &done);
  } else {
    rows = draw(m, f, m->canvas, &done);
    if (rows < 0) return m->at = -1, false;  // the next one starts from a clear canvas
    memcpy(pixels, m->canvas, area * 4);
    if (f->after == APX_CLEAR) wipe(m, place(m, f, f->h), m->canvas);
    m->at = i;
  }
  return rows > 0 || (!rows && i);
}
