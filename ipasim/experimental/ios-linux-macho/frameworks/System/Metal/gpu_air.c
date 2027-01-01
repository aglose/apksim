// .metallib files. The container, as our own files show it: "MTLB", then at 24 and 32 the place and the size of the list of functions, and at 72 and 80 those
// of the bitcode. The list has a count and for each function a size and entries: four letters, a size of two bytes, and the contents; NAME, TYPE, OFFT
// (three places, the last in the bitcode), MDSZ (the size there), up to ENDT. Every function has a module of LLVM's of its own.
#include <pthread.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gpu_air.h"
#include "gpu_llvm.h"

// A parameter of a stage, or a part of its result: what the device gives it, or takes.
typedef enum { P_VALUE, P_VARYING, P_ATTRIBUTE, P_BUFFER, P_TEXTURE, P_SAMPLER, P_UNKNOWN } Sort;
typedef struct {
  Sort sort;
  int role, index, count;         // GxRole
  int if_so;                      // the variable that says whether it is there, or -1: [[function_constant(name)]]
  bool is_signed, unused;
  uint8_t interpolation, at;
  char name[48];
} Port;
typedef struct {
  char *name;
  int kind;                       // the number after TYPE: 0 of vertex, 1 of fragment, 2 of compute functions, 4 of visible ones
  const uint8_t *bytes; size_t length;
  LlModule *module;
  int body;                       // which function of the module
  bool read;
  char *why;                      // why it cannot be used
  MtFunction info;
  const char **types; int ntypes;
  MtConstant *constants; int nconstants;
  int *constant_globals;          // the variable of each
  Port *ports, *results; int nports, nresults;
} Entry;
struct AirLibrary {
  int references;
  uint8_t *bytes;
  Entry *entries; int n;
  pthread_mutex_t lock;
  struct Kept { struct Kept *next; uint64_t none; } *kept;
  size_t left;                    // how many bytes the description of a function may still take
  int open[20];                   // the nodes of the structs that are being described
  const char *failed; jmp_buf out;  // while a function is described
};
static uint64_t number(const uint8_t *p, int bytes) { uint64_t v = 0; for (int k = bytes; k--;) v = v << 8 | p[k]; return v; }
static char *say(const char *format, ...) {
  char *s = NULL;
  va_list args;
  va_start(args, format);
  if (vasprintf(&s, format, args) < 0) s = NULL;
  va_end(args);
  char *clean = s ? apxg_message(s) : NULL;  // names of files are in it
  free(s);
  return clean;
}
static void put(char *to, size_t n, const char *from) {  // a name of a file into a place of n bytes, as text that is UTF-8 also where it is cut
  snprintf(to, n, "%s", from);
  for (int k = 0; k < 2; k++) {  // what is not text gets longer, and is cut again
    char *clean = apxg_message(to);
    snprintf(to, n, "%s", clean ? clean : "");
    free(clean);
  }
}
__attribute__((noreturn)) static void stop(AirLibrary *l, const char *why) { l->failed = why; longjmp(l->out, 1); }
static void *keep(AirLibrary *l, size_t n) {
  struct Kept *k = n + 64 <= l->left ? calloc(1, sizeof *k + n) : NULL;
  if (!k) stop(l, "what it says about its arguments is too large");
  l->left -= n + 64;
  k->next = l->kept;
  l->kept = k;
  return k + 1;
}

AirLibrary *apxa_open(const void *from, size_t length, char **why) {
  const uint8_t *b = from;
  if (length < 88 || memcmp(b, "MTLB", 4)) { *why = strdup("this is no compiled library"); return NULL; }
  uint64_t list = number(b + 24, 8), size = number(b + 32, 8), code = number(b + 72, 8), code_size = number(b + 80, 8);
  if (list > length || size > length - list || size < 4 || code > length || code_size > length - code) { *why = strdup("the compiled library is cut off"); return NULL; }
  AirLibrary *l = calloc(1, sizeof *l);
  if (l) l->bytes = malloc(length);
  if (!l || !l->bytes) { free(l); *why = strdup("no memory"); return NULL; }
  l->references = 1;
  pthread_mutex_init(&l->lock, NULL);
  memcpy(l->bytes, b, length);
  const uint8_t *p = l->bytes + list + 4, *end = l->bytes + (size + 4 > length - list ? length : list + 4 + size);  // the size does not count the count
  uint64_t count = number(l->bytes + list, 4);
  if (count <= size / 8) l->entries = calloc(count + 1, sizeof *l->entries);
  for (uint64_t k = 0; l->entries && k < count && end - p >= 8; k++) {
    uint64_t whole = number(p, 4);
    if (whole < 4 || whole > (uint64_t)(end - p)) break;
    Entry e = {.body = -1};
    uint64_t at = 0;
    const uint8_t *q = p + 4, *stop = p + whole;
    p = stop;
    while (stop - q >= 6 && memcmp(q, "ENDT", 4)) {
      uint64_t n = number(q + 4, 2);
      const uint8_t *v = q + 6;
      if (n > (uint64_t)(stop - v)) break;
      if (!memcmp(q, "NAME", 4) && n && !v[n - 1] && !e.name) e.name = apxg_message((const char *)v);
      if (!memcmp(q, "TYPE", 4) && n == 1) e.kind = v[0];
      if (!memcmp(q, "OFFT", 4) && n >= 24) at = number(v + 16, 8);
      if (!memcmp(q, "MDSZ", 4) && n >= 8) e.length = number(v, 8);
      q = v + n;
    }
    if (!e.name) continue;
    if (at > code_size || e.length > code_size - at) e.length = 0;
    e.bytes = l->bytes + code + at;
    l->entries[l->n++] = e;
  }
  return l;
}
void apxa_retain(AirLibrary *l) { __atomic_fetch_add(&l->references, 1, __ATOMIC_RELAXED); }
void apxa_release(AirLibrary *l) {
  if (!l || __atomic_sub_fetch(&l->references, 1, __ATOMIC_ACQ_REL)) return;
  for (int k = 0; k < l->n; k++) { apxl_close(l->entries[k].module); free(l->entries[k].name); free(l->entries[k].why); }
  for (struct Kept *k = l->kept, *next; k; k = next) next = k->next, free(k);
  free(l->entries); free(l->bytes);
  pthread_mutex_destroy(&l->lock);
  free(l);
}
int apxa_functions(const AirLibrary *l) { return l->n; }
const char *apxa_name(const AirLibrary *l, int k) { return l->entries[k].name; }

// ---- What a function is ----
static const char *text(const LlModule *m, int id) { const char *s = id < 0 ? NULL : apxl_string(m, id); return s ? s : ""; }
// In a list such as {i32 0, "air.visible_input", "air.arg_type_name", "float2", "air.arg_name", "position"}: what follows a word.
static int behind(const LlModule *m, const int *parts, int n, const char *word) { for (int k = 0; k + 1 < n; k++) if (!strcmp(text(m, parts[k]), word)) return parts[k + 1]; return -1; }
static int number_at(const LlModule *m, const int *parts, int n, int k, int other) { int64_t v; return k >= 0 && k < n && apxl_integer(m, parts[k], &v) ? (int)v : other; }
static int place_of(const LlModule *m, const int *parts, int n, const char *word) { for (int k = 0; k < n; k++) if (!strcmp(text(m, parts[k]), word)) return k; return -1; }

