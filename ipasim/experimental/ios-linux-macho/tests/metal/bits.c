#include <stdlib.h>
#include <string.h>
#include "bits.h"
// ---- Reading ----
typedef struct { const uint8_t *b; uint64_t at, end; bool bad; } In;
typedef struct { uint8_t kind; uint64_t value; } Op;
typedef struct { Op ops[64]; int n; } Abbrev;
typedef struct { uint32_t block; Abbrev a; } About;
static About *about;
static int nabout;
static uint64_t get(In *in, unsigned n) {
  uint64_t v = 0;
  if (n > 64 || in->end - in->at < n) { in->bad = true; return 0; }
  for (unsigned k = 0; k < n; k++, in->at++) v |= (uint64_t)(in->b[in->at >> 3] >> (in->at & 7) & 1) << k;
  return v;
}
static uint64_t get_vbr(In *in, unsigned n) {
  uint64_t v = 0;
  for (unsigned shift = 0; !in->bad; shift += n - 1) {
    uint64_t part = get(in, n);
    if (shift < 64) v |= (part & ((1ull << (n - 1)) - 1)) << shift;
    if (!(part >> (n - 1))) break;
  }
  return v;
}
static void aligned(In *in) { in->at = (in->at + 31) & ~31ull; if (in->at > in->end) in->bad = true; }
static uint64_t get_op(In *in, Op o) { return o.kind == 0 ? o.value : o.kind == 1 ? get(in, (unsigned)o.value) : o.kind == 2 ? get_vbr(in, (unsigned)o.value) : (uint64_t)"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._"[get(in, 6)]; }
static void number(Item *r, uint64_t x) {
  if (r->n % 64 == 0) r->v = realloc(r->v, sizeof *r->v * (size_t)(r->n + 64));
  r->v[r->n++] = x;
}
static Item *item(Item *in) {
  if (in->nitems % 64 == 0) in->items = realloc(in->items, sizeof *in->items * (size_t)(in->nitems + 64));
  Item *i = &in->items[in->nitems++];
  memset(i, 0, sizeof *i);
  return i;
}
static void inside(In *in, Item *out, unsigned width, int depth) {
  Abbrev *own = NULL;
  int n = 0, set = -1;
  for (int k = 0; k < nabout; k++) if (depth && about[k].block == out->code) own = realloc(own, sizeof *own * (size_t)(n + 1)), own[n++] = about[k].a;
  while (!in->bad && (depth || in->end - in->at >= 32)) {
    uint64_t what = get(in, width);
    if (what == 0) { aligned(in); break; }
    if (what == 1) {
      Item *i = item(out);
      i->block = true, i->code = (uint32_t)get_vbr(in, 8);
      unsigned w = (unsigned)get_vbr(in, 4);
      aligned(in);
      get(in, 32);
      if (depth < 16) inside(in, i, w, depth + 1); else in->bad = true;
    } else if (what == 2) {
      Abbrev a = {.n = 0};
      int count = (int)get_vbr(in, 5);
      if (count > 64) { in->bad = true; break; }
      for (; a.n < count; a.n++) {
        if (get(in, 1)) { a.ops[a.n] = (Op){0, get_vbr(in, 8)}; continue; }
        a.ops[a.n].kind = (uint8_t)get(in, 3);
        if (a.ops[a.n].kind <= 2) a.ops[a.n].value = get_vbr(in, 5);
      }
      if (out->code == 0 && depth) about = realloc(about, sizeof *about * (size_t)(nabout + 1)), about[nabout++] = (About){(uint32_t)set, a};
      else own = realloc(own, sizeof *own * (size_t)(n + 1)), own[n++] = a;
    } else {
      Item *i = item(out);
      if (what == 3) {
        i->code = (uint32_t)get_vbr(in, 6);
        for (uint64_t count = get_vbr(in, 6); count-- && !in->bad;) number(i, get_vbr(in, 6));
      } else {
        if (what - 4 >= (uint64_t)n) { in->bad = true; break; }
        const Abbrev *a = &own[what - 4];
        bool first = true;
        for (int k = 0; k < a->n; k++) {
          uint64_t count = 1;
          Op o = a->ops[k];
          if (o.kind == 5) {
            i->blob_bytes = (uint32_t)get_vbr(in, 6);
            aligned(in);
            if (in->bad || i->blob_bytes > (in->end - in->at) / 8) { in->bad = true; break; }
            i->blob = malloc(i->blob_bytes + 1);
            memcpy(i->blob, in->b + in->at / 8, i->blob_bytes);
            in->at += i->blob_bytes * 8ull;
            aligned(in);
            continue;
          }
          if (o.kind == 3) count = get_vbr(in, 6), o = a->ops[++k];
          while (count-- && !in->bad) { uint64_t x = get_op(in, o); if (first) i->code = (uint32_t)x, first = false; else number(i, x); }
        }
      }
      if (out->code == 0 && depth && i->code == 1 && i->n) set = (int)i->v[0];
    }
  }
  free(own);
}
Item *bits_read(const uint8_t *bytes, size_t n) {
  if (n < 8 || memcmp(bytes, "BC\xC0\xDE", 4)) return NULL;
  In in = {bytes, 32, n * 8, false};
  Item *top = calloc(1, sizeof *top);
  inside(&in, top, 2, 0);
  free(about), about = NULL, nabout = 0;
  if (in.bad) { bits_free(top); return NULL; }
  return top;
}
static void empty(Item *i) {
  for (int k = 0; k < i->nitems; k++) empty(&i->items[k]);
  free(i->items); free(i->v); free(i->blob);
}
void bits_free(Item *top) { if (top) empty(top); free(top); }
Item *bits_add(Item *in, bool block, uint32_t code, const uint64_t *v, int n) {
  Item *i = item(in);
  i->block = block, i->code = code;
  for (int k = 0; k < n; k++) number(i, v[k]);
  return i;
}
// ---- Writing ----
typedef struct { uint8_t *b; uint64_t at; size_t room; } Out;
static void put(Out *o, uint64_t v, unsigned n) {
  if (o->at / 8 + 16 > o->room) { size_t before = o->room; o->room = o->room * 2 + 4096; o->b = realloc(o->b, o->room); memset(o->b + before, 0, o->room - before); }
  for (unsigned k = 0; k < n; k++, o->at++) if (v >> k & 1) o->b[o->at >> 3] |= (uint8_t)(1u << (o->at & 7));
}
static void put_vbr(Out *o, uint64_t v, unsigned n) { uint64_t high = 1ull << (n - 1); for (; v >= high; v >>= n - 1) put(o, (v & (high - 1)) | high, n); put(o, v, n); }
static void align(Out *o) { while (o->at & 31) put(o, 0, 1); }
static void items(Out *o, const Item *in, unsigned width, int nabbrevs) {
  for (int k = 0; k < in->nitems; k++) {
    const Item *i = &in->items[k];
    if (i->block && i->code == 0) continue;  // abbreviations of others, which this does not write
    if (i->block) {
      put(o, 1, width), put_vbr(o, i->code, 8), put_vbr(o, 5, 4), align(o);
      uint64_t from = o->at;
      put(o, 0, 32);
      items(o, i, 5, 0);
      put(o, 0, 5), align(o);
      uint32_t words = (uint32_t)((o->at - from - 32) / 32);
      for (int b = 0; b < 4; b++) o->b[from / 8 + (uint64_t)b] = (uint8_t)(words >> (8 * b));
    } else if (i->blob) {  // an abbreviation of its own: the code, as many numbers as it has, and the bytes
      put(o, 2, width), put_vbr(o, (uint64_t)i->n + 2, 5);
      for (int j = 0; j <= i->n; j++) put(o, 0, 1), put(o, 2, 3), put_vbr(o, 6, 5);
      put(o, 0, 1), put(o, 5, 3);
      put(o, 4 + (uint64_t)nabbrevs++, width), put_vbr(o, i->code, 6);
      for (int j = 0; j < i->n; j++) put_vbr(o, i->v[j], 6);
      put_vbr(o, i->blob_bytes, 6), align(o);
      for (uint32_t j = 0; j < i->blob_bytes; j++) put(o, i->blob[j], 8);
      align(o);
    } else {
      put(o, 3, width), put_vbr(o, i->code, 6), put_vbr(o, (uint64_t)i->n, 6);
      for (int j = 0; j < i->n; j++) put_vbr(o, i->v[j], 6);
    }
  }
}
uint8_t *bits_write(const Item *top, size_t *n) {
  Out o = {0};
  put(&o, 0xdec04342, 32);
  items(&o, top, 2, 0);
  align(&o);
  *n = o.at / 8;
  return o.b;
}
uint8_t *metallib(const void *module, size_t bytes, const char *const *names, int n, size_t *size) {
  size_t list = 88, all = 4;
  for (int k = 0; k < n; k++) all += 4 + 6 + strlen(names[k]) + 1 + 6 + 24 + 6 + 8 + 4;
  uint8_t *b = calloc(1, *size = list + all + bytes), *p = b + list;
#define N(at, v, w) do { uint64_t v_ = (v); memcpy(at, &v_, w); } while (0)
  memcpy(b, "MTLB", 4);
  N(b + 24, list, 8); N(b + 32, all - 4, 8); N(b + 72, list + all, 8); N(b + 80, bytes, 8);
  N(p, (uint64_t)n, 4);
  p += 4;
  for (int k = 0; k < n; k++) {
    size_t length = strlen(names[k]) + 1;
    N(p, 4 + 6 + length + 6 + 24 + 6 + 8 + 4, 4); p += 4;
    memcpy(p, "NAME", 4); N(p + 4, length, 2); memcpy(p + 6, names[k], length); p += 6 + length;
    memcpy(p, "OFFT", 4); N(p + 4, 24, 2); p += 6 + 24;
    memcpy(p, "MDSZ", 4); N(p + 4, 8, 2); N(p + 6, bytes, 8); p += 6 + 8;
    memcpy(p, "ENDT", 4); p += 4;
  }
  memcpy(p, module, bytes);
  return b;
}
