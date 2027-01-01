// See Stage.h.
#include "Stage.h"
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { DEEPEST = 128, BLOCK_SIZE = 1 << 16, MOST_FIELDS = 4096, LONGEST_NAME = 4096 };  // of a part: each is looked for in a list
static const size_t MOST_MEMORY = (size_t)512 << 20;
typedef struct Block { struct Block *next; size_t used, size; _Alignas(16) uint8_t bytes[]; } Block;
struct ApxLayer {
  const uint8_t *data;
  size_t size, taken;
  Block *blocks;
  ApxSpec *root, **table;  // the specs by parent, kind and name
  uint32_t specs, room;
  // of a binary file
  const char **tokens;
  const uint32_t *strings;
  ApxSpec *paths;
  uint32_t token_count, string_count, path_count, version;
  char why[160];
};
static int fail(ApxLayer *l, const char *what, ...) {
  va_list a;
  va_start(a, what);
  if (!l->why[0]) vsnprintf(l->why, sizeof l->why, what, a);
  va_end(a);
  return 0;
}
static void *take(ApxLayer *l, size_t count, size_t size) {  // zeroed, and there until the layer goes; NULL once a file takes too much
  if (count > MOST_MEMORY / size) return fail(l, "it needs too much memory"), NULL;
  size_t n = (count * size + 15) & ~(size_t)15;
  if (!n) n = 16;
  if (!l->blocks || l->blocks->size - l->blocks->used < n) {
    size_t room = n > BLOCK_SIZE / 4 ? n : BLOCK_SIZE;
    if (l->taken + room > MOST_MEMORY) return fail(l, "it needs too much memory"), NULL;
    Block *b = calloc(1, sizeof *b + room);
    if (!b) return fail(l, "there is no memory for it"), NULL;
    l->taken += room, b->size = room;
    if (room == n && l->blocks) b->next = l->blocks->next, l->blocks->next = b, b->used = n;  // the open block stays in front
    else b->next = l->blocks, l->blocks = b, b->used = n;
    return b->bytes;
  }
  void *p = l->blocks->bytes + l->blocks->used;
  l->blocks->used += n;
  return p;
}
static char *word(ApxLayer *l, const char *s, size_t n) {
  char *w = take(l, n + 1, 1);
  if (w) memcpy(w, s, n);
  return w;
}
static uint32_t hash_of(const ApxSpec *parent, int kind, const char *name) {
  uint32_t h = 2166136261u ^ (uint32_t)((uintptr_t)parent >> 4) ^ (uint32_t)kind << 28;
  for (; *name; name++) h = (h ^ (uint8_t)*name) * 16777619u;
  return h ^ h >> 15;
}
static ApxSpec **place(const ApxLayer *l, const ApxSpec *parent, int kind, const char *name) {
  uint32_t h = hash_of(parent, kind, name) & (l->room - 1);
  while (l->table[h] && (l->table[h]->parent != parent || l->table[h]->kind != kind || strcmp(l->table[h]->name, name))) h = (h + 1) & (l->room - 1);
  return l->table + h;
}
static int enter(ApxLayer *l, ApxSpec *s) {  // among those of its parent; 0 if there is one of that name, too
  if (l->specs * 2 >= l->room) {
    uint32_t room = l->room ? l->room * 2 : 1024, old = l->room;
    ApxSpec **now = room <= 1u << 27 ? calloc(room, sizeof *now) : NULL, **was = l->table;
    if (!now) return fail(l, "it has too many parts");
    l->table = now, l->room = room;
    for (uint32_t i = 0; i < old; i++) if (was[i]) *place(l, was[i]->parent, was[i]->kind, was[i]->name) = was[i];
    free(was);
  }
  ApxSpec **at = place(l, s->parent, s->kind, s->name);
  if (*at) return 0;
  *at = s, l->specs++;
  if (s->parent->last) s->parent->last->next = s;
  else s->parent->first = s;
  s->parent->last = s;
  return 1;
}
const ApxSpec *apx_layer_root(const ApxLayer *l) { return l->root; }
const ApxSpec *apx_child(const ApxLayer *l, const ApxSpec *of, int kind, const char *name) { return of && l->room ? *place(l, of, kind, name) : NULL; }

// ---- Binary files ----
static uint32_t u32(const uint8_t *p) { uint32_t v; return memcpy(&v, p, 4), v; }
static uint64_t u64(const uint8_t *p) { uint64_t v; return memcpy(&v, p, 8), v; }
typedef struct { ApxLayer *l; size_t at, end; int bad; } Bytes;  // reading from a place of the file; what is beyond the end is 0
static const uint8_t *next(Bytes *b, uint64_t n) {
  if (b->bad || n > b->end - b->at) return b->bad = 1, NULL;
  const uint8_t *p = b->l->data + b->at;
  return b->at += n, p;
}
static uint32_t next32(Bytes *b) { const uint8_t *p = next(b, 4); return p ? u32(p) : 0; }
static uint64_t next64(Bytes *b) { const uint8_t *p = next(b, 8); return p ? u64(p) : 0; }
static Bytes bytes_at(ApxLayer *l, uint64_t at) { return (Bytes){l, at <= l->size ? at : 0, l->size, at > l->size}; }

