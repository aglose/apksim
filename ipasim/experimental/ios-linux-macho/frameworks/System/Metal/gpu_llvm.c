// Reads LLVM bitcode and translates its functions. The format is LLVM's own, described in "LLVM Bitcode File Format" and, for the numbers of the
// records, in llvm/Bitcode/LLVMBitCodes.h (Apache License 2.0 with LLVM exceptions). Nothing of LLVM's code is in here.
//
// The bytes come from an app, so that nothing in them is believed: every length is checked, and an odd file ends in `why`, not in a crash.
#include <math.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gpu_llvm.h"

// ---- Memory and errors ----
typedef struct Chunk { struct Chunk *next; size_t used, size; } Chunk;
typedef struct { Chunk *chunks, *mark; size_t total, marked, limit; int64_t work; int deep; jmp_buf out; char why[200]; } Room;  // work: what is left of it, about nanoseconds
#define MOST_WORK ((int64_t)(apxg_patience * 1e9))
enum { MOST_BYTES = 256 << 20 };  // for one translation, and as many for reading
__attribute__((noreturn, format(printf, 2, 3))) static void fail(Room *r, const char *format, ...) {
  va_list a;
  va_start(a, format);
  vsnprintf(r->why, sizeof r->why, format, a);
  va_end(a);
  r->deep = 0;
  longjmp(r->out, 1);
}
static void spend(Room *r, int64_t n) { if ((r->work -= n) < 0) fail(r, "it takes too much work: its calls, types or constants multiply"); }
static void *take(Room *r, size_t n) {  // zeroed
  spend(r, 20 + (int64_t)(n / 16 & 0xffffffff));
  if (n > r->limit || (r->total += n = (n + 15) & ~(size_t)15) > r->limit) fail(r, "the module is too large");
  if (!r->chunks || r->chunks->size - r->chunks->used < n) {
    size_t size = n > 65536 - sizeof(Chunk) ? n : 65536 - sizeof(Chunk);
    Chunk *c = calloc(1, sizeof *c + size);
    if (!c) fail(r, "no memory");
    c->size = size;
    c->next = r->chunks;
    r->chunks = c;
  }
  void *at = (char *)(r->chunks + 1) + r->chunks->used;
  r->chunks->used += n;
  return at;
}
static void drop(Room *r, Chunk *until) { for (Chunk *c = r->chunks, *next; c != until; c = next) { next = c->next; free(c); } r->chunks = until; }
static void mark(Room *r) { r->mark = r->chunks, r->marked = r->total; if (r->chunks) r->chunks->used = r->chunks->size; }  // what is taken from here on goes with back()
static void back(Room *r) { drop(r, r->mark); r->total = r->marked, r->deep = 0; }
#define TAKE(r, T, n) ((T *)take(r, sizeof(T) * (size_t)(n)))
#define APPEND(r, list, n, cap) ((n) == (cap) ? (void)((list) = grown(r, list, sizeof *(list), n, &(cap))) : (void)0, &(list)[(n)++])
static void *grown(Room *r, void *old, size_t each, int n, int *cap) {
  *cap = *cap ? *cap * 2 : 8;
  void *new = take(r, each * (size_t)*cap);
  if (n) memcpy(new, old, each * (size_t)n);
  return new;
}

