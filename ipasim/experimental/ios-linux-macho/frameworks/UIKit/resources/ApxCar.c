// The container is a BOM store: numbered blocks, some named, and B-trees of blocks (big endian). CARHEADER, KEYFORMAT
// and the values inside trees are little endian. A name (FACETKEYS) gives an identifier; every variant of the asset is
// a record in RENDITIONS whose key holds one 16-bit value for each attribute listed in KEYFORMAT.
#include "ApxCar.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "ApxCompress.h"

typedef struct {
  const uint8_t *p;
  size_t n;
} Span;

enum {  // attributes of a rendition key
  K_ELEMENT = 1, K_PART = 2, K_DIRECTION = 4, K_VALUE = 6, K_APPEARANCE = 7, K_DIM1 = 8, K_DIM2 = 9, K_STATE = 10,
  K_SCALE = 12, K_LOCALIZATION = 13, K_PRESENTATION = 14, K_IDIOM = 15, K_SUBTYPE = 16, K_IDENTIFIER = 17,
  K_WIDTH_CLASS = 20, K_HEIGHT_CLASS = 21, K_MEMORY = 22, K_GRAPHICS = 23, K_GAMUT = 24, K_TARGET = 25,
  K_GLYPH_WEIGHT = 26, K_GLYPH_SIZE = 27, K_COUNT = 32
};

enum { PART_ICON = 220 };

typedef struct {
  uint16_t key[K_COUNT];
  Span value;
} Rendition;

typedef struct {
  Span name;
  uint16_t element, part, identifier;
} Facet;

typedef struct {
  uint32_t rendition;
  uint8_t *pixels;
  size_t size;
} Atlas;

struct ApxCar {
  const uint8_t *b;
  size_t n;
  const uint8_t *index;
  uint32_t blocks;
  Facet *facets;
  size_t facet_count;
  Rendition *renditions;  // sorted by identifier
  size_t rendition_count;
  int dark, light, contrast_light, contrast_dark;  // appearance numbers, -1 when absent
  struct { Span name; uint16_t id; } *languages;
  size_t language_count;
  Atlas atlases[4];  // decoded packed images: most small icons live in a few of them
  unsigned next_atlas;
};

static uint32_t be32(const uint8_t *p) {
  return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}
