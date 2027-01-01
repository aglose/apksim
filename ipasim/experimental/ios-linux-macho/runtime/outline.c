// The outlines of a font that is only in memory: those inside PDF files, of which many are no files that a system could install. The kit draws
// them as paths (frameworks/CoreGraphics/CGPDFFonts.m).
#include <ft2build.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include FT_FREETYPE_H
#include FT_OUTLINE_H
#include FT_CID_H
// SYMBOLS-BEGIN
// X(apx_outlines_open) X(apx_outlines_close) X(apx_outlines_named) X(apx_outlines_coded) X(apx_outlines_of_cid) X(apx_outlines_glyph) X(apx_outlines_about)
// SYMBOLS-END

typedef struct { FT_Face face; uint8_t *bytes; FT_Int own; } Outlines;  // own: the charmap of the font's own codes, or -1
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static FT_Library ft;

Outlines *apx_outlines_open(const void *bytes, size_t n) {
  Outlines *o = calloc(1, sizeof *o);
  o->bytes = malloc(n ? n : 1);
  memcpy(o->bytes, bytes, n);
  pthread_mutex_lock(&lock);
  int bad = (!ft && FT_Init_FreeType(&ft)) || FT_New_Memory_Face(ft, o->bytes, (FT_Long)n, 0, &o->face);
  pthread_mutex_unlock(&lock);
  if (bad) {
    free(o->bytes);
    free(o);
    return NULL;
  }
  o->own = -1;
  for (int i = 0; i < o->face->num_charmaps; i++)
    if (o->face->charmaps[i]->encoding == FT_ENCODING_ADOBE_CUSTOM || (o->own < 0 && o->face->charmaps[i]->encoding == FT_ENCODING_ADOBE_STANDARD)) o->own = i;
  return o;
}
void apx_outlines_close(Outlines *o) {
  if (!o) return;
  pthread_mutex_lock(&lock);
  FT_Done_Face(o->face);
  pthread_mutex_unlock(&lock);
  free(o->bytes);
  free(o);
}
// The units of an em, the number of glyphs, and whether it is a TrueType font, and a CFF font by CID.
void apx_outlines_about(Outlines *o, int out[4], double heights[2]) {
  double em = o->face->units_per_EM ? o->face->units_per_EM : 1000;
  out[0] = (int)em;
  out[1] = (int)o->face->num_glyphs;
  out[2] = FT_IS_SFNT(o->face) && !FT_HAS_GLYPH_NAMES(o->face) ? 1 : FT_IS_SFNT(o->face) ? 2 : 0;
  out[3] = FT_IS_CID_KEYED(o->face) ? 1 : 0;
  heights[0] = o->face->ascender / em;
  heights[1] = o->face->descender / em;
}
int apx_outlines_named(Outlines *o, const char *name) {
  if (!FT_HAS_GLYPH_NAMES(o->face)) return 0;
  pthread_mutex_lock(&lock);
  int g = (int)FT_Get_Name_Index(o->face, name);
  pthread_mutex_unlock(&lock);
  return g;
}
// By the character map of a platform and encoding; platform -1: the font's own codes (a Type 1 or CFF font's). 0 if there is none.
int apx_outlines_coded(Outlines *o, int platform, int encoding, uint32_t code) {
  int g = 0;
  pthread_mutex_lock(&lock);
  for (int i = 0; !g && i < o->face->num_charmaps; i++) {
    FT_CharMap m = o->face->charmaps[i];
    if (platform < 0 ? i != o->own : m->platform_id != platform || m->encoding_id != encoding) continue;
    if (!FT_Set_Charmap(o->face, m)) g = (int)FT_Get_Char_Index(o->face, code);
  }
  pthread_mutex_unlock(&lock);
  return g;
}
// In a font by CID the glyph of one; FreeType's own numbers are the places in the file. O(log n) for what it keeps, so the kit asks once for each.
int apx_outlines_of_cid(Outlines *o, uint32_t cid) {
  if (!FT_IS_SFNT(o->face)) return (int)cid;  // a bare CFF file is asked by them: FT_Load_Glyph's documentation
  int found = -1;
  pthread_mutex_lock(&lock);
  FT_UInt is = 0;
  // Most have them in order, with some left out
  long lo = 0, hi = o->face->num_glyphs - 1;
  while (found < 0 && lo <= hi) {
    long mid = (lo + hi) / 2;
    if (FT_Get_CID_From_Glyph_Index(o->face, (FT_UInt)mid, &is)) break;
    if (is == cid) found = (int)mid;
    else if (is < cid) lo = mid + 1;
    else hi = mid - 1;
  }
  for (long i = 0; found < 0 && i < o->face->num_glyphs; i++)
    if (!FT_Get_CID_From_Glyph_Index(o->face, (FT_UInt)i, &is) && is == cid) found = (int)i;
  pthread_mutex_unlock(&lock);
  return found < 0 ? 0 : found;
}

typedef struct { void (*put)(void *, int, const double *); void *to; double em; int open; } Pen;
static void pass(Pen *p, int op, int n, const FT_Vector *a, const FT_Vector *b, const FT_Vector *c) {
  const FT_Vector *v[3] = {a, b, c};
  double out[6] = {0};
  for (int i = 0; i < n; i++) out[i * 2] = v[i]->x / p->em, out[i * 2 + 1] = v[i]->y / p->em;
  p->put(p->to, op, out);
}
static int move_to(const FT_Vector *a, void *u) {
  Pen *p = u;
  if (p->open) pass(p, 4, 0, NULL, NULL, NULL);
  p->open = 1;
  pass(p, 0, 1, a, NULL, NULL);
  return 0;
}
static int line_to(const FT_Vector *a, void *u) { pass(u, 1, 1, a, NULL, NULL); return 0; }
static int conic_to(const FT_Vector *a, const FT_Vector *b, void *u) { pass(u, 2, 2, a, b, NULL); return 0; }
static int cubic_to(const FT_Vector *a, const FT_Vector *b, const FT_Vector *c, void *u) { pass(u, 3, 3, a, b, c); return 0; }
// Its path for a size of 1 with y up, by CGPathElementType, and its advance; -1 if there is no such glyph.
double apx_outlines_glyph(Outlines *o, int glyph, void (*put)(void *, int, const double *), void *to) {
  static const FT_Outline_Funcs funcs = {move_to, line_to, conic_to, cubic_to, 0, 0};
  // Not FT_LOAD_NO_SCALE: with the two matrices of some fonts by CID that gives whole numbers of thousands of an em, which are all 0
  enum { EM = 1024 };
  double advance = -1;
  Pen pen = {put, to, EM * 64, 0};
  pthread_mutex_lock(&lock);
  if (!FT_Set_Char_Size(o->face, EM * 64, EM * 64, 72, 72) && !FT_Load_Glyph(o->face, (FT_UInt)glyph, FT_LOAD_NO_HINTING | FT_LOAD_NO_BITMAP)) {
    advance = o->face->glyph->linearHoriAdvance / 65536.0 / EM;
    if (put && o->face->glyph->format == FT_GLYPH_FORMAT_OUTLINE) {
      FT_Outline_Decompose(&o->face->glyph->outline, &funcs, &pen);
      if (pen.open) pass(&pen, 4, 0, NULL, NULL, NULL);
    }
  }
  pthread_mutex_unlock(&lock);
  return advance;
}