static size_t unpacked(const uint8_t *s, size_t n, uint8_t *to, size_t room) {  // a block of LZ4; how many bytes it made, SIZE_MAX if it is damaged
  const uint8_t *end = s + n;
  size_t made = 0;
  while (s < end) {
    uint8_t token = *s++, more;
    size_t count = token >> 4, back;
    if (count == 15) do { if (s == end) return SIZE_MAX; count += more = *s++; } while (more == 255);
    if (count > (size_t)(end - s) || count > room - made) return SIZE_MAX;
    memcpy(to + made, s, count), made += count, s += count;
    if (s == end) break;  // the last has no copy
    if (end - s < 2) return SIZE_MAX;
    back = s[0] | s[1] << 8, s += 2, count = (token & 15) + 4;
    if ((token & 15) == 15) do { if (s == end) return SIZE_MAX; count += more = *s++; } while (more == 255);
    if (!back || back > made || count > room - made) return SIZE_MAX;
    for (; count; count--, made++) to[made] = to[made - back];
  }
  return made;
}
// The packed bytes of the file from b on, n of them: they become `room` bytes at most. The caller frees them.
static uint8_t *unpack(Bytes *b, uint64_t n, uint64_t room, size_t *made) {
  const uint8_t *p = next(b, n);
  if (!p || n < 1) return b->bad = 1, NULL;
  int chunks = *p++;
  n--;
  if (room > n * 255 + 64) room = n * 255 + 64;  // more cannot come out
  if (room > MOST_MEMORY) return b->bad = 1, NULL;
  uint8_t *to = malloc(room + 1);
  if (!to) return b->bad = 1, NULL;
  *made = 0;
  if (!chunks) *made = unpacked(p, n, to, room);
  else
    for (; chunks; chunks--) {
      uint32_t size = n >= 4 ? u32(p) : UINT32_MAX;
      size_t m = n >= 4 && size <= n - 4 ? unpacked(p + 4, size, to + *made, room - *made) : SIZE_MAX;
      if (m == SIZE_MAX) { *made = m; break; }
      *made += m, p += 4 + size, n -= 4 + size;
    }
  if (*made == SIZE_MAX) return free(to), b->bad = 1, NULL;
  return to;
}
static int64_t whole(const uint8_t *p, int size) {
  switch (size) {
    case 1: return (int8_t)*p;
    case 2: { int16_t v; return memcpy(&v, p, 2), v; }
    case 4: return (int32_t)u32(p);
    default: return (int64_t)u64(p);
  }
}
// Whole numbers, packed as differences: each is the most common one, or a quarter, a half or all as wide as the type. The caller frees them.
static int64_t *integers(Bytes *b, uint64_t count, int size) {
  uint64_t packed = next64(b);
  if (b->bad || count > MOST_MEMORY / 8 || packed > b->end - b->at || count / 4 > packed * 255 + 64) return b->bad = 1, NULL;
  size_t made = 0;
  uint8_t *raw = unpack(b, packed, size + (count * 2 + 7) / 8 + count * size, &made);
  int64_t *out = raw ? malloc((count + 1) * sizeof *out) : NULL;
  size_t codes = size, at = codes + (count * 2 + 7) / 8;
  if (!out || (count && at > made)) return free(raw), free(out), b->bad = 1, NULL;
  int64_t common = count ? whole(raw, size) : 0;
  uint64_t now = 0;
  for (uint64_t i = 0; i < count; i++) {
    int code = raw[codes + i / 4] >> i % 4 * 2 & 3, wide = code == 1 ? size / 4 : code == 2 ? size / 2 : size;
    if (!code) now += (uint64_t)common;
    else if ((size_t)wide > made - at) return free(raw), free(out), b->bad = 1, NULL;
    else now += (uint64_t)whole(raw + at, wide), at += wide;
    out[i] = size == 4 ? (int32_t)now : (int64_t)now;
  }
  return free(raw), out;
}
static double half(uint16_t h) {
  int e = h >> 10 & 31, m = h & 1023;
  double v = e == 31 ? (m ? NAN : INFINITY) : e ? ldexp(1024 + m, e - 25) : ldexp(m, -24);
  return h & 0x8000 ? -v : v;
}
enum { NOT, U8, I32, U32, I64, U64, F16, F32, F64 };
static double number(const uint8_t *p, int type) {
  float f;
  double d;
  switch (type) {
    case U8: return *p;
    case I32: return (int32_t)u32(p);
    case U32: return u32(p);
    case I64: return (int64_t)u64(p);
    case U64: return u64(p);
    case F16: return half(p[0] | p[1] << 8);
    case F32: return memcpy(&f, p, 4), f;
    default: return memcpy(&d, p, 8), d;
  }
}
static const uint8_t wide[] = {0, 1, 4, 4, 8, 8, 2, 4, 8};
enum { BOOLEAN = 1, INT64 = 5, HALF = 7, FLOAT = 8, DOUBLE = 9, STRING = 10, TOKEN = 11, ASSET = 12, MATRIX2 = 13, MATRIX4 = 15, QUATERNION = 16, QUATERNION_LAST = 18, DICTIONARY = 31, TOKENS = 32, STRINGS = 33, PATHS = 34, REFERENCES = 35,
       PATH_LIST = 40, TOKEN_LIST = 41, SPECIFIER = 42, VARIABILITY = 44, SELECTION = 45, SAMPLES = 46, PAYLOAD = 47, DOUBLES = 48, OFFSETS = 49, STRING_LIST = 50, BLOCKED = 51, VALUE = 52, PAYLOADS = 55, TIME = 56 };