// Types by their names: "uint", "packed_float3", "half4x4", "texture2d<float, sample>", "array<sampler, 3>". They are only told on (reflection).
static MtType *made(AirLibrary *l, MtType want) { MtType *t = keep(l, sizeof *t); *t = want; return t; }
enum { MOST_SIZE = 1 << 30 };
static uint32_t many(AirLibrary *l, uint64_t size, uint64_t count) {
  if (count > UINT32_MAX || size * count > MOST_SIZE) stop(l, "it has a type that is too large");
  return (uint32_t)(size * count);
}
static MtType *named(AirLibrary *l, const char *s) {
  static const struct { const char *name; MtKind kind; uint8_t size; } scalars[] = {{"bool", MT_BOOL, 1}, {"char", MT_CHAR, 1}, {"uchar", MT_UCHAR, 1}, {"short", MT_SHORT, 2}, {"ushort", MT_USHORT, 2}, {"int", MT_INT, 4},
      {"uint", MT_UINT, 4}, {"long", MT_LONG, 8}, {"ulong", MT_ULONG, 8}, {"half", MT_HALF, 2}, {"float", MT_FLOAT, 4}};
  static const struct { const char *name; uint8_t dims; bool depth; } textures[] = {
      {"texture1d", GX_1D, 0}, {"texture1d_array", GX_1D_ARRAY, 0}, {"texture2d", GX_2D, 0}, {"texture2d_array", GX_2D_ARRAY, 0}, {"texture3d", GX_3D, 0}, {"texturecube", GX_CUBE, 0},
      {"texturecube_array", GX_CUBE_ARRAY, 0}, {"texture2d_ms", GX_2D_MS, 0}, {"texture2d_ms_array", GX_2D_MS_ARRAY, 0}, {"texture_buffer", GX_BUFFER, 0}, {"depth2d", GX_2D, 1},
      {"depth2d_array", GX_2D_ARRAY, 1}, {"depthcube", GX_CUBE, 1}, {"depthcube_array", GX_CUBE_ARRAY, 1}, {"depth2d_ms", GX_2D_MS, 1}, {"depth2d_ms_array", GX_2D_MS_ARRAY, 1}};
  bool packed = !strncmp(s, "packed_", 7);
  const char *w = packed ? s + 7 : s, *open = strchr(s, '<');
  size_t letters = strspn(w, "abcdefghijklmnopqrstuvwxyz");
  if (!strcmp(s, "sampler")) return made(l, (MtType){.kind = MT_SAMPLER, .size = 8, .align = 8});
  for (size_t k = 0; k < sizeof scalars / sizeof *scalars; k++) if (strlen(scalars[k].name) == letters && !strncmp(w, scalars[k].name, letters)) {
    MtType *one = made(l, (MtType){.kind = scalars[k].kind, .size = scalars[k].size, .align = scalars[k].size});
    const char *n = w + letters;
    if (!*n) return one;
    if (n[0] < '2' || n[0] > '4' || (n[1] && (n[1] != 'x' || n[2] < '2' || n[2] > '4' || n[3]))) break;
    uint32_t rows = (uint32_t)(n[n[1] ? 2 : 0] - '0'), size = one->size * (packed || rows != 3 ? rows : 4);
    MtType *v = made(l, (MtType){.kind = MT_VECTOR, .n = (uint8_t)rows, .packed = packed, .of = one, .size = size, .align = packed ? one->align : size});
    return n[1] ? made(l, (MtType){.kind = MT_MATRIX, .n = (uint8_t)(n[0] - '0'), .rows = (uint8_t)rows, .of = v, .size = size * (uint32_t)(n[0] - '0'), .align = v->align}) : v;
  }
  const char *comma = open ? strrchr(s, ',') : NULL;
  if (comma && comma - open < 90) {
    char inner[96];
    snprintf(inner, sizeof inner, "%.*s", (int)(comma - open - 1), open + 1);
    const char *last = comma + 1 + strspn(comma + 1, " ");
    if (!strncmp(s, "array<", 6)) {
      unsigned long count = strtoul(last, NULL, 10);
      MtType *of = named(l, inner);
      return made(l, (MtType){.kind = MT_ARRAY, .size = many(l, of->size, count), .count = (uint32_t)count, .of = of, .align = of->align});
    }
    for (size_t k = 0; k < sizeof textures / sizeof *textures; k++) if (strlen(textures[k].name) == (size_t)(open - s) && !strncmp(s, textures[k].name, (size_t)(open - s)))
      return made(l, (MtType){.kind = MT_TEXTURE, .of = named(l, inner), .dims = textures[k].dims, .depth = textures[k].depth, .size = 8, .align = 8, .multisample = textures[k].dims == GX_2D_MS || textures[k].dims == GX_2D_MS_ARRAY,
                             .access = !strncmp(last, "read_write", 10) ? 3 : !strncmp(last, "write", 5) ? 2 : !strncmp(last, "read", 4) ? 1 : 0});
  }
  MtType *t = made(l, (MtType){.kind = MT_STRUCT, .size = 1, .align = 1});  // whose parts nobody told
  put(t->name, sizeof t->name, s);
  return t;
}
static MtType *pointer_to(AirLibrary *l, MtType *of, int space, bool constant) {
  if (constant) { of = made(l, *of); of->constant = true; }
  return made(l, (MtType){.kind = MT_POINTER, .of = of, .space = (uint8_t)(space < 0 ? 0 : space), .size = 8, .align = 8});
}
static MtMember argument(AirLibrary *l, const LlModule *m, const int *parts, int n, int space, int depth);
// The members of a struct: place, size and length of each, its type and its name; before them what it is made of, and behind them what it is as an argument.
static MtType *structure(AirLibrary *l, const LlModule *m, int node, const char *name, int depth) {
  const int *p = NULL, *q = NULL;
  int n = apxl_node(m, node, &p);
  for (int k = 0; k < depth && k < 20; k++) if (l->open[k] == node) stop(l, "it has a type within itself");
  if (depth < 20) l->open[depth] = node;
  MtType *t = made(l, (MtType){.kind = MT_STRUCT, .size = 0, .align = 1});
  put(t->name, sizeof t->name, name);
  t->members = keep(l, sizeof *t->members * (size_t)(n > 0 ? n / 5 + 1 : 1));
  for (int k = 0; k + 4 < n && depth < 16;) {
    MtType *of = NULL;
    int inner = -1;
    if (!strcmp(text(m, p[k]), "air.struct_type_info")) inner = p[k + 1], k += 2;
    if (k + 4 >= n) break;
    int offset = number_at(m, p, n, k, -1), size = number_at(m, p, n, k + 1, 0), count = number_at(m, p, n, k + 2, 0);
    const char *type = text(m, p[k + 3]);
    if (offset < 0) break;
    if (offset > MOST_SIZE || size > MOST_SIZE) stop(l, "it has a type that is too large");
    MtMember *w = &t->members[t->nmembers++];
    *w = (MtMember){.offset = (uint32_t)offset, .index = -1};
    of = inner >= 0 ? structure(l, m, inner, type, depth + 1) : named(l, type);
    if (of->kind == MT_STRUCT && size > 0) of->size = (uint32_t)size;
    w->type = count > 0 ? made(l, (MtType){.kind = MT_ARRAY, .count = (uint32_t)count, .of = of, .size = many(l, of->size, (uint64_t)count), .align = of->align}) : of;
    const char *own = text(m, p[k + 4]);
    k += 5;
    if (k + 1 < n && !strcmp(text(m, p[k]), "air.indirect_argument")) {
      int have = apxl_node(m, p[k + 1], &q), at = have > 0 ? place_of(m, q, have, "air.location_index") : -1;
      if (have > 1 && strcmp(text(m, q[1]), "air.indirect_constant")) { MtMember a = argument(l, m, q, have, 1, depth + 1);  /* GUESS: older ones do not say whether it is device or constant memory */  if (a.type) w->type = a.type; }
      snprintf(w->role, sizeof w->role, "id");
      w->index = number_at(m, q, have, at + 1, -1);
      k += 2;
    }
    put(w->name, sizeof w->name, own);
    if (w->type->align > t->align) t->align = w->type->align;
    uint32_t end = w->offset + w->type->size;
    if (end > t->size) t->size = (end + t->align - 1) / t->align * t->align;
  }
  if (!strcmp(name, "metal::_atomic") && t->nmembers == 1) return made(l, (MtType){.kind = MT_ATOMIC, .of = t->members[0].type, .size = t->members[0].type->size, .align = t->members[0].type->align});
  return t;
}
static MtMember argument(AirLibrary *l, const LlModule *m, const int *parts, int n, int space, int depth) {  // a buffer, texture or sampler; type NULL: none
  MtMember w = {.index = -1};
  int kind = 1, at;
  while (kind < n && !strcmp(text(m, parts[kind]), "air.function_constant")) kind += 2;
  const char *what = kind < n ? text(m, parts[kind]) : "", *type = text(m, behind(m, parts, n, "air.arg_type_name"));
  put(w.name, sizeof w.name, text(m, behind(m, parts, n, "air.arg_name")));
  if ((at = place_of(m, parts, n, "air.location_index")) < 0) return w;
  w.index = number_at(m, parts, n, at + 1, 0);
  if (!strcmp(what, "air.texture") || !strcmp(what, "air.sampler")) {
    bool texture = what[4] == 't';
    w.type = named(l, texture ? type : strncmp(type, "array<", 6) ? "sampler" : type);
    snprintf(w.role, sizeof w.role, "%s", texture ? "texture" : "sampler");
  } else if (!strcmp(what, "air.buffer") || !strcmp(what, "air.indirect_buffer")) {
    if ((at = place_of(m, parts, n, "air.address_space")) >= 0) space = number_at(m, parts, n, at + 1, space);  // older ones do not say it
    int info = behind(m, parts, n, "air.struct_type_info");
    MtType *of = info >= 0 ? structure(l, m, info, type, depth) : named(l, type);
    if (of->kind == MT_STRUCT) of->size = (uint32_t)number_at(m, parts, n, place_of(m, parts, n, "air.arg_type_size") + 1, (int)of->size), of->align = (uint32_t)number_at(m, parts, n, place_of(m, parts, n, "air.arg_type_align_size") + 1, (int)of->align);
    if (of->size > MOST_SIZE) stop(l, "it has a type that is too large");
    if (!of->align || of->align > 4096 || of->align & (of->align - 1)) of->align = 1;
    w.type = pointer_to(l, of, space, place_of(m, parts, n, "air.read") >= 0);
    snprintf(w.role, sizeof w.role, space == 3 ? "threadgroup" : "buffer");
  }
  return w;
}

