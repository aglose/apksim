// Text and images for the frameworks (apx.h "Text" and "Images"): FreeType measures, cairo draws, cairo/libpng, zlib
// and libjpeg decode and encode.
//
// The system font is Inter, sized and spaced to stand in for San Francisco: scaled so that its capitals are as tall as
// SF Pro's, and tracked per size as SF Pro is. Widths of ordinary labels come out within about 1% of iOS, so text wraps
// and truncates where it does on a device.
#include "apx.h"

#include <cairo-ft.h>
#include <cairo.h>
#include <dirent.h>
#include <ft2build.h>
#include <harfbuzz/hb-ft.h>
#include <harfbuzz/hb-ot.h>
#include <math.h>
#include <pthread.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <zlib.h>
#include FT_FREETYPE_H
#include FT_ADVANCES_H
#include FT_TRUETYPE_TABLES_H
#include FT_TRUETYPE_TAGS_H
#include FT_MULTIPLE_MASTERS_H
// After stdio.h, which it needs.
#include <jpeglib.h>
#include <png.h>

// Drawing text as an outline (stroked text, clipping to text) and which font has a character are not part of apx.h's
// first contract.
// SYMBOLS-BEGIN
// X(apx_text_path) X(apx_font_has) X(apx_font_fallback)
// X(apx_font_glyph) X(apx_font_glyph_count) X(apx_glyph_advance) X(apx_glyph_out)
// SYMBOLS-END
void apx_text_path(void *cr, ApxFont *font, double size, const uint16_t *text, size_t n, double x, double baseline);
int apx_font_has(ApxFont *font, uint32_t c);
int apx_font_glyph(ApxFont *font, uint32_t c);
int apx_font_glyph_count(ApxFont *font, int *units);
double apx_glyph_advance(ApxFont *font, double size, int glyph);
void apx_glyph_out(void *cr, ApxFont *font, double size, int glyph, double x, double baseline, int path);
int apx_font_fallback(ApxFont *font, const uint16_t *text, size_t n, char *name, size_t room);

// One lock for FreeType, the font index and the glyph caches. cairo draws from faces of its own (see cairo_face).
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static FT_Library ft;

// ---- Font files ----

typedef struct {
  char *path, *family;
  char *vary;  // NULL, or the values of a variable font's axes, "wght=350,wdth=80": each set of values is a file of its own here
  int face_index;
  int weight, italic, mono, color, symbol;
  int opened;  // family and the rest are known
  int failed;
  FT_Face face;               // for measuring
  uint8_t *gsub;              // its GSUB table, once an emoji sequence was looked for
  size_t gsub_len;
  int gsub_known;
  hb_font_t *shaper;  // immutable, sized in font units
  cairo_font_face_t *cairo;   // for drawing, over a face of its own
  cairo_font_options_t *options;  // for drawing it with `vary`; NULL: the same as all others
} File;

static File *files;
static int file_count, file_cap, scanned;

static int is_font_name(const char *name) {
  const char *dot = strrchr(name, '.');
  return dot &&
         (!strcasecmp(dot, ".ttf") || !strcasecmp(dot, ".otf") || !strcasecmp(dot, ".ttc") || !strcasecmp(dot, ".otc"));
}

static int add_file(const char *path, int face_index, const char *vary) {
  for (int i = 0; i < file_count; i++)
    if (files[i].face_index == face_index && !strcmp(files[i].path, path) && !strcmp(files[i].vary ? files[i].vary : "", vary ? vary : "")) return i;
  if (file_count == file_cap) {
    file_cap = file_cap ? file_cap * 2 : 128;
    files = realloc(files, file_cap * sizeof *files);
    if (!files) abort();
  }
  files[file_count] = (File){.path = strdup(path), .face_index = face_index, .vary = vary ? strdup(vary) : NULL};
  return file_count++;
}

static void scan_dir(const char *dir, int depth) {
  DIR *d = opendir(dir);
  if (!d) return;
  struct dirent *e;
  while ((e = readdir(d)) && file_count < 4000) {
    if (e->d_name[0] == '.') continue;
    char path[4096];
    if (snprintf(path, sizeof path, "%s/%s", dir, e->d_name) >= (int)sizeof path) continue;
    struct stat st;
    if (stat(path, &st)) continue;
    if (S_ISDIR(st.st_mode)) {
      if (depth < 8) scan_dir(path, depth + 1);
    } else if (is_font_name(e->d_name)) {
      add_file(path, 0, NULL);
    }
  }
  closedir(d);
}

static int by_path(const void *a, const void *b) { return strcmp(((const File *)a)->path, ((const File *)b)->path); }

static void scan_fonts(void) {
  if (scanned) return;
  scanned = 1;
  if (!ft && FT_Init_FreeType(&ft)) {
    apx_log("gfx: FreeType failed to start");
    return;
  }
  const char *dir = apx_param("fontsDir");
  if (dir) scan_dir(dir, 0);
  int own = file_count;
  scan_dir("/usr/share/fonts", 0);
  scan_dir("/usr/local/share/fonts", 0);
  // readdir's order differs between machines; fallback must not. fontsDir stays first.
  qsort(files, own, sizeof *files, by_path);
  qsort(files + own, file_count - own, sizeof *files, by_path);
  if (!file_count) apx_log("gfx: no font files found in fontsDir or /usr/share/fonts: text will be boxes");
}

// Sets the axes of a face to `vary`; axes it does not name keep their default values.
static void set_axes(FT_Face face, const char *vary) {
  FT_MM_Var *var = NULL;
  if (!vary || FT_Get_MM_Var(face, &var)) return;
  FT_Fixed *at = calloc(var->num_axis + 1, sizeof *at);
  if (!at) abort();
  for (FT_UInt i = 0; i < var->num_axis; i++) at[i] = var->axis[i].def;
  for (const char *p = vary; p && strlen(p) > 5; p = strchr(p, ','), p = p ? p + 1 : NULL)
    for (FT_UInt i = 0; i < var->num_axis; i++)
      if (var->axis[i].tag == FT_MAKE_TAG(p[0], p[1], p[2], p[3])) at[i] = (FT_Fixed)(atof(p + 5) * 65536);
  FT_Set_Var_Design_Coordinates(face, var->num_axis, at);
  free(at);
  FT_Done_MM_Var(ft, var);
}

static void describe(File *f) {
  if (f->opened) return;
  f->opened = 1;
  if (!ft || FT_New_Face(ft, f->path, f->face_index, &f->face)) {
    f->face = NULL;
    f->failed = 1;
    return;
  }
  set_axes(f->face, f->vary);
  FT_Select_Charmap(f->face, FT_ENCODING_UNICODE);
  f->family = strdup(f->face->family_name ? f->face->family_name : "");
  f->italic = (f->face->style_flags & FT_STYLE_FLAG_ITALIC) != 0;
  f->mono = FT_IS_FIXED_WIDTH(f->face) != 0;
  f->color = FT_HAS_COLOR(f->face) != 0;
  f->symbol = f->color || strcasestr(f->family, "emoji") || strcasestr(f->family, "symbol");
  TT_OS2 *os2 = FT_Get_Sfnt_Table(f->face, FT_SFNT_OS2);
  f->weight = os2 && os2->usWeightClass >= 100 && os2->usWeightClass <= 1000 ? os2->usWeightClass
              : (f->face->style_flags & FT_STYLE_FLAG_BOLD)                  ? 700
                                                                             : 400;
}

static cairo_font_options_t *font_options(void) {
  static cairo_font_options_t *options;
  if (!options) {
    cairo_font_options_t *o = cairo_font_options_create();
    cairo_font_options_set_antialias(o, CAIRO_ANTIALIAS_GRAY);
    cairo_font_options_set_hint_style(o, CAIRO_HINT_STYLE_NONE);
    cairo_font_options_set_hint_metrics(o, CAIRO_HINT_METRICS_OFF);
    options = o;
  }
  return options;
}

static FT_Face face_of(int i) {
  describe(&files[i]);
  return files[i].face;
}

static cairo_font_face_t *cairo_face(int i) {
  File *f = &files[i];
  if (f->cairo || f->failed) return f->cairo;
  FT_Face face;
  if (!ft || FT_New_Face(ft, f->path, f->face_index, &face)) {
    f->failed = 1;
    return NULL;
  }
  if (f->vary) {  // cairo sets the axes itself each time, to what the options say
    set_axes(face, f->vary);
    f->options = cairo_font_options_copy(font_options());
    cairo_font_options_set_variations(f->options, f->vary);
  }
  // The face lives as long as the process: cairo's scaled fonts keep using it after every reference we could drop.
  f->cairo = cairo_ft_font_face_create_for_ft_face(face, FT_LOAD_NO_HINTING);
  return f->cairo;
}

static const char *base_name(const char *path) {
  const char *slash = strrchr(path, '/');
  return slash ? slash + 1 : path;
}

static int file_named(const char *name) {
  for (int i = 0; i < file_count; i++)
    if (!strcasecmp(base_name(files[i].path), name)) return i;
  return -1;
}

// The best file of a family: right slant first, then the nearest weight.
static int file_in_family(const char *family, int weight, int italic) {
  int best = -1, best_score = 1 << 30;
  for (int i = 0; i < file_count; i++) {
    describe(&files[i]);
    if (files[i].failed || files[i].vary || strcasecmp(files[i].family, family)) continue;
    int score = abs(files[i].weight - weight) + (files[i].italic != italic ? 5000 : 0);
    if (score < best_score) best = i, best_score = score;
  }
  return best;
}

// ---- Fonts ----

