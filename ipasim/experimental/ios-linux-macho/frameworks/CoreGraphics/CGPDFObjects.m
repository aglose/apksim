// The objects of a PDF file: where they are, what they say, and their encryption and compression. Written from ISO 32000-1 (and -2 for
// 256-bit keys). A file that is damaged is read as far as it goes: if its table of objects is wrong, they are looked for one by one. APX_NO_ARC
#import "CGPDFInternal.h"
#include <CommonCrypto/CommonCrypto.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

enum { DEEPEST = 64, DEEPEST_LOAD = 32, MOST_OBJECTS = 8388608, MOST_PAGES = 200000 };
#define MOST_BYTES ((size_t)512 << 20)  // of one stream when it is unpacked

static const PDFObject NOTHING = {.type = kCGPDFObjectTypeNull};

void *ApxPDFMake(ApxCGPDFDocument *d, size_t size) {
  enum { BLOCK = 65536 };
  PDFArena *a = d->now;
  size = (size + 15) & ~(size_t)15;
  bool own = size > BLOCK / 4;
  if (own || !a->count || a->used + size > BLOCK) {
    if (a->count == a->room) a->blocks = realloc(a->blocks, (a->room = a->room * 2 + 16) * sizeof *a->blocks);
    void *b = calloc(1, own ? size : BLOCK);
    if (own && a->count) {  // the last one stays the one with room
      a->blocks[a->count] = a->blocks[a->count - 1];
      a->blocks[a->count++ - 1] = b;
      return b;
    }
    a->blocks[a->count++] = b;
    a->used = own ? BLOCK : 0;
    if (own) return b;
  }
  void *p = (char *)a->blocks[a->count - 1] + a->used;
  a->used += size;
  return p;
}
PDFArena *ApxPDFUse(ApxCGPDFDocument *d, PDFArena *a) {
  PDFArena *was = d->now;
  d->now = a ?: &d->own;
  return was;
}
void ApxPDFArenaFree(PDFArena *a) {
  for (size_t i = 0; i < a->count; i++) free(a->blocks[i]);
  free(a->blocks);
  free(a->known);
  *a = (PDFArena){0};
}
static struct ApxPDFKnown *known_at(PDFArena *m, const void *a, const void *b) {  // its place, or the empty one for it
  size_t i = (((uintptr_t)a >> 4) * 0x9E3779B97F4A7C15u ^ ((uintptr_t)b >> 3) * 0xC2B2AE3D27D4EB4Fu) >> 7;
  for (;; i++) {
    struct ApxPDFKnown *k = &m->known[i & (m->knownRoom - 1)];
    if (!k->is || (k->a == a && k->b == b)) return k;
  }
}
void *ApxPDFKnown(ApxCGPDFDocument *d, const void *a, const void *b) { return d->now != &d->own && d->now->knownRoom ? known_at(d->now, a, b)->is : NULL; }
void ApxPDFKeep(ApxCGPDFDocument *d, const void *a, const void *b, void *is) {
  PDFArena *m = d->now;
  if (m == &d->own) return;
  if (m->knownCount * 2 >= m->knownRoom) {
    PDFArena more = *m;
    more.knownRoom = MAX(m->knownRoom * 2, 64);
    more.known = calloc(more.knownRoom, sizeof *more.known);
    for (size_t i = 0; i < m->knownRoom; i++) if (m->known[i].is) *known_at(&more, m->known[i].a, m->known[i].b) = m->known[i];
    free(m->known);
    *m = more;
  }
  struct ApxPDFKnown *k = known_at(m, a, b);
  m->knownCount += !k->is;
  *k = (struct ApxPDFKnown){a, b, is};
}
static void *grown(ApxCGPDFDocument *d, void *old, size_t count, size_t *room, size_t each) {
  if (count < *room) return old;
  size_t more = *room ? *room * 2 : 4;
  void *p = ApxPDFMake(d, more * each);
  if (count) memcpy(p, old, count * each);
  *room = more;
  return p;
}
static void append(PDFArray *a, PDFObject o) {
  a->at = grown(a->of, a->at, a->count, &a->room, sizeof *a->at);
  a->at[a->count++] = o;
}
static void put(PDFDict *d, const char *key, PDFObject o) {
  size_t room = d->room;
  d->keys = grown(d->of, d->keys, d->count, &room, sizeof *d->keys);
  d->at = grown(d->of, d->at, d->count, &d->room, sizeof *d->at);
  d->keys[d->count] = key;
  d->at[d->count++] = o;
}
static const PDFObject *entry(PDFDict *d, const char *key) {
  for (size_t i = 0; d && i < d->count; i++)
    if (!strcmp(d->keys[i], key)) return &d->at[i];
  return &NOTHING;
}

// ---- Characters to objects ----
static int hex(int c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; }
void ApxPDFSkipSpace(PDFReader *r) {
  for (; r->p < r->end; r->p++) {
    if (*r->p == '%') while (r->p + 1 < r->end && r->p[1] != '\n' && r->p[1] != '\r') r->p++;
    else if (!ApxPDFIsSpace(*r->p)) return;
  }
}
static NSData *decrypted(ApxCGPDFDocument *d, const uint8_t *p, size_t n, int number, int generation);
static PDFObject string_of(PDFReader *r, uint8_t *b, size_t n) {
  PDFString *s = ApxPDFMake(r->of, sizeof *s);
  ApxCGPDFDocument *d = r->of;
  if (d->isEncrypted && !r->isPlain && !d->textIsPlain && d->isUnlocked) {
    NSData *out = decrypted(d, b, n, r->number, r->generation);
    n = [out length];
    b = (uint8_t *)[out bytes];
  }
  s->bytes = ApxPDFMake(r->of, n + 1);
  if (n) memcpy(s->bytes, b, n);
  s->length = n;
  return (PDFObject){.type = kCGPDFObjectTypeString, .string = s};
}
static PDFObject read_string(PDFReader *r) {
  size_t room = 64, n = 0;
  uint8_t *b = malloc(room);
  int depth = 1;
  for (r->p++; r->p < r->end; r->p++) {
    int c = *r->p;
    if (c == '(') depth++;
    if (c == ')' && !--depth) { r->p++; break; }
    if (c == '\r') {
      c = '\n';
      if (r->p + 1 < r->end && r->p[1] == '\n') r->p++;
    } else if (c == '\\') {
      if (++r->p >= r->end) break;
      c = *r->p;
      if (c >= '0' && c <= '7') {
        c -= '0';
        for (int i = 0; i < 2 && r->p + 1 < r->end && r->p[1] >= '0' && r->p[1] <= '7'; i++) c = c * 8 + *++r->p - '0';
      } else if (c == '\r' || c == '\n') {
        if (c == '\r' && r->p + 1 < r->end && r->p[1] == '\n') r->p++;
        continue;
      } else {
        const char *from = "nrtbf", *at = c ? strchr(from, c) : NULL;
        if (at) c = "\n\r\t\b\f"[at - from];
      }
    }
    if (n == room) b = realloc(b, room *= 2);
    b[n++] = (uint8_t)c;
  }
  PDFObject o = string_of(r, b, n);
  free(b);
  return o;
}
static PDFObject read_hex(PDFReader *r) {
  size_t room = 64, n = 0;
  uint8_t *b = malloc(room);
  int half = -1;
  for (r->p++; r->p < r->end && *r->p != '>'; r->p++) {
    int h = hex(*r->p);
    if (h < 0) continue;
    if (half < 0) { half = h; continue; }
    if (n + 1 >= room) b = realloc(b, room *= 2);
    b[n++] = (uint8_t)(half << 4 | h);
    half = -1;
  }
  if (half >= 0) b[n++] = (uint8_t)(half << 4);
  if (r->p < r->end) r->p++;
  PDFObject o = string_of(r, b, n);
  free(b);
  return o;
}
static const char *read_name(PDFReader *r, bool escapes) {
  const uint8_t *from = r->p;
  while (r->p < r->end && !ApxPDFIsSpace(*r->p) && !ApxPDFIsDelimiter(*r->p)) r->p++;
  char *s = ApxPDFMake(r->of, (size_t)(r->p - from) + 1), *to = s;
  for (const uint8_t *q = from; q < r->p; q++) {
    if (escapes && *q == '#' && r->p - q > 2 && hex(q[1]) >= 0 && hex(q[2]) >= 0) {
      *to++ = (char)(hex(q[1]) << 4 | hex(q[2]));
      q += 2;
    } else {
      *to++ = (char)*q;
    }
  }
  return s;
}
static bool is_number(const uint8_t *p, const uint8_t *end, PDFObject *out, const uint8_t **after) {
  const uint8_t *q = p;
  bool minus = false, digits = false, point = false;
  double v = 0, part = 1;
  while (q < end && (*q == '+' || *q == '-')) minus |= *q++ == '-';
  for (; q < end; q++) {
    if (*q >= '0' && *q <= '9') {
      digits = true;
      if (point) v += (*q - '0') * (part /= 10);
      else v = v * 10 + *q - '0';
    } else if (*q == '.' && !point) {
      point = true;
    } else if (*q == '-' && digits) {  // some writers have `12-34`: what follows is nothing
      while (q < end && !ApxPDFIsSpace(*q) && !ApxPDFIsDelimiter(*q)) q++;
      break;
    } else {
      break;
    }
  }
  if ((!digits && !point) || (q < end && !ApxPDFIsSpace(*q) && !ApxPDFIsDelimiter(*q))) return false;
  if (minus) v = -v;
  if (point || fabs(v) > 9e15) *out = (PDFObject){.type = kCGPDFObjectTypeReal, .r = v};
  else *out = (PDFObject){.type = kCGPDFObjectTypeInteger, .i = (CGPDFInteger)v};
  *after = q;
  return true;
}
static bool read_deep(PDFReader *r, PDFObject *out, int depth, bool refs) {
  ApxPDFSkipSpace(r);
  if (r->p >= r->end) return false;
  int c = *r->p;
  const uint8_t *after;
  *out = NOTHING;
  if (c == '(') { *out = read_string(r); return true; }
  if (c == '/') { r->p++; *out = (PDFObject){.type = kCGPDFObjectTypeName, .name = read_name(r, true)}; return true; }
  if (c == '<' && !(r->p + 1 < r->end && r->p[1] == '<')) { *out = read_hex(r); return true; }
  if (c == '<' || c == '[') {
    bool isDict = c == '<';
    r->p += isDict ? 2 : 1;
    PDFDict *d = isDict ? ApxPDFMake(r->of, sizeof *d) : NULL;
    PDFArray *a = isDict ? NULL : ApxPDFMake(r->of, sizeof *a);
    if (d) d->of = r->of;
    if (a) a->of = r->of;
    *out = isDict ? (PDFObject){.type = kCGPDFObjectTypeDictionary, .dict = d} : (PDFObject){.type = kCGPDFObjectTypeArray, .array = a};
    const char *key = NULL;
    for (;;) {
      PDFObject o;
      ApxPDFSkipSpace(r);
      if (r->p >= r->end) return true;
      if (*r->p == (isDict ? '>' : ']')) {
        r->p += isDict && r->p + 1 < r->end && r->p[1] == '>' ? 2 : 1;
        return true;
      }
      const uint8_t *here = r->p;
      if (depth >= DEEPEST || !read_deep(r, &o, depth + 1, refs)) return true;
      if (o.type == PDF_WORD) {
        if (!strcmp(o.name, "endobj") || !strcmp(o.name, "stream")) { r->p = here; return true; }  // the end is missing
        continue;
      }
      if (a) append(a, o);
      else if (key) { put(d, key, o); key = NULL; }
      else if (o.type == kCGPDFObjectTypeName) key = o.name;
    }
  }
  if (ApxPDFIsDelimiter(c)) {  // one that has nothing to end, or a brace of a function
    char *s = ApxPDFMake(r->of, 2);
    s[0] = (char)c;
    r->p++;
    *out = (PDFObject){.type = PDF_WORD, .name = s};
    return true;
  }
  if (is_number(r->p, r->end, out, &after)) {
    r->p = after;
    if (!refs || out->type != kCGPDFObjectTypeInteger || out->i < 0 || out->i > MOST_OBJECTS) return true;
    // `4 0 R`
    PDFReader look = *r;
    PDFObject g;
    ApxPDFSkipSpace(&look);
    if (look.p < look.end && *look.p >= '0' && *look.p <= '9' && is_number(look.p, look.end, &g, &after) && g.type == kCGPDFObjectTypeInteger) {
      look.p = after;
      ApxPDFSkipSpace(&look);
      if (look.p < look.end && *look.p == 'R' && (look.p + 1 == look.end || ApxPDFIsSpace(look.p[1]) || ApxPDFIsDelimiter(look.p[1]))) {
        r->p = look.p + 1;
        *out = (PDFObject){.type = PDF_REF, .ref = {(int)out->i, (int)g.i}};
      }
    }
    return true;
  }
  const char *w = read_name(r, false);
  if (!strcmp(w, "true") || !strcmp(w, "false")) *out = (PDFObject){.type = kCGPDFObjectTypeBoolean, .b = *w == 't'};
  else if (strcmp(w, "null")) *out = (PDFObject){.type = PDF_WORD, .name = w};
  return true;
}
bool ApxPDFRead(PDFReader *r, PDFObject *out) { return read_deep(r, out, 0, r->number != 0); }