// ---- Stages ----
static const struct { const char *list; int stage; } stages[] = {{"air.visible", AIR_VISIBLE}, {"air.vertex", 1}, {"air.fragment", 2}, {"air.kernel", 3}};
// What a stage is given. The names are those of the language's attributes, seen in ShaderStages but for the ones with a GUESS.
static const struct { const char *name; int stage; GxRole role; int index; } given[] = {
    {"air.vertex_id", 1, GX_IN_VERTEX_ID, 0}, {"air.instance_id", 1, GX_IN_INSTANCE_ID, 0}, {"air.base_vertex", 1, GX_IN_BASE_VERTEX, 0}, {"air.base_instance", 1, GX_IN_BASE_INSTANCE, 0},
    {"air.position", 2, GX_IN_POSITION, 0}, {"air.front_facing", 2, GX_IN_FRONT_FACING, 0}, {"air.point_coord", 2, GX_IN_POINT_COORD, 0}, {"air.sample_id", 2, GX_IN_SAMPLE_ID, 0},
    {"air.sample_mask_in", 2, GX_IN_SAMPLE_MASK, 0}, {"air.primitive_id", 2, GX_IN_PRIMITIVE_ID, 0}, {"air.render_target", 2, GX_IN_COLOR, -1},
    {"air.render_target_array_index", 2, GX_IN_LAYER, 0} /* GUESS */, {"air.viewport_array_index", 2, GX_IN_VIEWPORT, 0} /* GUESS */,
    {"air.thread_position_in_grid", 3, GX_IN_THREAD_POSITION, 0}, {"air.thread_position_in_threadgroup", 3, GX_IN_THREAD_IN_GROUP, 0}, {"air.thread_index_in_threadgroup", 3, GX_IN_THREAD_INDEX, 0},
    {"air.threadgroup_position_in_grid", 3, GX_IN_GROUP_POSITION, 0}, {"air.threads_per_grid", 3, GX_IN_GRID_SIZE, 0}, {"air.threads_per_threadgroup", 3, GX_IN_GROUP_SIZE, 1},
    {"air.dispatch_threads_per_threadgroup", 3, GX_IN_GROUP_SIZE, 0} /* GUESS */, {"air.threadgroups_per_grid", 3, GX_IN_GROUP_COUNT, 0}};
static const struct { const char *name; int stage; GxRole role; } gives[] = {{"air.position", 1, GX_OUT_POSITION}, {"air.point_size", 1, GX_OUT_POINT_SIZE}, {"air.clip_distance", 1, GX_OUT_CLIP}, {"air.vertex_output", 1, GX_OUT_VARYING},
    {"air.render_target_array_index", 1, GX_OUT_LAYER}, {"air.viewport_array_index", 1, GX_OUT_VIEWPORT}, {"air.render_target", 2, GX_OUT_COLOR}, {"air.depth", 2, GX_OUT_DEPTH}, {"air.stencil", 2, GX_OUT_STENCIL},
    {"air.sample_mask", 2, GX_OUT_SAMPLE_MASK}};
