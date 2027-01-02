// A small fuzzer: compiled libraries that are changed at some bits or in some records, and texts that are changed at some words. What is accepted is run.
// Nothing may reach memory that is not its own (SANITIZE=1 says so), and nothing may take longer than it is allowed to.
//   FUZZ=rounds, 0 for none; FUZZ_SECONDS=s: that long instead; FUZZ_SEED=n: the first round's number. A round depends on its number alone, so that
//   FUZZ=1 FUZZ_SEED=n does the round n again. What the round reads is left in OUT/fuzz-input.
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "bits.h"
#include "gpu_air.h"
#include "gpu_llvm.h"
#include "test.h"
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec + (double)t.tv_nsec / 1e9; }
static uint64_t state;
static uint32_t some(uint32_t n) {  // less than n
  state += 0x9e3779b97f4a7c15u;
  uint64_t z = state;
  z = (z ^ z >> 30) * 0xbf58476d1ce4e5b9u, z = (z ^ z >> 27) * 0x94d049bb133111ebu;
  return n ? (uint32_t)((z ^ z >> 31) >> 32) % n : 0;
}
static uint64_t odd_number(void) {
  static const uint64_t list[] = {0, 1, 2, 3, 4, 7, 8, 15, 16, 31, 32, 33, 63, 64, 65, 127, 128, 255, 256, 4095, 4096, 4097, 65535, 65536, 0x7ffffffe, 0x7fffffff, 0x80000000, 0xfffffffe, 0xffffffff, 0x100000000, 0x7fffffffffffffff, 0x8000000000000000, 0xfffffffffffffffe, 0xffffffffffffffff};
  return list[some(sizeof list / sizeof *list)];
}