// ---- The table of objects ----
static void room_for(ApxCGPDFDocument *d, size_t count) {
  if (count <= d->count || count > MOST_OBJECTS) return;
  size_t more = MAX(count, d->count * 2);
  d->places = realloc(d->places, more * sizeof *d->places);
  d->objects = realloc(d->objects, more * sizeof *d->objects);
  d->isLoading = realloc(d->isLoading, more);
  memset(d->places + d->count, 0, (more - d->count) * sizeof *d->places);
  memset(d->objects + d->count, 0, (more - d->count) * sizeof *d->objects);
  memset(d->isLoading + d->count, 0, more - d->count);
  d->count = more;
}
// What is said first counts: a file is read from its newest part to its oldest.
static void place(ApxCGPDFDocument *d, size_t number, int kind, int64_t at, int generation) {
  if (number >= MOST_OBJECTS) return;
  room_for(d, number + 1);
  if (d->places[number].kind) return;
  d->places[number] = (struct ApxPDFPlace){(uint8_t)kind, at, generation};
}
static void add_trailer(ApxCGPDFDocument *d, PDFDict *t) {
  if (!d->trailer) { d->trailer = t; return; }
  static const char *const used[] = {"Root", "Info", "ID", "Encrypt"};  // the others are of one table each
  for (int i = 0; i < 4; i++) {
    const PDFObject *o = entry(t, used[i]);
    if (o != &NOTHING && entry(d->trailer, used[i]) == &NOTHING) put(d->trailer, used[i], *o);
  }
}
static const uint8_t *find(const uint8_t *p, const uint8_t *end, const char *what) {
  size_t n = strlen(what);
  return p < end ? memmem(p, (size_t)(end - p), what, n) : NULL;
}
// `4 0 obj` and what follows, at a place of the file. It is read up to `most`, the end of the file but where that would be done too often.
static bool read_object(ApxCGPDFDocument *d, int64_t at, int64_t most, int *number, PDFObject *out) {
  if (at < 0 || (size_t)at >= d->length) return false;
  const uint8_t *end = d->bytes + MAX(at, MIN(most, (int64_t)d->length));
  PDFReader r = {d->bytes + at, end, d, 0, 0, false};
  PDFObject n, g, w;
  if (!ApxPDFRead(&r, &n) || n.type != kCGPDFObjectTypeInteger || !ApxPDFRead(&r, &g) || g.type != kCGPDFObjectTypeInteger) return false;
  ApxPDFSkipSpace(&r);
  if (r.end - r.p < 3 || memcmp(r.p, "obj", 3)) return false;  // `obj<<` is one word too
  r.p += 3;
  if (n.i <= 0 || n.i > MOST_OBJECTS || (*number && *number != n.i)) return false;
  *number = r.number = (int)n.i;
  r.generation = (int)g.i;
  if (!ApxPDFRead(&r, out)) return false;
  if (out->type == PDF_WORD) *out = NOTHING;
  if (out->type != kCGPDFObjectTypeDictionary) return true;
  const uint8_t *after = r.p;
  if (!ApxPDFRead(&r, &w) || w.type != PDF_WORD || strncmp(w.name, "stream", 6)) return true;
  r.p = find(after, end, "stream") + 6;
  if (r.p < r.end && *r.p == '\r') r.p++;
  if (r.p < r.end && *r.p == '\n') r.p++;
  PDFStream *s = ApxPDFMake(d, sizeof *s);
  s->dict = out->dict;
  s->raw = r.p;
  s->number = r.number;
  s->generation = r.generation;
  double length = ApxPDFNumber(ApxPDFGet(out->dict, "Length"), -1);
  bool fits = length >= 0 && length <= (double)(r.end - r.p);
  if (fits) {
    PDFReader e = {r.p + (size_t)length, r.end, d, 0, 0, true};
    ApxPDFSkipSpace(&e);
    fits = e.end - e.p >= 9 && !memcmp(e.p, "endstream", 9);
  }
  if (!fits) {
    const uint8_t *e = find(r.p, r.end, "endstream") ?: find(r.p, r.end, "endobj") ?: r.end;
    if (e > r.p && e[-1] == '\n') e--;
    if (e > r.p && e[-1] == '\r') e--;
    length = (double)(e - r.p);
  }
  s->length = (size_t)length;
  *out = (PDFObject){.type = kCGPDFObjectTypeStream, .stream = s};
  return true;
}
static bool read_table(ApxCGPDFDocument *d, int64_t at, int64_t *before, bool isBeside) {  // `isBeside`: the stream that belongs to a table of the older kind
  *before = -1;
  if (at < 0 || (size_t)at >= d->length) return false;
  PDFReader r = {d->bytes + at, d->bytes + d->length, d, 0, 0, true};
  ApxPDFSkipSpace(&r);
  PDFDict *t = NULL;
  if (r.end - r.p > 4 && !memcmp(r.p, "xref", 4)) {
    r.p += 4;
    PDFObject o, n;
    while (ApxPDFRead(&r, &o) && o.type == kCGPDFObjectTypeInteger) {
      if (!ApxPDFRead(&r, &n) || n.type != kCGPDFObjectTypeInteger || n.i < 0) return false;
      for (CGPDFInteger i = 0; i < n.i; i++) {
        PDFObject a, g, k;
        if (!ApxPDFRead(&r, &a) || !ApxPDFRead(&r, &g) || !ApxPDFRead(&r, &k)) return false;
        if (a.type != kCGPDFObjectTypeInteger || g.type != kCGPDFObjectTypeInteger || k.type != PDF_WORD) return false;
        if (o.i + i >= 0 && *k.name == 'n') place(d, (size_t)(o.i + i), 1, a.i, (int)g.i);
      }
    }
    if (o.type != PDF_WORD || strcmp(o.name, "trailer")) return false;
    r.number = -1;  // for its references
    if (!ApxPDFRead(&r, &o) || o.type != kCGPDFObjectTypeDictionary) return false;
    t = o.dict;
    add_trailer(d, t);
    const PDFObject *both = entry(t, "XRefStm");
    int64_t unused;
    if (both->type == kCGPDFObjectTypeInteger && !isBeside) read_table(d, both->i, &unused, true);
  } else {
    int number = 0;
    PDFObject o;
    if (!read_object(d, r.p - d->bytes, INT64_MAX, &number, &o) || o.type != kCGPDFObjectTypeStream) return false;
    t = o.stream->dict;
    o.stream->isPlain = true;
    PDFArray *w = ApxPDFArrayOf(entry(t, "W")), *index = ApxPDFArrayOf(entry(t, "Index"));
    double sizes[3], ranges[2] = {0, ApxPDFNumber(entry(t, "Size"), 0)};
    if (!w || ApxPDFNumbers(w, sizes, 3) != 3) return false;
    for (int i = 0; i < 3; i++) if (sizes[i] < 0 || sizes[i] > 8 || sizes[i] != floor(sizes[i])) return false;
    NSData *data = ApxPDFData(o.stream, NULL);
    const uint8_t *p = [data bytes], *end = p + [data length];
    size_t each = (size_t)(sizes[0] + sizes[1] + sizes[2]);
    if (!each) return false;
    for (size_t s = 0; s < (index ? index->count / 2 : 1); s++) {
      if (index) for (int i = 0; i < 2; i++) ranges[i] = ApxPDFNumber(&index->at[s * 2 + (size_t)i], 0);
      for (double i = 0; i < ranges[1] && (size_t)(end - p) >= each; i++) {
        uint64_t f[3] = {sizes[0] > 0 ? 0 : 1, 0, 0};
        for (int k = 0; k < 3; k++) for (int b = 0; b < (int)sizes[k]; b++) f[k] = f[k] << 8 | *p++;
        if (ranges[0] + i < 0) continue;
        if (f[0] == 1 || f[0] == 2) place(d, (size_t)(ranges[0] + i), (int)f[0], (int64_t)f[1], (int)f[2]);
      }
    }
    add_trailer(d, t);
  }
  const PDFObject *prev = entry(t, "Prev");
  if (prev->type == kCGPDFObjectTypeInteger || prev->type == kCGPDFObjectTypeReal) *before = (int64_t)ApxPDFNumber(prev, -1);
  return true;
}
// Without a table that is right: the last `4 0 obj` of each number counts, and then what is packed into streams.
static void rebuild(ApxCGPDFDocument *d) {
  if (d->isRebuilt) return;
  d->isRebuilt = true;
  if (d->count) {
    memset(d->places, 0, d->count * sizeof *d->places);
    memset(d->objects, 0, d->count * sizeof *d->objects);
  }
  PDFDict *had = d->trailer;
  d->trailer = NULL;
  const uint8_t *end = d->bytes + d->length;
  int64_t *ends = NULL;  // where the next object begins: one whose end is missing would be read to the end of the file otherwise, each time
  size_t room = 0, last = 0;
  for (const uint8_t *p = d->bytes; (p = find(p, end, "obj")); p += 3) {
    if (p > d->bytes && p[-1] == 'd') continue;  // endobj
    const uint8_t *q = p;
    while (q > d->bytes && ApxPDFIsSpace(q[-1])) q--;
    const uint8_t *g = q;
    while (q > d->bytes && q[-1] >= '0' && q[-1] <= '9') q--;
    if (q == g || q == d->bytes || !ApxPDFIsSpace(q[-1])) continue;
    while (q > d->bytes && ApxPDFIsSpace(q[-1])) q--;
    const uint8_t *n = q;
    while (q > d->bytes && q[-1] >= '0' && q[-1] <= '9') q--;
    if (q == n || n - q > 8) continue;
    size_t number = 0;
    for (const uint8_t *k = q; k < n; k++) number = number * 10 + *k - '0';
    if (!number || number >= MOST_OBJECTS) continue;
    room_for(d, number + 1);
    d->places[number] = (struct ApxPDFPlace){1, q - d->bytes, 0};
    if (number >= room) ends = realloc(ends, (room = MAX(number + 1, room * 2)) * sizeof *ends);
    if (last) ends[last] = q - d->bytes;
    ends[last = number] = (int64_t)d->length;
  }
  for (const uint8_t *p = d->bytes; (p = find(p, end, "trailer")); p += 7) {
    PDFReader r = {p + 7, end, d, -1, 0, true};
    PDFObject o;
    if (ApxPDFRead(&r, &o) && o.type == kCGPDFObjectTypeDictionary && entry(o.dict, "Root") != &NOTHING) {
      PDFDict *older = d->trailer;
      d->trailer = o.dict;
      if (older) add_trailer(d, older);
    }
  }
  if (had && !d->trailer) d->trailer = had;
  size_t count = MIN(d->count, room);
  for (size_t i = 1; i < count; i++) {
    if (d->places[i].kind != 1) continue;
    int number = (int)i;
    PDFObject o;
    if (!read_object(d, d->places[i].at, ends[i], &number, &o)) continue;
    PDFDict *t = ApxPDFDictOf(&o);
    const char *type = ApxPDFNameOf(entry(t, "Type"));
    if (!type) continue;
    if (!strcmp(type, "XRef")) {
      if (!d->trailer) d->trailer = t; else add_trailer(d, t);
    } else if (!strcmp(type, "Catalog") && (!d->trailer || entry(d->trailer, "Root") == &NOTHING)) {
      if (!d->trailer) { d->trailer = ApxPDFMake(d, sizeof *d->trailer); d->trailer->of = d; }
      put(d->trailer, "Root", (PDFObject){.type = PDF_REF, .ref = {(int)i, 0}});
    } else if (!strcmp(type, "ObjStm") && o.type == kCGPDFObjectTypeStream) {
      PDFReader r = {0};
      NSData *data = ApxPDFData(o.stream, NULL);
      r = (PDFReader){[data bytes], (const uint8_t *)[data bytes] + [data length], d, 0, 0, true};
      double n = ApxPDFNumber(ApxPDFGet(t, "N"), 0);
      for (int k = 0; k < n; k++) {
        PDFObject a, b;
        if (!ApxPDFRead(&r, &a) || !ApxPDFRead(&r, &b) || a.type != kCGPDFObjectTypeInteger || a.i <= 0) break;
        place(d, (size_t)a.i, 2, (int64_t)i, k);
      }
    }
  }
  free(ends);
}
// The numbers of the objects that are packed into stream `k`, and where each begins, by turns.
static NSData *packed(ApxCGPDFDocument *d, PDFStream *s, NSNumber *k, NSData *data) {
  NSNumber *key = [NSNumber numberWithLongLong:-[k longLongValue]];
  NSData *known = [d->streams objectForKey:key];
  if (known) return known;
  NSMutableData *all = [NSMutableData data];
  const uint8_t *b = [data bytes];
  PDFReader r = {b, b + [data length], d, 0, 0, true};
  PDFObject a, off;
  double first = ApxPDFNumber(ApxPDFGet(s->dict, "First"), 0), count = ApxPDFNumber(ApxPDFGet(s->dict, "N"), 0);
  for (int i = 0; i < count && ApxPDFRead(&r, &a) && ApxPDFRead(&r, &off); i++) {
    double start = off.type == kCGPDFObjectTypeInteger ? first + (double)off.i : -1;
    int64_t pair[2] = {a.type == kCGPDFObjectTypeInteger ? a.i : 0, start < 0 || start >= [data length] ? -1 : (int64_t)start};
    [all appendBytes:pair length:sizeof pair];
  }
  [d->streams setObject:all forKey:key];
  return all;
}