static bool signed_name(const char *type) { return !strncmp(type, "int", 3) || !strncmp(type, "short", 5) || !strncmp(type, "char", 4) || !strncmp(type, "long", 4); }
static void varying_name(char out[48], const char *s) {  // "user(tint)", or "generated(5placeDv2_f)": the length of a name, the name, and its type
  const char *open = strchr(s, '(');
  const char *from = open ? open + 1 : s;
  char *end = NULL;
  unsigned long n = open && !strncmp(s, "generated", 9) ? strtoul(from, &end, 10) : 0;
  if (n && n <= strlen(end)) from = end; else n = strcspn(from, ")");
  char cut[48];
  snprintf(cut, sizeof cut, "%.*s", (int)(n > 47 ? 47 : n), from);
  put(out, 48, cut);
}
static Port port(const LlModule *m, const int *parts, int n, int k, int stage, bool out) {  // from part k on
  Port o = {.sort = P_UNKNOWN, .role = -1, .if_so = -1, .count = 1};
  const int *one = NULL;
  for (; k + 1 < n && !strcmp(text(m, parts[k]), "air.function_constant"); k += 2) if (apxl_node(m, parts[k + 1], &one) > 0) o.if_so = apxl_global_of(m, one[0]);
  const char *what = k < n ? text(m, parts[k]) : "";
  put(o.name, sizeof o.name, what);
  o.unused = place_of(m, parts, n, "air.arg_unused") >= 0;
  o.is_signed = signed_name(text(m, behind(m, parts, n, "air.arg_type_name")));
  int at = place_of(m, parts, n, "air.location_index");
  if (at >= 0) o.index = number_at(m, parts, n, at + 1, 0), o.count = number_at(m, parts, n, at + 2, 1);
  if (out) {
    for (size_t q = 0; q < sizeof gives / sizeof *gives; q++) if (gives[q].stage == stage && !strcmp(gives[q].name, what)) o.sort = P_VALUE, o.role = gives[q].role;
    if (o.role == GX_OUT_VARYING) varying_name(o.name, k + 1 < n ? text(m, parts[k + 1]) : "");
    if (o.role == GX_OUT_COLOR) { o.index = number_at(m, parts, n, k + 1, 0); if (number_at(m, parts, n, k + 2, 0)) o.index = 8; }  // the second colour of blending with two
    return o;
  }
  for (size_t q = 0; q < sizeof given / sizeof *given; q++) if (given[q].stage == stage && !strcmp(given[q].name, what)) o.sort = P_VALUE, o.role = given[q].role, o.index = given[q].index < 0 ? number_at(m, parts, n, k + 1, 0) : given[q].index;
  if (!strcmp(what, "air.vertex_input") && stage == 1) o.sort = P_ATTRIBUTE, o.role = GX_IN_ATTRIBUTE;
  if (!strcmp(what, "air.buffer") || !strcmp(what, "air.indirect_buffer")) o.sort = P_BUFFER, o.role = GX_IN_BUFFER;
  if (!strcmp(what, "air.texture")) o.sort = P_TEXTURE, o.role = GX_IN_TEXTURE;
  if (!strcmp(what, "air.sampler")) o.sort = P_SAMPLER, o.role = GX_IN_SAMPLER;
  if (!strcmp(what, "air.fragment_input") && stage == 2) {
    o.sort = P_VARYING, o.role = GX_IN_VARYING;
    varying_name(o.name, k + 1 < n ? text(m, parts[k + 1]) : "");
    o.interpolation = place_of(m, parts, n, "air.flat") >= 0 ? GX_FLAT : place_of(m, parts, n, "air.no_perspective") >= 0 ? GX_LINEAR : GX_PERSPECTIVE;
    o.at = place_of(m, parts, n, "air.centroid") >= 0 ? 1 : place_of(m, parts, n, "air.sample") >= 0 ? 2 : 0;
  }
  return o;
}
static void describe(AirLibrary *l, Entry *e, const int *parts, int n) {  // a vertex, fragment or compute function: {function, what it gives, what it takes, more}
  LlModule *m = e->module;
  const int *list = NULL, *one = NULL;
  int have = apxl_node(m, parts[1], &list);
  MtFunction *f = &e->info;
  e->results = keep(l, sizeof *e->results * (size_t)(have > 0 ? have : 1));
  for (int k = 0; k < have; k++) { int q = apxl_node(m, list[k], &one); e->results[e->nresults++] = port(m, one, q, 0, f->stage, true); }
  have = apxl_node(m, parts[2], &list);
  if (have < 0) have = 0;
  e->ports = keep(l, sizeof *e->ports * (size_t)(have + 1));
  f->arguments = keep(l, sizeof *f->arguments * (size_t)(have + 1)), f->inputs = keep(l, sizeof *f->inputs * (size_t)(have + 1));
  for (int k = 0; k < have; k++) {
    int q = apxl_node(m, list[k], &one), which = number_at(m, one, q, 0, -1);
    if (which != k) { e->why = strdup("its arguments are not in order"); return; }
    Port *p = &e->ports[e->nports++];
    *p = port(m, one, q, 1, f->stage, false);
    int space = k < apxl_parameters(m, e->body) ? apxl_space(m, e->body, k) : -1;
    if (p->sort == P_BUFFER || p->sort == P_TEXTURE || p->sort == P_SAMPLER) {
      MtMember a = argument(l, m, one, q, space, 0);
      if (a.type) f->arguments[f->narguments++] = a;
      if (p->sort == P_BUFFER && space == 3) p->role = GX_IN_THREADGROUP;
    }
    if (p->sort == P_ATTRIBUTE) {
      MtMember *a = &f->inputs[f->ninputs++];
      *a = (MtMember){.type = named(l, text(m, behind(m, one, q, "air.arg_type_name"))), .index = p->index, .role = "attribute"};
      put(a->name, sizeof a->name, text(m, behind(m, one, q, "air.arg_name")));
    }
  }
  for (int k = 3; k < n; k++) {
    int q = apxl_node(m, parts[k], &one);
    const char *what = q > 0 ? text(m, one[0]) : text(m, parts[k]);
    if (!strcmp(what, "early_fragment_tests")) f->early = true;
    else if (!strcmp(what, "air.max_work_group_size")) f->total_threads = (uint32_t)number_at(m, one, q, 1, 0);
    else if (!e->why) e->why = say("it asks for %s", *what ? what : "something that is not known");
  }
}
static Entry *entry(AirLibrary *l, const char *name) {  // with the lock
  Entry *e = NULL;
  for (int k = 0; k < l->n && !e; k++) if (!strcmp(l->entries[k].name, name)) e = &l->entries[k];
  if (!e || e->read) return e;
  e->read = true;
  put(e->info.name, sizeof e->info.name, name);
  e->module = e->length ? apxl_open(e->bytes, e->length, 0, &e->why) : NULL;
  if (!e->module) { if (!e->why) e->why = strdup("it has no code"); return e; }
  LlModule *m = e->module;
  const int *nodes = NULL, *parts = NULL, *inputs = NULL, *one = NULL;
  l->left = 32 << 20;
  if (setjmp(l->out)) { free(e->why); e->why = say("%s", l->failed); return e; }
  for (size_t s = 0; s < sizeof stages / sizeof *stages; s++) {
    int n = apxl_named(m, stages[s].list, &nodes);
    for (int k = 0; k < n && !e->info.stage; k++) {
      int have = apxl_node(m, nodes[k], &parts);
      const char *f = have >= 3 ? apxl_function_of(m, parts[0]) : NULL;
      for (int q = 0; f && q < apxl_functions(m); q++) { bool own; if (!strcmp(apxl_function(m, q, &own), f) && own) e->body = q; }
      if (e->body < 0) continue;
      e->info.stage = stages[s].stage;
      if (e->info.stage != AIR_VISIBLE) { describe(l, e, parts, have); continue; }
      e->ntypes = apxl_node(m, parts[2], &inputs);
      if (e->ntypes < 0) e->ntypes = 0;
      e->types = keep(l, sizeof *e->types * (size_t)(e->ntypes + 1));
      for (int q = 0; q < e->ntypes; q++) { int w = apxl_node(m, inputs[q], &one); e->types[q] = text(m, w > 0 ? behind(m, one, w, "air.arg_type_name") : -1); }
    }
  }
  int n = apxl_named(m, "air.function_constants", &nodes);  // {variable, type, name, number, whether it has to be given}
  e->constants = keep(l, sizeof *e->constants * (size_t)(n + 1)), e->constant_globals = keep(l, sizeof *e->constant_globals * (size_t)(n + 1));
  for (int k = 0; k < n; k++) {
    int have = apxl_node(m, nodes[k], &parts), g = have >= 5 ? apxl_global_of(m, parts[0]) : -1;
    if (g < 0) continue;
    MtConstant *c = &e->constants[e->nconstants];
    c->type = named(l, text(m, parts[1])), c->index = number_at(m, parts, have, 3, -1), c->required = number_at(m, parts, have, 4, 0) != 0;
    put(c->name, sizeof c->name, text(m, parts[2]));
    e->constant_globals[e->nconstants++] = g;
  }
  if (!e->info.stage && !e->why) e->why = strdup("it is of a kind that is not known");
  return e;
}
const MtFunction *apxa_function(AirLibrary *l, const char *name, char **why) {
  pthread_mutex_lock(&l->lock);
  Entry *e = entry(l, name);
  pthread_mutex_unlock(&l->lock);
  if (e && !e->why) return &e->info;
  if (why) *why = strdup(e ? e->why : "there is no such function");
  return NULL;
}
int apxa_arguments(AirLibrary *l, const char *name, const char *const **types) {
  const MtFunction *f = apxa_function(l, name, NULL);
  if (!f) return -1;
  Entry *e = (Entry *)((char *)f - offsetof(Entry, info));
  *types = e->types;
  return e->ntypes;
}
int apxa_constants(AirLibrary *l, const char *name, const MtConstant **out) {
  const MtFunction *f = apxa_function(l, name, NULL);
  if (!f) return 0;
  Entry *e = (Entry *)((char *)f - offsetof(Entry, info));
  *out = e->constants;
  return e->nconstants;
}