// ---- What is run ----
enum { LANES = 16, BYTES = 8192, SIDE = 8 };
typedef struct { uint8_t *buffers[8]; GxTexture textures[6]; uint8_t *pixels[6]; GxSampler samplers[2]; uint64_t handles[8]; GxTable table; } World;
static uint32_t any_number(const World *w) {
  float f = ((float)some(4001) - 2000) / (float)(1 + some(500));
  uint32_t v;
  switch (some(8)) { case 0: return some(20); case 1: return (uint32_t)odd_number(); case 2: return (uint32_t)w->handles[some(8)]; default: memcpy(&v, &f, 4); return v; }
}
static World *world(void) {
  static const struct { uint8_t type, format; } kinds[6] = {{GX_2D, 125}, {GX_2D, 252}, {GX_3D, 115}, {GX_CUBE, 70}, {GX_2D_ARRAY, 123}, {GX_BUFFER, 124}};
  World *w = calloc(1, sizeof *w);
  for (int k = 0; k < 6; k++) {
    uint32_t depth = kinds[k].type == GX_3D ? 4 : 1, slices = kinds[k].type == GX_CUBE ? 6 : kinds[k].type == GX_2D_ARRAY ? 3 : 1, height = kinds[k].type == GX_BUFFER ? 1 : SIDE;
    GxTexture *t = &w->textures[k];
    *t = (GxTexture){.format = apxg_format(kinds[k].format), .type = kinds[k].type, .width = SIDE, .height = height, .depth = depth, .slices = slices, .levels = 1, .samples = 1, .swizzle = {2, 3, 4, 5}};
    t->level[0].row = (size_t)SIDE * t->format->bytes, t->level[0].image = t->level[0].row * height;
    w->pixels[k] = t->level[0].data = calloc(1, t->level[0].image * depth * slices);
    w->handles[k] = apxg_handle(t);
  }
  w->samplers[0] = (GxSampler){.min = 1, .mag = 1, .mip = 2, .lod_max = 1000}, w->samplers[1] = (GxSampler){.wrap = {5, 4, 3}, .border = 2, .compare = 3, .lod_max = 2};
  for (int k = 0; k < 2; k++) w->handles[6 + k] = apxg_handle(&w->samplers[k]);
  for (int k = 0; k < 8; k++) {
    w->buffers[k] = shared(BYTES);
    for (int j = 0; j < BYTES / 4; j++) { uint32_t v = any_number(w); memcpy(w->buffers[k] + j * 4, &v, 4); }
  }
  for (int k = 0; k < 64; k++) { uint64_t at = (uintptr_t)w->buffers[some(8)] + some(BYTES); memcpy(w->buffers[some(8)] + some(BYTES / 8) * 8, some(2) ? &at : &w->handles[some(8)], 8); }
  for (int k = 0; k < 31; k++) w->table.buffers[k] = some(20) ? (uintptr_t)w->buffers[k % 8] : 0;
  for (int k = 0; k < 128; k++) w->table.textures[k] = w->handles[some(16) ? some(6) : some(8)];
  for (int k = 0; k < 16; k++) w->table.samplers[k] = w->handles[some(16) ? 6 + some(2) : some(8)];
  return w;
}
static void world_end(World *w) {
  for (int k = 0; k < 8; k++) apxg_handle_free(w->handles[k]), unshared(w->buffers[k]);
  for (int k = 0; k < 6; k++) free(w->pixels[k]);
  free(w);
}
static void alone(const GxProgram *p, const World *w) {  // on numbers of any kind
  GxMachine *m = apxg_machine(p, LANES);
  if (!m) return;
  uint8_t *group = shared(p->threadgroup_bytes + 256);
  memset(m->live, 1, LANES), memset(m->killed, 0, LANES);
  for (int k = 0; k < p->nbindings; k++) {
    const GxBinding *b = &p->bindings[k];
    if (b->role >= GX_OUT_RESULT || b->role == GX_IN_SAMPLER_CONSTANT) continue;
    bool wide = b->role <= GX_IN_THREADGROUP || (b->role == GX_IN_ARGUMENT && b->comp);
    for (int q = 0; q < LANES; q++) {
      if (!wide) { apxg_column(m, b->slot)[q] = any_number(w); continue; }
      apxg_longs(m, b->slot)[q] = b->role == GX_IN_TEXTURE ? w->table.textures[b->index % 128] : b->role == GX_IN_SAMPLER ? w->table.samplers[b->index % 16] : b->role == GX_IN_THREADGROUP ? (uintptr_t)group + (b->index >= 256 ? b->index - 256 : 0) : w->table.buffers[b->index % 31] + (uint32_t)q * 16;
    }
  }
  apxg_run(m);
  apxg_machine_free(m);
  unshared(group);
}
static void computed(const GxProgram *p, const World *w) {
  GxDispatch d = {.program = p, .table = w->table, .group = {1 + some(8), 1 + some(3), 1}, .groups = {1 + some(3), 1, 1 + some(2)}};
  for (int k = 0; k < 3; k++) d.grid[k] = d.groups[k] * d.group[k] - some(d.group[k]);
  for (int k = 0; k < 31; k++) d.threadgroup_lengths[k] = some(5) ? 256 : (uint32_t)some(70);
  (void)apxg_dispatch(&d);
  apxg_forget(p);
}
static void drawn(const GxProgram *v, const GxProgram *f, const World *w) {
  char *why = NULL;
  GxLink *l = apxg_link(v, f, &why);
  free(why);
  if (!l) return;
  GxDraw d = {.vertex = v, .fragment = f, .link = l, .vertex_table = w->table, .fragment_table = w->table, .rasterize = true, .width = SIDE, .height = SIDE, .layers = 1, .samples = 1, .nviewports = 1, .viewports = {{0, 0, SIDE, SIDE, 0, 1}},
              .depth_compare = (uint8_t)some(8), .depth_write = some(2), .cull = (uint8_t)some(3), .front_clockwise = some(2), .lines = !some(8), .primitive = (int)some(5), .count = some(12), .instances = 1 + some(2), .base_vertex = some(4) ? 0 : (int32_t)odd_number()};
  for (int k = 0; k < 8; k++) d.blend[k] = (GxBlend){.blend = some(2), .mask = 15, .rgb_op = (uint8_t)some(5), .alpha_op = (uint8_t)some(5), .src_rgb = (uint8_t)some(19), .src_alpha = (uint8_t)some(19), .dst_rgb = (uint8_t)some(19), .dst_alpha = (uint8_t)some(19)};
  for (int k = 0; k < 31; k++) d.attributes[k] = (GxAttribute){(uint8_t)some(54), (uint8_t)some(8), some(64)}, d.layouts[k] = (GxLayout){some(40), 1 + some(2), (uint8_t)some(3)};
  d.color[0].texture = &w->textures[3], d.depth.texture = some(2) ? &w->textures[1] : NULL;
  if (some(2)) d.indices = w->buffers[some(8)], d.index_bytes = some(2) ? 2 : 4;
  if (!some(6)) d.nscissors = 1, d.scissors[0] = (GxScissor){some(4), some(4), (uint32_t)odd_number(), some(9)};
  if (!some(10)) d.viewports[0] = (GxViewport){(double)odd_number(), -(double)some(9), (double)some(50) - 9, (double)odd_number(), 0, 1};
  (void)apxg_draw(&d);
  apxg_forget(v), apxg_forget(f);
  apxg_link_free(l);
}
static GxProgram *full, *white;  // stages that are right, for those of the other kind
static void run(GxProgram *p, int stage, const World *w) {
  if (!p) return;
  if (stage == 3) computed(p, w);
  else if (stage == 1) drawn(p, white, w);
  else if (stage == 2) drawn(full, p, w);
  alone(p, w);
}
static void any_values(MtValue v[4], const MtConstant *c, int n) {
  for (int k = 0; k < 4; k++) { v[k] = (MtValue){.index = n && some(4) ? c[some((uint32_t)n)].index : (int)some(4)}; for (int j = 0; j < 4; j++) v[k].bits[j] = some(2) ? some(3) : (uint32_t)odd_number(); }
}