static const PDFObject *load(ApxCGPDFDocument *d, int number) {
  if (number <= 0 || (size_t)number >= d->count || !d->places[number].kind || d->isLoading[number]) return &NOTHING;
  if (d->objects[number]) return d->objects[number];
  if (d->loads >= DEEPEST_LOAD) return &NOTHING;  // the length of a stream can be in another object, and so on
  d->loads++;
  PDFArena *was = ApxPDFUse(d, NULL);
  d->isLoading[number] = 1;
  PDFObject o = NOTHING;
  struct ApxPDFPlace at = d->places[number];
  if (at.kind == 1) {
    int n = number;
    if (!read_object(d, at.at, INT64_MAX, &n, &o) && !d->isRebuilt) {
      rebuild(d);
      n = number;
      if ((size_t)number < d->count && d->places[number].kind == 1) read_object(d, d->places[number].at, INT64_MAX, &n, &o);
    }
  } else if (at.at > 0 && (size_t)at.at < d->count && d->places[at.at].kind == 1) {
    const PDFObject *s = load(d, (int)at.at);
    if (s->type == kCGPDFObjectTypeStream) @autoreleasepool {
      NSNumber *k = [NSNumber numberWithLongLong:at.at];
      NSData *data = [d->streams objectForKey:k];
      if (!data && (data = ApxPDFData(s->stream, NULL))) [d->streams setObject:data forKey:k];  // the bytes of all that is in it
      NSData *where = packed(d, s->stream, k, data);
      const int64_t(*pairs)[2] = [where bytes];
      size_t n = [where length] / sizeof *pairs, i = at.generation >= 0 && (size_t)at.generation < n && pairs[at.generation][0] == number ? (size_t)at.generation : 0;
      while (i < n && pairs[i][0] != number) i++;
      if (i < n && pairs[i][1] >= 0) {
        const uint8_t *b = [data bytes];
        PDFReader r = {b + pairs[i][1], b + [data length], d, number, 0, true};
        if (!ApxPDFRead(&r, &o) || o.type == PDF_WORD) o = NOTHING;
      }
    }
  }
  d->isLoading[number] = 0;
  d->loads--;
  PDFObject *kept = ApxPDFMake(d, sizeof *kept);
  *kept = o;
  ApxPDFUse(d, was);
  return d->objects[number] = kept;
}
const PDFObject *ApxPDFFollow(ApxCGPDFDocument *d, const PDFObject *o) {
  for (int i = 0; o->type == PDF_REF; i++) {
    if (i > 16) return &NOTHING;
    o = load(d, o->ref.number);
  }
  return o;
}
const PDFObject *ApxPDFGet(PDFDict *d, const char *key) { return d ? ApxPDFFollow(d->of, entry(d, key)) : &NOTHING; }
const PDFObject *ApxPDFGetEither(PDFDict *d, const char *key, const char *brief) {
  const PDFObject *o = ApxPDFGet(d, key);
  return o->type == kCGPDFObjectTypeNull ? ApxPDFGet(d, brief) : o;
}
const PDFObject *ApxPDFAt(PDFArray *a, size_t i) { return a && i < a->count ? ApxPDFFollow(a->of, &a->at[i]) : &NOTHING; }
PDFDict *ApxPDFDictOf(const PDFObject *o) {
  return o->type == kCGPDFObjectTypeDictionary ? o->dict : o->type == kCGPDFObjectTypeStream ? o->stream->dict : NULL;
}
size_t ApxPDFNumbers(PDFArray *a, double *out, size_t most) {
  size_t n = 0;
  for (; a && n < a->count && n < most; n++) out[n] = ApxPDFNumber(ApxPDFAt(a, n), 0);
  return n;
}
CGAffineTransform ApxPDFMatrix(const PDFObject *o) {
  double m[6];
  return ApxPDFNumbers(ApxPDFArrayOf(o), m, 6) == 6 ? CGAffineTransformMake(m[0], m[1], m[2], m[3], m[4], m[5]) : CGAffineTransformIdentity;
}
CGRect ApxPDFRect(const PDFObject *o) {
  double r[4];
  if (ApxPDFNumbers(ApxPDFArrayOf(o), r, 4) != 4) return CGRectNull;
  return CGRectMake(fmin(r[0], r[2]), fmin(r[1], r[3]), fabs(r[2] - r[0]), fabs(r[3] - r[1]));
}