// ---- What a function calls ----
// The names are those of the language's own library: air.[fast_]NAME, then the types, "v3f32" for float3; an f, s or u stands before one where it matters.
// air.fast_sin.f32, air.clamp.s.i32, air.convert.f.f32.s.i32
typedef struct { char name[96]; char parts[6][16]; int n; } Name;
static Name name_of(const char *s) {
  Name o = {.n = 0};
  s += 4;
  if (!strncmp(s, "fast_", 5)) s += 5;
  size_t n = strcspn(s, ".");
  snprintf(o.name, sizeof o.name, "%.*s", (int)(n > 90 ? 90 : n), s);
  for (s += n; *s == '.' && o.n < 6; s += n) { n = strcspn(++s, "."); snprintf(o.parts[o.n++], sizeof o.parts[0], "%.*s", (int)(n > 15 ? 15 : n), s); }
  return o;
}
static int add(GxProgram *p, int op, int a, int b, int i) { int d = apxg_slots(p, op == GX_ZEXT64 || op == GX_SEXT64 || op == GX_F2L || op == GX_F2UL ? 2 : 1); apxg_emit(p, (GxInst){.op = (uint16_t)op, .d = d, .a = a, .b = b, .i = i}); return d; }
static bool real(LlScalar s) { return s.kind == LL_FLOAT || s.kind == LL_HALF; }
static int cut(GxProgram *p, int r, int bits) { return bits >= 32 ? r : add(p, GX_IAND, r, apxg_constant(p, (1u << bits) - 1), 0); }        // as gpu_llvm.c keeps it
static int extended(GxProgram *p, int r, int bits) { return bits == 8 ? add(p, GX_SEXT8, r, 0, 0) : bits == 16 ? add(p, GX_SEXT16, r, 0, 0) : r; }  // as gpu_msl.c keeps it
typedef struct { char *why; int stage; const Entry *entry; bool *defined; int64_t steps; } Work;  // steps: how many instructions it may still look at for a constant
static bool refuse(LlCall *c, const char *format, const char *what) { Work *w = c->context; if (!w->why) w->why = say(format, what); return false; }
static bool converts(LlCall *c, const Name *n) {  // convert.TO.TYPE.FROM.TYPE
  if (n->n < 4 || c->nargs != c->nresult) return false;
  char to = n->parts[0][0], from = n->parts[2][0];
  for (int k = 0; k < c->nargs; k++) {
    GxProgram *p = c->program;
    int a = c->args[k], bits = c->arg_types[k].bits, want = c->result_types[k].bits;
    if (real(c->arg_types[k])) {
      if (real(c->result_types[k])) c->result[k] = a;
      else if (want > 32) c->result[k] = add(p, to == 's' ? GX_F2L : GX_F2UL, a, 0, 0);
      else c->result[k] = cut(p, add(p, to == 's' ? GX_F2S : GX_F2U, a, 0, want == 1 ? 32 : want), want);
      if (!real(c->result_types[k]) && want == 1) c->result[k] = add(p, GX_FNE, a, apxg_constant(p, 0), 0);
    } else if (real(c->result_types[k])) c->result[k] = bits > 32 ? add(p, from == 's' ? GX_L2F : GX_UL2F, a, 0, 0) : add(p, from == 's' ? GX_S2F : GX_U2F, from == 's' ? extended(p, a, bits) : a, 0, 0);
    else if (want > 32) c->result[k] = bits > 32 ? a : add(p, from == 's' ? GX_SEXT64 : GX_ZEXT64, from == 's' ? extended(p, a, bits) : a, 0, 0);
    else c->result[k] = cut(p, bits > 32 ? add(p, GX_TRUNC64, a, 0, 0) : from == 's' ? extended(p, a, bits) : a, want);
  }
  return true;
}
static bool is_zero(const GxProgram *p, int slot) { uint32_t b; return apxg_known(p, slot, &b) && !b; }
static bool constant64(Work *w, const GxProgram *p, int slot, int before, int deep, uint64_t *out) {  // what apxg_constant64 made, and sums with it
  for (int k = before - 1; k >= 0 && deep < 32 && w->steps > 0; k--) {
    w->steps--;
    const GxInst *i = &p->insts[k];
    if (i->d != slot || i->op == GX_JUMP || i->op == GX_BRANCH || i->op == GX_BARRIER || i->op == GX_RETURN) continue;
    uint32_t low;
    uint64_t a, b;
    if (i->op == GX_ZEXT64 || i->op == GX_SEXT64) { if (!apxg_known(p, i->a, &low)) return false; *out = i->op == GX_ZEXT64 ? low : (uint64_t)(int64_t)(int32_t)low; return true; }
    if (i->op == GX_LMOV) return constant64(w, p, i->a, k, deep + 1, out);
    if ((i->op != GX_LOR && i->op != GX_LSHL && i->op != GX_LADD) || !constant64(w, p, i->a, k, deep + 1, &a) || !constant64(w, p, i->b, k, deep + 1, &b)) return false;
    *out = i->op == GX_LOR ? a | b : i->op == GX_LADD ? a + b : a << (b & 63);
    return true;
  }
  return false;
}
// A sampler of the shader's own is a constant of 64 bits. What they say is learnt from samplers of which each has one property set:
// swift/fixtures/ShaderSamplers and ShaderBorders. Three bits for the way of each coordinate outside of the picture, two each for the filters, one
// for coordinates in pixels, four for the comparison, four for the anisotropy less one, two halves for the levels, two bits for the border.
static bool sampler_of(uint64_t bits, GxSampler *s) {
  static const uint8_t wraps[] = {4, 0, 2, 3}, compares[] = {0, 1, 3, 4, 6, 2, 5, 7, 0};
#define BITS(from, n) (uint32_t)(bits >> (from) & ((1u << (n)) - 1))
  if (BITS(58, 6) != 0x20 || BITS(56, 2) > 2 || BITS(16, 4) < 1 || BITS(16, 4) > 8 || BITS(9, 2) > 1 || BITS(11, 2) > 1 || BITS(13, 2) > 2) return false;
  *s = (GxSampler){.mag = BITS(9, 2) & 1, .min = BITS(11, 2) & 1, .mip = BITS(13, 2) & 3, .pixels = BITS(15, 1), .compare = compares[BITS(16, 4)], .border = BITS(56, 2) & 3,
                   .lod_min = apxg_half_to_float((uint16_t)BITS(24, 16)), .lod_max = apxg_half_to_float((uint16_t)BITS(40, 16))};
  for (int k = 0; k < 3; k++) {
    if (BITS(3 * k, 3) > 3) return false;
    s->wrap[k] = BITS(3 * k, 3) || !s->border ? wraps[BITS(3 * k, 3)] : 5;
  }
  return true;
}
static void samplers(LlModule *m, GxProgram *p) {  // every one that the module lists gets a column with its handle
  const int *nodes, *parts;
  int n = apxl_named(m, "air.sampler_states", &nodes);
  for (int k = 0; k < n; k++) {
    int g = apxl_node(m, nodes[k], &parts) >= 2 ? apxl_global_of(m, parts[1]) : -1;
    uint64_t bits;
    GxSampler s;
    if (g < 0 || !apxl_initial(m, g, &bits) || !sampler_of(bits, &s)) continue;  // who uses it hears of it
    int d = apxg_slots(p, 2);
    apxg_bind(p, GX_IN_SAMPLER_CONSTANT, (uint32_t)apxg_sampler(p, s), 0, GX_UINT, d);
    apxl_column(m, g, d);
  }
}
static int sampler(LlCall *c, int slot) {  // the column of its handle, or -1
  uint64_t at, bits = 0;
  Work *w = c->context;
  for (int k = 0; k < c->program->nbindings && k < 256; k++) if (c->program->bindings[k].slot == slot) return slot;  // an argument, which nothing computes
  if (!constant64(w, c->program, slot, c->program->ninsts, 0, &at)) return w->steps > 0 ? slot : (refuse(c, "too many samplers in %s", c->name), -1);
  if (apxg_reachable((uintptr_t)at, 8)) memcpy(&bits, (const void *)(uintptr_t)at, 8);
  char what[60];
  snprintf(what, sizeof what, "%#llx", (unsigned long long)bits);
  refuse(c, "a sampler with the properties %s", what);
  return -1;
}
// The calls of textures, one form for all kinds, as ShaderTextures shows (what a kind has not is left out; a cube takes no offset, and as places the
// face first and then the element of an array):
//   sample_KIND(texture, sampler, 1 of depths, where, element, value to compare with, true, offset, whether a level is given, level or bias, least level, 0)
//   sample_KIND_grad(texture, sampler, 1 of depths, where, element, value, along x, along y, least level, true, offset, 0)
//   gather_KIND(texture, sampler, 1 of depths, where, element, value, true, offset, component but of depths, 0)
//   read_KIND(texture, 1 of depths, where, element, level or sample, access)      write_KIND(texture, where, element, colour, level, access)
//   get_width_KIND(texture, level)
// What was compiled for systems before iOS 13 has no least level, and gives the pixel alone, without the flag that says whether it is in memory (ShaderOld11).
// Those of the fixtures are cubes, arrays of 2D and depths; for arrays of cubes, of 1D and of samples the same form is a GUESS.
typedef struct { LlCall *c; int at; bool bad; } Read;
static int next(Read *r, LlKind kind) {
  const LlCall *c = r->c;
  if (r->at >= c->nargs || (c->arg_types[r->at].kind == LL_HALF ? LL_FLOAT : c->arg_types[r->at].kind) != kind || (kind == LL_INT && c->arg_types[r->at].bits > 32)) { r->bad = true; return 0; }
  return c->args[r->at++];
}
static uint32_t fixed(Read *r, LlKind kind) { uint32_t v = 0; int slot = next(r, kind); if (!r->bad && !apxg_known(r->c->program, slot, &v)) r->bad = true; return v; }
static void shift(Read *r, GxTexOp *o, int n) {  // the offset, when it is one
  int by[3] = {0};
  bool none = true;
  (void)fixed(r, LL_INT);  // UNDOCUMENTED: true but for 1D, where there is no offset in the language
  for (int k = 0; k < n; k++) { by[k] = next(r, LL_INT); none &= !r->bad && is_zero(r->c->program, by[k]); }
  for (int k = 0; k < n && !none; k++) o->offset[k] = by[k];
}
static bool textures(LlCall *c) {
  static const struct { const char *name; uint8_t dims; bool depth, array, ms, cube, buffer; } kinds[] = {{"texture_1d", 1}, {"texture_1d_array", 1, 0, 1}, {"texture_2d", 2}, {"texture_2d_array", 2, 0, 1}, {"texture_3d", 3},
      {"texture_cube", 3, 0, 0, 0, 1}, {"texture_cube_array", 3, 0, 1, 0, 1}, {"texture_2d_ms", 2, 0, 0, 1}, {"texture_2d_ms_array", 2, 0, 1, 1}, {"texture_buffer_1d", 1, 0, 0, 0, 0, 1}, {"depth_2d", 2, 1}, {"depth_2d_array", 2, 1, 1},
      {"depth_cube", 3, 1, 0, 0, 1}, {"depth_cube_array", 3, 1, 1, 0, 1}, {"depth_2d_ms", 2, 1, 0, 1}, {"depth_2d_ms_array", 2, 1, 1, 1}};
  static const struct { const char *name; int kind; } verbs[] = {{"sample_compare_", GX_TEX_COMPARE}, {"sample_", GX_TEX_SAMPLE}, {"gather_compare_", GX_TEX_GATHER_COMPARE}, {"gather_", GX_TEX_GATHER}, {"read_", GX_TEX_READ}, {"write_", GX_TEX_WRITE},
      {"get_width_", GX_TEX_SIZE}, {"get_height_", GX_TEX_SIZE}, {"get_depth_", GX_TEX_SIZE}, {"get_array_size_", GX_TEX_SIZE}, {"get_num_mip_levels_", GX_TEX_SIZE}, {"get_num_samples_", GX_TEX_SIZE}};
  const char *s = c->name + 4;
  size_t v = 0, k = 0, nverbs = sizeof verbs / sizeof *verbs, nkinds = sizeof kinds / sizeof *kinds;
  while (v < nverbs && strncmp(s, verbs[v].name, strlen(verbs[v].name))) v++;
  if (v == nverbs) return false;
  s += strlen(verbs[v].name);
  size_t length = strcspn(s, ".");
  bool grad = length > 5 && !strncmp(s + length - 5, "_grad", 5), is_signed = !strncmp(s + length, ".s.", 3);
  if (grad) length -= 5;
  while (k < nkinds && (strlen(kinds[k].name) != length || strncmp(s, kinds[k].name, length))) k++;
  if (k == nkinds) return false;
  GxProgram *p = c->program;
  const int kind = verbs[v].kind, dims = kinds[k].dims;
  const bool samples = kind <= GX_TEX_GATHER_COMPARE, cube = kinds[k].cube;
  const bool old = kind != GX_TEX_SIZE && kind != GX_TEX_WRITE && (c->nresult == 4 || c->nresult == 1);
  Read r = {.c = c};
  GxTexOp o;
  memset(&o, -1, sizeof o);
  o.kind = (uint8_t)kind, o.component = 0, o.lod_min = o.lod_max = 0;
  o.texture = next(&r, LL_POINTER);
  if (kind == GX_TEX_SIZE) {
    if (c->nresult != 1) return false;
    int size = (int)(v - 6), d = c->result[0] = apxg_slots(p, 1);
    o.level = c->nargs > 1 ? next(&r, LL_INT) : apxg_constant(p, 0);
    if (size < 4) o.value[size] = d; else if (size == 4) o.levels = d; else o.samples = d;
  } else {
    if (samples) { int from = next(&r, LL_POINTER); if (!r.bad && (o.sampler = sampler(c, from)) < 0) return false; }
    if (kinds[k].depth && fixed(&r, LL_INT) != 1) r.bad = true;  // UNDOCUMENTED: always 1 where we saw it
    for (int q = 0; q < (cube && !samples ? 2 : dims); q++) o.at[q] = next(&r, samples ? LL_FLOAT : LL_INT);
    int face = cube && !samples ? next(&r, LL_INT) : -1;
    if (kinds[k].array) o.slice = next(&r, LL_INT);
    if (face >= 0) o.slice = kinds[k].array ? add(p, GX_IADD, add(p, GX_IMUL, o.slice, apxg_constant(p, 6), 0), face, 0) : face;
    if (kind == GX_TEX_COMPARE || kind == GX_TEX_GATHER_COMPARE) o.reference = next(&r, LL_FLOAT);
    if (kind == GX_TEX_SAMPLE || kind == GX_TEX_COMPARE) {
      if (grad) {
        for (int q = 0; q < dims; q++) o.dx[q] = next(&r, LL_FLOAT);
        for (int q = 0; q < dims; q++) o.dy[q] = next(&r, LL_FLOAT);
        uint32_t least = old ? 0 : fixed(&r, LL_FLOAT);
        memcpy(&o.lod_min, &least, 4);
        if (!cube) shift(&r, &o, dims);
      } else {
        if (!cube) shift(&r, &o, dims);
        bool level = fixed(&r, LL_INT);
        int number = next(&r, LL_FLOAT);
        uint32_t least = old ? 0 : fixed(&r, LL_FLOAT);
        memcpy(&o.lod_min, &least, 4);
        if (level) o.level = number; else if (!r.bad && !is_zero(p, number)) o.bias = number;
        if (((const Work *)c->context)->stage != 2 && !level) o.level = apxg_constant(p, 0);  // there are no neighbours to compare with
      }
      if (fixed(&r, LL_INT)) r.bad = true;
    } else if (samples) {
      if (!cube) shift(&r, &o, dims);
      if (!kinds[k].depth) o.component = (uint8_t)(fixed(&r, LL_INT) & 3);
      if (fixed(&r, LL_INT)) r.bad = true;
    } else {
      if (kind == GX_TEX_WRITE) for (int q = 0; q < 4; q++) {
        if (r.at >= c->nargs) return refuse(c, "%s in a way that is not known", c->name);
        LlScalar t = c->arg_types[r.at];
        o.value[q] = next(&r, real(t) ? LL_FLOAT : LL_INT);
        if (!real(t) && is_signed && !r.bad) o.value[q] = extended(p, o.value[q], t.bits);
      }
      if (kinds[k].ms) o.sample = next(&r, LL_INT); else if (!kinds[k].buffer) o.level = next(&r, LL_INT);
      if (o.level < 0) o.level = apxg_constant(p, 0);
      (void)fixed(&r, LL_INT);  // how the texture is reached: 0 sample, 1 read, 2 write
    }
  }
  if (r.bad || r.at != c->nargs) return refuse(c, "%s in a way that is not known", c->name);
  int gives = kind == GX_TEX_SIZE || kind == GX_TEX_WRITE ? 0 : c->nresult - !old;  // and whether all of the pixel is in memory, of textures that are only partly there
  if (gives && gives != 4 && gives != 1) return refuse(c, "%s in a way that is not known", c->name);
  for (int q = 0; q < c->nresult; q++) if (c->result_types[q].bits > 32) return refuse(c, "%s in a way that is not known", c->name);
  for (int q = 0; q < gives; q++) c->result[q] = o.value[q] = apxg_slots(p, 1);
  if (gives && !old) c->result[gives] = apxg_constant(p, 0);
  apxg_emit(p, (GxInst){.op = GX_TEX, .i = apxg_texop(p, o)});
  for (int q = 0; q < gives; q++) if (!real(c->result_types[q])) c->result[q] = cut(p, c->result[q], c->result_types[q].bits);
  return true;
}
// air.atomic.global.add.u.i32(where, number, order, scope, true); of threadgroup memory it says "local". cmpxchg.weak(where, where the expected one stands,
// number, order, order, scope, true) gives what was there, and puts it in the place of the expected one.
static bool atomics(LlCall *c, const Name *n) {
  static const struct { const char *name; int op, unsigned_op; } ops[] = {{"load", GX_ATOMIC_LOAD}, {"store", GX_ATOMIC_STORE}, {"xchg", GX_ATOMIC_XCHG}, {"cmpxchg", GX_ATOMIC_CAS}, {"add", GX_ATOMIC_ADD}, {"sub", GX_ATOMIC_SUB},
      {"and", GX_ATOMIC_AND}, {"or", GX_ATOMIC_OR}, {"xor", GX_ATOMIC_XOR}, {"min", GX_ATOMIC_SMIN, GX_ATOMIC_UMIN}, {"max", GX_ATOMIC_SMAX, GX_ATOMIC_UMAX}};
  GxProgram *p = c->program;
  if (n->n < 3 || (strcmp(n->parts[0], "global") && strcmp(n->parts[0], "local")) || strcmp(n->parts[n->n - 1], "i32")) return false;
  for (size_t k = 0; k < sizeof ops / sizeof *ops; k++) if (!strcmp(n->parts[1], ops[k].name)) {
    int op = ops[k].unsigned_op && !strcmp(n->parts[2], "u") ? ops[k].unsigned_op : ops[k].op, zero = apxg_constant(p, 0), b = zero, with = zero, d = apxg_slots(p, 1);
    int want = op == GX_ATOMIC_LOAD ? 4 : op == GX_ATOMIC_CAS ? 7 : 5;
    if (c->nargs != want || c->nresult != (op != GX_ATOMIC_STORE) || c->arg_types[0].kind != LL_POINTER) return refuse(c, "%s in a way that is not known", c->name);
    if (op == GX_ATOMIC_CAS) {
      if (c->arg_types[1].kind != LL_POINTER) return refuse(c, "%s in a way that is not known", c->name);
      apxg_emit(p, (GxInst){.op = GX_LD32, .d = with = apxg_slots(p, 1), .a = c->args[1]}), b = c->args[2];
    } else if (op != GX_ATOMIC_LOAD) b = c->args[1];
    apxg_emit(p, (GxInst){.op = GX_ATOMIC, .d = d, .a = c->args[0], .b = b, .c = with, .i = op});
    if (op == GX_ATOMIC_CAS) apxg_emit(p, (GxInst){.op = GX_ST32, .a = c->args[1], .b = d});
    if (c->nresult) c->result[0] = d;
    return true;
  }
  return false;
}
static MtKind kind_of(LlScalar s, bool is_signed) {
  if (real(s)) return s.kind == LL_HALF ? MT_HALF : MT_FLOAT;
  MtKind k = s.bits == 1 ? MT_BOOL : s.bits == 8 ? MT_UCHAR : s.bits == 16 ? MT_USHORT : s.bits <= 32 ? MT_UINT : MT_ULONG;
  return is_signed && k != MT_BOOL ? (MtKind)(k - 1) : k;
}
static bool known(LlCall *c) {
  GxProgram *p = c->program;
  if (strncmp(c->name, "air.", 4)) return false;
  if (textures(c)) return true;
  Work *w = c->context;
  if (w->why) return false;
  Name n = name_of(c->name);
  if (!strcmp(n.name, "convert")) return converts(c, &n);
  if (!strcmp(n.name, "atomic")) return atomics(c, &n);
  if (!strcmp(c->name, "air.wg.barrier")) return c->barrier = !c->nresult;  // which memory it is about does not matter: all of it is seen at once
  if (!strcmp(n.name, "is_function_constant_defined") && c->nargs == 1 && c->nresult == 1 && c->result_types[0].bits <= 32) {
    uint64_t at;
    if (c->arg_types[0].kind != LL_POINTER || !constant64(w, p, c->args[0], p->ninsts, 0, &at) || !at) return false;
    for (int k = 0; k < w->entry->nconstants; k++) if (apxl_memory(w->entry->module, w->entry->constant_globals[k]) == (const void *)(uintptr_t)at) { c->result[0] = apxg_constant(p, w->defined[k]); return true; }
    return false;
  }
  if (!strcmp(n.name, "normalize_function_constant_predicate") && c->nargs == 1 && c->nresult == 1 && c->result_types[0].bits <= 32) { c->result[0] = add(p, GX_INE, c->args[0], apxg_constant(p, 0), 0); return true; }
  int nparts = c->nparts;
  if (!strcmp(n.name, "sincos") && nparts == 2 && c->nresult && c->parts[0] == c->nresult && c->parts[1] == 1 && real(c->arg_types[0]) && real(c->result_types[0]) && c->arg_types[c->nargs - 1].kind == LL_POINTER) {  // the cosines go to memory
    bool half = c->arg_types[0].kind == LL_HALF;
    for (int k = 0; k < c->nresult; k++) {
      c->result[k] = add(p, GX_SIN, c->args[k], 0, 0);
      apxg_emit(p, (GxInst){.op = half ? GX_STH : GX_ST32, .a = c->args[c->nargs - 1], .b = add(p, GX_COS, c->args[k], 0, 0), .i = k * (half ? 2 : 4)});
    }
    return true;
  }
  if ((!strcmp(n.name, "clz") || !strcmp(n.name, "ctz")) && nparts == 2) nparts = 1;  // the other says whether 0 may give anything
  // The rest are functions of the library, which gpu_msl.c has, some under a longer name.
  static const char *const other[][2] = {{"fmin3", "min3"}, {"fmax3", "max3"}, {"fmedian3", "median3"}, {"abs_diff", "absdiff"}, {"add_sat", "addsat"}, {"sub_sat", "subsat"}, {"mul_hi", "mulhi"}};
  for (size_t k = 0; k < sizeof other / sizeof *other; k++) if (!strcmp(n.name, other[k][0])) strcpy(n.name, other[k][1]);
  if (!strcmp(n.name, "pack") || !strcmp(n.name, "unpack")) {  // pack.unorm4x8.srgb.v4f32, pack.unorm.rgb565.v3f16
    if (n.n < 2 || !c->nargs || !c->nresult) return false;
    bool in = n.name[0] == 'p', half = (in ? c->arg_types : c->result_types)[0].kind == LL_HALF;
    char kind[40];
    if (n.n == 2) snprintf(kind, sizeof kind, "%s", n.parts[0]);
    else if (!strcmp(n.parts[1], "srgb")) snprintf(kind, sizeof kind, in ? "srgb_%s" : "%s_srgb", n.parts[0]);
    else if (!strcmp(n.parts[1], "rgb10a2") || !strcmp(n.parts[1], "rgb565")) snprintf(kind, sizeof kind, "%s%s", n.parts[0], n.parts[1] + 3);
    else return false;
    snprintf(n.name, sizeof n.name, in ? "pack_%s_to_%s" : "unpack_%2$s_to_%1$s", half ? "half" : "float", kind);
  }
  bool is_signed = (n.n && !strcmp(n.parts[0], "s")) || !strcmp(n.name, "ldexp");  // which does not say so
  MtNumbers args[8];
  int at = 0;
  if (nparts > 8) return false;
  for (int k = 0; k < nparts; at += c->parts[k++]) {
    if (c->parts[k] < 1 || c->parts[k] > 4 || c->arg_types[at].kind == LL_POINTER) return false;
    MtKind kind = kind_of(c->arg_types[at], is_signed);
    int r[4] = {0};
    for (int q = 0; q < c->parts[k]; q++) r[q] = is_signed && !real(c->arg_types[at + q]) ? extended(p, c->args[at + q], c->arg_types[at + q].bits) : c->args[at + q];
    args[k] = (MtNumbers){kind, c->parts[k], {r[0], r[1], r[2], r[3]}};
  }
  MtKind kind = MT_VOID;
  char *why = NULL;
  if (!apxm_library_function(p, n.name, args, nparts, &kind, c->result, c->nresult, &why)) { if (why) refuse(c, "%s", why); free(why); return false; }
  for (int k = 0; k < c->nresult; k++) {
    bool whole = !real(c->result_types[k]);
    if (whole != (kind != MT_HALF && kind != MT_FLOAT) || (c->result_types[k].bits > 32) != (kind == MT_LONG || kind == MT_ULONG)) return false;
    if (whole && c->result_types[k].bits < 32) c->result[k] = cut(p, c->result[k], c->result_types[k].bits);
  }
  return true;
}