enum { KIND_PLAIN, KIND_SYSTEM, KIND_MONO };
#define SF_ASCENT 0.9521484375
#define SF_DESCENT 0.2412109375
#define SF_CAP 0.70458984375
#define SF_X 0.5263671875
#define SF_MONO_ADVANCE 0.6181640625

typedef struct {
  uint32_t key;    // code point + 1, and the emoji-presentation bit; 0 = free
  int16_t file;    // -1: no font has it
  uint16_t gid;
  float advance;   // em of the face, unscaled
  float left, right;  // ink, em
} Glyph;

struct ApxFont {
  char *family;
  int weight, italic, kind, tabular, is_inter;
  int primary, display;  // file indexes; display: the cut for 20 pt and up, or -1
  double scale;          // glyph size per point of font size
  double cap, x;         // of the primary face, em
  double digit;          // widest digit, em
  int slant;             // italic asked for, upright file
  double stretch;        // of the width of its own files' glyphs: a condensed or expanded cut that there is no file for
  hb_feature_t *features;  // OpenType's, that the text is shaped with
  int feature_count;
  struct ApxFont *next;
  Glyph *glyphs[2];      // for primary and display
  int cap_[2], used_[2];
};

static ApxFont *fonts;

static double glyph_top(FT_Face face, uint32_t ch) {
  FT_UInt gid = FT_Get_Char_Index(face, ch);
  if (!gid || FT_Load_Glyph(face, gid, FT_LOAD_NO_SCALE | FT_LOAD_NO_BITMAP)) return 0;
  return (double)face->glyph->metrics.horiBearingY / (face->units_per_EM ? face->units_per_EM : 1000);
}

static int any_sans(int weight, int italic) {
  static const char *const names[] = {"Inter", "DejaVu Sans", "Liberation Sans", "Noto Sans", "FreeSans"};
  for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
    int f = file_in_family(names[i], weight, italic);
    if (f >= 0) return f;
  }
  for (int i = 0; i < file_count; i++) {
    describe(&files[i]);
    if (!files[i].failed && !files[i].symbol) return i;
  }
  return -1;
}

static int inter(const char *cut, int weight, int italic) {
  static const char *const names[] = {"Thin",     "ExtraLight", "Light",     "Regular", "Medium",
                                      "SemiBold", "Bold",       "ExtraBold", "Black"};
  int step = (weight + 50) / 100 - 1;
  step = step < 0 ? 0 : step > 8 ? 8 : step;
  char name[64];
  if (italic && step == 3)
    snprintf(name, sizeof name, "%s-Italic.otf", cut);
  else
    snprintf(name, sizeof name, "%s-%s%s.otf", cut, names[step], italic ? "Italic" : "");
  int f = file_named(name);
  if (f < 0) {
    strcpy(strrchr(name, '.'), ".ttf");
    f = file_named(name);
  }
  return f;
}

// What stands after a newline in a font's name: "stretch=0.84 vary=wght=350,wdth=80 feature=zero=1 feature=...". The rest is the family.
static char *take_options(ApxFont *f, const char *family) {
  char *name = strdup(family), *at = strchr(name, '\n'), *vary = NULL;
  if (at) *at++ = 0;
  for (char *next; at && *at; at = next) {
    next = at + strcspn(at, " ");
    if (*next) *next++ = 0;
    if (!strncmp(at, "stretch=", 8)) f->stretch = fmin(fmax(atof(at + 8), 0.25), 4);
    if (!strncmp(at, "vary=", 5)) vary = at + 5;
    if (!strncmp(at, "feature=", 8) && f->feature_count < 64) {
      if (!f->features && !(f->features = calloc(64, sizeof *f->features))) abort();
      f->feature_count += hb_feature_from_string(at + 8, -1, &f->features[f->feature_count]) != 0;
    }
  }
  // Behind the name's own end, where the caller finds it.
  size_t n = strlen(name), v = vary ? strlen(vary) : 0;
  char *out = calloc(n + v + 2, 1);
  if (!out) abort();
  memcpy(out, name, n);
  if (v) memcpy(out + n + 1, vary, v);
  free(name);
  return out;
}

ApxFont *apx_font(const char *family, int weight, int italic) {
  if (!family) family = "system";
  weight = weight < 100 ? 100 : weight > 1000 ? 1000 : weight;
  italic = italic != 0;
  pthread_mutex_lock(&lock);
  for (ApxFont *f = fonts; f; f = f->next)
    if (f->weight == weight && f->italic == italic && !strcmp(f->family, family)) {
      pthread_mutex_unlock(&lock);
      return f;
    }
  scan_fonts();
  ApxFont *f = calloc(1, sizeof *f);
  if (!f) abort();
  f->family = strdup(family);
  f->weight = weight;
  f->italic = italic;
  f->display = -1;
  f->primary = -1;
  f->scale = f->stretch = 1;
  double fixed = 0;
  char *plain = take_options(f, family);
  const char *vary = plain + strlen(plain) + 1;
  family = plain;
  if (!strcmp(family, "system") || !strcmp(family, "system-tabular")) {
    f->kind = KIND_SYSTEM;
    f->tabular = family[6] != 0;
    f->primary = inter("Inter", weight, italic);
    f->display = inter("InterDisplay", weight, italic);
    f->is_inter = f->primary >= 0;
  } else if (!strcmp(family, "monospace")) {
    static const char *const names[] = {"DejaVu Sans Mono", "Liberation Mono", "Noto Sans Mono"};
    f->kind = KIND_MONO;
    for (int i = 0; i < 3 && f->primary < 0; i++) f->primary = file_in_family(names[i], weight, italic);
  } else if (family[0] == '/') {
    // A font file of the app's own (UIAppFonts); "path#2" is the third face of a collection.
    char *path = strdup(family), *hash = strrchr(path, '#');
    int index = 0;
    if (hash) *hash = 0, index = atoi(hash + 1);
    int before = file_count, i = add_file(path, index, *vary ? vary : NULL);
    if (face_of(i))
      f->primary = i;
    else if (i == before)
      file_count--, free(files[i].path), free(files[i].vary);
    free(path);
  } else if (!strncmp(family, "Courier", 7)) {
    // Texts laid out in columns count on its advance, 1229/2048 em.
    static const char *const names[] = {"Courier New", "Liberation Mono", "Cousine", "DejaVu Sans Mono"};
    for (int i = 0; i < 4 && f->primary < 0; i++) f->primary = file_in_family(names[i], weight, italic);
    fixed = 1229 / 2048.0;
  } else {
    f->primary = file_in_family(family, weight, italic);
  }
  if (f->primary < 0) f->primary = any_sans(weight, italic);
  FT_Face face = f->primary >= 0 ? face_of(f->primary) : NULL;
  if (face) {
    f->slant = italic && !files[f->primary].italic;
    TT_OS2 *os2 = FT_Get_Sfnt_Table(face, FT_SFNT_OS2);
    double em = face->units_per_EM ? face->units_per_EM : 1000;
    f->cap = os2 && os2->version != 0xFFFF && os2->version >= 2 && os2->sCapHeight > 0 ? os2->sCapHeight / em
                                                                                       : glyph_top(face, 'H');
    f->x = os2 && os2->version != 0xFFFF && os2->version >= 2 && os2->sxHeight > 0 ? os2->sxHeight / em
                                                                                   : glyph_top(face, 'x');
    if (f->kind != KIND_PLAIN && f->cap > 0.3) f->scale = SF_CAP / f->cap;
    for (int c = '0'; c <= '9'; c++) {
      FT_Fixed adv;
      if (!FT_Get_Advance(face, FT_Get_Char_Index(face, c), FT_LOAD_NO_SCALE, &adv))
        f->digit = fmax(f->digit, adv / em);
    }
    if (fixed > 0 && FT_IS_FIXED_WIDTH(face) && f->digit > 0) f->scale = fixed / f->digit;
  }
  free(plain);
  f->next = fonts;
  fonts = f;
  pthread_mutex_unlock(&lock);
  return f;
}

void *apx_font_table(ApxFont *f, uint32_t tag, size_t *size) {
  void *all = NULL;
  *size = 0;
  pthread_mutex_lock(&lock);
  FT_Face face = f && f->primary >= 0 ? face_of(f->primary) : NULL;
  FT_ULong count = 0, length = 0;
  if (face && tag && !FT_Load_Sfnt_Table(face, tag, 0, NULL, &length) && (all = malloc(length + 1))) {
    if (FT_Load_Sfnt_Table(face, tag, 0, all, &length)) free(all), all = NULL;
    else *size = length;
  } else if (face && !tag && !FT_Sfnt_Table_Info(face, 0, NULL, &count) && (all = calloc(count + 1, 4))) {
    for (FT_ULong i = 0, each; i < count; i++, *size += 4)
      if (FT_Sfnt_Table_Info(face, (FT_UInt)i, &each, &length)) break; else ((uint32_t *)all)[i] = (uint32_t)each;
  }
  pthread_mutex_unlock(&lock);
  return all;
}

void apx_font_metrics(ApxFont *f, double size, double out[5]) {
  double ascent = SF_ASCENT, descent = SF_DESCENT, leading = 0, cap = SF_CAP, x = SF_X;
  if (f && f->kind == KIND_PLAIN) {
    pthread_mutex_lock(&lock);
    FT_Face face = f->primary >= 0 ? face_of(f->primary) : NULL;
    if (face && face->units_per_EM) {
      double em = face->units_per_EM;
      ascent = face->ascender / em;
      descent = -face->descender / em;
      TT_HoriHeader *hhea = FT_Get_Sfnt_Table(face, FT_SFNT_HHEA);
      leading = hhea && hhea->Line_Gap > 0 ? hhea->Line_Gap / em : 0;
      cap = f->cap;
      x = f->x;
    }
    pthread_mutex_unlock(&lock);
  }
  out[0] = ascent * size;
  out[1] = descent * size;
  out[2] = leading * size;
  out[3] = cap * size;
  out[4] = x * size;
}