// ---- Encryption ----
static void rc4(const uint8_t *key, size_t n, uint8_t *b, size_t length) {
  size_t moved = 0;
  CCCrypt(kCCDecrypt, kCCAlgorithmRC4, 0, key, n, NULL, b, length, b, length, &moved);
}
static NSData *aes(const uint8_t *key, size_t n, const uint8_t *p, size_t length) {
  if (length < 32 || length % 16) {
    if (length < 32) return [NSData data];
    length -= length % 16;
  }
  NSMutableData *out = [NSMutableData dataWithLength:length];
  size_t moved = 0;
  if (CCCrypt(kCCDecrypt, kCCAlgorithmAES, 0, key, n, p, p + 16, length - 16, [out mutableBytes], length, &moved)) return [NSData data];
  uint8_t pad = moved ? ((uint8_t *)[out mutableBytes])[moved - 1] : 0;
  [out setLength:pad && pad <= 16 && pad <= moved ? moved - pad : moved];
  return out;
}
static NSMutableData *by_rc4(const uint8_t *key, size_t k, const uint8_t *p, size_t n, int number, int generation) {
  uint8_t in[21], out[16];
  memcpy(in, key, k);
  const uint8_t which[5] = {(uint8_t)number, (uint8_t)(number >> 8), (uint8_t)(number >> 16), (uint8_t)generation, (uint8_t)(generation >> 8)};
  memcpy(in + k, which, 5);
  CC_MD5(in, (CC_LONG)k + 5, out);
  NSMutableData *b = [NSMutableData dataWithBytes:p length:n];
  if (n) rc4(out, MIN(k + 5, 16), [b mutableBytes], n);
  return b;
}
static NSData *decrypted(ApxCGPDFDocument *d, const uint8_t *p, size_t n, int number, int generation) {
  if (!d->how) return [NSData dataWithBytes:p length:n];
  if (d->how == 3) return aes(d->key, 32, p, n);
  if (d->how == 1) return by_rc4(d->key, (size_t)d->keyLength, p, n, number, generation);
  uint8_t in[32 + 9], out[16];
  size_t k = (size_t)d->keyLength;
  memcpy(in, d->key, k);
  in[k++] = (uint8_t)number;
  in[k++] = (uint8_t)(number >> 8);
  in[k++] = (uint8_t)(number >> 16);
  in[k++] = (uint8_t)generation;
  in[k++] = (uint8_t)(generation >> 8);
  memcpy(in + k, "sAlT", 4);
  CC_MD5(in, (CC_LONG)k + 4, out);
  return aes(out, MIN((size_t)d->keyLength + 5, 16), p, n);
}
static const uint8_t PAD[32] = {0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41, 0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08,
                                0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80, 0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A};
static void padded(const char *password, size_t n, uint8_t out[32]) {
  n = MIN(n, 32);
  memcpy(out, password, n);
  memcpy(out + n, PAD, 32 - n);
}
static PDFString *text_at(PDFDict *d, const char *key) {
  const PDFObject *o = ApxPDFGet(d, key);
  return o->type == kCGPDFObjectTypeString ? o->string : NULL;
}
static bool user_key(ApxCGPDFDocument *d, PDFDict *e, const uint8_t password[32]) {
  PDFString *o = text_at(e, "O"), *u = text_at(e, "U");
  PDFArray *ids = ApxPDFArrayOf(ApxPDFGet(d->trailer, "ID"));
  const PDFObject *first = ApxPDFAt(ids, 0);
  if (!o || !u || o->length < 32 || u->length < 16) return false;
  uint8_t key[32], hash[32], perms[4] = {(uint8_t)d->permissions, (uint8_t)(d->permissions >> 8), (uint8_t)(d->permissions >> 16), (uint8_t)(d->permissions >> 24)};
  CC_MD5_CTX c;
  CC_MD5_Init(&c);
  CC_MD5_Update(&c, password, 32);
  CC_MD5_Update(&c, o->bytes, 32);
  CC_MD5_Update(&c, perms, 4);
  if (first->type == kCGPDFObjectTypeString) CC_MD5_Update(&c, first->string->bytes, (CC_LONG)first->string->length);
  if (d->revision >= 4 && d->metadataIsPlain) CC_MD5_Update(&c, "\xff\xff\xff\xff", 4);
  CC_MD5_Final(key, &c);
  size_t n = (size_t)d->keyLength;
  if (d->revision >= 3) for (int i = 0; i < 50; i++) CC_MD5(key, (CC_LONG)n, key);
  bool right;
  if (d->revision == 2) {
    memcpy(hash, PAD, 32);
    rc4(key, n, hash, 32);
    right = u->length >= 32 && !memcmp(hash, u->bytes, 32);
  } else {
    CC_MD5_Init(&c);
    CC_MD5_Update(&c, PAD, 32);
    if (first->type == kCGPDFObjectTypeString) CC_MD5_Update(&c, first->string->bytes, (CC_LONG)first->string->length);
    CC_MD5_Final(hash, &c);
    for (int i = 0; i < 20; i++) {
      uint8_t k[16];
      for (size_t j = 0; j < n; j++) k[j] = (uint8_t)(key[j] ^ i);
      rc4(k, n, hash, 16);
    }
    right = !memcmp(hash, u->bytes, 16);
  }
  if (right) memcpy(d->key, key, n);
  return right;
}
static bool owner_key(ApxCGPDFDocument *d, PDFDict *e, const uint8_t password[32]) {
  PDFString *o = text_at(e, "O");
  if (!o || o->length < 32) return false;
  uint8_t key[16], user[32];
  size_t n = (size_t)d->keyLength;
  CC_MD5(password, 32, key);
  if (d->revision >= 3) for (int i = 0; i < 50; i++) CC_MD5(key, 16, key);
  memcpy(user, o->bytes, 32);
  for (int i = d->revision == 2 ? 0 : 19; i >= 0; i--) {
    uint8_t k[16];
    for (size_t j = 0; j < n; j++) k[j] = (uint8_t)(key[j] ^ i);
    rc4(k, n, user, 32);
  }
  return user_key(d, e, user);
}
// ISO 32000-2, 7.6.4.3.4: the hash of revision 6; revision 5 has its first step only.
static void long_hash(int revision, const char *password, size_t n, const uint8_t *salt, const uint8_t *user, uint8_t out[32]) {
  uint8_t k[64];
  size_t size = 32;
  CC_SHA256_CTX c;
  CC_SHA256_Init(&c);
  CC_SHA256_Update(&c, password, (CC_LONG)n);
  CC_SHA256_Update(&c, salt, 8);
  if (user) CC_SHA256_Update(&c, user, 48);
  CC_SHA256_Final(k, &c);
  if (revision >= 6) {
    size_t most = (n + 64 + 48) * 64;
    uint8_t *in = malloc(most), *enc = malloc(most);
    for (int i = 0, last = 0; i < 64 || last > i - 32; i++) {
      size_t one = 0, moved = 0;
      memcpy(in, password, n); one = n;
      memcpy(in + one, k, size); one += size;
      if (user) { memcpy(in + one, user, 48); one += 48; }
      for (int j = 1; j < 64; j++) memcpy(in + one * (size_t)j, in, one);
      CCCrypt(kCCEncrypt, kCCAlgorithmAES, 0, k, 16, k + 16, in, one * 64, enc, most, &moved);
      int sum = 0;
      for (int j = 0; j < 16; j++) sum += enc[j];
      if (sum % 3 == 0) CC_SHA256(enc, (CC_LONG)moved, k), size = 32;
      else if (sum % 3 == 1) CC_SHA384(enc, (CC_LONG)moved, k), size = 48;
      else CC_SHA512(enc, (CC_LONG)moved, k), size = 64;
      last = moved ? enc[moved - 1] : 0;
    }
    free(in);
    free(enc);
  }
  memcpy(out, k, 32);
}
static bool long_key(ApxCGPDFDocument *d, PDFDict *e, const char *password, size_t n, bool owner) {
  PDFString *u = text_at(e, "U"), *s = owner ? text_at(e, "O") : u, *sealed = text_at(e, owner ? "OE" : "UE");
  if (!u || !s || !sealed || u->length < 48 || s->length < 48 || sealed->length < 32) return false;
  n = MIN(n, 127);
  uint8_t hash[32], zero[16] = {0};
  size_t moved = 0;
  long_hash(d->revision, password, n, s->bytes + 32, owner ? u->bytes : NULL, hash);
  if (memcmp(hash, s->bytes, 32)) return false;
  long_hash(d->revision, password, n, s->bytes + 40, owner ? u->bytes : NULL, hash);
  CCCrypt(kCCDecrypt, kCCAlgorithmAES, 0, hash, 32, zero, sealed->bytes, 32, d->key, 32, &moved);
  return true;
}
// RFC 4013, which ISO 32000-2, 7.6.4.3.2 asks for: every space is one, what is not seen is left out, and letters are in one form.
static const char *prepared(const char *password) {
  NSString *s = [NSString stringWithUTF8String:password];
  if (!s) return password;
  NSMutableString *out = [NSMutableString string];
  for (NSUInteger i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == 0xAD || c == 0x34F || c == 0x1806 || (c >= 0x180B && c <= 0x180D) || (c >= 0x200C && c <= 0x200D) || c == 0x2060 || (c >= 0xFE00 && c <= 0xFE0F) || c == 0xFEFF) continue;
    if (c == 0xA0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200B) || c == 0x202F || c == 0x205F || c == 0x3000) c = ' ';
    [out appendString:[NSString stringWithCharacters:&c length:1]];
  }
  return [[out precomposedStringWithCompatibilityMapping] UTF8String] ?: password;
}
// For a file that is written, of revision 6 (ISO 32000-2, algorithms 8, 9 and 10).
static void long_lock(PDFLock *l, const char *user, const char *owner) {
  const char *names[2] = {prepared(user), prepared(owner)};
  uint8_t *say[2] = {l->user, l->owner}, *keys[2] = {l->userKey, l->ownerKey}, hash[32];
  const uint8_t zero[16] = {0};
  size_t moved = 0;
  arc4random_buf(l->key, 32);
  for (int i = 0; i < 2; i++) {
    size_t n = MIN(strlen(names[i]), 127);
    const uint8_t *with = i ? l->user : NULL;
    arc4random_buf(say[i] + 32, 16);  // two salts: for the check and for the key
    long_hash(6, names[i], n, say[i] + 32, with, say[i]);
    long_hash(6, names[i], n, say[i] + 40, with, hash);
    CCCrypt(kCCEncrypt, kCCAlgorithmAES, 0, hash, 32, zero, l->key, 32, keys[i], 32, &moved);
  }
  uint8_t perms[16] = {(uint8_t)l->permissions, (uint8_t)(l->permissions >> 8), (uint8_t)(l->permissions >> 16), (uint8_t)(l->permissions >> 24), 255, 255, 255, 255, 'T', 'a', 'd', 'b'};
  arc4random_buf(perms + 12, 4);
  CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionECBMode, l->key, 32, NULL, perms, 16, l->sealed, 16, &moved);
}
// Of revision 3 (algorithms 2, 3 and 5), or longer if its key is.
void ApxPDFLockMake(PDFLock *l, const char *user, const char *owner, const uint8_t id[16]) {
  if (l->length == 32) { long_lock(l, user, owner); return; }
  uint8_t mine[32], theirs[32], key[16];
  padded(user, strlen(user), theirs);
  padded(owner, strlen(owner), mine);
  size_t n = (size_t)l->length;
  CC_MD5(mine, 32, key);
  for (int i = 0; i < 50; i++) CC_MD5(key, 16, key);
  memcpy(l->owner, theirs, 32);
#define TWENTY(b, size) for (int i = 0; i < 20; i++) { uint8_t k[16]; for (size_t j = 0; j < n; j++) k[j] = (uint8_t)(key[j] ^ i); rc4(k, n, b, size); }
  TWENTY(l->owner, 32)
  const uint8_t perms[4] = {(uint8_t)l->permissions, (uint8_t)(l->permissions >> 8), (uint8_t)(l->permissions >> 16), (uint8_t)(l->permissions >> 24)};
  CC_MD5_CTX c;
  CC_MD5_Init(&c);
  CC_MD5_Update(&c, theirs, 32);
  CC_MD5_Update(&c, l->owner, 32);
  CC_MD5_Update(&c, perms, 4);
  CC_MD5_Update(&c, id, 16);
  CC_MD5_Final(key, &c);
  for (int i = 0; i < 50; i++) CC_MD5(key, (CC_LONG)n, key);
  memcpy(l->key, key, 16);
  CC_MD5_Init(&c);
  CC_MD5_Update(&c, PAD, 32);
  CC_MD5_Update(&c, id, 16);
  CC_MD5_Final(l->user, &c);
  TWENTY(l->user, 16)
#undef TWENTY
  memset(l->user + 16, 0, 16);
}
NSData *ApxPDFLocked(const PDFLock *l, const uint8_t *p, size_t n, int number) {
  if (l->length != 32) return by_rc4(l->key, (size_t)l->length, p, n, number, 0);
  NSMutableData *out = [NSMutableData dataWithLength:16 + (n / 16 + 1) * 16];
  uint8_t *b = [out mutableBytes];
  size_t moved = 0;
  arc4random_buf(b, 16);
  CCCrypt(kCCEncrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding, l->key, 32, b, p, n, b + 16, [out length] - 16, &moved);
  return out;
}
static bool unlock_with(ApxCGPDFDocument *d, const char *password) {
  PDFDict *e = ApxPDFDictOf(ApxPDFGet(d->trailer, "Encrypt"));
  size_t n = strlen(password);
  bool owner = false, right;
  if (!d->revision) return false;
  if (d->revision >= 5) {
    right = (owner = long_key(d, e, password, n, true)) || long_key(d, e, password, n, false);
  } else {
    uint8_t p[32];
    padded(password, n, p);
    right = (owner = owner_key(d, e, p)) || user_key(d, e, p);
  }
  if (!right) return false;
  d->isUnlocked = true;
  d->isOwner |= owner;
  // What was read while it was locked had strings that say nothing.
  PDFObject *lock = NULL;
  const PDFObject *ref = entry(d->trailer, "Encrypt");
  if (ref->type == PDF_REF && (size_t)ref->ref.number < d->count) lock = d->objects[ref->ref.number];
  memset(d->objects, 0, d->count * sizeof *d->objects);
  if (lock) d->objects[ref->ref.number] = lock;
  [d->streams removeAllObjects];
  return true;
}
static NSData *in_pdf_letters(NSString *s);
// In UTF-8. Older files have it in the letters of PDF, newer ones in a form of its own; some writers just took the bytes.
static bool unlock(ApxCGPDFDocument *d, const char *password) {
  if (d->revision >= 5) {
    if (unlock_with(d, prepared(password))) return true;
  } else {
    NSString *s = [NSString stringWithUTF8String:password];
    NSMutableData *old = [[in_pdf_letters([s precomposedStringWithCanonicalMapping]) mutableCopy] autorelease];
    [old appendBytes:"" length:1];
    if (old && unlock_with(d, [old bytes])) return true;
  }
  return unlock_with(d, password);
}
static int method(PDFDict *e, const char *which) {
  const char *name = ApxPDFNameOf(ApxPDFGet(e, which));
  if (!name || !strcmp(name, "Identity")) return 0;
  const char *m = ApxPDFNameOf(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(e, "CF")), name)), "CFM"));
  return !m || !strcmp(m, "None") ? 0 : !strcmp(m, "V2") ? 1 : !strcmp(m, "AESV2") ? 2 : !strcmp(m, "AESV3") ? 3 : 0;
}
static void look_for_locks(ApxCGPDFDocument *d) {
  PDFDict *e = ApxPDFDictOf(ApxPDFGet(d->trailer, "Encrypt"));
  if (!e) { d->isUnlocked = true; return; }
  const char *filter = ApxPDFNameOf(ApxPDFGet(e, "Filter"));
  int v = (int)ApxPDFNumber(ApxPDFGet(e, "V"), 0);
  d->permissions = (int)(int64_t)ApxPDFNumber(ApxPDFGet(e, "P"), 0);
  d->keyLength = v == 1 ? 5 : (int)ApxPDFNumber(ApxPDFGet(e, "Length"), v == 4 ? 128 : 40) / 8;
  if (d->keyLength < 5 || d->keyLength > 16) d->keyLength = 16;
  const PDFObject *metadata = ApxPDFGet(e, "EncryptMetadata");
  d->metadataIsPlain = metadata->type == kCGPDFObjectTypeBoolean && !metadata->b;
  d->how = 1;
  if (v >= 4) {
    int text = method(e, "StrF"), streams = method(e, "StmF");
    d->textIsPlain = !text;
    d->streamsArePlain = !streams;
    d->how = streams ?: text;
    if (!d->how) d->isUnlocked = true;  // only files attached to it are encrypted
  }
  // Its own strings are never encrypted: they have been read by now.
  d->isEncrypted = true;
  if (filter && !strcmp(filter, "Standard") && (v == 1 || v == 2 || v == 4 || v == 5)) d->revision = (int)ApxPDFNumber(ApxPDFGet(e, "R"), 0);
  else apx_gap("CGPDFDocument: a file that is encrypted in another way than by a password");
  unlock(d, "");
}