// ---- Compiled ones ----
typedef struct { uint8_t *b; size_t n; char name[64]; bool plain; } Seed;  // plain: of LLVM, not a stage
static Seed *seeds;
static int nseeds;
static void add_seed(const uint8_t *b, size_t n, bool plain) {
  char *why = NULL;
  LlModule *m = apxl_open(b, n, 0, &why);
  Seed s = {malloc(n), n, "", plain};
  memcpy(s.b, b, n);
  for (int k = 0; m && k < apxl_functions(m); k++) { bool own; const char *f = apxl_function(m, k, &own); if (own && !strstr(f, "air.") && !strstr(f, "__")) snprintf(s.name, sizeof s.name, "%s", f); }
  apxl_close(m);
  free(why);
  if (nseeds % 64 == 0) seeds = realloc(seeds, sizeof *seeds * (size_t)(nseeds + 64));
  seeds[nseeds++] = s;
}
static uint8_t *read_all(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb");
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  *n = (size_t)ftell(f);
  rewind(f);
  uint8_t *b = calloc(1, *n + 1);
  if (fread(b, 1, *n, f) != *n) *n = 0;
  fclose(f);
  return b;
}
static void seeds_of(const uint8_t *b, size_t n, bool plain) {  // every module in a file
  for (size_t at = 0; at + 8 < n;) {
    if (memcmp(b + at, "BC\xC0\xDE", 4)) { at++; continue; }
    size_t end = at + 4;
    while (end + 4 < n && memcmp(b + end, "BC\xC0\xDE", 4)) end++;
    add_seed(b + at, end + 4 >= n ? n - at : end - at, plain);
    at = end;
  }
}
static void collect(const Item *i, bool block, Item ***list, int *n) {
  for (int k = 0; k < i->nitems; k++) {
    if (i->items[k].block == block) { if (*n % 256 == 0) *list = realloc(*list, sizeof **list * (size_t)(*n + 256)); (*list)[(*n)++] = &i->items[k]; }
    collect(&i->items[k], block, list, n);
  }
}
static void change(Item *top) {  // one record, or one block
  Item **list = NULL;
  int n = 0;
  bool block = !some(12);
  if (some(3)) {  // mostly in one place, else the names and descriptions get all of it
    static const uint32_t blocks[] = {12, 12, 12, 17, 11, 15, 8};
    uint32_t want = blocks[some(7)];
    Item **all = NULL;
    int count = 0, fit = 0;
    collect(top, true, &all, &count);
    for (int k = 0; k < count; k++) if (all[k]->code == want) all[fit++] = all[k];
    if (fit) top = all[some((uint32_t)fit)];
    free(all);
  }
  collect(top, block, &list, &n);
  if (!n) { free(list); return; }
  Item *i = list[some((uint32_t)n)], *other = list[some((uint32_t)n)];
  if (block) {
    if (some(2) && i->nitems) {  // a record goes, or comes twice, or two change places
      int a = (int)some((uint32_t)i->nitems), b = (int)some((uint32_t)i->nitems);
      Item x = i->items[a];
      if (some(2)) i->items[a] = i->items[b], i->items[b] = x;
      else if (!x.block && !x.blob) i->items[a].code = i->items[b].code;
    } else i->code = some(2) ? other->code : some(26);
  } else switch (some(i->blob ? 3 : 10)) {
    case 0: if (i->blob && i->blob_bytes) i->blob[some(i->blob_bytes)] = (uint8_t)some(256); else i->code = some(4) ? other->code : some(62); break;
    case 1: if (i->n) i->n = (int)some((uint32_t)i->n + 1); break;
    case 2: if (i->n) i->v[some((uint32_t)i->n)] = odd_number(); break;
    case 3: if (i->n && other->n) i->v[some((uint32_t)i->n)] = other->v[some((uint32_t)other->n)]; break;
    case 4: if (i->n) { int from = (int)some((uint32_t)i->n), more = 1 + (int)some(some(10) ? 4 : 5000); uint64_t v = i->v[from]; i->v = realloc(i->v, sizeof *i->v * (size_t)(i->n + more)); for (int k = 0; k < more; k++) i->v[i->n++] = v; i->v = realloc(i->v, sizeof *i->v * (size_t)((i->n + 63) / 64 * 64 + 64)); } break;
    case 5: if (i->n) i->v[some((uint32_t)i->n)] ^= 1ull << some(some(3) ? 5 : 64); break;
    default: if (i->n) i->v[some((uint32_t)i->n)] += some(2) ? 1 + some(3) : -(uint64_t)(1 + some(3)); break;
  }
  free(list);
}
static char input_path[600];
static void leave(const void *b, size_t n) { FILE *f = fopen(input_path, "wb"); if (f) { fwrite(b, 1, n, f); fclose(f); } }
static int taken, made_of_text;
static void compiled_round(const World *w) {
  const Seed *s = &seeds[some((uint32_t)nseeds)];
  size_t n = s->n, size;
  uint8_t *b = NULL;
  Item *top = some(6) ? bits_read(s->b, s->n) : NULL;
  if (top) {
    for (int k = 1 + (int)some(4); k--;) change(top);
    b = bits_write(top, &n);
    bits_free(top);
  } else {
    memcpy(b = malloc(n), s->b, n);
    for (int k = 1 + (int)some(6); k--;) b[some((uint32_t)n)] ^= (uint8_t)(1 << some(8));
    if (!some(5)) n = some((uint32_t)n);
  }
  char *why = NULL;
  if (s->plain) {
    leave(b, n);
    LlModule *m = apxl_open(b, n, 0, &why);
    free(why);
    int count = m ? apxl_functions(m) : 0;
    for (int round = 0; count && round < 4; round++) {
      int k = (int)some((uint32_t)count), numbers[64], total = 0;
      const LlScalar *of;
      bool own, fits = true;
      apxl_function(m, k, &own);
      GxProgram *p = apxg_program();
      for (int a = 0; a < apxl_parameters(m, k) && fits; a++) {
        int have = apxl_parameter(m, k, a, &of);
        fits = have >= 0 && total + have <= 64;
        for (int j = 0; fits && j < have; j++, total++) numbers[total] = apxg_slots(p, of[j].bits > 32 ? 2 : 1), apxg_bind(p, of[j].bits > 32 ? GX_IN_BUFFER : GX_IN_VERTEX_ID, (uint32_t)total, 0, GX_UINT, numbers[total]);
      }
      int gives = apxl_parameter(m, k, -1, &of), *result = calloc(4200, sizeof *result);
      why = NULL;
      if (own && fits && gives >= 0 && gives <= 4096 && apxl_translate(m, k, p, numbers, result, llvm_known, NULL, &why) && !apxg_finish(p)) { taken++; alone(p, w); }
      free(why); free(result);
      apxg_program_free(p);
    }
    apxl_close(m);
    free(b);
    return;
  }
  const char *name = s->name;
  uint8_t *file = metallib(b, n, &name, 1, &size);
  free(b);
  if (!some(8)) file[some(some(2) && size > 200 ? 200 : (uint32_t)size)] ^= (uint8_t)(1 << some(8));
  leave(file, size);
  AirLibrary *l = apxa_open(file, size, &why);
  free(file);
  for (int k = 0; l && k < apxa_functions(l) && k < 3; k++) {
    char *no = NULL;
    const char *f = apxa_name(l, k), *const *types;
    const MtConstant *constants;
    const MtFunction *info = apxa_function(l, f, &no);
    free(no), no = NULL;
    (void)apxa_arguments(l, f, &types);
    MtValue v[4];
    int given = apxa_constants(l, f, &constants);
    any_values(v, constants, given);
    GxProgram *p = info ? apxa_program(l, f, v, (int)some(5), &no) : NULL;
    if (p) { taken++; run(p, info->stage, w); }
    apxg_program_free(p);
    free(no);
  }
  apxa_release(l);
  free(why);
}