// ---- Characters to glyphs ----

// SF Pro's spacing per size, relative to scaled Inter (em): fallback when Inter is absent.
static double sf_tracking(double size) {
  static const float t[][2] = {{6, .0653f},      {7, .0582f},  {8, .0516f},  {9, .0442f},  {10, .0373f}, {11, .0308f},
                               {12, .0253f},     {13, .0191f}, {14, .0146f}, {15, .0100f}, {16, .0059f}, {17, 0},
                               {19.99f, .0016f}, {20, .0400f}, {22, .0340f}, {24, .0270f}, {26, .0200f}, {28, .0136f},
                               {34, .0120f},     {40, .0100f}, {48, .0080f}, {64, 0}};
  enum { N = sizeof t / sizeof *t };
  if (size <= t[0][0]) return t[0][1];
  for (int i = 1; i < N; i++)
    if (size < t[i][0]) return t[i - 1][1] + (t[i][1] - t[i - 1][1]) * (size - t[i - 1][0]) / (t[i][0] - t[i - 1][0]);
  return t[N - 1][1];
}

#include "SystemFontWidths.inc.h"

static int no_font_fit(void) {
  static int state = -1;
  if (state < 0) state = getenv("APKSIM_NO_FONT_FIT") != NULL;
  return state;
}

static double sf_spacing_at(double size, int weight, int is_digit) {
  enum { N = sizeof sf_spacing_table / sizeof *sf_spacing_table };
  const SfSpacingRow *a = &sf_spacing_table[0], *end = &sf_spacing_table[N - 1];
  while (a < end && a[1].size <= size) a++;
  const SfSpacingRow *b = a < end ? a + 1 : a;
  if (a->size < 20 && b->size >= 20) b = a;  // never blend across text/display cut at 20 pt
  double u = b == a ? 0 : fmin(1, fmax(0, (size - a->size) / (b->size - a->size)));
  double w = fmin(3.0, fmax(0.0, (weight - 400.0) / 100.0));
  int i = (int)w;
  if (i >= 3) i = 2;
  double f = w - i;
  double va = a->em[i][is_digit] + (a->em[i + 1][is_digit] - a->em[i][is_digit]) * f;
  double vb = b->em[i][is_digit] + (b->em[i + 1][is_digit] - b->em[i][is_digit]) * f;
  return va + (vb - va) * u;
}

static double sf_equal_digit_at(double size, int weight) {
  enum { N = sizeof sf_equal_digits / sizeof *sf_equal_digits };
  const SfDigitRow *a = &sf_equal_digits[0], *end = &sf_equal_digits[N - 1];
  while (a < end && a[1].size <= size) a++;
  const SfDigitRow *b = a < end ? a + 1 : a;
  if (a->size < 20 && b->size >= 20) b = a;
  double u = b == a ? 0 : fmin(1, fmax(0, (size - a->size) / (b->size - a->size)));
  double w = fmin(3.0, fmax(0.0, (weight - 400.0) / 100.0));
  int i = (int)w;
  if (i >= 3) i = 2;
  double f = w - i;
  double va = a->em[i] + (a->em[i + 1] - a->em[i]) * f;
  double vb = b->em[i] + (b->em[i + 1] - b->em[i]) * f;
  return va + (vb - va) * u;
}

static int sf_char_delta(uint32_t c, int cut) {
  if (c < 128) return sf_letter_delta[c][cut];
  // Map common accented Latin-1 letters to their ASCII base.
  static const char latin1[64] =
      "AAAAAAACEEEEIIII"
      "DNOOOOOxOUUUUYTs"
      "aaaaaaaceeeeiiii"
      "onooooo/ouuuuyty";
  if (c >= 0xC0 && c <= 0xFF && c != 0xD7 && c != 0xF7 && c != 0xDF && c != 0xDE && c != 0xFE)
    return sf_letter_delta[(unsigned char)latin1[c - 0xC0]][cut];
  return 0;
}

static int is_mark(uint32_t c) {
  return (c >= 0x300 && c <= 0x36F) || (c >= 0x483 && c <= 0x489) || (c >= 0x591 && c <= 0x5BD) || c == 0x5BF ||
         c == 0x5C1 || c == 0x5C2 || c == 0x5C4 || c == 0x5C5 || c == 0x5C7 || (c >= 0x610 && c <= 0x61A) ||
         (c >= 0x64B && c <= 0x65F) || c == 0x670 || (c >= 0x6D6 && c <= 0x6DC) || (c >= 0x6DF && c <= 0x6E4) ||
         c == 0x6E7 || c == 0x6E8 || (c >= 0x6EA && c <= 0x6ED) || (c >= 0x1AB0 && c <= 0x1AFF) || (c >= 0x1DC0 && c <= 0x1DFF) ||
         (c >= 0x20D0 && c <= 0x20FF) || (c >= 0xFE20 && c <= 0xFE2F) || c == 0xE31 || (c >= 0xE34 && c <= 0xE3A) ||
         (c >= 0xE47 && c <= 0xE4E);
}

static int is_arabic(uint32_t c) {
  return (c >= 0x600 && c <= 0x6FF) || (c >= 0x750 && c <= 0x77F) || (c >= 0xFB50 && c <= 0xFDFF) ||
         (c >= 0xFE70 && c <= 0xFEFE);
}
// The Arabic of DejaVu Sans is taller than a line in San Francisco: an alef with hamza would lose its hamza in labels.
#define ARABIC_SCALE 0.93

// Characters that take no space and show nothing.
static int is_invisible(uint32_t c) {
  return c < 0x20 || (c >= 0x7F && c < 0xA0) || c == 0xAD || (c >= 0x200B && c <= 0x200F) ||
         (c >= 0x2028 && c <= 0x202E) || (c >= 0x2060 && c <= 0x206F) || (c >= 0xFE00 && c <= 0xFE0F) || c == 0xFEFF ||
         c == 0xFFFC || (c >= 0xE0000 && c <= 0xE0FFF);
}

// Emoji unless a text-style selector follows (Unicode's Emoji_Presentation).
static int is_emoji(uint32_t c) {
  static const uint16_t bmp[][2] = {
      {0x231A, 0x231B}, {0x23E9, 0x23EC}, {0x23F0, 0x23F0}, {0x23F3, 0x23F3}, {0x25FD, 0x25FE}, {0x2614, 0x2615},
      {0x2648, 0x2653}, {0x267F, 0x267F}, {0x2693, 0x2693}, {0x26A1, 0x26A1}, {0x26AA, 0x26AB}, {0x26BD, 0x26BE},
      {0x26C4, 0x26C5}, {0x26CE, 0x26CE}, {0x26D4, 0x26D4}, {0x26EA, 0x26EA}, {0x26F2, 0x26F3}, {0x26F5, 0x26F5},
      {0x26FA, 0x26FA}, {0x26FD, 0x26FD}, {0x2705, 0x2705}, {0x270A, 0x270B}, {0x2728, 0x2728}, {0x274C, 0x274C},
      {0x274E, 0x274E}, {0x2753, 0x2755}, {0x2757, 0x2757}, {0x2795, 0x2797}, {0x27B0, 0x27B0}, {0x27BF, 0x27BF},
      {0x2B1B, 0x2B1C}, {0x2B50, 0x2B50}, {0x2B55, 0x2B55}};
  if (c >= 0x1F1E6 && c <= 0x1FAFF) return 1;
  if (c == 0x1F004 || c == 0x1F0CF || c == 0x1F18E || (c >= 0x1F191 && c <= 0x1F19A)) return 1;
  if (c < 0x231A || c > 0x2B55) return 0;
  for (size_t i = 0; i < sizeof bmp / sizeof *bmp; i++)
    if (c >= bmp[i][0] && c <= bmp[i][1]) return 1;
  return 0;
}

static int has_glyph(int file, uint32_t c) {
  FT_Face face = file >= 0 ? face_of(file) : NULL;
  return face && FT_Get_Char_Index(face, c) != 0;
}

static int fallback_file(ApxFont *f, uint32_t c, int emoji) {
  int first = -1;
  if (emoji)
    for (int i = 0; i < file_count; i++) {
      describe(&files[i]);
      if (files[i].symbol && !files[i].vary && has_glyph(i, c)) {
        if (files[i].color) return i;
        if (first < 0) first = i;
      }
    }
  if (first >= 0) return first;
  if (f->kind == KIND_MONO) {
    first = file_in_family("DejaVu Sans Mono", f->weight, f->italic);
    if (has_glyph(first, c)) return first;
  }
  if (c >= 0x0590) {
    // Prefer script-specific Noto faces (CJK SC before JP, Indic, Thai, Arabic, Hebrew) over DejaVu Sans when installed.
    static const char *const noto[] = {
        "Noto Sans CJK SC", "Noto Sans CJK JP", "Noto Sans Arabic", "Noto Sans Hebrew", "Noto Looped Thai",
        "Noto Sans Thai", "Noto Sans Devanagari", "Noto Sans Bengali", "Noto Sans Gujarati", "Noto Sans Gurmukhi",
        "Noto Sans Kannada", "Noto Sans Khmer", "Noto Sans Lao", "Noto Sans Malayalam", "Noto Sans Myanmar",
        "Noto Sans Oriya", "Noto Sans Sinhala", "Noto Sans Tamil", "Noto Sans Telugu", "Noto Serif Tibetan",
        "Noto Sans",
    };
    for (size_t i = 0; i < sizeof noto / sizeof *noto; i++) {
      first = file_in_family(noto[i], f->weight, f->italic);
      if (has_glyph(first, c)) return first;
    }
  }
  first = file_in_family("DejaVu Sans", f->weight, f->italic);
  if (has_glyph(first, c)) return first;
  // Anything that has it, upright regular text faces before the rest.
  int best = -1, best_score = 1 << 30;
  for (int i = 0; i < file_count; i++) {
    describe(&files[i]);
    if (files[i].failed || files[i].vary || !has_glyph(i, c)) continue;
    int score = abs(files[i].weight - f->weight) + (files[i].italic != f->italic ? 1000 : 0) +
                (files[i].mono ? 200 : 0) + (files[i].symbol ? 100 : 0);
    if (score < best_score) best = i, best_score = score;
  }
  return best;
}