// ---- Compression ----
static NSMutableData *unbrotli(const uint8_t *p, size_t n) {
  void *c = apx_codec_new(0, 1);
  NSMutableData *out = [NSMutableData dataWithLength:MAX(MIN(n * 4, MOST_BYTES), 4096)];
  size_t have = 0;
  for (int rc = 0; c && !rc && [out length] <= MOST_BYTES;) {
    if (have == [out length]) [out setLength:have * 2];
    uint8_t *to = (uint8_t *)[out mutableBytes] + have;
    size_t room = [out length] - have, before = n;
    rc = apx_codec_process(c, &p, &n, &to, &room, 0);
    size_t now = [out length] - room;
    if (!rc && now == have && n == before) break;  // cut off: what there is
    have = now;
  }
  if (c) apx_codec_free(c);
  [out setLength:have];
  return out;
}
static NSMutableData *inflated(const uint8_t *p, size_t n) {
  NSMutableData *out = [NSMutableData data];
  for (int raw = 0; raw < 2; raw++) {  // some have a wrong header
    z_stream z = {0};
    if (raw && n < 2) break;
    if (raw ? inflateInit2(&z, -15) : inflateInit(&z)) return out;
    z.next_in = (Bytef *)(raw ? p + 2 : p);
    uint8_t *b = malloc(65536);
    size_t left = raw ? n - 2 : n;
    int how = Z_OK;
    while (how == Z_OK && [out length] < MOST_BYTES) {
      if (!z.avail_in && left) { z.avail_in = (uInt)MIN(left, 1u << 30); left -= z.avail_in; }
      z.next_out = b;
      z.avail_out = 65536;
      how = inflate(&z, Z_NO_FLUSH);
      [out appendBytes:b length:65536 - z.avail_out];  // also of a stream that is damaged further on
      if (how == Z_BUF_ERROR && z.avail_in + left && z.avail_out < 65536) how = Z_OK;
    }
    free(b);
    inflateEnd(&z);
    if ([out length] || !n) break;
  }
  return out;
}
static NSMutableData *unlzw(const uint8_t *p, size_t n, bool early) {
  NSMutableData *out = [NSMutableData data];
  static const int CLEAR = 256, END = 257;
  struct { int16_t before; uint8_t last; uint16_t length; } *t = calloc(4097, sizeof *t);
  uint8_t *word = malloc(4100);
  for (int i = 0; i < 256; i++) t[i].before = -1, t[i].last = (uint8_t)i, t[i].length = 1;
  int bits = 9, next = 258, old = -1;
  uint32_t have = 0;
  int got = 0;
  for (size_t i = 0; [out length] < MOST_BYTES;) {
    while (got < bits && i < n) have = have << 8 | p[i++], got += 8;
    if (got < bits) break;
    int code = (int)(have >> (got - bits) & ((1u << bits) - 1));
    got -= bits;
    if (code == END) break;
    if (code == CLEAR) { bits = 9; next = 258; old = -1; continue; }
    int from = code < next ? code : old;
    if (from < 0 || (code > next) || (code >= 256 && code < 258)) break;
    size_t length = t[from].length;
    for (int k = from, j = (int)length; k >= 0 && j > 0; k = t[k].before) word[--j] = t[k].last;
    if (code == next) word[length++] = word[0];
    [out appendBytes:word length:length];
    if (old >= 0 && next < 4096) t[next].before = (int16_t)old, t[next].last = word[0], t[next].length = (uint16_t)(t[old].length + 1), next++;
    old = code;
    int full = next + (early ? 1 : 0);
    bits = full >= 2048 ? 12 : full >= 1024 ? 11 : full >= 512 ? 10 : 9;
  }
  free(t);
  free(word);
  return out;
}
static NSMutableData *unbase85(const uint8_t *p, size_t n) {
  NSMutableData *out = [NSMutableData data];
  uint32_t v = 0;
  int have = 0;
  for (size_t i = 0; i < n && p[i] != '~'; i++) {
    if (p[i] == 'z' && !have) { [out appendBytes:"\0\0\0\0" length:4]; continue; }
    if (p[i] < '!' || p[i] > 'u') continue;
    v = v * 85 + p[i] - '!';
    if (++have < 5) continue;
    uint8_t b[4] = {(uint8_t)(v >> 24), (uint8_t)(v >> 16), (uint8_t)(v >> 8), (uint8_t)v};
    [out appendBytes:b length:4];
    v = 0;
    have = 0;
  }
  if (have > 1) {
    for (int i = have; i < 5; i++) v = v * 85 + 84;
    uint8_t b[4] = {(uint8_t)(v >> 24), (uint8_t)(v >> 16), (uint8_t)(v >> 8), (uint8_t)v};
    [out appendBytes:b length:(NSUInteger)have - 1];
  }
  return out;
}
static NSMutableData *unhex(const uint8_t *p, size_t n) {
  NSMutableData *out = [NSMutableData data];
  int half = -1;
  for (size_t i = 0; i < n && p[i] != '>'; i++) {
    int h = hex(p[i]);
    if (h < 0) continue;
    if (half < 0) { half = h; continue; }
    uint8_t b = (uint8_t)(half << 4 | h);
    [out appendBytes:&b length:1];
    half = -1;
  }
  uint8_t b = (uint8_t)(half << 4);
  if (half >= 0) [out appendBytes:&b length:1];
  return out;
}
static NSMutableData *unrun(const uint8_t *p, size_t n) {
  NSMutableData *out = [NSMutableData data];
  for (size_t i = 0; i < n && p[i] != 128 && [out length] < MOST_BYTES;) {
    size_t k = p[i++];
    if (k < 128) {
      k = MIN(k + 1, n - i);
      [out appendBytes:p + i length:k];
      i += k;
    } else if (i < n) {
      uint8_t b[128];
      memset(b, p[i++], sizeof b);
      [out appendBytes:b length:257 - k];
    }
  }
  return out;
}
// Each row said by how it differs from what is beside and above it.
static NSData *unpredicted(NSMutableData *in, PDFDict *how) {
  int predictor = (int)ApxPDFNumber(ApxPDFGet(how, "Predictor"), 1);
  if (predictor < 2) return in;
  double colors = ApxPDFNumber(ApxPDFGet(how, "Colors"), 1), bits = ApxPDFNumber(ApxPDFGet(how, "BitsPerComponent"), 8), columns = ApxPDFNumber(ApxPDFGet(how, "Columns"), 1);
  if (colors < 1 || colors > 64 || bits < 1 || bits > 16 || columns < 1 || columns > 1e7) return in;
  size_t pixel = ((size_t)colors * (size_t)bits + 7) / 8, row = ((size_t)colors * (size_t)bits * (size_t)columns + 7) / 8, n = [in length];
  uint8_t *b = [in mutableBytes];
  if (predictor == 2) {
    for (size_t at = 0; at + row <= n; at += row) {
      uint8_t *r = b + at;
      if (bits == 8) for (size_t i = pixel; i < row; i++) r[i] = (uint8_t)(r[i] + r[i - pixel]);
      if (bits == 16)
        for (size_t i = pixel; i + 1 < row; i += 2) {
          int v = (r[i] << 8 | r[i + 1]) + (r[i - pixel] << 8 | r[i - pixel + 1]);
          r[i] = (uint8_t)(v >> 8), r[i + 1] = (uint8_t)v;
        }
      if (bits < 8) {
        int each = (int)bits, most = (1 << each) - 1, past[64] = {0};
        for (size_t i = 0; i < (size_t)(columns * colors); i++) {
          int shift = 8 - each - (int)(i * (size_t)each % 8), c = (int)(i % (size_t)colors);
          uint8_t *q = r + i * (size_t)each / 8;
          past[c] = (past[c] + (*q >> shift)) & most;
          *q = (uint8_t)((*q & ~(most << shift)) | past[c] << shift);
        }
      }
    }
    return in;
  }
  NSMutableData *out = [NSMutableData dataWithLength:n - (n + row) / (row + 1)];  // a row that is cut off is as long as it is
  uint8_t *to = [out mutableBytes], *up = calloc(1, MIN(row, n) + 1);
  uint8_t *none = up;
  size_t rows = 0;
  for (size_t at = 0; at < n; at += row + 1, rows++) {
    size_t have = MIN(row, n - at - 1);
    uint8_t *r = to + rows * row;
    memcpy(r, b + at + 1, have);
    int kind = b[at];
    for (size_t i = 0; i < have; i++) {
      int left = i >= pixel ? r[i - pixel] : 0, above = up[i], corner = i >= pixel ? up[i - pixel] : 0, add = 0;
      if (kind == 1) add = left;
      if (kind == 2) add = above;
      if (kind == 3) add = (left + above) / 2;
      if (kind == 4) {
        int v = left + above - corner, a = abs(v - left), c = abs(v - above), e = abs(v - corner);
        add = a <= c && a <= e ? left : c <= e ? above : corner;
      }
      r[i] = (uint8_t)(r[i] + add);
    }
    up = r;
  }
  free(none);
  return out;
}
NSData *ApxPDFDecrypted(PDFStream *s) {
  ApxCGPDFDocument *d = s->dict->of;
  const PDFObject *filter = ApxPDFGetEither(s->dict, "Filter", "F");
  PDFArray *filters = ApxPDFArrayOf(filter);
  const char *type = ApxPDFNameOf(ApxPDFGet(s->dict, "Type")), *first = ApxPDFNameOf(filters ? ApxPDFAt(filters, 0) : filter);
  bool plain = s->isPlain || !d->isEncrypted || !d->isUnlocked || d->streamsArePlain || (first && !strcmp(first, "Crypt")) ||
               (type && (!strcmp(type, "XRef") || (d->metadataIsPlain && !strcmp(type, "Metadata"))));
  return plain ? [NSData dataWithBytesNoCopy:(void *)s->raw length:s->length freeWhenDone:NO] : decrypted(d, s->raw, s->length, s->number, s->generation);
}
NSData *ApxPDFData(PDFStream *s, CGPDFDataFormat *format) {
  if (format) *format = CGPDFDataFormatRaw;
  if (!s) return nil;
  ApxCGPDFDocument *d = s->dict->of;
  if (d->streamsIn > 2) return nil;  // one that is shared by JBIG2 pictures can say that it is such a picture itself
  NSData *data = ApxPDFDecrypted(s);
  const PDFObject *filter = ApxPDFGetEither(s->dict, "Filter", "F"), *how = ApxPDFGetEither(s->dict, "DecodeParms", "DP");
  PDFArray *filters = ApxPDFArrayOf(filter);
  size_t count = filters ? filters->count : filter->type == kCGPDFObjectTypeName ? 1 : 0;
  for (size_t i = 0; i < count; i++) {
    const char *f = ApxPDFNameOf(filters ? ApxPDFAt(filters, i) : filter);
    PDFArray *all = ApxPDFArrayOf(how);
    PDFDict *with = ApxPDFDictOf(all ? ApxPDFAt(all, i) : how);
    const uint8_t *p = [data bytes];
    size_t n = [data length];
    if (!f) continue;
#define IS(a, b) (!strcmp(f, a) || !strcmp(f, b))
    if (IS("FlateDecode", "Fl")) data = unpredicted(inflated(p, n), with);
    else if (IS("LZWDecode", "LZW")) data = unpredicted(unlzw(p, n, ApxPDFNumber(ApxPDFGet(with, "EarlyChange"), 1) != 0), with);
    else if (IS("BrotliDecode", "")) data = unpredicted(unbrotli(p, n), with);
    else if (IS("ASCII85Decode", "A85")) data = unbase85(p, n);
    else if (IS("ASCIIHexDecode", "AHx")) data = unhex(p, n);
    else if (IS("RunLengthDecode", "RL")) data = unrun(p, n);
    else if (IS("DCTDecode", "DCT")) { if (format) *format = CGPDFDataFormatJPEGEncoded; break; }
    else if (IS("JPXDecode", "JPX")) { if (format) *format = CGPDFDataFormatJPEG2000; break; }
    else if (IS("CCITTFaxDecode", "CCF")) data = ApxPDFFax(p, n, with, s->dict);
    else if (IS("JBIG2Decode", "")) { PDFStream *shared = ApxPDFStreamOf(ApxPDFGet(with, "JBIG2Globals")); d->streamsIn++; NSData *more = shared ? ApxPDFData(shared, NULL) : nil; d->streamsIn--; data = ApxPDFJBIG2(p, n, more, s->dict); }
    else if (strcmp(f, "Crypt")) { apx_gap([[NSString stringWithFormat:@"CGPDFDocument: the filter %s", f] UTF8String]); return nil; }
#undef IS
  }
  return data;
}