// ---- Texts ----
typedef struct { char *text; bool stage; } Piece;
static Piece *pieces;
static int npieces, *starts, nstarts;  // starts: the first piece of each source
static void cut_up(const char *s) {  // into what stands outside of brackets
  starts = realloc(starts, sizeof *starts * (size_t)(nstarts + 2));
  starts[nstarts++] = npieces;
  for (const char *from = s; *s;) {
    int deep = 0;
    bool end = false;
    for (; *s && !end; s++) {
      if (s[0] == '/' && s[1] == '/') { while (*s && *s != '\n') s++; if (!*s) break; }
      if (*s == '#' && !deep && (s == from || s[-1] == '\n')) { while (*s && (*s != '\n' || s[-1] == '\\')) s++; if (!*s) break; end = s[0] == '\n'; continue; }
      deep += (*s == '{') - (*s == '}');
      end = !deep && (*s == ';' || (*s == '}' && s[1] != ';' && s[1] != ' '));
    }
    if (npieces % 64 == 0) pieces = realloc(pieces, sizeof *pieces * (size_t)(npieces + 64));
    char *t = strndup(from, (size_t)(s - from));
    pieces[npieces++] = (Piece){t, strstr(t, "kernel ") || strstr(t, "vertex ") || strstr(t, "fragment ") || strstr(t, "[[visible]]")};
    from = s;
  }
  starts[nstarts] = npieces;
}
static size_t word_at(const char *s, size_t n, size_t *from) {  // some word or sign, and how long it is
  size_t at = some((uint32_t)n), end;
#define LETTER(c) (((c) >= 'a' && (c) <= 'z') || ((c) >= 'A' && (c) <= 'Z') || ((c) >= '0' && (c) <= '9') || (c) == '_')
  while (at && LETTER(s[at]) && LETTER(s[at - 1])) at--;
  for (end = at + 1; end < n && LETTER(s[at]) && LETTER(s[end]);) end++;
  *from = at;
  return end - at;
}
static void text_round(const World *w) {
  static const char *const words[] = {"(", ")", "{", "}", "[", "]", "[[", "]]", "<", ">", ";", ",", ".", "->", "&", "*", "?", ":", "::", "=", "+=", "-", "~", "!", "&&", "<<", "%", "/", "0", "1", "4", "9", "-1", "4096", "65536", "0x7fffffff", "0xffffffff", "4294967296", "1e38f", "0.0f", "1.5h", "float", "float4",
      "float4x4", "half", "half3", "int", "uint", "uint2", "bool", "bool4", "char", "short", "long", "packed_float3", "struct", "constant", "device", "thread", "threadgroup", "const", "constexpr", "texture2d<float>", "texture2d<float, access::read_write>", "texturecube<half>", "depth2d<float>", "sampler",
      "array<float, 3>", "array<texture2d<float>, 4>", "atomic_uint", "void", "return", "if", "else", "for", "while", "do", "break", "continue", "switch", "case", "default", "buffer(0)", "texture(0)", "position", "color(0)", "attribute(0)", "stage_in", "clip_distance", "thread_position_in_grid", "function_constant(0)", "id(1)", "\n#define X(a, ...) a ## a\n",
      "\n#if 0\n", "\n#endif\n", "X(1, 2)", "discard_fragment()", "sincos", "modf", "select", "as_type<int>", "as_type<uint2>", "sample", "read", "write", "gather", "level(1)", "pack_float_to_unorm4x8", "unpack_unorm4x8_to_float", "transpose", "dot", "clamp", "atomic_fetch_add_explicit", "\"\xc3\xa9\"", "\xff", "'", "\\"};
  int which = (int)some((uint32_t)nstarts), stages = 0;
  size_t room = 1 << 18, n = 0;
  char *s = malloc(room), kept[2000];
  for (int k = starts[which]; k < starts[which + 1]; k++) stages += pieces[k].stage;
  int one = stages ? (int)some((uint32_t)stages) : -1;
  for (int k = starts[which], at = 0; k < starts[which + 1]; k++) if (!pieces[k].stage || at++ == one) n += (size_t)snprintf(s + n, room / 2 - n, "%s", pieces[k].text);
  for (int k = (int)some(5); k--;) {
    size_t from, to, length = word_at(s, n, &from), other = word_at(s, n, &to);
    if (n > room / 2 - 4000 || n < 10) break;
    if (some(2)) { const char *stage = strstr(s, pieces[starts[which]].text) ? strstr(s + n / 2, "(") : NULL; if (stage) { size_t middle = (size_t)(stage - s); from = middle + some((uint32_t)(n - middle)), length = word_at(s + middle, n - middle, &from), from += middle; } }  // mostly in the stage, which stands last
    const char *new = words[some(sizeof words / sizeof *words)];
    size_t more = strlen(new);
    switch (some(7)) {
      case 0: more = 0; break;
      case 1: length = 0; break;
      case 2: if (other < sizeof kept) { memcpy(kept, s + to, other), kept[other] = 0, new = kept, more = other; } break;
      case 3: other = some(200) + 1; if (to + other > n) other = n - to; memcpy(kept, s + to, other), new = kept, more = other, length = 0; break;
      case 4: length = some(60); if (from + length > n) length = n - from; more = 0; break;
      case 5: kept[0] = (char)(1 + some(255)), new = kept, more = 1, length = some(2); break;
      default: break;
    }
    memmove(s + from + more, s + from + length, n - from - length);
    memcpy(s + from, new, more);
    n += more - length;
  }
  s[n] = 0;
  leave(s, n);
  char *why = NULL;
  MtLibrary *l = apxm_compile(s, NULL, 0, &why);
  const MtFunction *f;
  const MtConstant *constants;
  int count = l ? apxm_functions(l, &f) : 0;
  for (const char *c = why; c && *c;) { int whole = apxg_utf8(c, strlen(c)); check(whole > 0, "fuzz: a reason that is not UTF-8: %s", why); c += whole ? whole : 1000; }
  for (int k = 0; k < count && k < 3; k++) {
    char *no = NULL;
    MtValue v[4];
    int given = apxm_constants(l, &constants);
    any_values(v, constants, given);
    GxProgram *p = apxm_program(l, f[k].name, v, (int)some(5), &no);
    if (p) { made_of_text++; run(p, f[k].stage, w); }
    apxg_program_free(p);
    free(no);
  }
  apxm_release(l);
  free(why); free(s);
}