// ---- Emoji sequences ----
// A font has the picture for a flag, a family or a skin tone as a ligature: glyphs that one other glyph stands for
// (GSUB lookup type 4, also behind an extension, type 7). Its numbers are not trusted: outside the table is 0.

static size_t u16(const File *f, size_t at) {
  return at < f->gsub_len && f->gsub_len - at >= 2 ? (size_t)f->gsub[at] << 8 | f->gsub[at + 1] : 0;
}

static int covered(const File *f, size_t at, int gid) {  // the glyph's index in a coverage table, or -1
  int n = (int)u16(f, at + 2);
  for (int i = 0; i < n; i++)
    if (u16(f, at) == 1) {
      if ((int)u16(f, at + 4 + 2 * i) == gid) return i;
    } else {
      int first = (int)u16(f, at + 4 + 6 * i), last = (int)u16(f, at + 6 + 6 * i);
      if (gid >= first && gid <= last) return (int)u16(f, at + 8 + 6 * i) + gid - first;
    }
  return -1;
}

static int ligature(File *f, const int *gids, int n) {  // 0: the font has none
  if (!f->gsub_known) {
    f->gsub_known = 1;
    FT_ULong len = 0;
    if (!FT_Load_Sfnt_Table(f->face, TTAG_GSUB, 0, NULL, &len) && len && (f->gsub = malloc(len)) &&
        !FT_Load_Sfnt_Table(f->face, TTAG_GSUB, 0, f->gsub, &len))
      f->gsub_len = len;
  }
  size_t list = u16(f, 8);
  for (size_t l = 0; l < u16(f, list); l++) {
    size_t lookup = list + u16(f, list + 2 + 2 * l);
    for (size_t s = 0; s < u16(f, lookup + 4); s++) {
      size_t sub = lookup + u16(f, lookup + 6 + 2 * s), type = u16(f, lookup);
      if (type == 7) {
        type = u16(f, sub + 2);
        sub += u16(f, sub + 4) << 16 | u16(f, sub + 6);
      }
      int at = type == 4 && u16(f, sub) == 1 ? covered(f, sub + u16(f, sub + 2), gids[0]) : -1;
      if (at < 0 || (size_t)at >= u16(f, sub + 4)) continue;
      size_t set = sub + u16(f, sub + 6 + 2 * at);
      for (size_t i = 0; i < u16(f, set); i++) {
        size_t lig = set + u16(f, set + 2 + 2 * i);
        int k = 1;
        if (u16(f, lig + 2) != (size_t)n) continue;
        while (k < n && (int)u16(f, lig + 2 + 2 * k) == gids[k]) k++;
        if (k == n) return (int)u16(f, lig);
      }
    }
  }
  return 0;
}

static uint32_t next_char(const uint16_t *text, size_t n, size_t *i) {
  uint32_t c = text[(*i)++];
  if (c >= 0xD800 && c < 0xDC00 && *i < n && text[*i] >= 0xDC00 && text[*i] < 0xE000)
    return 0x10000 + ((c - 0xD800) << 10) + (text[(*i)++] - 0xDC00);
  return c >= 0xD800 && c < 0xE000 ? 0xFFFD : c;
}
static uint32_t peek(const uint16_t *text, size_t n, size_t i) { return i < n ? next_char(text, n, &i) : 0; }
static int is_regional(uint32_t c) { return c >= 0x1F1E6 && c <= 0x1F1FF; }
static int is_tone(uint32_t c) { return c >= 0x1F3FB && c <= 0x1F3FF; }

static int shows_as_emoji(uint32_t c, uint32_t next) {
  return (is_emoji(c) && next != 0xFE0E) || next == 0xFE0F || (c >= 0x2600 && c < 0x2800 && is_tone(next));
}

#define SEQUENCE 16
// The characters that show as one picture with the emoji `c`, which ends before *i: a pair of regional indicators; or
// an emoji with its skin tone, keycap or tags, and those joined to it by U+200D. Moves *i behind them. Selectors are
// left out, as fonts leave them out.
static int sequence(const uint16_t *text, size_t n, uint32_t c, size_t *i, uint32_t out[SEQUENCE]) {
  int count = 0;
  out[count++] = c;
  if (is_regional(c)) {
    if (is_regional(peek(text, n, *i))) out[count++] = next_char(text, n, i);
    return count;
  }
  while (*i < n) {
    c = peek(text, n, *i);
    if (c != 0x200D && c != 0xFE0F && c != 0x20E3 && !is_tone(c) && !(c >= 0xE0020 && c <= 0xE007F)) break;
    next_char(text, n, i);
    if (c != 0xFE0F && count < SEQUENCE) out[count++] = c;
    if (c != 0x200D || peek(text, n, *i) < 0x2190) continue;  // it joins no letters to an emoji
    c = next_char(text, n, i);
    if (count < SEQUENCE) out[count++] = c;
  }
  return count;
}

static Glyph *find_slot(Glyph *table, int cap, uint32_t key) {
  uint32_t i = (key * 2654435761u) & (cap - 1);
  while (table[i].key && table[i].key != key) i = (i + 1) & (cap - 1);
  return &table[i];
}

static void measure(Glyph *g, FT_Face face, FT_UInt gid, int mark) {
  double em = face->units_per_EM ? face->units_per_EM : 1000;
  FT_Fixed adv;
  if (FT_IS_SCALABLE(face) && !FT_Get_Advance(face, gid, FT_LOAD_NO_SCALE, &adv)) {
    g->advance = adv / em;
    g->right = g->advance;
    if (mark && !FT_Load_Glyph(face, gid, FT_LOAD_NO_SCALE | FT_LOAD_NO_BITMAP)) {
      g->left = face->glyph->metrics.horiBearingX / em;
      g->right = g->left + face->glyph->metrics.width / em;
    }
  } else if (face->num_fixed_sizes > 0 && !FT_Select_Size(face, 0) && !FT_Load_Glyph(face, gid, FT_LOAD_COLOR)) {
    // Bitmap-only colour fonts: advance of the first strike per its pixel size.
    g->advance = face->glyph->advance.x / 64.0 / fmax(1, face->size->metrics.y_ppem);
    g->right = g->advance;
  } else {
    g->advance = 1.2f;
  }
  g->gid = gid;
}

// `whole`: 0, or the glyph of a file (file << 16 | glyph) that stands for a sequence beginning with c.
static const Glyph *glyph_for(ApxFont *f, int cut, uint32_t c, int emoji, uint32_t whole) {
  if (!f->glyphs[cut]) {
    f->cap_[cut] = 256;
    f->glyphs[cut] = calloc(256, sizeof(Glyph));
    if (!f->glyphs[cut]) abort();
  }
  uint32_t key = whole ? whole | 0x80000000u : (c + 1) | (emoji ? 0x1000000u : 0);
  Glyph *g = find_slot(f->glyphs[cut], f->cap_[cut], key);
  if (g->key) return g;
  if (f->used_[cut] * 4 >= f->cap_[cut] * 3) {
    int cap = f->cap_[cut] * 2;
    Glyph *bigger = calloc(cap, sizeof(Glyph));
    if (!bigger) abort();
    for (int i = 0; i < f->cap_[cut]; i++)
      if (f->glyphs[cut][i].key) *find_slot(bigger, cap, f->glyphs[cut][i].key) = f->glyphs[cut][i];
    free(f->glyphs[cut]);
    f->glyphs[cut] = bigger;
    f->cap_[cut] = cap;
    g = find_slot(bigger, cap, key);
  }
  int own = cut ? f->display : f->primary, file = whole ? (int)(whole >> 16) : own;
  if (!whole && (emoji || !has_glyph(own, c))) {
    file = fallback_file(f, c, emoji);
    if (file < 0 && has_glyph(own, c)) file = own;
  }
  *g = (Glyph){.key = key, .file = -1, .advance = 0.6f, .right = 0.6f};
  f->used_[cut]++;
  FT_Face face = file >= 0 ? face_of(file) : NULL;
  if (!face) return g;
  measure(g, face, whole ? whole & 0xFFFF : FT_Get_Char_Index(face, c), !whole && is_mark(c));
  g->file = file;
  return g;
}

// The picture for a sequence, or for as much of its beginning as the font has one for: *n becomes how much.
static const Glyph *glyph_for_sequence(ApxFont *f, int cut, const uint32_t *chars, int *n) {
  const Glyph *g = glyph_for(f, cut, chars[0], 1, 0);
  int gids[SEQUENCE], file = g->file;
  FT_Face face = *n > 1 && file >= 0 && file < 0x8000 ? face_of(file) : NULL;
  for (int i = 0; face && i < *n; i++) gids[i] = (int)FT_Get_Char_Index(face, chars[i]);
  for (; *n > 1; --*n) {
    int one = face ? ligature(&files[file], gids, *n) : 0;
    if (one) return glyph_for(f, cut, chars[0], 1, (uint32_t)file << 16 | (uint32_t)one);
  }
  return g;
}