// ---- Documents ----
static void collect(ApxCGPDFDocument *d, PDFDict *node, NSMutableSet *seen, int depth) {
  if (!node || depth > DEEPEST || [d->pages count] >= MOST_PAGES) return;
  NSValue *id = [NSValue valueWithPointer:node];
  if ([seen containsObject:id]) return;
  [seen addObject:id];
  PDFArray *kids = ApxPDFArrayOf(ApxPDFGet(node, "Kids"));
  const char *type = ApxPDFNameOf(ApxPDFGet(node, "Type"));
  if (kids && !(type && !strcmp(type, "Page"))) {
    for (size_t i = 0; i < kids->count; i++) collect(d, ApxPDFDictOf(ApxPDFAt(kids, i)), seen, depth + 1);
    return;
  }
  ApxCGPDFPage *p = [[ApxCGPDFPage alloc] init];
  p->of = d;
  p->dict = node;
  p->number = node->page = [d->pages count] + 1;
  [d->pages addObject:[NSValue valueWithPointer:p]];
}
static PDFDict *catalog(ApxCGPDFDocument *d) { return ApxPDFDictOf(ApxPDFGet(d->trailer, "Root")); }

@implementation ApxCGPDFPage
- (id)retain { [of retain]; return self; }
- (oneway void)release { [of release]; }
- (id)autorelease { [of autorelease]; return self; }
- (void)_apxEnd { [super release]; }
- (CFTypeID)_cfTypeID { return CGPDFPageGetTypeID(); }
@end
@implementation ApxCGPDFDocument
- (id)initWithData:(NSData *)data {
  if (!(self = [super init])) return nil;
  now = &own;
  pthread_mutexattr_t a;
  pthread_mutexattr_init(&a);
  pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_init(&lock, &a);
  file = [data retain];
  bytes = [data bytes];
  length = [data length];
  streams = [[NSMutableDictionary alloc] init];
  fonts = [[NSMutableDictionary alloc] init];
  const uint8_t *start = find(bytes, bytes + MIN(length, 1024), "%PDF-");
  if (!start) { [self release]; return nil; }
  length -= (size_t)(start - bytes);  // places are counted from there
  bytes = start;
  // The last `startxref`
  const uint8_t *end = bytes + length, *at = NULL;
  for (const uint8_t *p = length > 2048 ? end - 2048 : bytes; (p = find(p, end, "startxref")); p += 9) at = p;
  bool good = false;
  if (at) {
    PDFReader r = {at + 9, end, self, 0, 0, true};
    PDFObject o;
    int64_t next = ApxPDFRead(&r, &o) && o.type == kCGPDFObjectTypeInteger ? o.i : -1;
    for (int i = 0; next >= 0 && i < 1024; i++) {
      int64_t before;
      good = read_table(self, next, &before, false);
      if (!good) break;
      next = before < next || i < 8 ? before : -1;
    }
  }
  if (!good || !catalog(self)) rebuild(self);
  if (!trailer) { [self release]; return nil; }
  look_for_locks(self);
  if (!isUnlocked) return self;
  if (!catalog(self)) { [self release]; return nil; }
  return self;
}
- (void)dealloc {
  for (NSValue *p in pages) [(ApxCGPDFPage *)[p pointerValue] _apxEnd];
  [pages release];
  [fonts release];
  [streams release];
  [outline release];
  [file release];
  ApxPDFArenaFree(&own);
  free(places);
  free(objects);
  free(isLoading);
  pthread_mutex_destroy(&lock);
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGPDFDocumentGetTypeID(); }
@end
#define LOCKED(d, ...) ({ pthread_mutex_t *m_ = &((ApxCGPDFDocument *)(d))->lock; pthread_mutex_lock(m_); __auto_type v_ = (__VA_ARGS__); pthread_mutex_unlock(m_); v_; })