static int shape_of(int type, uint8_t *sides) {  // which numbers, and how many; NOT: something else
  static const uint8_t plain[] = {NOT, U8, U8, I32, U32, I64, U64, F16, F32, F64}, vectors[] = {F64, F32, F16, I32};
  *sides = 1;
  if (type >= BOOLEAN && type <= DOUBLE) return plain[type];
  if (type == TIME) return F64;
  if (type >= SPECIFIER && type <= VARIABILITY) return I32;
  if (type >= MATRIX2 && type <= MATRIX4) return *sides = (type - 11) * (type - 11), F64;
  if (type >= QUATERNION && type <= QUATERNION_LAST) return *sides = 4, vectors[type - QUATERNION];
  if (type > QUATERNION_LAST && type < DICTIONARY) return *sides = 2 + (type - 19) / 4, vectors[(type - 19) % 4];
  return NOT;
}
static const char *token(ApxLayer *l, uint64_t i) { return i < l->token_count ? l->tokens[i] : ""; }
static const char *string(ApxLayer *l, uint64_t i) { return i < l->string_count ? token(l, l->strings[i]) : ""; }
static const char *path_of(ApxLayer *l, uint64_t i) {  // as a text
  if (i >= l->path_count || !l->paths[i].kind) return "";
  const ApxSpec *up[DEEPEST + 2];
  size_t n = 0, length = 0;
  for (const ApxSpec *s = l->paths + i; s->parent && n < DEEPEST + 2; s = s->parent) up[n++] = s, length += strlen(s->name) + 1;
  if (!n) return "/";
  char *out = take(l, length + 1, 1), *o = out;
  while (out && n--) {
    if (up[n]->kind == APX_CHOICES || up[n]->kind == APX_CHOICE) continue;  // targets are not within a variant's braces
    *o++ = up[n]->kind == APX_PROPERTY ? '.' : '/';
    size_t k = strlen(up[n]->name);
    memcpy(o, up[n]->name, k), o += k;
  }
  return out ? out : "";
}
static int words_of(ApxLayer *l, Bytes *b, int type, uint64_t count, const char ***to, uint32_t *have) {  // adds them to what is there
  if (b->bad || count > (b->end - b->at) / 4 || count + *have > UINT32_MAX) return b->bad = 1, 0;
  const char **now = take(l, *have + count, sizeof *now);
  if (!now) return 0;
  if (*have) memcpy(now, *to, *have * sizeof *now);
  for (uint64_t i = 0; i < count; i++) {
    uint32_t k = next32(b);
    now[*have + i] = type == TOKEN ? token(l, k) : type == PATHS ? path_of(l, k) : string(l, k);
  }
  return *to = now, *have += count, 1;
}
static uint64_t entry(Bytes *b) {  // of a dictionary, after its name: how far away the value is, which may have its parts before it; the next entry is behind it
  uint64_t from = b->at, by = next64(b);
  if (b->bad || by < 8 || by > b->end - from) return b->bad = 1, 0;  // it only goes on: one that goes back would never end
  b->at = from + by;
  return next64(b);
}
static int arcs_of(ApxLayer *l, Bytes *b, int type, uint64_t count, ApxArc **to, uint32_t *have) {
  if (b->bad || count > (b->end - b->at) / 8 || count + *have > UINT32_MAX) return b->bad = 1, 0;
  ApxArc *now = take(l, *have + count, sizeof *now);
  if (!now) return 0;
  if (*have) memcpy(now, *to, *have * sizeof *now);
  for (uint64_t i = 0; i < count; i++) {
    ApxArc *a = now + *have + i;
    a->file = string(l, next32(b));
    uint32_t k = next32(b);
    a->path = k < l->path_count && l->paths[k].parent ? path_of(l, k) : "";
    a->scale = 1;
    if (l->version >= 800 || type == REFERENCES) {
      const uint8_t *p = next(b, 16);
      if (p) a->offset = number(p, F64), a->scale = number(p + 8, F64);
    }
    if (type != REFERENCES) continue;
    uint64_t own = next64(b);  // data of its own, which means nothing
    if (own > (b->end - b->at) / 12) b->bad = 1;
    for (; own && !b->bad; own--) next32(b), entry(b);
  }
  return *to = now, *have += count, 1;
}
static int read_at(ApxLayer *l, ApxDatum *d, int depth) {  // what a datum of a binary file stands for
  uint64_t rep = d->where, payload = rep & 0xffffffffffffull;
  int type = rep >> 48 & 255, list = rep >> 63, inside = rep >> 62 & 1, packed = rep >> 61 & 1;
  uint8_t small[8] = {0}, sides;
  memcpy(small, &payload, 6);
  d->where = 0;
  if (type == BLOCKED) return d->kind = APX_BLOCK, 1;
  Bytes b = bytes_at(l, payload);
  int shape = shape_of(type, &sides);
  if (type == DOUBLES || type == OFFSETS) shape = F64, list = 1, sides = type - DOUBLES + 1;
  if (shape && inside) {
    double *n = take(l, sides, sizeof *n);
    if (!n) return 0;
    int across = type >= MATRIX2 && type <= MATRIX4 ? type - 11 : 0;
    if (across) for (int i = 0; i < across; i++) n[i * across + i] = (int8_t)small[i];
    else if (sides * wide[shape] <= 4) for (int i = 0; i < sides; i++) n[i] = number(small + i * wide[shape], shape);
    else if (sides == 1) *n = number(small, shape == F64 ? F32 : shape == U64 ? U32 : I32);
    else for (int i = 0; i < sides; i++) n[i] = (int8_t)small[i];
    return d->kind = APX_NUMBERS, d->sides = sides, d->count = 1, d->numbers = n, 1;
  }
  if (shape) {
    if (list && !payload) return d->kind = APX_NUMBERS, d->sides = sides, d->list = 1, 1;
    if (list && l->version < 500) next(&b, 4);
    uint64_t count = !list ? 1 : l->version < 700 ? next32(&b) : next64(&b);
    if (b.bad || count > UINT32_MAX / 16 || (!packed && count > (l->size - b.at) / (sides * wide[shape]))) return 0;
    double *n = NULL;
    if (!packed) {
      const uint8_t *p = next(&b, count * sides * wide[shape]);
      n = p ? take(l, count * sides, sizeof *n) : NULL;
      for (uint64_t i = 0; n && i < count * sides; i++) n[i] = number(p + i * wide[shape], shape);
    } else {
      if (sides != 1 || shape == U8) return 0;
      int real = shape >= F16;
      const uint8_t *how = real ? next(&b, 1) : NULL, *table = NULL;
      uint32_t entries = 0;
      if (real && (!how || (*how != 'i' && *how != 't'))) return 0;
      if (real && *how == 't') { entries = next32(&b), table = next(&b, (uint64_t)entries * wide[shape]); if (!table) return 0; }
      int64_t *k = integers(&b, count, !real && wide[shape] == 8 ? 8 : 4);
      n = k ? take(l, count, sizeof *n) : NULL;
      for (uint64_t i = 0; n && i < count; i++)
        n[i] = !table ? shape == U32 ? (uint32_t)k[i] : shape == U64 ? (double)(uint64_t)k[i] : (double)k[i] : k[i] >= 0 && k[i] < entries ? number(table + k[i] * wide[shape], shape) : 0;
      free(k);
    }
    if (!n) return 0;
    return d->kind = APX_NUMBERS, d->sides = sides, d->list = list, d->count = (uint32_t)count, d->numbers = n, 1;
  }
  const char **words = NULL;
  uint32_t have = 0;
  if (type >= STRING && type <= ASSET && !list) {
    if (!inside) return 0;
    if (!(words = take(l, 1, sizeof *words))) return 0;
    words[0] = type == STRING ? string(l, u32(small)) : token(l, u32(small));
    return d->kind = APX_WORDS, d->count = 1, d->words = words, 1;
  }
  if ((type >= STRING && type <= ASSET) || type == PATH_LIST || type == TOKEN_LIST || type == STRING_LIST) {
    d->list = 1, d->kind = APX_WORDS;
    if (!payload) return 1;
    if (type <= ASSET && l->version < 500) next(&b, 4);
    uint64_t count = type <= ASSET && l->version < 700 ? next32(&b) : next64(&b);
    if (packed) return 0;
    if (!words_of(l, &b, type == TOKEN_LIST ? TOKEN : type == PATH_LIST ? PATHS : type == STRING_LIST ? STRING : type == ASSET && l->version >= 700 ? STRING : type, count, &words, &have)) return d->kind = 0;
    return d->words = words, d->count = have, 1;
  }
  if (type == TOKENS || type == STRINGS || type == PATHS || type == REFERENCES || type == PAYLOADS) {  // lists that change others: what they add stays
    const uint8_t *how = next(&b, 1);
    if (!how) return 0;
    ApxArc *arcs = NULL;
    int arc = type == REFERENCES || type == PAYLOADS;
    // given, added, put before, put after; what follows only takes away or sorts
    for (int bit = 1; bit < 7; bit = bit == 1 ? 2 : bit == 2 ? 5 : bit + 1)
      if (*how >> bit & 1 && !(arc ? arcs_of(l, &b, type, next64(&b), &arcs, &have) : words_of(l, &b, type == TOKENS ? TOKEN : type == PATHS ? PATHS : STRING, next64(&b), &words, &have))) return 0;
    if (b.bad) return 0;
    d->kind = arc ? APX_ARCS : APX_WORDS, d->list = 1, d->count = have;
    if (arc) d->arcs = arcs;
    else d->words = words;
    return 1;
  }
  if (type == PAYLOAD) {
    ApxArc *arc = NULL;
    return arcs_of(l, &b, type, 1, &arc, &have) && !b.bad && (d->kind = APX_ARCS, d->count = 1, d->arcs = arc, 1);
  }
  if (type == SELECTION) {
    uint64_t count = next64(&b);
    if (count > (l->size - b.at) / 8) return 0;
    ApxField *f = take(l, count, sizeof *f);
    ApxDatum *to = f ? take(l, count, sizeof *to) : NULL;
    for (uint64_t i = 0; to && i < count; i++) {
      f[i].name = string(l, next32(&b)), f[i].datum = to + i, f[i].next = i + 1 < count ? f + i + 1 : NULL;
      if (!(words = take(l, 1, sizeof *words))) return 0;
      words[0] = string(l, next32(&b)), to[i] = (ApxDatum){.kind = APX_WORDS, .count = 1, .words = words};
    }
    return to && (d->kind = APX_FIELDS, d->count = (uint32_t)count, d->fields = count ? f : NULL, 1);
  }
  if (type == DICTIONARY) {
    uint64_t count = inside || !payload ? 0 : next64(&b);
    if (count > (l->size - b.at) / 12) return 0;
    ApxField *f = take(l, count, sizeof *f);
    ApxDatum *to = f ? take(l, count, sizeof *to) : NULL;
    for (uint64_t i = 0; to && i < count; i++) {
      f[i].name = string(l, next32(&b)), f[i].datum = to + i, f[i].next = i + 1 < count ? f + i + 1 : NULL;
      to[i].where = entry(&b);
    }
    return to && (d->kind = APX_FIELDS, d->count = (uint32_t)count, d->fields = count ? f : NULL, 1);
  }
  if (type == SAMPLES) {
    Bytes c = bytes_at(l, payload + next64(&b));
    ApxDatum times = {.where = next64(&c)};
    size_t from = c.at;
    if (c.bad || (times.where >> 48 & 255) == SAMPLES || !read_at(l, &times, depth) || times.kind != APX_NUMBERS || times.sides != 1) return 0;
    c = bytes_at(l, from + next64(&c));
    uint64_t count = next64(&c);
    if (c.bad || count != times.count || count > (l->size - c.at) / 8) return 0;
    ApxDatum *to = take(l, count, sizeof *to);
    if (!to) return 0;
    for (uint64_t i = 0; i < count; i++) to[i].where = next64(&c);
    return d->kind = APX_SAMPLES, d->count = (uint32_t)count, d->samples.times = times.numbers, d->samples.at = to, 1;
  }
  if (type == VALUE && depth < 8) return (d->where = next64(&b)) && read_at(l, d, depth + 1);
  return 0;  // splines, relocations, and what programs of others keep for themselves
}
static const ApxDatum *known(ApxLayer *l, ApxDatum *d) {
  if (d && d->where && !read_at(l, d, 0)) *d = (ApxDatum){0};
  return d && d->kind ? d : NULL;
}
const ApxDatum *apx_field(ApxLayer *l, const ApxSpec *of, const char *name) {
  for (const ApxField *f = of ? of->fields : NULL; f; f = f->next) if (!strcmp(f->name, name)) return known(l, f->datum);
  return NULL;
}
const ApxDatum *apx_entry(ApxLayer *l, const ApxDatum *d, const char *key) {
  for (const ApxField *f = d && d->kind == APX_FIELDS ? d->fields : NULL; f; f = f->next) if (!strcmp(f->name, key)) return known(l, f->datum);
  return NULL;
}
const ApxDatum *apx_said(ApxLayer *l, const ApxField *f) { return known(l, f->datum); }
const ApxDatum *apx_sample(ApxLayer *l, const ApxDatum *d, uint32_t i) { return d && d->kind == APX_SAMPLES && i < d->count ? known(l, d->samples.at + i) : NULL; }