// ---- Programs ----
static GxClass class_of(LlScalar s) { return real(s) ? GX_FLOAT : GX_UINT; }
static bool alone(Entry *e, GxProgram *p, Work *w, char **why) {  // a visible function: its numbers one after the other
  LlModule *m = e->module;
  int total = 0, args[256], result[64], n = apxl_parameters(m, e->body);
  const LlScalar *s;
  for (int k = 0; k < n; k++) {
    int have = apxl_parameter(m, e->body, k, &s);
    if (have < 0 || total + have > 256) { *why = strdup("its arguments are too large"); return false; }
    for (int q = 0; q < have; q++, total++) {
      args[total] = apxg_slots(p, s[q].bits > 32 ? 2 : 1);
      apxg_bind(p, GX_IN_ARGUMENT, (uint32_t)total, s[q].bits > 32, class_of(s[q]), args[total]);
    }
  }
  e->info.numbers = total;
  samplers(m, p);
  int gives = apxl_parameter(m, e->body, -1, &s);
  if (gives < 0 || gives > 64) { *why = strdup("its result is too large"); return false; }
  if (!apxl_translate(m, e->body, p, args, result, known, w, why)) return false;
  for (int q = 0; q < gives; q++) {  // a column of its own: one of a constant would not be written
    int r = apxg_slots(p, s[q].bits > 32 ? 2 : 1);
    apxg_emit(p, (GxInst){.op = s[q].bits > 32 ? GX_LMOV : GX_MOV, .d = r, .a = result[q]});
    apxg_bind(p, GX_OUT_RESULT, (uint32_t)q, s[q].bits > 32, class_of(s[q]), r);
  }
  return true;
}
static bool staged(Entry *e, GxProgram *p, Work *w, char **why) {  // a vertex, fragment or compute function
  LlModule *m = e->module;
  int n = apxl_parameters(m, e->body), total = 0, *args = NULL;
  const LlScalar *s;
  if (n != e->nports) { *why = strdup("it has other arguments than it says"); return false; }
  for (int k = 0; k < n; k++) { int have = apxl_parameter(m, e->body, k, &s); if (have < 0 || have > 64) { *why = strdup("its arguments are too large"); return false; } total += have; }
  args = calloc((size_t)total + 1, sizeof *args);
  if (!args) { *why = strdup("no memory"); return false; }
  p->early_tests = e->info.early;
  samplers(m, p);
#define NO(...) do { *why = say(__VA_ARGS__); free(args); return false; } while (0)
  for (int k = 0, at = 0; k < n; k++) {
    const Port *o = &e->ports[k];
    int have = apxl_parameter(m, e->body, k, &s);
    const uint8_t *there = o->if_so >= 0 ? apxl_memory(m, o->if_so) : NULL;
    bool off = there && !*there;
    if (o->sort == P_UNKNOWN && !o->unused) NO("it takes %s", o->name);
    if (o->sort == P_BUFFER || o->sort == P_TEXTURE || o->sort == P_SAMPLER) {
      if (have != 1 || s->kind != LL_POINTER) NO("an argument is no address");
      bool list = o->sort != P_BUFFER && apxl_space(m, e->body, k) == 0;  // an array of them, handed over in memory
      int slot = args[at++] = apxg_slots(p, 2);
      if (list) {
        if (o->count < 1 || o->count > 128) NO("an array of %d textures or samplers", o->count);
        uint32_t room = (p->private_bytes + 15) & ~15u;
        if (room + (uint32_t)o->count * 8 > GX_MAX_OWN) NO("more than 1 MB of textures and samplers");
        p->private_bytes = room + (uint32_t)o->count * 8;
        apxg_emit(p, (GxInst){.op = GX_PRIVATE, .d = slot, .i = (int)room});
      }
      for (int c = 0; c < (list ? o->count : 1); c++) {
        int from = list ? apxg_slots(p, 2) : slot;
        if (off) apxg_emit(p, (GxInst){.op = GX_LMOV, .d = from, .a = apxg_constant64(p, 0)});
        else apxg_bind(p, (GxRole)o->role, (uint32_t)(o->index + c), 0, GX_UINT, from);
        if (list) apxg_emit(p, (GxInst){.op = GX_ST64, .a = slot, .b = from, .i = c * 8});
      }
      continue;
    }
    if (have > 4) NO("the argument %s is of a type that is not known", o->name);
    for (int c = 0; c < have; c++, at++) {
      if (s[c].kind == LL_POINTER || s[c].bits > 32) NO("the argument %s is of a type that is not known", o->name);
      if (off || o->sort == P_UNKNOWN) { args[at] = apxg_constant(p, 0); continue; }
      int slot = apxg_slots(p, 1);
      GxBinding *b = apxg_bind(p, (GxRole)o->role, (uint32_t)o->index, c, real(s[c]) ? GX_FLOAT : o->is_signed ? GX_SINT : GX_UINT, slot);
      if (o->sort == P_VARYING) { b->interpolation = o->interpolation, b->at = o->at; snprintf(b->name, sizeof b->name, "%s", o->name); }
      args[at] = real(s[c]) ? slot : cut(p, slot, s[c].bits);
    }
  }
  int gives = apxl_parameter(m, e->body, -1, &s), *result = calloc((size_t)(gives > 0 ? gives : 0) + 1, sizeof *result);
  LlScalar *types = calloc((size_t)(gives > 0 ? gives : 0) + 1, sizeof *types);
  if (!result || !types) { free(result); free(types); NO("no memory"); }
  if (gives < 0) *why = strdup("its result is too large");
  if (gives > 0) memcpy(types, s, sizeof *types * (size_t)gives);
  bool ok = gives >= 0 && apxl_translate(m, e->body, p, args, result, known, w, why);
  int at = 0;
  for (int k = 0; ok && k < e->nresults; k++) {
    const Port *o = &e->results[k];
    int have = apxl_result_part(m, e->body, k);
    if (o->sort == P_UNKNOWN || have < 0 || have > (o->role == GX_OUT_CLIP ? 8 : 4) || at + have > gives) { *why = say("it gives %s", o->name); ok = false; break; }
    for (int c = 0; c < have; c++, at++) {
      int r = result[at], d = apxg_slots(p, 1);
      if (types[at].kind == LL_POINTER || types[at].bits > 32) { *why = say("%s is of a type that is not known", o->name); ok = false; break; }
      if (!real(types[at]) && o->is_signed) r = extended(p, r, types[at].bits);
      apxg_emit(p, (GxInst){.op = GX_MOV, .d = d, .a = r});
      GxBinding *b = apxg_bind(p, (GxRole)o->role, (uint32_t)(o->role == GX_OUT_CLIP ? c : o->index), o->role == GX_OUT_CLIP ? 0 : c, real(types[at]) ? GX_FLOAT : o->is_signed ? GX_SINT : GX_UINT, d);
      if (o->role == GX_OUT_VARYING) snprintf(b->name, sizeof b->name, "%s", o->name);
    }
  }
  if (ok && at != gives) { *why = strdup("it gives more than it says"); ok = false; }
  free(result); free(types); free(args);
  return ok;
}
// The constants of a function as they lie in the module's memory. The numbers come as MTLFunctionConstantValues keeps them: 32 bits each, a half as a float.
static bool start(Entry *e, GxProgram *p, Work *w, const MtValue *values, int nvalues, char **why) {
  LlGiven *give = calloc((size_t)e->nconstants + 1, sizeof *give);
  bool *defined = calloc((size_t)e->nconstants + 1, sizeof *defined);
  uint8_t (*bytes)[32] = calloc((size_t)e->nconstants + 1, sizeof *bytes);
  w->defined = defined;  // for as long as the function is translated
  if (!give || !defined || !bytes) { free(give); free(bytes); *why = strdup("no memory"); return false; }
  for (int k = 0; k < e->nconstants; k++) {
    const MtConstant *c = &e->constants[k];
    const MtType *one = c->type->kind == MT_VECTOR ? c->type->of : c->type;
    for (int q = 0; q < nvalues; q++) if (values[q].name ? !strcmp(values[q].name, c->name) : values[q].index == c->index) {
      defined[k] = true;
      if (one->size == 8) memcpy(bytes[k], values[q].bits, 8);
      else for (int j = 0; j < (c->type->kind == MT_VECTOR ? c->type->n : 1); j++) {
        uint32_t v = values[q].bits[j];
        if (one->kind == MT_BOOL) v = v != 0;
        if (one->kind == MT_HALF) { float f; memcpy(&f, &v, 4); v = apxg_float_to_half(f); }
        if (one->size <= 4) memcpy(bytes[k] + (size_t)j * one->size, &v, one->size);
      }
    }
    give[k] = (LlGiven){e->constant_globals[k], bytes[k], sizeof bytes[k]};
  }
  bool ok = apxl_start(e->module, p, give, e->nconstants, known, w, why);
  free(give); free(bytes);
  return ok;
}
GxProgram *apxa_program(AirLibrary *l, const char *name, const MtValue *values, int nvalues, char **why) {
  char *no = NULL;
  GxProgram *p = NULL;
  pthread_mutex_lock(&l->lock);
  Entry *e = entry(l, name);
  Work w = {.stage = e ? e->info.stage : 0, .entry = e, .steps = 1000000000};
  if (!e || e->why) no = strdup(e ? e->why : "there is no such function");
  else {
    p = apxg_program();
    if (!p) no = strdup("no memory");
    else if (start(e, p, &w, values, nvalues, &no) && (e->info.stage == AIR_VISIBLE ? alone(e, p, &w, &no) : staged(e, p, &w, &no))) {
      const char *bad = apxg_finish(p);
      if (bad) no = say("%s", bad);
    } else if (!no) no = strdup("no memory");
    if (no) { apxg_program_free(p); p = NULL; }
    free(w.defined);
  }
  pthread_mutex_unlock(&l->lock);
  if (!p && w.why) { char *both = say("%s (%s)", no, w.why); free(no); no = both; }
  free(w.why);
  if (!p && why) *why = no; else free(no);
  return p;
}

const char *apxa_call(const GxProgram *p, int lanes, AirFill fill, AirFill take, void *context) {
  enum { AT_ONCE = 256 };
  GxMachine *m = apxg_machine(p, AT_ONCE);
  if (!m) return "there is not enough memory to run this function";
  const char *failed = NULL;
  for (int from = 0; from < lanes && !failed; from += AT_ONCE) {
    int count = lanes - from < AT_ONCE ? lanes - from : AT_ONCE;
    memset(m->live, 0, AT_ONCE);
    memset(m->killed, 0, AT_ONCE);
    memset(m->live, 1, (size_t)count);
    for (int out = 0; out < 2; out++) {
      if (out) { apxg_run(m); failed = m->failed; if (failed) break; }
      for (int k = 0; k < p->nbindings; k++) {
        const GxBinding *b = &p->bindings[k];
        if (b->role == (out ? GX_OUT_RESULT : GX_IN_ARGUMENT)) (out ? take : fill)(context, (int)b->index, (GxClass)b->cls, apxg_column(m, b->slot), b->comp ? apxg_longs(m, b->slot) : NULL, from, count);
      }
    }
  }
  apxg_machine_free(m);
  return failed;
}