CFTypeID CGPDFDocumentGetTypeID(void) { return (CFTypeID)[ApxCGPDFDocument class]; }
CFTypeID CGPDFPageGetTypeID(void) { return (CFTypeID)[ApxCGPDFPage class]; }
CGPDFDocumentRef CGPDFDocumentCreateWithProvider(CGDataProviderRef provider) {
  if (!provider) return NULL;
  NSData *data = (NSData *)CGDataProviderCopyData(provider);
  ApxCGPDFDocument *d = nil;
  @autoreleasepool { d = [[ApxCGPDFDocument alloc] initWithData:data]; }
  [data release];
  return (CGPDFDocumentRef)d;
}
CGPDFDocumentRef CGPDFDocumentCreateWithURL(CFURLRef url) {
  CGDataProviderRef p = url ? CGDataProviderCreateWithURL(url) : NULL;
  CGPDFDocumentRef d = CGPDFDocumentCreateWithProvider(p);
  CGDataProviderRelease(p);
  return d;
}
CGPDFDocumentRef CGPDFDocumentRetain(CGPDFDocumentRef d) { return (CGPDFDocumentRef)[(id)d retain]; }
void CGPDFDocumentRelease(CGPDFDocumentRef d) { [(id)d release]; }
static NSArray *pages_of(ApxCGPDFDocument *d) {
  if (!d->isUnlocked) return nil;
  if (!d->pages) {
    @autoreleasepool {
      d->pages = [[NSMutableArray alloc] init];
      collect(d, ApxPDFDictOf(ApxPDFGet(catalog(d), "Pages")), [NSMutableSet set], 0);
      if (![d->pages count] && !d->isRebuilt) {
        rebuild(d);
        collect(d, ApxPDFDictOf(ApxPDFGet(catalog(d), "Pages")), [NSMutableSet set], 0);
      }
    }
  }
  return d->pages;
}
size_t CGPDFDocumentGetNumberOfPages(CGPDFDocumentRef d) { return d ? LOCKED(d, [pages_of((ApxCGPDFDocument *)d) count]) : 0; }
CGPDFPageRef CGPDFDocumentGetPage(CGPDFDocumentRef d, size_t n) {
  if (!d) return NULL;
  NSArray *all = LOCKED(d, pages_of((ApxCGPDFDocument *)d));
  return n && n <= [all count] ? [[all objectAtIndex:n - 1] pointerValue] : NULL;
}
void CGPDFDocumentGetVersion(CGPDFDocumentRef ref, int *major, int *minor) {
  ApxCGPDFDocument *d = (ApxCGPDFDocument *)ref;
  int v[2] = {0, 0};
  const char *own = d ? LOCKED(d, ApxPDFNameOf(ApxPDFGet(catalog(d), "Version"))) : NULL;
  if (own) sscanf(own, "%d.%d", &v[0], &v[1]);
  else if (d && d->length > 8) v[0] = d->bytes[5] - '0', v[1] = d->bytes[7] - '0';
  if (major) *major = v[0];
  if (minor) *minor = v[1];
}
bool CGPDFDocumentIsEncrypted(CGPDFDocumentRef d) { return d && ((ApxCGPDFDocument *)d)->isEncrypted; }
bool CGPDFDocumentIsUnlocked(CGPDFDocumentRef d) { return d && ((ApxCGPDFDocument *)d)->isUnlocked; }
bool CGPDFDocumentUnlockWithPassword(CGPDFDocumentRef d, const char *password) {
  if (!d || !password) return false;
  @autoreleasepool {
    return LOCKED(d, ((ApxCGPDFDocument *)d)->isUnlocked && !((ApxCGPDFDocument *)d)->isEncrypted ? true : unlock((ApxCGPDFDocument *)d, password));
  }
}
static bool may(CGPDFDocumentRef ref, int bit) {
  ApxCGPDFDocument *d = (ApxCGPDFDocument *)ref;
  return d && d->isUnlocked && (!d->isEncrypted || d->isOwner || d->permissions >> (bit - 1) & 1);
}
bool CGPDFDocumentAllowsPrinting(CGPDFDocumentRef d) { return may(d, 3); }
bool CGPDFDocumentAllowsCopying(CGPDFDocumentRef d) { return may(d, 5); }
CGPDFDictionaryRef CGPDFDocumentGetCatalog(CGPDFDocumentRef d) { return d && CGPDFDocumentIsUnlocked(d) ? LOCKED(d, catalog((ApxCGPDFDocument *)d)) : NULL; }
CGPDFDictionaryRef CGPDFDocumentGetInfo(CGPDFDocumentRef d) { return d && CGPDFDocumentIsUnlocked(d) ? LOCKED(d, ApxPDFDictOf(ApxPDFGet(((ApxCGPDFDocument *)d)->trailer, "Info"))) : NULL; }
CGPDFArrayRef CGPDFDocumentGetID(CGPDFDocumentRef d) { return d ? LOCKED(d, ApxPDFArrayOf(ApxPDFGet(((ApxCGPDFDocument *)d)->trailer, "ID"))) : NULL; }

// ---- Pages ----
CGPDFPageRef CGPDFPageRetain(CGPDFPageRef p) { return (CGPDFPageRef)[(id)p retain]; }
void CGPDFPageRelease(CGPDFPageRef p) { [(id)p release]; }
size_t CGPDFPageGetPageNumber(CGPDFPageRef p) { return p ? ((ApxCGPDFPage *)p)->number : 0; }
CGPDFDocumentRef CGPDFPageGetDocument(CGPDFPageRef p) { return p ? (CGPDFDocumentRef)((ApxCGPDFPage *)p)->of : NULL; }
CGPDFDictionaryRef CGPDFPageGetDictionary(CGPDFPageRef p) { return p ? ((ApxCGPDFPage *)p)->dict : NULL; }
const PDFObject *ApxPDFInherited(ApxCGPDFPage *p, const char *key) {
  PDFDict *d = p->dict;
  for (int i = 0; d && i < DEEPEST; i++, d = ApxPDFDictOf(ApxPDFGet(d, "Parent"))) {
    const PDFObject *o = ApxPDFGet(d, key);
    if (o->type != kCGPDFObjectTypeNull) return o;
  }
  return &NOTHING;
}
static CGRect box_of(ApxCGPDFPage *p, CGPDFBox box) {
  static const char *const names[] = {"MediaBox", "CropBox", "BleedBox", "TrimBox", "ArtBox"};
  if (box < 0 || box > kCGPDFArtBox) return CGRectNull;
  CGRect r = box <= kCGPDFCropBox ? ApxPDFRect(ApxPDFInherited(p, names[box])) : ApxPDFRect(ApxPDFGet(p->dict, names[box]));
  if (!CGRectIsNull(r)) return r;
  // The standard: the crop box is by itself the media box, and the others the crop box. A page without any: US Letter, as most readers have it.
  return box == kCGPDFMediaBox ? CGRectMake(0, 0, 612, 792) : box_of(p, box == kCGPDFCropBox ? kCGPDFMediaBox : kCGPDFCropBox);
}
CGRect CGPDFPageGetBoxRect(CGPDFPageRef p, CGPDFBox box) { return p ? LOCKED(((ApxCGPDFPage *)p)->of, box_of((ApxCGPDFPage *)p, box)) : CGRectNull; }
int CGPDFPageGetRotationAngle(CGPDFPageRef p) {
  if (!p) return 0;
  int a = (int)ApxPDFNumber(LOCKED(((ApxCGPDFPage *)p)->of, ApxPDFInherited((ApxCGPDFPage *)p, "Rotate")), 0);
  return ((a % 360) + 360) % 360 / 90 * 90;
}
// Documented, step by step. UNDOCUMENTED, and what apps work around: a page that is smaller than the rectangle is not made larger.
CGAffineTransform CGPDFPageGetDrawingTransform(CGPDFPageRef p, CGPDFBox box, CGRect rect, int rotate, bool keep) {
  if (!p) return CGAffineTransformIdentity;
  CGRect b = CGRectIntersection(CGPDFPageGetBoxRect(p, box), CGPDFPageGetBoxRect(p, kCGPDFMediaBox));
  if (CGRectIsEmpty(b)) return CGAffineTransformIdentity;
  int angle = (((CGPDFPageGetRotationAngle(p) + rotate) % 360) + 360) % 360 / 90 * 90;
  bool lies = angle % 180 != 0;
  double w = lies ? b.size.height : b.size.width, h = lies ? b.size.width : b.size.height;
  double sx = fmin(1, rect.size.width / w), sy = fmin(1, rect.size.height / h);
  if (keep) sx = sy = fmin(sx, sy);
  static const double cos90[] = {1, 0, -1, 0}, sin90[] = {0, -1, 0, 1};  // clockwise, with y up
  double c = cos90[angle / 90], s = sin90[angle / 90];
  CGAffineTransform m = CGAffineTransformMakeTranslation(-CGRectGetMidX(b), -CGRectGetMidY(b));
  m = CGAffineTransformConcat(m, CGAffineTransformMake(c, s, -s, c, 0, 0));
  m = CGAffineTransformConcat(m, CGAffineTransformMakeScale(sx, sy));
  return CGAffineTransformConcat(m, CGAffineTransformMakeTranslation(CGRectGetMidX(rect), CGRectGetMidY(rect)));
}
void CGContextDrawPDFPage(CGContextRef c, CGPDFPageRef page) {
  if (!c || !page) return;
  ApxCGPDFDocument *d = ((ApxCGPDFPage *)page)->of;
  [d retain];
  pthread_mutex_lock(&d->lock);
  @autoreleasepool { ApxPDFDraw(c, (ApxCGPDFPage *)page); }
  pthread_mutex_unlock(&d->lock);
  [d release];
}