static int section(ApxLayer *l, const char *name, Bytes *b) {
  Bytes t = bytes_at(l, u64(l->data + 16));
  uint64_t n = next64(&t);
  for (; n && !t.bad; n--) {
    const uint8_t *p = next(&t, 32);
    if (!p || strncmp((const char *)p, name, 16)) continue;
    uint64_t at = u64(p + 16), size = u64(p + 24);
    if (at > l->size || size > l->size - at) return 0;
    return *b = (Bytes){l, at, at + size, 0}, 1;
  }
  return 0;
}
static int paths(ApxLayer *l, const int64_t *index, const int64_t *element, const int64_t *jump, uint64_t count) {
  // Each path is a step from the one it is in. What follows a path in the lists is in it, or beside it; when it has both, the jump says where the one beside it is.
  uint32_t *later = malloc((count + 1) * 2 * sizeof *later), waiting = 0;  // of a place in the lists and the path it is in
  uint8_t *seen = calloc(count + 1, 1);
  int done = later && seen;
  ApxSpec *in = NULL;
  for (uint64_t x = 0; done;) {
    if (x >= count || seen[x] || index[x] < 0 || index[x] >= l->path_count || l->paths[index[x]].kind) { done = fail(l, "its paths are damaged"); break; }
    seen[x] = 1;
    ApxSpec *s = l->paths + index[x];
    if (!in) s->kind = APX_ROOT, s->name = "", l->root = s;
    else {
      int64_t e = element[x];
      const char *n = token(l, e < 0 ? -e : e), *equals;
      size_t length = strlen(n);
      s->kind = e < 0 ? APX_PROPERTY : APX_PRIM, s->name = n, s->parent = in, s->depth = in->depth + 1;
      if (s->depth > DEEPEST || length > LONGEST_NAME) { done = fail(l, "it is too deep"); break; }
      if (e >= 0 && n[0] == '{' && length > 2 && n[length - 1] == '}' && (equals = strchr(n, '='))) {
        s->kind = equals + 2 == n + length ? APX_CHOICES : APX_CHOICE;
        s->name = s->kind == APX_CHOICES ? word(l, n + 1, length - 3) : word(l, n + 1, length - 2);  // a choice is "set=choice" until it is with its set
        if (!s->name) { done = 0; break; }
      }
    }
    int64_t j = jump[x];
    if (j > 0 && (uint64_t)j < count - x) later[waiting * 2] = (uint32_t)(x + j), later[waiting * 2 + 1] = (uint32_t)(in ? in - l->paths : UINT32_MAX), waiting++;
    else if (j > 0) { done = fail(l, "its paths are damaged"); break; }
    if (j > 0 || j == -1) in = s, x++;
    else if (j == 0) x++;
    else if (waiting) waiting--, x = later[waiting * 2], in = later[waiting * 2 + 1] == UINT32_MAX ? NULL : l->paths + later[waiting * 2 + 1];
    else break;
    if (!in) done = fail(l, "its paths are damaged");  // only one is at the top
  }
  free(later), free(seen);
  return done;
}
static int binary(ApxLayer *l) {
  if (l->size < 88) return fail(l, "it ends too early");
  l->version = l->data[8] * 100000 + l->data[9] * 100 + l->data[10];
  if (l->version < 400 || l->data[8]) return fail(l, "its version %d.%d.%d is not known", l->data[8], l->data[9], l->data[10]);
  Bytes b;
  if (!section(l, "TOKENS", &b)) return fail(l, "it has no words");
  uint64_t count = next64(&b), size = next64(&b), packed = next64(&b);
  size_t made = 0;
  uint8_t *text = unpack(&b, packed, size, &made);
  if (!text || count > made) return free(text), fail(l, "its words are damaged");
  char *all = word(l, (char *)text, made);
  free(text);
  if (!all || !(l->tokens = take(l, count, sizeof *l->tokens))) return 0;
  for (size_t at = 0; l->token_count < count && at < made; at += strlen(all + at) + 1) l->tokens[l->token_count++] = all + at;
  if (l->token_count != count) return fail(l, "its words are damaged");
  if (section(l, "STRINGS", &b)) {
    count = next64(&b);
    const uint8_t *p = b.bad || count > (b.end - b.at) / 4 ? NULL : next(&b, count * 4);
    uint32_t *s = p ? take(l, count, 4) : NULL;
    if (!s) return fail(l, "its texts are damaged");
    memcpy(s, p, count * 4), l->strings = s, l->string_count = (uint32_t)count;
  }
  int64_t *names = NULL, *sets = NULL, *element = NULL, *jump = NULL, *form = NULL;
  uint8_t *reps = NULL;
  uint64_t fields = 0, in_sets = 0;
  ApxDatum *data = NULL;
  ApxField *of = NULL;
  int done = 1;
  if (section(l, "FIELDS", &b)) {
    fields = next64(&b), names = integers(&b, fields, 4), size = next64(&b);
    reps = b.bad ? NULL : unpack(&b, size, fields * 8, &made);
    done = reps && made >= fields * 8 && (data = take(l, fields, sizeof *data));
    for (uint64_t i = 0; done && i < fields; i++) data[i].where = u64(reps + i * 8);
  }
  if (done && section(l, "FIELDSETS", &b)) {
    in_sets = next64(&b), sets = integers(&b, in_sets, 4), done = sets && (of = take(l, in_sets, sizeof *of));
    for (uint64_t i = 0, run = 0; done && i < in_sets; i++) {
      if (sets[i] < 0 || (uint64_t)sets[i] >= fields) { run = 0; continue; }
      if (++run > MOST_FIELDS) done = fail(l, "a part of it has too many fields");
      of[i] = (ApxField){token(l, names[sets[i]]), data + sets[i], i + 1 < in_sets && sets[i + 1] >= 0 && (uint64_t)sets[i + 1] < fields ? of + i + 1 : NULL};
    }
  }
  free(names), free(reps);
  if (!done) return free(sets), fail(l, "its fields are damaged");
  if (!section(l, "PATHS", &b)) return free(sets), fail(l, "it has no paths");
  count = next64(&b);
  uint64_t encoded = next64(&b);
  int64_t *index = integers(&b, encoded, 4);
  element = index ? integers(&b, encoded, 4) : NULL, jump = element ? integers(&b, encoded, 4) : NULL;
  done = jump && count < UINT32_MAX && encoded && (l->paths = take(l, count, sizeof *l->paths)) ? (l->path_count = (uint32_t)count, paths(l, index, element, jump, encoded)) : fail(l, "its paths are damaged");
  free(index), free(element), free(jump);
  index = NULL;
  if (done && section(l, "SPECS", &b)) {
    count = next64(&b), index = integers(&b, count, 4);
    int64_t *set = index ? integers(&b, count, 4) : NULL;
    form = set ? integers(&b, count, 4) : NULL;
    if (!form) done = fail(l, "its parts are damaged");
    static const uint8_t kinds[] = {[1] = APX_PROPERTY, [6] = APX_PRIM, [7] = APX_ROOT, [8] = APX_PROPERTY, [10] = APX_CHOICE, [11] = APX_CHOICES};
    uint8_t *known_ = done ? calloc(l->path_count + 1, 1) : NULL;
    for (uint64_t i = 0; known_ && i < count; i++) {
      if (index[i] < 0 || index[i] >= l->path_count || form[i] < 0 || form[i] > 11 || !kinds[form[i]]) continue;
      ApxSpec *s = l->paths + index[i];
      if (s->kind != kinds[form[i]]) continue;
      known_[index[i]] = 1;
      if (set[i] >= 0 && (uint64_t)set[i] < in_sets && of[set[i]].name) s->fields = of + set[i];
    }
    // in the order of the paths, and a variant to the set that it is of: the file has it beside that
    for (int pass = 0; known_ && pass < 2; pass++)
      for (uint32_t i = 0; i < l->path_count; i++) {
        ApxSpec *s = l->paths + i;
        if (!known_[i] || !s->parent || (s->kind == APX_CHOICE) != pass) continue;
        if (pass) {
          char *equals = strchr(s->name, '=');
          const char *choice = equals + 1;
          char *name = word(l, s->name, equals - s->name);
          const ApxSpec *its = name ? apx_child(l, s->parent, APX_CHOICES, name) : NULL;
          if (!its) continue;
          s->parent = (ApxSpec *)its, s->name = choice;
        }
        if (!enter(l, s) && l->why[0]) { done = 0; break; }
      }
    if (!known_) done = 0;
    free(set), free(form), free(known_);
  }
  free(index), free(sets);
  return done && l->root ? 1 : fail(l, "it has nothing in it");
}