typedef struct {
  double x, y, advance;
  size_t at;       // UTF-16 index
  int file, gid;   // file -1: a box
  double size, stretch;  // of the glyph, in user space; stretch: 0 is 1
  uint32_t ch;
  // For drawing, looked up under the lock: another thread may find one more font file, which moves the list of them.
  cairo_font_face_t *face;
  const cairo_font_options_t *options;
  int upright;     // slant it when the font is to be italic
} Placed;

// Arabic arrives in visual order from Bidi.c. These scripts arrive in logical order.
// Keep Latin tracking and emoji sequences on their existing paths.
static int needs_shaping(uint32_t c) {
  return (c >= 0x900 && c <= 0x109f) || (c >= 0x1780 && c <= 0x17ff) ||
         (c >= 0xa9e0 && c <= 0xa9ff) || (c >= 0xaa60 && c <= 0xaa7f);
}

static int is_own(ApxFont *f, int file) { return file >= 0 && (file == f->primary || file == f->display); }

// What a font with features shapes: letters, numbers and marks of its own file, but for what other code here places.
static int takes_features(int file, uint32_t c, uint32_t next) {
  return c < 0x10000 && !is_invisible(c) && !is_arabic(c) && !needs_shaping(c) && !shows_as_emoji(c, next) && has_glyph(file, c);
}

// One font and script per run. HarfBuzz may split a single vowel into multiple
// glyphs. Keep their UTF-16 cluster together for wrapping and caret movement.
// track: 0, or what is added after each glyph of a run with the font's features.
static size_t place_run(ApxFont *f, int file, double size, double track, int featured, const uint16_t *text, size_t n, size_t at,
                        size_t *end, Placed **out, Placed *local, size_t count, size_t *capacity, double *x) {
  FT_Face face = face_of(file);
  if (!face || !face->units_per_EM) return 0;
  hb_unicode_funcs_t *unicode = hb_unicode_funcs_get_default();
  hb_script_t script = hb_unicode_script(unicode, text[at]);
  size_t to = at + 1;
  while (featured && to < n && to - at < 65536 && takes_features(file, text[to], to + 1 < n ? text[to + 1] : 0)) {
    hb_script_t one = hb_unicode_script(unicode, text[to]);
    int any = one == HB_SCRIPT_COMMON || one == HB_SCRIPT_INHERITED;
    if (script == HB_SCRIPT_COMMON || script == HB_SCRIPT_INHERITED) script = one;
    else if (!any && one != script) break;
    to++;
  }
  while (!featured && to < n && to - at < 65536) {
    uint16_t c = text[to];
    if (c != 0x200c && c != 0x200d && (!needs_shaping(c) || hb_unicode_script(unicode, c) != script || !has_glyph(file, c))) break;
    to++;
  }
  if (!files[file].shaper) {
    hb_face_t *hf = hb_ft_face_create_referenced(face);
    files[file].shaper = hb_font_create(hf);
    hb_face_destroy(hf);
    hb_ot_font_set_funcs(files[file].shaper);
    hb_variation_t axes[16];
    unsigned set = 0;
    for (const char *p = files[file].vary; p && set < 16; p = strchr(p, ','), p = p ? p + 1 : NULL)
      set += hb_variation_from_string(p, (int)strcspn(p, ","), &axes[set]) != 0;
    if (set) hb_font_set_variations(files[file].shaper, axes, set);
    hb_font_make_immutable(files[file].shaper);
  }
  hb_buffer_t *buf = hb_buffer_create();
  hb_buffer_add_utf16(buf, text + at, (int)(to - at), 0, (int)(to - at));
  hb_buffer_set_script(buf, script);
  hb_buffer_set_direction(buf, HB_DIRECTION_LTR);
  // Without features text is not kerned here, nor are its letters joined: it stays so but for what is asked for.
  hb_feature_t features[68] = {{HB_TAG('k', 'e', 'r', 'n'), 0, 0, -1}, {HB_TAG('l', 'i', 'g', 'a'), 0, 0, -1}, {HB_TAG('c', 'l', 'i', 'g'), 0, 0, -1},
                               {HB_TAG('c', 'a', 'l', 't'), 0, 0, -1}};
  if (f->feature_count) memcpy(features + 4, f->features, (size_t)f->feature_count * sizeof *features);
  int skip = featured ? 0 : 4;
  hb_shape(files[file].shaper, buf, features + skip, (unsigned)(4 - skip + (is_own(f, file) ? f->feature_count : 0)));
  unsigned len = 0;
  hb_glyph_info_t *info = hb_buffer_get_glyph_infos(buf, &len);
  hb_glyph_position_t *pos = hb_buffer_get_glyph_positions(buf, NULL);
  if (!hb_buffer_allocation_successful(buf) || !len || len > 16 * (to - at)) {
    hb_buffer_destroy(buf);
    return 0;
  }
  // Reserve space for the rest of the line as well, which still needs at most
  // one slot per code unit until the next shaped run.
  size_t needed = count + len + (n - to);
  if (needed > *capacity) {
    *capacity = needed + needed / 2;
    Placed *more = reallocarray(*out == local ? NULL : *out, *capacity, sizeof(Placed));
    if (!more) abort();
    if (*out == local) memcpy(more, local, count * sizeof(Placed));
    *out = more;
  }
  double scale = size / face->units_per_EM, stretch = is_own(f, file) ? f->stretch : 1, wide = scale * stretch;
  for (unsigned k = 0; k < len; k++) {
    Placed *p = &(*out)[count + k];
    *p = (Placed){.file = file, .gid = info[k].codepoint, .size = size, .stretch = stretch, .at = at + info[k].cluster,
                  .x = *x + pos[k].x_offset * wide, .y = -pos[k].y_offset * scale, .advance = pos[k].x_advance * wide};
    if (pos[k].x_advance > 0) p->advance += track;
    if (featured && f->kind == KIND_MONO && pos[k].x_advance > 0) {
      double want = SF_MONO_ADVANCE * size / f->scale * stretch;
      p->x += (want - p->advance) / 2;
      p->advance = want;
    }
    *x += p->advance;
  }
  *end = to;
  hb_buffer_destroy(buf);
  return len;
}

// Places text on one line. May grow the caller's buffer.
static size_t shape(ApxFont *f, double size, const uint16_t *text, size_t n, Placed **buffer, Placed *local, double *width) {
  Placed *out = *buffer;
  size_t capacity = n;
  size_t count = 0;
  double x = 0;
  int cut = f->display >= 0 && size >= 20 ? 1 : 0;
  int fit = f->is_inter && !no_font_fit();
  double gsize = size * f->scale;
  double track = f->kind == KIND_SYSTEM ? (fit ? sf_spacing_at(size, f->weight, 0) * size : f->is_inter ? 0 : sf_tracking(size) * size) : 0;
  int prev = -1;   // the glyph a combining mark goes on
  double prev_track = 0;
  for (size_t i = 0; i < n;) {
    size_t at = i;
    uint32_t c = next_char(text, n, &i);
    if (is_invisible(c)) continue;
    int emoji = shows_as_emoji(c, peek(text, n, i));
    uint32_t chars[SEQUENCE];
    int many = emoji ? sequence(text, n, c, &i, chars) : 1, shown = many;
    const Glyph *g = emoji ? glyph_for_sequence(f, cut, chars, &shown) : glyph_for(f, cut, c, 0, 0);
    if (needs_shaping(c) && g->file >= 0 && !emoji) {
      size_t made = place_run(f, g->file, gsize, 0, 0, text, n, at, &i, buffer, local, count, &capacity, &x);
      if (made) {
        out = *buffer;
        count += made;
        prev = -1;
        continue;
      }
    }
    if (f->feature_count && !emoji && is_own(f, g->file) && takes_features(g->file, c, peek(text, n, i))) {
      size_t made = place_run(f, g->file, gsize, track, 1, text, n, at, &i, buffer, local, count, &capacity, &x);
      if (made) {
        out = *buffer;
        count += made;
        prev = (int)count - 1;  // for a mark that only another font has
        prev_track = track;
        continue;
      }
    }
    double stretch = is_own(f, g->file) ? f->stretch : 1;
    Placed *p = &out[count];
    *p = (Placed){.at = at, .file = g->file, .gid = g->gid, .size = g->file < 0 ? size : gsize, .stretch = stretch, .ch = c};
    int arabic = is_arabic(c);
    double spacing = arabic ? 0 : track;  // its letters touch
    if (arabic && g->file >= 0 && g->file != f->primary && files[g->file].family &&
        strstr(files[g->file].family, "DejaVu")) p->size *= ARABIC_SCALE;
    if (is_mark(c)) {
      double w = (g->right - g->left) * p->size * stretch, left = g->left * p->size * stretch;
      if (prev >= 0)
        p->x = out[prev].x + (out[prev].advance - prev_track) / 2 - w / 2 - left;
      else
        p->x = x - left;
      count++;
      continue;
    }
    p->x = x;
    p->advance = g->advance * p->size * stretch;
    if (f->kind == KIND_MONO && g->file == f->primary) {
      double want = SF_MONO_ADVANCE * size * stretch;
      p->x += (want - p->advance) / 2;
      p->advance = want;
    } else if (f->tabular && c >= '0' && c <= '9') {
      double want = fit ? sf_equal_digit_at(size, f->weight) * size * stretch : f->digit * p->size * stretch;
      p->x += (want - p->advance) / 2;
      p->advance = fit ? want : want + spacing;
    } else if (fit && !arabic && is_own(f, g->file)) {
      double sp = sf_spacing_at(size, f->weight, c >= '0' && c <= '9') * size * stretch;
      double adj = sf_char_delta(c, cut) * 0.001 * size * stretch;
      p->advance = fmax(0, p->advance + adj + sp);
      spacing = sp;
    } else {
      p->advance += spacing;
    }
    prev = count++;
    prev_track = spacing;
    for (int k = shown; k < many; k++) {
      // No picture for all of it: the rest beside it, the letters of an unknown flag for one. It stays one character.
      if (!is_emoji(chars[k]) || is_tone(chars[k])) continue;
      const Glyph *rest = glyph_for(f, cut, chars[k], 1, 0);
      out[count++] = (Placed){.x = x + p->advance, .at = at + k, .file = rest->file, .gid = rest->gid, .size = p->size};
      p->advance += rest->advance * p->size + spacing;
    }
    x += p->advance;
  }
  *width = x;
  return count;
}