// ---- What apps read by themselves ----
CGPDFObjectType CGPDFObjectGetType(CGPDFObjectRef o) { return o ? (CGPDFObjectType)o->type : kCGPDFObjectTypeNull; }
bool CGPDFObjectGetValue(CGPDFObjectRef o, CGPDFObjectType type, void *value) {
  if (!o) return false;
  if (type == kCGPDFObjectTypeReal && o->type == kCGPDFObjectTypeInteger) {  // documented: an integer is a real number too
    if (value) *(CGPDFReal *)value = (CGPDFReal)o->i;
    return true;
  }
  if ((int)type != o->type) return false;
  if (!value) return true;
  switch (o->type) {
    case kCGPDFObjectTypeBoolean: *(CGPDFBoolean *)value = o->b; break;
    case kCGPDFObjectTypeInteger: *(CGPDFInteger *)value = o->i; break;
    case kCGPDFObjectTypeReal: *(CGPDFReal *)value = o->r; break;
    case kCGPDFObjectTypeName: *(const char **)value = o->name; break;
    case kCGPDFObjectTypeString: *(CGPDFStringRef *)value = o->string; break;
    case kCGPDFObjectTypeArray: *(CGPDFArrayRef *)value = o->array; break;
    case kCGPDFObjectTypeDictionary: *(CGPDFDictionaryRef *)value = o->dict; break;
    case kCGPDFObjectTypeStream: *(CGPDFStreamRef *)value = o->stream; break;
    default: break;
  }
  return true;
}
#define GETTERS(OF, KEY, FETCH)                                                                                                           \
  bool CGPDF##OF##GetObject(CGPDF##OF##Ref d, KEY k, CGPDFObjectRef *v) {                                                                  \
    if (!d) return false;                                                                                                                 \
    const PDFObject *o = LOCKED(d->of, FETCH);                                                                                             \
    if (o == &NOTHING) return false;                                                                                                       \
    if (v) *v = (CGPDFObjectRef)o;                                                                                                         \
    return true;                                                                                                                           \
  }                                                                                                                                        \
  static bool CGPDF##OF##Value(CGPDF##OF##Ref d, KEY k, CGPDFObjectType t, void *v) {                                                      \
    CGPDFObjectRef o;                                                                                                                      \
    return CGPDF##OF##GetObject(d, k, &o) && CGPDFObjectGetValue(o, t, v);                                                                 \
  }                                                                                                                                        \
  bool CGPDF##OF##GetBoolean(CGPDF##OF##Ref d, KEY k, CGPDFBoolean *v) { return CGPDF##OF##Value(d, k, kCGPDFObjectTypeBoolean, v); }      \
  bool CGPDF##OF##GetInteger(CGPDF##OF##Ref d, KEY k, CGPDFInteger *v) { return CGPDF##OF##Value(d, k, kCGPDFObjectTypeInteger, v); }      \
  bool CGPDF##OF##GetNumber(CGPDF##OF##Ref d, KEY k, CGPDFReal *v) { return CGPDF##OF##Value(d, k, kCGPDFObjectTypeReal, v); }             \
  bool CGPDF##OF##GetName(CGPDF##OF##Ref d, KEY k, const char **v) { return CGPDF##OF##Value(d, k, kCGPDFObjectTypeName, v); }             \
  bool CGPDF##OF##GetString(CGPDF##OF##Ref d, KEY k, CGPDFStringRef *v) { return CGPDF##OF##Value(d, k, kCGPDFObjectTypeString, v); }      \
  bool CGPDF##OF##GetArray(CGPDF##OF##Ref d, KEY k, CGPDFArrayRef *v) { return CGPDF##OF##Value(d, k, kCGPDFObjectTypeArray, v); }         \
  bool CGPDF##OF##GetDictionary(CGPDF##OF##Ref d, KEY k, CGPDFDictionaryRef *v) { return CGPDF##OF##Value(d, k, kCGPDFObjectTypeDictionary, v); } \
  bool CGPDF##OF##GetStream(CGPDF##OF##Ref d, KEY k, CGPDFStreamRef *v) { return CGPDF##OF##Value(d, k, kCGPDFObjectTypeStream, v); }
GETTERS(Dictionary, const char *, ApxPDFGet(d, k))
GETTERS(Array, size_t, ApxPDFAt(d, k))
bool CGPDFArrayGetNull(CGPDFArrayRef a, size_t i) { return a && i < a->count && LOCKED(a->of, ApxPDFAt(a, i))->type == kCGPDFObjectTypeNull; }
size_t CGPDFArrayGetCount(CGPDFArrayRef a) { return a ? a->count : 0; }
size_t CGPDFDictionaryGetCount(CGPDFDictionaryRef d) { return d ? d->count : 0; }
void CGPDFDictionaryApplyFunction(CGPDFDictionaryRef d, CGPDFDictionaryApplierFunction f, void *info) {
  for (size_t i = 0; d && i < d->count; i++) f(d->keys[i], (CGPDFObjectRef)LOCKED(d->of, ApxPDFFollow(d->of, &d->at[i])), info);
}
void CGPDFDictionaryApplyBlock(CGPDFDictionaryRef d, CGPDFDictionaryApplierBlock f, void *info) {
  for (size_t i = 0; d && i < d->count; i++) if (!f(d->keys[i], (CGPDFObjectRef)LOCKED(d->of, ApxPDFFollow(d->of, &d->at[i])), info)) return;
}
void CGPDFArrayApplyBlock(CGPDFArrayRef a, CGPDFArrayApplierBlock f, void *info) {
  for (size_t i = 0; a && i < a->count; i++) if (!f(i, (CGPDFObjectRef)LOCKED(a->of, ApxPDFAt(a, i)), info)) return;
}
size_t CGPDFStringGetLength(CGPDFStringRef s) { return s ? s->length : 0; }
const unsigned char *CGPDFStringGetBytePtr(CGPDFStringRef s) { return s ? s->bytes : NULL; }
// Annex D.2: Latin letters as in ISO 8859-1, but for these.
static const uint16_t HIGH[] = {0x2022, 0x2020, 0x2021, 0x2026, 0x2014, 0x2013, 0x0192, 0x2044, 0x2039, 0x203A, 0x2212, 0x2030, 0x201E, 0x201C, 0x201D, 0x2018, 0x2019,
                                0x201A, 0x2122, 0xFB01, 0xFB02, 0x0141, 0x0152, 0x0160, 0x0178, 0x017D, 0x0131, 0x0142, 0x0153, 0x0161, 0x017E, 0xFFFD, 0x20AC};
static const uint16_t LOW[] = {0x02D8, 0x02C7, 0x02C6, 0x02D9, 0x02DD, 0x02DB, 0x02DA, 0x02DC};
static NSData *in_pdf_letters(NSString *s) {  // nil: there is one that it lacks
  NSMutableData *out = s ? [NSMutableData data] : nil;
  for (NSUInteger i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    int b = c < 0x18 || (c >= 0x20 && c < 0x7F) || (c > 0xA0 && c < 0x100 && c != 0xAD) ? c : -1;
    for (int k = 0; b < 0 && k < 33; k++) if (HIGH[k] == c && c != 0xFFFD) b = 0x80 + k;
    for (int k = 0; b < 0 && k < 8; k++) if (LOW[k] == c) b = 0x18 + k;
    if (b < 0) return nil;
    uint8_t one = (uint8_t)b;
    [out appendBytes:&one length:1];
  }
  return out;
}
CFStringRef CGPDFStringCopyTextString(CGPDFStringRef s) {
  if (!s) return NULL;
  const uint8_t *b = s->bytes;
  NSString *out = nil;
  if (s->length >= 2 && ((b[0] == 0xFE && b[1] == 0xFF) || (b[0] == 0xFF && b[1] == 0xFE)))
    out = [[NSString alloc] initWithBytes:b + 2 length:(s->length - 2) & ~(size_t)1 encoding:b[0] == 0xFE ? NSUTF16BigEndianStringEncoding : NSUTF16LittleEndianStringEncoding];
  else if (s->length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF)
    out = [[NSString alloc] initWithBytes:b + 3 length:s->length - 3 encoding:NSUTF8StringEncoding];
  if (out) return (CFStringRef)out;
  unichar *u = malloc((s->length + 1) * sizeof *u);
  for (size_t i = 0; i < s->length; i++) u[i] = b[i] >= 0x80 && b[i] <= 0xA0 ? HIGH[b[i] - 0x80] : b[i] >= 0x18 && b[i] < 0x20 ? LOW[b[i] - 0x18] : b[i];
  out = [[NSString alloc] initWithCharacters:u length:s->length];
  free(u);
  return (CFStringRef)out;
}
// D:YYYYMMDDHHmmSSOHH'mm'
CFDateRef CGPDFStringCopyDate(CGPDFStringRef s) {
  if (!s || s->length < 4) return NULL;
  const char *p = (const char *)s->bytes;
  if (!strncmp(p, "D:", 2)) p += 2;
  int v[6] = {0, 1, 1, 0, 0, 0}, i = 0;
  for (; i < 6; i++) {
    int n = i ? 2 : 4, x = 0;
    for (int k = 0; k < n; k++) {
      if (p[k] < '0' || p[k] > '9') { if (!i) return NULL; n = 0; break; }
      x = x * 10 + p[k] - '0';
    }
    if (!n) break;
    v[i] = x;
    p += n;
  }
  int zone = 0;
  if (*p == '+' || *p == '-') {
    int h = 0, m = 0;
    if (sscanf(p + 1, "%2d'%2d", &h, &m) < 1) sscanf(p + 1, "%2d%2d", &h, &m);
    zone = (h * 60 + m) * (*p == '-' ? -60 : 60);
  }
  if (v[1] < 1 || v[1] > 12 || v[2] < 1 || v[2] > 31) return NULL;
  int64_t y = v[0] - (v[1] <= 2), era = (y >= 0 ? y : y - 399) / 400;  // the days since 1970 of a date
  int64_t yoe = y - era * 400, doy = (153 * (v[1] + (v[1] > 2 ? -3 : 9)) + 2) / 5 + v[2] - 1, days = era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468;
  return (CFDateRef)[[NSDate alloc] initWithTimeIntervalSince1970:(double)(days * 86400 + v[3] * 3600 + v[4] * 60 + v[5] - zone)];
}
CGPDFDictionaryRef CGPDFStreamGetDictionary(CGPDFStreamRef s) { return s ? s->dict : NULL; }
CFDataRef CGPDFStreamCopyData(CGPDFStreamRef s, CGPDFDataFormat *format) {
  if (!s) return NULL;
  NSData *out;
  @autoreleasepool {
    NSData *data = LOCKED(s->dict->of, ApxPDFData(s, format));
    out = data ? [[NSData alloc] initWithBytes:[data bytes] length:[data length]] : nil;  // it may outlive the document
  }
  return (CFDataRef)out;
}