void fuzz(const char *folder, const char *made) {
  static const char *const texts[] = {"tests/metal/more.metal", "swift/fixtures/CheckShaders/Shaders.metal", "swift/fixtures/ShaderStages/Stages.metal", "swift/fixtures/ShaderTextures/Textures.metal", "swift/fixtures/ShaderMaths/Maths.metal", "swift/fixtures/ShaderSamplers/Samplers.metal", "swift/fixtures/ShaderOld/Old.metal", "swift/fixtures/CheckShaderArguments/Arguments.metal"};
  const char *rounds = getenv("FUZZ"), *seconds = getenv("FUZZ_SECONDS"), *first = getenv("FUZZ_SEED");
  uint64_t round = first ? strtoull(first, NULL, 0) : 1, last = round + (rounds ? strtoull(rounds, NULL, 0) : seconds ? 0 : 600);
  const double from = now(), end = seconds ? from + atof(seconds) : 0;
  if (round == last && !seconds) return;
  char path[600];
  size_t n;
  uint8_t *b;
  for (int k = 0; k < 4; k++) { snprintf(path, sizeof path, "%s/cases-%s.bc", folder, (const char *const[]){"O0", "O1", "O2", "Oz"}[k]); if ((b = read_all(path, &n))) seeds_of(b, n, true); free(b); }
  snprintf(path, sizeof path, "%s/wrong.bc", folder);
  static const struct { const char *list; int n; } lists[] = {{"air.visible", 15}, {"air.vertex", 3}, {"air.fragment", 3}, {"air.kernel", 4}};
  if ((b = read_all(path, &n))) for (size_t k = 0; k < sizeof lists / sizeof *lists; k++) for (int j = 0; j < lists[k].n; j++) { size_t size = 0; uint8_t *m = safe_only(b, n, lists[k].list, j, &size); if (m) add_seed(m, size, false); free(m); }
  free(b);
  DIR *d = made ? opendir(made) : NULL;
  struct dirent **sorted = NULL;
  int files = d ? scandir(made, &sorted, NULL, alphasort) : 0;
  for (int k = 0; k < files; k++) { snprintf(path, sizeof path, "%s/%s", made, sorted[k]->d_name); if (strstr(path, ".metallib") && (b = read_all(path, &n))) { seeds_of(b, n, false); free(b); } free(sorted[k]); }
  free(sorted);
  if (d) closedir(d);
  for (size_t k = 0; k < sizeof texts / sizeof *texts; k++) { b = read_all(texts[k], &n); check(b != NULL, "%s is not there", texts[k]); if (b) cut_up((char *)b); free(b); }
  MtLibrary *l = compile("struct V { float4 p [[position]]; }; vertex V full(uint i [[vertex_id]]) { V v; v.p = float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); return v; } fragment float4 white() { return float4(1); }");
  if (!l) return;
  full = program(l, "full"), white = program(l, "white");
  snprintf(input_path, sizeof input_path, "%s/fuzz-input", folder);
  double before = apxg_patience, slowest = 0;
  uint64_t slow = 0, done = 0;
  apxg_patience = 0.3;
  for (; seconds ? now() < end : round != last; round++, done++) {
    state = round * 0x2545f4914f6cdd1du;
    snprintf(path, sizeof path, "%s/fuzz-round", folder);
    FILE *f = fopen(path, "w");
    if (f) { fprintf(f, "FUZZ=1 FUZZ_SEED=%llu\n", (unsigned long long)round); fclose(f); }
    double began = now();
    World *w = world();
    if (some(5) < 3) compiled_round(w); else text_round(w);
    world_end(w);
    double took = now() - began;
    if (took > slowest) slowest = took, slow = round;
    check(took < 60, "fuzz: the round %llu took %.0f s", (unsigned long long)round, took);
  }
  apxg_patience = before;
  printf("fuzz: %llu rounds in %.0f s, %d compiled programs and %d of texts were run, the slowest round %llu took %.1f s\n", (unsigned long long)done, now() - from, taken, made_of_text, (unsigned long long)slow, slowest);
  apxg_forget(full); apxg_forget(white);
  apxg_program_free(full); apxg_program_free(white);
  apxm_release(l);
  for (int k = 0; k < nseeds; k++) free(seeds[k].b);
  for (int k = 0; k < npieces; k++) free(pieces[k].text);
  free(seeds); free(pieces); free(starts);
}