// Whether the font's own file has a character.
int apx_font_has(ApxFont *f, uint32_t c) {
  pthread_mutex_lock(&lock);
  int has = f && has_glyph(f->primary, c);
  pthread_mutex_unlock(&lock);
  return has;
}

// ---- Glyphs by the numbers of the font's own file, for Core Text ----
// Apps that shape text themselves take the numbers from its tables. Both cuts of the system font number their glyphs alike.
static int cut_of(ApxFont *f, double size) {
  if (!f || f->primary < 0) return -1;
  return f->display >= 0 && size >= 20 && face_of(f->display)->num_glyphs == face_of(f->primary)->num_glyphs ? f->display : f->primary;
}

int apx_font_glyph(ApxFont *f, uint32_t c) {
  pthread_mutex_lock(&lock);
  FT_Face face = f && f->primary >= 0 ? face_of(f->primary) : NULL;
  int gid = face ? (int)FT_Get_Char_Index(face, c) : 0;
  pthread_mutex_unlock(&lock);
  return gid;
}

int apx_font_glyph_count(ApxFont *f, int *units) {  // and the units per em
  pthread_mutex_lock(&lock);
  FT_Face face = f && f->primary >= 0 ? face_of(f->primary) : NULL;
  int n = face ? (int)face->num_glyphs : 0;
  if (units) *units = face && face->units_per_EM ? face->units_per_EM : 1000;
  pthread_mutex_unlock(&lock);
  return n;
}

// The advance; *x: how far to the right of its place it is drawn.
static double glyph_advance(ApxFont *f, double size, int gid, double *x) {
  int file = cut_of(f, size);
  FT_Face face = file >= 0 ? face_of(file) : NULL;
  *x = 0;
  if (!face || gid < 0 || gid >= face->num_glyphs || !(size > 0)) return 0;
  Glyph g = {0};
  measure(&g, face, (FT_UInt)gid, 0);
  double w = g.advance * size * f->scale * f->stretch, want = w;
  int fit = f->is_inter && !no_font_fit();
  if (f->kind == KIND_MONO) want = SF_MONO_ADVANCE * size * f->stretch;
  int is_tab_digit = 0;
  for (uint32_t c = '0'; f->tabular && c <= '9'; c++)
    if ((int)FT_Get_Char_Index(face, c) == gid) {
      want = fit ? sf_equal_digit_at(size, f->weight) * size * f->stretch : f->digit * size * f->scale * f->stretch;
      is_tab_digit = 1;
    }
  *x = (want - w) / 2;
  if (f->kind == KIND_SYSTEM && w > 0) {
    if (fit) return is_tab_digit ? want : want + sf_spacing_at(size, f->weight, 0) * size * f->stretch;
    return f->is_inter ? want : want + sf_tracking(size) * size;
  }
  return want;
}
double apx_glyph_advance(ApxFont *f, double size, int gid) {
  double x;
  pthread_mutex_lock(&lock);
  double w = glyph_advance(f, size, gid, &x);
  pthread_mutex_unlock(&lock);
  return w;
}

void apx_glyph_out(void *context, ApxFont *f, double size, int gid, double x, double baseline, int path) {
  cairo_t *cr = context;
  if (!cr || !f || !(size > 0) || !isfinite(x) || !isfinite(baseline)) return;
  double right;
  pthread_mutex_lock(&lock);
  int file = cut_of(f, size);
  cairo_font_face_t *face = file >= 0 && gid >= 0 && gid < face_of(file)->num_glyphs ? cairo_face(file) : NULL;
  int slant = face && f->slant && !files[file].italic && !files[file].color;
  glyph_advance(f, size, gid, &right);
  const cairo_font_options_t *options = face && files[file].options ? files[file].options : font_options();
  pthread_mutex_unlock(&lock);
  if (!face) return;
  cairo_save(cr);
  cairo_set_font_options(cr, options);
  cairo_matrix_t m;
  cairo_matrix_init_scale(&m, size * f->scale * f->stretch, size * f->scale);
  if (slant) m.xy = -0.21 * size * f->scale;
  cairo_set_font_face(cr, face);
  cairo_set_font_matrix(cr, &m);
  cairo_glyph_t one = {(unsigned long)gid, x + right, baseline};
  if (path) cairo_glyph_path(cr, &one, 1);
  else cairo_show_glyphs(cr, &one, 1);
  cairo_restore(cr);  // which keeps the path
}

// The font that shows the first of the characters that f itself does not show, as a family for apx_font. 0 when f shows
// them all, or no other does.
int apx_font_fallback(ApxFont *f, const uint16_t *text, size_t n, char *name, size_t room) {
  int found = 0;
  pthread_mutex_lock(&lock);
  for (size_t i = 0; f && i < n && !found;) {
    uint32_t c = next_char(text, n, &i);
    int file = is_invisible(c) ? -1 : glyph_for(f, 0, c, shows_as_emoji(c, peek(text, n, i)), 0)->file;
    if (file >= 0 && file != f->primary)
      found = snprintf(name, room, "%s#%d", files[file].path, files[file].face_index) < (int)room;  // never one with `vary`
  }
  pthread_mutex_unlock(&lock);
  return found;
}

#define STACK_GLYPHS 128

double apx_text_width(ApxFont *f, double size, const uint16_t *text, size_t n, double *advances) {
  if (!f || !n || !(size > 0)) {
    if (advances) memset(advances, 0, n * sizeof *advances);
    return 0;
  }
  Placed local[STACK_GLYPHS], *placed = n <= STACK_GLYPHS ? local : malloc(n * sizeof *placed);
  if (!placed) abort();
  double width;
  pthread_mutex_lock(&lock);
  size_t count = shape(f, size, text, n, &placed, local, &width);
  pthread_mutex_unlock(&lock);
  if (advances) {
    memset(advances, 0, n * sizeof *advances);
    for (size_t i = 0; i < count; i++) advances[placed[i].at] += placed[i].advance;
  }
  if (placed != local) free(placed);
  return width;
}

static void box(cairo_t *cr, double size, double x, double baseline) {
  double w = size * 0.6, line = fmax(size / 20, 0.5), inset = size * 0.06;
  cairo_new_path(cr);
  cairo_rectangle(cr, x + inset, baseline - size * 0.7, w - 2 * inset, size * 0.7);
  cairo_rectangle(cr, x + inset + line, baseline - size * 0.7 + line, w - 2 * inset - 2 * line, size * 0.7 - 2 * line);
}

static void text_out(cairo_t *cr, ApxFont *f, double size, const uint16_t *text, size_t n, double x, double baseline,
                     int path) {
  if (!cr || !f || !n || !(size > 0) || !isfinite(x) || !isfinite(baseline)) return;
  Placed local[STACK_GLYPHS], *placed = n <= STACK_GLYPHS ? local : malloc(n * sizeof *placed);
  cairo_glyph_t run[STACK_GLYPHS];
  if (!placed) abort();
  double width;
  pthread_mutex_lock(&lock);
  size_t count = shape(f, size, text, n, &placed, local, &width);
  for (size_t i = 0; i < count; i++)
    if (placed[i].file >= 0) {
      const File *from = &files[placed[i].file];
      placed[i].upright = !from->italic && !from->color;
      if (!(placed[i].face = cairo_face(placed[i].file))) placed[i].file = -1;
      placed[i].options = files[placed[i].file < 0 ? 0 : placed[i].file].options;
    }
  cairo_font_options_t *options = font_options();
  pthread_mutex_unlock(&lock);

  cairo_save(cr);
  if (!path) cairo_new_path(cr);
  cairo_set_font_options(cr, options);
  for (size_t i = 0; i < count;) {
    if (!placed[i].face) {
      if (path) {
        cairo_rectangle(cr, x + placed[i].x, baseline - size * 0.7, size * 0.5, size * 0.7);
      } else {
        cairo_fill_rule_t rule = cairo_get_fill_rule(cr);
        box(cr, size, x + placed[i].x, baseline);
        cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
        cairo_fill(cr);
        cairo_set_fill_rule(cr, rule);
      }
      i++;
      continue;
    }
    const Placed *first = &placed[i];
    int file = first->file, k = 0;
    double gsize = first->size, stretch = first->stretch > 0 ? first->stretch : 1;  // of the whole file
    for (; i < count && k < STACK_GLYPHS && placed[i].file == file && placed[i].size == gsize; i++, k++)
      run[k] = (cairo_glyph_t){placed[i].gid, x + placed[i].x, baseline + placed[i].y};
    cairo_matrix_t m;
    cairo_matrix_init_scale(&m, gsize * stretch, gsize);
    cairo_set_font_options(cr, first->options ? first->options : options);
    if (f->slant && first->upright) m.xy = -0.21 * gsize;
    cairo_set_font_face(cr, first->face);
    cairo_set_font_matrix(cr, &m);
    if (path)
      cairo_glyph_path(cr, run, k);
    else
      cairo_show_glyphs(cr, run, k);
  }
  if (!path) {
    cairo_new_path(cr);
    cairo_restore(cr);
  } else {
    // Keep the path, which cairo_restore does (the path is not part of the saved state).
    cairo_restore(cr);
  }
  if (placed != local) free(placed);
}