static uint32_t be16(const uint8_t *p) { return (uint32_t)p[0] << 8 | p[1]; }
static uint32_t le32(const uint8_t *p) {
  return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static uint32_t le16(const uint8_t *p) { return (uint32_t)(p[0] | p[1] << 8); }

static double led(const uint8_t *p) {
  uint64_t v = le32(p) | (uint64_t)le32(p + 4) << 32;
  double d;
  memcpy(&d, &v, sizeof d);
  return d;
}

static Span block(const ApxCar *c, uint32_t i) {
  if (i >= c->blocks) return (Span){0};
  size_t at = be32(c->index + 8 * (size_t)i), size = be32(c->index + 8 * (size_t)i + 4);
  if (at > c->n || size > c->n - at) return (Span){0};
  return (Span){c->b + at, size};
}

static Span named(const ApxCar *c, const char *name) {
  size_t at = be32(c->b + 24), size = be32(c->b + 28);
  if (at > c->n || size > c->n - at || size < 4) return (Span){0};
  const uint8_t *p = c->b + at, *end = p + size;
  size_t want = strlen(name);
  for (p += 4; end - p >= 5;) {
    size_t length = p[4];
    if ((size_t)(end - p) - 5 < length) break;
    if (length == want && !memcmp(p + 5, name, want)) return block(c, be32(p));
    p += 5 + length;
  }
  return (Span){0};
}

// Calls fn for each entry of a tree, leaf by leaf. The number of leaves visited is bounded by the number of blocks, so
// a chain of leaves that loops ends.
static int each(const ApxCar *c, const char *name, int (*fn)(void *ctx, uint32_t key, Span value), void *ctx) {
  Span t = named(c, name);
  if (t.n < 20 || memcmp(t.p, "tree", 4)) return 0;
  Span node = block(c, be32(t.p + 8));
  for (int depth = 0; depth < 16; depth++) {
    if (node.n < 12) return 0;
    if (be16(node.p)) break;
    if (node.n < 16) return 0;
    node = block(c, be32(node.p + 12));
  }
  for (uint32_t leaves = 0; leaves <= c->blocks && node.n >= 12 && be16(node.p); leaves++) {
    size_t count = be16(node.p + 2);
    if (count > (node.n - 12) / 8) count = (node.n - 12) / 8;
    for (size_t i = 0; i < count; i++) {
      const uint8_t *e = node.p + 12 + 8 * i;
      if (!fn(ctx, be32(e + 4), block(c, be32(e)))) return 0;
    }
    uint32_t next = be32(node.p + 4);
    if (!next) return 1;
    node = block(c, next);
  }
  return 1;
}

typedef struct {
  ApxCar *car;
  size_t capacity;
  uint16_t tokens[64];
  size_t token_count;
} Loading;

static int grow(void **array, size_t count, size_t *capacity, size_t size) {
  if (count < *capacity) return 1;
  size_t want = *capacity ? *capacity * 2 : 64;
  void *bigger = realloc(*array, want * size);
  if (!bigger) return 0;
  *array = bigger;
  *capacity = want;
  return 1;
}

static int add_facet(void *ctx, uint32_t key, Span value) {
  Loading *l = ctx;
  ApxCar *c = l->car;
  Facet f = {.name = block(c, key)};
  if (value.n < 6 || !f.name.n) return 1;
  size_t count = le16(value.p + 4);
  for (size_t i = 0; i < count && 6 + 4 * i + 4 <= value.n; i++) {
    uint32_t attribute = le16(value.p + 6 + 4 * i), v = le16(value.p + 8 + 4 * i);
    if (attribute == K_ELEMENT) f.element = (uint16_t)v;
    if (attribute == K_PART) f.part = (uint16_t)v;
    if (attribute == K_IDENTIFIER) f.identifier = (uint16_t)v;
  }
  if (!grow((void **)&c->facets, c->facet_count, &l->capacity, sizeof f)) return 0;
  c->facets[c->facet_count++] = f;
  return 1;
}

static int add_rendition(void *ctx, uint32_t key, Span value) {
  Loading *l = ctx;
  ApxCar *c = l->car;
  Span k = block(c, key);
  if (k.n < 2 * l->token_count || value.n < 184 || memcmp(value.p, "ISTC", 4)) return 1;
  if (!grow((void **)&c->renditions, c->rendition_count, &l->capacity, sizeof(Rendition))) return 0;
  Rendition *r = &c->renditions[c->rendition_count++];
  memset(r, 0, sizeof *r);
  r->value = value;
  for (size_t i = 0; i < l->token_count; i++) {
    if (l->tokens[i] < K_COUNT) r->key[l->tokens[i]] = (uint16_t)le16(k.p + 2 * i);
  }
  return 1;
}

static int is_text(Span s, const char *text) { return s.n == strlen(text) && !memcmp(s.p, text, s.n); }

static int add_appearance(void *ctx, uint32_t key, Span value) {
  ApxCar *c = ((Loading *)ctx)->car;
  Span name = block(c, key);
  if (value.n < 2 || !name.n) return 1;
  int id = (int)le16(value.p);
  if (is_text(name, "UIAppearanceDark")) c->dark = id;
  if (is_text(name, "UIAppearanceLight")) c->light = id;
  if (is_text(name, "UIAppearanceHighContrastDark")) c->contrast_dark = id;
  if (is_text(name, "UIAppearanceHighContrastLight") || is_text(name, "UIAppearanceHighContrastAny"))
    c->contrast_light = id;
  return 1;
}

static int add_language(void *ctx, uint32_t key, Span value) {
  Loading *l = ctx;
  ApxCar *c = l->car;
  Span name = block(c, key);
  if (value.n < 2 || !name.n) return 1;
  if (!grow((void **)&c->languages, c->language_count, &l->capacity, sizeof *c->languages)) return 0;
  c->languages[c->language_count].name = name;
  c->languages[c->language_count++].id = (uint16_t)le16(value.p);
  return 1;
}

static int by_identifier(const void *a, const void *b) {
  const Rendition *x = a, *y = b;
  if (x->key[K_IDENTIFIER] != y->key[K_IDENTIFIER]) return x->key[K_IDENTIFIER] < y->key[K_IDENTIFIER] ? -1 : 1;
  return x->value.p < y->value.p ? -1 : x->value.p > y->value.p;
}

ApxCar *apx_car_open(const uint8_t *b, size_t n) {
  if (n < 32 || memcmp(b, "BOMStore", 8)) return NULL;
  size_t at = be32(b + 16), size = be32(b + 20);
  if (at > n || size > n - at || size < 4) return NULL;
  ApxCar *c = calloc(1, sizeof *c);
  if (!c) return NULL;
  c->b = b;
  c->n = n;
  c->blocks = be32(b + at);
  c->index = b + at + 4;
  if (c->blocks > (size - 4) / 8) c->blocks = (uint32_t)((size - 4) / 8);
  c->dark = c->light = c->contrast_light = c->contrast_dark = -1;

  Loading l = {.car = c};
  Span format = named(c, "KEYFORMAT"), other = named(c, "KEYFORMATWORKAROUND");
  if (format.n >= 12) l.token_count = le32(format.p + 8);
  if (!l.token_count || l.token_count > 64 || format.n < 12 + 4 * l.token_count) {
    apx_car_close(c);
    return NULL;
  }
  for (size_t i = 0; i < l.token_count; i++) {
    uint32_t token = le32(format.p + 12 + 4 * i);
    // Attributes unknown to the oldest system the catalog is for stand as number 5 there, and here as what they are.
    if (other.n >= 4 + 4 * i && le32(other.p + 4 * i)) token = le32(other.p + 4 * i);
    l.tokens[i] = token < K_COUNT ? (uint16_t)token : K_COUNT;
  }
  int ok = each(c, "FACETKEYS", add_facet, &l);
  l.capacity = 0;
  ok = each(c, "RENDITIONS", add_rendition, &l) && ok;
  each(c, "APPEARANCEKEYS", add_appearance, &l);
  l.capacity = 0;
  each(c, "LOCALIZATIONKEYS", add_language, &l);
  if (!ok && !c->rendition_count) {
    apx_car_close(c);
    return NULL;
  }
  if (c->rendition_count) qsort(c->renditions, c->rendition_count, sizeof *c->renditions, by_identifier);
  return c;
}

void apx_car_close(ApxCar *c) {
  if (!c) return;
  for (int i = 0; i < 4; i++) free(c->atlases[i].pixels);
  free(c->facets);
  free(c->renditions);
  free(c->languages);
  free(c);
}

size_t apx_car_name_count(const ApxCar *c) { return c->facet_count; }

size_t apx_car_name(const ApxCar *c, size_t i, char *out, size_t size) {
  if (i >= c->facet_count || !size) return 0;
  Span s = c->facets[i].name;
  size_t n = s.n < size - 1 ? s.n : size - 1;
  memcpy(out, s.p, n);
  out[n] = 0;
  return s.n;
}

// ---- Choosing ----

// Rank of a value: 0 is best, -1 excludes.
static int rank_idiom(int have, int want) {
  if (have == want) return 0;
  if (!have) return 1;
  return want == 2 && have == 1 ? 2 : -1;  // an iPhone-only asset on an iPad
}

static int rank_scale(int have, int want) {
  if (have == want) return 0;
  if (!have) return 9;  // drawn from a vector
  return have > want ? have - want : 3 + want - have;  // a larger one first
}

static int rank_class(int have, int want) { return have == want ? 0 : !have ? 1 : -1; }

static int rank_appearance(const ApxCar *c, int have, const ApxCarTraits *t) {
  int order[4], n = 0, plain = t->dark ? c->dark : c->light;
  if (t->high_contrast) order[n++] = t->dark ? c->contrast_dark : c->contrast_light;
  order[n++] = plain;
  order[n++] = 0;
  for (int i = 0; i < n; i++) {
    if (order[i] == have) return i;
  }
  return 8;  // better than no image at all
}

static int rank_language(const ApxCar *c, int have, const ApxCarTraits *t) {
  if (!have) return 60;
  for (int i = 0; t->languages && t->languages[i] && i < 50; i++) {
    for (size_t k = 0; k < c->language_count; k++) {
      if (c->languages[k].id == have && is_text(c->languages[k].name, t->languages[i])) return i;
    }
  }
  return 61;
}

typedef struct {
  uint32_t flags, width, height, scale, layout;
  char format[5];
  Span tlv, data;
} Record;

static int record(Span v, Record *r) {
  if (v.n < 184) return 0;
  const uint8_t *p = v.p;
  r->flags = le32(p + 8);
  r->width = le32(p + 12);
  r->height = le32(p + 16);
  r->scale = le32(p + 20);
  for (int i = 0; i < 4; i++) r->format[i] = (char)p[27 - i];
  r->format[4] = 0;
  r->layout = le16(p + 36);
  uint32_t tlv = le32(p + 168);
  if (tlv > v.n - 184) return 0;
  r->tlv = (Span){p + 184, tlv};
  r->data = (Span){p + 184 + tlv, v.n - 184 - tlv};
  return 1;
}

static Span tlv(const Record *r, uint32_t tag) {
  for (size_t at = 0; r->tlv.n - at >= 8;) {
    uint32_t t = le32(r->tlv.p + at), n = le32(r->tlv.p + at + 4);
    if (n > r->tlv.n - at - 8) break;
    if (t == tag) return (Span){r->tlv.p + at + 8, n};
    at += 8 + (size_t)n;
  }
  return (Span){0};
}

static ApxCarKind kind_of(const Record *r) {
  switch (r->layout) {
    case 9: case 1017: return APX_CAR_VECTOR;
    case 1000: return APX_CAR_DATA;
    case 1009: return APX_CAR_COLOR;
    case 1003: case 1004: return APX_CAR_BITMAP;
    case 1005: case 1006: case 1010: case 1002: return APX_CAR_NONE;  // names, thinned away, size lists, layer stacks
  }
  if (r->layout >= 1000) return APX_CAR_NONE;
  if (r->data.n >= 4 && !memcmp(r->data.p, "DWAR", 4)) {
    if (!memcmp(r->format, "PDF", 3) || !memcmp(r->format, "SVG", 3)) return APX_CAR_VECTOR;
    return !memcmp(r->format, "DATA", 4) ? APX_CAR_DATA : APX_CAR_ENCODED;
  }
  return APX_CAR_BITMAP;
}

static uint64_t add_rank(uint64_t s, int bits, uint64_t value) {
  uint64_t most = (1u << bits) - 1;
  return s << bits | (value > most ? most : value);
}
static uint64_t score(const ApxCar *c, const Rendition *r, const Facet *f, ApxCarWant want, const ApxCarTraits *t) {
  const uint16_t *k = r->key;
  Record rec;
  if (!record(r->value, &rec)) return UINT64_MAX;
  ApxCarKind kind = kind_of(&rec);
  if (want == APX_CAR_WANT_COLOR ? kind != APX_CAR_COLOR
      : want == APX_CAR_WANT_DATA ? kind != APX_CAR_DATA
                                  : kind != APX_CAR_BITMAP && kind != APX_CAR_ENCODED && kind != APX_CAR_VECTOR) {
    return UINT64_MAX;
  }
  int idiom = rank_idiom(k[K_IDIOM], t->idiom), wide = rank_class(k[K_WIDTH_CLASS], t->width_class);
  int high = rank_class(k[K_HEIGHT_CLASS], t->height_class);
  if (idiom < 0 || wide < 0 || high < 0) return UINT64_MAX;
  uint64_t s = 0;
#define ADD(bits, value) s = add_rank(s, bits, (uint64_t)(value))
  ADD(2, k[K_ELEMENT] != f->element);
  ADD(6, rank_language(c, k[K_LOCALIZATION], t));
  ADD(4, rank_appearance(c, k[K_APPEARANCE], t));
  ADD(2, idiom);
  ADD(2, k[K_SUBTYPE] ? 1 : 0);
  ADD(2, wide * 2 + high);
  // 4 is left to right, 5 right to left.
  ADD(2, !k[K_DIRECTION] ? 1 : (k[K_DIRECTION] == 5) == !!t->right_to_left ? 0 : 2);
  ADD(1, kind == APX_CAR_VECTOR);  // the compiler puts bitmaps drawn from the vector next to it
  ADD(4, rank_scale(k[K_SCALE], t->scale));
  ADD(2, k[K_GAMUT]);
  ADD(4, k[K_MEMORY]);
  ADD(4, k[K_GRAPHICS]);
  ADD(6, 63 - (k[K_TARGET] < 63 ? k[K_TARGET] : 63));  // made for the newest system
  ADD(2, k[K_STATE] || k[K_VALUE] || k[K_PRESENTATION]);
  ADD(4, k[K_GLYPH_WEIGHT] ? abs(k[K_GLYPH_WEIGHT] - 4) : 0);
  ADD(2, k[K_GLYPH_SIZE] ? abs(k[K_GLYPH_SIZE] - 2) : 0);
  ADD(6, f->part == PART_ICON ? 63 - (k[K_DIM2] & 63) : k[K_DIM2]);  // icons: the largest
#undef ADD
  return s;
}

static void describe(const ApxCar *c, uint32_t index, ApxCarAsset *out) {
  Record r;
  memset(out, 0, sizeof *out);
  if (!record(c->renditions[index].value, &r)) return;
  out->rendition = index;
  out->kind = kind_of(&r);
  out->width = r.width < 1 << 16 ? (int)r.width : 0;
  out->height = r.height < 1 << 16 ? (int)r.height : 0;
  out->scale = r.scale >= 100 && r.scale <= 900 ? (int)r.scale / 100 : 1;
  memcpy(out->format, r.format, 5);
  out->rendering_mode = r.flags >> 3 & 3;
  memcpy(out->file, c->renditions[index].value.p + 40, 128);
  Span uti = tlv(&r, 1005), slices = tlv(&r, 1001), metrics = tlv(&r, 1003), link = tlv(&r, 1010);
  if (uti.n > 8) {  // its length, an unknown number, the text
    size_t n = uti.n - 8 < sizeof out->uti - 1 ? uti.n - 8 : sizeof out->uti - 1;
    memcpy(out->uti, uti.p + 8, n);
  }
  uint32_t layout = r.layout;
  if (layout == 1003 && link.n >= 26) layout = le16(link.p + 24);
  uint32_t count = slices.n >= 4 ? le32(slices.p) : 0;
  if (count > 1 && count <= 9 && slices.n >= 4 + 16 * (size_t)count && layout >= 20 && layout < 40) {
    // The rectangles share edges: the outermost strips are the caps. The origin is at the bottom left.
    uint32_t x1 = UINT32_MAX, y1 = UINT32_MAX, x2 = 0, y2 = 0, right = 0, top = 0;
    for (uint32_t i = 0; i < count; i++) {
      const uint8_t *s = slices.p + 4 + 16 * i;
      uint32_t x = le32(s), y = le32(s + 4), w = le32(s + 8), h = le32(s + 12);
      if (x > 1 << 16 || y > 1 << 16 || w > 1 << 16 || h > 1 << 16) return;
      if (!x && w < x1) x1 = w;
      if (!y && h < y1) y1 = h;
      if (x + w > right || (x + w == right && x > x2)) right = x + w, x2 = x;
      if (y + h > top || (y + h == top && y > y2)) top = y + h, y2 = y;
    }
    int horizontal = layout < 23 || layout >= 30, vertical = layout >= 23;
    out->resizable = 1;
    out->tile = layout == 20 || layout == 23 || layout == 30;
    if (horizontal && x1 != UINT32_MAX) out->cap_left = x1, out->cap_right = right - x2;
    if (vertical && y1 != UINT32_MAX) out->cap_bottom = y1, out->cap_top = top - y2;
  }
  if (metrics.n >= 28 && le32(metrics.p) >= 1) {
    out->align_right = le32(metrics.p + 4);
    out->align_top = le32(metrics.p + 8);
    out->align_left = le32(metrics.p + 12);
    out->align_bottom = le32(metrics.p + 16);
    if (out->align_left + out->align_right >= out->width || out->align_top + out->align_bottom >= out->height) {
      out->align_left = out->align_right = out->align_top = out->align_bottom = 0;
    }
  }
}

int apx_car_find(const ApxCar *c, const char *name, ApxCarWant want, const ApxCarTraits *traits, ApxCarAsset *out) {
  const Facet *facet = NULL;
  for (size_t i = 0; i < c->facet_count && !facet; i++) {
    if (is_text(c->facets[i].name, name)) facet = &c->facets[i];
  }
  if (!facet) return 0;
  size_t low = 0, high = c->rendition_count;
  while (low < high) {
    size_t middle = (low + high) / 2;
    if (c->renditions[middle].key[K_IDENTIFIER] < facet->identifier) low = middle + 1;
    else high = middle;
  }
  uint64_t best = UINT64_MAX;
  size_t chosen = 0;
  for (size_t i = low; i < c->rendition_count && c->renditions[i].key[K_IDENTIFIER] == facet->identifier; i++) {
    uint64_t s = score(c, &c->renditions[i], facet, want, traits);
    if (s < best) {
      best = s;
      chosen = i;
    }
  }
  if (best == UINT64_MAX) return 0;
  describe(c, (uint32_t)chosen, out);
  return 1;
}

// ---- Colours and files ----

int apx_car_color(const ApxCar *c, const ApxCarAsset *a, ApxCarColor *out) {
  Record r;
  memset(out, 0, sizeof *out);
  if (a->rendition >= c->rendition_count || !record(c->renditions[a->rendition].value, &r)) return 0;
  Span d = r.data;
  if (d.n < 16 || memcmp(d.p, "RLOC", 4)) return 0;
  uint32_t count = le32(d.p + 12);
  if (!count || count > 5 || d.n < 16 + 8 * (size_t)count) return 0;
  out->space = d.p[8];
  out->count = (int)count;
  for (uint32_t i = 0; i < count; i++) {
    double v = led(d.p + 16 + 8 * i);
    out->components[i] = isfinite(v) ? v : 0;
  }
  size_t at = 16 + 8 * (size_t)count;
  if (d.p[9] && d.n >= at + 12 && !memcmp(d.p + at, "RLOC", 4)) {
    size_t n = le32(d.p + at + 8);
    if (n <= d.n - at - 12 && n < sizeof out->system_name) memcpy(out->system_name, d.p + at + 12, n);
  }
  return 1;
}

const uint8_t *apx_car_data(const ApxCar *c, const ApxCarAsset *a, size_t *size, void **owned) {
  Record r;
  *owned = NULL;
  *size = 0;
  if (a->rendition >= c->rendition_count || !record(c->renditions[a->rendition].value, &r)) return NULL;
  Span d = r.data;
  if (d.n < 12 || memcmp(d.p, "DWAR", 4)) return NULL;
  size_t n = le32(d.p + 8);
  if (n > d.n - 12) return NULL;
  if (!le32(d.p + 4)) {
    *size = n;
    return d.p + 12;
  }
  // LZFSE, without the full size: the sizes in its block headers add up to it.
  size_t capacity = n * 4 + 4096;
  for (int i = 0; i < 6 && capacity <= 1u << 28; i++, capacity *= 4) {
    uint8_t *out = malloc(capacity);
    if (!out) return NULL;
    ptrdiff_t got = apx_lzfse_decode(out, capacity, d.p + 12, n);
    if (got >= 0) {
      *owned = out;
      *size = (size_t)got;
      return out;
    }
    free(out);
  }
  return NULL;
}

// ---- Pixels ----

enum { MAX_SIDE = 16384, MAX_PIXELS = 1 << 26 };

typedef struct {
  uint32_t width, height;
  size_t bytes;    // of a pixel
  int components;  // of a deepmap: 2 gray+alpha, 4 colour+alpha, plus 16 for 16-bit values
  uint8_t *out;    // BGRA
  uint8_t *scratch;
  size_t scratch_size;
  const char *why;
} Decoder;

static uint8_t *scratch(Decoder *d, size_t n) {
  if (n > d->scratch_size) {
    free(d->scratch);
    d->scratch = malloc(n);
    d->scratch_size = d->scratch ? n : 0;
  }
  return d->scratch;
}

static float half(uint32_t h) {
  uint32_t e = h >> 10 & 31, m = h & 1023;
  float v = e == 31 ? 1.0f : e ? ldexpf((float)(m + 1024), (int)e - 25) : ldexpf((float)m, -24);
  return h & 0x8000 ? -v : v;
}

static uint8_t to_byte(int v, int max) { return (uint8_t)(v < 0 ? 0 : v > max ? max : v); }
static int half_byte(const uint8_t *p) {
  float v = half(le16(p));
  return v <= 0 ? 0 : v >= 1 ? 255 : (int)(v * 255 + 0.5f);
}

// A pixel in the catalog's format to BGRA.
static void convert(const Decoder *d, const uint8_t *from, uint8_t *to, size_t count) {
  if (d->bytes == 4 && d->components == 4) {
    memcpy(to, from, count * 4);
    return;
  }
  for (size_t i = 0; i < count; i++, from += d->bytes, to += 4) {
    if (d->bytes == 2) {
      to[0] = to[1] = to[2] = from[0];
      to[3] = from[1];
    } else if (d->bytes == 1) {
      to[0] = to[1] = to[2] = from[0];
      to[3] = 255;
    } else if (d->bytes == 4) {
      to[3] = (uint8_t)half_byte(from + 2);
      to[0] = to[1] = to[2] = to_byte(half_byte(from), to[3]);
    } else {
      to[3] = (uint8_t)half_byte(from + 6);
      for (int k = 0; k < 3; k++) to[2 - k] = to_byte(half_byte(from + 2 * k), to[3]);
    }
  }
}

static int rows_plain(Decoder *d, uint32_t y, uint32_t rows, const uint8_t *p, size_t n, size_t stride) {
  size_t tight = d->width * d->bytes;
  if (stride < tight || n / stride < rows) {
    // The last row may lack its padding.
    if (!rows || stride < tight || n < stride * (rows - 1) + tight) return 0;
  }
  for (uint32_t i = 0; i < rows; i++) convert(d, p + stride * i, d->out + 4 * (size_t)d->width * (y + i), d->width);
  return 1;
}

// Rows of runs: 0x80000000|n and one pixel, or n and n pixels. Equal rows share their data.
static int runs(Decoder *d, const uint8_t *p, size_t n) {
  if (n < 12 || (n - 12) / 4 < d->height) return 0;
  uint8_t *row = scratch(d, d->width * d->bytes);
  if (!row) return 0;
  for (uint32_t y = 0; y < d->height; y++) {
    size_t at = le32(p + 12 + 4 * (size_t)y);
    for (uint32_t x = 0; x < d->width;) {
      if (at > n || n - at < 4) return 0;
      uint32_t op = le32(p + at), count = op & 0x7fffffff;
      size_t size = op >> 31 ? d->bytes : count * d->bytes;
      at += 4;
      if (!count || count > d->width - x || size > n - at) return 0;
      for (uint32_t i = 0; i < count; i++) {
        memcpy(row + (x + i) * d->bytes, p + at + (op >> 31 ? 0 : i * d->bytes), d->bytes);
      }
      x += count;
      at += size;
    }
    convert(d, row, d->out + 4 * (size_t)d->width * y, d->width);
  }
  return 1;
}

// A table of big-endian ARGB colours and an index for each pixel.
static int palette(Decoder *d, uint32_t y, uint32_t rows, const uint8_t *p, size_t n) {
  size_t limit = 10 + 4 * 65536 + ((size_t)d->width * 2 + 2) * rows;
  uint8_t *b = scratch(d, limit);
  ptrdiff_t got = b ? apx_lzfse_decode(b, limit, p, n) : -1;
  if (got < 10 || le32(b) != 0xcafef00d) return 0;
  size_t count = le16(b + 8), wide = count > 256 ? 2 : 1, stride = (d->width * wide + 1) & ~(size_t)1;
  if ((size_t)got < 10 + 4 * count + stride * rows) return 0;
  const uint8_t *colors = b + 10, *pixels = colors + 4 * count;
  for (uint32_t i = 0; i < rows; i++, pixels += stride) {
    uint8_t *to = d->out + 4 * (size_t)d->width * (y + i);
    for (uint32_t x = 0; x < d->width; x++, to += 4) {
      // Single bytes are stored as swapped pairs.
      size_t v = wide == 2 ? le16(pixels + 2 * x) : pixels[x ^ 1];
      if (v >= count) return 0;
      for (int k = 0; k < 4; k++) to[k] = colors[4 * v + 3 - k];
    }
  }
  return 1;
}

static ptrdiff_t unpack(uint8_t *to, size_t size, const uint8_t *p, size_t n) {
  return n >= 4 && !memcmp(p, "bvx", 3) ? apx_lzfse_decode(to, size, p, n) : apx_lzvn_decode(to, size, p, n);
}

// Deepmap planes: alpha, a filter for each row, then the high and the low bytes of the differences from a prediction,
// sign in the lowest bit. Gray has one channel; colour has Y, (first-third)/2 and (2G-R-B)/4 for each pixel.
static int deepmap_planes(Decoder *d, const uint8_t *b, size_t n, uint32_t x0, uint32_t y0, uint32_t w, uint32_t h) {
  size_t pixels = (size_t)w * h, channels = d->components == 2 ? 1 : 3;
  if (n < pixels + h + 2 * pixels * channels) return 0;
  const uint8_t *alpha = b, *filter = b + pixels, *top = filter + h, *low = top + pixels * channels;
  int32_t *lines = calloc((size_t)w * channels * 2, sizeof *lines), *above = lines,
          *line = lines + (size_t)w * channels;
  if (!lines) return 0;
  for (uint32_t y = 0; y < h; y++) {
    uint8_t *to = d->out + 4 * ((size_t)d->width * (y0 + y) + x0);
    int f = filter[y];
    if (f > 4) {
      free(lines);
      return 0;
    }
    for (uint32_t x = 0; x < w; x++, to += 4) {
      const int32_t *a = line + (x ? (x - 1) * channels : 0), *up = above + x * channels;
      int32_t *me = line + x * channels;
      int nearest = 0;  // filter 1: the neighbour that the change of Y next to it points to, left or above
      if (f == 1 && x) {
        int32_t corner = above[(x - 1) * channels];
        nearest = abs(up[0] - corner) <= abs(a[0] - corner);
      }
      for (size_t k = 0; k < channels; k++) {
        int32_t v = *top++ << 8;
        v |= *low++;
        int32_t guess = 0;
        if (f == 1) guess = nearest ? a[k] : up[k];
        else if (f == 2) guess = x ? a[k] : 0;
        else if (f == 3) guess = up[k];
        else if (f == 4) guess = x ? (a[k] + up[k] + 1) / 2 : up[k];
        v = guess + (v & 1 ? -(v >> 1) : v >> 1);
        me[k] = v < -0x20000 ? -0x20000 : v > 0x20000 ? 0x20000 : v;
      }
      to[3] = *alpha++;
      if (channels == 1) {
        to[0] = to[1] = to[2] = to_byte(me[0], to[3]);
        continue;
      }
      int32_t t = me[0] - me[2], first = t + me[1], second = me[0] + me[2], third = t - me[1];
      if (d->components == 20) {  // R first, 1.0 is 512
        to[2] = to_byte((first * 255 + 256) >> 9, to[3]);
        to[1] = to_byte((second * 255 + 256) >> 9, to[3]);
        to[0] = to_byte((third * 255 + 256) >> 9, to[3]);
      } else {
        to[0] = to_byte(first, to[3]);
        to[1] = to_byte(second, to[3]);
        to[2] = to_byte(third, to[3]);
      }
    }
    int32_t *t = above;
    above = line;
    line = t;
  }
  free(lines);
  return 1;
}

// One compressed rectangle: its size, then its bytes. Returns what it used of p, 0 for damage.
static size_t deepmap_part(Decoder *d, const uint8_t *p, size_t n, int method, uint32_t x, uint32_t y, uint32_t w,
                           uint32_t h) {
  if (n < 4 || !w || !h) return 0;
  size_t size = le32(p), pixels = (size_t)w * h;
  if (size > n - 4) return 0;
  size_t need = method == 2 ? pixels * (d->components == 2 ? 3 : 7) + h : pixels * d->bytes;
  uint8_t *b = scratch(d, need + 64);
  ptrdiff_t got = b ? unpack(b, need + 64, p + 4, size) : -1;
  if (got < 0) return 0;
  if (method == 2) return deepmap_planes(d, b, (size_t)got, x, y, w, h) ? 4 + size : 0;
  if ((size_t)got < need) return 0;
  for (uint32_t i = 0; i < h; i++) convert(d, b + w * d->bytes * i, d->out + 4 * ((size_t)d->width * (y + i) + x), w);
  return 4 + size;
}

// The first version's palette tile: alpha, then the indices. The table has no alpha.
static size_t deepmap_indexed(Decoder *d, const uint8_t *p, size_t n, const uint8_t *colors, size_t count, uint32_t x,
                              uint32_t y, uint32_t w, uint32_t h) {
  size_t pixels = (size_t)w * h;
  if (n < 4 || le32(p) > n - 4) return 0;
  uint8_t *b = scratch(d, pixels * 2 + 64);
  ptrdiff_t got = b ? unpack(b, pixels * 2 + 64, p + 4, le32(p)) : -1;
  if (got < 0 || (size_t)got < pixels * 2) return 0;
  for (uint32_t i = 0; i < h; i++) {
    uint8_t *to = d->out + 4 * ((size_t)d->width * (y + i) + x);
    for (uint32_t k = 0; k < w; k++, to += 4) {
      size_t at = (size_t)w * i + k, v = b[pixels + at];
      if (v >= count) return 0;
      memcpy(to, colors + 4 * v, 3);
      to[3] = b[at];
    }
  }
  return 4 + (size_t)le32(p);
}

static int deepmap(Decoder *d, uint32_t y, uint32_t rows, const uint8_t *p, size_t n) {
  // Two numbers, the size, zero; then the map's own header.
  if (n < 28) return 0;
  p += 16;
  n -= 16;
  int second = !memcmp(p, "dmp2", 4), method = p[4];
  if (method == 2 && d->components == 18) {
    d->why = "a deepmap of 16-bit gray";
    return 0;
  }
  if (!second && memcmp(p, "dmap", 4)) return 0;
  // Method 1: the pixels as they are. Seen for gray with alpha alone, in a picture so small that nothing was to be gained.
  if (second && method == 1 && p[5] == 1 && p[6] == 10 && p[7] == 2 && d->components == 2) {
    size_t size = (size_t)d->width * rows * d->bytes;
    if (n < 12 + size || le16(p + 8) != d->width || le16(p + 10) != rows) return 0;
    return rows_plain(d, y, rows, p + 12, size, d->width * d->bytes);
  }
  if (p[5] != 1 || p[6] != 10 || method < 2 || method > 4) {
    d->why = "an unknown deepmap variant";
    return 0;
  }
  if (p[7] != d->components) {
    d->why = "a deepmap of another pixel format";
    return 0;
  }
  if (method == 4 && d->components != 4) {
    d->why = "a deepmap palette that is not ARGB";
    return 0;
  }
  if (second) {
    // Rectangles of the full width, one after another. Only the first has a header.
    if (n < 16) return 0;
    uint32_t w = le16(p + 8), h = le16(p + 10);
    if (w != d->width || !h || h > rows) return 0;
    p += 12;
    n -= 12;
    if (method == 4) {
      size_t count = le16(p);
      size_t parts = le16(p + 2);  // 3: the colours have no alpha, which comes as a plane before the indices
      if (h != rows || !count || (parts != 3 && parts != 4) || n < 8 + 4 * count) return 0;
      const uint8_t *colors = p + 4;
      p += 4 + 4 * count;
      n -= 4 + 4 * count;
      size_t pixels = (size_t)w * h, planes = parts == 3 ? pixels : 0, wide = count > 256 ? 2 : 1;
      if (le32(p) > n - 4) return 0;
      uint8_t *b = scratch(d, planes + pixels * wide + 64);
      ptrdiff_t got = b ? unpack(b, planes + pixels * wide + 64, p + 4, le32(p)) : -1;
      if (got < 0 || (size_t)got < planes + pixels * wide) return 0;
      const uint8_t *indices = b + planes;
      uint8_t *to = d->out + 4 * (size_t)d->width * y;
      for (size_t i = 0; i < pixels; i++, to += 4) {
        size_t v = wide == 2 ? le16(indices + 2 * i) : indices[i];
        if (v >= count) return 0;
        memcpy(to, colors + 4 * v, 4);
        if (planes) to[3] = b[i];
      }
      return 1;
    }
    for (uint32_t done = 0; done < rows; done += h) {
      if (h > rows - done) h = rows - done;
      size_t used = deepmap_part(d, p, n, method, 0, y + done, w, h);
      if (!used) return 0;
      p += used;
      n -= used;
    }
    return 1;
  }
  // The first version works in tiles of at most 256 by 256 pixels and 256 KB.
  p += 8;
  n -= 8;
  const uint8_t *colors = NULL;
  size_t count = 0;
  if (method == 4) {
    if (n < 4) return 0;
    count = le32(p);
    if (!count || count > 256 || n < 4 + 4 * count) return 0;
    colors = p + 4;
    p += 4 + 4 * count;
    n -= 4 + 4 * count;
  }
  uint32_t most = d->bytes == 8 ? 128 : 256;
  for (uint32_t done = 0; done < rows; done += most) {
    uint32_t h = rows - done < most ? rows - done : most;
    for (uint32_t x = 0; x < d->width; x += 256) {
      uint32_t w = d->width - x < 256 ? d->width - x : 256;
      size_t used = method == 4 ? deepmap_indexed(d, p, n, colors, count, x, y + done, w, h)
                                : deepmap_part(d, p, n, method, x, y + done, w, h);
      if (!used) return 0;
      p += used;
      n -= used;
    }
  }
  return 1;
}

static int chunk(Decoder *d, uint32_t method, uint32_t y, uint32_t rows, const uint8_t *p, size_t n, size_t stride) {
  switch (method) {
    case 0: return rows_plain(d, y, rows, p, n, stride);
    case 1: return !y && rows == d->height && runs(d, p, n);
    case 2: case 3: case 4: {
      size_t size = stride * rows;
      uint8_t *b = scratch(d, size + 64);
      ptrdiff_t got = !b ? -1 : method == 2 ? apx_inflate(b, size + 64, p, n) : unpack(b, size + 64, p, n);
      return got >= 0 && rows_plain(d, y, rows, b, (size_t)got, stride);
    }
    case 8: return palette(d, y, rows, p, n);
    case 10: case 11: return deepmap(d, y, rows, p, n);
    case 5: d->why = "JPEG-LZFSE compression"; return 0;
    case 6: d->why = "blurred compression"; return 0;
    case 7: d->why = "ASTC compression"; return 0;
    case 9: d->why = "HEVC compression"; return 0;
    default: d->why = "an unknown compression"; return 0;
  }
}

static uint8_t *decode(const Record *r, const char **why) {
  Decoder d = {.width = r->width, .height = r->height, .why = "damaged pixel data"};
  uint8_t *result = NULL;
  Span data = r->data, stride_tag = tlv(r, 1007);
  if (!memcmp(r->format, "ARGB", 4)) d.bytes = 4, d.components = 4;
  else if (!memcmp(r->format, "GA8 ", 4)) d.bytes = 2, d.components = 2;
  else if (!memcmp(r->format, "RGBW", 4)) d.bytes = 8, d.components = 20;
  else if (!memcmp(r->format, "GA16", 4)) d.bytes = 4, d.components = 18;
  if (!d.bytes) {
    *why = "an unknown pixel format";
    return NULL;
  }
  if (data.n < 16 || memcmp(data.p, "MLEC", 4) || !d.width || !d.height || d.width > MAX_SIDE || d.height > MAX_SIDE ||
      (uint64_t)d.width * d.height > MAX_PIXELS) {
    *why = d.why;
    return NULL;
  }
  uint32_t flags = le32(data.p + 4), method = le32(data.p + 8), size = le32(data.p + 12);
  size_t stride = stride_tag.n >= 4 ? le32(stride_tag.p) : 0;
  if (method < 5 && (stride < d.width * d.bytes || stride > d.width * d.bytes + 4096)) stride = d.width * d.bytes;
  d.out = calloc((size_t)d.width * d.height, 4);
  const uint8_t *p = data.p + 16;
  size_t left = data.n - 16;
  int ok = d.out != NULL;
  if (flags & 1) {
    uint32_t y = 0;
    for (uint32_t i = 0; ok && i < size && y < d.height; i++) {
      if (left < 20 || memcmp(p, "KCBC", 4)) {
        ok = 0;
        break;
      }
      uint32_t rows = le32(p + 12), n = le32(p + 16);
      if (n > left - 20 || !rows || rows > d.height - y) {
        ok = 0;
        break;
      }
      ok = chunk(&d, method, y, rows, p + 20, n, stride);
      y += rows;
      p += 20 + (size_t)n;
      left -= 20 + (size_t)n;
    }
    ok = ok && y == d.height;
  } else if (ok) {
    ok = size <= left && chunk(&d, method, 0, d.height, p, size, stride);
  }
  free(d.scratch);
  if (ok) result = d.out;
  else free(d.out);
  *why = ok ? NULL : d.why;
  return result;
}

uint8_t *apx_car_pixels(ApxCar *c, const ApxCarAsset *a, const char **why) {
  const char *none;
  if (!why) why = &none;
  *why = "damaged record";
  Record r;
  if (a->rendition >= c->rendition_count || !record(c->renditions[a->rendition].value, &r)) return NULL;
  if (r.layout != 1003) return decode(&r, why);

  // A rectangle of a packed image, which is named by its rendition key.
  Span link = tlv(&r, 1010);
  *why = "a damaged reference to a packed image";
  if (link.n < 30 || memcmp(link.p, "KLNI", 4)) return NULL;
  uint32_t x = le32(link.p + 8), y = le32(link.p + 12), w = le32(link.p + 16), h = le32(link.p + 20);
  uint32_t bytes = le32(link.p + 26);
  if (bytes > link.n - 30 || !w || !h || w > MAX_SIDE || h > MAX_SIDE) return NULL;
  if (w != r.width || h != r.height) {
    *why = "a packed image without its transparent edges";
    return NULL;
  }
  uint16_t key[K_COUNT] = {0};
  for (uint32_t i = 0; i + 4 <= bytes; i += 4) {
    uint32_t attribute = le16(link.p + 30 + i);
    if (attribute && attribute < K_COUNT) key[attribute] = (uint16_t)le16(link.p + 32 + i);
  }
  size_t found = c->rendition_count;
  for (size_t i = 0; i < c->rendition_count && c->renditions[i].key[K_IDENTIFIER] <= key[K_IDENTIFIER]; i++) {
    if (!memcmp(c->renditions[i].key, key, sizeof key)) found = i;
  }
  Record atlas;
  *why = "a missing packed image";
  if (found == c->rendition_count || !record(c->renditions[found].value, &atlas) || atlas.layout == 1003) return NULL;
  *why = "a damaged reference to a packed image";
  if (atlas.width > MAX_SIDE || atlas.height > MAX_SIDE || x > atlas.width || w > atlas.width - x || y > atlas.height ||
      h > atlas.height - y) {
    return NULL;
  }
  Atlas *use = NULL;
  for (int i = 0; i < 4; i++) {
    if (c->atlases[i].pixels && c->atlases[i].rendition == found) use = &c->atlases[i];
  }
  if (!use) {
    uint8_t *pixels = decode(&atlas, why);
    if (!pixels) return NULL;
    use = &c->atlases[c->next_atlas++ % 4];
    free(use->pixels);
    *use = (Atlas){(uint32_t)found, pixels, 0};
  }
  uint8_t *out = malloc((size_t)w * h * 4);
  *why = out ? NULL : "out of memory";
  // The rectangle's origin is at the bottom left.
  for (uint32_t i = 0; out && i < h; i++) {
    memcpy(out + 4 * (size_t)w * i, use->pixels + 4 * ((size_t)atlas.width * (atlas.height - y - h + i) + x),
           4 * (size_t)w);
  }
  return out;
}