// ---- Texts ----
typedef struct {
  ApxLayer *l;
  const char *p, *end;
  double *number;  // of the value that is being read; those of the values it is in come before them
  const char **word;
  size_t numbers, number_room, words, word_room;
  int depth;
} Text;
static int wrong(Text *t, const char *what) {
  int line = 1;
  for (const char *p = (const char *)t->l->data; p < t->p && p < t->end; p++) line += *p == '\n';
  return fail(t->l, "line %d: %s", line, what);
}
static void skip(Text *t) {  // spaces, ends of lines, and remarks
  while (t->p < t->end) {
    char c = *t->p;
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r') t->p++;
    else if (c == '#' || (c == '/' && t->end - t->p > 1 && t->p[1] == '/')) while (t->p < t->end && *t->p != '\n' && *t->p != '\r') t->p++;
    else if (c == '/' && t->end - t->p > 1 && t->p[1] == '*') {
      for (t->p += 2; t->p < t->end && !(*t->p == '*' && t->end - t->p > 1 && t->p[1] == '/');) t->p++;
      t->p = t->end - t->p > 2 ? t->p + 2 : t->end;
    } else break;
  }
}
static char look(Text *t) { return skip(t), t->p < t->end ? *t->p : 0; }
static int got(Text *t, char c) { return look(t) == c && c ? t->p++, 1 : 0; }
static int need(Text *t, char c) { char what[] = "expected ' '"; return got(t, c) ? 1 : (what[10] = c, wrong(t, what)); }
static int of_name(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == ':' || (c & 0x80); }
static size_t name_at(Text *t) {  // how long the name is that is next
  skip(t);
  const char *p = t->p;
  while (p < t->end && of_name(*p)) p++;
  return p - t->p;
}
static int is(Text *t, const char *w) { size_t n = name_at(t); return n == strlen(w) && !memcmp(t->p, w, n); }
static int said(Text *t, const char *w) { return is(t, w) ? t->p += strlen(w), 1 : 0; }
static char *name(Text *t) {
  size_t n = name_at(t);
  if (!n) return wrong(t, "expected a name"), NULL;
  return t->p += n, word(t->l, t->p - n, n);
}
static char *quoted(Text *t) {
  char q = look(t);
  if (q != '"' && q != '\'') return wrong(t, "expected a text"), NULL;
  int three = t->end - t->p > 2 && t->p[1] == q && t->p[2] == q;
  const char *from = t->p + (three ? 3 : 1), *p = from;
  for (;; p++) {
    if (p >= t->end || (!three && *p == '\n')) return wrong(t, "a text has no end"), NULL;
    if (*p == '\\' && p + 1 < t->end) p++;
    else if (*p == q && (!three || (t->end - p > 2 && p[1] == q && p[2] == q))) break;
  }
  char *out = word(t->l, from, p - from), *o = out;
  t->p = p + (three ? 3 : 1);
  if (!out) return NULL;
  static const char from_[] = "abfnrtv", to_[] = "\a\b\f\n\r\t\v";
  for (const char *s = from; s < p; s++) {
    if (*s != '\\' || s + 1 >= p) { *o++ = *s; continue; }
    const char *k = memchr(from_, *++s, 7);
    if (k) *o++ = to_[k - from_];
    else if (*s == 'x' || (*s >= '0' && *s <= '7')) {
      int v = 0, base = *s == 'x' ? 16 : 8, most = base == 16 ? 2 : 3, n = 0;
      for (const char *d = base == 16 ? ++s : s; n < most && d < p; d++, n++) {
        int digit = *d >= '0' && *d <= '9' ? *d - '0' : (*d | 32) >= 'a' && (*d | 32) <= 'f' ? (*d | 32) - 'a' + 10 : 99;
        if (digit >= base) break;
        v = v * base + digit;
      }
      s += n - 1;
      if (v & 255) *o++ = (char)v;
    } else *o++ = *s;
  }
  return *o = 0, out;
}
static char *enclosed(Text *t, char open) {  // a file between @, or a path between < and >
  if (!need(t, open)) return NULL;
  int three = open == '@' && t->end - t->p > 1 && t->p[0] == '@' && t->p[1] == '@';
  if (three) t->p += 2;
  const char *from = t->p;
  char close = open == '<' ? '>' : '@';
  for (;; t->p++) {
    if (t->p >= t->end || *t->p == '\n') return wrong(t, "a file or a path has no end"), NULL;
    if (three ? t->end - t->p > 2 && !memcmp(t->p, "@@@", 3) && !(t->end - t->p > 3 && t->p[3] == '@') : *t->p == close) break;
  }
  char *w = word(t->l, from, t->p - from);
  return t->p += three ? 3 : 1, w;
}
static int push_number(Text *t, double v) {
  if (t->numbers == t->number_room) {
    size_t room = t->number_room ? t->number_room * 2 : 256;
    double *n = room * 8 <= MOST_MEMORY ? realloc(t->number, room * sizeof *n) : NULL;
    if (!n) return fail(t->l, "it needs too much memory");
    t->number = n, t->number_room = room;
  }
  return t->number[t->numbers++] = v, 1;
}
static int push_word(Text *t, const char *w) {
  if (!w) return 0;
  if (t->words == t->word_room) {
    size_t room = t->word_room ? t->word_room * 2 : 64;
    const char **n = room * 8 <= MOST_MEMORY ? realloc(t->word, room * sizeof *n) : NULL;
    if (!n) return fail(t->l, "it needs too much memory");
    t->word = n, t->word_room = room;
  }
  return t->word[t->words++] = w, 1;
}
static int number_next(Text *t, double *v) {
  char c = look(t), s[64];
  size_t n = 0;
  int minus = c == '-';
  if (minus && t->end - t->p > 3 && !memcmp(t->p + 1, "inf", 3)) return t->p += 4, *v = -INFINITY, 1;
  if (said(t, "inf")) return *v = INFINITY, 1;
  if (said(t, "nan")) return *v = NAN, 1;
  while (t->p + n < t->end && n < 63 && ((t->p[n] >= '0' && t->p[n] <= '9') || t->p[n] == '.' || t->p[n] == '-' || t->p[n] == '+' || ((t->p[n] | 32) == 'e' && n))) s[n] = t->p[n], n++;
  s[n] = 0;
  char *e = s;
  if (n) *v = strtod(s, &e);
  return e == s ? wrong(t, "expected a number") : (t->p += e - s, 1);
}
static int items(Text *t, char close, int depth, uint32_t *count, size_t *each, int *even);
static int item(Text *t, int depth) {  // pushes what it has
  char c = look(t);
  double v;
  uint32_t n;
  size_t each;
  int even;
  if (depth > 8) return wrong(t, "a value is too deep");
  if (c == '(' || c == '[') return t->p++, items(t, c == '(' ? ')' : ']', depth, &n, &each, &even);
  if (c == '"' || c == '\'') return push_word(t, quoted(t));
  if (c == '@' || c == '<') return push_word(t, enclosed(t, c));
  if ((c >= '0' && c <= '9') || c == '-' || c == '+' || c == '.' || is(t, "inf") || is(t, "nan")) return number_next(t, &v) && push_number(t, v);
  if (said(t, "true")) return push_number(t, 1);
  if (said(t, "false")) return push_number(t, 0);
  return push_word(t, name(t));
}
static int items(Text *t, char close, int depth, uint32_t *count, size_t *each, int *even) {
  *count = 0, *each = 0, *even = 1;
  while (!got(t, close)) {
    size_t before = t->numbers + t->words;
    if (!item(t, depth + 1)) return 0;
    size_t now = t->numbers + t->words - before;
    if (!*count) *each = now;
    else if (now != *each) *even = 0;
    ++*count;
    if (!got(t, ',') && look(t) != close) return wrong(t, "expected ',' or the end of a list");
  }
  return 1;
}
static int dictionary(Text *t, ApxDatum *to);
static int value(Text *t, ApxDatum *to) {
  size_t numbers = t->numbers, words = t->words, each = 0;
  uint32_t count = 1;
  int even = 1;
  *to = (ApxDatum){0};
  if (said(t, "None")) return to->kind = APX_BLOCK, 1;
  if (look(t) == '{') return dictionary(t, to);
  int list = to->list = look(t) == '[';
  if (list ? !(t->p++, items(t, ']', 0, &count, &each, &even)) : !item(t, 0)) return 0;
  size_t n = t->numbers - numbers, w = t->words - words;
  if (!n && !w) count = 0, each = 1;  // nothing, or brackets with nothing in them
  if (n && w) return wrong(t, "a value has numbers and words in it");
  if (!list) each = n + w;
  if (!even || each > 16) count = (uint32_t)(n + w), each = 1;  // nothing that a scene knows looks like this
  if (w) {
    const char **all = take(t->l, w, sizeof *all);
    if (!all) return 0;
    memcpy(all, t->word + words, w * sizeof *all), to->kind = APX_WORDS, to->words = all, to->count = (uint32_t)w, to->sides = 1;
  } else {
    double *all = take(t->l, n, sizeof *all);
    if (!all) return 0;
    if (n) memcpy(all, t->number + numbers, n * sizeof *all);
    to->kind = APX_NUMBERS, to->numbers = all, to->count = count, to->sides = each;
  }
  return t->numbers = numbers, t->words = words, 1;
}
static int dictionary(Text *t, ApxDatum *to) {
  *to = (ApxDatum){.kind = APX_FIELDS};
  if (++t->depth > DEEPEST) return wrong(t, "it is too deep");
  if (!need(t, '{')) return 0;
  ApxField *last = NULL;
  while (!got(t, '}')) {
    if (got(t, ',') || got(t, ';')) continue;
    ApxField *f = take(t->l, 1, sizeof *f);
    if (!f || !(f->datum = take(t->l, 1, sizeof *f->datum))) return 0;
    char c = look(t);
    if (c == '"' || c == '\'' || c == '<') {  // a table of texts or of paths
      if (!(f->name = c == '<' ? enclosed(t, c) : quoted(t)) || !need(t, ':') || !value(t, f->datum)) return 0;
    } else {
      if (!name(t)) return 0;
      if (got(t, '[') && !need(t, ']')) return 0;
      c = look(t);
      if (!(f->name = c == '"' || c == '\'' ? quoted(t) : name(t)) || !need(t, '=') || !value(t, f->datum)) return 0;
    }
    if (last) last->next = f;
    else to->fields = f;
    last = f, to->count++;
  }
  return t->depth--, 1;
}
static int over(Text *t) {  // passes by what is within a pair of brackets
  int deep = 0;
  do {
    char c = look(t);
    if (!c) return wrong(t, "a bracket is not closed");
    if (c == '"' || c == '\'') { if (!quoted(t)) return 0; continue; }
    deep += c == '{' || c == '(' || c == '[', deep -= c == '}' || c == ')' || c == ']', t->p++;
  } while (deep > 0);
  return 1;
}
static ApxDatum *field(Text *t, ApxSpec *s, const char *name) {  // of that name, made if need be
  int count = 0;
  for (ApxField *f = s->fields; f; f = f->next, count++) if (!strcmp(f->name, name)) return f->datum;
  if (count >= MOST_FIELDS) return wrong(t, "a part has too many fields"), NULL;
  ApxField *f = take(t->l, 1, sizeof *f);
  if (!f || !(f->datum = take(t->l, 1, sizeof *f->datum))) return NULL;
  return f->name = name, f->next = s->fields, s->fields = f, f->datum;
}
static int joined(Text *t, ApxSpec *s, const char *name, ApxDatum add, char how) {  // a list that is put before (p) or after (a) what is there, takes from it (d), or is all of it (0)
  if (how == 'd') return 1;
  ApxDatum *to = field(t, s, name);
  if (!to) return 0;
  if (!how || to->kind != add.kind || !to->count) { if (!how || add.count) *to = add, to->list |= how != 0; return 1; }
  if (to->kind != APX_WORDS && to->kind != APX_ARCS) return *to = add, 1;
  size_t size = to->kind == APX_WORDS ? sizeof *add.words : sizeof *add.arcs, count = (size_t)to->count + add.count;
  uint8_t *all = take(t->l, count, size);
  if (!all) return 0;
  ApxDatum *first = how == 'p' ? &add : to, *second = how == 'p' ? to : &add;
  if (first->count) memcpy(all, first->kind == APX_WORDS ? (const void *)first->words : first->arcs, first->count * size);
  if (second->count) memcpy(all + first->count * size, second->kind == APX_WORDS ? (const void *)second->words : second->arcs, second->count * size);
  to->count = (uint32_t)count, to->list = 1;
  if (to->kind == APX_WORDS) to->words = (const char *const *)all;
  else to->arcs = (const ApxArc *)all;
  return 1;
}
static int arc(Text *t, ApxArc *a) {
  *a = (ApxArc){"", "", 0, 1};
  if (look(t) == '@' && !(a->file = enclosed(t, '@'))) return 0;
  if (look(t) == '<' && !(a->path = enclosed(t, '<'))) return 0;
  if (!got(t, '(')) return 1;
  while (!got(t, ')')) {
    ApxDatum other;
    if (got(t, ';') || got(t, ',')) continue;
    if (said(t, "offset")) { if (!need(t, '=') || !number_next(t, &a->offset)) return 0; }
    else if (said(t, "scale")) { if (!need(t, '=') || !number_next(t, &a->scale)) return 0; }
    else if (!name(t) || !need(t, '=') || !value(t, &other)) return 0;
  }
  return 1;
}
static int arcs(Text *t, ApxDatum *to) {
  *to = (ApxDatum){.kind = APX_ARCS};
  if (said(t, "None")) return 1;
  int list = to->list = got(t, '[');
  ApxArc *all = NULL;
  uint32_t room = 0;
  while (!list || !got(t, ']')) {
    char c = look(t);
    if (c != '@' && c != '<') return wrong(t, "expected a file or a path");
    if (to->count == room) {
      ApxArc *more = take(t->l, room ? (size_t)room * 2 : 2, sizeof *more);
      if (!more) return 0;
      if (room) memcpy(more, all, room * sizeof *more);
      all = more, room = room ? room * 2 : 2, to->arcs = all;
    }
    if (!arc(t, all + to->count++)) return 0;
    if (!list) break;
    if (!got(t, ',') && look(t) != ']') return wrong(t, "expected ',' or the end of a list");
  }
  return 1;
}
static char how_next(Text *t) { return said(t, "prepend") ? 'p' : said(t, "append") || said(t, "add") ? 'a' : said(t, "delete") || said(t, "reorder") ? 'd' : 0; }
static int notes(Text *t, ApxSpec *s) {  // what is in round brackets after a part
  if (!got(t, '(')) return 1;
  while (!got(t, ')')) {
    char c = look(t);
    ApxDatum d;
    if (c == ';' || c == ',') { t->p++; continue; }
    if (c == '"' || c == '\'') { if (!quoted(t)) return 0; continue; }
    char how = how_next(t);
    const char *n = name(t);
    if (!n || !need(t, '=')) return 0;
    int refers = !strcmp(n, "references") || !strcmp(n, "payload") || !strcmp(n, "subLayers");
    if (!(refers ? arcs(t, &d) : value(t, &d)) || !joined(t, s, n, d, how)) return 0;
  }
  return 1;
}
static ApxSpec *part(Text *t, ApxSpec *in, int kind, const char *name) {
  if (!name) return NULL;
  const ApxSpec *is_ = apx_child(t->l, in, kind, name);
  if (is_) return (ApxSpec *)is_;
  if (strlen(name) > LONGEST_NAME) return wrong(t, "a name is too long"), NULL;
  ApxSpec *s = take(t->l, 1, sizeof *s);
  if (!s) return NULL;
  *s = (ApxSpec){.name = name, .kind = kind, .depth = in->depth + 1, .parent = in};
  if (s->depth > DEEPEST) return wrong(t, "it is too deep"), NULL;
  return enter(t->l, s) ? s : NULL;
}
static int timed(Text *t, ApxDatum *to) {
  *to = (ApxDatum){.kind = APX_SAMPLES};
  if (said(t, "None")) return 1;
  if (!need(t, '{')) return 0;
  size_t from = t->numbers, room = 0;
  ApxDatum *all = NULL;
  while (!got(t, '}')) {
    if (got(t, ',')) continue;
    if (to->count == room) {
      ApxDatum *more = take(t->l, room ? room * 2 : 4, sizeof *more);
      if (!more) return 0;
      if (room) memcpy(more, all, room * sizeof *more);
      all = more, room = room ? room * 2 : 4;
    }
    double at;
    if (!number_next(t, &at) || !need(t, ':') || !push_number(t, at) || !value(t, all + to->count++)) return 0;
  }
  // in the order of their times: a text may have them in any
  double *times = take(t->l, to->count, sizeof *times);
  if (!times) return 0;
  if (to->count) memcpy(times, t->number + from, to->count * sizeof *times), t->numbers = from;
  for (uint32_t gap = to->count / 2; gap; gap /= 2)
    for (uint32_t i = gap; i < to->count; i++) {
      double k = times[i];
      ApxDatum d = all[i];
      uint32_t j = i;
      for (; j >= gap && times[j - gap] > k; j -= gap) times[j] = times[j - gap], all[j] = all[j - gap];
      times[j] = k, all[j] = d;
    }
  return to->samples.times = times, to->samples.at = all, 1;
}
static void turn(ApxDatum *d) {  // a text has the real part of a quaternion first
  double *n = (double *)d->numbers;
  if (d->kind == APX_NUMBERS && d->sides == 4) for (uint32_t i = 0; i < d->count; i++, n += 4) { double w = n[0]; n[0] = n[1], n[1] = n[2], n[2] = n[3], n[3] = w; }
}
static int one_word(Text *t, ApxSpec *s, const char *name, const char *w) {
  ApxDatum *d = field(t, s, name);
  const char **words = d ? take(t->l, 1, sizeof *words) : NULL;
  if (!words) return 0;
  return words[0] = w, *d = (ApxDatum){.kind = APX_WORDS, .sides = 1, .count = 1, .words = words}, 1;
}
static int property(Text *t, ApxSpec *in) {
  char how = how_next(t);
  while (said(t, "custom") || said(t, "uniform") || said(t, "varying") || said(t, "config"));
  int link = said(t, "rel");
  char *type = NULL;
  if (!link) {
    if (!(type = name(t))) return 0;
    if (got(t, '[')) {
      if (!need(t, ']')) return 0;
      size_t n = strlen(type);
      char *list = take(t->l, n + 3, 1);
      if (!list) return 0;
      memcpy(list, type, n), memcpy(list + n, "[]", 2), type = list;
    }
  }
  ApxSpec *s = part(t, in, APX_PROPERTY, name(t));
  if (!s || (type && !one_word(t, s, "typeName", type))) return 0;
  ApxDatum d;
  if (got(t, '.')) {
    if (said(t, "timeSamples")) {
      ApxDatum *to = need(t, '=') ? field(t, s, "timeSamples") : NULL;
      if (!to || !timed(t, to)) return 0;
      if (type && !strncmp(type, "quat", 4)) for (uint32_t i = 0; i < to->count; i++) turn(to->samples.at + i);
    } else if (said(t, "connect")) return need(t, '=') && value(t, &d) && joined(t, s, "connectionPaths", d, how);
    else if (said(t, "spline")) return need(t, '=') && field(t, s, "spline") && (look(t) == '{' ? over(t) : value(t, &d));
    else if (!name(t) || !need(t, '=') || !value(t, &d)) return 0;
    return 1;
  }
  if (link && look(t) == '[') return over(t);  // a target on its own, as old files have it
  if (got(t, '=')) {
    if (!value(t, &d)) return 0;
    if (type && !strncmp(type, "quat", 4)) turn(&d);
    if (!joined(t, s, link ? "targetPaths" : "default", d, link ? how : 0)) return 0;
  }
  return notes(t, s);
}
static int contents(Text *t, ApxSpec *in, int top) {
  if (++t->depth > DEEPEST) return wrong(t, "it is too deep");
  while (top ? look(t) != 0 : !got(t, '}')) {
    if (got(t, ';')) continue;
    int kind = said(t, "def") ? 0 : said(t, "over") ? 1 : said(t, "class") ? 2 : -1;
    if (kind >= 0) {
      char *type = NULL;
      if (look(t) != '"' && look(t) != '\'' && !(type = name(t))) return 0;
      ApxSpec *s = part(t, in, APX_PRIM, quoted(t));
      double *n = s ? take(t->l, 1, sizeof *n) : NULL;
      ApxDatum *d = n ? field(t, s, "specifier") : NULL;
      if (!d) return 0;
      *n = kind, *d = (ApxDatum){.kind = APX_NUMBERS, .sides = 1, .count = 1, .numbers = n};
      if ((type && !one_word(t, s, "typeName", type)) || !notes(t, s) || !need(t, '{') || !contents(t, s, 0)) return 0;
    } else if (said(t, "reorder")) {
      ApxDatum d;
      if (!name(t) || !need(t, '=') || !value(t, &d)) return 0;
    } else if (top) return wrong(t, "expected a prim");
    else if (said(t, "variantSet")) {
      ApxSpec *set = part(t, in, APX_CHOICES, quoted(t));
      if (!set || !need(t, '=') || !need(t, '{')) return 0;
      while (!got(t, '}')) {
        ApxSpec *s = part(t, set, APX_CHOICE, quoted(t));
        if (!s || !notes(t, s) || !need(t, '{') || !contents(t, s, 0)) return 0;
      }
    } else if (!property(t, in)) return 0;
  }
  return t->depth--, 1;
}
static int text(ApxLayer *l) {
  Text t = {.l = l, .p = (const char *)l->data, .end = (const char *)l->data + l->size};
  l->root = take(l, 1, sizeof *l->root);
  if (!l->root) return 0;
  *l->root = (ApxSpec){.name = "", .kind = APX_ROOT};
  int done = notes(&t, l->root) && contents(&t, l->root, 1);
  free(t.number), free(t.word);
  return done;
}
ApxLayer *apx_layer_new(const uint8_t *data, size_t size, char why[160]) {
  ApxLayer *l = calloc(1, sizeof *l);
  if (!l) return NULL;
  l->data = data, l->size = size;
  int done = size >= 8 && !memcmp(data, "PXR-USDC", 8) ? binary(l) : size >= 5 && !memcmp(data, "#usda", 5) ? text(l) : fail(l, "it is no layer of OpenUSD");
  if (done) return l;
  if (why) snprintf(why, 160, "%s", l->why[0] ? l->why : "it is damaged");
  return apx_layer_free(l), NULL;
}
void apx_layer_free(ApxLayer *l) {
  if (!l) return;
  for (Block *b = l->blocks, *n; b; b = n) n = b->next, free(b);
  free(l->table), free(l);
}

// ---- Packages ----
int apx_package_next(const uint8_t *d, size_t size, size_t *at, const char **name, size_t *length, const uint8_t **bytes, size_t *count) {
  const uint8_t *p = d + *at;
  if (*at > size || size - *at < 30 || u32(p) != 0x04034b50) return 0;
  size_t n = p[26] | p[27] << 8, more = p[28] | p[29] << 8, stored = u32(p + 18), left = size - *at - 30;
  if (p[8] | p[9] || p[6] & 9 || u32(p + 22) != stored || n + more > left || stored > left - n - more) return 0;  // packages are neither packed nor locked, and say their sizes first
  *name = (const char *)p + 30, *length = n, *bytes = p + 30 + n + more, *count = stored;
  return *at += 30 + n + more + stored, 1;
}