// ---- The stream of bits ----
typedef struct { const uint8_t *bytes; uint64_t at, end; Room *room; } Bits;
static uint64_t fixed(Bits *b, unsigned n) {
  if (n > 64 || b->end - b->at < n) fail(b->room, "the module ends too early");
  uint64_t v = 0;
  for (unsigned got = 0; got < n;) {
    unsigned skip = b->at & 7, some = 8 - skip < n - got ? 8 - skip : n - got;
    v |= (uint64_t)((b->bytes[b->at >> 3] >> skip) & ((1u << some) - 1)) << got;
    got += some, b->at += some;
  }
  return v;
}
static uint64_t vbr(Bits *b, unsigned n) {
  if (n < 2 || n > 32) fail(b->room, "a number of an impossible width");
  uint64_t v = 0;
  for (unsigned shift = 0; ; shift += n - 1) {
    uint64_t part = fixed(b, n), high = 1ull << (n - 1);
    if (shift < 64) v |= (part & (high - 1)) << shift;
    if (!(part & high)) return v;
  }
}
static void align32(Bits *b) { b->at = (b->at + 31) & ~31ull; if (b->at > b->end) fail(b->room, "the module ends too early"); }
typedef struct { uint8_t kind; uint64_t value; } Op;  // kind: 0 a number that is always the same, else LLVM's: 1 fixed, 2 vbr, 3 array, 4 char6, 5 blob
typedef struct { Op *ops; int n; } Abbrev;
typedef struct Block Block;
typedef struct { uint32_t code, n; const uint64_t *v; const uint8_t *blob; uint32_t blob_bytes; Block *block; } Record;  // or a block
struct Block { uint32_t id; Record *items; int n; };
typedef struct { uint32_t block; Abbrev *list; int n, cap; } Known;
typedef struct { Known *known; int nknown, cap_known; } Reader;
static Known *known_for(Room *r, Reader *in, uint32_t block) {
  spend(r, in->nknown);
  for (int k = 0; k < in->nknown; k++) if (in->known[k].block == block) return &in->known[k];
  Known *k = APPEND(r, in->known, in->nknown, in->cap_known);
  *k = (Known){.block = block};
  return k;
}
static Abbrev abbreviation(Bits *b) {
  Abbrev a = {0};
  a.n = (int)vbr(b, 5);
  if (a.n > 4096) fail(b->room, "an impossible abbreviation");
  a.ops = TAKE(b->room, Op, a.n);
  for (int k = 0; k < a.n; k++) {
    if (fixed(b, 1)) { a.ops[k] = (Op){0, vbr(b, 8)}; continue; }
    unsigned kind = (unsigned)fixed(b, 3);
    if (kind < 1 || kind > 5) fail(b->room, "an unknown kind of abbreviation");
    a.ops[k].kind = (uint8_t)kind;
    if (kind <= 2 && !(a.ops[k].value = vbr(b, 5))) a.ops[k] = (Op){0, 0};
  }
  return a;
}
static uint64_t scalar(Bits *b, Op o) {
  static const char six[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._";
  switch (o.kind) {
    case 0: return o.value;
    case 1: return fixed(b, (unsigned)o.value);
    case 2: return vbr(b, (unsigned)o.value);
    case 4: return (uint64_t)six[fixed(b, 6)];
  }
  fail(b->room, "an abbreviation in the wrong place");
}
static Block *block(Bits *b, Reader *in, uint32_t id, unsigned width, int depth) {
  if (depth > 16) fail(b->room, "blocks within blocks without an end");
  Room *r = b->room;
  Block *out = TAKE(r, Block, 1);
  out->id = id;
  Abbrev *abbrevs = NULL;
  int nabbrevs = 0, cap_abbrevs = 0, cap = 0;
  uint64_t *v = NULL;
  int nv = 0, capv = 0;
  Known *k = known_for(r, in, id), *about = NULL;
  for (int n = 0; n < k->n; n++) *APPEND(r, abbrevs, nabbrevs, cap_abbrevs) = k->list[n];
  for (;;) {
    if (depth == 0 && b->end - b->at < 32) break;  // the outermost has no end of its own
    uint64_t what = fixed(b, width);
    if (what == 0) { if (!depth) break; align32(b); break; }
    if (what == 1) {
      uint32_t inner = (uint32_t)vbr(b, 8);
      unsigned w = (unsigned)vbr(b, 4);
      align32(b);
      uint64_t end = b->at + 32 + 32 * fixed(b, 32);
      if (end > b->end || w < 2 || w > 32) { if (!depth) break; fail(r, "a block that is longer than the module"); }
      if (depth == 0 && inner != 13 && inner != 8 && inner != 23 && inner != 25 && inner != 0) break;  // something else begins
      Bits part = {b->bytes, b->at, end, r};
      Record item = {.block = block(&part, in, inner, w, depth + 1)};
      b->at = end;
      *APPEND(r, out->items, out->n, cap) = item;
      continue;
    }
    if (what == 2) {
      Abbrev a = abbreviation(b);
      if (id == 0 && about) *APPEND(r, about->list, about->n, about->cap) = a;
      else *APPEND(r, abbrevs, nabbrevs, cap_abbrevs) = a;
      continue;
    }
    Record item = {0};
    nv = 0;
    if (what == 3) {
      item.code = (uint32_t)vbr(b, 6);
      uint64_t n = vbr(b, 6);
      if (n > (b->end - b->at) / 6) fail(r, "a record that is longer than the module");
      for (uint64_t j = 0; j < n; j++) *APPEND(r, v, nv, capv) = vbr(b, 6);
    } else {
      if (what - 4 >= (uint64_t)nabbrevs) fail(r, "an unknown abbreviation");
      Abbrev a = abbrevs[what - 4];
      bool first = true;
#define GIVE(x) do { uint64_t x_ = (x); if (first) item.code = (uint32_t)x_, first = false; else *APPEND(r, v, nv, capv) = x_; } while (0)
      for (int j = 0; j < a.n; j++) {
        if (a.ops[j].kind == 3) {
          uint64_t n = vbr(b, 6);
          if (j + 1 >= a.n || n > b->end - b->at) fail(r, "a list that is longer than the module");
          if (!a.ops[j + 1].kind && n > 65536) fail(r, "an impossible list");
          for (uint64_t e = 0; e < n; e++) GIVE(scalar(b, a.ops[j + 1]));
          j++;
        } else if (a.ops[j].kind == 5) {
          uint64_t n = vbr(b, 6);
          align32(b);
          if (n > (b->end - b->at) / 8) fail(r, "bytes that are longer than the module");
          item.blob = b->bytes + (b->at >> 3);
          item.blob_bytes = (uint32_t)n;
          b->at += n * 8;
          align32(b);
        } else GIVE(scalar(b, a.ops[j]));
      }
    }
    if (id == 0 && item.code == 1 && nv) { about = known_for(r, in, (uint32_t)v[0]); continue; }
    uint64_t *own = TAKE(r, uint64_t, nv + 1);
    if (nv) memcpy(own, v, sizeof *own * (size_t)nv);
    item.v = own, item.n = (uint32_t)nv;
    *APPEND(r, out->items, out->n, cap) = item;
  }
  return out;
}

// ---- Modules ----
typedef enum { T_VOID, T_INT, T_HALF, T_FLOAT, T_DOUBLE, T_POINTER, T_VECTOR, T_ARRAY, T_STRUCT, T_FUNCTION, T_LABEL, T_METADATA, T_OPAQUE, T_OTHER } Kind;
typedef struct Type {
  Kind kind;
  uint32_t bits;               // of an integer; the address space of a pointer
  uint64_t count;
  int of;                      // of a vector, an array, a pointer that says what it points to (-1: it does not), a function's result
  int *parts, nparts;          // of a struct, a function
  bool packed, vararg, measured, busy;
  uint64_t size, align;        // `size` with the padding at the end
  int nflat;                   // the numbers in it
  LlScalar *flat;
  uint32_t *offsets;
  uint32_t *starts;            // of each part of a struct
  int *firsts;                 // the first number of each part
} Type;
typedef enum { V_NONE, V_GLOBAL, V_FUNCTION, V_CONSTANT, V_LOCAL } Sort;
typedef struct {
  Sort sort;
  int type;                    // of the value itself
  const Record *record;        // of a constant
  int about;                   // V_GLOBAL, V_FUNCTION: which one
  int *slots;                  // V_LOCAL
  int narrow;                  // V_LOCAL: a column whose signed value it is, plus 1, when a 64-bit integer came from one
} Value;
typedef struct { const char *name; int type; bool constant; uint32_t space; int initial, column; void *data; } Global;  // initial: a value, plus 1; column: that holds its address, plus 1
typedef struct { const char *name; int type; bool defined; const Block *body; } Function;
typedef struct { uint8_t kind; const char *text; int *parts; int n; int type, value; } Meta;  // kind: 1 text, 2 a node, 3 a value, 0 something else
typedef struct { const char *name; int *nodes; int n; } Named;
struct LlModule {
  Room room;
  uint8_t *bytes;
  Type *types; int ntypes, cap_types;
  Value *values; int nvalues, cap_values;
  Global *globals; int nglobals, cap_globals;
  Function *functions; int nfunctions, cap_functions;
  Meta *meta; int nmeta, cap_meta;
  Named *named; int nnamed, cap_named;
  bool relative, started;
  const Type *said; int nsaid; // the types as they stand in the file, not measured,
  Type *first;                 // and where they are written to for each translation
};
#define ROOM (&m->room)
static uint64_t arg(LlModule *m, const Record *r, uint32_t k) { if (k >= r->n) fail(ROOM, "a record that is too short"); return r->v[k]; }
static Type *type_at(LlModule *m, uint64_t id) { if (id >= (uint64_t)m->ntypes) fail(ROOM, "an unknown type"); return &m->types[id]; }
static const char *letters(LlModule *m, const Record *r, uint32_t from) {
  char *s = TAKE(ROOM, char, r->n + 1);
  for (uint32_t k = from; k < r->n; k++) s[k - from] = (char)r->v[k];
  return s;
}
static int64_t signed_vbr(uint64_t v) { return v & 1 ? v == 1 ? INT64_MIN : -(int64_t)(v >> 1) : (int64_t)(v >> 1); }

static uint64_t type_number(uint64_t id) { return id > INT32_MAX ? INT32_MAX : id; }  // checked when all are known
static void check_types(LlModule *m) {
  for (int k = 0; k < m->ntypes; k++) {
    const Type *t = &m->types[k];
    if (t->of != -1) type_at(m, (uint64_t)t->of);
    for (int j = 0; j < t->nparts; j++) type_at(m, (uint64_t)t->parts[j]);
    if (t->kind != T_VECTOR) continue;
    Kind of = m->types[t->of].kind;
    if (of != T_INT && of != T_HALF && of != T_FLOAT && of != T_DOUBLE && of != T_POINTER) fail(ROOM, "a vector of something else than numbers");
  }
}
static void read_types(LlModule *m, const Block *b) {
  for (int k = 0; k < b->n; k++) {
    const Record *r = &b->items[k];
    if (r->block || r->code == 1 || r->code == 19) continue;  // how many there are; the name of the next
    Type t = {.of = -1};
#define INNER(i) ((int)type_number(arg(m, r, i)))
    switch (r->code) {
      case 2: t.kind = T_VOID; break;
      case 3: t.kind = T_FLOAT; break;
      case 4: t.kind = T_DOUBLE; break;
      case 5: t.kind = T_LABEL; break;
      case 6: t.kind = T_OPAQUE; break;
      case 7: t.kind = T_INT; t.bits = (uint32_t)arg(m, r, 0); break;
      case 8: t.kind = T_POINTER; t.of = INNER(0); t.bits = r->n > 1 ? (uint32_t)r->v[1] : 0; break;
      case 25: t.kind = T_POINTER; t.bits = (uint32_t)arg(m, r, 0); break;
      case 10: t.kind = T_HALF; break;
      case 11: t.kind = T_ARRAY; t.count = arg(m, r, 0); t.of = INNER(1); break;
      case 12: t.kind = T_VECTOR; t.count = arg(m, r, 0); t.of = INNER(1); if (r->n > 2) t.kind = T_OTHER; break;
      case 16: t.kind = T_METADATA; break;
      case 18: case 20: case 21:
        t.kind = r->code == 21 ? T_FUNCTION : T_STRUCT;
        if (r->code == 21) t.vararg = arg(m, r, 0), t.of = INNER(1); else t.packed = arg(m, r, 0);
        t.nparts = (int)r->n - (r->code == 21 ? 2 : 1);
        t.parts = TAKE(ROOM, int, t.nparts);
        for (int j = 0; j < t.nparts; j++) t.parts[j] = INNER((uint32_t)(r->code == 21 ? 2 : 1) + (uint32_t)j);
        break;
      default: t.kind = T_OTHER;
    }
    *APPEND(ROOM, m->types, m->ntypes, m->cap_types) = t;
  }
}
// How a type lies in memory: that of every 64-bit system of Apple's, with vectors rounded up to a power of two. And the numbers in it, in order.
static Type *measured(LlModule *m, uint64_t id) {
  Type *t = type_at(m, id);
  if (t->measured) return t;
  if (t->busy) fail(ROOM, "a type within itself");
  if (++m->room.deep > 200) fail(ROOM, "types that are nested too deeply");
  t->busy = true;
  LlScalar one = {0};
  uint64_t bytes = 0, most = 1;
  switch (t->kind) {
    case T_INT:
      if (t->bits > 64 || (t->bits > 32 && t->bits != 64) || !t->bits) fail(ROOM, "integers of %u bits", t->bits);
      one = (LlScalar){LL_INT, (uint8_t)t->bits}, bytes = t->bits <= 8 ? 1 : t->bits <= 16 ? 2 : t->bits <= 32 ? 4 : 8;
      break;
    case T_HALF: one = (LlScalar){LL_HALF, 16}, bytes = 2; break;
    case T_FLOAT: one = (LlScalar){LL_FLOAT, 32}, bytes = 4; break;
    case T_POINTER: one = (LlScalar){LL_POINTER, 64}, bytes = 8; break;
    case T_DOUBLE: fail(ROOM, "numbers of 64 bits with a point");
    case T_VECTOR: case T_ARRAY: {
      const Type *of = measured(m, (uint64_t)t->of);
      if (t->count && of->size > (1u << 30) / t->count) fail(ROOM, "a type that is too large");
      uint64_t scalars = of->nflat < 0 || (of->nflat && t->count > 4096) ? 5000 : of->nflat ? (uint64_t)of->nflat * t->count : 0;
      t->size = of->size * t->count;
      t->align = of->align;
      if (t->kind == T_VECTOR) {
        for (t->align = 1; t->align < t->size; ) t->align *= 2;
        t->size = t->align;
      }
      if (scalars <= 4096) {
        t->nflat = (int)scalars;
        t->flat = TAKE(ROOM, LlScalar, t->nflat + 1), t->offsets = TAKE(ROOM, uint32_t, t->nflat + 1);
        for (int k = 0; k < t->nflat; k++) t->flat[k] = of->flat[k % of->nflat], t->offsets[k] = (uint32_t)(of->size * (uint64_t)(k / of->nflat) + of->offsets[k % of->nflat]);
      } else t->nflat = -1;  // a table, which is only reached through its address
      t->measured = true, t->busy = false, m->room.deep--;
      return t;
    }
    case T_STRUCT: {
      uint64_t n = 0;
      for (int k = 0; k < t->nparts; k++) { const Type *p = measured(m, (uint64_t)t->parts[k]); n = p->nflat < 0 || n > 4096 ? 5000 : n + (uint64_t)p->nflat; }
      if (n <= 4096) t->flat = TAKE(ROOM, LlScalar, n + 1), t->offsets = TAKE(ROOM, uint32_t, n + 1);
      t->nflat = n <= 4096 ? (int)n : -1;
      t->starts = TAKE(ROOM, uint32_t, t->nparts + 1), t->firsts = TAKE(ROOM, int, t->nparts + 1);
      int at = 0;
      for (int k = 0; k < t->nparts; k++) {
        const Type *p = measured(m, (uint64_t)t->parts[k]);
        uint64_t a = t->packed ? 1 : p->align;
        bytes = (bytes + a - 1) / a * a;
        most = a > most ? a : most;
        t->starts[k] = (uint32_t)bytes, t->firsts[k] = at;
        if (t->nflat >= 0) for (int j = 0; j < p->nflat; j++, at++) t->flat[at] = p->flat[j], t->offsets[at] = (uint32_t)bytes + p->offsets[j];
        if ((bytes += p->size) > 1u << 30) fail(ROOM, "a type that is too large");
      }
      t->size = (bytes + most - 1) / most * most, t->align = most;
      t->measured = true, t->busy = false, m->room.deep--;
      return t;
    }
    default: break;  // nothing in it
  }
  t->size = bytes, t->align = bytes ? bytes : 1;
  if (one.bits) t->nflat = 1, t->flat = TAKE(ROOM, LlScalar, 1), t->offsets = TAKE(ROOM, uint32_t, 1), *t->flat = one;
  t->measured = true, t->busy = false, m->room.deep--;
  return t;
}
static uint64_t part_offset(LlModule *m, const Type *t, uint64_t part) {  // of a struct that is measured
  if (part >= (uint64_t)t->nparts) fail(ROOM, "a part that a struct does not have");
  return t->starts[part];
}
static bool alike(const Type *a, const Type *b) {  // whether they have the same numbers
  if (a == b) return a->nflat >= 0;
  if (a->nflat != b->nflat || a->nflat < 0) return false;
  for (int k = 0; k < a->nflat; k++) if (a->flat[k].kind != b->flat[k].kind || a->flat[k].bits != b->flat[k].bits) return false;
  return true;
}
static int find_type(LlModule *m, Kind kind) {
  spend(ROOM, m->ntypes);
  for (int k = 0; k < m->ntypes; k++) if (m->types[k].kind == kind && (kind != T_INT || m->types[k].bits == 32)) return k;
  *APPEND(ROOM, m->types, m->ntypes, m->cap_types) = (Type){.kind = kind, .of = -1, .bits = kind == T_INT ? 32 : 0};
  return m->ntypes - 1;
}
static void add_constants(LlModule *m, const Block *b, Value **values, int *n, int *cap) {
  int type = -1;
  for (int k = 0; k < b->n; k++) {
    const Record *r = &b->items[k];
    if (r->block) continue;
    if (r->code == 1) { type = (int)arg(m, r, 0); type_at(m, (uint64_t)type); continue; }
    *APPEND(ROOM, *values, *n, *cap) = (Value){.sort = V_CONSTANT, .type = type >= 0 ? type : find_type(m, T_INT), .record = r};
  }
}
static void read_metadata(LlModule *m, const Block *b) {
  const char *name = NULL;
  for (int k = 0; k < b->n; k++) {
    const Record *r = &b->items[k];
    if (r->block) continue;
    Meta x = {0};
    switch (r->code) {
      case 35: {  // all texts: their lengths as numbers of 6 bits, then their letters
        uint64_t n = arg(m, r, 0), from = arg(m, r, 1), at = from;
        if (from > r->blob_bytes || n > r->blob_bytes * 8ull) fail(ROOM, "texts that are longer than the module");
        Bits lengths = {r->blob, 0, from * 8, ROOM};
        for (uint64_t j = 0; j < n; j++) {
          uint64_t length = vbr(&lengths, 6);
          if (length > r->blob_bytes - at) fail(ROOM, "texts that are longer than the module");
          char *s = TAKE(ROOM, char, length + 1);
          memcpy(s, r->blob + at, length);
          at += length;
          *APPEND(ROOM, m->meta, m->nmeta, m->cap_meta) = (Meta){.kind = 1, .text = s};
        }
        continue;
      }
      case 4: name = letters(m, r, 0); continue;
      case 10: {
        Named *n = APPEND(ROOM, m->named, m->nnamed, m->cap_named);
        *n = (Named){.name = name ? name : "", .nodes = TAKE(ROOM, int, r->n + 1), .n = (int)r->n};
        for (uint32_t j = 0; j < r->n; j++) n->nodes[j] = (int)r->v[j];
        continue;
      }
      case 6: case 36: case 38: case 39: case 11: continue;  // these are not in the list
      case 1: x.kind = 1, x.text = letters(m, r, 0); break;
      case 2: x.kind = 3, x.type = (int)arg(m, r, 0), x.value = (int)arg(m, r, 1); break;
      case 3: case 5:
        x.kind = 2, x.n = (int)r->n, x.parts = TAKE(ROOM, int, r->n + 1);
        for (uint32_t j = 0; j < r->n; j++) x.parts[j] = (int)r->v[j] - 1;
        break;
      default: break;
    }
    *APPEND(ROOM, m->meta, m->nmeta, m->cap_meta) = x;
  }
}
static const char *name_in(LlModule *m, const Record *table, uint64_t at, uint64_t n) {
  char *s = TAKE(ROOM, char, (table && at <= table->blob_bytes && n <= table->blob_bytes - at ? n : 0) + 1);
  if (table && at <= table->blob_bytes && n <= table->blob_bytes - at) memcpy(s, table->blob + at, n);
  return s;
}
static void read_module(LlModule *m, const Block *b, const Block *texts) {
  const Record *table = NULL;
  int version = 0, bodies = 0;
  for (int k = 0; texts && k < texts->n; k++) if (!texts->items[k].block && texts->items[k].code == 1) table = &texts->items[k];
  for (int k = 0; k < b->n; k++) if (!b->items[k].block && b->items[k].code == 1) version = (int)arg(m, &b->items[k], 0);
  m->relative = version >= 1;
  for (int k = 0; k < b->n; k++) if (b->items[k].block && b->items[k].block->id == 17) read_types(m, b->items[k].block);
  check_types(m);
  uint32_t skip = version >= 2 ? 2 : 0;
  for (int k = 0; k < b->n; k++) {
    const Record *r = &b->items[k];
    if (r->block) continue;
    if (r->code == 3) {
      const char *layout = letters(m, r, 0), *p = strstr(layout, "p:");
      if (layout[0] == 'E' || (p && (p == layout || p[-1] == '-') && strncmp(p, "p:64", 4))) fail(ROOM, "a layout of memory other than that of this system: %.60s", layout);
    }
    if (r->code != 7 && r->code != 8 && r->code != 14 && r->code != 9) continue;
    const char *name = skip ? name_in(m, table, arg(m, r, 0), arg(m, r, 1)) : "";
    uint64_t type = arg(m, r, skip);
    const Type *t = type_at(m, type);
    if (r->code == 7) {
      uint64_t flags = arg(m, r, skip + 1);
      Global g = {.name = name, .constant = flags & 1, .initial = (int)arg(m, r, skip + 2)};
      if (flags & 2) g.type = (int)type, g.space = (uint32_t)(flags >> 2);
      else if (t->kind == T_POINTER && t->of >= 0) g.type = t->of, g.space = t->bits;
      else fail(ROOM, "a variable without a type");
      *APPEND(ROOM, m->globals, m->nglobals, m->cap_globals) = g;
      *APPEND(ROOM, m->values, m->nvalues, m->cap_values) = (Value){.sort = V_GLOBAL, .type = find_type(m, T_POINTER), .about = m->nglobals - 1};
    } else if (r->code == 8) {
      if (t->kind == T_POINTER && t->of >= 0) type = (uint64_t)t->of, t = type_at(m, type);
      if (t->kind != T_FUNCTION) fail(ROOM, "a function without a type");
      *APPEND(ROOM, m->functions, m->nfunctions, m->cap_functions) = (Function){.name = name, .type = (int)type, .defined = !arg(m, r, skip + 2)};
      *APPEND(ROOM, m->values, m->nvalues, m->cap_values) = (Value){.sort = V_FUNCTION, .type = find_type(m, T_POINTER), .about = m->nfunctions - 1};
    } else *APPEND(ROOM, m->values, m->nvalues, m->cap_values) = (Value){0};  // another name for one of them
  }
  for (int k = 0; k < b->n; k++) {
    const Block *in = b->items[k].block;
    if (!in) continue;
    if (in->id == 11) add_constants(m, in, &m->values, &m->nvalues, &m->cap_values);
    if (in->id == 15) read_metadata(m, in);
    if (in->id == 12) {
      while (bodies < m->nfunctions && !m->functions[bodies].defined) bodies++;
      if (bodies < m->nfunctions) m->functions[bodies++].body = in;
    }
    if (in->id == 14 && !skip) for (int j = 0; j < in->n; j++) {
      const Record *r = &in->items[j];
      if (r->block || (r->code != 1 && r->code != 3) || !r->n || r->v[0] >= (uint64_t)m->nvalues) continue;
      const Value *v = &m->values[r->v[0]];
      const char *name = letters(m, r, r->code == 1 ? 1 : 2);
      if (v->sort == V_FUNCTION) m->functions[v->about].name = name;
      if (v->sort == V_GLOBAL) m->globals[v->about].name = name;
    }
  }
}
static void fresh_types(LlModule *m) { if (m->nsaid) memcpy(m->first, m->said, sizeof *m->first * (size_t)m->nsaid); m->types = m->first, m->ntypes = m->cap_types = m->nsaid; }
LlModule *apxl_open(const void *bytes, size_t length, int n, char **why) {
  *why = NULL;
  uint8_t *in = NULL;
  LlModule *m = NULL;
  bool any = false;
  if (length < 8) return NULL;
  for (size_t at = 0; at <= length - 8; at++) {
    const uint8_t *b = (const uint8_t *)bytes + at;
    if (b[0] != 'B' || b[1] != 'C' || b[2] != 0xC0 || b[3] != 0xDE) continue;
    if (!in) {  // one copy for all that begin somewhere in it, and one amount of work
      m = calloc(1, sizeof *m), in = malloc(length);
      if (!m || !in) { free(m); free(in); *why = strdup("no memory"); return NULL; }
      memcpy(in, bytes, length);
      m->bytes = in;
      m->room.work = MOST_WORK;
      m->room.limit = length > (MOST_BYTES - (1 << 20)) / 128 ? MOST_BYTES : 128 * length + (1 << 20);
    }
    size_t end = 0;
    Block *all = NULL;
    if (!setjmp(m->room.out)) {
      Reader reader = {0};
      Bits bits = {in + at, 32, (uint64_t)(length - at) * 8, ROOM};
      all = block(&bits, &reader, ~0u, 2, 0);
      end = (size_t)(bits.at >> 3);
    }
    if (m->room.work < 0) break;
    const Block *module = NULL, *texts = NULL;
    for (int k = 0; all && k < all->n; k++) if (all->items[k].block) {
      if (all->items[k].block->id == 8 && !module) module = all->items[k].block;
      if (all->items[k].block->id == 23) texts = all->items[k].block;
    }
    any |= module != NULL;
    if (!module || n-- > 0) {  // not one, or not the one
      drop(ROOM, NULL);
      m->room.total = 0;
      if (module && end > 4) at += (end - 4) & ~(size_t)3;
      continue;
    }
    if (!setjmp(m->room.out)) {
      read_module(m, module, texts);
      m->said = m->types, m->nsaid = m->ntypes, m->first = TAKE(ROOM, Type, m->ntypes + 1);
      mark(ROOM);
      m->room.limit = m->room.total + MOST_BYTES;
      fresh_types(m);
      return m;
    }
    *why = apxg_message(m->room.why);
    apxl_close(m);
    return NULL;
  }
  if (m && !any && m->room.why[0]) *why = apxg_message(m->room.why);
  apxl_close(m);
  return NULL;
}
void apxl_close(LlModule *m) {
  if (!m) return;
  drop(ROOM, NULL);
  free(m->bytes);
  free(m);
}
int apxl_functions(const LlModule *m) { return m->nfunctions; }
const char *apxl_function(const LlModule *m, int k, bool *defined) { if (defined) *defined = m->functions[k].body; return m->functions[k].name; }
int apxl_named(const LlModule *m, const char *name, const int **nodes) {
  for (int k = 0; k < m->nnamed; k++) if (!strcmp(m->named[k].name, name)) { *nodes = m->named[k].nodes; return m->named[k].n; }
  return 0;
}
static const Meta *meta(const LlModule *m, int id, int kind) { return id >= 0 && id < m->nmeta && m->meta[id].kind == kind ? &m->meta[id] : NULL; }
int apxl_node(const LlModule *m, int id, const int **parts) { const Meta *x = meta(m, id, 2); if (x) *parts = x->parts; return x ? x->n : -1; }
const char *apxl_string(const LlModule *m, int id) { const Meta *x = meta(m, id, 1); return x ? x->text : NULL; }
bool apxl_integer(const LlModule *m, int id, int64_t *out) {
  const Meta *x = meta(m, id, 3);
  const Value *v = x && x->value >= 0 && x->value < m->nvalues ? &m->values[x->value] : NULL;
  if (!v || v->sort != V_CONSTANT || m->types[v->type].kind != T_INT) return false;
  if (v->record->code == 2) { *out = 0; return true; }
  if (v->record->code != 4 || !v->record->n) return false;
  *out = signed_vbr(v->record->v[0]);
  return true;
}
const char *apxl_function_of(const LlModule *m, int id) {
  const Meta *x = meta(m, id, 3);
  const Value *v = x && x->value >= 0 && x->value < m->nvalues ? &m->values[x->value] : NULL;
  return v && v->sort == V_FUNCTION ? m->functions[v->about].name : NULL;
}
int apxl_global_of(const LlModule *m, int id) {
  const Meta *x = meta(m, id, 3);
  const Value *v = x && x->value >= 0 && x->value < m->nvalues ? &m->values[x->value] : NULL;
  return v && v->sort == V_GLOBAL ? v->about : -1;
}
bool apxl_initial(const LlModule *m, int global, uint64_t *out) {
  const Global *g = &m->globals[global];
  const Value *v = g->initial > 0 && g->initial <= m->nvalues ? &m->values[g->initial - 1] : NULL;
  if (!v || !g->constant || v->sort != V_CONSTANT || m->types[v->type].kind != T_INT || m->types[v->type].bits != 64) return false;
  if (v->record->code != 2 && (v->record->code != 4 || !v->record->n)) return false;
  *out = v->record->code == 2 ? 0 : (uint64_t)signed_vbr(v->record->v[0]);
  return true;
}
const void *apxl_memory(const LlModule *m, int global) { return m->types[m->globals[global].type].size ? m->globals[global].data : NULL; }  // measured before it got memory
void apxl_column(LlModule *m, int global, int column) { m->globals[global].column = column + 1; }
int apxl_space(const LlModule *m, int k, int n) {
  const Type *f = &m->types[m->functions[k].type], *t = n < f->nparts ? &m->types[f->parts[n]] : NULL;
  return t && t->kind == T_POINTER ? (int)t->bits : -1;
}
int apxl_result_part(const LlModule *module, int k, int part) {
  LlModule *m = (LlModule *)module;
  m->room.work = MOST_WORK;
  if (setjmp(m->room.out)) return -1;
  const Type *t = measured(m, (uint64_t)m->types[m->functions[k].type].of);
  if (t->kind != T_STRUCT) return part ? -1 : t->nflat;
  return part < t->nparts ? measured(m, (uint64_t)t->parts[part])->nflat : -1;
}
int apxl_parameters(const LlModule *m, int k) { return m->types[m->functions[k].type].nparts; }
int apxl_parameter(const LlModule *module, int k, int n, const LlScalar **out) {
  LlModule *m = (LlModule *)module;
  m->room.work = MOST_WORK;
  if (setjmp(m->room.out)) return -1;
  const Type *f = &m->types[m->functions[k].type], *t = measured(m, (uint64_t)(n < 0 ? f->of : n < f->nparts ? f->parts[n] : -1));
  *out = t->flat;
  return t->nflat;
}

// ---- Translating ----
// A small integer is kept in 32 bits with zeros above it. A half is a float, as in the rest of the programs.
typedef struct { int at; bool second; } Fix;
typedef struct {
  LlModule *m;
  GxProgram *p;
  LlOutside outside;
  void *context;
  int *labels, nlabels, cap_labels;   // label -> block of the program
  int fresh, depth;                   // fresh: the column of the last operation, while nobody has it yet, or -1
  GxProgram *owner;                   // of the constant memory: `p`, but while the module's variables are set up
  bool starting;
  struct { const uint8_t *where; int global; } *marks;  // of the constant that is written: the places of addresses that only a column has, in order
  int nmarks, cap_marks;              // what is written there is how far behind the variable it is
} T;
typedef struct {                      // one function that is being translated, or one place where it is called
  T *t;
  Value *values;
  int nvalues, cap_values, before;    // before: how many are of the module
  const Type *type;
  int *labels, nblocks;               // of its blocks
  int *result, done;                  // the columns of the result, and the label behind the call
} F;
#undef ROOM
#define ROOM (&t->m->room)
static void work(T *t) {  // before each operation
  spend(ROOM, 100);
  if (t->p->wrong) fail(ROOM, "%s", t->p->wrong);
  if (t->p->ninsts > 400000) fail(ROOM, "a function that is too long");
}
static int emit(T *t, int op, int a, int b, int c, int i) {  // gives the new column, or that of a constant
  GxProgram *p = t->p;
  uint32_t v[3] = {0}, done;
  int operands = op < GX_FADD ? 1 : op < GX_INOT ? 2 : op < GX_IADD ? 1 : op < GX_LADD ? 2 : op == GX_FMA || op == GX_SELECT ? 3 : op >= GX_F2S && op <= GX_U2F ? 1 : 0;
  work(t);
  if (operands && apxg_known(p, a, v) && (operands < 2 || apxg_known(p, b, v + 1)) && (operands < 3 || apxg_known(p, c, v + 2)) && apxg_fold(op, v[0], v[1], v[2], i, &done)) {
    t->fresh = -1;
    return apxg_constant(p, done);
  }
  bool wide = (op >= GX_LADD && op < GX_LEQ) || op == GX_LMOV || op == GX_LSELECT || op == GX_ZEXT64 || op == GX_SEXT64 || op == GX_F2L || op == GX_F2UL || op == GX_ADDR || op == GX_LD64 || op == GX_PRIVATE;
  int d = apxg_slots(p, wide ? 2 : 1);
  apxg_emit(p, (GxInst){.op = (uint16_t)op, .d = d, .a = a, .b = b, .c = c, .i = i});
  return t->fresh = d;
}
static void act(T *t, int op, int a, int b, int i) { work(t); t->fresh = -1; apxg_emit(t->p, (GxInst){.op = (uint16_t)op, .a = a, .b = b, .i = i}); }
static int number(T *t, uint32_t v) { return apxg_constant(t->p, v); }
static int number64(T *t, uint64_t v) { return apxg_constant64(t->p, v); }
static int label(T *t) { LlModule *m = t->m; *APPEND(&m->room, t->labels, t->nlabels, t->cap_labels) = -1; return t->nlabels - 1; }
static void here(T *t, int l) {
  if (t->p->nblocks > GX_MAX_BLOCKS - 100) fail(ROOM, "a function of too many blocks");
  t->labels[l] = apxg_block(t->p);
}
static bool wide(LlScalar s) { return s.bits > 32; }
static int blank(T *t, LlScalar s) { return apxg_slots(t->p, wide(s) ? 2 : 1); }
static void copy(T *t, LlScalar s, int to, int from) {  // of a result that was only computed for this, no copy: it goes there itself
  work(t);
  GxInst *last = t->p->ninsts ? &t->p->insts[t->p->ninsts - 1] : NULL;
  if (from == t->fresh && last && last->d == from) { last->d = to, t->fresh = -1; return; }
  t->fresh = -1;
  apxg_emit(t->p, (GxInst){.op = wide(s) ? GX_LMOV : GX_MOV, .d = to, .a = from});
}
static void keep(T *t, LlScalar s, int *place, int from) {  // the number of a value. What comes behind it has a constant at once, so that conditions on it are known
  uint32_t bits;
  copy(t, s, *place, from);  // a phi before it may have the place already
  if (!wide(s) && apxg_known(t->p, from, &bits)) *place = from;
}
static int masked(T *t, int r, unsigned bits) { return bits < 32 ? emit(t, GX_IAND, r, number(t, (1u << bits) - 1), 0, 0) : r; }
static int extended(T *t, int r, unsigned bits) {  // the signed value in 32 bits
  if (bits >= 32) return r;
  if (bits == 8 || bits == 16) return emit(t, bits == 8 ? GX_SEXT8 : GX_SEXT16, r, 0, 0, 0);
  int by = number(t, 32 - bits);
  return emit(t, GX_ASHR, emit(t, GX_SHL, r, by, 0, 0), by, 0, 0);
}
static int load_one(T *t, LlScalar s, int address, uint32_t offset) {
  if (s.kind == LL_HALF) return emit(t, GX_LDH, address, 0, 0, (int)offset);
  if (s.kind == LL_FLOAT) return emit(t, GX_LD32, address, 0, 0, (int)offset);
  int r = emit(t, s.bits <= 8 ? GX_LD8U : s.bits <= 16 ? GX_LD16U : s.bits <= 32 ? GX_LD32 : GX_LD64, address, 0, 0, (int)offset);
  return s.bits == 8 || s.bits == 16 || s.bits >= 32 ? r : masked(t, r, s.bits);
}
static void store_one(T *t, LlScalar s, int address, uint32_t offset, int r) {
  act(t, s.kind == LL_HALF ? GX_STH : s.bits <= 8 ? GX_ST8 : s.bits <= 16 ? GX_ST16 : s.bits <= 32 ? GX_ST32 : GX_ST64, address, r, (int)offset);
}
static uint32_t own_memory(T *t, uint64_t size, uint64_t align) {
  GxProgram *p = t->p;
  if (align < 16) align = 16;
  if (align > 4096) fail(ROOM, "memory with an alignment of %llu", (unsigned long long)align);
  uint64_t at = (p->private_bytes + align - 1) / align * align;
  if (at + size > 1 << 20) fail(ROOM, "more than 1 MB of variables");
  p->private_bytes = (uint32_t)(at + size);
  return (uint32_t)at;
}

// The bytes of a constant, as it lies in memory. What only a column holds, such as memory of a group of threads, is marked beside them.
static uint64_t address_of(T *t, int global);
static bool in_column(T *t, int global);
static void mark_at(T *t, const uint8_t *where, int global) {
  T *in = t;
  APPEND(ROOM, in->marks, in->nmarks, in->cap_marks)->where = where;
  in->marks[in->nmarks - 1].global = global;
}
static const Value *value_at(F *f, uint64_t id) { T *t = f->t; if (id >= (uint64_t)f->nvalues || f->values[id].sort == V_NONE) fail(ROOM, "a value that is not there"); return &f->values[id]; }
static void constant_bytes(F *f, uint64_t id, uint8_t *out, uint64_t space, int depth) {  // space: how many bytes there are for it
  T *t = f->t;
  LlModule *m = t->m;
  const Value *v = value_at(f, id);
  spend(ROOM, 20);
  if (depth > 64) fail(ROOM, "a constant within itself");
  if (v->sort == V_GLOBAL) {
    if (space < 8) fail(ROOM, "a constant that does not fit");
    uint64_t a = 0;
    if (in_column(t, v->about)) mark_at(t, out, v->about); else a = address_of(t, v->about);
    memcpy(out, &a, 8);
    return;
  }
  if (v->sort != V_CONSTANT) fail(ROOM, "the address of a function");
  const Record *r = v->record;
  const Type *ty = measured(m, (uint64_t)v->type);
  const bool list = ty->kind == T_VECTOR || ty->kind == T_ARRAY;
  if (ty->size > space) fail(ROOM, "a constant that does not fit");
  switch (r->code) {
    case 2: case 3: case 26: return;  // null, undefined, poison: 0
    case 4: {
      uint64_t n = (uint64_t)signed_vbr(arg(m, r, 0));
      if (ty->kind != T_INT) break;
      if (ty->bits < 64) n &= (1ull << ty->bits) - 1;
      memcpy(out, &n, ty->size);
      return;
    }
    case 6: { uint64_t n = arg(m, r, 0); if (ty->kind != T_HALF && ty->kind != T_FLOAT) break; memcpy(out, &n, ty->size); return; }
    case 7:
      if (!list && ty->kind != T_STRUCT) break;
      if (r->n != (list ? ty->count : (uint64_t)ty->nparts)) break;
      for (uint32_t k = 0; k < r->n; k++) {
        const Value *e = value_at(f, r->v[k]);
        const Type *want = measured(m, (uint64_t)(list ? ty->of : ty->parts[k]));
        if (measured(m, (uint64_t)e->type)->size != want->size) fail(ROOM, "a constant whose parts do not fit");
        constant_bytes(f, r->v[k], out + (list ? want->size * k : part_offset(m, ty, k)), want->size, depth + 1);
      }
      return;
    case 8: case 9: case 22: {
      if (!list || r->n > ty->count) break;
      const Type *of = measured(m, (uint64_t)ty->of);
      uint64_t each = of->size;
      if (of->kind != T_INT && of->kind != T_HALF && of->kind != T_FLOAT) break;
      spend(ROOM, r->n);
      for (uint32_t k = 0; k < r->n; k++) memcpy(out + each * k, &r->v[k], each);
      return;
    }
    case 11: {  // a cast between addresses, or between an address and its number
      uint64_t op = arg(m, r, 0), id2 = arg(m, r, 2);
      const Type *from = measured(m, (uint64_t)value_at(f, id2)->type);
      if ((op == 9 || op == 10 || op == 11 || op == 12) && from->size == 8 && ty->size == 8 && from->nflat == 1 && ty->nflat == 1) { constant_bytes(f, id2, out, 8, depth + 1); return; }
      fail(ROOM, "a constant that is computed (cast %d)", (int)op);
    }
    case 12: case 20: case 24: {
      uint32_t k = 0;
      if (r->code != 24 && !(r->n & 1)) fail(ROOM, "a constant address without a type");
      if (ty->kind != T_POINTER) fail(ROOM, "a constant address that is no address");
      const Type *at = measured(m, arg(m, r, k++));
      if (r->code == 24) k++;
      uint64_t base = 0;
      uint64_t from = arg(m, r, k + 1);
      if (measured(m, (uint64_t)value_at(f, from)->type)->kind != T_POINTER) fail(ROOM, "a constant address that is no address");
      const int marks = t->nmarks;
      constant_bytes(f, from, (uint8_t *)&base, 8, depth + 1);
      if (t->nmarks > marks) t->marks[marks].where = out;
      const int own = t->nmarks;
      k += 2;
      for (bool first = true; k + 1 < r->n; k += 2, first = false) {
        const Type *it = measured(m, (uint64_t)value_at(f, r->v[k + 1])->type);
        if (it->kind != T_INT) fail(ROOM, "a constant address with an odd index");
        uint64_t raw = 0;
        constant_bytes(f, r->v[k + 1], (uint8_t *)&raw, 8, depth + 1);
        if (t->nmarks != own) fail(ROOM, "a constant address with an odd index");
        int64_t n = it->bits < 64 ? (int64_t)(raw << (64 - it->bits)) >> (64 - it->bits) : (int64_t)raw;
        if (first) { base += (uint64_t)n * at->size; continue; }
        if (at->kind == T_STRUCT) { base += part_offset(m, at, raw); at = measured(m, (uint64_t)at->parts[raw]); }
        else if (at->kind == T_ARRAY || at->kind == T_VECTOR) { at = measured(m, (uint64_t)at->of); base += (uint64_t)n * at->size; }
        else fail(ROOM, "a constant address into a number");
      }
      memcpy(out, &base, 8);
      return;
    }
    default: break;
  }
  fail(ROOM, "a constant of the kind %u", r->code);
}
static bool in_column(T *t, int k) {
  LlModule *m = t->m;
  Global *g = &m->globals[k];
  if (g->space == 3 && !g->column) {
    const Type *ty = measured(m, (uint64_t)g->type);
    uint32_t at = (t->p->threadgroup_bytes + 15) & ~15u;
    if (ty->size > (1 << 20) - at) fail(ROOM, "more than 1 MB of memory for a group of threads");
    t->p->threadgroup_bytes = at + (uint32_t)ty->size;
    g->column = apxg_slots(t->p, 2) + 1;
    apxg_bind(t->p, GX_IN_THREADGROUP, 256 + at, 0, GX_UINT, g->column - 1);
  }
  return g->column;
}
static uint64_t address_of(T *t, int k) {  // of one that is not in a column
  LlModule *m = t->m;
  Global *g = &m->globals[k];
  if (g->data) return (uint64_t)(uintptr_t)g->data;
  if (!g->initial || (!g->constant && g->space != 2)) fail(ROOM, "the variable %.60s outside of functions", g->name);
  // The data belong to the program: another program of the same module has its own.
  const Type *ty = measured(m, (uint64_t)g->type);
  F outer = {.t = t, .values = m->values, .nvalues = m->nvalues};
  uint8_t *bytes = take(ROOM, ty->size + 8);
  if (t->depth > 60) fail(ROOM, "variables that point at one another");
  int before = t->nmarks;
  t->depth++;
  constant_bytes(&outer, (uint64_t)g->initial - 1, bytes, ty->size, 0);
  if (t->nmarks != before) fail(ROOM, "the variable %.60s, which holds an address of another", g->name);
  t->depth--;
  g->data = (void *)apxg_data(t->owner, bytes, ty->size);
  return (uint64_t)(uintptr_t)g->data;
}

static int plus(T *t, int base, int64_t by);
static int *columns_of(T *t, const Type *ty, const uint8_t *bytes) {  // the numbers of a value that lies there, with its marks
  int *s = TAKE(ROOM, int, ty->nflat + 1), mark = 0;
  for (int k = 0; k < ty->nflat; k++) {
    LlScalar one = ty->flat[k];
    uint64_t n = 0;
    memcpy(&n, bytes + ty->offsets[k], one.bits <= 8 ? 1 : one.bits <= 16 ? 2 : one.bits <= 32 ? 4 : 8);
    if (one.kind == LL_HALF) { float x = apxg_half_to_float((uint16_t)n); uint32_t u; memcpy(&u, &x, 4); n = u; }
    if (one.kind == LL_INT && one.bits < 32) n &= (1u << one.bits) - 1;
    if (mark < t->nmarks && t->marks[mark].where == bytes + ty->offsets[k] && wide(one)) s[k] = plus(t, t->m->globals[t->marks[mark++].global].column - 1, (int64_t)n);
    else s[k] = wide(one) ? number64(t, n) : number(t, (uint32_t)n);
  }
  if (mark != t->nmarks) fail(ROOM, "an address that is taken apart");
  t->nmarks = 0;
  return s;
}
static int *slots_of(F *f, uint64_t id, const Type **type) {
  T *t = f->t;
  LlModule *m = t->m;
  Value *v = (Value *)value_at(f, id);
  const Type *ty = measured(m, (uint64_t)v->type);
  if (type) *type = ty;
  if (v->sort == V_LOCAL) return v->slots;
  if (ty->nflat < 0) fail(ROOM, "a value of more than 4096 numbers");
  uint8_t *bytes = take(ROOM, ty->size + 16);
  t->nmarks = 0;
  constant_bytes(f, id, bytes, ty->size < 8 ? 8 : ty->size, 0);
  return columns_of(t, ty, bytes);
}
static int single(F *f, uint64_t id, LlKind kind, const Type **type) {  // the column of an address, a condition or an index
  T *t = f->t;
  const Type *ty;
  int *s = slots_of(f, id, &ty);
  if (ty->nflat != 1 || ty->flat[0].kind != kind) fail(ROOM, "operands of different types");
  if (type) *type = ty;
  return *s;
}
static bool constant_integer(F *f, uint64_t id, int64_t *out) {
  T *t = f->t;
  const Value *v = value_at(f, id);
  const Type *ty = measured(t->m, (uint64_t)v->type);
  if (v->sort != V_CONSTANT || ty->kind != T_INT) return false;
  uint64_t n = 0;
  t->nmarks = 0;
  constant_bytes(f, id, (uint8_t *)&n, 8, 0);
  if (t->nmarks) fail(ROOM, "the address of a variable where a number is needed");
  *out = ty->bits < 64 ? (int64_t)(n << (64 - ty->bits)) >> (64 - ty->bits) : (int64_t)n;
  return true;
}

// ---- Numbers ----
static int binary(T *t, int op, LlScalar s, int a, int b) {
  static const uint16_t narrow_ops[] = {GX_IADD, GX_ISUB, GX_IMUL, GX_UDIV, GX_SDIV, GX_UREM, GX_SREM, GX_SHL, GX_LSHR, GX_ASHR, GX_IAND, GX_IOR, GX_IXOR};
  static const uint16_t wide_ops[] = {GX_LADD, GX_LSUB, GX_LMUL, GX_LUDIV, GX_LSDIV, GX_LUREM, GX_LSREM, GX_LSHL, GX_LLSHR, GX_LASHR, GX_LAND, GX_LOR, GX_LXOR};
  if (op < 0 || op > 12) fail(ROOM, "an unknown operation");
  if (s.kind == LL_HALF || s.kind == LL_FLOAT) {
    int o = op == 0 ? GX_FADD : op == 1 ? GX_FSUB : op == 2 ? GX_FMUL : op == 4 ? GX_FDIV : op == 6 ? GX_FMOD : -1;
    if (o < 0) fail(ROOM, "an unknown operation");
    return emit(t, o, a, b, 0, 0);
  }
  if (wide(s)) return emit(t, wide_ops[op], a, b, 0, 0);
  if (op == 4 || op == 6 || op == 9) {
    a = extended(t, a, s.bits);
    if (op != 9) b = extended(t, b, s.bits);
  }
  int r = emit(t, narrow_ops[op], a, b, 0, 0);
  return op == 3 || op == 5 || op == 8 || op >= 10 ? r : masked(t, r, s.bits);  // the others stay within their width
}
static int not_(T *t, int a) { return emit(t, GX_NOT, a, 0, 0, 0); }
static int compare(T *t, int how, LlScalar s, int a, int b) {
  if (how < 16) {
    if (how == 0 || how == 15) return number(t, how == 15);
    if (how == 7) return not_(t, emit(t, GX_FUNO, a, b, 0, 0));
    if (how == 8) return emit(t, GX_FUNO, a, b, 0, 0);
    switch (how) {  // 1 to 6 are false for what is not a number, 9 to 14 true: those are the opposites of the others
      case 1: return emit(t, GX_FEQ, a, b, 0, 0);
      case 2: return emit(t, GX_FLT, b, a, 0, 0);
      case 3: return emit(t, GX_FLE, b, a, 0, 0);
      case 4: return emit(t, GX_FLT, a, b, 0, 0);
      case 5: return emit(t, GX_FLE, a, b, 0, 0);
      case 6: return emit(t, GX_IOR, emit(t, GX_FLT, a, b, 0, 0), emit(t, GX_FLT, b, a, 0, 0), 0, 0);
      case 9: return not_(t, compare(t, 6, s, a, b));
      case 10: return not_(t, emit(t, GX_FLE, a, b, 0, 0));
      case 11: return not_(t, emit(t, GX_FLT, a, b, 0, 0));
      case 12: return not_(t, emit(t, GX_FLE, b, a, 0, 0));
      case 13: return not_(t, emit(t, GX_FLT, b, a, 0, 0));
      default: return emit(t, GX_FNE, a, b, 0, 0);
    }
  }
  if (how < 32 || how > 41) fail(ROOM, "an unknown comparison");
  bool w = wide(s), swap = how == 34 || how == 35 || how == 38 || how == 39;
  if (how >= 38 && !w) a = extended(t, a, s.bits), b = extended(t, b, s.bits);
  if (swap) { int x = a; a = b, b = x; }
  int o;
  switch (how) {
    case 32: o = w ? GX_LEQ : GX_IEQ; break;
    case 33: o = w ? GX_LNE : GX_INE; break;
    case 34: case 36: o = w ? GX_LULT : GX_ULT; break;
    case 35: case 37: o = w ? GX_LULE : GX_ULE; break;
    case 38: case 40: o = w ? GX_LSLT : GX_SLT; break;
    default: o = w ? GX_LSLE : GX_SLE;
  }
  return emit(t, o, a, b, 0, 0);
}
static int converted(T *t, int op, LlScalar from, LlScalar to, int a) {
  bool f = wide(from), w = wide(to), real = from.kind == LL_HALF || from.kind == LL_FLOAT, whole = from.kind == LL_INT, to_real = to.kind == LL_HALF || to.kind == LL_FLOAT, to_whole = to.kind == LL_INT;
  bool fits = op == 0 ? whole && to_whole && to.bits < from.bits : op == 1 || op == 2 ? whole && to_whole && to.bits > from.bits : op == 3 || op == 4 ? real && to_whole
            : op == 5 || op == 6 ? whole && to_real : op == 7 || op == 8 ? real && to_real : op == 9 ? !real && !whole && to_whole : op == 10 ? whole && !to_real && !to_whole : op == 12 && f && w;
  if (!fits) fail(ROOM, "an unknown conversion");
  switch (op) {
    case 0: return masked(t, f && !w ? emit(t, GX_TRUNC64, a, 0, 0, 0) : a, to.bits);
    case 1: return w && !f ? emit(t, GX_ZEXT64, a, 0, 0, 0) : a;
    case 2: a = extended(t, a, from.bits); return w ? emit(t, GX_SEXT64, a, 0, 0, 0) : masked(t, a, to.bits);
    case 3: return w ? emit(t, GX_F2UL, a, 0, 0, 0) : emit(t, GX_F2U, a, 0, 0, to.bits);
    case 4: return w ? emit(t, GX_F2L, a, 0, 0, 0) : to.bits < 2 ? emit(t, GX_FNE, a, number(t, 0), 0, 0) : masked(t, emit(t, GX_F2S, a, 0, 0, to.bits), to.bits);
    case 5: return emit(t, f ? GX_UL2F : GX_U2F, a, 0, 0, 0);
    case 6: return f ? emit(t, GX_L2F, a, 0, 0, 0) : emit(t, GX_S2F, extended(t, a, from.bits), 0, 0, 0);
    case 7: return emit(t, GX_H2F, emit(t, GX_F2H, a, 0, 0, 0), 0, 0, 0);
    case 8: case 12: return a;
    case 9: return w ? a : masked(t, emit(t, GX_TRUNC64, a, 0, 0, 0), to.bits);
    case 10: return f ? a : emit(t, GX_ZEXT64, a, 0, 0, 0);
  }
  fail(ROOM, "an unknown conversion");
}
static int *reinterpreted(T *t, const Type *from, const Type *to, int *a) {  // the same bits as another type
  int *out = TAKE(ROOM, int, to->nflat + 1);
  bool alike = from->nflat == to->nflat;
  for (int k = 0; alike && k < to->nflat; k++) alike = from->flat[k].bits == to->flat[k].bits;
  if (alike) {
    for (int k = 0; k < to->nflat; k++) {
      LlScalar x = from->flat[k], y = to->flat[k];
      out[k] = x.kind == y.kind || (x.kind != LL_HALF && y.kind != LL_HALF) ? a[k] : emit(t, x.kind == LL_HALF ? GX_F2H : GX_H2F, a[k], 0, 0, 0);
    }
    return out;
  }
  for (int k = 0; k < from->nflat; k++) if (from->flat[k].bits & 7) fail(ROOM, "the bits of a vector of %d-bit integers", from->flat[k].bits);
  for (int k = 0; k < to->nflat; k++) if (to->flat[k].bits & 7) fail(ROOM, "the bits of a vector of %d-bit integers", to->flat[k].bits);
  uint32_t at = own_memory(t, from->size > to->size ? from->size : to->size, 16);
  int address = emit(t, GX_PRIVATE, 0, 0, 0, (int)at);
  for (int k = 0; k < from->nflat; k++) store_one(t, from->flat[k], address, from->offsets[k], a[k]);
  for (int k = 0; k < to->nflat; k++) out[k] = load_one(t, to->flat[k], address, to->offsets[k]);
  return out;
}

// ---- LLVM's own functions ----
static const struct { const char *name; uint8_t args; int16_t op; } maths[] = {
    {"fabs", 1, GX_FABS}, {"sqrt", 1, GX_FSQRT}, {"sin", 1, GX_SIN}, {"cos", 1, GX_COS}, {"tan", 1, GX_TAN}, {"exp", 1, GX_EXP}, {"exp2", 1, GX_EXP2}, {"exp10", 1, GX_EXP10},
    {"log", 1, GX_LOG}, {"log2", 1, GX_LOG2}, {"log10", 1, GX_LOG10}, {"floor", 1, GX_FFLOOR}, {"ceil", 1, GX_FCEIL}, {"trunc", 1, GX_FTRUNC}, {"rint", 1, GX_FRINT},
    {"nearbyint", 1, GX_FRINT}, {"roundeven", 1, GX_FRINT}, {"round", 1, GX_FROUND}, {"pow", 2, GX_POW}, {"minnum", 2, GX_FMIN}, {"maxnum", 2, GX_FMAX}, {"copysign", 2, GX_COPYSIGN},
    {"fma", 3, GX_FMA}, {"fmuladd", 3, GX_FMA}, {"canonicalize", 1, GX_MOV}, {"arithmetic.fence", 1, GX_MOV}};
static int intrinsic_one(T *t, const char *n, LlScalar s, const int *a, int nargs) {  // one number of a function that does the same to all; -1: another function
  const bool w = wide(s);
#define IS(x) (!strcmp(n, x))
  for (size_t k = 0; k < sizeof maths / sizeof *maths; k++) if (IS(maths[k].name) && nargs == maths[k].args) return emit(t, maths[k].op, a[0], nargs > 1 ? a[1] : 0, nargs > 2 ? a[2] : 0, 0);
  if (nargs == 2 && (IS("minimum") || IS("maximum"))) {  // unlike minnum, one that is not a number stays so
    int r = emit(t, IS("minimum") ? GX_FMIN : GX_FMAX, a[0], a[1], 0, 0);
    return emit(t, GX_SELECT, emit(t, GX_FUNO, a[0], a[1], 0, 0), emit(t, GX_FADD, a[0], a[1], 0, 0), r, 0);
  }
  if (nargs == 2 && IS("ldexp")) return emit(t, GX_LDEXP, a[0], emit(t, GX_S2F, a[1], 0, 0, 0), 0, 0);
  if (nargs == 2 && IS("powi")) return emit(t, GX_POW, a[0], emit(t, GX_S2F, a[1], 0, 0, 0), 0, 0);
  if (s.kind != LL_INT) return -1;
  if (IS("abs")) {
    if (w) { int zero = number64(t, 0); return emit(t, GX_LSELECT, emit(t, GX_LSLT, a[0], zero, 0, 0), emit(t, GX_LSUB, zero, a[0], 0, 0), a[0], 0); }
    return masked(t, emit(t, GX_IABS, extended(t, a[0], s.bits), 0, 0, 0), s.bits);
  }
  if (nargs == 2 && (IS("smin") || IS("smax") || IS("umin") || IS("umax"))) {
    bool sign = n[0] == 's', least = n[2] == 'i';
    if (w) return emit(t, GX_LSELECT, emit(t, sign ? GX_LSLT : GX_LULT, a[least ? 0 : 1], a[least ? 1 : 0], 0, 0), a[0], a[1], 0);
    int x = sign ? extended(t, a[0], s.bits) : a[0], y = sign ? extended(t, a[1], s.bits) : a[1];
    return masked(t, emit(t, sign ? least ? GX_SMIN : GX_SMAX : least ? GX_UMIN : GX_UMAX, x, y, 0, 0), s.bits);
  }
  if (nargs == 2 && (IS("uadd.sat") || IS("usub.sat") || IS("sadd.sat") || IS("ssub.sat"))) {
    bool add = n[1] == 'a', sign = n[0] == 's';
    if (w) return -1;
    if (s.bits == 32) {
      int r = emit(t, add ? GX_IADD : GX_ISUB, a[0], a[1], 0, 0);
      if (!sign) return add ? emit(t, GX_SELECT, emit(t, GX_ULT, r, a[0], 0, 0), number(t, ~0u), r, 0) : emit(t, GX_SELECT, emit(t, GX_ULT, a[0], a[1], 0, 0), number(t, 0), r, 0);
      // It went over when the sign of the result is neither that of the one nor, turned round for a difference, that of the other.
      int over = add ? emit(t, GX_IAND, emit(t, GX_IXOR, r, a[0], 0, 0), emit(t, GX_IXOR, r, a[1], 0, 0), 0, 0)
                     : emit(t, GX_IAND, emit(t, GX_IXOR, a[0], a[1], 0, 0), emit(t, GX_IXOR, a[0], r, 0, 0), 0, 0);
      int end = emit(t, GX_IXOR, emit(t, GX_ASHR, a[0], number(t, 31), 0, 0), number(t, 0x7fffffff), 0, 0);
      return emit(t, GX_SELECT, emit(t, GX_SLT, over, number(t, 0), 0, 0), end, r, 0);
    }
    int x = sign ? extended(t, a[0], s.bits) : a[0], y = sign ? extended(t, a[1], s.bits) : a[1], r = emit(t, add ? GX_IADD : GX_ISUB, x, y, 0, 0);
    uint32_t most = sign ? (1u << (s.bits - 1)) - 1 : (1u << s.bits) - 1, least = sign ? ~most : 0;
    return masked(t, emit(t, GX_SMAX, emit(t, GX_SMIN, r, number(t, most), 0, 0), number(t, least), 0, 0), s.bits);
  }
  if (nargs == 3 && (IS("fshl") || IS("fshr"))) {  // the two side by side, moved
    if (w) return -1;
    bool left = n[3] == 'l';
    int bits = number(t, s.bits), by = emit(t, GX_UREM, a[2], bits, 0, 0), other = emit(t, GX_ISUB, bits, by, 0, 0);
    int r = left ? emit(t, GX_IOR, emit(t, GX_SHL, a[0], by, 0, 0), emit(t, GX_LSHR, a[1], other, 0, 0), 0, 0)
                 : emit(t, GX_IOR, emit(t, GX_LSHR, a[1], by, 0, 0), emit(t, GX_SHL, a[0], other, 0, 0), 0, 0);
    return emit(t, GX_SELECT, by, masked(t, r, s.bits), left ? a[0] : a[1], 0);
  }
  if (w) return -1;
  if (IS("ctpop")) return emit(t, GX_POPCOUNT, a[0], 0, 0, 0);
  if (IS("ctlz")) return emit(t, GX_ISUB, emit(t, GX_CLZ, a[0], 0, 0, 0), number(t, 32 - s.bits), 0, 0);
  if (IS("cttz")) return emit(t, GX_UMIN, emit(t, GX_CTZ, a[0], 0, 0, 0), number(t, s.bits), 0, 0);
  if (IS("bitreverse")) return s.bits == 32 ? emit(t, GX_REVERSE, a[0], 0, 0, 0) : emit(t, GX_LSHR, emit(t, GX_REVERSE, a[0], 0, 0, 0), number(t, 32 - s.bits), 0, 0);
  if (IS("bswap") && s.bits == 32) {
    int r = -1;
    for (int k = 0; k < 4; k++) {
      int byte = emit(t, GX_SHL, emit(t, GX_IAND, emit(t, GX_LSHR, a[0], number(t, (uint32_t)k * 8), 0, 0), number(t, 255), 0, 0), number(t, 24 - (uint32_t)k * 8), 0, 0);
      r = r < 0 ? byte : emit(t, GX_IOR, r, byte, 0, 0);
    }
    return r;
  }
  if (IS("bswap") && s.bits == 16) return masked(t, emit(t, GX_IOR, emit(t, GX_SHL, a[0], number(t, 8), 0, 0), emit(t, GX_LSHR, a[0], number(t, 8), 0, 0), 0, 0), 16);
  return -1;
}
typedef struct { uint64_t id; const Type *type; int *slots; } Arg;
static Arg given(F *f, uint64_t id) { Arg a = {.id = id}; a.slots = slots_of(f, id, &a.type); return a; }
static bool intrinsic(F *f, const char *full, uint64_t *ids, int nargs, const Type *result, int *out) {
  T *t = f->t;
  char n[80];
  snprintf(n, sizeof n, "%s", full + 5);
  static const char *const nothing[] = {"dbg.", "lifetime.", "assume", "experimental.noalias", "invariant.", "sideeffect", "donothing", "prefetch"};
  for (size_t k = 0; k < sizeof nothing / sizeof *nothing; k++) if (!strncmp(n, nothing[k], strlen(nothing[k]))) {
    for (int j = 0; j < result->nflat; j++) out[j] = wide(result->flat[j]) ? number64(t, 0) : number(t, 0);
    return true;
  }
  if (!strncmp(n, "memcpy.", 7) || !strncmp(n, "memmove.", 8) || !strncmp(n, "memset.", 7)) {
    int64_t bytes, byte;
    if (nargs < 3 || !constant_integer(f, ids[2], &bytes)) fail(ROOM, "%s of a length that is only known when it runs", full);
    if (bytes < 0 || bytes > 1 << 20) fail(ROOM, "%s of %lld bytes", full, (long long)bytes);
    int to = single(f, ids[0], LL_POINTER, NULL);
    if (n[3] != 's') { if (bytes) act(t, GX_COPY, to, single(f, ids[1], LL_POINTER, NULL), (int)bytes); return true; }
    if (!constant_integer(f, ids[1], &byte)) {
      int one = single(f, ids[1], LL_INT, NULL);
      if (bytes > 4096) fail(ROOM, "%s of %lld bytes", full, (long long)bytes);
      for (int64_t k = 0; k < bytes; k++) act(t, GX_ST8, to, one, (int)k);
      return true;
    }
    if (bytes > 65536) fail(ROOM, "%s of %lld bytes", full, (long long)bytes);
    int four = number(t, (uint32_t)(byte & 255) * 0x01010101u);
    int64_t k = 0;
    if (bytes >= 32) { int eight = number64(t, (uint64_t)(byte & 255) * 0x0101010101010101ull); for (; k + 8 <= bytes; k += 8) act(t, GX_ST64, to, eight, (int)k); }
    for (; k + 4 <= bytes; k += 4) act(t, GX_ST32, to, four, (int)k);
    for (; k < bytes; k++) act(t, GX_ST8, to, four, (int)k);
    return true;
  }
  // Without the types at the end of the name.
  for (char *dot; (dot = strrchr(n, '.'));) {
    const char *s = dot + 1;
    if (*s == 'v' && s[1] >= '0' && s[1] <= '9') for (s++; *s >= '0' && *s <= '9';) s++;
    if (!((*s == 'f' || *s == 'i' || *s == 'p') && s[1] >= '0' && s[1] <= '9')) break;
    *dot = 0;
  }
  if (nargs < 1 || nargs > 4) return false;
  Arg a[4];
  for (int k = 0; k < nargs; k++) a[k] = given(f, ids[k]);
  if (IS("expect") || IS("expect.with.probability") || IS("ssa.copy") || IS("launder.invariant.group") || IS("strip.invariant.group")) { if (!alike(a[0].type, result)) return false; memcpy(out, a[0].slots, sizeof *out * (size_t)result->nflat); return true; }
  if (IS("is.constant")) { *out = number(t, 0); return result->nflat == 1 && !wide(*result->flat); }
  if (IS("fptosi.sat") || IS("fptoui.sat")) {
    if (a[0].type->nflat != result->nflat) return false;
    for (int k = 0; k < result->nflat; k++) out[k] = converted(t, n[4] == 's' ? 4 : 3, a[0].type->flat[k], result->flat[k], a[0].slots[k]);
    return true;
  }
  if (!strncmp(n, "vector.reduce.", 14)) {
    const char *o = n + 14;
    static const struct { const char *name; int op; const char *each; } folds[] = {{"add", 0, 0}, {"mul", 2, 0}, {"and", 10, 0}, {"or", 11, 0}, {"xor", 12, 0}, {"fadd", 0, 0}, {"fmul", 2, 0},
        {"smin", 0, "smin"}, {"smax", 0, "smax"}, {"umin", 0, "umin"}, {"umax", 0, "umax"}, {"fmin", 0, "minnum"}, {"fmax", 0, "maxnum"}};
    for (size_t k = 0; k < sizeof folds / sizeof *folds; k++) if (!strcmp(o, folds[k].name)) {
      const Arg *v = &a[nargs - 1];
      if (nargs > 2 || result->nflat != 1 || v->type->nflat < 1 || (nargs == 2 && a[0].type->nflat != 1)) return false;
      const LlScalar s = *v->type->flat;
      if (s.kind != result->flat->kind || s.bits != result->flat->bits || (nargs == 2 && wide(*a[0].type->flat) != wide(s))) return false;
      int r = nargs == 2 ? a[0].slots[0] : v->slots[0];
      for (int j = nargs == 2 ? 0 : 1; r >= 0 && j < v->type->nflat; j++) r = folds[k].each ? intrinsic_one(t, folds[k].each, v->type->flat[0], (int[]){r, v->slots[j]}, 2) : binary(t, folds[k].op, v->type->flat[0], r, v->slots[j]);
      return *out = r, r >= 0;
    }
    return false;
  }
  if (strstr(n, ".with.overflow") && nargs == 2 && a[0].type->nflat == 1 && alike(a[0].type, a[1].type) && a[0].type->flat->kind == LL_INT && result->nflat == 2 && !wide(result->flat[0]) && !wide(result->flat[1]) && !wide(a[0].type->flat[0]) && a[0].type->flat[0].bits == 32) {
    LlScalar s = a[0].type->flat[0];
    int x = a[0].slots[0], y = a[1].slots[0], op = n[1] == 'a' ? 0 : n[1] == 's' ? 1 : 2;
    out[0] = binary(t, op, s, x, y);
    bool sign = n[0] == 's';
    int lx = emit(t, sign ? GX_SEXT64 : GX_ZEXT64, x, 0, 0, 0), ly = emit(t, sign ? GX_SEXT64 : GX_ZEXT64, y, 0, 0, 0);
    out[1] = emit(t, GX_LNE, emit(t, op == 0 ? GX_LADD : op == 1 ? GX_LSUB : GX_LMUL, lx, ly, 0, 0), emit(t, sign ? GX_SEXT64 : GX_ZEXT64, out[0], 0, 0, 0), 0, 0);
    return true;
  }
  if (IS("abs") || IS("ctlz") || IS("cttz")) nargs = 1;  // the second says what it does not have to do
  for (int j = 0; j < nargs; j++) if ((a[j].type->nflat != result->nflat && a[j].type->nflat != 1) || !result->nflat || wide(*a[j].type->flat) != wide(*result->flat)) return false;
  for (int k = 0; k < result->nflat; k++) {
    int one[4];
    for (int j = 0; j < nargs; j++) { one[j] = a[j].slots[a[j].type->nflat == result->nflat ? k : 0]; }
    if ((out[k] = intrinsic_one(t, n, result->flat[k], one, nargs)) < 0) return false;
  }
  return result->nflat > 0;
}

// ---- Functions ----
static void function(T *t, int k, const int *args, int *result);
static int target(F *f, uint64_t b) { T *t = f->t; if (b >= (uint64_t)f->nblocks) fail(ROOM, "a jump to nowhere"); return f->labels[b]; }
typedef struct { const Record **records; int n, cap; int next[2]; int nsuccessors, *successors; bool reached, wanted, laid; int depth; int first_value; } Place;  // an LLVM block
typedef struct { F *f; Place *places; int *order, norder; } Walk;

static bool gives(LlModule *m, F *f, const Record *r, int next, int *type);
static uint64_t absolute(F *f, int next, uint64_t v) { return f->t->m->relative ? (uint64_t)(uint32_t)((uint32_t)next - (uint32_t)v) : v; }
// A value and, when it comes later, its type. Moves `at` behind it.
static uint64_t pair(F *f, const Record *r, uint32_t *at, int next, int *type) {
  T *t = f->t;
  uint64_t id = absolute(f, next, arg(t->m, r, (*at)++));
  if (id >= (uint64_t)next) {
    int ty = (int)arg(t->m, r, (*at)++);
    type_at(t->m, (uint64_t)ty);
    if (type) *type = ty;
  } else if (type) *type = value_at(f, id)->type;
  return id;
}
static int scalar_like(LlModule *m, int type, int like) {  // the type of numbers `type`, in a vector as long as `like`, if that is one
  const Type *l = type_at(m, (uint64_t)like);
  if (l->kind != T_VECTOR) return type;
  spend(&m->room, m->ntypes);
  for (int k = 0; k < m->ntypes; k++) if (m->types[k].kind == T_VECTOR && m->types[k].count == l->count && m->types[k].of == type) return k;
  uint64_t n = l->count;
  *APPEND(&m->room, m->types, m->ntypes, m->cap_types) = (Type){.kind = T_VECTOR, .count = n, .of = type};
  return m->ntypes - 1;
}
static int truth_type(LlModule *m) {
  spend(&m->room, m->ntypes);
  for (int k = 0; k < m->ntypes; k++) if (m->types[k].kind == T_INT && m->types[k].bits == 1) return k;
  *APPEND(&m->room, m->types, m->ntypes, m->cap_types) = (Type){.kind = T_INT, .bits = 1, .of = -1};
  return m->ntypes - 1;
}
static int part_type(LlModule *m, int type, uint64_t part) {
  const Type *t = type_at(m, (uint64_t)type);
  if ((t->kind == T_ARRAY || t->kind == T_VECTOR) && part < t->count) return t->of;
  if (t->kind == T_STRUCT && part < (uint64_t)t->nparts) return t->parts[part];
  fail(&m->room, "a part that a value does not have");
}
typedef struct { const Type *type; uint64_t callee; uint32_t at; } Call;
static Call call_of(F *f, const Record *r, int next) {
  LlModule *m = f->t->m;
  Call c = {0};
  uint64_t flags = arg(m, r, 1);
  c.at = 2;
  if (flags >> 17 & 1) c.at++;
  int type = -1, pointer = -1;
  if (flags >> 15 & 1) type = (int)arg(m, r, c.at++);
  c.callee = pair(f, r, &c.at, next, &pointer);
  if (type < 0) type = type_at(m, (uint64_t)pointer)->of;
  c.type = type_at(m, (uint64_t)type);
  if (c.type->kind != T_FUNCTION) fail(&m->room, "a call of something else than a function");
  return c;
}
// Whether an instruction has a result, and of which type. `values` before it need not be translated, only their types known.
static bool gives(LlModule *m, F *f, const Record *r, int next, int *type) {
  uint32_t at = 0;
  int x = -1;
  switch (r->code) {
    case 2: case 56: case 58: pair(f, r, &at, next, type); return true;
    case 3: pair(f, r, &at, next, &x); *type = (int)arg(m, r, at); type_at(m, (uint64_t)*type); return true;
    case 16: *type = (int)arg(m, r, 0); type_at(m, (uint64_t)*type); return true;
    case 9: case 28: pair(f, r, &at, next, &x); *type = scalar_like(m, truth_type(m), x); return true;
    case 29: pair(f, r, &at, next, type); return true;
    case 43: {
      at = 2;
      pair(f, r, &at, next, type);
      while (at < r->n) { pair(f, r, &at, next, &x); if (type_at(m, (uint64_t)x)->kind == T_VECTOR) fail(&m->room, "vectors of addresses"); }
      if (type_at(m, (uint64_t)*type)->kind == T_VECTOR) fail(&m->room, "vectors of addresses");
      if (type_at(m, (uint64_t)*type)->of >= 0) {  // a typed one: what it points to does not matter here
        *type = find_type(m, T_POINTER);
      }
      return true;
    }
    case 6: pair(f, r, &at, next, &x); *type = part_type(m, x, 0); return true;
    case 7: pair(f, r, &at, next, type); return true;
    case 8: {
      pair(f, r, &at, next, &x);
      at++;
      int mask = -1;
      pair(f, r, &at, next, &mask);
      *type = scalar_like(m, part_type(m, x, 0), mask);
      return true;
    }
    case 20: case 41: pair(f, r, &at, next, &x); *type = r->n - at == (r->code == 20 ? 3u : 5u) ? (int)r->v[at] : type_at(m, (uint64_t)x)->of; type_at(m, (uint64_t)*type); return true;
    case 19: *type = find_type(m, T_POINTER); return true;
    case 26: pair(f, r, &at, next, type); for (; at < r->n; at++) *type = part_type(m, *type, r->v[at]); return true;
    case 27: pair(f, r, &at, next, type); return true;
    case 34: { Call c = call_of(f, r, next); *type = c.type->of; return type_at(m, (uint64_t)*type)->kind != T_VOID; }
    case 38: case 59: pair(f, r, &at, next, &x); if (r->code == 59) pair(f, r, &at, next, type); else *type = value_at(f, absolute(f, next, arg(m, r, at)))->type; return true;
    case 46: {
      pair(f, r, &at, next, &x);
      pair(f, r, &at, next, &x);
      int truth = truth_type(m), *parts;
      spend(&m->room, m->ntypes);
      for (int k = 0; k < m->ntypes; k++) if (m->types[k].kind == T_STRUCT && m->types[k].nparts == 2 && m->types[k].parts[0] == x && m->types[k].parts[1] == truth) { *type = k; return true; }
      parts = TAKE(&m->room, int, 2);
      parts[0] = x, parts[1] = truth;
      *APPEND(&m->room, m->types, m->ntypes, m->cap_types) = (Type){.kind = T_STRUCT, .of = -1, .parts = parts, .nparts = 2};
      *type = m->ntypes - 1;
      return true;
    }
    case 10: case 11: case 12: case 15: case 36: case 44: case 45: case 33: case 35: case 60: case 55: return false;
  }
  fail(&m->room, "the instruction with the number %u", r->code);
}
static int *new_slots(F *f, const Type *ty) {
  T *t = f->t;
  if (ty->nflat < 0) fail(ROOM, "a value of more than 4096 numbers");
  int *s = TAKE(ROOM, int, ty->nflat + 1);
  for (int k = 0; k < ty->nflat; k++) s[k] = blank(t, ty->flat[k]);
  if (t->p->wrong) fail(ROOM, "%s", t->p->wrong);
  return s;
}
static int address_plus(F *f, int base, uint64_t id, uint64_t size) {
  T *t = f->t;
  const Value *v = value_at(f, id);
  const Type *ty = measured(t->m, (uint64_t)v->type);
  if (ty->kind != T_INT) fail(ROOM, "an index that is not an integer");
  int s = v->sort == V_LOCAL && v->narrow ? v->narrow - 1 : ty->bits <= 32 ? extended(t, single(f, id, LL_INT, NULL), ty->bits) : -1;
  if (s >= 0 && size <= INT32_MAX) return emit(t, GX_ADDR, base, s, 0, (int)size);
  if (s >= 0) s = emit(t, GX_SEXT64, s, 0, 0, 0); else s = single(f, id, LL_INT, NULL);
  return emit(t, GX_LADD, base, emit(t, GX_LMUL, s, number64(t, size), 0, 0), 0, 0);
}
static int plus(T *t, int base, int64_t by) {
  if (!by) return base;
  if (by > INT32_MIN && by < INT32_MAX) return emit(t, GX_ADDR, base, number(t, 0), (int)by, 0);
  return emit(t, GX_LADD, base, number64(t, (uint64_t)by), 0, 0);
}
static void call(F *f, const Record *r, int next, Value *into) {
  T *t = f->t;
  LlModule *m = t->m;
  Call c = call_of(f, r, next);
  const Value *callee = value_at(f, c.callee);
  if (callee->sort != V_FUNCTION) fail(ROOM, "a call of a function that is only known when it runs");
  const Function *fn = &m->functions[callee->about];
  int n = c.type->nparts, total = 0;
  bool own = !strncmp(fn->name, "llvm.", 5);
  if (own && !strncmp(fn->name, "llvm.dbg.", 9)) return;
  uint64_t *ids = TAKE(ROOM, uint64_t, n + 1);
  for (int k = 0; k < n; k++) ids[k] = type_at(m, (uint64_t)c.type->parts[k])->kind == T_METADATA ? 0 : absolute(f, next, arg(m, r, c.at + (uint32_t)k));
  if (c.type->vararg && (uint32_t)n + c.at < r->n) fail(ROOM, "a call with any number of arguments");
  const Type *result = measured(m, (uint64_t)c.type->of);
  int *out = into ? into->slots : NULL, *got = TAKE(ROOM, int, (result->nflat > 0 ? result->nflat : 0) + 1);
  if (own) {
    if (!strncmp(fn->name, "llvm.trap", 9) || !strncmp(fn->name, "llvm.experimental.noalias", 25)) return;
    if (!intrinsic(f, fn->name, ids, n, result, got)) fail(ROOM, "the function %s", fn->name);
  } else {
    for (int k = 0; k < n; k++) {
      const Type *part = measured(m, (uint64_t)c.type->parts[k]);
      if (part->nflat < 0 || (total += part->nflat) > 65536) fail(ROOM, "a call with too many numbers");
    }
    if (result->nflat < 0) fail(ROOM, "a value of more than 4096 numbers");
    int *args = TAKE(ROOM, int, total + 1), *parts = TAKE(ROOM, int, n + 1), at = 0;
    LlScalar *types = TAKE(ROOM, LlScalar, total + 1);
    for (int k = 0; k < n; k++) {
      Arg a = given(f, ids[k]);
      if (!alike(a.type, measured(m, (uint64_t)c.type->parts[k]))) fail(ROOM, "an argument of another type");
      parts[k] = a.type->nflat;
      for (int j = 0; j < a.type->nflat; j++, at++) args[at] = a.slots[j], types[at] = a.type->flat[j];
    }
    if (fn->body) {
      const Type *whole = &m->types[fn->type];
      if (whole->nparts != n || !alike(measured(m, (uint64_t)whole->of), result)) fail(ROOM, "a call with other arguments");
      for (int k = 0; k < n; k++) if (!alike(measured(m, (uint64_t)whole->parts[k]), measured(m, (uint64_t)c.type->parts[k]))) fail(ROOM, "a call with other arguments");
      function(t, callee->about, args, got);
    } else {
      LlCall o = {t->p, fn->name, total, result->nflat, args, types, got, result->flat, t->context, n, parts, false};
      for (int k = 0; k < result->nflat; k++) got[k] = -1;
      if (!t->outside || !t->outside(&o)) fail(ROOM, "the function %.100s", fn->name);
      t->fresh = -1;
      work(t);
      for (int k = 0; k < result->nflat; k++) if (got[k] < 0 || got[k] + wide(result->flat[k]) >= t->p->slots) fail(ROOM, "the function %.100s, which gave no result", fn->name);
      if (o.barrier) { int l = label(t); act(t, GX_BARRIER, 0, 0, l); here(t, l); }
    }
  }
  for (int k = 0; out && k < result->nflat; k++) copy(t, result->flat[k], out[k], got[k]);
}
static void instruction(F *f, const Record *r, int next) {
  T *t = f->t;
  LlModule *m = t->m;
  int type = -1;
  bool has = gives(m, f, r, next, &type);
  Value *into = has ? &f->values[next] : NULL;
  uint32_t at = 0;
  if (has && into->type != type) fail(ROOM, "a value of another type than was said");
  const Type *ty = has ? measured(m, (uint64_t)type) : NULL;
#define EACH(k, value) for (int k = 0; k < ty->nflat; k++) keep(t, ty->flat[k], &into->slots[k], value)
#define SAME(x) do { if (!alike((x).type, ty)) fail(ROOM, "operands of different types"); } while (0)
  if (has && r->code != 34 && !ty->nflat) return;  // nothing in it
  switch (r->code) {
    case 2: {
      Arg a = given(f, pair(f, r, &at, next, NULL)), b = given(f, absolute(f, next, arg(m, r, at++)));
      int op = (int)arg(m, r, at);
      SAME(a); SAME(b);
      EACH(k, binary(t, op, ty->flat[k], a.slots[k], b.slots[k]));
      return;
    }
    case 56: { Arg a = given(f, pair(f, r, &at, next, NULL)); SAME(a); EACH(k, emit(t, GX_FNEG, a.slots[k], 0, 0, 0)); return; }
    case 58: { Arg a = given(f, pair(f, r, &at, next, NULL)); SAME(a); EACH(k, a.slots[k]); return; }
    case 3: {
      uint64_t id = pair(f, r, &at, next, NULL);
      Arg a = given(f, id);
      int op = (int)arg(m, r, at + 1);
      if (op == 11) { int *b = reinterpreted(t, a.type, ty, a.slots); EACH(k, b[k]); return; }
      if (a.type->nflat != ty->nflat) fail(ROOM, "operands of different types");
      if (ty->nflat == 1 && wide(ty->flat[0]) && !wide(a.type->flat[0]) && (op == 2 || (op == 1 && a.type->flat[0].bits < 32))) {
        int s = op == 2 ? extended(t, a.slots[0], a.type->flat[0].bits) : a.slots[0];
        int own = blank(t, (LlScalar){LL_INT, 32});
        copy(t, (LlScalar){LL_INT, 32}, own, s);
        into->narrow = own + 1;
      }
      EACH(k, converted(t, op, a.type->flat[k], ty->flat[k], a.slots[k]));
      return;
    }
    case 9: case 28: {
      Arg a = given(f, pair(f, r, &at, next, NULL)), b = given(f, absolute(f, next, arg(m, r, at++)));
      int how = (int)arg(m, r, at);
      if (a.type->nflat != ty->nflat || !alike(a.type, b.type) || (how < 16) != (a.type->flat->kind == LL_HALF || a.type->flat->kind == LL_FLOAT)) fail(ROOM, "operands of different types");
      EACH(k, compare(t, how, a.type->flat[k], a.slots[k], b.slots[k]));
      return;
    }
    case 29: {
      Arg a = given(f, pair(f, r, &at, next, NULL)), b = given(f, absolute(f, next, arg(m, r, at++))), c = given(f, pair(f, r, &at, next, NULL));
      SAME(a); SAME(b);
      if ((c.type->nflat != 1 && c.type->nflat != ty->nflat) || c.type->flat->kind != LL_INT) fail(ROOM, "operands of different types");
      EACH(k, emit(t, wide(ty->flat[k]) ? GX_LSELECT : GX_SELECT, c.slots[c.type->nflat == 1 ? 0 : k], a.slots[k], b.slots[k], 0));
      return;
    }
    case 43: {
      const Type *of = measured(m, arg(m, r, 1));
      at = 2;
      int address = single(f, pair(f, r, &at, next, NULL), LL_POINTER, NULL);
      int64_t more = 0;
      for (bool first = true; at < r->n; first = false) {
        uint64_t id = pair(f, r, &at, next, NULL);
        int64_t n = 0;
        bool fixed_ = constant_integer(f, id, &n);
        if (!first && of->kind == T_STRUCT) {
          if (!fixed_) fail(ROOM, "a part of a struct that is only known when it runs");
          more += (int64_t)part_offset(m, of, (uint64_t)n);
          of = measured(m, (uint64_t)of->parts[n]);
          continue;
        }
        if (!first) { if (of->kind != T_ARRAY && of->kind != T_VECTOR) fail(ROOM, "an address into a number"); of = measured(m, (uint64_t)of->of); }
        if (fixed_) more = (int64_t)((uint64_t)more + (uint64_t)n * of->size); else address = address_plus(f, address, id, of->size);
      }
      copy(t, ty->flat[0], into->slots[0], plus(t, address, more));
      return;
    }
    case 6: case 7: {
      Arg v = given(f, pair(f, r, &at, next, NULL)), e = {0};
      if (v.type->kind != T_VECTOR) fail(ROOM, "a part of something else than a vector");
      if (r->code == 7) e = given(f, absolute(f, next, arg(m, r, at++)));
      uint64_t id = pair(f, r, &at, next, NULL);
      int64_t n;
      bool fixed_ = constant_integer(f, id, &n);
      int count = v.type->nflat;
      if (!count || (r->code == 7 && (e.type->nflat != 1 || e.type->flat->kind != ty->flat->kind || e.type->flat->bits != ty->flat->bits))) fail(ROOM, "operands of different types");
      if (fixed_) {
        if (r->code == 6) { copy(t, ty->flat[0], into->slots[0], n >= 0 && n < count ? v.slots[n] : v.slots[0]); return; }
        EACH(k, k == n ? e.slots[0] : v.slots[k]);
        return;
      }
      const Type *it;
      int which = single(f, id, LL_INT, &it);
      if (wide(it->flat[0])) which = emit(t, GX_TRUNC64, which, 0, 0, 0);
      if (r->code == 7) { EACH(k, emit(t, wide(ty->flat[k]) ? GX_LSELECT : GX_SELECT, emit(t, GX_IEQ, which, number(t, (uint32_t)k), 0, 0), e.slots[0], v.slots[k], 0)); return; }
      int one = v.slots[0];
      for (int k = 1; k < count; k++) one = emit(t, wide(ty->flat[0]) ? GX_LSELECT : GX_SELECT, emit(t, GX_IEQ, which, number(t, (uint32_t)k), 0, 0), v.slots[k], one, 0);
      copy(t, ty->flat[0], into->slots[0], one);
      return;
    }
    case 8: {
      Arg a = given(f, pair(f, r, &at, next, NULL)), b = given(f, absolute(f, next, arg(m, r, at++)));
      uint64_t mask = pair(f, r, &at, next, NULL);
      const Type *mt = measured(m, (uint64_t)value_at(f, mask)->type);
      if (value_at(f, mask)->sort != V_CONSTANT || mt->nflat != ty->nflat || mt->kind != T_VECTOR || mt->flat[0].bits != 32) fail(ROOM, "a shuffle that is only known when it runs");
      if (a.type->kind != T_VECTOR || !a.type->nflat || !alike(a.type, b.type)) fail(ROOM, "operands of different types");
      uint32_t *which = take(ROOM, mt->size + 8);
      constant_bytes(f, mask, (uint8_t *)which, mt->size, 0);
      EACH(k, which[k] < (uint32_t)a.type->nflat ? a.slots[which[k]] : which[k] - (uint32_t)a.type->nflat < (uint32_t)b.type->nflat ? b.slots[which[k] - (uint32_t)a.type->nflat] : a.slots[0]);
      return;
    }
    case 20: case 41: {
      uint64_t id = pair(f, r, &at, next, NULL);
      if (ty->kind == T_VECTOR && ty->flat[0].bits & 7) fail(ROOM, "a vector of %d-bit integers in memory", ty->flat[0].bits);
      const Value *from = value_at(f, id);
      if (from->sort == V_GLOBAL && !t->starting && m->globals[from->about].space == 2 && !m->globals[from->about].column && ty->nflat >= 0 && measured(m, (uint64_t)m->globals[from->about].type)->size >= ty->size) {
        t->nmarks = 0;
        const uint8_t *data = (const uint8_t *)(uintptr_t)address_of(t, from->about);
        int *known = columns_of(t, ty, data);  // it does not change any more
        EACH(k, known[k]);
        return;
      }
      int address = single(f, id, LL_POINTER, NULL);
      EACH(k, load_one(t, ty->flat[k], address, ty->offsets[k]));
      return;
    }
    case 44: case 45: {
      int address = single(f, pair(f, r, &at, next, NULL), LL_POINTER, NULL);
      Arg v = given(f, pair(f, r, &at, next, NULL));
      if (v.type->kind == T_VECTOR && v.type->nflat && v.type->flat[0].bits & 7) fail(ROOM, "a vector of %d-bit integers in memory", v.type->flat[0].bits);
      for (int k = 0; k < v.type->nflat; k++) store_one(t, v.type->flat[k], address, v.type->offsets[k], v.slots[k]);
      return;
    }
    case 19: {
      uint64_t packed = arg(m, r, 3);
      const Type *of = type_at(m, arg(m, r, 0));
      if (!(packed & 64)) of = type_at(m, (uint64_t)(of->of));
      of = measured(m, (uint64_t)(of - m->types));
      int64_t n;
      if (!constant_integer(f, arg(m, r, 2), &n) || n < 1 || n > 1 << 20) fail(ROOM, "a variable whose size is only known when it runs");
      uint64_t bits = packed & 31, align = bits ? 1ull << (bits - 1) : of->align;
      copy(t, ty->flat[0], into->slots[0], emit(t, GX_PRIVATE, 0, 0, 0, (int)own_memory(t, of->size * (uint64_t)n, align)));
      return;
    }
    case 26: case 27: {
      int whole = -1;
      Arg a = given(f, pair(f, r, &at, next, &whole)), e = {0};
      if (r->code == 27) e = given(f, pair(f, r, &at, next, NULL));
      int first = 0, part = whole;
      for (; at < r->n; at++) {
        const Type *in = measured(m, (uint64_t)part);
        uint64_t n = r->v[at];
        int inner = part_type(m, part, n);
        spend(ROOM, 10);
        if (in->kind == T_STRUCT) first += in->firsts[n]; else if (measured(m, (uint64_t)inner)->nflat) first += (int)n * measured(m, (uint64_t)inner)->nflat;
        part = inner;
      }
      if (r->code == 26) EACH(k, a.slots[first + k]);
      else { if (!alike(e.type, measured(m, (uint64_t)part))) fail(ROOM, "operands of different types"); EACH(k, k >= first && k < first + e.type->nflat ? e.slots[k - first] : a.slots[k]); }
      return;
    }
    case 38: case 59: {
      int address = single(f, pair(f, r, &at, next, NULL), LL_POINTER, NULL);
      Arg v = given(f, r->code == 59 ? pair(f, r, &at, next, NULL) : absolute(f, next, arg(m, r, at++)));
      static const int8_t ops[] = {GX_ATOMIC_XCHG, GX_ATOMIC_ADD, GX_ATOMIC_SUB, GX_ATOMIC_AND, -1, GX_ATOMIC_OR, GX_ATOMIC_XOR, GX_ATOMIC_SMAX, GX_ATOMIC_SMIN, GX_ATOMIC_UMAX, GX_ATOMIC_UMIN, GX_ATOMIC_FADD};
      uint64_t op = arg(m, r, at);
      if (op >= sizeof ops || ops[op] < 0 || v.type->nflat != 1 || v.type->flat[0].bits != 32) fail(ROOM, "an atomic operation of the kind %d", (int)op);
      copy(t, ty->flat[0], into->slots[0], emit(t, GX_ATOMIC, address, v.slots[0], number(t, 0), ops[op]));
      return;
    }
    case 46: {
      int address = single(f, pair(f, r, &at, next, NULL), LL_POINTER, NULL);
      Arg expected = given(f, pair(f, r, &at, next, NULL)), new = given(f, absolute(f, next, arg(m, r, at++)));
      if (expected.type->nflat != 1 || expected.type->flat[0].bits != 32 || !alike(expected.type, new.type)) fail(ROOM, "an atomic operation on something else than 32 bits");
      int old = emit(t, GX_ATOMIC, address, new.slots[0], expected.slots[0], GX_ATOMIC_CAS);
      copy(t, ty->flat[1], into->slots[1], emit(t, GX_IEQ, old, expected.slots[0], 0, 0));
      copy(t, ty->flat[0], into->slots[0], old);
      return;
    }
    case 34: call(f, r, next, into); return;
    case 36: case 33: case 35: case 60: case 55: case 16: return;
  }
}
// On the way from one block to another, the phis of the other get their values, all at once.
static void enter(F *f, Place *places, int from, int to) {
  T *t = f->t;
  LlModule *m = t->m;
  const Place *p = &places[to];
  int n = 0;
  while (n < p->n && p->records[n]->code == 16) n++;
  int (*moves)[3] = NULL, nmoves = 0, cap = 0;
  for (int k = 0; k < n; k++) {
    const Record *r = p->records[k];
    spend(ROOM, r->n);
    int id = p->first_value + k;
    const Value *v = &f->values[id];
    const Type *ty = measured(m, (uint64_t)v->type);
    bool found = false;
    for (uint32_t j = 1; j + 1 < r->n && !found; j += 2) {
      if (r->v[j + 1] != (uint64_t)from) continue;
      uint64_t what = m->relative ? (uint64_t)((int64_t)id - signed_vbr(r->v[j])) : r->v[j];
      Arg a = given(f, what);
      if (!alike(a.type, ty)) fail(ROOM, "operands of different types");
      for (int e = 0; e < ty->nflat; e++) { int *move = *APPEND(ROOM, moves, nmoves, cap); move[0] = v->slots[e], move[1] = a.slots[e], move[2] = wide(ty->flat[e]); }
      found = true;
    }
    if (!found) fail(ROOM, "a value for a way that is not there");
  }
  // Only what is read after it was written needs a place in between.
  for (int k = 0; k < nmoves; k++) {
    bool read = false;
    spend(ROOM, nmoves);
    for (int j = k + 1; j < nmoves; j++) read |= moves[j][1] == moves[k][0];
    if (!read || moves[k][0] == moves[k][1]) continue;
    int kept = blank(t, (LlScalar){LL_INT, moves[k][2] ? 64 : 32});
    copy(t, (LlScalar){LL_INT, moves[k][2] ? 64 : 32}, kept, moves[k][0]);
    for (int j = k + 1; j < nmoves; j++) if (moves[j][1] == moves[k][0]) moves[j][1] = kept;
  }
  for (int k = 0; k < nmoves; k++) if (moves[k][0] != moves[k][1]) copy(t, (LlScalar){LL_INT, moves[k][2] ? 64 : 32}, moves[k][0], moves[k][1]);
}
static bool has_phi(const Place *p) { return p->n && p->records[0]->code == 16; }

// The blocks in an order in which every block comes after those that lead to it, except round a loop, and in which a loop stands together: what
// leads out of one is visited first and so comes last. The executor runs the lowest block first and needs this for the lanes to meet again.
static void visit(Walk *w, int b) {
  T *t = w->f->t;
  // Without recursion: a module could have 30000 blocks in a row.
  int *stack = TAKE(ROOM, int, 2 * w->f->nblocks + 2), n = 0;
  Place *p = w->places;
  stack[n++] = b, stack[n++] = 0;
  p[b].reached = true;
  while (n) {
    int at = stack[n - 2], k = stack[n - 1];
    if (k == p[at].nsuccessors) { w->order[w->norder++] = at; n -= 2; continue; }
    stack[n - 1]++;
    int to = p[at].successors[k];
    if (!p[to].reached) p[to].reached = true, stack[n++] = to, stack[n++] = 0;
  }
}
static void arrange(Walk *w) {
  F *f = w->f;
  T *t = f->t;
  Place *p = w->places;
  int n = f->nblocks;
  w->order = TAKE(ROOM, int, n + 1);
  visit(w, 0);
  // Who must be passed on the way to whom, by Cooper, Harvey and Kennedy's simple method; then every way back is a loop, and its blocks lie deeper.
  int *number_ = TAKE(ROOM, int, n + 1), *over = TAKE(ROOM, int, n + 1), count = w->norder;
  int *npred = TAKE(ROOM, int, n + 1), **pred = TAKE(ROOM, int *, n + 1);
  for (int k = 0; k < count; k++) number_[w->order[k]] = k;
  for (int k = 0; k < count; k++) for (int j = 0; j < p[w->order[k]].nsuccessors; j++) npred[p[w->order[k]].successors[j]]++;
  for (int k = 0; k < n; k++) pred[k] = TAKE(ROOM, int, npred[k] + 1), npred[k] = 0, over[k] = -1;
  for (int k = 0; k < count; k++) for (int j = 0, b = w->order[k]; j < p[b].nsuccessors; j++) { int s = p[b].successors[j]; pred[s][npred[s]++] = b; }
  over[0] = 0;
  for (bool changed = true; changed;) {
    changed = false;
    for (int k = count - 1; k >= 0; k--) {
      int b = w->order[k], one = -1, steps = 5;
      if (!b) continue;
      for (int j = 0; j < npred[b]; j++) {
        int x = pred[b][j], y = one;
        if (over[x] < 0) continue;
        if (y < 0) { one = x; continue; }
        while (x != y) { while (number_[x] < number_[y]) x = over[x], steps++; while (number_[y] < number_[x]) y = over[y], steps++; }
        one = x;
        spend(ROOM, steps * 2);
        steps = 5;
      }
      if (over[b] != one) over[b] = one, changed = true;
    }
  }
  bool *in = TAKE(ROOM, bool, n + 1);
  int *stack = TAKE(ROOM, int, n + 1);
  for (int k = 0; k < count; k++) {
    int head = w->order[k], nstack = 0;
    memset(in, 0, (size_t)n);
    spend(ROOM, 10 + n / 16);
    for (int j = 0; j < npred[head]; j++) {
      int x = pred[head][j], y = x, steps = 5;
      while (y != head && y != 0) y = over[y], steps++;
      spend(ROOM, steps * 2);
      if (y == head && !in[x]) in[x] = true, stack[nstack++] = x;
    }
    if (!nstack) continue;
    in[head] = true;
    spend(ROOM, n);
    while (nstack) { int x = stack[--nstack]; spend(ROOM, 2 + npred[x]); if (x != head) for (int j = 0; j < npred[x]; j++) if (!in[pred[x][j]]) in[pred[x][j]] = true, stack[nstack++] = pred[x][j]; }
    for (int j = 0; j < n; j++) p[j].depth += in[j];
  }
  for (int b = 0; b < n; b++) {
    p[b].reached = false;
    spend(ROOM, 5 + (int64_t)p[b].nsuccessors * p[b].nsuccessors);
    for (int j = 1; j < p[b].nsuccessors; j++) for (int e = j; e > 0 && p[p[b].successors[e]].depth < p[p[b].successors[e - 1]].depth; e--) {
      int x = p[b].successors[e];
      p[b].successors[e] = p[b].successors[e - 1], p[b].successors[e - 1] = x;
    }
  }
  w->norder = 0;
  visit(w, 0);
}
static void jump(F *f, Place *places, int from, int to) { places[to].wanted = true; enter(f, places, from, to); act(f->t, GX_JUMP, 0, 0, target(f, (uint64_t)to)); }
static void function(T *t, int k, const int *args, int *result) {
  LlModule *m = t->m;
  const Function *fn = &m->functions[k];
  if (!fn->body) fail(ROOM, "the function %.100s", fn->name);
  if (++t->depth > 40) fail(ROOM, "functions that call one another without an end");
  F *f = TAKE(ROOM, F, 1);
  f->t = t;
  f->type = &m->types[fn->type];
  f->cap_values = m->nvalues + f->type->nparts + 64;
  f->values = TAKE(ROOM, Value, f->cap_values);
  memcpy(f->values, m->values, sizeof *f->values * (size_t)m->nvalues);
  f->nvalues = m->nvalues;
  for (int j = 0, at = 0; j < f->type->nparts; j++) {
    int part = m->types[fn->type].parts[j];
    const Type *ty = measured(m, (uint64_t)part);
    if (ty->nflat < 0) fail(ROOM, "a value of more than 4096 numbers");
    Value v = {.sort = V_LOCAL, .type = part, .slots = TAKE(ROOM, int, ty->nflat + 1)};
    for (int e = 0; e < ty->nflat; e++) v.slots[e] = args[at++];
    *APPEND(ROOM, f->values, f->nvalues, f->cap_values) = v;
  }
  // The blocks. A function's instructions are one list, and a block ends where the ways part.
  const Block *body = fn->body;
  for (int j = 0; j < body->n; j++) {
    if (body->items[j].block && body->items[j].block->id == 11) add_constants(m, body->items[j].block, &f->values, &f->nvalues, &f->cap_values);
    if (!body->items[j].block && body->items[j].code == 1) f->nblocks = (int)arg(m, &body->items[j], 0);
  }
  if (f->nblocks < 1 || f->nblocks > 30000) fail(ROOM, "a function of %d blocks", f->nblocks);
  Place *places = TAKE(ROOM, Place, f->nblocks);
  f->labels = TAKE(ROOM, int, f->nblocks);
  int b = 0;
  places[0].first_value = f->nvalues;
  for (int j = 0; j < body->n; j++) {
    const Record *r = &body->items[j];
    if (r->block || r->code == 1 || r->code == 33 || r->code == 35 || r->code == 60 || r->code == 55) continue;
    if (b >= f->nblocks) fail(ROOM, "more blocks than were said");
    Place *p = &places[b];
    *APPEND(ROOM, p->records, p->n, p->cap) = r;
    int type;
    if (gives(m, f, r, f->nvalues, &type)) {
      const Type *ty = measured(m, (uint64_t)type);
      *APPEND(ROOM, f->values, f->nvalues, f->cap_values) = (Value){.sort = V_LOCAL, .type = type, .slots = new_slots(f, ty)};
    }
    if (r->code != 10 && r->code != 11 && r->code != 12 && r->code != 15) continue;
    p->successors = TAKE(ROOM, int, r->n + 1);
#define LEADS(x) do { uint64_t x_ = (x); if (x_ >= (uint64_t)f->nblocks) fail(ROOM, "a jump to nowhere"); p->successors[p->nsuccessors++] = (int)x_; } while (0)
    if (r->code == 11) { LEADS(arg(m, r, 0)); if (r->n >= 3) LEADS(r->v[1]); }
    if (r->code == 12) { LEADS(arg(m, r, 2)); for (uint32_t e = 4; e < r->n; e += 2) LEADS(r->v[e]); }
    if (++b < f->nblocks) places[b].first_value = f->nvalues;
  }
  if (b != f->nblocks) fail(ROOM, "fewer blocks than were said");
  Walk w = {f, places, NULL, 0};
  arrange(&w);
  for (int j = 0; j < f->nblocks; j++) f->labels[j] = label(t);
  f->done = label(t);
  const Type *rt = measured(m, (uint64_t)m->types[fn->type].of);
  f->result = new_slots(f, rt);
  act(t, GX_JUMP, 0, 0, f->labels[0]);  // always said, as the numbers in jumps are labels until the end
  places[0].wanted = true;
  for (int j = w.norder - 1, late = 0; j >= 0 || late; j--) {
    if (j < 0) j = w.norder - 1, late = 0;  // once more: a way back led to a block that nobody wanted when it was its turn
    int here_ = w.order[j];
    Place *p = &places[here_];
    spend(ROOM, 5);
    if (!p->wanted || p->laid) continue;  // behind a condition that is known, such as a constant of the function
    p->laid = true;
    here(t, f->labels[here_]);
    int next = p->first_value;
    for (int e = 0; e < p->n; e++) {
      const Record *r = p->records[e];
      if (e + 1 < p->n || !p->successors) {
        int type;
        instruction(f, r, next);
        if (gives(m, f, r, next, &type)) next++;
        continue;
      }
      if (r->code == 10) {
        uint32_t at = 0;
        if (r->n) {
          Arg v = given(f, pair(f, r, &at, next, NULL));
          if (!alike(v.type, rt)) fail(ROOM, "a result of another type");
          for (int q = 0; q < rt->nflat; q++) copy(t, rt->flat[q], f->result[q], v.slots[q]);
        }
        act(t, GX_JUMP, 0, 0, f->done);
      } else if (r->code == 15) act(t, GX_JUMP, 0, 0, f->done);
      else if (r->code == 11 && r->n < 3) jump(f, places, here_, (int)r->v[0]);
      else if (r->code == 11) {
        int yes = (int)r->v[0], no = (int)r->v[1], c = single(f, absolute(f, next, r->v[2]), LL_INT, NULL);
        uint32_t is;
        if (apxg_known(t->p, c, &is)) { jump(f, places, here_, is ? yes : no); continue; }
        places[yes].wanted = places[no].wanted = true;
        int to_yes = has_phi(&places[yes]) ? label(t) : f->labels[yes], to_no = has_phi(&places[no]) ? label(t) : f->labels[no];
        act(t, GX_BRANCH, c, to_no, to_yes);
        if (to_yes != f->labels[yes]) { here(t, to_yes); jump(f, places, here_, yes); }
        if (to_no != f->labels[no]) { here(t, to_no); jump(f, places, here_, no); }
      } else {  // a switch: one after the other
        const Type *ct = measured(m, r->v[0]), *is, *of;
        int c = single(f, absolute(f, next, arg(m, r, 1)), LL_INT, &is);
        if (ct->kind != T_INT || !alike(ct, is)) fail(ROOM, "a switch over something else than an integer");
        for (uint32_t e2 = 3; e2 + 1 < r->n; e2 += 2) {
          int v = single(f, r->v[e2], LL_INT, &of), to = (int)r->v[e2 + 1], other = label(t), way = has_phi(&places[to]) ? label(t) : f->labels[to];
          if (!alike(ct, of)) fail(ROOM, "operands of different types");
          places[to].wanted = true;
          act(t, GX_BRANCH, emit(t, wide(ct->flat[0]) ? GX_LEQ : GX_IEQ, c, v, 0, 0), other, way);
          if (way != f->labels[to]) { here(t, way); jump(f, places, here_, to); }
          here(t, other);
        }
        jump(f, places, here_, (int)r->v[2]);
      }
    }
    for (int e = 0; e < p->nsuccessors; e++) { const Place *to = &places[p->successors[e]]; late |= to->wanted && !to->laid; }
  }
  here(t, f->done);
  for (int q = 0; q < rt->nflat; q++) result[q] = f->result[q];
  t->depth--;
}
static void whole(T *t, int k, const int *args, int *result) {
  int before = t->p->ninsts;
  function(t, k, args, result);
  for (int j = before; j < t->p->ninsts; j++) {
    GxInst *i = &t->p->insts[j];
#define PLACE(l) do { if ((l) < 0 || (l) >= t->nlabels || t->labels[l] < 0) fail(ROOM, "a jump to nowhere"); (l) = t->labels[l]; } while (0)
    if (i->op == GX_BRANCH) PLACE(i->b);
    if (i->op == GX_BRANCH || i->op == GX_JUMP || i->op == GX_BARRIER) PLACE(i->i);
  }
}
bool apxl_start(LlModule *m, GxProgram *p, const LlGiven *given, int ngiven, LlOutside outside, void *context, char **why) {
  T *t = &(T){.m = m, .p = p, .owner = p, .fresh = -1, .outside = outside, .context = context, .starting = true};
  GxProgram *volatile own = NULL;
  double took = 0;
  *why = NULL;
  for (int g = 0; g < m->nglobals; g++) m->globals[g].data = NULL, m->globals[g].column = 0;
  m->started = false;
  back(ROOM);  // what the last translation left
  fresh_types(m);
  m->room.work = MOST_WORK;
  if (setjmp(m->room.out)) {
    *why = apxg_message(m->room.why);
    apxg_program_free(own);
    return false;
  }

  for (int g = 0; g < ngiven; g++) {
    if (given[g].global < 0 || given[g].global >= m->nglobals) fail(ROOM, "a variable that is not there");
    uint64_t size = measured(m, (uint64_t)m->globals[given[g].global].type)->size;
    uint8_t *bytes = take(ROOM, size + 8);
    memcpy(bytes, given[g].bytes, given[g].size < size ? given[g].size : size);
    m->globals[given[g].global].data = (void *)apxg_data(p, bytes, size);
  }
  // What computes the other variables, before everything else: a list of a number, a function and an address each.
  for (int g = 0; g < m->nglobals; g++) if (!strcmp(m->globals[g].name, "llvm.global_ctors") && m->globals[g].initial) {
    F outer = {.t = t, .values = m->values, .nvalues = m->nvalues};
    const Value *list = value_at(&outer, (uint64_t)m->globals[g].initial - 1);
    for (uint32_t k = 0; list->sort == V_CONSTANT && list->record->code == 7 && k < list->record->n; k++) {
      const Value *one = value_at(&outer, list->record->v[k]);
      if (one->sort != V_CONSTANT || one->record->code != 7 || one->record->n < 2) fail(ROOM, "a list of functions that is not known");
      const Value *fn = value_at(&outer, one->record->v[1]);
      int none = 0;
      if (fn->sort != V_FUNCTION || m->types[m->functions[fn->about].type].nparts) fail(ROOM, "a list of functions that is not known");
      own = t->p = apxg_program();
      if (!own) fail(ROOM, "no memory");
      if (measured(m, (uint64_t)m->types[m->functions[fn->about].type].of)->nflat) fail(ROOM, "a list of functions that is not known");
      whole(t, fn->about, &none, &none);
      apxg_emit(t->p, (GxInst){.op = GX_RETURN});
      const char *bad = apxg_finish(t->p);
      if (bad) fail(ROOM, "%s", bad);
      GxMachine *machine = apxg_machine(t->p, 1);
      if (!machine) fail(ROOM, "there is not enough memory to run it");
      machine->live[0] = 1;
      apxg_run(machine);
      const char *failed = machine->failed;
      took += machine->took;
      apxg_machine_free(machine);
      if (failed) fail(ROOM, "%s", failed);
      if (took > apxg_patience) fail(ROOM, "what sets its variables up does not come to an end");
      apxg_program_free(own);
      own = NULL;
      t->p = p, t->fresh = -1, t->nlabels = 0;
      for (int j = 0; j < m->nglobals; j++) m->globals[j].column = 0;  // those were of that program
    }
  }
  m->started = true;
  return true;
}
bool apxl_translate(LlModule *m, int k, GxProgram *p, const int *args, int *result, LlOutside outside, void *context, char **why) {
  if (!m->started && !apxl_start(m, p, NULL, 0, outside, context, why)) return false;
  m->started = false;
  T *t = &(T){.m = m, .p = p, .owner = p, .fresh = -1, .outside = outside, .context = context};
  *why = NULL;
  m->room.work = MOST_WORK;
  if (setjmp(m->room.out)) {
    *why = apxg_message(m->room.why);
    return false;
  }
  whole(t, k, args, result);
  return true;
}