void apx_text_draw(void *cr, ApxFont *f, double size, const uint16_t *text, size_t n, double x, double baseline) {
  text_out(cr, f, size, text, n, x, baseline, 0);
}

void apx_text_path(void *cr, ApxFont *f, double size, const uint16_t *text, size_t n, double x, double baseline) {
  text_out(cr, f, size, text, n, x, baseline, 1);
}

// ---- Images ----

// Beyond this an image is refused rather than decoded: a few bytes can claim any size.
#define MAX_PIXELS (100u << 20)
#define MAX_SIDE 32767

static int size_ok(uint32_t w, uint32_t h) {
  if (!w || !h) return 0;
  if (w <= MAX_SIDE && h <= MAX_SIDE && (uint64_t)w * h <= MAX_PIXELS) return 1;
  apx_gap("image: a side of more than 32767 pixels, or more than 100 million of them");  // as ImageIO.m says it
  return 0;
}

static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }

typedef struct { const uint8_t *at, *end; } Reader;

static cairo_status_t read_bytes(void *ctx, unsigned char *out, unsigned n) {
  Reader *r = ctx;
  if ((size_t)(r->end - r->at) < n) return CAIRO_STATUS_READ_ERROR;
  memcpy(out, r->at, n);
  r->at += n;
  return CAIRO_STATUS_SUCCESS;
}

static cairo_surface_t *to_argb(cairo_surface_t *s) {
  if (cairo_surface_status(s)) {
    cairo_surface_destroy(s);
    return NULL;
  }
  cairo_format_t format = cairo_image_surface_get_format(s);
  if (format == CAIRO_FORMAT_ARGB32) return s;
  int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
  cairo_surface_t *out = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  cairo_t *cr = cairo_create(out);
  cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_set_source_surface(cr, s, 0, 0);
  cairo_paint(cr);
  int bad = cairo_status(cr);
  cairo_destroy(cr);
  cairo_surface_destroy(s);
  if (bad) {
    cairo_surface_destroy(out);
    return NULL;
  }
  return out;
}

static uint8_t paeth(int a, int b, int c) {
  int p = a + b - c, pa = abs(p - a), pb = abs(p - b), pc = abs(p - c);
  return pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
}

static int unfilter(uint8_t *row, const uint8_t *above, size_t n, int bpp, int filter) {
  for (size_t i = 0; i < n; i++) {
    int a = i >= (size_t)bpp ? row[i - bpp] : 0, b = above ? above[i] : 0,
        c = above && i >= (size_t)bpp ? above[i - bpp] : 0;
    switch (filter) {
      case 0: return 1;
      case 1: row[i] += a; break;
      case 2: row[i] += b; break;
      case 3: row[i] += (a + b) / 2; break;
      case 4: row[i] += paeth(a, b, c); break;
      default: return 0;
    }
  }
  return 1;
}

// The PNGs Xcode puts in an app ("pngcrush -iphone"): a CgBI chunk first, deflate data without its zlib wrapper, and
// for 8-bit colour the channels as BGR(A), already premultiplied. No standard decoder reads them.
static cairo_surface_t *decode_cgbi(const uint8_t *bytes, size_t len) {
  uint32_t w = 0, h = 0;
  int depth = 0, type = 0, interlace = 0;
  z_stream z = {0};
  uint8_t *raw = NULL;
  size_t raw_len = 0;
  int started = 0, ended = 0;
  cairo_surface_t *surface = NULL;
  for (size_t at = 8; at + 12 <= len && !ended;) {
    uint32_t n = be32(bytes + at);
    const uint8_t *tag = bytes + at + 4, *data = bytes + at + 8;
    if (n > len - at - 12) break;
    if (!memcmp(tag, "IHDR", 4) && n >= 13 && !raw) {
      w = be32(data), h = be32(data + 4), depth = data[8], type = data[9], interlace = data[12];
      if (!size_ok(w, h)) return NULL;
      if (depth != 8 || (type != 2 && type != 6) || interlace > 1) {
        apx_gap("image: CgBI PNG that is not 8-bit RGB(A)");
        return NULL;
      }
      // Interlaced: seven passes, whose rows add at most h filter bytes each time over.
      raw_len = ((size_t)w * (type == 6 ? 4 : 3) + 1) * h + (interlace ? (size_t)h * 2 + 16 : 0) +
                (interlace ? 16u * 4 * 7 : 0);
      raw = calloc(1, raw_len);
      if (!raw || inflateInit2(&z, -15) != Z_OK) goto done;
      started = 1;
      z.next_out = raw;
      z.avail_out = raw_len > UINT32_MAX ? UINT32_MAX : raw_len;
    } else if (!memcmp(tag, "IDAT", 4) && raw) {
      z.next_in = (Bytef *)data;
      z.avail_in = n;
      int rc = inflate(&z, Z_NO_FLUSH);
      if (rc != Z_OK && rc != Z_STREAM_END && rc != Z_BUF_ERROR) goto done;
    } else if (!memcmp(tag, "IEND", 4)) {
      ended = 1;
    }
    at += 12 + (size_t)n;
  }
  // As cairo gives nothing for a PNG that is cut off: frameworks/ImageIO/Png.c then draws all the rows that came.
  if (!raw || !z.total_out || !ended) goto done;
  surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
  if (cairo_surface_status(surface)) {
    cairo_surface_destroy(surface);
    surface = NULL;
    goto done;
  }
  uint8_t *out = cairo_image_surface_get_data(surface);
  int stride = cairo_image_surface_get_stride(surface), bpp = type == 6 ? 4 : 3;
  static const uint8_t x0[] = {0, 4, 0, 2, 0, 1, 0}, y0[] = {0, 0, 4, 0, 2, 0, 1}, dx[] = {8, 8, 4, 4, 2, 2, 1},
                       dy[] = {8, 8, 8, 4, 4, 2, 2};
  uint8_t *in = raw, *end = raw + z.total_out;
  for (int pass = 0; pass < (interlace ? 7 : 1); pass++) {
    uint32_t sx = interlace ? x0[pass] : 0, sy = interlace ? y0[pass] : 0, ix = interlace ? dx[pass] : 1,
             iy = interlace ? dy[pass] : 1;
    if (sx >= w || sy >= h) continue;
    size_t row = (size_t)((w - sx + ix - 1) / ix) * bpp;
    const uint8_t *above = NULL;
    for (uint32_t y = sy; y < h; y += iy) {
      if ((size_t)(end - in) < row + 1 || !unfilter(in + 1, above, row, bpp, in[0]))
        goto drawn;  // damaged: keep what there is
      above = in + 1;
      const uint8_t *p = in + 1;
      for (uint32_t x = sx; x < w; x += ix, p += bpp) {
        uint8_t *q = out + (size_t)y * stride + (size_t)x * 4;
        uint8_t a = bpp == 4 ? p[3] : 255;
        // cairo requires colour <= alpha in premultiplied pixels.
        q[0] = p[0] < a ? p[0] : a, q[1] = p[1] < a ? p[1] : a, q[2] = p[2] < a ? p[2] : a, q[3] = a;
      }
      in += row + 1;
    }
  }
drawn:
  cairo_surface_mark_dirty(surface);
done:
  if (started) inflateEnd(&z);
  free(raw);
  return surface;
}

static cairo_surface_t *decode_png(const uint8_t *bytes, size_t len) {
  if (len < 33) return NULL;
  if (!memcmp(bytes + 12, "CgBI", 4)) return decode_cgbi(bytes, len);
  if (memcmp(bytes + 12, "IHDR", 4) || !size_ok(be32(bytes + 16), be32(bytes + 20))) return NULL;
  Reader r = {bytes, bytes + len};
  return to_argb(cairo_image_surface_create_from_png_stream(read_bytes, &r));
}

static void png_from(png_structp png, png_bytep out, size_t n) {
  if (read_bytes(png_get_io_ptr(png), out, (unsigned)n)) png_error(png, "cut short");
}
static void png_quiet(png_structp png, png_const_charp message) { (void)png, (void)message; }
int apx_png_straight(const uint8_t *bytes, size_t len, uint8_t *rgba, size_t w, size_t h) {
  if (len < 33 || memcmp(bytes, "\x89PNG\r\n\x1a\n", 8) || memcmp(bytes + 12, "IHDR", 4)) return 0;
  png_structp png = png_create_read_struct(PNG_LIBPNG_VER_STRING, NULL, NULL, png_quiet);
  png_infop info = png ? png_create_info_struct(png) : NULL;
  uint8_t **volatile rows = info ? malloc(h * sizeof *rows) : NULL;
  volatile int ok = 0;
  Reader r = {bytes, bytes + len};
  if (rows && !setjmp(png_jmpbuf(png))) {
    png_set_read_fn(png, &r, png_from);
    png_read_info(png, info);
    if (png_get_image_width(png, info) == w && png_get_image_height(png, info) == h) {
      png_set_expand(png);  // palettes, few bits and a transparent colour
      png_set_strip_16(png);
      png_set_gray_to_rgb(png);
      png_set_filler(png, 255, PNG_FILLER_AFTER);
      png_set_interlace_handling(png);
      png_read_update_info(png, info);
      for (size_t y = 0; y < h; y++) rows[y] = rgba + y * w * 4;
      if (png_get_rowbytes(png, info) == w * 4) {
        png_read_image(png, rows);
        ok = 1;
      }
    }
  }
  free(rows);
  if (png) png_destroy_read_struct(&png, &info, NULL);
  return ok;
}

typedef struct {
  struct jpeg_error_mgr base;
  jmp_buf jump;
} JpegError;

static void jpeg_fail(j_common_ptr c) { longjmp(((JpegError *)c->err)->jump, 1); }
static void jpeg_quiet(j_common_ptr c) { (void)c; }
static void jpeg_message(j_common_ptr c, int level) {
  (void)level;
  c->err->num_warnings++;
}

static cairo_surface_t *decode_jpeg(const uint8_t *bytes, size_t len) {
  struct jpeg_decompress_struct c;
  JpegError err;
  cairo_surface_t *volatile surface = NULL;
  uint8_t *volatile cmyk = NULL;
  c.err = jpeg_std_error(&err.base);
  err.base.error_exit = jpeg_fail;
  err.base.output_message = jpeg_quiet;
  err.base.emit_message = jpeg_message;
  if (setjmp(err.jump)) {
    jpeg_destroy_decompress(&c);
    if (surface) cairo_surface_destroy(surface);
    free(cmyk);
    return NULL;
  }
  jpeg_create_decompress(&c);
  c.mem->max_memory_to_use = 512l << 20;
  jpeg_mem_src(&c, bytes, len);
  jpeg_read_header(&c, TRUE);
  if (!size_ok(c.image_width, c.image_height)) longjmp(err.jump, 1);
  int four = c.jpeg_color_space == JCS_CMYK || c.jpeg_color_space == JCS_YCCK;
  c.out_color_space = four ? JCS_CMYK : JCS_EXT_BGRA;
  c.buffered_image =
      c.progressive_mode;  // to count scans: a small file can ask for thousands of passes over a large image
  jpeg_start_decompress(&c);
  if (c.buffered_image) {
    int rc;
    do {
      rc = jpeg_consume_input(&c);
      if (c.input_scan_number > 200) longjmp(err.jump, 1);
    } while (rc != JPEG_REACHED_EOI && rc != JPEG_SUSPENDED);
    jpeg_start_output(&c, c.input_scan_number);
  }
  surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, c.output_width, c.output_height);
  if (cairo_surface_status(surface)) longjmp(err.jump, 1);
  uint8_t *out = cairo_image_surface_get_data(surface);
  int stride = cairo_image_surface_get_stride(surface);
  if (four && !(cmyk = malloc((size_t)c.output_width * 4))) longjmp(err.jump, 1);
  while (c.output_scanline < c.output_height) {
    uint8_t *row = out + (size_t)c.output_scanline * stride;
    JSAMPROW into = four ? cmyk : row;
    jpeg_read_scanlines(&c, &into, 1);
    if (four)
      for (uint32_t x = 0; x < c.output_width; x++) {
        const uint8_t *p = cmyk + x * 4;
        int inverted = c.saw_Adobe_marker, k = inverted ? p[3] : 255 - p[3];  // Adobe writes CMYK upside down
        for (int i = 0; i < 3; i++) row[x * 4 + 2 - i] = (inverted ? p[i] : 255 - p[i]) * k / 255;
        row[x * 4 + 3] = 255;
      }
  }
  if (c.buffered_image) jpeg_finish_output(&c);
  jpeg_destroy_decompress(&c);
  free(cmyk);
  cairo_surface_mark_dirty(surface);
  return surface;
}

// The numbers of a JPEG file as they are, 1, 3 (RGB) or 4 (CMYK) to a point: PDF files say themselves what they mean. A file with more points than
// `most` is made smaller, as nothing shows all of it. The caller frees it.
uint8_t *apx_jpeg_numbers(const uint8_t *bytes, size_t len, size_t most, int size[2], int *each) {
  struct jpeg_decompress_struct c;
  JpegError err;
  uint8_t *volatile all = NULL;
  c.err = jpeg_std_error(&err.base);
  err.base.error_exit = jpeg_fail;
  err.base.output_message = jpeg_quiet;
  err.base.emit_message = jpeg_message;
  if (setjmp(err.jump)) {
    jpeg_destroy_decompress(&c);
    free(all);
    return NULL;
  }
  jpeg_create_decompress(&c);
  c.mem->max_memory_to_use = 512l << 20;
  jpeg_mem_src(&c, bytes, len);
  jpeg_read_header(&c, TRUE);
  c.out_color_space = c.num_components == 1 ? JCS_GRAYSCALE : c.num_components == 3 ? JCS_RGB : c.num_components == 4 ? JCS_CMYK : c.jpeg_color_space;
  c.scale_num = c.scale_denom = 1;
  for (;; c.scale_denom *= 2) {
    if (c.scale_denom > 8) longjmp(err.jump, 1);
    jpeg_calc_output_dimensions(&c);
    if ((size_t)c.output_width * c.output_height <= most && c.output_width <= 32767 && c.output_height <= 32767) break;  // cairo's largest side
  }
  c.buffered_image = c.progressive_mode;  // to count scans, as above
  jpeg_start_decompress(&c);
  if (c.buffered_image) {
    int rc;
    do {
      rc = jpeg_consume_input(&c);
      if (c.input_scan_number > 200) longjmp(err.jump, 1);
    } while (rc != JPEG_REACHED_EOI && rc != JPEG_SUSPENDED);
    jpeg_start_output(&c, c.input_scan_number);
  }
  size_t row = (size_t)c.output_width * (size_t)c.output_components;
  if (!(all = calloc(c.output_height, row))) longjmp(err.jump, 1);
  while (c.output_scanline < c.output_height) {
    JSAMPROW into = all + c.output_scanline * row;
    jpeg_read_scanlines(&c, &into, 1);
  }
  size[0] = (int)c.output_width, size[1] = (int)c.output_height, *each = c.output_components;
  if (c.buffered_image) jpeg_finish_output(&c);
  jpeg_destroy_decompress(&c);
  return all;
}

void *apx_image_decode(const uint8_t *bytes, size_t len) {
  apx_count(APX_COUNT_pictures);
  if (!bytes || len < 4) return NULL;
  if (len >= 8 && !memcmp(bytes, "\x89PNG\r\n\x1a\n", 8)) return decode_png(bytes, len);
  if (bytes[0] == 0xFF && bytes[1] == 0xD8) return decode_jpeg(bytes, len);
  return NULL;
}

typedef struct {
  uint8_t *data;
  size_t len, cap;
} Writer;

static cairo_status_t write_bytes(void *ctx, const unsigned char *data, unsigned n) {
  Writer *w = ctx;
  if (w->len + n > w->cap) {
    size_t cap = (w->len + n) * 2;
    uint8_t *bigger = realloc(w->data, cap);
    if (!bigger) return CAIRO_STATUS_NO_MEMORY;
    w->data = bigger;
    w->cap = cap;
  }
  memcpy(w->data + w->len, data, n);
  w->len += n;
  return CAIRO_STATUS_SUCCESS;
}

uint8_t *apx_image_encode_png(void *surface, size_t *len) {
  Writer w = {0};
  *len = 0;
  if (!surface) return NULL;
  cairo_surface_flush(surface);
  if (cairo_surface_write_to_png_stream(surface, write_bytes, &w)) {
    free(w.data);
    return NULL;
  }
  *len = w.len;
  return w.data;
}

uint8_t *apx_image_encode_jpeg(void *surface, int quality, size_t *len) {
  *len = 0;
  if (!surface || cairo_image_surface_get_format(surface) > CAIRO_FORMAT_RGB24) return NULL;
  cairo_surface_flush(surface);
  const uint8_t *data = cairo_image_surface_get_data(surface);
  int w = cairo_image_surface_get_width(surface), h = cairo_image_surface_get_height(surface);
  int stride = cairo_image_surface_get_stride(surface),
      opaque = cairo_image_surface_get_format(surface) == CAIRO_FORMAT_RGB24;
  if (!data || w <= 0 || h <= 0 || w > 65500 || h > 65500) return NULL;
  struct jpeg_compress_struct c;
  JpegError err;
  unsigned char *out = NULL;
  unsigned long out_len = 0;
  uint8_t *row = malloc((size_t)w * 4);
  if (!row) return NULL;
  c.err = jpeg_std_error(&err.base);
  err.base.error_exit = jpeg_fail;
  err.base.output_message = jpeg_quiet;
  if (setjmp(err.jump)) {
    jpeg_destroy_compress(&c);
    free(row);
    free(out);
    return NULL;
  }
  jpeg_create_compress(&c);
  jpeg_mem_dest(&c, &out, &out_len);
  c.image_width = w;
  c.image_height = h;
  c.input_components = 4;
  c.in_color_space = JCS_EXT_BGRX;
  jpeg_set_defaults(&c);
  jpeg_set_quality(&c, quality < 1 ? 1 : quality > 100 ? 100 : quality, TRUE);
  jpeg_start_compress(&c, TRUE);
  for (int y = 0; y < h; y++) {
    const uint8_t *in = data + (size_t)y * stride;
    for (int x = 0; x < w; x++, in += 4) {  // transparency becomes white, as UIImageJPEGRepresentation makes it
      int white = opaque ? 0 : 255 - in[3];
      for (int i = 0; i < 3; i++) row[x * 4 + i] = in[i] + white > 255 ? 255 : in[i] + white;
    }
    JSAMPROW r = row;
    jpeg_write_scanlines(&c, &r, 1);
  }
  jpeg_finish_compress(&c);
  jpeg_destroy_compress(&c);
  free(row);
  *len = out_len;
  return out;
}
