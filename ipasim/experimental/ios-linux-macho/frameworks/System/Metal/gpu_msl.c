// Shaders in Metal's language, read and translated in one go: every expression writes its operations into the program at once, and a function that
// is called is translated again at each call, since the language has no recursion. A local variable is a set of columns, one for each number in it;
// only arrays, and what a pointer is taken of, lie in the memory of the lane. Names from the specification; what is not done says so as an error of the compiler, by name.
#include <ctype.h>
#include <float.h>
#include <math.h>
#include <pthread.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gpu_msl.h"
#pragma clang diagnostic ignored "-Wfloat-equal"

typedef enum { T_END, T_NAME, T_INT, T_FLOAT, T_PUNCT, T_STRING } TokenKind;
typedef struct { TokenKind kind; const char *at; int len, line; bool glued, bol; double number; uint64_t whole; char suffix; } Token;  // glued: no space before it
typedef struct { Token *t; int n, cap; } Tokens;
typedef struct { const char *name; int len; Tokens body; char params[8][32]; int nparams; bool call, busy; } Macro;

typedef struct Func { char name[64], generic[48]; int stage; int begin, params, body, end; bool open; } Func;  // places in the tokens; open: a call of it is being translated
typedef struct { char name[48]; MtType *type; int init; int constant; } Global;  // init: the place of its value; constant: which function constant, or -1
typedef struct { char name[48]; MtType *type; } Alias;
typedef struct { char name[48]; int64_t value; MtType *type; } Enumerator;
typedef struct Arena { struct Arena *next; } Arena;
struct G;
struct MtLibrary {
  int references;
  char *source;
  Arena *arena, *scratch;  // for as long as the library, and until the end of a translation
  pthread_mutex_t lock;
  Tokens tokens;
  Macro *macros; int nmacros;
  MtType **types; int ntypes;
  Func *funcs; int nfuncs;
  Global *globals; int nglobals;
  Alias *aliases; int naliases;
  Alias binding;           // only in a function template, and only its own parameter
  MtType unbound;          // unique placeholder while matching a signature
  Enumerator *enums; int nenums;
  MtFunction *functions; int nfunctions;
  MtConstant *constants; int nconstants;
  // While something is translated:
  jmp_buf fail;
  char *why;
  size_t bytes, brief_bytes;  // in the two arenas
  int64_t work;            // what is left of it, about nanoseconds
  int deep;                // how many expressions, statements and macros lie within each other
  const char *stack;       // where it was when that was 0
  GxProgram *loose;        // of a number outside of functions
  int at;
  struct G *now;           // the function that is translated
};
typedef MtLibrary L;

__attribute__((noreturn, format(printf, 3, 4))) static void wrong(L *l, const Token *t, const char *format, ...) {
  char text[400];
  va_list args;
  va_start(args, format);
  vsnprintf(text, sizeof text, format, args);
  va_end(args);
  char *clean = apxg_message(text);
  free(l->why);
  if (asprintf(&l->why, "program_source:%d: error: %s", t ? t->line : 0, clean ? clean : "no memory") < 0) l->why = NULL;
  free(clean);
  longjmp(l->fail, 1);
}
static Token *tok(L *l);
// A source is not believed either: it has so much work, so much memory and so much depth, and ends with an error when that is used up.
enum { MOST_DEPTH = 200, MOST_STACK = 350 << 10 };  // a thread of an app that is not its first has 512 KB
#define MOST_WORK ((int64_t)(apxg_patience * 1e9))
static const size_t MOST_BYTES = 512u << 20;
static void spend(L *l, int64_t n) {
  if ((l->work -= n) < 0) wrong(l, l->tokens.n ? tok(l) : NULL, "this source takes too much work: its macros, calls or expressions multiply");
}
static void deeper(L *l) {
  ptrdiff_t used = l->stack - (const char *)__builtin_frame_address(0);
  if (++l->deep > MOST_DEPTH || used > MOST_STACK || used < -MOST_STACK) wrong(l, l->tokens.n ? tok(l) : NULL, "this is nested too deeply");
}
static void begin(L *l) { l->work = MOST_WORK, l->deep = 0, l->stack = __builtin_frame_address(0); }
static void *take(L *l, Arena **from, size_t *bytes, size_t n) {
  spend(l, 50 + (int64_t)(n / 16));
  if (n > MOST_BYTES || (*bytes += n + 32) > MOST_BYTES) wrong(l, l->tokens.n ? tok(l) : NULL, "this source takes more than %zu MB of memory", MOST_BYTES >> 20);
  Arena *a = calloc(1, sizeof *a + 8 + n);
  if (!a) wrong(l, NULL, "no memory");
  a->next = *from;
  *from = a;
  return (char *)(a + 1) + 8;
}
static void *room(L *l, size_t n) { return take(l, &l->arena, &l->bytes, n); }
static void *brief(L *l, size_t n) { return take(l, &l->scratch, &l->brief_bytes, n); }
static void *longer(L *l, void *old, size_t had, size_t n) { void *p = brief(l, n); if (had) memcpy(p, old, had); return p; }
static void sweep(Arena **from) { for (Arena *a = *from, *next; a; a = next) next = a->next, free(a); *from = NULL; }
static void *copy_of(L *l, const void *from, size_t n) { void *p = room(l, n); if (n) memcpy(p, from, n); return p; }
#define FULL(count) ((count) == 0 || ((count) >= 16 && !((count) & ((count) - 1))))  // room is for 16, 32, 64, ...
#define GROW(l, list, count) (FULL(count) ? (void)((list) = memcpy(room(l, sizeof *(list) * ((count) ? (size_t)(count) * 2 : 16)), (list) ? (void *)(list) : (void *)"", (list) ? sizeof *(list) * (size_t)(count) : 0)) : (void)0, &(list)[(count)++])

// ---- Words ----
static bool is(const Token *t, const char *s) { return (t->kind == T_NAME || t->kind == T_PUNCT) && (int)strlen(s) == t->len && !memcmp(t->at, s, (size_t)t->len); }
static void name_of(const Token *t, char *out, size_t cap) { snprintf(out, cap, "%.*s", t->len, t->at); }
static void add(L *l, Tokens *a, Token t) {
  spend(l, 10);
  if (a->n == a->cap) a->t = longer(l, a->t, sizeof *a->t * (size_t)a->n, sizeof *a->t * (size_t)(a->cap = a->cap * 2 + 64));
  a->t[a->n++] = t;
}
static Tokens words(L *l, const char *s) {
  static const char *const three[] = {"<<=", "...", NULL}, *const two[] = {"[[", "]]", "::", "->", "++", "--", "<<", "<=", ">=", "==", "!=", "&&", "||", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "##", NULL};
  Tokens out = {0};
  int line = 1;
  bool bol = true, space = true;
  while (*s) {
    if (*s == '\n') { line++; bol = space = true; s++; continue; }
    if (*s == '\\' && (s[1] == '\n' || (s[1] == '\r' && s[2] == '\n'))) { s += s[1] == '\r' ? 3 : 2; line++; space = true; continue; }
    if (isspace((unsigned char)*s)) { s++; space = true; continue; }
    if (s[0] == '/' && s[1] == '/') { while (*s && *s != '\n') s++; continue; }
    if (s[0] == '/' && s[1] == '*') { for (s += 2; *s && !(s[0] == '*' && s[1] == '/'); s++) line += *s == '\n'; if (*s) s += 2; space = true; continue; }
    Token t = {T_PUNCT, s, 1, line, !space, bol, 0, 0, 0};
    bol = space = false;
    if (isalpha((unsigned char)*s) || *s == '_') {
      while (isalnum((unsigned char)*s) || *s == '_') s++;
      t.kind = T_NAME, t.len = (int)(s - t.at);
    } else if (isdigit((unsigned char)*s) || (*s == '.' && isdigit((unsigned char)s[1]))) {
      char *end;
      bool hex = s[0] == '0' && (s[1] | 32) == 'x', real = false;
      if (!hex) for (const char *c = s; isalnum((unsigned char)*c) || *c == '.' || ((*c == '+' || *c == '-') && (c[-1] | 32) == 'e'); c++) real |= *c == '.' || (*c | 32) == 'e';
      if (!hex && !real) { const char *c = s; while (isdigit((unsigned char)*c)) c++; real = (*c | 32) == 'f' || (*c | 32) == 'h'; }
      if (s[0] == '0' && (s[1] | 32) == 'b') t.whole = strtoull(s + 2, &end, 2), t.kind = T_INT;
      else if (real) t.number = strtod(s, &end), t.kind = T_FLOAT;
      else t.whole = strtoull(s, &end, 0), t.kind = T_INT;
      for (s = end; isalpha((unsigned char)*s); s++) t.suffix = (char)((*s | 32) == 'l' && t.suffix == 'u' ? 'L' : *s | 32);
      t.len = (int)(s - t.at);
    } else if (*s == '"') {
      for (s++; *s && *s != '"' && *s != '\n'; s++) if (*s == '\\' && s[1]) s++;
      if (*s == '"') s++;
      t.kind = T_STRING, t.len = (int)(s - t.at);
    } else {
      for (int k = 0; three[k] && t.len == 1; k++) if (!strncmp(s, three[k], 3)) t.len = 3;
      for (int k = 0; two[k] && t.len == 1; k++) if (!strncmp(s, two[k], 2)) t.len = 2;
      if (t.len == 1 && !strchr("{}()[]<>;:,.?~!+-*/%&|^=#", *s)) {
        int whole = apxg_utf8(s, strnlen(s, 4));
        if (!whole) wrong(l, &t, "unexpected byte '\\x%02x', which is not UTF-8", (uint8_t)*s);
        wrong(l, &t, "unexpected character '%.*s'", whole, s);
      }
      s += t.len;
    }
    add(l, &out, t);
  }
  add(l, &out, (Token){.kind = T_END, .at = "end of the source", .len = 17, .line = line, .bol = true});
  return out;
}

// ---- The preprocessor ----
static Macro *macro(L *l, const Token *t) {
  spend(l, l->nmacros);
  for (int k = l->nmacros - 1; k >= 0; k--) if (l->macros[k].len == t->len && !memcmp(l->macros[k].name, t->at, (size_t)t->len)) return l->macros[k].call || l->macros[k].name ? &l->macros[k] : NULL;
  return NULL;
}
static void expand(L *l, Tokens *out, const Token *t, int n, int depth) {
  if (depth > 60) wrong(l, t, "macros nested too deeply");
  for (int i = 0; i < n; i++) {
    Macro *m = t[i].kind == T_NAME ? macro(l, &t[i]) : NULL;
    if (t[i].kind == T_NAME && is(&t[i], "__LINE__")) { Token x = t[i]; x.kind = T_INT; x.whole = (uint64_t)x.line; add(l, out, x); continue; }
    if (!m || m->busy || (m->call && (i + 1 >= n || !is(&t[i + 1], "(")))) { add(l, out, t[i]); continue; }
    Tokens made = {0};
    int line = t[i].line;
    if (!m->call) for (int k = 0; k < m->body.n; k++) add(l, &made, m->body.t[k]);
    else {
      Tokens args[8] = {{0}};
      int which = 0, deep = 1;
      for (i += 2; i < n && deep; i++) {
        if (is(&t[i], "(") || is(&t[i], "[") || is(&t[i], "{")) deep++;
        if ((is(&t[i], ")") || is(&t[i], "]") || is(&t[i], "}")) && !--deep) break;
        if (deep == 1 && is(&t[i], ",") && which + 1 < m->nparams) { which++; continue; }
        add(l, &args[which], t[i]);
      }
      for (int k = 0; k < m->body.n; k++) {
        const Token *b = &m->body.t[k];
        int p = -1;
        if (b->kind == T_NAME) for (int q = 0; q < m->nparams; q++) if (is(b, m->params[q])) p = q;
        bool joined = (k && is(&m->body.t[k - 1], "##")) || (k + 1 < m->body.n && is(&m->body.t[k + 1], "##"));
        if (p < 0) add(l, &made, *b);
        else if (joined) for (int q = 0; q < args[p].n; q++) add(l, &made, args[p].t[q]);
        else expand(l, &made, args[p].t, args[p].n, depth + 1);
      }
      }
    Tokens glued = {0};
    for (int k = 0; k < made.n; k++) {
      if (is(&made.t[k], "##") && glued.n && k + 1 < made.n) {
        Token *a = &glued.t[glued.n - 1], *b = &made.t[++k];
        char *s = room(l, (size_t)(a->len + b->len) + 1);
        memcpy(s, a->at, (size_t)a->len);
        memcpy(s + a->len, b->at, (size_t)b->len);
        Tokens w = words(l, s);
        if (w.t[0].kind == T_END) wrong(l, a, "'%.*s' and '%.*s' cannot be joined", a->len, a->at, b->len, b->at);
        *a = w.t[0];
      } else add(l, &glued, made.t[k]);
      glued.t[glued.n - 1].line = line;
    }
    m->busy = true;
    expand(l, out, glued.t, glued.n, depth + 1);
    m->busy = false;
  }
}
typedef struct { L *l; Token *t; int n, at; } Cond;
static int64_t cond(Cond *c, int level);
static int64_t cond_one(Cond *c) { deeper(c->l); int64_t v = cond(c, 10); c->l->deep--; return v; }
static int64_t cond(Cond *c, int level) {
  static const char *const ops[10][5] = {{"||"}, {"&&"}, {"|"}, {"^"}, {"&"}, {"==", "!="}, {"<", ">", "<=", ">="}, {"<<"}, {"+", "-"}, {"*", "/", "%"}};
  if (level == 10) {
    if (c->at >= c->n) return 0;
    Token *t = &c->t[c->at++];
    if (is(t, "!")) return !cond_one(c);
    if (is(t, "-")) return -cond_one(c);
    if (is(t, "~")) return ~cond_one(c);
    if (is(t, "(")) { deeper(c->l); int64_t v = cond(c, 0); c->l->deep--; c->at++; return v; }
    return t->kind == T_INT ? (int64_t)t->whole : is(t, "true");
  }
  int64_t v = cond(c, level + 1);
  for (;;) {
    int k = 0;
    if (c->at >= c->n) return v;
    while (k < 5 && ops[level][k] && !is(&c->t[c->at], ops[level][k])) k++;
    if (k == 5 || !ops[level][k]) return v;
    c->at++;
    int64_t w = cond(c, level + 1);
    switch (level * 10 + k) {
      case 0: v = v || w; break;   case 10: v = v && w; break;  case 20: v |= w; break;     case 30: v ^= w; break;     case 40: v &= w; break;
      case 50: v = v == w; break;  case 51: v = v != w; break;  case 60: v = v < w; break;  case 61: v = v > w; break;  case 62: v = v <= w; break; case 63: v = v >= w; break;
      case 70: v <<= w & 63; break; case 80: v += w; break;   case 81: v -= w; break;     case 90: v *= w; break;
      case 91: v = !w ? 0 : w == -1 ? -v : v / w; break; case 92: v = !w || w == -1 ? 0 : v % w; break;  // the least number by -1 would end the process
    }
  }
}
static void define(L *l, const Token *t, int n) {
  Macro m = {.name = t->at, .len = t->len};
  int k = 1;
  if (n > 1 && is(&t[1], "(") && t[1].glued) {
    m.call = true;
    for (k = 2; k < n && !is(&t[k], ")"); k++) {
      bool rest = t[k].kind == T_PUNCT && *t[k].at == '.' && !is(&t[k - 1], ".");
      if (!rest && t[k].kind != T_NAME) continue;
      if (m.nparams == 8) wrong(l, t, "a macro with more than 8 parameters is not supported");
      if (rest) snprintf(m.params[m.nparams++], 32, "__VA_ARGS__"); else name_of(&t[k], m.params[m.nparams++], 32);
    }
    k++;
  }
  m.body.t = copy_of(l, t + k, sizeof *t * (size_t)(n > k ? n - k : 0));
  m.body.n = n > k ? n - k : 0;
  *GROW(l, l->macros, l->nmacros) = m;
}
static void preprocess(L *l, Tokens in) {
  Tokens *out = &l->tokens;
  struct { bool live, taken; } stack[32];
  int deep = 0;
  bool live = true;
  Tokens run = {0};
  for (int i = 0; i < in.n;) {
    Token *t = &in.t[i];
    if (t->kind == T_END) break;
    if (!(t->bol && is(t, "#"))) { if (live) add(l, &run, *t); i++; continue; }
    if (run.n) expand(l, out, run.t, run.n, 0), run.n = 0;
    int from = i + 1, end = from;
    while (in.t[end].kind != T_END && !in.t[end].bol) end++;
    Token *d = &in.t[from];
    int n = end - from;
    i = end;
    if (n <= 0) continue;
    if (is(d, "if") || is(d, "ifdef") || is(d, "ifndef") || is(d, "elif")) {
      bool elif = is(d, "elif"), yes = false;
      if (elif && !deep) wrong(l, d, "#elif without #if");
      if (!elif) { if (deep == 32) wrong(l, d, "#if nested too deeply"); stack[deep].live = live; stack[deep++].taken = false; }
      if (stack[deep - 1].live && !stack[deep - 1].taken) {
        if (is(d, "ifdef")) yes = n > 1 && macro(l, &d[1]);
        else if (is(d, "ifndef")) yes = n > 1 && !macro(l, &d[1]);
        else {
          Tokens line = {0}, done = {0};
          for (int k = 1; k < n; k++) {
            bool has = is(&d[k], "__has_include") || is(&d[k], "__has_feature") || is(&d[k], "__has_builtin") || is(&d[k], "__has_attribute"), def = is(&d[k], "defined");
            if (!has && !def) { add(l, &line, d[k]); continue; }
            bool paren = k + 1 < n && is(&d[k + 1], "(");
            Token v = d[k];
            v.kind = T_INT, v.whole = def && k + 1 + paren < n && macro(l, &d[k + 1 + paren]);
            if (paren) while (k < n && !is(&d[k], ")")) k++; else k++;
            add(l, &line, v);
          }
          expand(l, &done, line.t, line.n, 0);
          Cond c = {l, done.t, done.n, 0};
          yes = cond(&c, 0) != 0;
        }
      }
      live = yes;
      if (yes) stack[deep - 1].taken = true;
    } else if (is(d, "else")) {
      if (!deep) wrong(l, d, "#else without #if");
      live = stack[deep - 1].live && !stack[deep - 1].taken;
      stack[deep - 1].taken = true;
    } else if (is(d, "endif")) {
      if (!deep) wrong(l, d, "#endif without #if");
      live = stack[--deep].live;
    } else if (!live) continue;
    else if (is(d, "define") && n > 1) define(l, d + 1, n - 1);
    else if (is(d, "undef") && n > 1) for (Macro *m; (m = macro(l, &d[1]));) m->len = 0;  // also those that it was before
    else if (is(d, "error")) wrong(l, d, "#error %.*s", (int)(d[n - 1].at + d[n - 1].len - d[1].at), n > 1 ? d[1].at : "");
    else if (is(d, "include") || is(d, "import")) {
      char file[80] = "";
      if (n > 1) snprintf(file, sizeof file, "%.*s", (int)(d[n - 1].at + d[n - 1].len - d[1].at), d[1].at);
      if (!strcasestr(file, "metal") && !strstr(file, "simd")) wrong(l, d, "%s file not found", file);
    }
  }
  if (deep) wrong(l, &in.t[in.n - 1], "unterminated conditional directive");
  if (run.n) expand(l, out, run.t, run.n, 0);
  add(l, out, in.t[in.n - 1]);
  // The names of the library's own spaces say nothing here, and neither does whether a sum is to be fast or exact.
  int n = 0;
  for (int k = 0; k < out->n; k++) {
    if (k + 1 < out->n && is(&out->t[k + 1], "::") && (is(&out->t[k], "metal") || is(&out->t[k], "simd") || is(&out->t[k], "fast") || is(&out->t[k], "precise"))) { k++; continue; }
    if (k + 2 < out->n && is(&out->t[k], "SwiftUI") && is(&out->t[k + 1], "::") && is(&out->t[k + 2], "Layer")) {
      Token t = out->t[k];
      k += 2;
      t.at = "SwiftUI_Layer", t.len = 13;
      out->t[n++] = t;
      continue;
    }
    out->t[n++] = out->t[k];
  }
  out->n = n;
}

// ---- Types ----
// What SwiftUI's documentation says of its layers: a place in points gives the colour there, between pixels a mixture. How the place becomes one of
// the texture is seen in what Xcode makes of it: two columns and an origin, and the box that it is kept in.
static const char swiftui[] = "struct SwiftUI_Layer { texture2d<half> tex; float2 info[5]; };"
    "half4 SwiftUI_sample(SwiftUI_Layer l, float2 p) { constexpr sampler s(filter::linear); return l.tex.sample(s, clamp(p.x * l.info[0] + p.y * l.info[1] + l.info[2], l.info[3], l.info[4])); }";
// Buffer layouts in metal_stdlib. The three threadgroup counts have a 12-byte
// stride, unlike uint3. A shader can prepare these even on a device without tessellation.
static const char indirect[] =
    "struct MTLDrawPrimitivesIndirectArguments { uint vertexCount, instanceCount, vertexStart, baseInstance; };"
    "struct MTLDrawIndexedPrimitivesIndirectArguments { uint indexCount, instanceCount, indexStart; int baseVertex; uint baseInstance; };"
    "struct MTLDispatchThreadgroupsIndirectArguments { uint threadgroupsPerGrid[3]; };"
    "struct MTLDrawPatchIndirectArguments { uint patchCount, instanceCount, patchStart, baseInstance; };";
// <SceneKit/scn_metal>, from the documentation of SCNProgram. The numbers of the attributes are apksim's own, in the order of the names (UNDOCUMENTED).
static const char scene[] =
    "#define SCNVertexSemanticPosition 0\n#define SCNVertexSemanticNormal 1\n#define SCNVertexSemanticTangent 2\n#define SCNVertexSemanticColor 3\n#define SCNVertexSemanticSkinJoints 4\n"
    "#define SCNVertexSemanticSkinWeights 5\n#define SCNVertexSemanticTexcoord0 6\n#define SCNVertexSemanticTexcoord1 7\n#define SCNVertexSemanticTexcoord2 8\n#define SCNVertexSemanticTexcoord3 9\n"
    "struct SCNSceneBuffer { float4x4 viewTransform, inverseViewTransform, projectionTransform, viewProjectionTransform, viewToCubeTransform; float4 ambientLightingColor, fogColor; float3 fogParameters;"
    " float time, sinTime, cosTime, random01; };"
    "struct default_node_t { float4x4 modelTransform, inverseModelTransform, modelViewTransform, inverseModelViewTransform, normalTransform, modelViewProjectionTransform, inverseModelViewProjectionTransform;"
    " float2x3 boundingBox, worldBoundingBox; };";
static const struct { const char *name; MtKind kind; uint8_t size; } scalars[] = {
    {"void", MT_VOID, 0}, {"bool", MT_BOOL, 1}, {"char", MT_CHAR, 1}, {"uchar", MT_UCHAR, 1}, {"short", MT_SHORT, 2}, {"ushort", MT_USHORT, 2}, {"int", MT_INT, 4}, {"uint", MT_UINT, 4},
    {"long", MT_LONG, 8}, {"ulong", MT_ULONG, 8}, {"half", MT_HALF, 2}, {"float", MT_FLOAT, 4}, {"int8_t", MT_CHAR, 1}, {"uint8_t", MT_UCHAR, 1}, {"int16_t", MT_SHORT, 2}, {"uint16_t", MT_USHORT, 2},
    {"int32_t", MT_INT, 4}, {"uint32_t", MT_UINT, 4}, {"int64_t", MT_LONG, 8}, {"uint64_t", MT_ULONG, 8}, {"size_t", MT_ULONG, 8}, {"ptrdiff_t", MT_LONG, 8}, {"uintptr_t", MT_ULONG, 8}, {"bfloat", MT_HALF, 2}};
static bool scalar(const MtType *t) { return t->kind >= MT_BOOL && t->kind <= MT_FLOAT; }
static bool real(const MtType *t) { return t->kind == MT_FLOAT || t->kind == MT_HALF; }
static bool is_wide(const MtType *t) { return t->kind == MT_LONG || t->kind == MT_ULONG || t->kind == MT_POINTER || t->kind == MT_TEXTURE || t->kind == MT_SAMPLER; }
enum { MOST_SIZE = 1 << 28 };  // bytes of a type
static MtType *flatten(L *l, MtType *t) {
  int n = 0;
  switch (t->kind) {
    case MT_VOID: return t;
    case MT_VECTOR: n = t->n; break;
    case MT_MATRIX: n = t->n * t->rows; break;
    case MT_ARRAY: n = (int64_t)t->of->nflat * t->count > 4096 ? 0 : t->of->nflat * (int)t->count; break;
    case MT_STRUCT:
      for (int k = 0; k < t->nmembers; k++) {
        const MtType *of = t->members[k].type;
        if ((n += of->nflat) > 65536) wrong(l, tok(l), "the struct '%s' has more than 65536 numbers", t->name);
        t->holds_array |= of->kind == MT_ARRAY || of->kind == MT_ATOMIC || of->holds_array;
      }
      break;
    default: n = 1;
  }
  t->nflat = n;
  t->flat = room(l, sizeof *t->flat * (size_t)(n ? n : 1));
  if (t->kind == MT_VECTOR) for (int k = 0; k < n; k++) t->flat[k].type = t->of, t->flat[k].offset = t->of->size * (uint32_t)k;
  else if (t->kind == MT_MATRIX) for (int k = 0; k < n; k++) t->flat[k].type = t->of->of, t->flat[k].offset = t->of->size * (uint32_t)(k / t->rows) + t->of->of->size * (uint32_t)(k % t->rows);
  else if (t->kind == MT_ARRAY) for (int k = 0; k < n; k++) t->flat[k].type = t->of->flat[k % t->of->nflat].type, t->flat[k].offset = t->of->size * (uint32_t)(k / t->of->nflat) + t->of->flat[k % t->of->nflat].offset;
  else if (t->kind == MT_STRUCT) { int at = 0; for (int k = 0; k < t->nmembers; k++) for (int j = 0; j < t->members[k].type->nflat; j++, at++) t->flat[at].type = t->members[k].type->flat[j].type, t->flat[at].offset = t->members[k].offset + t->members[k].type->flat[j].offset; }
  else t->flat[0].type = t;
  return t;
}
static MtType *type(L *l, MtType want) {
  if (want.kind == MT_ARRAY && want.of->open) wrong(l, tok(l), "an array of '%s', which is not complete", want.of->name);
  spend(l, 10 + l->ntypes);
  for (int k = 0; k < l->ntypes; k++) {
    MtType *t = l->types[k];
    if (t->kind == want.kind && t->n == want.n && t->rows == want.rows && t->packed == want.packed && t->depth == want.depth && t->space == want.space && t->access == want.access && t->dims == want.dims && t->count == want.count && t->of == want.of && t->reference == want.reference && t->kind != MT_STRUCT) return t;
  }
  MtType *t = copy_of(l, &want, sizeof want);
  if (scalar(t) || t->kind == MT_VOID) for (size_t k = 0; k < 12; k++) if (scalars[k].kind == t->kind) t->size = scalars[k].size;
  if (t->kind == MT_POINTER || t->kind == MT_TEXTURE || t->kind == MT_SAMPLER) t->size = 8;
  if (t->kind == MT_ATOMIC) t->size = t->of->size;
  t->align = t->size ? t->size : 1;
  if (t->kind == MT_VECTOR) t->size = t->of->size * (t->packed || t->n != 3 ? t->n : 4), t->align = t->packed ? t->of->align : t->size;
  if (t->kind == MT_MATRIX) t->size = t->of->size * t->n, t->align = t->of->align;
  if (t->kind == MT_ARRAY) {
    if ((uint64_t)t->of->size * t->count > MOST_SIZE) wrong(l, tok(l), "an array of more than %d MB", MOST_SIZE >> 20);
    t->size = t->of->size * t->count, t->align = t->of->align;
  }
  if (t->of && (t->nesting = (uint8_t)(t->of->nesting + 1)) > 30) wrong(l, tok(l), "a type that is nested too deeply");
  *GROW(l, l->types, l->ntypes) = t;
  return flatten(l, t);
}
static MtType *basic(L *l, MtKind k) { return type(l, (MtType){.kind = k}); }
static MtType *vector(L *l, MtType *of, int n) { return n == 1 ? of : type(l, (MtType){.kind = MT_VECTOR, .of = of, .n = (uint8_t)n}); }
static MtType *matrix(L *l, MtType *of, int columns, int rows) { return type(l, (MtType){.kind = MT_MATRIX, .of = vector(l, of, rows), .n = (uint8_t)columns, .rows = (uint8_t)rows}); }
static MtType *unpacked(L *l, MtType *t) { return t->kind == MT_VECTOR && t->packed ? vector(l, t->of, t->n) : t; }
static MtType *element(MtType *t) { return t->kind == MT_VECTOR ? t->of : t->kind == MT_MATRIX ? t->of->of : t; }
static void name_type(const MtType *t, char s[80]) {
  char of[80] = "";
  s[0] = 0;
  if (t->kind == MT_VECTOR || t->kind == MT_ARRAY || t->kind == MT_POINTER || t->kind == MT_ATOMIC) name_type(t->of, of);
  if (t->kind == MT_MATRIX) name_type(t->of->of, of);
  if (t->kind <= MT_FLOAT) for (size_t k = 0; k < 12; k++) if (scalars[k].kind == t->kind) snprintf(s, 80, "%s", scalars[k].name);
  if (t->kind == MT_VECTOR) snprintf(s, 80, "%s%.60s%d", t->packed ? "packed_" : "", of, t->n);
  if (t->kind == MT_MATRIX) snprintf(s, 80, "%.60s%dx%d", of, t->n, t->rows);
  if (t->kind == MT_ARRAY) snprintf(s, 80, "%.60s[%u]", of, t->count);
  if (t->kind == MT_STRUCT) snprintf(s, 80, "%s", t->name);
  if (t->kind == MT_POINTER) snprintf(s, 80, "%.70s *", of);
  if (t->kind == MT_TEXTURE) snprintf(s, 80, "texture");
  if (t->kind == MT_SAMPLER) snprintf(s, 80, "sampler");
  if (t->kind == MT_ATOMIC) snprintf(s, 80, "atomic<%.60s>", of);
}
static const char *say(const MtType *t) {
  static _Thread_local char text[4][80];
  static _Thread_local int turn;
  char *s = text[turn++ & 3];
  name_type(t, s);
  return s;
}

static Token *tok(L *l) { return &l->tokens.t[l->at < l->tokens.n ? l->at : l->tokens.n - 1]; }  // behind the last one it is always the end
static Token *peek(L *l, int n) { int k = l->at + n; return &l->tokens.t[k < l->tokens.n ? k : l->tokens.n - 1]; }
static bool accept(L *l, const char *s) { if (!is(tok(l), s)) return false; l->at++; return true; }
static void expect(L *l, const char *s) { if (!accept(l, s)) wrong(l, tok(l), "expected '%s' before '%.*s'", s, tok(l)->len, tok(l)->at); }
static bool close_angle(L *l) { return accept(l, ">"); }  // ">>" is always read as two of them, as it may end two lists
static void word(L *l, char *out, size_t cap) {
  if (tok(l)->kind != T_NAME) wrong(l, tok(l), "expected a name before '%.*s'", tok(l)->len, tok(l)->at);
  name_of(tok(l), out, cap);
  l->at++;
}
static MtType *struct_named(L *l, const Token *t) {
  if (l->binding.type && is(t, l->binding.name)) return l->binding.type;
  for (int k = l->naliases - 1; k >= 0; k--) if (is(t, l->aliases[k].name)) return l->aliases[k].type;
  return NULL;
}
static int64_t constant_integer(L *l);
static MtType *parse_type(L *l, bool must);

static bool split_vector(L *l, const Token *t, MtType **out) {  // float3, half4x4, packed_uint2, uint
  char s[40];
  if (t->len >= 40) return false;
  name_of(t, s, sizeof s);
  bool packed = !strncmp(s, "packed_", 7);
  char *w = packed ? s + 7 : s;
  for (size_t k = 0; k < sizeof scalars / sizeof *scalars; k++) {
    size_t n = strlen(scalars[k].name);
    if (strncmp(w, scalars[k].name, n)) continue;
    const char *rest = w + n;
    if (!*rest) { if (packed) return false; *out = basic(l, scalars[k].kind); return true; }
    if (k >= 12 || !k) continue;
    if (rest[0] < '2' || rest[0] > '4') continue;
    if (!rest[1]) { *out = type(l, (MtType){.kind = MT_VECTOR, .of = basic(l, scalars[k].kind), .n = (uint8_t)(rest[0] - '0'), .packed = packed}); return true; }
    if (rest[1] == 'x' && rest[2] >= '2' && rest[2] <= '4' && !rest[3] && !packed) { *out = matrix(l, basic(l, scalars[k].kind), rest[0] - '0', rest[2] - '0'); return true; }
  }
  return false;
}
static const struct { const char *name; uint8_t dims; bool depth; } textures[] = {
    {"texture1d", GX_1D, 0}, {"texture1d_array", GX_1D_ARRAY, 0}, {"texture2d", GX_2D, 0}, {"texture2d_array", GX_2D_ARRAY, 0}, {"texture3d", GX_3D, 0}, {"texturecube", GX_CUBE, 0},
    {"texturecube_array", GX_CUBE_ARRAY, 0}, {"texture2d_ms", GX_2D_MS, 0}, {"texture2d_ms_array", GX_2D_MS_ARRAY, 0}, {"texture_buffer", GX_BUFFER, 0}, {"depth2d", GX_2D, 1},
    {"depth2d_array", GX_2D_ARRAY, 1}, {"depthcube", GX_CUBE, 1}, {"depthcube_array", GX_CUBE_ARRAY, 1}, {"depth2d_ms", GX_2D_MS, 1}, {"depth2d_ms_array", GX_2D_MS_ARRAY, 1}};
static int space_of(const Token *t) { return is(t, "thread") ? 0 : is(t, "device") ? 1 : is(t, "constant") ? 2 : is(t, "threadgroup") ? 3 : is(t, "threadgroup_imageblock") || is(t, "ray_data") || is(t, "object_data") ? 9 : -1; }
static MtType *one_type(L *l) {  // without qualifiers and stars; NULL: not a type
  Token *t = tok(l);
  if (t->kind != T_NAME) return NULL;
  MtType *v = NULL;
  if (is(t, "unsigned") || is(t, "signed")) {
    bool u = is(t, "unsigned");
    l->at++;
    MtKind k = MT_INT;
    if (is(tok(l), "char") || is(tok(l), "short") || is(tok(l), "int") || is(tok(l), "long")) k = is(tok(l), "char") ? MT_CHAR : is(tok(l), "short") ? MT_SHORT : is(tok(l), "long") ? MT_LONG : MT_INT, l->at++;
    return basic(l, u ? k + 1 : k);
  }
  if (is(t, "struct") && peek(l, 1)->kind == T_NAME) { l->at++; t = tok(l); }
  if ((v = struct_named(l, t))) { l->at++; return v; }
  if (split_vector(l, t, &v)) { l->at++; return v; }
  if (is(t, "sampler")) { l->at++; return basic(l, MT_SAMPLER); }
  if (is(t, "atomic_int") || is(t, "atomic_uint") || is(t, "atomic_bool") || is(t, "atomic_float") || is(t, "atomic_ulong")) {
    if (is(t, "atomic_ulong") || is(t, "atomic_bool")) wrong(l, t, "%.*s is not supported", t->len, t->at);
    l->at++;
    return type(l, (MtType){.kind = MT_ATOMIC, .of = basic(l, is(t, "atomic_int") ? MT_INT : is(t, "atomic_uint") ? MT_UINT : MT_FLOAT)});
  }
  if (!is(peek(l, 1), "<")) return NULL;
  if (is(t, "atomic")) {
    l->at += 2;
    MtType *of = parse_type(l, true);
    if (of->size != 4 || !scalar(of)) wrong(l, t, "atomic<%s> is not supported", say(of));
    if (!close_angle(l)) expect(l, ">");
    return type(l, (MtType){.kind = MT_ATOMIC, .of = of});
  }
  if (is(t, "vec") || is(t, "matrix") || is(t, "array")) {
    l->at += 2;
    MtType *of = parse_type(l, true);
    expect(l, ",");
    int a = (int)constant_integer(l), b = 0;
    if (is(t, "matrix")) { expect(l, ","); b = (int)constant_integer(l); }
    if (!close_angle(l)) expect(l, ">");
    if (!is(t, "array") && (a < 2 || a > 4 || (is(t, "matrix") && (b < 2 || b > 4)))) wrong(l, t, "a vector has 2, 3 or 4 components");
    if (!is(t, "array") && !scalar(of)) wrong(l, t, "a vector of '%s' is not supported", say(of));
    if (a < 0 || a > 1 << 24) wrong(l, t, "array size is out of range");
    return is(t, "vec") ? vector(l, of, a) : is(t, "matrix") ? matrix(l, of, a, b) : type(l, (MtType){.kind = MT_ARRAY, .of = of, .count = (uint32_t)a});
  }
  for (size_t k = 0; k < sizeof textures / sizeof *textures; k++) if (is(t, textures[k].name)) {
    l->at += 2;
    MtType x = {.kind = MT_TEXTURE, .dims = textures[k].dims, .depth = textures[k].depth, .of = parse_type(l, true)};
    if (!scalar(x.of)) wrong(l, t, "a texture of '%s' is not supported", say(x.of));
    if (accept(l, ",")) {
      expect(l, "access");
      expect(l, "::");
      x.access = is(tok(l), "sample") ? 0 : is(tok(l), "read") ? 1 : is(tok(l), "write") ? 2 : 3;
      l->at++;
    }
    if (!close_angle(l)) expect(l, ">");
    return type(l, x);
  }
  return NULL;
}
static bool qualifier(L *l, MtType *q) {
  Token *t = tok(l);
  int space = space_of(t);
  if (space == 9) wrong(l, t, "%.*s is not supported", t->len, t->at);
  if (space >= 0) { q->space = (uint8_t)space; q->n = 1; if (space == 2) q->constant = true; l->at++; return true; }
  if (is(t, "const")) { q->constant = true; l->at++; return true; }
  if (is(t, "constexpr")) { q->constant = q->packed = true; l->at++; return true; }
  if (is(t, "volatile") || is(t, "coherent") || is(t, "restrict") || is(t, "__restrict") || is(t, "typename") || is(t, "static") || is(t, "inline")) { l->at++; return true; }
  return false;
}
// The type with its qualifiers, stars and &. `q`: the qualifiers; its space also holds for a variable (q->n: one was given; q->packed: constexpr).
static MtType *full_type(L *l, MtType *q, bool must) {
  MtType own = {0};
  if (!q) q = &own;
  int from = l->at;
  while (qualifier(l, q)) {}
  MtType *t = one_type(l);
  if (!t) {
    if (must) wrong(l, tok(l), "unknown type name '%.*s'", tok(l)->len, tok(l)->at);
    l->at = from;
    return NULL;
  }
  while (qualifier(l, q)) {}
  while (is(tok(l), "*") || is(tok(l), "&")) {
    bool reference = is(tok(l), "&");
    l->at++;
    t = type(l, (MtType){.kind = MT_POINTER, .of = t, .space = q->space, .reference = reference});
    MtType after = {0};
    while (qualifier(l, &after)) {}
  }
  return t;
}
static MtType *parse_type(L *l, bool must) { deeper(l); MtType *t = full_type(l, NULL, must); l->deep--; return t; }

// [[ name(argument), ... ]], with or without the commas: into the member or the argument that it stands behind.
static void attributes(L *l, MtMember *m) {
  while (accept(l, "[[")) {
    while (!is(tok(l), "]]") && tok(l)->kind != T_END) {
      char what[48], text[48] = "";
      word(l, what, sizeof what);
      if (accept(l, "::")) word(l, what, sizeof what);
      int index = -1;
      if (accept(l, "(")) {
        if (tok(l)->kind == T_NAME) { bool number = false, own = !strcmp(what, "function_constant"); for (int k = 0; k < l->nglobals; k++) number |= !own && is(tok(l), l->globals[k].name); for (int k = 0; k < l->nenums; k++) number |= is(tok(l), l->enums[k].name); if (number) index = (int)constant_integer(l); else word(l, text, sizeof text); }
        else index = (int)constant_integer(l);
        if (accept(l, ",")) { while (!is(tok(l), ")") && tok(l)->kind != T_END) l->at++; }
        expect(l, ")");
      }
      if (!strcmp(what, "flat")) m->interpolation = GX_FLAT;
      else if (!strcmp(what, "center_perspective")) m->interpolation = GX_PERSPECTIVE;
      else if (!strcmp(what, "center_no_perspective")) m->interpolation = GX_LINEAR;
      else if (!strcmp(what, "centroid_perspective")) m->interpolation = GX_PERSPECTIVE, m->at = 1;
      else if (!strcmp(what, "centroid_no_perspective")) m->interpolation = GX_LINEAR, m->at = 1;
      else if (!strcmp(what, "sample_perspective")) m->interpolation = GX_PERSPECTIVE, m->at = 2;
      else if (!strcmp(what, "sample_no_perspective")) m->interpolation = GX_LINEAR, m->at = 2;
      else if (!strcmp(what, "invariant") || !strcmp(what, "raster_order_group") || !strcmp(what, "function_groups")) {}
      else if (!strcmp(what, "index") && !strcmp(m->role, "color")) m->index = index ? 8 : m->index;  // the second colour of blending with two
      else if (!strcmp(what, "function_constant") && text[0]) snprintf(m->text, sizeof m->text, "%s", text);
      else { snprintf(m->role, sizeof m->role, "%.39s", what); m->index = index; snprintf(m->text, sizeof m->text, "%s", text); }
      if (!accept(l, ",") && tok(l)->kind != T_NAME) break;  // [[user(locn1) flat]] too: Metal takes them without a comma
    }
    expect(l, "]]");
  }
}
static MtType *array_suffix(L *l, MtType *t) {
  int64_t counts[4];
  int n = 0;
  while (is(tok(l), "[") && n < 4) { l->at++; counts[n++] = is(tok(l), "]") ? 0 : constant_integer(l); expect(l, "]"); }
  while (n--) {
    if (counts[n] < 0 || counts[n] > 1 << 24) wrong(l, tok(l), "array size is out of range");
    t = type(l, (MtType){.kind = MT_ARRAY, .of = t, .count = (uint32_t)counts[n]});
  }
  return t;
}
static bool packed_attribute(L *l) {
  if (!accept(l, "__attribute__")) return false;
  expect(l, "(");
  expect(l, "(");
  if (!accept(l, "packed")) expect(l, "__packed__");
  expect(l, ")");
  expect(l, ")");
  return true;
}
static MtType *parse_struct(L *l) {  // after "struct"
  bool packed = packed_attribute(l);
  int64_t alignment = 0;
  if (accept(l, "alignas")) {
    expect(l, "(");
    alignment = constant_integer(l);
    expect(l, ")");
    if (alignment < 0 || alignment > 16 || (alignment & (alignment - 1))) wrong(l, tok(l), "unsupported struct alignment");
  }
  char name[48] = "";
  if (tok(l)->kind == T_NAME) word(l, name, sizeof name);
  MtMember none = {0};
  attributes(l, &none);
  if (!is(tok(l), "{")) { if (is(tok(l), ":")) wrong(l, tok(l), "a struct that inherits is not supported"); return NULL; }
  l->at++;
  MtType *t = room(l, sizeof *t);
  t->kind = MT_STRUCT, t->align = 1, t->open = true;
  snprintf(t->name, sizeof t->name, "%s", name);
  Alias a = {.type = t};
  snprintf(a.name, sizeof a.name, "%s", name);
  if (name[0]) *GROW(l, l->aliases, l->naliases) = a;
  while (!accept(l, "}")) {
    if (is(tok(l), "union") || is(tok(l), "struct") || is(tok(l), "enum") || is(tok(l), "static") || is(tok(l), "template")) if (!is(tok(l), "struct") || is(peek(l, 1), "{") || is(peek(l, 2), "{")) wrong(l, tok(l), "'%.*s' inside of a struct is not supported", tok(l)->len, tok(l)->at);
    MtMember first = {0};
    attributes(l, &first);
    MtType q = {0}, *base = full_type(l, &q, true);
    do {
      MtMember m = {.index = -1, .constant = q.constant};
      word(l, m.name, sizeof m.name);
      if (is(tok(l), "(")) wrong(l, tok(l), "functions of a struct are not supported");
      m.type = array_suffix(l, base);
      attributes(l, &m);
      m.type = array_suffix(l, m.type);
      if (accept(l, "=")) wrong(l, tok(l), "a member with a value of its own is not supported");
      if (m.type->open) wrong(l, tok(l), "a member of the type '%s', which is not complete", m.type->name);
      if (m.type->nesting >= t->nesting && (t->nesting = (uint8_t)(m.type->nesting + 1)) > 30) wrong(l, tok(l), "a type that is nested too deeply");
      *GROW(l, t->members, t->nmembers) = m;
    } while (accept(l, ","));
    expect(l, ";");
  }
  // The packed attribute can follow the closing brace. It changes the offsets and the
  // alignment of this record, without changing the layout inside a member.
  t->packed = packed_attribute(l) || packed;
  for (int k = 0; k < t->nmembers; k++) {
    MtMember *m = &t->members[k];
    uint32_t align = t->packed ? 1 : m->type->align;
    if (align > t->align) t->align = align;
    m->offset = (t->size + align - 1) & ~(align - 1);
    t->size = m->offset + m->type->size;
    if (t->size > MOST_SIZE) wrong(l, tok(l), "a struct of more than %d MB", MOST_SIZE >> 20);
  }
  if (!t->size) t->size = 1;
  if (alignment && alignment < t->align) wrong(l, tok(l), "alignas would weaken the natural alignment");
  if (alignment) t->align = (uint32_t)alignment;
  t->size = (t->size + t->align - 1) & ~(t->align - 1);
  t->open = false;
  return flatten(l, t);
}

// ---- Values ----
typedef struct {
  MtType *type;
  enum { V_COLUMNS, V_MEMORY, V_PICK, V_OPTION, V_VOID } where;
  int *r;                 // COLUMNS: one for each number (the first of two for a wide one). PICK: those that `pick` chooses from
  int address, offset;    // MEMORY: a wide column, and bytes
  bool swizzled, assignable, literal;
  uint8_t sw[4];          // MEMORY: which elements of the vector there
  int pick, picks;        // PICK: column with the number of the wanted element, of so many
  int space;
  int option;             // OPTION: of a call that samples: 'l' level, 'b' bias, 'g' gradient, 'c' clamp, 'o' component
  int more[6];
} Val;
typedef struct { char name[48]; Val v; bool constant; } Var;
typedef struct { int *at; int n, cap; } Patches;
typedef struct G {
  L *l;
  GxProgram *p;
  Var *vars; int nvars, cap_vars;
  Patches breaks, continues, returns;
  bool in_loop, in_switch;
  Val result;
  MtType *returns_type;
  int stage;
  const MtValue *values; int nvalues;
  const char *taken[64]; int taken_len[64]; int ntaken;  // names that & is taken of
  Val specials[16]; char special[16][28]; int nspecials;
} G;
#define FAILG(...) wrong(g->l, tok(g->l), __VA_ARGS__)

static bool known(G *g, int slot, uint32_t *bits) { return apxg_known(g->p, slot, bits); }
static int num(G *g, uint32_t v) { return apxg_constant(g->p, v); }
static int fnum(G *g, float v) { uint32_t u; memcpy(&u, &v, 4); return apxg_constant(g->p, u); }
static void work(G *g) {  // before each operation
  spend(g->l, 100);
  if (g->p->wrong) FAILG("%s", g->p->wrong);
}
static int op_i(G *g, int op, int a, int b, int c, int i) {  // one number, wherever its operands are
  work(g);
  uint32_t x = 0, y = 0, z = 0, out;
  bool two = op >= GX_LADD && op < GX_FMA;
  if (!two && a >= 0 && known(g, a, &x) && (b < 0 || known(g, b, &y)) && (c < 0 || known(g, c, &z)) && apxg_fold(op, x, y, z, i, &out)) return num(g, out);
  int d = apxg_slots(g->p, op >= GX_LADD && op < GX_LEQ ? 2 : 1);
  apxg_emit(g->p, (GxInst){.op = (uint16_t)op, .d = d, .a = a, .b = b < 0 ? 0 : b, .c = c < 0 ? 0 : c, .i = i});
  return d;
}
static int op1(G *g, int op, int a) { return op_i(g, op, a, -1, -1, 0); }
static int op2(G *g, int op, int a, int b) { return op_i(g, op, a, b, -1, 0); }
static int op3(G *g, int op, int a, int b, int c) { return op_i(g, op, a, b, c, 0); }
static int wide_op(G *g, int op, int a, int b, int c, int i) {
  work(g);
  int d = apxg_slots(g->p, 2);
  apxg_emit(g->p, (GxInst){.op = (uint16_t)op, .d = d, .a = a, .b = b, .c = c, .i = i});
  return d;
}
static int move(G *g, const MtType *t, int d, int a) { work(g); if (d != a) apxg_emit(g->p, (GxInst){.op = is_wide(t) ? GX_LMOV : GX_MOV, .d = d, .a = a}); return d; }
static int *regs(G *g, int n) { return brief(g->l, sizeof(int) * (size_t)(n ? n : 1)); }
static void whole(G *g, const MtType *t) { if (t->open) FAILG("a value of the type '%s', which is not complete", t->name); }  // as in the size of an array that is a member of the struct
static Val columns(G *g, MtType *t) { whole(g, t); Val v = {.type = t, .r = regs(g, t->nflat), .space = -1}; return v; }
static Val fresh(G *g, MtType *t) { Val v = columns(g, t); for (int k = 0; k < t->nflat; k++) v.r[k] = apxg_slots(g->p, is_wide(t->flat[k].type) ? 2 : 1); return v; }
static Val one(G *g, MtType *t, int r) { Val v = columns(g, t); v.r[0] = r; return v; }
static MtType *T(G *g, MtKind k) { return basic(g->l, k); }

static int load_scalar(G *g, const MtType *t, int address, int offset) {
  work(g);
  int op = t->kind == MT_ATOMIC ? GX_LD32 : t->kind == MT_BOOL || t->kind == MT_UCHAR ? GX_LD8U : t->kind == MT_CHAR ? GX_LD8S : t->kind == MT_USHORT ? GX_LD16U : t->kind == MT_SHORT ? GX_LD16S : t->kind == MT_HALF ? GX_LDH : is_wide(t) ? GX_LD64 : GX_LD32;
  int d = apxg_slots(g->p, op == GX_LD64 ? 2 : 1);
  apxg_emit(g->p, (GxInst){.op = (uint16_t)op, .d = d, .a = address, .i = offset});
  return d;
}
static void store_scalar(G *g, const MtType *t, int address, int offset, int r) {
  work(g);
  int op = t->size == 1 ? GX_ST8 : t->kind == MT_HALF ? GX_STH : t->size == 2 ? GX_ST16 : is_wide(t) ? GX_ST64 : GX_ST32;
  apxg_emit(g->p, (GxInst){.op = (uint16_t)op, .a = address, .b = r, .i = offset});
}
static int flat_offset(const Val *v, int k) { return v->offset + (int)(v->swizzled ? v->type->of->size * v->sw[k] : v->type->flat[k].offset); }
static Val read_value(G *g, Val v) {  // its numbers in columns
  if (v.where == V_COLUMNS) return v;
  if (v.where == V_VOID || v.where == V_OPTION) FAILG("this has no value");
  Val out = columns(g, unpacked(g->l, v.type));
  if (v.type->kind == MT_ARRAY && v.type->count > 64) FAILG("an array of %u elements cannot be copied here", v.type->count);
  for (int k = 0; k < v.type->nflat; k++) {
    if (v.where == V_MEMORY) out.r[k] = load_scalar(g, v.swizzled ? v.type->of : v.type->flat[k].type, v.address, flat_offset(&v, k));
    else {
      int r = v.r[k];
      for (int q = 1; q < v.picks; q++) {
        int hit = op2(g, GX_IEQ, v.pick, num(g, (uint32_t)q));
        int other = v.r[q * v.type->nflat + k];
        r = is_wide(v.type->flat[k].type) ? wide_op(g, GX_LSELECT, hit, other, r, 0) : op3(g, GX_SELECT, hit, other, r);
      }
      out.r[k] = r;
    }
  }
  return out;
}
static int convert(G *g, int r, const MtType *from, const MtType *to) {
  if (from->kind == MT_ATOMIC) from = from->of;
  if (from->kind == to->kind) return r;
  if (!scalar(from) || !scalar(to)) FAILG("cannot convert a value of type '%s' to '%s'", say(from), say(to));
  bool sf = from->kind == MT_CHAR || from->kind == MT_SHORT || from->kind == MT_INT || from->kind == MT_LONG;
  if (real(from) && real(to)) return r;
  if (to->kind == MT_BOOL) {
    if (real(from)) return op2(g, GX_FNE, r, fnum(g, 0));
    if (is_wide(from)) return op2(g, GX_LNE, r, apxg_constant64(g->p, 0));
    return op2(g, GX_INE, r, num(g, 0));
  }
  if (is_wide(to)) {
    if (is_wide(from)) return r;
    bool st = to->kind == MT_LONG;
    return wide_op(g, real(from) ? st ? GX_F2L : GX_F2UL : sf ? GX_SEXT64 : GX_ZEXT64, r, 0, 0, 0);
  }
  if (real(to)) {
    if (is_wide(from)) { int d = apxg_slots(g->p, 1); apxg_emit(g->p, (GxInst){.op = sf ? GX_L2F : GX_UL2F, .d = d, .a = r}); return d; }
    return op1(g, sf ? GX_S2F : GX_U2F, r);
  }
  bool st = to->kind == MT_CHAR || to->kind == MT_SHORT || to->kind == MT_INT;
  int bits = (int)to->size * 8;
  if (real(from)) return op_i(g, st ? GX_F2S : GX_F2U, r, -1, -1, bits);
  if (is_wide(from)) { int d = apxg_slots(g->p, 1); apxg_emit(g->p, (GxInst){.op = GX_TRUNC64, .d = d, .a = r}); r = d; }
  if (bits == 32 || (from->size < to->size && !sf)) return r;
  if (from->size < to->size && st) return r;
  return bits == 8 ? st ? op1(g, GX_SEXT8, r) : op2(g, GX_IAND, r, num(g, 255)) : st ? op1(g, GX_SEXT16, r) : op2(g, GX_IAND, r, num(g, 65535));
}
static bool same(const MtType *a, const MtType *b) {
  if (a == b) return true;
  if (a->kind != b->kind) return false;
  if (a->kind == MT_VECTOR) return a->n == b->n && a->of == b->of;
  if (a->kind == MT_POINTER) return same(a->of, b->of) || a->of->kind == MT_VOID || b->of->kind == MT_VOID;
  if (a->kind == MT_ARRAY) return a->count == b->count && same(a->of, b->of);
  if (a->kind == MT_TEXTURE) return a->dims == b->dims && a->depth == b->depth;
  return a->kind != MT_STRUCT && a->kind != MT_MATRIX;
}
static Val cast(G *g, Val v, MtType *t, bool explicit_) {
  t = unpacked(g->l, t);
  if (v.where == V_MEMORY && t->kind == MT_POINTER && v.type->kind == MT_ARRAY) {  // an array decays
    Val p = one(g, type(g->l, (MtType){.kind = MT_POINTER, .of = v.type->of, .space = (uint8_t)v.space}), wide_op(g, GX_ADDR, v.address, num(g, 0), v.offset, 0));
    return p;
  }
  if (same(v.type, t) && v.where == V_MEMORY && (t->kind == MT_ARRAY || t->kind == MT_STRUCT)) return v;
  v = read_value(g, v);
  if (same(v.type, t)) { v.type = t; return v; }
  if (t->kind == MT_POINTER && v.type->kind == MT_POINTER && explicit_) { v.type = t; return v; }
  if (t->kind == MT_POINTER && v.literal) return one(g, t, apxg_constant64(g->p, 0));
  if ((t->kind == MT_ULONG || t->kind == MT_LONG) && v.type->kind == MT_POINTER && explicit_) { v.type = t; return v; }
  Val out = columns(g, t);
  if (t->kind == MT_VECTOR && scalar(v.type)) { int r = convert(g, v.r[0], v.type, t->of); for (int k = 0; k < t->n; k++) out.r[k] = r; return out; }
  if (t->kind == MT_VECTOR && v.type->kind == MT_VECTOR && t->n == v.type->n) { for (int k = 0; k < t->n; k++) out.r[k] = convert(g, v.r[k], v.type->of, t->of); return out; }
  if (t->kind == MT_MATRIX && v.type->kind == MT_MATRIX && t->n == v.type->n && t->rows == v.type->rows) { for (int k = 0; k < t->nflat; k++) out.r[k] = convert(g, v.r[k], element(v.type), element(t)); return out; }
  if (scalar(t) && scalar(v.type)) { out.r[0] = convert(g, v.r[0], v.type, t); return out; }
  if (scalar(t) && v.type->kind == MT_ATOMIC) FAILG("an atomic is read with atomic_load_explicit");
  FAILG("cannot convert a value of type '%s' to '%s'", say(v.type), say(t));
}
static Val address_value(G *g, Val v) {
  if (v.where != V_MEMORY || v.swizzled) FAILG("cannot take the address of this expression");
  return one(g, type(g->l, (MtType){.kind = MT_POINTER, .of = v.type, .space = (uint8_t)(v.space < 0 ? 0 : v.space)}), wide_op(g, GX_ADDR, v.address, num(g, 0), v.offset, 0));
}
static Val at_pointer(G *g, Val p) { whole(g, p.type->of); return (Val){.type = p.type->of, .where = V_MEMORY, .address = p.r[0], .assignable = p.type->space != 2, .space = p.type->space}; }
// What is assigned may be made of the columns that it goes to, as in a.xy = a.yx: those that would be written before they are read get copies.
static Val kept_from(G *g, Val *to, Val from) {
  int n = to->type->nflat;
  Val out = from;
  bool own = false;
  int *r = to->r;
  int least = n ? r[0] : 0, most = least;
  bool exact = to->where == V_COLUMNS && n <= 16;
  for (int j = 1; j < n * (to->where == V_PICK ? to->picks : 1); j++) least = r[j] < least ? r[j] : least, most = r[j] > most ? r[j] : most;
  for (int k = 0; k < n; k++) {
    bool hit = false;
    if (exact) { for (int j = 0; j < k && !hit; j++) hit = r[j] == from.r[k] && r[j] != from.r[j]; }
    else hit = from.r[k] >= least && from.r[k] <= most && (to->where == V_PICK || from.r[k] != r[k]);
    if (!hit) continue;
    const MtType *s = to->type->flat[k].type;
    if (!own) { own = true; out = columns(g, from.type); memcpy(out.r, from.r, sizeof(int) * (size_t)n); }
    out.r[k] = move(g, s, apxg_slots(g->p, is_wide(s) ? 2 : 1), from.r[k]);
  }
  if (to->where == V_PICK && n && to->pick >= least && to->pick <= most) to->pick = move(g, T(g, MT_INT), apxg_slots(g->p, 1), to->pick);  // a[a.x] = b
  return out;
}
static void assign(G *g, Val to, Val from) {
  if (!to.assignable) FAILG("this expression is not assignable");
  from = cast(g, from, to.type, false);
  if (from.where == V_MEMORY) {
    if (to.where == V_MEMORY) {
      int a = wide_op(g, GX_ADDR, to.address, num(g, 0), to.offset, 0), b = wide_op(g, GX_ADDR, from.address, num(g, 0), from.offset, 0);
      apxg_emit(g->p, (GxInst){.op = GX_COPY, .a = a, .b = b, .i = (int)to.type->size});
      return;
    }
    from = read_value(g, from);
  }
  if (to.where != V_MEMORY) from = kept_from(g, &to, from);
  for (int k = 0; k < to.type->nflat; k++) {
    const MtType *s = to.type->flat[k].type;
    if (to.where == V_COLUMNS) move(g, s, to.r[k], from.r[k]);
    else if (to.where == V_MEMORY) store_scalar(g, to.swizzled ? to.type->of : s, to.address, flat_offset(&to, k), from.r[k]);
    else for (int q = 0; q < to.picks; q++) {
      int r = to.r[q * to.type->nflat + k], hit = op2(g, GX_IEQ, to.pick, num(g, (uint32_t)q));
      apxg_emit(g->p, (GxInst){.op = is_wide(s) ? GX_LSELECT : GX_SELECT, .d = r, .a = hit, .b = from.r[k], .c = r});
    }
  }
}
static bool holds_array(const MtType *t) { return t->kind == MT_ARRAY || t->kind == MT_ATOMIC || t->holds_array; }
static Val in_memory(G *g, MtType *t) {
  whole(g, t);
  uint32_t at = (g->p->private_bytes + 15) & ~15u;
  if ((uint64_t)at + t->size > 1 << 20) FAILG("too much memory for the variables of one thread");
  g->p->private_bytes = at + t->size;
  int d = apxg_slots(g->p, 2);
  apxg_emit(g->p, (GxInst){.op = GX_PRIVATE, .d = d, .i = (int)at});
  return (Val){.type = t, .where = V_MEMORY, .address = d, .assignable = true, .space = 0};
}
static Val variable(G *g, const char *name, MtType *t) {
  bool memory = holds_array(t);
  for (int k = 0; k < g->ntaken; k++) if (name && (int)strlen(name) == g->taken_len[k] && !memcmp(name, g->taken[k], (size_t)g->taken_len[k])) memory = true;
  Val v = memory ? in_memory(g, t) : fresh(g, unpacked(g->l, t));
  v.assignable = true;
  return v;
}
static void declare(G *g, const char *name, Val v) {
  spend(g->l, 20);
  if (g->nvars == g->cap_vars) g->vars = longer(g->l, g->vars, sizeof *g->vars * (size_t)g->nvars, sizeof *g->vars * (size_t)(g->cap_vars = g->cap_vars * 2 + 32));
  Var *x = &g->vars[g->nvars++];
  snprintf(x->name, sizeof x->name, "%s", name);
  x->v = v;
}

// ---- Expressions ----
static Val expression(G *g);
static Val assignment(G *g);
static Val ternary(G *g);
static Val unary(G *g);
static void statement(G *g);
static Val call_function(G *g, const Token *name, Val *args, int n);

static int truth(G *g, Val v) {
  v = read_value(g, v);
  if (v.type->kind == MT_POINTER) return op2(g, GX_LNE, v.r[0], apxg_constant64(g->p, 0));
  if (!scalar(v.type)) FAILG("a value of type '%s' is not a condition", say(v.type));
  return convert(g, v.r[0], v.type, T(g, MT_BOOL));
}
static Val part(G *g, Val v, MtType *t, int first, uint32_t offset) {  // a member, an element, a column
  if (v.where == V_COLUMNS) { Val m = columns(g, unpacked(g->l, t)); for (int k = 0; k < t->nflat; k++) m.r[k] = v.r[first + k]; m.assignable = v.assignable; return m; }
  if (v.where == V_MEMORY) { v.offset += (int)offset; v.type = t; return v; }
  Val m = columns(g, unpacked(g->l, t));
  m.r = regs(g, t->nflat * v.picks);
  for (int q = 0; q < v.picks; q++) for (int k = 0; k < t->nflat; k++) m.r[q * t->nflat + k] = v.r[q * v.type->nflat + first + k];
  m.where = V_PICK, m.pick = v.pick, m.picks = v.picks, m.assignable = v.assignable;
  return m;
}
static int integer_index(G *g, Val i) {
  i = read_value(g, i);
  if (!scalar(i.type) || real(i.type)) FAILG("an index has to be an integer");
  if (is_wide(i.type)) return convert(g, i.r[0], i.type, T(g, MT_INT));
  return i.r[0];
}
static Val index_value(G *g, Val v, Val at) {
  int i = integer_index(g, at);
  uint32_t n;
  if (v.type->kind == MT_POINTER) { v = read_value(g, v); Val p = at_pointer(g, v); p.address = wide_op(g, GX_ADDR, v.r[0], i, 0, (int)v.type->of->size); return p; }
  if (v.type->kind != MT_ARRAY && v.type->kind != MT_VECTOR && v.type->kind != MT_MATRIX) FAILG("a value of type '%s' cannot be indexed", say(v.type));
  if (v.type->kind == MT_VECTOR && v.where == V_MEMORY && v.swizzled) v = read_value(g, v);
  int count = v.type->kind == MT_ARRAY ? (int)v.type->count : v.type->n;
  if (known(g, i, &n) && (int)n >= 0 && (int)n < count) return part(g, v, v.type->of, v.type->of->nflat * (int)n, v.type->of->size * n);
  if (v.where == V_MEMORY) { v.address = wide_op(g, GX_ADDR, v.address, i, v.offset, (int)v.type->of->size); v.offset = 0; v.type = v.type->of; return v; }
  if (v.where == V_PICK) v = read_value(g, v);
  if (count > 64) FAILG("such an array cannot be indexed by a variable here");
  return (Val){.type = v.type->of, .where = V_PICK, .r = v.r, .pick = i, .picks = count, .assignable = v.assignable};
}
static Val member(G *g, Val v, const Token *name) {
  if (v.type->kind == MT_STRUCT) {
    int first = 0;
    for (int k = 0; k < v.type->nmembers; k++) {
      if (is(name, v.type->members[k].name)) return part(g, v, v.type->members[k].type, first, v.type->members[k].offset);
      first += v.type->members[k].type->nflat;
    }
  }
  if (v.type->kind == MT_VECTOR && name->len <= 4) {
    uint8_t sw[4];
    bool ok = true;
    for (int k = 0; k < name->len; k++) {
      const char *set = "xyzwrgba", *c = strchr(set, name->at[k]);
      ok &= c && *c;
      sw[k] = ok ? (uint8_t)((c - set) & 3) : 0;
      ok &= sw[k] < v.type->n;
    }
    if (ok) {
      MtType *t = vector(g->l, v.type->of, name->len);
      if (v.where == V_MEMORY) {
        Val m = v;
        if (name->len == 1) { m.offset += (int)v.type->of->size * (v.swizzled ? v.sw[sw[0]] : sw[0]); m.type = v.type->of; m.swizzled = false; return m; }
        m.type = t, m.swizzled = true;
        for (int k = 0; k < name->len; k++) m.sw[k] = v.swizzled ? v.sw[sw[k]] : sw[k];
        return m;
      }
      if (v.where == V_PICK) {
        Val m = v;
        m.type = t, m.r = regs(g, t->nflat * v.picks);
        for (int q = 0; q < v.picks; q++) for (int k = 0; k < t->nflat; k++) m.r[q * t->nflat + k] = v.r[q * v.type->nflat + sw[k]];
        return m;
      }
      Val m = columns(g, t);
      m.assignable = v.assignable;
      for (int k = 0; k < name->len; k++) m.r[k] = v.r[sw[k]];
      return m;
    }
  }
  FAILG("no member named '%.*s' in '%s'", name->len, name->at, say(v.type));
}

static MtType *promoted(G *g, MtType *t) { return t->kind < MT_INT ? T(g, MT_INT) : t; }
static MtType *common(G *g, Val *a, Val *b) {  // the type that both sides of an operator become
  MtType *x = unpacked(g->l, a->type), *y = unpacked(g->l, b->type);
  if (x->kind == MT_MATRIX || y->kind == MT_MATRIX) FAILG("invalid operands ('%s' and '%s')", say(x), say(y));
  if (x->kind == MT_VECTOR && y->kind == MT_VECTOR) {
    if (x->n != y->n) FAILG("invalid operands ('%s' and '%s')", say(x), say(y));
    return x->of->kind >= y->of->kind ? x : y;
  }
  MtType *v = x->kind == MT_VECTOR ? x : y->kind == MT_VECTOR ? y : NULL, *s = v == x ? y : x;
  if (v) {
    if (!scalar(s)) FAILG("invalid operands ('%s' and '%s')", say(x), say(y));
    return real(s) && !real(v->of) ? vector(g->l, s, v->n) : v;
  }
  if (!scalar(x) || !scalar(y)) FAILG("invalid operands ('%s' and '%s')", say(x), say(y));
  if (a->literal && !b->literal && real(x) && real(y)) return y;  // 0.5 beside a half is one
  if (b->literal && !a->literal && real(x) && real(y)) return x;
  x = promoted(g, x), y = promoted(g, y);
  return x->kind >= y->kind ? x : y;
}
static int narrow(G *g, int r, const MtType *t) {
  switch (t->kind) {
    case MT_CHAR: return op1(g, GX_SEXT8, r);
    case MT_UCHAR: return op2(g, GX_IAND, r, num(g, 255));
    case MT_SHORT: return op1(g, GX_SEXT16, r);
    case MT_USHORT: return op2(g, GX_IAND, r, num(g, 65535));
    case MT_BOOL: return op2(g, GX_INE, r, num(g, 0));
    default: return r;
  }
}
static bool is_signed(const MtType *t) { return t->kind == MT_CHAR || t->kind == MT_SHORT || t->kind == MT_INT || t->kind == MT_LONG; }
static int arithmetic(G *g, char o, const MtType *t, int a, int b) {  // two numbers of the type t; o: the operator, l and r for shifts
  if (real(t)) {
    int op = o == '+' ? GX_FADD : o == '-' ? GX_FSUB : o == '*' ? GX_FMUL : o == '/' ? GX_FDIV : -1;
    if (op < 0) FAILG("this operator does not take numbers of type '%s'", say(t));
    return op2(g, op, a, b);
  }
  bool s = is_signed(t);
  if (is_wide(t)) {
    int op = o == '+' ? GX_LADD : o == '-' ? GX_LSUB : o == '*' ? GX_LMUL : o == '/' ? s ? GX_LSDIV : GX_LUDIV : o == '%' ? s ? GX_LSREM : GX_LUREM : o == '&' ? GX_LAND : o == '|' ? GX_LOR : o == '^' ? GX_LXOR : o == 'l' ? GX_LSHL : s ? GX_LASHR : GX_LLSHR;
    return wide_op(g, op, a, b, 0, 0);
  }
  int op = o == '+' ? GX_IADD : o == '-' ? GX_ISUB : o == '*' ? GX_IMUL : o == '/' ? s ? GX_SDIV : GX_UDIV : o == '%' ? s ? GX_SREM : GX_UREM : o == '&' ? GX_IAND : o == '|' ? GX_IOR : o == '^' ? GX_IXOR : o == 'l' ? GX_SHL : s ? GX_ASHR : GX_LSHR;
  return narrow(g, op2(g, op, a, b), t);
}
static int compare(G *g, char o, const MtType *t, int a, int b) {  // = ! < > l(<=) g(>=)
  if (o == '>' || o == 'g') { int c = a; a = b; b = c; o = o == '>' ? '<' : 'l'; }
  bool s = is_signed(t), w = is_wide(t), f = real(t);
  int op = o == '=' ? f ? GX_FEQ : w ? GX_LEQ : GX_IEQ : o == '!' ? f ? GX_FNE : w ? GX_LNE : GX_INE : o == '<' ? f ? GX_FLT : w ? s ? GX_LSLT : GX_LULT : s ? GX_SLT : GX_ULT : f ? GX_FLE : w ? s ? GX_LSLE : GX_LULE : s ? GX_SLE : GX_ULE;
  return op2(g, op, a, b);
}
static Val dot_value(G *g, Val a, Val b) {
  int sum = -1;
  for (int k = 0; k < a.type->nflat; k++) {
    if (!real(element(a.type))) { int p = arithmetic(g, '*', element(a.type), a.r[k], b.r[k]); sum = sum < 0 ? p : arithmetic(g, '+', element(a.type), sum, p); }
    else sum = sum < 0 ? op2(g, GX_FMUL, a.r[k], b.r[k]) : op3(g, GX_FMA, a.r[k], b.r[k], sum);
  }
  return one(g, element(a.type), sum);
}
static Val binary(G *g, char o, Val a, Val b) {
  a = read_value(g, cast(g, a, a.type, false)), b = read_value(g, cast(g, b, b.type, false));
  if (a.type->kind == MT_POINTER || b.type->kind == MT_POINTER) {
    if (o == '+' && b.type->kind == MT_POINTER) { Val c = a; a = b; b = c; }
    if ((o == '+' || o == '-') && scalar(b.type)) {
      int i = integer_index(g, b);
      return one(g, a.type, wide_op(g, GX_ADDR, a.r[0], i, 0, (int)a.type->of->size * (o == '-' ? -1 : 1)));
    }
    if (o == '-' && b.type->kind == MT_POINTER) return one(g, T(g, MT_LONG), wide_op(g, GX_LSDIV, wide_op(g, GX_LSUB, a.r[0], b.r[0], 0, 0), apxg_constant64(g->p, a.type->of->size), 0, 0));
    FAILG("invalid operands ('%s' and '%s')", say(a.type), say(b.type));
  }
  if (a.type->kind == MT_MATRIX || b.type->kind == MT_MATRIX) {
    MtType *m = a.type->kind == MT_MATRIX ? a.type : b.type;
    if (a.type->kind == b.type->kind && (o == '+' || o == '-')) {
      if (a.type->n != b.type->n || a.type->rows != b.type->rows) FAILG("invalid operands ('%s' and '%s')", say(a.type), say(b.type));
      Val v = columns(g, m);
      for (int k = 0; k < m->nflat; k++) v.r[k] = op2(g, o == '+' ? GX_FADD : GX_FSUB, a.r[k], b.r[k]);
      return v;
    }
    if (scalar(a.type) || scalar(b.type)) {
      Val v = columns(g, m), s = cast(g, scalar(a.type) ? a : b, element(m), false), *x = scalar(a.type) ? &b : &a;
      if (o != '*' && !(o == '/' && x == &a)) FAILG("invalid operands ('%s' and '%s')", say(a.type), say(b.type));
      for (int k = 0; k < m->nflat; k++) v.r[k] = op2(g, o == '*' ? GX_FMUL : GX_FDIV, x->r[k], s.r[0]);
      return v;
    }
    if (o != '*') FAILG("invalid operands ('%s' and '%s')", say(a.type), say(b.type));
    int rows = a.type->kind == MT_MATRIX ? a.type->rows : 1, inner = a.type->n, columns_ = b.type->kind == MT_MATRIX ? b.type->n : 1, brows = b.type->kind == MT_MATRIX ? b.type->rows : b.type->n;
    if (inner != brows) FAILG("invalid operands ('%s' and '%s')", say(a.type), say(b.type));
    MtType *e = element(m), *t = rows == 1 ? vector(g->l, e, columns_) : columns_ == 1 && b.type->kind != MT_MATRIX ? vector(g->l, e, rows) : matrix(g->l, e, columns_, rows);
    Val v = columns(g, t);
    for (int c = 0; c < columns_; c++) for (int r = 0; r < rows; r++) {
      int sum = -1;
      for (int k = 0; k < inner; k++) { int x = a.r[k * rows + r], y = b.r[c * inner + k]; sum = sum < 0 ? op2(g, GX_FMUL, x, y) : op3(g, GX_FMA, x, y, sum); }
      v.r[c * rows + r] = sum;
    }
    return v;
  }
  MtType *t;
  if (o == 'l' || o == 'r') {
    t = a.type->kind == MT_VECTOR ? a.type : promoted(g, a.type);
    if (b.type->kind == MT_VECTOR && a.type->kind != MT_VECTOR) t = vector(g->l, a.type, b.type->n);
  } else t = common(g, &a, &b);
  bool literal = a.literal && b.literal;
  a = cast(g, a, t, false), b = cast(g, b, t, false);
  Val v = columns(g, t);
  if (element(t)->kind == MT_BOOL && !strchr("&|^", o)) FAILG("invalid operands ('%s' and '%s')", say(a.type), say(b.type));
  for (int k = 0; k < t->nflat; k++) v.r[k] = arithmetic(g, o, element(t), a.r[k], b.r[k]);
  v.literal = literal;
  return v;
}
static Val comparison(G *g, char o, Val a, Val b) {
  a = read_value(g, a), b = read_value(g, b);
  if (a.type->kind == MT_POINTER || b.type->kind == MT_POINTER) {
    a = cast(g, a, b.type->kind == MT_POINTER ? b.type : a.type, true), b = cast(g, b, a.type, true);
    return one(g, T(g, MT_BOOL), compare(g, o, T(g, MT_ULONG), a.r[0], b.r[0]));
  }
  MtType *t = common(g, &a, &b);
  a = cast(g, a, t, false), b = cast(g, b, t, false);
  Val v = columns(g, vector(g->l, T(g, MT_BOOL), t->nflat));
  for (int k = 0; k < t->nflat; k++) v.r[k] = compare(g, o, element(t), a.r[k], b.r[k]);
  return v;
}

// Both ways of ?:, && and || are worked out one after the other and one is chosen, unless they do something: then only the wanted one runs.
typedef struct { int insts, blocks, count, at, vars; } Mark;
static Mark mark(G *g) { return (Mark){g->p->ninsts, g->p->nblocks, g->p->blocks[g->p->nblocks - 1].count, g->l->at, g->nvars}; }
static bool harmless(G *g, Mark m, int columns_before) {
  if (g->p->nblocks != m.blocks) return false;
  for (int k = m.insts; k < g->p->ninsts; k++) {
    const GxInst *i = &g->p->insts[k];
    if ((i->op >= GX_ST8 && i->op <= GX_COPY) || i->op == GX_KILL || i->op >= GX_JUMP || (i->op == GX_TEX && g->p->texops[i->i].kind == GX_TEX_WRITE)) return false;
    if (i->op != GX_TEX && i->d < columns_before) return false;  // a variable was changed
  }
  return true;
}
static void go_back(G *g, Mark m) { g->p->ninsts = m.insts, g->p->nblocks = m.blocks, g->p->blocks[m.blocks - 1].count = m.count, g->l->at = m.at, g->nvars = m.vars; }
static void note(G *g, Patches *p, int at) { spend(g->l, 10); if (p->n == p->cap) p->at = longer(g->l, p->at, sizeof *p->at * (size_t)p->n, sizeof *p->at * (size_t)(p->cap = p->cap * 2 + 8)); p->at[p->n++] = at; }
static int branch(G *g, int condition) { return apxg_emit(g->p, (GxInst){.op = GX_BRANCH, .a = condition}); }  // both targets are set later
static int jump(G *g) { return apxg_emit(g->p, (GxInst){.op = GX_JUMP}); }
static void land(G *g, Patches *p, int from, int block) { for (int k = from; k < p->n; k++) g->p->insts[p->at[k]].i = block; p->n = from; }


static int target(G *g) {
  if (g->p->nblocks >= GX_MAX_BLOCKS) FAILG("a function of too many blocks");
  return apxg_block(g->p);
}
static void aim(G *g, int jump, int block) { g->p->insts[jump].i = block; }  // a function, as what gives the block may move the instructions
static Val operators(G *g, int level);
// `x` decides whether what follows is worked out; `other` is the result where it is not (NULL: the second half of ?: gives it).
static Val logic(G *g, int x, bool and) {
  Mark m = mark(g);
  int before = g->p->slots;
  Val b = operators(g, and ? 3 : 2);
  int y = truth(g, b);
  if (harmless(g, m, before)) return one(g, T(g, MT_BOOL), op2(g, and ? GX_IAND : GX_IOR, x, y));
  go_back(g, m);
  int out = apxg_slots(g->p, 1);
  move(g, T(g, MT_BOOL), out, x);
  int b1 = branch(g, x), then = target(g);
  y = truth(g, operators(g, and ? 3 : 2));
  move(g, T(g, MT_BOOL), out, y);
  int end = target(g);
  g->p->insts[b1].i = and ? then : end;
  g->p->insts[b1].b = and ? end : then;
  return one(g, T(g, MT_BOOL), out);
}
static MtType *either(G *g, Val *a, Val *b) {
  if (same(unpacked(g->l, a->type), unpacked(g->l, b->type))) return unpacked(g->l, a->type);
  if (a->type->kind == MT_POINTER) return a->type;
  if (b->type->kind == MT_POINTER) return b->type;
  return common(g, a, b);
}
static Val ternary_(G *g);
static Val ternary(G *g) { deeper(g->l); Val v = ternary_(g); g->l->deep--; return v; }
static Val ternary_(G *g) {
  Val c = operators(g, 1);
  if (!accept(g->l, "?")) return c;
  int x = truth(g, c);
  uint32_t sure;
  Mark m = mark(g);
  int before = g->p->slots;
  Val a = read_value(g, expression(g));
  expect(g->l, ":");
  Val b = read_value(g, assignment(g));
  MtType *t = either(g, &a, &b);
  if (harmless(g, m, before) && !known(g, x, &sure)) {
    a = cast(g, a, t, false), b = cast(g, b, t, false);
    Val v = columns(g, t);
    for (int k = 0; k < t->nflat; k++) {
      if (is_wide(t->flat[k].type)) v.r[k] = wide_op(g, GX_LSELECT, x, a.r[k], b.r[k], 0);
      else v.r[k] = op3(g, GX_SELECT, x, a.r[k], b.r[k]);
    }
    v.literal = a.literal && b.literal;
    return v;
  }
  go_back(g, m);
  Val out = fresh(g, t);
  out.assignable = true;
  int b1 = branch(g, x), then = target(g);
  assign(g, out, expression(g));
  int over = jump(g);
  expect(g->l, ":");
  int other = target(g);
  assign(g, out, assignment(g));
  int end = target(g);
  g->p->insts[b1].i = then, g->p->insts[b1].b = other, g->p->insts[over].i = end;
  out.assignable = false;
  return out;
}
static char shift_at(G *g) {  // ">>" and ">>=" are written as two words that touch
  Token *a = tok(g->l), *b = peek(g->l, 1);
  return is(a, ">") && b->glued ? is(b, ">") ? 'r' : is(b, ">=") ? 'R' : 0 : 0;
}
static Val operators(G *g, int level) {  // what binds as `level` does or closer: a chain of the same level goes on here, a closer one in a call
  static const struct { const char *s; char o; int level; } all[] = {{"||", 'O', 1}, {"&&", 'A', 2}, {"|", '|', 3}, {"^", '^', 4}, {"&", '&', 5}, {"==", '=', 6}, {"!=", '!', 6},
      {"<", '<', 7}, {">", '>', 7}, {"<=", 'l', 7}, {">=", 'g', 7}, {"<<", 'l', 8}, {"+", '+', 9}, {"-", '-', 9}, {"*", '*', 10}, {"/", '/', 10}, {"%", '%', 10}};
  Val a = unary(g);
  if (level > 10) return a;
  for (const int least = level;;) {
    char o = 0, shift = shift_at(g);
    if (shift == 'R') return a;
    if (shift) { if (least <= 8) o = 'r', level = 8; }
    else for (size_t k = 0; k < sizeof all / sizeof *all; k++) if (all[k].level >= least && is(tok(g->l), all[k].s)) o = all[k].o, level = all[k].level;
    if (!o) return a;
    g->l->at += shift ? 2 : 1;
    if (level <= 2) { a = logic(g, truth(g, a), level == 2); continue; }
    if (a.where == V_COLUMNS && a.assignable) {  // the other side may change the variable
      Val kept = columns(g, a.type);
      kept.literal = a.literal;
      memcpy(kept.r, a.r, sizeof(int) * (size_t)a.type->nflat);
      Mark m = mark(g);
      int before = g->p->slots;
      Val b = operators(g, level + 1);
      if (!harmless(g, m, before)) {
        go_back(g, m);
        for (int k = 0; k < a.type->nflat; k++) kept.r[k] = move(g, a.type->flat[k].type, apxg_slots(g->p, is_wide(a.type->flat[k].type) ? 2 : 1), a.r[k]);
        b = operators(g, level + 1);
      }
      a = level == 6 || level == 7 ? comparison(g, o, kept, b) : binary(g, o, kept, b);
      continue;
    }
    if (a.where != V_COLUMNS) a = cast(g, a, a.type, false);
    Val b = operators(g, level + 1);
    a = level == 6 || level == 7 ? comparison(g, o, a, b) : binary(g, o, a, b);
  }
}
static Val assignment_(G *g);
static Val assignment(G *g) { deeper(g->l); Val v = assignment_(g); g->l->deep--; return v; }
static Val assignment_(G *g) {
  Val a = ternary(g);
  Token *t = tok(g->l);
  char o = 0;
  if (shift_at(g) == 'R') o = 'r', g->l->at++;
  else if (t->kind == T_PUNCT && t->len == 2 && t->at[1] == '=' && strchr("+-*/%&|^", t->at[0])) o = t->at[0];
  else if (is(t, "<<=")) o = 'l';
  if (!o && !is(t, "=")) return a;
  g->l->at++;
  Val b = is(tok(g->l), "{") ? (Val){.type = a.type} : assignment(g);
  if (is(tok(g->l), "{")) FAILG("a list in braces is not supported here");
  if (o) b = binary(g, o, a, b);
  if (o && scalar(a.type) && scalar(b.type)) b = cast(g, b, a.type, false);
  assign(g, a, b);
  return a;
}
static Val expression(G *g) {
  Val v = assignment(g);
  while (accept(g->l, ",")) v = assignment(g);
  return v;
}
static int64_t constant_integer(L *l) {
  if (l->now) {  // a constant of the function may be in it
    uint32_t bits = 0;
    Val v = read_value(l->now, operators(l->now, is(peek(l, 1), ">") || is(peek(l, 1), ",") ? 11 : 8));
    if (!scalar(v.type) || is_wide(v.type) || !known(l->now, cast(l->now, v, basic(l, MT_INT), true).r[0], &bits)) wrong(l, tok(l), "this has to be a constant");
    return (int32_t)bits;
  }
  G g = {.l = l, .p = l->loose = apxg_program()};  // outside of functions: a program of its own that is thrown away
  l->now = &g;  // for numbers within this one
  Val v = read_value(&g, operators(&g, is(peek(l, 1), ">") || is(peek(l, 1), ",") ? 11 : 8));
  uint32_t bits = 0;
  bool ok = scalar(v.type) && known(&g, cast(&g, v, basic(l, MT_INT), true).r[0], &bits);
  l->now = NULL, l->loose = NULL;
  apxg_program_free(g.p);
  if (!ok) wrong(l, tok(l), "this has to be a constant");
  return (int32_t)bits;
}

// Values of an initialiser in braces.
static void fill_from_braces(G *g, Val to);
static void initial(G *g, Val to) {
  deeper(g->l);
  if (is(tok(g->l), "{")) fill_from_braces(g, to);
  else assign(g, to, assignment(g));
  g->l->deep--;
}
static void zero(G *g, Val to) {
  if (to.where == V_MEMORY && to.type->kind == MT_ARRAY && !to.type->nflat && to.type->size) {  // of more numbers than are looked at one by one
    if (to.type->size > GX_MAX_OWN) FAILG("too much memory for the variables of one thread");
    const void *zeros = apxg_data(g->p, brief(g->l, to.type->size), to.type->size);
    int a = wide_op(g, GX_ADDR, to.address, num(g, 0), to.offset, 0);
    apxg_emit(g->p, (GxInst){.op = GX_COPY, .a = a, .b = apxg_constant64(g->p, (uintptr_t)zeros), .i = (int)to.type->size});
    return;
  }
  for (int k = 0; k < to.type->nflat; k++) {
    const MtType *s = to.type->flat[k].type;
    int r = is_wide(s) ? apxg_constant64(g->p, 0) : num(g, 0);
    if (to.where == V_COLUMNS) move(g, s, to.r[k], r); else store_scalar(g, s, to.address, to.offset + (int)to.type->flat[k].offset, r);
  }
}
static void fill_from_braces(G *g, Val to) {
  expect(g->l, "{");
  zero(g, to);
  int n = to.type->kind == MT_ARRAY ? (int)to.type->count : to.type->kind == MT_STRUCT ? to.type->nmembers : to.type->kind == MT_VECTOR || to.type->kind == MT_MATRIX ? to.type->n : 1, k = 0;
  while (!accept(g->l, "}")) {
    if (k >= n) FAILG("too many values for '%s'", say(to.type));
    Val at = to;
    if (accept(g->l, ".")) {
      at = member(g, to, tok(g->l));
      for (int m = 0; m < to.type->nmembers; m++) if (to.type->kind == MT_STRUCT && is(tok(g->l), to.type->members[m].name)) k = m;
      g->l->at++;
      expect(g->l, "=");
    } else if (to.type->kind == MT_STRUCT) {
      int first = 0;
      for (int m = 0; m < k; m++) first += to.type->members[m].type->nflat;
      at = part(g, to, to.type->members[k].type, first, to.type->members[k].offset);
    } else if (n > 1 || to.type->kind == MT_ARRAY) at = part(g, to, to.type->of, to.type->of->nflat * k, to.type->of->size * (uint32_t)k);
    initial(g, at);
    k++;
    if (!accept(g->l, ",")) { expect(g->l, "}"); break; }
  }
}
// T(...) and T{...}
static Val construct(G *g, MtType *t, Val *args, int n) {
  t = unpacked(g->l, t);
  if (!n) { Val v = columns(g, t); for (int k = 0; k < t->nflat; k++) v.r[k] = is_wide(t->flat[k].type) ? apxg_constant64(g->p, 0) : num(g, 0); return v; }
  if (n == 1 && (t->kind != MT_MATRIX || args[0].type->kind == MT_MATRIX)) {
    Val v = read_value(g, args[0]);
    if (t->kind == MT_VECTOR && v.type->kind == MT_VECTOR && v.type->n > t->n) FAILG("cannot convert a value of type '%s' to '%s'", say(v.type), say(t));
    v = cast(g, v, t, true);
    v.literal = false;
    return v;
  }
  Val out = columns(g, t);
  if (t->kind == MT_MATRIX && n == 1) {  // the diagonal
    Val d = cast(g, args[0], element(t), true);
    for (int k = 0; k < t->nflat; k++) out.r[k] = k / t->rows == k % t->rows ? d.r[0] : num(g, 0);
    return out;
  }
  if (t->kind != MT_VECTOR && t->kind != MT_MATRIX) FAILG("no constructor of '%s' takes %d values", say(t), n);
  int at = 0;
  for (int k = 0; k < n; k++) {
    Val v = read_value(g, args[k]);
    if (!scalar(element(v.type)) || v.type->kind == MT_MATRIX) FAILG("no constructor of '%s' takes a '%s'", say(t), say(v.type));
    for (int j = 0; j < v.type->nflat; j++) {
      if (at == t->nflat) FAILG("too many values for '%s'", say(t));
      out.r[at++] = convert(g, v.r[j], element(v.type), element(t));
    }
  }
  if (at != t->nflat) FAILG("too few values for '%s'", say(t));
  return out;
}

// ---- What the language brings along ----
static const struct { const char *name; uint8_t args; int16_t op; } maths[] = {
    {"sin", 1, GX_SIN}, {"cos", 1, GX_COS}, {"tan", 1, GX_TAN}, {"asin", 1, GX_ASIN}, {"acos", 1, GX_ACOS}, {"atan", 1, GX_ATAN}, {"sinh", 1, GX_SINH}, {"cosh", 1, GX_COSH}, {"tanh", 1, GX_TANH},
    {"asinh", 1, GX_ASINH}, {"acosh", 1, GX_ACOSH}, {"atanh", 1, GX_ATANH}, {"exp", 1, GX_EXP}, {"exp2", 1, GX_EXP2}, {"exp10", 1, GX_EXP10}, {"log", 1, GX_LOG}, {"log2", 1, GX_LOG2}, {"log10", 1, GX_LOG10},
    {"sqrt", 1, GX_FSQRT}, {"rsqrt", 1, GX_FRSQRT}, {"floor", 1, GX_FFLOOR}, {"ceil", 1, GX_FCEIL}, {"trunc", 1, GX_FTRUNC}, {"rint", 1, GX_FRINT}, {"round", 1, GX_FROUND}, {"fract", 1, GX_FFRACT},
    {"fabs", 1, GX_FABS}, {"saturate", 1, GX_FSAT}, {"sign", 1, GX_FSIGN}, {"dfdx", 1, GX_DFDX}, {"dfdy", 1, GX_DFDY}, {"pow", 2, GX_POW}, {"powr", 2, GX_POW}, {"atan2", 2, GX_ATAN2}, {"fmod", 2, GX_FMOD},
    {"copysign", 2, GX_COPYSIGN}, {"nextafter", 2, GX_NEXTAFTER}, {"fdim", 2, GX_FDIM}, {"step", 2, GX_FSTEP}, {"fmin", 2, GX_FMIN}, {"fmax", 2, GX_FMAX}, {"fma", 3, GX_FMA}};
static const struct { const char *name; uint8_t args; int16_t real, sint, uint; } numbers[] = {  // for all numbers
    {"abs", 1, GX_FABS, GX_IABS, GX_MOV}, {"min", 2, GX_FMIN, GX_SMIN, GX_UMIN}, {"max", 2, GX_FMAX, GX_SMAX, GX_UMAX}, {"popcount", 1, -1, GX_POPCOUNT, GX_POPCOUNT}, {"clz", 1, -1, GX_CLZ, GX_CLZ},
    {"ctz", 1, -1, GX_CTZ, GX_CTZ}, {"reverse_bits", 1, -1, GX_REVERSE, GX_REVERSE}, {"mulhi", 2, -1, GX_SMULHI, GX_UMULHI}};
static MtType *widest(G *g, Val *a, int n) {  // the type that all arguments of such a function have
  MtType *t = unpacked(g->l, a[0].type);
  bool literal = a[0].literal;
  for (int k = 1; k < n; k++) {
    Val x = {.type = t, .literal = literal};
    if (same(t, unpacked(g->l, a[k].type))) { literal &= a[k].literal; continue; }
    t = common(g, &x, &a[k]);
    literal &= a[k].literal;
  }
  return t;
}
static MtType *real_of(G *g, MtType *t) { return real(element(t)) ? t : t->kind == MT_VECTOR ? vector(g->l, T(g, MT_FLOAT), t->n) : T(g, MT_FLOAT); }
static Val each(G *g, int op, MtType *t, Val *a, int n) {
  Val v = columns(g, t);
  for (int k = 0; k < t->nflat; k++) {
    if (op == GX_DFDX || op == GX_DFDY) { v.r[k] = apxg_slots(g->p, 1); apxg_emit(g->p, (GxInst){.op = (uint16_t)op, .d = v.r[k], .a = a[0].r[k]}); }
    else v.r[k] = op_i(g, op, a[0].r[k], n > 1 ? a[1].r[k] : -1, n > 2 ? a[2].r[k] : -1, 0);
  }
  return v;
}
static Val scale(G *g, Val v, int by) { Val o = columns(g, v.type); for (int k = 0; k < v.type->nflat; k++) o.r[k] = op2(g, GX_FMUL, v.r[k], by); return o; }
static Val nothing(G *g) { return (Val){.type = T(g, MT_VOID), .where = V_VOID}; }

// Functions of whole numbers that depend on how many bits these have.
static int low_bits(G *g, int r, const MtType *t) { return t->size == 4 ? r : op2(g, GX_IAND, r, num(g, (1u << (t->size * 8)) - 1)); }
static bool more_whole(G *g, const char *s, Val *a, int n, Val *out) {
  static const struct { const char *name; uint8_t args; } all[] = {{"clz", 1}, {"ctz", 1}, {"popcount", 1}, {"reverse_bits", 1}, {"mulhi", 2}, {"rotate", 2}, {"addsat", 2}, {"subsat", 2}, {"hadd", 2}, {"rhadd", 2},
      {"absdiff", 2}, {"mul24", 2}, {"mad24", 3}, {"madsat", 3}, {"extract_bits", 3}, {"insert_bits", 4}};
  size_t which = 0, many = sizeof all / sizeof *all;
  while (which < many && (strcmp(all[which].name, s) || all[which].args != n)) which++;
  if (which == many) return false;
  bool places = which >= 14;  // the last two arguments are places of bits
  MtType *t = places ? a[0].type : widest(g, a, n), *e = element(t);
  if (!scalar(e) || real(e) || e->kind == MT_BOOL || is_wide(e)) return false;
  bool small = e->size < 4, sign = is_signed(e);
  int bits = (int)e->size * 8;
  for (int q = 0; q < n - (places ? 2 : 0); q++) a[q] = cast(g, a[q], t, false);
  Val v = columns(g, t);
  int o = -1, c = -1;
  if (places) o = cast(g, a[n - 2], T(g, MT_UINT), true).r[0], c = cast(g, a[n - 1], T(g, MT_UINT), true).r[0];
  for (int k = 0; k < t->nflat; k++) {
    int x = a[0].r[k], y = n > 1 && !(places && n == 3) ? a[1].r[k] : -1, w = low_bits(g, x, e), r;
    int lo = num(g, sign ? 0u - (1u << (bits - 1)) : 0), hi = num(g, sign ? (1u << (bits - 1)) - 1 : bits == 32 ? ~0u : (1u << bits) - 1);
    switch (which) {
      case 0: r = op2(g, GX_ISUB, op1(g, GX_CLZ, w), num(g, 32 - (uint32_t)bits)); break;
      case 1: r = op2(g, GX_UMIN, op1(g, GX_CTZ, w), num(g, (uint32_t)bits)); break;
      case 2: r = op1(g, GX_POPCOUNT, w); break;
      case 3: r = op2(g, GX_LSHR, op1(g, GX_REVERSE, x), num(g, 32 - (uint32_t)bits)); break;
      case 4: r = small ? op2(g, sign ? GX_ASHR : GX_LSHR, op2(g, GX_IMUL, x, y), num(g, (uint32_t)bits)) : op2(g, sign ? GX_SMULHI : GX_UMULHI, x, y); break;
      case 5: { int by = op2(g, GX_IAND, y, num(g, (uint32_t)bits - 1)), rest = op2(g, GX_IAND, op2(g, GX_ISUB, num(g, (uint32_t)bits), by), num(g, (uint32_t)bits - 1)); r = op2(g, GX_IOR, op2(g, GX_SHL, w, by), op2(g, GX_LSHR, w, rest)); break; }
      case 6: case 7:
        r = op2(g, which == 6 ? GX_IADD : GX_ISUB, x, y);
        if (small) r = op2(g, GX_SMAX, op2(g, GX_SMIN, r, hi), lo);
        else if (!sign) r = which == 6 ? op3(g, GX_SELECT, op2(g, GX_ULT, r, x), hi, r) : op3(g, GX_SELECT, op2(g, GX_ULT, x, y), lo, r);
        else {  // too large when the sign of the sum is that of neither
          int flip = which == 6 ? op2(g, GX_IAND, op2(g, GX_IXOR, r, x), op2(g, GX_IXOR, r, y)) : op2(g, GX_IAND, op2(g, GX_IXOR, x, y), op2(g, GX_IXOR, r, x));
          r = op3(g, GX_SELECT, op2(g, GX_SLT, flip, num(g, 0)), op3(g, GX_SELECT, op2(g, GX_SLT, x, num(g, 0)), lo, hi), r);
        }
        break;
      case 8: r = op2(g, GX_IADD, op2(g, GX_IAND, x, y), op2(g, sign ? GX_ASHR : GX_LSHR, op2(g, GX_IXOR, x, y), num(g, 1))); break;
      case 9: r = op2(g, GX_ISUB, op2(g, GX_IOR, x, y), op2(g, sign ? GX_ASHR : GX_LSHR, op2(g, GX_IXOR, x, y), num(g, 1))); break;
      case 10: r = op3(g, GX_SELECT, op2(g, sign ? GX_SLT : GX_ULT, x, y), op2(g, GX_ISUB, y, x), op2(g, GX_ISUB, x, y)); break;
      case 11: case 12: r = op2(g, GX_IMUL, x, y); if (which == 12) r = op2(g, GX_IADD, r, a[2].r[k]); break;
      case 13: {  // in 64 bits, where nothing is too large
        int wide[5], from[5] = {x, y, a[2].r[k], lo, hi};
        for (int q = 0; q < 5; q++) wide[q] = wide_op(g, sign ? GX_SEXT64 : GX_ZEXT64, from[q], 0, 0, 0);
        int sum = wide_op(g, GX_LADD, wide_op(g, GX_LMUL, wide[0], wide[1], 0, 0), wide[2], 0, 0);
        r = op3(g, GX_SELECT, op2(g, sign ? GX_LSLT : GX_LULT, sum, wide[3]), lo, op3(g, GX_SELECT, op2(g, sign ? GX_LSLT : GX_LULT, wide[4], sum), hi, op1(g, GX_TRUNC64, sum)));
        break;
      }
      default: {
        int none = op2(g, GX_IEQ, c, num(g, 0)), rest = op2(g, GX_ISUB, num(g, 32), c);
        if (which == 14) r = op3(g, GX_SELECT, none, num(g, 0), op2(g, sign ? GX_ASHR : GX_LSHR, op2(g, GX_SHL, x, op2(g, GX_ISUB, rest, o)), rest));
        else {
          int m = op3(g, GX_SELECT, none, num(g, 0), op2(g, GX_SHL, op2(g, GX_LSHR, num(g, ~0u), rest), o));
          r = op2(g, GX_IOR, op2(g, GX_IAND, x, op1(g, GX_INOT, m)), op2(g, GX_IAND, op2(g, GX_SHL, y, o), m));
        }
      }
    }
    v.r[k] = small ? narrow(g, r, which == 10 ? basic(g->l, (MtKind)(e->kind + sign)) : e) : r;
  }
  if (which == 10 && sign) { MtType *u = basic(g->l, (MtKind)(e->kind + 1)); v.type = t->kind == MT_VECTOR ? vector(g->l, u, t->n) : u; }  // each signed kind stands before its unsigned one
  *out = v;
  return true;
}
static int to_srgb(G *g, int x) {
  int curve = op2(g, GX_FSUB, op2(g, GX_FMUL, op2(g, GX_POW, x, fnum(g, 1 / 2.4f)), fnum(g, 1.055f)), fnum(g, 0.055f));
  return op3(g, GX_SELECT, op2(g, GX_FLE, x, fnum(g, 0.0031308f)), op2(g, GX_FMUL, x, fnum(g, 12.92f)), curve);
}
static int from_srgb(G *g, int x) {
  int curve = op2(g, GX_POW, op2(g, GX_FMUL, op2(g, GX_FADD, x, fnum(g, 0.055f)), fnum(g, 1 / 1.055f)), fnum(g, 2.4f));
  return op3(g, GX_SELECT, op2(g, GX_FLE, x, fnum(g, 0.04045f)), op2(g, GX_FMUL, x, fnum(g, 1 / 12.92f)), curve);
}

static bool builtin(G *g, const Token *name, Val *a, int n, Val *out) {
  char s[48];
  name_of(name, s, sizeof s);
#define IS(x) (!strcmp(s, x))
  if (IS("discard_fragment")) { apxg_emit(g->p, (GxInst){.op = GX_KILL}); *out = nothing(g); return true; }
  if (IS("threadgroup_barrier") || IS("simdgroup_barrier")) {
    int b = apxg_emit(g->p, (GxInst){.op = GX_BARRIER});
    aim(g, b, target(g));
    *out = nothing(g);
    return true;
  }
  if (IS("atomic_thread_fence")) { *out = nothing(g); return true; }
  if (IS("is_helper_thread") || IS("simd_is_helper_thread")) { int d = apxg_slots(g->p, 1); apxg_emit(g->p, (GxInst){.op = GX_HELPER, .d = d}); *out = one(g, T(g, MT_BOOL), d); return true; }
  if (!strncmp(s, "atomic_", 7) && n) {
    static const struct { const char *name; int op; } ops[] = {{"load", GX_ATOMIC_LOAD}, {"store", GX_ATOMIC_STORE}, {"exchange", GX_ATOMIC_XCHG}, {"compare_exchange_weak", GX_ATOMIC_CAS}, {"fetch_add", GX_ATOMIC_ADD},
        {"fetch_sub", GX_ATOMIC_SUB}, {"fetch_and", GX_ATOMIC_AND}, {"fetch_or", GX_ATOMIC_OR}, {"fetch_xor", GX_ATOMIC_XOR}, {"fetch_min", GX_ATOMIC_SMIN}, {"fetch_max", GX_ATOMIC_SMAX}};
    char *tail = strstr(s, "_explicit");
    if (tail) *tail = 0;
    for (size_t k = 0; k < sizeof ops / sizeof *ops; k++) if (!strcmp(s + 7, ops[k].name)) {
      Val p = read_value(g, a[0]);
      if (p.type->kind != MT_POINTER || p.type->of->kind != MT_ATOMIC) FAILG("'%s' takes a pointer to an atomic", s);
      MtType *t = p.type->of->of;
      int op = ops[k].op, v = num(g, 0), c = v;
      if (op == GX_ATOMIC_SMIN && t->kind == MT_UINT) op = GX_ATOMIC_UMIN;
      if (op == GX_ATOMIC_SMAX && t->kind == MT_UINT) op = GX_ATOMIC_UMAX;
      if (op == GX_ATOMIC_ADD && t->kind == MT_FLOAT) op = GX_ATOMIC_FADD;
      if (op == GX_ATOMIC_SUB && t->kind == MT_FLOAT) FAILG("'%s' of a float is not supported", s);
      Val expected = {0};
      if (op == GX_ATOMIC_CAS) { if (n < 3) FAILG("'%s' takes more arguments", s); Val at = read_value(g, a[1]); if (at.type->kind != MT_POINTER || !same(at.type->of, t)) FAILG("'%s' takes a pointer to the expected number", s); expected = at_pointer(g, at); c = read_value(g, expected).r[0]; v = cast(g, a[2], t, false).r[0]; }
      else if (op != GX_ATOMIC_LOAD) { if (n < 2) FAILG("'%s' takes more arguments", s); v = cast(g, a[1], t, false).r[0]; }
      int d = apxg_slots(g->p, 1);
      apxg_emit(g->p, (GxInst){.op = GX_ATOMIC, .d = d, .a = p.r[0], .b = v, .c = c, .i = op});
      if (op == GX_ATOMIC_CAS) { assign(g, expected, one(g, t, d)); *out = one(g, T(g, MT_BOOL), op2(g, GX_IEQ, d, c)); return true; }
      *out = op == GX_ATOMIC_STORE ? nothing(g) : one(g, t, d);
      return true;
    }
    return false;
  }
  for (int k = 0; k < n; k++) if (a[k].where != V_OPTION && a[k].type->kind != MT_POINTER && a[k].type->kind != MT_STRUCT && !(a[k].where == V_MEMORY && a[k].type->kind == MT_ARRAY)) a[k] = read_value(g, a[k]);
  if (!n || !scalar(element(a[0].type))) {
    if (n != 1 || a[0].type->kind != MT_MATRIX) return false;
  }
  if (a[0].type->kind == MT_MATRIX) {
    MtType *m = a[0].type;
    if (IS("transpose")) { Val v = columns(g, matrix(g->l, element(m), m->rows, m->n)); for (int c = 0; c < m->n; c++) for (int r = 0; r < m->rows; r++) v.r[r * m->n + c] = a[0].r[c * m->rows + r]; *out = v; return true; }
    if (IS("determinant") && m->n == m->rows) {
      int *r = a[0].r;
#define DET2(a0, b0, c0, d0) op2(g, GX_FSUB, op2(g, GX_FMUL, a0, d0), op2(g, GX_FMUL, b0, c0))
      if (m->n == 2) { *out = one(g, element(m), DET2(r[0], r[2], r[1], r[3])); return true; }
      int minors[4], d = m->n, sum = -1;
      for (int skip = 0; skip < d; skip++) {  // along the first column
        int rows[3], q = 0;
        for (int k = 0; k < d; k++) if (k != skip) rows[q++] = k;
#define AT_(c, k) r[(c) * d + rows[k]]
        if (d == 3) minors[skip] = DET2(AT_(1, 0), AT_(2, 0), AT_(1, 1), AT_(2, 1));
        else {
          int x = op2(g, GX_FMUL, AT_(1, 0), DET2(AT_(2, 1), AT_(3, 1), AT_(2, 2), AT_(3, 2))), y = op2(g, GX_FMUL, AT_(2, 0), DET2(AT_(1, 1), AT_(3, 1), AT_(1, 2), AT_(3, 2))), z = op2(g, GX_FMUL, AT_(3, 0), DET2(AT_(1, 1), AT_(2, 1), AT_(1, 2), AT_(2, 2)));
          minors[skip] = op2(g, GX_FADD, op2(g, GX_FSUB, x, y), z);
        }
        int term = op2(g, GX_FMUL, r[skip], minors[skip]);
        sum = sum < 0 ? term : op2(g, skip & 1 ? GX_FSUB : GX_FADD, sum, term);
      }
      *out = one(g, element(m), sum);
      return true;
    }
    return false;
  }
  for (size_t k = 0; k < sizeof maths / sizeof *maths; k++) if (IS(maths[k].name)) {
    if (maths[k].args != n) FAILG("'%s' takes %d values, not %d", s, maths[k].args, n);
    MtType *t = real_of(g, widest(g, a, n));
    for (int q = 0; q < n; q++) a[q] = cast(g, a[q], t, false);
    *out = each(g, maths[k].op, t, a, n);
    return true;
  }
  if ((IS("sinpi") || IS("cospi") || IS("tanpi")) && n == 1) {
    MtType *t = real_of(g, a[0].type);
    Val x = scale(g, cast(g, a[0], t, false), fnum(g, 0x1.921fb6p1f));
    *out = each(g, s[0] == 's' ? GX_SIN : s[0] == 'c' ? GX_COS : GX_TAN, t, &x, 1);
    return true;
  }
  if (more_whole(g, s, a, n, out)) return true;
  if ((IS("abs") || IS("fabs")) && element(a[0].type)->kind == MT_UINT) { *out = a[0]; return true; }
  for (size_t k = 0; k < sizeof numbers / sizeof *numbers; k++) if (IS(numbers[k].name)) {
    if (n != numbers[k].args) FAILG("'%s' takes %d values, not %d", s, numbers[k].args, n);
    MtType *t = widest(g, a, n), *e = element(t);
    if (is_wide(e)) FAILG("'%s' of 64-bit integers is not supported", s);
    int op = real(e) ? numbers[k].real : is_signed(e) ? numbers[k].sint : numbers[k].uint;
    if (op < 0) FAILG("'%s' does not take '%s' here", s, say(t));
    for (int q = 0; q < n; q++) a[q] = cast(g, a[q], t, false);
    *out = each(g, op, t, a, n);
    return true;
  }
  if (IS("clamp") && n == 3) {
    MtType *t = widest(g, a, 3), *e = element(t);
    for (int q = 0; q < 3; q++) a[q] = cast(g, a[q], t, false);
    Val low[2] = {a[0], a[1]}, high[2] = {each(g, real(e) ? GX_FMAX : is_signed(e) ? GX_SMAX : GX_UMAX, t, low, 2), a[2]};
    *out = each(g, real(e) ? GX_FMIN : is_signed(e) ? GX_SMIN : GX_UMIN, t, high, 2);
    return true;
  }
  if ((IS("min3") || IS("max3") || IS("median3")) && n == 3) {
    MtType *t = widest(g, a, 3), *e = element(t);
    int lo = real(e) ? GX_FMIN : is_signed(e) ? GX_SMIN : GX_UMIN, hi = real(e) ? GX_FMAX : is_signed(e) ? GX_SMAX : GX_UMAX;
    for (int q = 0; q < 3; q++) a[q] = cast(g, a[q], t, false);
    if (s[1] == 'e') { Val x[2] = {each(g, lo, t, a, 2), each(g, hi, t, a, 2)}, y[2] = {x[1], a[2]}, z[2] = {x[0], each(g, lo, t, y, 2)}; *out = each(g, hi, t, z, 2); return true; }
    Val x[2] = {each(g, s[1] == 'i' ? lo : hi, t, a, 2), a[2]};
    *out = each(g, s[1] == 'i' ? lo : hi, t, x, 2);
    return true;
  }
  if (IS("mix") && n == 3) {
    MtType *t = real_of(g, widest(g, a, 2));
    for (int q = 0; q < 3; q++) a[q] = cast(g, a[q], t, false);
    Val v = columns(g, t);
    for (int k = 0; k < t->nflat; k++) v.r[k] = op3(g, GX_FMA, op2(g, GX_FSUB, a[1].r[k], a[0].r[k]), a[2].r[k], a[0].r[k]);
    *out = v;
    return true;
  }
  if (IS("smoothstep") && n == 3) {
    MtType *t = real_of(g, widest(g, a, 3));
    for (int q = 0; q < 3; q++) a[q] = cast(g, a[q], t, false);
    Val v = columns(g, t);
    for (int k = 0; k < t->nflat; k++) {
      int x = op1(g, GX_FSAT, op2(g, GX_FDIV, op2(g, GX_FSUB, a[2].r[k], a[0].r[k]), op2(g, GX_FSUB, a[1].r[k], a[0].r[k])));
      v.r[k] = op2(g, GX_FMUL, op2(g, GX_FMUL, x, x), op2(g, GX_FSUB, fnum(g, 3), op2(g, GX_FMUL, fnum(g, 2), x)));
    }
    *out = v;
    return true;
  }
  if (IS("select") && n == 3) {  // the second where the third is true
    MtType *t = widest(g, a, 2);
    a[0] = cast(g, a[0], t, false), a[1] = cast(g, a[1], t, false), a[2] = cast(g, a[2], t->kind == MT_VECTOR ? vector(g->l, T(g, MT_BOOL), t->n) : T(g, MT_BOOL), false);
    Val v = columns(g, t);
    for (int k = 0; k < t->nflat; k++) v.r[k] = is_wide(element(t)) ? wide_op(g, GX_LSELECT, a[2].r[k], a[1].r[k], a[0].r[k], 0) : op3(g, GX_SELECT, a[2].r[k], a[1].r[k], a[0].r[k]);
    *out = v;
    return true;
  }
  if ((IS("all") || IS("any")) && n == 1) {
    int r = -1;
    for (int k = 0; k < a[0].type->nflat; k++) { int b = convert(g, a[0].r[k], element(a[0].type), T(g, MT_BOOL)); r = r < 0 ? b : op2(g, IS("all") ? GX_IAND : GX_IOR, r, b); }
    *out = one(g, T(g, MT_BOOL), r);
    return true;
  }
  if ((IS("isnan") || IS("isinf") || IS("isfinite") || IS("isnormal") || IS("signbit")) && n == 1) {
    Val v = columns(g, vector(g->l, T(g, MT_BOOL), a[0].type->nflat));
    a[0] = cast(g, a[0], real_of(g, a[0].type), false);
    for (int k = 0; k < a[0].type->nflat; k++) {
      int x = a[0].r[k], m = op1(g, GX_FABS, x);
      v.r[k] = IS("isnan") ? op2(g, GX_FUNO, x, x) : IS("isinf") ? op2(g, GX_FEQ, m, fnum(g, INFINITY)) : IS("signbit") ? op2(g, GX_SLT, x, num(g, 0))
             : IS("isfinite") ? op2(g, GX_FLT, m, fnum(g, INFINITY)) : op2(g, GX_IAND, op2(g, GX_FLT, m, fnum(g, INFINITY)), op2(g, GX_FLE, fnum(g, FLT_MIN), m));
    }
    *out = v;
    return true;
  }
  if (IS("fwidth") && n == 1) {
    a[0] = cast(g, a[0], real_of(g, a[0].type), false);
    Val x = each(g, GX_DFDX, a[0].type, a, 1), y = each(g, GX_DFDY, a[0].type, a, 1), v = columns(g, a[0].type);
    for (int k = 0; k < v.type->nflat; k++) v.r[k] = op2(g, GX_FADD, op1(g, GX_FABS, x.r[k]), op1(g, GX_FABS, y.r[k]));
    *out = v;
    return true;
  }
  if ((IS("sincos") || IS("modf") || IS("frexp")) && n == 2) {
    MtType *t = real_of(g, a[0].type);
    a[0] = cast(g, a[0], t, false);
    Val second = a[1].type->kind == MT_POINTER ? at_pointer(g, read_value(g, a[1])) : a[1];
    if (IS("frexp")) {  // the exponent is in the bits; what is too small for a normal number is made larger first
      Val f = columns(g, t), whole = columns(g, t->kind == MT_VECTOR ? vector(g->l, T(g, MT_INT), t->n) : T(g, MT_INT));
      for (int k = 0; k < t->nflat; k++) {
        int x = a[0].r[k], tiny = op2(g, GX_FLT, op1(g, GX_FABS, x), fnum(g, FLT_MIN)), y = op3(g, GX_SELECT, tiny, op2(g, GX_FMUL, x, fnum(g, 0x1p24f)), x);
        int e = op2(g, GX_IAND, op2(g, GX_LSHR, y, num(g, 23)), num(g, 255)), plain = op2(g, GX_IAND, op2(g, GX_FNE, x, fnum(g, 0)), op2(g, GX_INE, e, num(g, 255)));
        f.r[k] = op3(g, GX_SELECT, plain, op2(g, GX_IOR, op2(g, GX_IAND, y, num(g, 0x807fffff)), num(g, 0x3f000000)), x);
        whole.r[k] = op3(g, GX_SELECT, plain, op2(g, GX_ISUB, e, op3(g, GX_SELECT, tiny, num(g, 150), num(g, 126))), num(g, 0));
      }
      *out = f;
      assign(g, second, whole);
      return true;
    }
    if (IS("sincos")) { *out = each(g, GX_SIN, t, a, 1); assign(g, second, each(g, GX_COS, t, a, 1)); return true; }
    Val w = each(g, GX_FTRUNC, t, a, 1), p[2] = {a[0], w};
    *out = each(g, GX_FSUB, t, p, 2);
    assign(g, second, w);
    return true;
  }
  if (IS("ldexp") && n == 2) { MtType *t = real_of(g, a[0].type); a[0] = cast(g, a[0], t, false), a[1] = cast(g, a[1], t, false); *out = each(g, GX_LDEXP, t, a, 2); return true; }
  // Geometry
  static const char *const shapes[] = {"dot", "cross", "length", "length_squared", "distance", "distance_squared", "normalize", "reflect", "refract", "faceforward"};
  int shape = -1;
  for (int k = 0; k < 10; k++) if (IS(shapes[k])) shape = k;
  if (shape >= 0) {
    static const uint8_t counts[] = {2, 2, 1, 1, 2, 2, 1, 2, 3, 3};
    if (n != counts[shape]) FAILG("'%s' takes %d values, not %d", s, counts[shape], n);
    MtType *t = widest(g, a, shape == 8 ? 2 : n), *e = element(t);
    if (!real(e) && shape) FAILG("'%s' takes numbers with a fraction", s);
    for (int q = 0; q < (shape == 8 ? 2 : n); q++) a[q] = cast(g, a[q], t, false);
    Val v = columns(g, t), d;
    switch (shape) {
      case 0: *out = dot_value(g, a[0], a[1]); return true;
      case 1:
        if (t->nflat != 3) FAILG("'cross' takes vectors of three");
        for (int k = 0; k < 3; k++) { int i = (k + 1) % 3, j = (k + 2) % 3; v.r[k] = op2(g, GX_FSUB, op2(g, GX_FMUL, a[0].r[i], a[1].r[j]), op2(g, GX_FMUL, a[0].r[j], a[1].r[i])); }
        break;
      case 2: case 3: d = dot_value(g, a[0], a[0]); *out = shape == 2 ? one(g, e, op1(g, GX_FSQRT, d.r[0])) : d; return true;
      case 4: case 5: d = each(g, GX_FSUB, t, a, 2); d = dot_value(g, d, d); *out = shape == 4 ? one(g, e, op1(g, GX_FSQRT, d.r[0])) : d; return true;
      case 6: d = dot_value(g, a[0], a[0]); v = scale(g, a[0], op1(g, GX_FRSQRT, d.r[0])); break;
      case 7: { d = dot_value(g, a[0], a[1]); int two = op2(g, GX_FMUL, d.r[0], fnum(g, -2)); for (int k = 0; k < t->nflat; k++) v.r[k] = op3(g, GX_FMA, a[1].r[k], two, a[0].r[k]); break; }
      case 8: {
        int eta = cast(g, a[2], e, false).r[0], c = dot_value(g, a[1], a[0]).r[0];
        int k2 = op2(g, GX_FSUB, fnum(g, 1), op2(g, GX_FMUL, op2(g, GX_FMUL, eta, eta), op2(g, GX_FSUB, fnum(g, 1), op2(g, GX_FMUL, c, c))));
        int f = op2(g, GX_FADD, op2(g, GX_FMUL, eta, c), op1(g, GX_FSQRT, op2(g, GX_FMAX, k2, fnum(g, 0)))), none = op2(g, GX_FLT, k2, fnum(g, 0));
        for (int k = 0; k < t->nflat; k++) v.r[k] = op3(g, GX_SELECT, none, fnum(g, 0), op2(g, GX_FSUB, op2(g, GX_FMUL, eta, a[0].r[k]), op2(g, GX_FMUL, f, a[1].r[k])));
        break;
      }
      case 9: { int c = op2(g, GX_FLT, dot_value(g, a[1], a[2]).r[0], fnum(g, 0)); for (int k = 0; k < t->nflat; k++) v.r[k] = op3(g, GX_SELECT, c, a[0].r[k], op1(g, GX_FNEG, a[0].r[k])); break; }
    }
    *out = v;
    return true;
  }
  bool packs_in = !strncmp(s, "pack_float_to_", 14) || !strncmp(s, "pack_half_to_", 13);
  if ((packs_in || !strncmp(s, "unpack_", 7)) && n != 1) return false;
  if (packs_in) a[0] = cast(g, a[0], real_of(g, a[0].type), false);
  else if (!strncmp(s, "unpack_", 7)) { if (!scalar(a[0].type)) FAILG("'%s' takes one number", s); a[0] = cast(g, a[0], T(g, MT_UINT), false); }
  if (packs_in || !strncmp(s, "unpack_", 7)) {  // colours whose parts have several sizes, and those with sRGB's curve
    static const struct { const char *in, *out; uint8_t parts, bits[4], at[4]; bool srgb; } mixed[] = {{"srgb_unorm4x8", "unorm4x8_srgb", 4, {8, 8, 8, 8}, {0, 8, 16, 24}, true}, {"unorm10a2", "unorm10a2", 4, {10, 10, 10, 2}, {0, 10, 20, 30}, false},
        {"unorm565", "unorm565", 3, {5, 6, 5}, {0, 5, 11}, false}};
    const char *kind = packs_in ? s + (s[5] == 'f' ? 14 : 13) : s + 7;
    for (int k = 0; k < 3; k++) if (packs_in ? !strcmp(kind, mixed[k].in) : !strncmp(kind, mixed[k].out, strlen(mixed[k].out)) && !strncmp(kind + strlen(mixed[k].out), "_to_", 4)) {
      if (packs_in && a[0].type->nflat != mixed[k].parts) FAILG("'%s' takes a vector of %d", s, mixed[k].parts);
      Val v = columns(g, vector(g->l, T(g, strstr(s, "_to_half") ? MT_HALF : MT_FLOAT), mixed[k].parts));
      int all = num(g, 0);
      for (int c = 0; c < mixed[k].parts; c++) {
        uint32_t max = (1u << mixed[k].bits[c]) - 1;
        int by = num(g, k == 2 ? (uint32_t)(11 - mixed[k].at[c]) : mixed[k].at[c]);
        if (packs_in) {
          int x = op1(g, GX_FSAT, a[0].r[c]);
          if (mixed[k].srgb && c < 3) x = to_srgb(g, x);
          x = op_i(g, GX_F2U, op1(g, GX_FRINT, op2(g, GX_FMUL, x, fnum(g, (float)max))), -1, -1, 32);
          all = op2(g, GX_IOR, all, op2(g, GX_SHL, x, by));
        } else {
          int x = op2(g, GX_FDIV, op1(g, GX_U2F, op2(g, GX_IAND, op2(g, GX_LSHR, a[0].r[0], by), num(g, max))), fnum(g, (float)max));
          v.r[c] = mixed[k].srgb && c < 3 ? from_srgb(g, x) : x;
        }
      }
      *out = packs_in ? one(g, T(g, k == 2 ? MT_USHORT : MT_UINT), all) : v;
      return true;
    }
  }
  static const struct { const char *name; int bits, bias; bool is_signed, normal; } packs[] = {{"unorm4x8", 8, 0, false, true}, {"snorm4x8", 8, 0, true, true}, {"unorm2x16", 16, 0, false, true}, {"snorm2x16", 16, 0, true, true}};
  if (packs_in) for (int k = 0; k < 4; k++) if (!strcmp(s + (s[5] == 'f' ? 14 : 13), packs[k].name)) {
    int r = num(g, 0), max = packs[k].is_signed ? (1 << (packs[k].bits - 1)) - 1 : (1 << packs[k].bits) - 1;
    if (a[0].type->nflat != 32 / packs[k].bits) FAILG("'%s' takes a vector of %d", s, 32 / packs[k].bits);
    for (int c = 0; c < 32 / packs[k].bits; c++) {
      int x = op2(g, GX_FMIN, op2(g, GX_FMAX, a[0].r[c], fnum(g, packs[k].is_signed ? -1 : 0)), fnum(g, 1));
      x = op_i(g, GX_F2S, op1(g, GX_FRINT, op2(g, GX_FMUL, x, fnum(g, (float)max))), -1, -1, 32);
      r = op2(g, GX_IOR, r, op2(g, GX_SHL, op2(g, GX_IAND, x, num(g, (1u << packs[k].bits) - 1)), num(g, (uint32_t)(c * packs[k].bits))));
    }
    *out = one(g, T(g, MT_UINT), r);
    return true;
  }
  if (!strncmp(s, "unpack_", 7)) for (int k = 0; k < 4; k++) {
    char w[40];
    bool half = strstr(s, "_to_half") != NULL;
    snprintf(w, sizeof w, "%s_to_%s", packs[k].name, half ? "half" : "float");
    if (strcmp(s + 7, w)) continue;
    int parts = 32 / packs[k].bits, max = packs[k].is_signed ? (1 << (packs[k].bits - 1)) - 1 : (1 << packs[k].bits) - 1;
    Val v = columns(g, vector(g->l, T(g, half ? MT_HALF : MT_FLOAT), parts));
    for (int c = 0; c < parts; c++) {
      int x = op2(g, GX_LSHR, a[0].r[0], num(g, (uint32_t)(c * packs[k].bits)));
      if (packs[k].is_signed) x = op2(g, GX_FMAX, op2(g, GX_FDIV, op1(g, GX_S2F, op1(g, packs[k].bits == 8 ? GX_SEXT8 : GX_SEXT16, x)), fnum(g, (float)max)), fnum(g, -1));
      else x = op2(g, GX_FDIV, op1(g, GX_U2F, op2(g, GX_IAND, x, num(g, (uint32_t)max))), fnum(g, (float)max));
      v.r[c] = x;
    }
    *out = v;
    return true;
  }
  return false;
}

// texture.method(...)
static Val texture_call(G *g, Val t, const Token *name, Val *a, int n) {
  char s[40];
  name_of(name, s, sizeof s);
  MtType *x = t.type, *e = x->of;
  t = read_value(g, t);
  GxTexOp o;
  memset(&o, -1, sizeof o);
  o.component = 0, o.lod_min = o.lod_max = 0, o.texture = t.r[0];
  bool array = x->dims == GX_1D_ARRAY || x->dims == GX_2D_ARRAY || x->dims == GX_CUBE_ARRAY || x->dims == GX_2D_MS_ARRAY, ms = x->dims == GX_2D_MS || x->dims == GX_2D_MS_ARRAY;
  int dims = x->dims == GX_1D || x->dims == GX_1D_ARRAY || x->dims == GX_BUFFER ? 1 : x->dims == GX_3D || x->dims == GX_CUBE || x->dims == GX_CUBE_ARRAY ? 3 : 2, k = 0;
  bool cube = x->dims == GX_CUBE || x->dims == GX_CUBE_ARRAY;
  MtType *u = T(g, MT_UINT), *f = T(g, MT_FLOAT);
  static const char *const sizes[] = {"get_width", "get_height", "get_depth", "get_array_size", "get_num_mip_levels", "get_num_samples"};
  for (int q = 0; q < 6; q++) if (IS(sizes[q])) {
    int d = apxg_slots(g->p, 1);
    o.kind = GX_TEX_SIZE;
    o.level = n ? cast(g, a[0], u, false).r[0] : num(g, 0);
    if (q < 4) o.value[q] = d; else if (q == 4) o.levels = d; else o.samples = d;
    apxg_emit(g->p, (GxInst){.op = GX_TEX, .i = apxg_texop(g->p, o)});
    return one(g, u, d);
  }
  if (IS("fence")) return nothing(g);
  bool compares = false;
  if (IS("sample") || IS("sample_compare") || IS("gather") || IS("gather_compare")) {
    if (!n || a[0].type->kind != MT_SAMPLER) FAILG("'%s' takes a sampler first", s);
    o.kind = IS("sample") ? GX_TEX_SAMPLE : IS("sample_compare") ? GX_TEX_COMPARE : IS("gather") ? GX_TEX_GATHER : GX_TEX_GATHER_COMPARE;
    compares = o.kind == GX_TEX_COMPARE || o.kind == GX_TEX_GATHER_COMPARE;
    o.sampler = read_value(g, a[k++]).r[0];
    if (k >= n) FAILG("'%s' takes coordinates", s);
    Val at = cast(g, a[k++], vector(g->l, f, dims), false);
    for (int q = 0; q < dims; q++) o.at[q] = at.r[q];
    if (array) { if (k >= n) FAILG("'%s' takes the element of the array", s); o.slice = cast(g, a[k++], u, false).r[0]; }
    if (compares) { if (k >= n) FAILG("'%s' takes a value to compare with", s); o.reference = cast(g, a[k++], f, false).r[0]; }
    for (; k < n; k++) {
      if (a[k].where == V_OPTION) {
        if (a[k].option == 'l') o.level = a[k].more[0];
        else if (a[k].option == 'b') o.bias = a[k].more[0];
        else if (a[k].option == 'g') for (int q = 0; q < 3; q++) o.dx[q] = a[k].more[q], o.dy[q] = a[k].more[q + 3];
        else if (a[k].option == 'o') o.component = (uint8_t)a[k].more[0];
        else if (a[k].option == 'c') { uint32_t lod; if (!known(g, a[k].more[0], &lod)) FAILG("min_lod_clamp with a variable is not supported"); memcpy(&o.lod_min, &lod, 4); }
      } else {
        Val by = cast(g, a[k], vector(g->l, T(g, MT_INT), dims), false);
        for (int q = 0; q < dims; q++) o.offset[q] = by.r[q];
      }
    }
    if (g->stage != 2 && o.level < 0 && o.dx[0] < 0) o.level = fnum(g, 0);  // there are no neighbours to compare with
  } else if (IS("read") || IS("write")) {
    o.kind = IS("read") ? GX_TEX_READ : GX_TEX_WRITE;
    if (o.kind == GX_TEX_WRITE) { if (n < 2) FAILG("'write' takes a color and coordinates"); Val c = cast(g, a[k++], vector(g->l, e, 4), false); for (int q = 0; q < 4; q++) o.value[q] = c.r[q]; }
    if (k >= n) FAILG("'%s' takes coordinates", s);
    int d = cube ? 2 : dims;
    Val at = cast(g, a[k++], vector(g->l, u, d), true);
    for (int q = 0; q < d; q++) o.at[q] = at.r[q];
    int zero_ = num(g, 0);
    if (cube) { if (k >= n) FAILG("'%s' takes the face", s); o.slice = cast(g, a[k++], u, false).r[0]; }
    if (array) { if (k >= n) FAILG("'%s' takes the element of the array", s); int i = cast(g, a[k++], u, false).r[0]; o.slice = cube ? op2(g, GX_IADD, op2(g, GX_IMUL, i, num(g, 6)), o.slice) : i; }
    if (k < n) { int last = cast(g, a[k++], u, false).r[0]; if (ms) o.sample = last; else o.level = last; }
    if (o.level < 0) o.level = zero_;
  } else FAILG("no member named '%s' in this texture", s);
  Val out = o.kind == GX_TEX_WRITE ? nothing(g) : fresh(g, x->depth && o.kind != GX_TEX_GATHER && !compares ? e : o.kind == GX_TEX_COMPARE ? e : vector(g->l, e, 4));
  if (o.kind != GX_TEX_WRITE) for (int q = 0; q < out.type->nflat; q++) o.value[q] = out.r[q];
  apxg_emit(g->p, (GxInst){.op = GX_TEX, .i = apxg_texop(g->p, o)});
  return out;
}

static int arguments(G *g, Val *a, int cap) {  // after "("
  int n = 0;
  if (accept(g->l, ")")) return 0;
  do {
    if (n == cap) FAILG("too many arguments");
    a[n++] = assignment(g);
  } while (accept(g->l, ","));
  expect(g->l, ")");
  return n;
}
static Val option(G *g, char kind) {  // level(x) and its like, in the arguments of a sample
  Val v = {.type = T(g, MT_VOID), .where = V_OPTION, .option = kind}, a[3];
  memset(v.more, -1, sizeof v.more);
  int n = arguments(g, a, 3);
  if (kind == 'g') {
    if (n != 2) FAILG("a gradient takes two values");
    for (int k = 0; k < 2; k++) { a[k] = read_value(g, a[k]); a[k] = cast(g, a[k], real_of(g, a[k].type), false); for (int q = 0; q < a[k].type->nflat && q < 3; q++) v.more[k * 3 + q] = a[k].r[q]; }
  } else {
    if (n != 1) FAILG("this takes one value");
    v.more[0] = cast(g, a[0], T(g, MT_FLOAT), false).r[0];
  }
  return v;
}
static void sampler_variable(G *g, const char *name);
static Val global_value(G *g, const Global *v) {
  L *l = g->l;
  if (v->type->kind == MT_SAMPLER) {
    int back = l->at;
    l->at = v->init;
    sampler_variable(g, v->name);
    l->at = back;
    return g->vars[--g->nvars].v;
  }
  if (v->constant >= 0) {
    const MtConstant *c = &l->constants[v->constant];
    const MtValue *given = NULL;
    for (int k = 0; k < g->nvalues; k++) if (g->values[k].name ? !strcmp(g->values[k].name, c->name) : g->values[k].index == c->index) given = &g->values[k];
    Val o = columns(g, v->type);
    for (int k = 0; k < v->type->nflat; k++) o.r[k] = num(g, given ? given->bits[k] : 0);
    return o;
  }
  int back = l->at, nvars = g->nvars;
  l->at = v->init;
  g->nvars = 0;  // names of the function are not seen from there; they come back as nothing here declares any
  Val to = holds_array(v->type) ? in_memory(g, v->type) : fresh(g, unpacked(l, v->type));
  to.assignable = true;
  int first = g->p->ninsts, slots = g->p->slots, blocks = g->p->nblocks, count = g->p->blocks[g->p->nblocks - 1].count;
  uint32_t private_before = g->p->private_bytes;
  if (to.where == V_COLUMNS && !is(tok(l), "{")) { Val x = cast(g, assignment(g), to.type, false); l->at = back; g->nvars = nvars; return read_value(g, x); }
  initial(g, to);
  l->at = back;
  g->nvars = nvars;
  if (to.where == V_COLUMNS || v->type->nflat == 0) return to;
  // An array of constants becomes memory of the program: the stores are looked at and taken back.
  uint8_t *bytes = brief(l, v->type->size);
  bool plain = g->p->nblocks == blocks;
  for (int k = first; k < g->p->ninsts && plain; k++) {
    const GxInst *i = &g->p->insts[k];
    if (i->op < GX_ST8 || i->op > GX_STH) { plain = false; break; }
    uint32_t bits;
    if (i->a != to.address || !known(g, i->b, &bits) || i->op == GX_ST64) { plain = false; break; }
    if (i->op == GX_STH) { float f; memcpy(&f, &bits, 4); bits = apxg_float_to_half(f); }
    size_t width = i->op == GX_ST8 ? 1 : i->op == GX_ST32 ? 4 : 2;
    int64_t place = (int64_t)i->i - to.offset;
    if (place < 0 || (uint64_t)place + width > v->type->size) { plain = false; break; }
    memcpy(bytes + place, &bits, width);
  }
  (void)slots;
  if (plain) {
    g->p->ninsts = first, g->p->blocks[g->p->nblocks - 1].count = count, g->p->private_bytes = private_before;
    const void *at = apxg_data(g->p, bytes, v->type->size);
    to.address = apxg_constant64(g->p, (uintptr_t)at);
  }
  to.assignable = false;
  to.space = 2;
  return to;
}
static MtType *template_argument(G *g) { expect(g->l, "<"); MtType *t = parse_type(g->l, true); if (!close_angle(g->l)) expect(g->l, ">"); return t; }

static Val enumerator(G *g, const Enumerator *e) { return one(g, e->type, is_wide(e->type) ? apxg_constant64(g->p, (uint64_t)e->value) : num(g, (uint32_t)e->value)); }
static Val primary(G *g) {
  L *l = g->l;
  Token *t = tok(l);
  spend(l, 20 + g->nvars + l->nenums + l->nglobals + l->nfuncs);
  if (t->kind == T_INT) {
    l->at++;
    if (t->suffix == 'l' || t->suffix == 'L') return one(g, T(g, t->suffix == 'L' ? MT_ULONG : MT_LONG), apxg_constant64(g->p, t->whole));
    Val v = one(g, T(g, t->suffix == 'u' || t->whole > INT32_MAX ? MT_UINT : MT_INT), num(g, (uint32_t)t->whole));
    v.literal = true;
    return v;
  }
  if (t->kind == T_FLOAT) {
    l->at++;
    Val v = one(g, T(g, t->suffix == 'h' ? MT_HALF : MT_FLOAT), fnum(g, (float)t->number));
    v.literal = t->suffix != 'h';
    return v;
  }
  if (accept(l, "(")) {
    Val v = expression(g);
    expect(l, ")");
    return v;
  }
  if (t->kind != T_NAME) FAILG("expected an expression before '%.*s'", t->len, t->at);
  if (is(t, "true") || is(t, "false")) { l->at++; return one(g, T(g, MT_BOOL), num(g, is(t, "true"))); }
  if (is(t, "nullptr") || is(t, "NULL")) { l->at++; Val v = one(g, T(g, MT_INT), num(g, 0)); v.literal = true; return v; }
  if (is(t, "sizeof")) { l->at++; expect(l, "("); MtType *x = parse_type(l, false); if (!x) x = expression(g).type; expect(l, ")"); return one(g, T(g, MT_UINT), num(g, x->size)); }
  if (is(t, "as_type")) {
    l->at++;
    MtType *to = template_argument(g);
    expect(l, "(");
    Val v = read_value(g, expression(g));
    expect(l, ")");
    if (same(v.type, to)) return v;
    const MtType *a = element(v.type), *b = element(to);
#define PLAIN(e) (scalar(e) || (e)->kind == MT_POINTER)
    if (!PLAIN(a) || !PLAIN(b)) FAILG("as_type from '%s' to '%s' is not supported", say(v.type), say(to));
    if (a->size == b->size ? v.type->nflat != to->nflat : v.type->size != to->size) FAILG("as_type: '%s' and '%s' have not the same size", say(v.type), say(to));
    Val o = columns(g, to);
    if (a->size == b->size) {
      for (int k = 0; k < to->nflat; k++) {
        int r = v.r[k];
        if (a->size == 2 && a->kind == MT_HALF) r = op1(g, GX_F2H, r); else if (a->size < 4) r = op2(g, GX_IAND, r, num(g, a->size == 1 ? 255 : 65535));
        o.r[k] = b->kind == MT_HALF ? op1(g, GX_H2F, r) : b->size < 4 ? narrow(g, r, b) : r;
      }
      return o;
    }
    Val m = in_memory(g, v.type);  // through memory
    m.assignable = true;
    assign(g, m, v);
    m.type = to;
    return read_value(g, m);
  }
  if (is(t, "static_cast") || is(t, "reinterpret_cast") || is(t, "const_cast")) {
    l->at++;
    MtType *to = template_argument(g);
    expect(l, "(");
    Val v = expression(g);
    expect(l, ")");
    v = cast(g, v, v.type, false);
    return cast(g, v, to, true);
  }
  // Variables, and what is in the source
  if (!is(peek(l, 1), "::")) {
    for (int k = g->nvars - 1; k >= 0; k--) if (is(t, g->vars[k].name)) { l->at++; return g->vars[k].v; }
  }
  for (int k = l->nenums - 1; k >= 0; k--) if (is(t, l->enums[k].name)) { l->at++; return enumerator(g, &l->enums[k]); }
  if (is(peek(l, 1), "::")) {
    Token *w = peek(l, 2);
    for (int k = l->nenums - 1; k >= 0; k--) if (is(w, l->enums[k].name)) { l->at += 3; return enumerator(g, &l->enums[k]); }
    if (is(t, "component")) { l->at += 3; Val v = {.type = T(g, MT_VOID), .where = V_OPTION, .option = 'o'}; v.more[0] = is(w, "y") ? 1 : is(w, "z") ? 2 : is(w, "w") ? 3 : 0; return v; }
    if (is(t, "mem_flags") || is(t, "memory_order") || is(t, "memory_scope")) { l->at += 3; return one(g, T(g, MT_INT), num(g, 0)); }
    if (is(t, "numeric_limits")) FAILG("numeric_limits is not supported");
    FAILG("unknown name '%.*s::%.*s'", t->len, t->at, w->len, w->at);
  }
  if (t->len > 13 && !strncmp(t->at, "memory_order_", 13)) { l->at++; return one(g, T(g, MT_INT), num(g, 0)); }
  static const struct { const char *name; float v; } consts[] = {{"M_PI_F", 0x1.921fb6p1f}, {"M_PI_2_F", 0x1.921fb6p0f}, {"M_PI_4_F", 0x1.921fb6p-1f}, {"M_1_PI_F", 0.318309886f}, {"M_2_PI_F", 0.636619772f}, {"M_2_SQRTPI_F", 1.128379167f},
      {"M_SQRT2_F", 1.414213562f}, {"M_SQRT1_2_F", 0.707106781f}, {"M_E_F", 2.718281828f}, {"M_LOG2E_F", 1.442695041f}, {"M_LOG10E_F", 0.434294482f}, {"M_LN2_F", 0.693147181f}, {"M_LN10_F", 2.302585093f}, {"INFINITY", INFINITY},
      {"NAN", NAN}, {"MAXFLOAT", FLT_MAX}, {"FLT_MAX", FLT_MAX}, {"FLT_MIN", FLT_MIN}, {"FLT_EPSILON", FLT_EPSILON}, {"HUGE_VALF", INFINITY}, {"HALF_MAX", 65504}};
  static const struct { const char *name; float v; } halves[] = {{"M_PI_H", 3.140625f}, {"M_PI_2_H", 1.5703125f}, {"M_SQRT2_H", 1.4140625f}, {"M_E_H", 2.71875f}};
  for (size_t k = 0; k < sizeof consts / sizeof *consts; k++) if (is(t, consts[k].name)) { l->at++; return one(g, T(g, MT_FLOAT), fnum(g, consts[k].v)); }
  for (size_t k = 0; k < sizeof halves / sizeof *halves; k++) if (is(t, halves[k].name)) { l->at++; return one(g, T(g, MT_HALF), fnum(g, halves[k].v)); }
  if (is(t, "INT_MAX") || is(t, "UINT_MAX") || is(t, "INT_MIN")) { l->at++; return one(g, T(g, is(t, "UINT_MAX") ? MT_UINT : MT_INT), num(g, is(t, "INT_MAX") ? INT32_MAX : is(t, "UINT_MAX") ? UINT32_MAX : 0x80000000)); }
  for (int k = 0; k < l->nglobals; k++) if (is(t, l->globals[k].name)) { l->at++; return global_value(g, &l->globals[k]); }
  int from = l->at;
  MtType *made = one_type(l);
  if (made) {
    if (is(tok(l), "{")) { Val v = holds_array(made) ? in_memory(g, made) : fresh(g, unpacked(l, made)); v.assignable = true; if (made->kind == MT_VECTOR || made->kind == MT_MATRIX || scalar(made)) { Val *a = brief(l, sizeof *a * 16); int n = 0; l->at++; while (!accept(l, "}")) { if (n == 16) FAILG("too many values"); a[n++] = assignment(g); if (!accept(l, ",")) { expect(l, "}"); break; } } return construct(g, made, a, n); } fill_from_braces(g, v); return v; }
    if (accept(l, "(")) { Val *a = brief(l, sizeof *a * 16); int n = arguments(g, a, 16); return construct(g, made, a, n); }
    FAILG("unexpected type name '%.*s'", l->tokens.t[from].len, l->tokens.t[from].at);
  }
  l->at++;
  if (is(tok(l), "(")) {
    if (is(t, "is_function_constant_defined")) {
      l->at++;
      bool defined = false;
      for (int k = 0; k < l->nconstants; k++) if (is(tok(l), l->constants[k].name)) for (int q = 0; q < g->nvalues; q++) defined |= g->values[q].name ? !strcmp(g->values[q].name, l->constants[k].name) : g->values[q].index == l->constants[k].index;
      l->at++;
      expect(l, ")");
      return one(g, T(g, MT_BOOL), num(g, defined));
    }
    l->at++;
    char kind = is(t, "level") ? 'l' : is(t, "bias") ? 'b' : is(t, "min_lod_clamp") ? 'c' : is(t, "gradient2d") || is(t, "gradient3d") || is(t, "gradientcube") ? 'g' : 0;
    bool own = false;
    for (int k = 0; k < l->nfuncs; k++) own |= is(t, l->funcs[k].name);
    if (kind && !own) return option(g, kind);
    Val *a = brief(l, sizeof *a * 24);  // not on the stack, as calls lie within calls
    int n = arguments(g, a, 24);
    Val out;
    if (own) return call_function(g, t, a, n);
    int place = l->at;
    l->at = from;  // a message names the line of the call
    if (!builtin(g, t, a, n, &out)) FAILG("use of undeclared function '%.*s', or one that is not supported", t->len, t->at);
    l->at = place;
    return out;
  }
  l->at--;
  FAILG("use of undeclared identifier '%.*s'", t->len, t->at);
}
static Val postfix(G *g) {
  L *l = g->l;
  Val v = primary(g);
  for (;;) {
    if (accept(l, "[")) { Val i = expression(g); expect(l, "]"); v = index_value(g, v, i); }
    else if (is(tok(l), ".") || is(tok(l), "->")) {
      if (accept(l, "->")) { v = read_value(g, v); if (v.type->kind != MT_POINTER) FAILG("'%s' is not a pointer", say(v.type)); v = at_pointer(g, v); }
      else l->at++;
      Token *name = tok(l);
      if (name->kind != T_NAME) FAILG("expected a member");
      l->at++;
      if (v.type->kind == MT_STRUCT && !strcmp(v.type->name, "SwiftUI_Layer") && is(name, "sample") && accept(l, "(")) {
        Val a[3] = {v};
        int n = 1 + arguments(g, a + 1, 2);
        Token whole = *name;
        whole.at = "SwiftUI_sample", whole.len = 14;
        v = call_function(g, &whole, a, n);
        continue;
      }
      if (v.type->kind == MT_TEXTURE && accept(l, "(")) { Val *a = brief(l, sizeof *a * 12); int n = arguments(g, a, 12); v = texture_call(g, v, name, a, n); }
      else if (v.type->kind == MT_ARRAY && is(name, "size") && accept(l, "(")) { expect(l, ")"); v = one(g, T(g, MT_UINT), num(g, v.type->count)); }
      else { l->at--; v = member(g, v, name); l->at++; }
    } else if (is(tok(l), "++") || is(tok(l), "--")) {
      Val old = read_value(g, v), kept = fresh(g, old.type), by = one(g, T(g, MT_INT), num(g, 1));
      by.literal = true;
      for (int k = 0; k < old.type->nflat; k++) move(g, old.type->flat[k].type, kept.r[k], old.r[k]);
      Val next = binary(g, is(tok(l), "++") ? '+' : '-', kept, by);
      assign(g, v, scalar(v.type) ? cast(g, next, v.type, false) : next);
      l->at++;
      v = kept;
    } else return v;
  }
}
static Val unary_(G *g);
static Val unary(G *g) { deeper(g->l); Val v = unary_(g); g->l->deep--; return v; }
static Val unary_(G *g) {
  L *l = g->l;
  Token *t = tok(l);
  if (is(t, "+")) { l->at++; return read_value(g, unary(g)); }
  if (is(t, "-") || is(t, "~") || is(t, "!")) {
    l->at++;
    Val v = read_value(g, unary(g));
    if (is(t, "!")) { if (v.type->kind == MT_VECTOR) { Val o = columns(g, vector(l, T(g, MT_BOOL), v.type->n)); for (int k = 0; k < v.type->n; k++) o.r[k] = op1(g, GX_NOT, convert(g, v.r[k], v.type->of, T(g, MT_BOOL))); return o; } return one(g, T(g, MT_BOOL), op1(g, GX_NOT, truth(g, v))); }
    MtType *e = element(v.type);
    if (!scalar(e)) FAILG("invalid argument type '%s'", say(v.type));
    if (scalar(v.type)) v = cast(g, v, promoted(g, v.type), false), e = v.type;
    Val o = columns(g, v.type);
    o.literal = v.literal;
    for (int k = 0; k < v.type->nflat; k++) o.r[k] = is(t, "-") ? real(e) ? op1(g, GX_FNEG, v.r[k]) : is_wide(e) ? wide_op(g, GX_LSUB, apxg_constant64(g->p, 0), v.r[k], 0, 0) : narrow(g, op1(g, GX_INEG, v.r[k]), e) : is_wide(e) ? wide_op(g, GX_LXOR, v.r[k], apxg_constant64(g->p, ~0ull), 0, 0) : narrow(g, op1(g, GX_INOT, v.r[k]), e);
    return o;
  }
  if (is(t, "*")) { l->at++; Val v = unary(g); v = read_value(g, cast(g, v, v.type, false)); if (v.type->kind != MT_POINTER) FAILG("'%s' is not a pointer", say(v.type)); return at_pointer(g, v); }
  if (is(t, "&")) { l->at++; return address_value(g, unary(g)); }
  if (is(t, "++") || is(t, "--")) {
    l->at++;
    Val v = unary(g), by = one(g, T(g, MT_INT), num(g, 1));
    by.literal = true;
    Val next = binary(g, is(t, "++") ? '+' : '-', v, by);
    assign(g, v, scalar(v.type) ? cast(g, next, v.type, false) : next);
    return v;
  }
  if (is(t, "(")) {
    int from = l->at++;
    MtType *to = parse_type(l, false);
    if (to && accept(l, ")") && !is(tok(l), "{")) { Val v = unary(g); v = cast(g, v, v.type, false); return to->kind == MT_VOID ? nothing(g) : cast(g, v, to, true); }
    l->at = from;
  }
  return postfix(g);
}

// ---- Statements ----
static void skip_balanced(L *l) {  // from an opening bracket to behind its end
  int deep = 0;
  do {
    Token *t = tok(l);
    spend(l, 5);
    if (t->kind == T_END) wrong(l, t, "a bracket is not closed");
    if (is(t, "(") || is(t, "{") || is(t, "[")) deep++;
    if (is(t, "[[")) deep += 2;
    if (is(t, ")") || is(t, "}") || is(t, "]")) deep--;
    if (is(t, "]]")) deep -= 2;
    l->at++;
  } while (deep > 0);
}
static void sampler_variable(G *g, const char *name) {  // constexpr sampler s(...);
  L *l = g->l;
  GxSampler s = {.wrap = {0, 0, 0}, .lod_max = FLT_MAX};
  bool braces = is(tok(l), "{");
  if (accept(l, "(") || accept(l, "{")) while (!accept(l, braces ? "}" : ")")) {
    char what[40], how[40] = "";
    word(l, what, sizeof what);
    float number[2] = {0, 0};
    if (accept(l, "::")) word(l, how, sizeof how);
    else if (accept(l, "(")) {
      for (int k = 0; !accept(l, ")"); k++) { Val v = cast(g, assignment(g), T(g, MT_FLOAT), false); uint32_t bits; if (known(g, v.r[0], &bits) && k < 2) memcpy(&number[k], &bits, 4); accept(l, ","); }
    }
#define W(x) (!strcmp(what, x))
#define H(x) (!strcmp(how, x))
    uint8_t mode = H("repeat") ? 2 : H("mirrored_repeat") ? 3 : H("clamp_to_zero") ? 4 : H("clamp_to_border") ? 5 : 0;
    if (W("coord")) s.pixels = H("pixel");
    else if (W("address")) s.wrap[0] = s.wrap[1] = s.wrap[2] = mode;
    else if (W("s_address")) s.wrap[0] = mode;
    else if (W("t_address")) s.wrap[1] = mode;
    else if (W("r_address")) s.wrap[2] = mode;
    else if (W("filter")) s.min = s.mag = H("linear") || H("bicubic");
    else if (W("min_filter")) s.min = H("linear");
    else if (W("mag_filter")) s.mag = H("linear");
    else if (W("mip_filter")) s.mip = H("linear") ? 2 : H("nearest") ? 1 : 0;
    else if (W("border_color")) s.border = H("opaque_white") ? 2 : H("opaque_black") ? 1 : 0;
    else if (W("compare_func")) s.compare = H("less") ? 1 : H("less_equal") ? 3 : H("greater") ? 4 : H("greater_equal") ? 6 : H("equal") ? 2 : H("not_equal") ? 5 : H("always") ? 7 : 0;
    else if (W("lod_clamp")) s.lod_min = number[0], s.lod_max = number[1];
    else if (!W("max_anisotropy")) FAILG("unknown property '%s' of a sampler", what);
    accept(l, ",");
  }
  GxProgram *p = g->p;
  work(g);
  Val v = one(g, T(g, MT_SAMPLER), apxg_slots(p, 2));
  apxg_bind(p, GX_IN_SAMPLER_CONSTANT, (uint32_t)apxg_sampler(p, s), 0, GX_UINT, v.r[0]);
  declare(g, name, v);
}
static bool declaration(G *g) {
  L *l = g->l;
  int start = l->at;
  MtType q = {0};
  while (qualifier(l, &q)) {}
  if (accept(l, "auto")) {
    bool reference = accept(l, "&"), pointer = !reference && accept(l, "*");
    char name[48];
    word(l, name, sizeof name);
    expect(l, "=");
    Val from = assignment(g);
    if (reference) {
      if (q.n && q.space != (from.space < 0 ? 0 : from.space)) FAILG("auto reference has the wrong address space");
      if (q.constant) from.assignable = false;
      declare(g, name, from);
      expect(l, ";");
      return true;
    }
    if (pointer && (from.type->kind != MT_POINTER || (q.n && from.type->space != q.space))) FAILG("incompatible auto pointer");
    from = cast(g, from, from.type, false);
    Val v = variable(g, name, from.type);
    assign(g, v, from);
    if (q.constant && !pointer) v.assignable = false;
    declare(g, name, v);
    expect(l, ";");
    return true;
  }
  MtType *base = full_type(l, &q, false);
  if (!base || tok(l)->kind != T_NAME) { l->at = start; return false; }
  for (;;) {
    char name[48];
    word(l, name, sizeof name);
    MtType *t = array_suffix(l, base);
    MtMember ignored = {0};
    attributes(l, &ignored);
    if (t->kind == MT_SAMPLER && (is(tok(l), "(") || is(tok(l), "{") || is(tok(l), ";"))) { sampler_variable(g, name); }
    else if (t->kind == MT_POINTER && t->reference) { expect(l, "="); declare(g, name, assignment(g)); }
    else if (q.n && q.space == 3 && t->kind != MT_POINTER) {  // shared by the threads of a group
      uint32_t at = (g->p->threadgroup_bytes + 15) & ~15u;
      if ((uint64_t)at + t->size > GX_MAX_OWN) FAILG("more than 1 MB of memory for a group of threads");
      g->p->threadgroup_bytes = at + t->size;
      Val v = {.type = t, .where = V_MEMORY, .address = apxg_slots(g->p, 2), .assignable = true, .space = 3};
      apxg_bind(g->p, GX_IN_THREADGROUP, 256 + at, 0, GX_UINT, v.address);
      declare(g, name, v);
    } else {
      if (t->kind == MT_ARRAY && !t->count) {  // the values say how many
        if (!is(tok(l), "=")) FAILG("the size of the array '%s' is missing", name);
        int back = l->at++, n = 0, deep = 0;
        for (; tok(l)->kind != T_END; l->at++) { Token *w = tok(l); spend(l, 5); if (is(w, "{") || is(w, "(") || is(w, "[")) { if (deep++ == 0) n = 1; } else if (is(w, "}") || is(w, ")") || is(w, "]")) { if (!--deep) break; } else if (deep == 1 && is(w, ",") && !is(peek(l, 1), "}")) n++; }
        l->at = back;
        t = type(l, (MtType){.kind = MT_ARRAY, .of = t->of, .count = (uint32_t)n});
      }
      if (t->kind == MT_VOID) FAILG("variable '%s' has no type", name);
      Val v = variable(g, name, t);
      if (accept(l, "=")) {
        if (is(tok(l), "{")) fill_from_braces(g, v);
        else {
          Val x = cast(g, assignment(g), v.type, false);
          uint32_t bits;
          bool fixed = q.constant && v.where == V_COLUMNS && x.where == V_COLUMNS;
          for (int k = 0; fixed && k < t->nflat; k++) fixed = !is_wide(t->flat[k].type) && known(g, x.r[k], &bits);
          if (fixed) v = x; else assign(g, v, x);  // a constant stays one, for the sizes of arrays
        }
      } else if (accept(l, "(")) { Val *a = brief(l, sizeof *a * 16); int n = arguments(g, a, 16); assign(g, v, construct(g, t, a, n)); }
      else if (is(tok(l), "{")) fill_from_braces(g, v);
      if (q.constant) v.assignable = false;
      declare(g, name, v);
    }
    if (!accept(l, ",")) break;
    while (is(tok(l), "*")) l->at++;
  }
  expect(l, ";");
  return true;
}
static void body_of_loop(G *g) {
  bool a = g->in_loop, b = g->in_switch;
  g->in_loop = true, g->in_switch = false;
  statement(g);
  g->in_loop = a, g->in_switch = b;
}
static void statement_(G *g);
static void statement(G *g) { deeper(g->l); work(g); statement_(g); g->l->deep--; }
static void statement_(G *g) {
  L *l = g->l;
  Token *t = tok(l);
  int vars = g->nvars;
  if (accept(l, ";")) return;
  if (accept(l, "{")) { while (!accept(l, "}")) { if (tok(l)->kind == T_END) FAILG("expected '}'"); statement(g); } g->nvars = vars; return; }
  if (is(t, "if")) {
    l->at++;
    accept(l, "constexpr");
    expect(l, "(");
    int x = truth(g, expression(g));
    expect(l, ")");
    uint32_t sure;
    int b = branch(g, x), then = target(g);
    if (known(g, x, &sure)) then = target(g);
    statement(g);
    int over = -1;
    if (is(tok(l), "else")) over = jump(g);
    int other = target(g);
    if (accept(l, "else")) { statement(g); aim(g, over, target(g)); }
    g->p->insts[b].i = then, g->p->insts[b].b = other;
    return;
  }
  if (is(t, "while")) {
    l->at++;
    int breaks = g->breaks.n, continues = g->continues.n, top = target(g);
    expect(l, "(");
    int b = branch(g, truth(g, expression(g)));
    expect(l, ")");
    aim(g, b, target(g));
    body_of_loop(g);
    land(g, &g->continues, continues, top);
    aim(g, jump(g), top);
    int end = target(g);
    g->p->insts[b].b = end;
    land(g, &g->breaks, breaks, end);
    return;
  }
  if (is(t, "do")) {
    l->at++;
    int breaks = g->breaks.n, continues = g->continues.n, top = target(g);
    body_of_loop(g);
    int test = target(g);
    land(g, &g->continues, continues, test);
    expect(l, "while");
    expect(l, "(");
    int b = branch(g, truth(g, expression(g)));
    expect(l, ")");
    expect(l, ";");
    int end = target(g);
    g->p->insts[b].i = top, g->p->insts[b].b = end;
    land(g, &g->breaks, breaks, end);
    return;
  }
  if (is(t, "for")) {
    l->at++;
    expect(l, "(");
    if (!accept(l, ";") && !declaration(g)) { expression(g); expect(l, ";"); }
    int breaks = g->breaks.n, continues = g->continues.n, top = target(g), b = -1;
    if (!is(tok(l), ";")) b = branch(g, truth(g, expression(g)));
    expect(l, ";");
    int step = l->at, deep = 0;
    while (!(is(tok(l), ")") && !deep)) { spend(l, 5); if (tok(l)->kind == T_END) FAILG("expected ')'"); if (is(tok(l), "(")) deep++; if (is(tok(l), ")")) deep--; l->at++; }
    l->at++;
    int body = target(g);
    body_of_loop(g);
    int after = l->at;
    land(g, &g->continues, continues, target(g));
    l->at = step;
    if (!is(tok(l), ")")) expression(g);
    l->at = after;
    aim(g, jump(g), top);
    int end = target(g);
    if (b >= 0) g->p->insts[b].i = body, g->p->insts[b].b = end;
    land(g, &g->breaks, breaks, end);
    g->nvars = vars;
    return;
  }
  if (is(t, "switch")) {
    l->at++;
    expect(l, "(");
    Val v = read_value(g, expression(g));
    v = cast(g, v, promoted(g, v.type), false);
    int x = apxg_slots(g->p, 1);
    move(g, v.type, x, v.r[0]);
    expect(l, ")");
    // First the comparisons, for which the body is looked through; then the body in one piece.
    int start = l->at, ncases = 0, deep = 0;
    struct { int at, branch; } *cases = brief(l, sizeof *cases * 128);
    if (!is(tok(l), "{")) FAILG("expected '{'");
    int fallback = -1;
    for (l->at = start; tok(l)->kind != T_END; l->at++) {
      Token *w = tok(l);
      spend(l, 5);
      if (is(w, "{")) deep++;
      if (is(w, "}") && !--deep) break;
      if (is(w, "switch") && deep) { while (!is(tok(l), "{") && tok(l)->kind != T_END) l->at++; skip_balanced(l); l->at--; continue; }
      if (is(w, "default")) fallback = l->at;
      if (is(w, "case")) {
        if (ncases == 128) FAILG("too many cases");
        cases[ncases].at = l->at++;
        int hit = op2(g, GX_IEQ, x, cast(g, ternary(g), v.type, false).r[0]);
        cases[ncases].branch = branch(g, hit);
        int next = target(g);
        g->p->insts[cases[ncases].branch].b = next;
        ncases++;
        l->at--;
      }
    }
    int none = jump(g), breaks = g->breaks.n, default_block = -1;
    target(g);
    l->at = start + 1;
    bool a = g->in_loop, b = g->in_switch;
    g->in_switch = true;
    while (!accept(l, "}")) {
      if (is(tok(l), "case")) {
        for (int k = 0; k < ncases; k++) if (cases[k].at == l->at) aim(g, cases[k].branch, target(g));
        l->at++;
        ternary(g);
        expect(l, ":");
      } else if (l->at == fallback) { default_block = target(g); l->at++; expect(l, ":"); }
      else statement(g);
    }
    g->in_loop = a, g->in_switch = b;
    int end = target(g);
    g->p->insts[none].i = default_block >= 0 ? default_block : end;
    land(g, &g->breaks, breaks, end);
    g->nvars = vars;
    return;
  }
  if (is(t, "break")) { if (!g->in_loop && !g->in_switch) FAILG("'break' outside of a loop"); l->at++; expect(l, ";"); note(g, &g->breaks, jump(g)); target(g); return; }
  if (is(t, "continue")) { if (!g->in_loop) FAILG("'continue' outside of a loop"); l->at++; expect(l, ";"); note(g, &g->continues, jump(g)); target(g); return; }
  if (is(t, "return")) {
    l->at++;
    if (!is(tok(l), ";")) {
      if (g->returns_type->kind == MT_VOID) FAILG("this function returns nothing");
      if (is(tok(l), "{")) fill_from_braces(g, g->result); else assign(g, g->result, assignment(g));
    } else if (g->returns_type->kind != MT_VOID) FAILG("this function has to return a value");
    expect(l, ";");
    note(g, &g->returns, jump(g));
    target(g);
    return;
  }
  if (is(t, "goto") || is(t, "asm") || is(t, "using") || is(t, "typedef") || is(t, "struct")) if (!is(t, "struct") || is(peek(l, 1), "{") || is(peek(l, 2), "{")) FAILG("'%.*s' inside of a function is not supported", t->len, t->at);
  if (is(t, "static") || (is(t, "[[") )) FAILG("'%.*s' is not supported here", t->len, t->at);
  if (declaration(g)) return;
  expression(g);
  expect(l, ";");
}

// ---- Functions ----
typedef struct { MtMember m; MtType q; int init; } Param;  // init: where the value is that it has without an argument, or 0
static bool takes_types(const Token *t) {
  static const char *const names[] = {"vec", "matrix", "array", "as_type", "static_cast", "reinterpret_cast", "numeric_limits"};
  for (size_t k = 0; k < sizeof names / sizeof *names; k++) if (is(t, names[k])) return true;
  return false;
}
static int parameters(L *l, Param *out, int cap) {  // after "("
  int n = 0;
  spend(l, 20);
  if (accept(l, ")")) return 0;
  if (is(tok(l), "void") && is(peek(l, 1), ")")) { l->at += 2; return 0; }
  do {
    if (n == cap) wrong(l, tok(l), "too many parameters");
    spend(l, 200);
    Param *p = &out[n++];
    memset(p, 0, sizeof *p);
    p->m.index = -1;
    p->m.type = full_type(l, &p->q, true);
    bool paren = accept(l, "(");  // thread float (&x)[4]
    if (paren) { accept(l, "&"); accept(l, "*"); }
    if (tok(l)->kind == T_NAME) word(l, p->m.name, sizeof p->m.name);
    if (paren) expect(l, ")");
    if (is(tok(l), "[")) {
      MtType *t = p->m.type;
      bool empty = is(peek(l, 1), "]");
      t = array_suffix(l, t);
      p->m.type = paren ? type(l, (MtType){.kind = MT_POINTER, .of = t, .space = p->q.space, .reference = true}) : t->kind == MT_ARRAY && (empty || p->q.n) ? type(l, (MtType){.kind = MT_POINTER, .of = t->of, .space = p->q.space}) : t;
    }
    attributes(l, &p->m);
    if (accept(l, "=")) {
      p->init = l->at;
      if (is(tok(l), ",") || is(tok(l), ")")) wrong(l, tok(l), "expected expression");
      while (!is(tok(l), ",") && !is(tok(l), ")")) {
        if (tok(l)->kind == T_END) wrong(l, tok(l), "expected ')'");
        if (is(tok(l), "(") || is(tok(l), "{") || is(tok(l), "[")) skip_balanced(l);
        else if (is(peek(l, 1), "<") && takes_types(tok(l))) {  // the commas in vec<float, 2> end nothing
          int deep = 0;
          do {
            l->at++;
            spend(l, 5);
            if (tok(l)->kind == T_END) wrong(l, tok(l), "expected '>'");
            deep += is(tok(l), "<") - is(tok(l), ">");
          } while (deep > 0);
          l->at++;
        } else spend(l, 5), l->at++;
      }
    }
  } while (accept(l, ","));
  expect(l, ")");
  return n;
}
static void find_taken(G *g, int from, int to) {  // names behind an & that stands alone
  spend(g->l, 2 * (int64_t)(to - from));
  Token *t = g->l->tokens.t;
  for (int k = from + 1; k < to; k++) if (is(&t[k], "&") && t[k + 1].kind == T_NAME) {
    const Token *before = &t[k - 1];
    if (before->kind == T_NAME && !is(before, "return")) continue;
    if (before->kind == T_INT || before->kind == T_FLOAT || is(before, ")") || is(before, "]")) continue;
    if (g->ntaken < 64) g->taken[g->ntaken] = t[k + 1].at, g->taken_len[g->ntaken++] = t[k + 1].len;
  }
}
static Val run_body(G *g, const Func *f, MtType *returns) {  // the parameters are declared, from g->nvars' old value on
  L *l = g->l;
  Patches returns_before = g->returns;
  Val result_before = g->result;
  MtType *type_before = g->returns_type;
  bool loop = g->in_loop, in_switch = g->in_switch;
  g->returns = (Patches){0};
  g->returns_type = returns;
  g->in_loop = g->in_switch = false;
  g->result = returns->kind == MT_VOID ? nothing(g) : variable(g, NULL, returns);
  l->at = f->body;
  statement(g);
  land(g, &g->returns, 0, target(g));
  Val out = g->result;
  out.assignable = false;
  g->returns = returns_before, g->result = result_before, g->returns_type = type_before, g->in_loop = loop, g->in_switch = in_switch;
  return out;
}
static int fits(G *g, const MtType *want, const Val *given, bool reference) {  // how badly; -1: not at all
  const MtType *a = unpacked(g->l, given->type);
  if (reference) return same(want->of, a) || same(want->of, given->type) ? 0 : -1;
  if (same(want, a)) return 0;
  if (scalar(want) && scalar(a)) return real(want) == real(a) ? 1 : 2;
  if (want->kind == MT_VECTOR && a->kind == MT_VECTOR && want->n == a->n) return 2;
  if (want->kind == MT_VECTOR && scalar(a)) return 3;
  if (want->kind == MT_POINTER && a->kind == MT_ARRAY) {
    if (same(want->of, a->of)) return 1;
    if (want->of->kind == MT_VOID && given->space == want->space) return 2;
  }
  if (want->kind == MT_POINTER && given->literal) return 2;
  return -1;
}
// Match T, T& and T* against the actual arguments. Every occurrence must
// deduce the same type, before any of the usual arithmetic conversions.
static int match_argument(G *g, MtType *want, const Val *given, MtType **deduced) {
  MtType *pattern = &g->l->unbound, *actual = given->type;
  if (want->kind == MT_POINTER && want->of == pattern) {
    if (want->reference) {
      if (want->space != (given->space < 0 ? 0 : given->space)) return -1;
    } else {
      if (actual->kind != MT_POINTER || actual->space != want->space) return -1;
      actual = actual->of;
    }
  } else if (want != pattern) return fits(g, want, given, want->reference);
  if (actual->kind == MT_VOID || actual->open || (*deduced && *deduced != actual)) return -1;
  *deduced = actual;
  return 0;
}
static void bind_type(L *l, const Func *f, MtType *arg) {
  l->binding.type = f->generic[0] ? arg : NULL;
  if (l->binding.type) snprintf(l->binding.name, sizeof l->binding.name, "%s", f->generic);
}
// The parameters of function k. A value can also stand in an earlier declaration of it, as in C++.
static int signature(L *l, int k, Param *out, int cap) {
  Func *f = &l->funcs[k];
  l->at = f->params;
  int n = parameters(l, out, cap);
  if (f->generic[0]) return n;
  Param *early = NULL;
  for (int q = 0; q < k; q++) if (l->funcs[q].body < 0 && !l->funcs[q].generic[0] && !strcmp(l->funcs[q].name, f->name)) {
    if (!early) early = brief(l, sizeof *early * (size_t)cap);
    l->at = l->funcs[q].params;
    bool alike = parameters(l, early, cap) == n;
    for (int i = 0; i < n && alike; i++) alike = early[i].m.type == out[i].m.type;  // there is one of each type
    for (int i = 0; i < n && alike; i++) if (!out[i].init) out[i].init = early[i].init;
  }
  return n;
}
static Val call_function(G *g, const Token *name, Val *a, int n) {
  L *l = g->l;
  int back = l->at, best = -1, best_cost = 1 << 20;
  Alias caller = l->binding;
  MtType *chosen = NULL;
  Param *params = brief(l, sizeof *params * 24);
  spend(l, l->nfuncs);
  for (int k = 0; k < l->nfuncs; k++) if (is(name, l->funcs[k].name)) {
    bind_type(l, &l->funcs[k], &l->unbound);
    MtType *arg = NULL;
    if (l->funcs[k].body < 0) continue;
    int np = signature(l, k, params, 24), cost = 0;
    if (np < n || (np > n && !params[n].init)) continue;
    for (int q = 0; q < n && cost >= 0; q++) {
      int c = match_argument(g, params[q].m.type, &a[q], &arg);
      cost = c < 0 ? -1 : cost + c;
    }
    if (cost < 0 || (l->funcs[k].generic[0] && !arg)) continue;
    // For equally good conversions prefer an ordinary overload.
    if (cost < best_cost || (cost == best_cost && chosen && !arg)) best = k, best_cost = cost, chosen = arg;
  }
  l->at = back;
  if (best < 0) wrong(l, name, "no matching function for call to '%.*s'", name->len, name->at);
  Func *f = &l->funcs[best];
  if (f->open) wrong(l, name, "'%.*s' calls itself, which the language does not allow", name->len, name->at);
  bind_type(l, f, chosen);
  int all = signature(l, best, params, 24);
  int vars = g->nvars, taken = g->ntaken;
  g->ntaken = 0;
  const char **taken_names = brief(l, sizeof g->taken);
  int *taken_lens = brief(l, sizeof g->taken_len);
  memcpy(taken_names, g->taken, sizeof g->taken), memcpy(taken_lens, g->taken_len, sizeof g->taken_len);
  find_taken(g, f->body, f->end);
  Val *given = brief(l, sizeof *given * 24);
  for (int k = 0; k < n; k++) {
    if (params[k].m.type->reference) { given[k] = a[k]; if (params[k].q.constant) given[k].assignable = false; continue; }
    Val from = cast(g, a[k], params[k].m.type, false);
    given[k] = variable(g, params[k].m.name, params[k].m.type);
    assign(g, given[k], from);
  }
  // The function sees its parameters and not the variables of who calls it: those are set aside.
  Var *mine = g->vars;
  int cap = g->cap_vars;
  g->vars = NULL, g->nvars = g->cap_vars = 0;
  f->open = true;
  for (int k = n; k < all; k++) {  // before the others have names: such a value cannot use them
    if (!params[k].init) wrong(l, name, "missing default argument on parameter '%s'", params[k].m.name);
    if (params[k].m.type->reference) wrong(l, name, "a reference with a value of its own is not supported");
    l->at = params[k].init;
    Val value = assignment(g);
    if (!is(tok(l), ",") && !is(tok(l), ")")) wrong(l, tok(l), "expected ')'");
    Val from = cast(g, value, params[k].m.type, false);
    given[k] = variable(g, params[k].m.name, params[k].m.type);
    assign(g, given[k], from);
  }
  for (int k = 0; k < all; k++) declare(g, params[k].m.name, given[k]);
  l->at = f->begin;
  MtType *returns = parse_type(l, true);
  Val out = run_body(g, f, returns);
  f->open = false;
  l->binding = caller;
  g->vars = mine, g->nvars = vars, g->cap_vars = cap;
  g->ntaken = taken;
  memcpy(g->taken, taken_names, sizeof g->taken), memcpy(g->taken_len, taken_lens, sizeof g->taken_len);
  l->at = back;
  return out;
}

// ---- The whole source ----
static void skip_line(L *l) { while (!accept(l, ";")) { if (tok(l)->kind == T_END) wrong(l, tok(l), "expected ';'"); l->at++; } }
// Generated MSL may put the inlining hint before the return type. Helper
// bodies are already translated at the call site. Reject other attributes
// here: an ABI or layout attribute mustn't silently become an inlining hint.
static void inline_hint(L *l) {
  expect(l, "(");
  expect(l, "(");
  do {
    if (!accept(l, "always_inline") && !accept(l, "__always_inline__") &&
        !accept(l, "noinline") && !accept(l, "__noinline__"))
      wrong(l, tok(l), "unsupported function attribute '%.*s'", tok(l)->len, tok(l)->at);
  } while (accept(l, ","));
  expect(l, ")");
  expect(l, ")");
}
static void top_level(L *l) {
  while (tok(l)->kind != T_END) {
    Token *t = tok(l);
    if (accept(l, ";")) continue;
    if (accept(l, "using")) {
      if (accept(l, "namespace")) { skip_line(l); continue; }
      Alias a;
      word(l, a.name, sizeof a.name);
      if (!accept(l, "=")) { skip_line(l); continue; }
      a.type = parse_type(l, true);
      *GROW(l, l->aliases, l->naliases) = a;
      expect(l, ";");
      continue;
    }
    if (is(t, "static_assert")) { skip_line(l); continue; }
    if (is(t, "namespace")) wrong(l, t, "a namespace of the source's own is not supported");
    if (is(t, "class") || is(t, "union")) wrong(l, t, "'%.*s' is not supported", t->len, t->at);
    bool named = accept(l, "typedef");
    if (is(tok(l), "enum")) {
      l->at++;
      if (!accept(l, "class")) accept(l, "struct");
      Alias a = {.type = basic(l, MT_INT)};
      if (tok(l)->kind == T_NAME) word(l, a.name, sizeof a.name);
      if (accept(l, ":")) a.type = parse_type(l, true);
      if (!scalar(a.type) || real(a.type)) wrong(l, tok(l), "an enum of the type '%s'", say(a.type));
      if (a.name[0]) *GROW(l, l->aliases, l->naliases) = a;
      expect(l, "{");
      for (int64_t next = 0; !accept(l, "}"); next++) {
        Enumerator e = {.type = a.type};
        word(l, e.name, sizeof e.name);
        if (accept(l, "=")) next = constant_integer(l);
        e.value = next;
        *GROW(l, l->enums, l->nenums) = e;
        if (!accept(l, ",")) { expect(l, "}"); break; }
      }
      if (named) { word(l, a.name, sizeof a.name); *GROW(l, l->aliases, l->naliases) = a; }
      expect(l, ";");
      continue;
    }
    if (is(tok(l), "struct") && (is(peek(l, 1), "__attribute__") || is(peek(l, 1), "alignas") || is(peek(l, 1), "{") || is(peek(l, 2), "{") || is(peek(l, 2), ";") || is(peek(l, 2), ":") || is(peek(l, 2), "[["))) {
      l->at++;
      MtType *s = parse_struct(l);
      if (named && s) { Alias a = {.type = s}; word(l, a.name, sizeof a.name); if (!s->name[0]) snprintf(s->name, sizeof s->name, "%s", a.name); *GROW(l, l->aliases, l->naliases) = a; }
      expect(l, ";");
      continue;
    }
    if (named) {
      Alias a = {.type = parse_type(l, true)};
      word(l, a.name, sizeof a.name);
      a.type = array_suffix(l, a.type);
      *GROW(l, l->aliases, l->naliases) = a;
      expect(l, ";");
      continue;
    }
    // A function or a constant.
    Func f = {.begin = l->at, .body = -1};
    if (accept(l, "template")) {
      expect(l, "<");
      if (!accept(l, "typename") && !accept(l, "class")) wrong(l, t, "function templates require one type parameter");
      if (tok(l)->len >= (int)sizeof f.generic) wrong(l, tok(l), "template parameter name too long");
      word(l, f.generic, sizeof f.generic);
      if (!accept(l, ">")) wrong(l, t, "function templates require one type parameter");
      if (is(tok(l), "struct") || is(tok(l), "class")) wrong(l, t, "class templates are not supported");
      bind_type(l, &f, &l->unbound);
    }
    MtMember marks = {.index = -1};
    MtType q = {0};
    bool early = false;
    uint32_t most = 0;
    for (bool more = true; more;) {
      more = false;
      if (accept(l, "__attribute__")) { inline_hint(l); more = true; }
      if (is(tok(l), "[[")) {
        attributes(l, &marks);
        if (!strcmp(marks.role, "vertex")) f.stage = 1;
        if (!strcmp(marks.role, "fragment")) f.stage = 2;
        if (!strcmp(marks.role, "kernel")) f.stage = 3;
        if (!strcmp(marks.role, "early_fragment_tests")) early = true;
        if (!strcmp(marks.role, "max_total_threads_per_threadgroup")) most = (uint32_t)marks.index;
        if (!strcmp(marks.role, "visible") || !strcmp(marks.role, "stitchable")) f.stage = 5;
        if (!strcmp(marks.role, "patch") || !strcmp(marks.role, "intersection")) wrong(l, t, "[[%s]] functions are not supported", marks.role);
        more = true;
      }
      int stage = is(tok(l), "vertex") ? 1 : is(tok(l), "fragment") ? 2 : is(tok(l), "kernel") ? 3 : 0;
      if (stage) f.stage = stage, l->at++, more = true;
      while (qualifier(l, &q)) more = true;
    }
    f.begin = l->at;
    MtType *base = full_type(l, &q, true);
    l->binding.type = NULL;
    char name[64];
    word(l, name, sizeof name);
    if (f.generic[0] && (f.stage || !is(tok(l), "("))) wrong(l, t, "only helper function templates are supported");
    // A global constexpr sampler's parentheses contain its options, not a parameter list.
    if (!(q.packed && base->kind == MT_SAMPLER) && accept(l, "(")) {
      snprintf(f.name, sizeof f.name, "%s", name);
      f.params = l->at;
      l->at--;
      skip_balanced(l);
      while (is(tok(l), "[[") || is(tok(l), "__attribute__")) { if (accept(l, "__attribute__")) { skip_balanced(l); continue; } attributes(l, &marks); if (!strcmp(marks.role, "early_fragment_tests")) early = true; }
      if (is(tok(l), "{")) { f.body = l->at; skip_balanced(l); f.end = l->at; }
      else expect(l, ";");
      if (f.body >= 0 && f.stage) {
        MtFunction info = {.stage = f.stage, .total_threads = most};
        snprintf(info.name, sizeof info.name, "%s", name);
        info.early = early;
        *GROW(l, l->functions, l->nfunctions) = info;
      }
      *GROW(l, l->funcs, l->nfuncs) = f;
      continue;
    }
    for (;;) {
      Global v = {.type = array_suffix(l, base), .init = -1, .constant = -1};
      snprintf(v.name, sizeof v.name, "%.47s", name);
      MtMember m = {.index = -1};
      attributes(l, &m);
      if (!strcmp(m.role, "function_constant")) {
        if (!scalar(element(v.type)) || v.type->kind == MT_MATRIX || is_wide(element(v.type))) wrong(l, tok(l), "a function constant of the type '%s' is not supported", say(v.type));
        MtConstant c = {.type = v.type, .index = m.index, .required = true};
        snprintf(c.name, sizeof c.name, "%s", v.name);
        v.constant = l->nconstants;
        *GROW(l, l->constants, l->nconstants) = c;
      } else if (v.type->kind == MT_SAMPLER) {
        v.init = l->at;
        if (is(tok(l), "(") || is(tok(l), "{")) skip_balanced(l);
      } else {
        if (!accept(l, "=") && !is(tok(l), "{")) wrong(l, tok(l), "the constant '%s' has no value", v.name);
        v.init = l->at;
        if (v.type->kind == MT_ARRAY && !v.type->count) {
          int n = 0, deep = 0;
          for (int k = l->at; l->tokens.t[k].kind != T_END; k++) { Token *w = &l->tokens.t[k]; if (is(w, "{") || is(w, "(")) { if (deep++ == 0) n = 1; } else if (is(w, "}") || is(w, ")")) { if (!--deep) break; } else if (deep == 1 && is(w, ",") && !is(&l->tokens.t[k + 1], "}")) n++; }
          v.type = type(l, (MtType){.kind = MT_ARRAY, .of = v.type->of, .count = (uint32_t)n});
        }
        while (!is(tok(l), ",") && !is(tok(l), ";")) { if (tok(l)->kind == T_END) wrong(l, tok(l), "expected ';'"); if (is(tok(l), "(") || is(tok(l), "{") || is(tok(l), "[")) skip_balanced(l); else l->at++; }
      }
      *GROW(l, l->globals, l->nglobals) = v;
      if (!accept(l, ",")) break;
      word(l, name, sizeof name);
    }
    expect(l, ";");
  }
}

static GxClass class_of(const MtType *t) { return real(t) ? GX_FLOAT : is_signed(t) ? GX_SINT : GX_UINT; }
static const struct { const char *name; int stage; GxRole role; int index; } given[] = {
    {"vertex_id", 1, GX_IN_VERTEX_ID, 0}, {"instance_id", 1, GX_IN_INSTANCE_ID, 0}, {"base_vertex", 1, GX_IN_BASE_VERTEX, 0}, {"base_instance", 1, GX_IN_BASE_INSTANCE, 0}, {"position", 2, GX_IN_POSITION, 0},
    {"front_facing", 2, GX_IN_FRONT_FACING, 0}, {"point_coord", 2, GX_IN_POINT_COORD, 0}, {"sample_id", 2, GX_IN_SAMPLE_ID, 0}, {"sample_mask", 2, GX_IN_SAMPLE_MASK, 0}, {"primitive_id", 2, GX_IN_PRIMITIVE_ID, 0},
    {"render_target_array_index", 2, GX_IN_LAYER, 0}, {"color", 2, GX_IN_COLOR, -1}, {"thread_position_in_grid", 3, GX_IN_THREAD_POSITION, 0}, {"thread_position_in_threadgroup", 3, GX_IN_THREAD_IN_GROUP, 0},
    {"thread_index_in_threadgroup", 3, GX_IN_THREAD_INDEX, 0}, {"threadgroup_position_in_grid", 3, GX_IN_GROUP_POSITION, 0}, {"threads_per_grid", 3, GX_IN_GRID_SIZE, 0}, {"threads_per_threadgroup", 3, GX_IN_GROUP_SIZE, 1},
    {"dispatch_threads_per_threadgroup", 3, GX_IN_GROUP_SIZE, 0}, {"threadgroups_per_grid", 3, GX_IN_GROUP_COUNT, 0}};
static void few(G *g, const MtMember *m, const MtType *t) {  // stages take and give numbers and vectors, not matrices and arrays
  if (!scalar(element((MtType *)t)) || t->kind == MT_MATRIX) wrong(g->l, tok(g->l), "[[%s]] of type '%s' is not supported", m->role, say(t));
}
static bool bring(G *g, const MtMember *m, Val v) {  // a value that the device gives
  for (size_t k = 0; k < sizeof given / sizeof *given; k++) if (given[k].stage == g->stage && !strcmp(given[k].name, m->role)) {
    MtType *e = element(v.type);
    few(g, m, v.type);
    bool whole = given[k].role != GX_IN_POSITION && given[k].role != GX_IN_POINT_COORD && given[k].role != GX_IN_COLOR;
    for (int c = 0; c < v.type->nflat; c++) {
      if (is_wide(e)) { int r = apxg_slots(g->p, 1); apxg_bind(g->p, given[k].role, (uint32_t)(given[k].index < 0 ? m->index : given[k].index), c, GX_UINT, r); apxg_emit(g->p, (GxInst){.op = GX_ZEXT64, .d = v.r[c], .a = r}); continue; }
      apxg_bind(g->p, given[k].role, (uint32_t)(given[k].index < 0 ? m->index : given[k].index), c, whole ? GX_UINT : class_of(e), v.r[c]);
    }
    return true;
  }
  return false;
}
static void leave(G *g, const MtMember *m, Val v) {  // a number that the function gives
  static const struct { const char *name; int stage; GxRole role; } gives[] = {{"position", 1, GX_OUT_POSITION}, {"point_size", 1, GX_OUT_POINT_SIZE}, {"clip_distance", 1, GX_OUT_CLIP}, {"render_target_array_index", 1, GX_OUT_LAYER},
      {"viewport_array_index", 1, GX_OUT_VIEWPORT}, {"color", 2, GX_OUT_COLOR}, {"depth", 2, GX_OUT_DEPTH}, {"stencil", 2, GX_OUT_STENCIL}, {"sample_mask", 2, GX_OUT_SAMPLE_MASK}};
  int role = -1;
  for (size_t k = 0; k < sizeof gives / sizeof *gives; k++) if (gives[k].stage == g->stage && !strcmp(gives[k].name, m->role)) role = gives[k].role;
  if (role < 0 && g->stage == 2) wrong(g->l, tok(g->l), "the output '%s' of a fragment function has no attribute that is known", m->name);
  if (role < 0) role = GX_OUT_VARYING;
  if (role == GX_OUT_CLIP) { if (v.type->nflat > 8 || !real(v.type->kind == MT_ARRAY ? v.type->of : v.type)) wrong(g->l, tok(g->l), "[[clip_distance]] of type '%s' is not supported", say(v.type)); }
  else if (role != GX_OUT_VARYING) few(g, m, v.type);
  v = read_value(g, v);
  for (int c = 0; c < v.type->nflat; c++) {
    int r = v.r[c];
    uint32_t bits;
    if (known(g, r, &bits)) { r = apxg_slots(g->p, 1); apxg_emit(g->p, (GxInst){.op = GX_MOV, .d = r, .a = v.r[c]}); }
    GxBinding *b = apxg_bind(g->p, (GxRole)role, role == GX_OUT_CLIP ? (uint32_t)c : role == GX_OUT_COLOR && m->index > 0 ? (uint32_t)m->index : 0, role == GX_OUT_CLIP ? 0 : c, class_of(v.type->flat[c].type), r);
    if (role == GX_OUT_VARYING) snprintf(b->name, sizeof b->name, "%s", m->text[0] ? m->text : m->name);
  }
}
static bool switched_off(G *g, const MtMember *m) {  // [[function_constant(name)]] at an argument
  for (int k = 0; k < g->l->nconstants; k++) if (m->text[0] && !strcmp(g->l->constants[k].name, m->text)) {
    for (int q = 0; q < g->nvalues; q++) if (g->values[q].name ? !strcmp(g->values[q].name, m->text) : g->values[q].index == g->l->constants[k].index) return !g->values[q].bits[0];
    return true;
  }
  return false;
}
static MtMember told(L *l, MtMember m, bool constant, int depth) {  // to reflection, whether it is only read is a matter of what the pointer leads to
  if (m.type->kind != MT_POINTER || depth > 4) return m;
  MtType of = *m.type->of, at = *m.type;
  of.constant = constant;
  if (of.kind == MT_STRUCT && of.nmembers) {
    of.members = copy_of(l, of.members, sizeof *of.members * (size_t)of.nmembers);
    for (int k = 0; k < of.nmembers; k++) of.members[k] = told(l, of.members[k], of.members[k].constant, depth + 1);
  }
  at.of = copy_of(l, &of, sizeof of), m.type = copy_of(l, &at, sizeof at);
  return m;
}
static void entry(G *g, const Func *f, MtFunction *info) {
  L *l = g->l;
  g->stage = f->stage;
  l->at = f->params;
  Param *params = brief(l, sizeof *params * 64);
  int n = parameters(l, params, 64), next[3] = {0, 0, 0};
  for (int k = 0; k < n; k++) if (params[k].init) wrong(l, &l->tokens.t[params[k].init], "a parameter of a shader with a value of its own is not supported");
  bool taken[3][160] = {{0}};
  find_taken(g, f->body, f->end);
  g->p->early_tests = info->early;
  for (int k = 0; k < n; k++) {
    int kind = !strcmp(params[k].m.role, "buffer") ? 0 : !strcmp(params[k].m.role, "texture") ? 1 : !strcmp(params[k].m.role, "sampler") ? 2 : -1;
    if (kind >= 0 && params[k].m.index >= 0 && params[k].m.index < 160) taken[kind][params[k].m.index] = true;
  }
  MtMember *arguments = NULL, *inputs = NULL;
  int narguments = 0, ninputs = 0;
  if (f->stage == 5) {  // called by itself: its numbers one after the other
    for (int k = 0, at = 0; k < n; k++) {
      Val v = variable(g, params[k].m.name, params[k].m.type), from = v.where == V_COLUMNS ? v : fresh(g, v.type);
      for (int c = 0; c < v.type->nflat; c++, at++) { const MtType *e = v.type->flat[c].type; apxg_bind(g->p, GX_IN_ARGUMENT, (uint32_t)at, is_wide(e), class_of(e), from.r[c]); info->numbers = at + 1; }
      if (v.where != V_COLUMNS) assign(g, v, from);
      declare(g, params[k].m.name, v);
    }
    info->translated = true;
    l->at = f->begin;
    MtType *returns = parse_type(l, true);
    Val out = run_body(g, f, returns);
    if (returns->kind != MT_VOID) out = read_value(g, out);
    for (int c = 0; c < returns->nflat; c++) {
      const MtType *e = returns->flat[c].type;
      int d = apxg_slots(g->p, is_wide(e) ? 2 : 1);
      apxg_emit(g->p, (GxInst){.op = is_wide(e) ? GX_LMOV : GX_MOV, .d = d, .a = out.r[c]});
      apxg_bind(g->p, GX_OUT_RESULT, (uint32_t)c, is_wide(e), class_of(e), d);
    }
    return;
  }
  for (int k = 0; k < n; k++) {
    Param *q = &params[k];
    MtType *t = q->m.type;
    bool many = t->kind == MT_ARRAY && (t->of->kind == MT_TEXTURE || t->of->kind == MT_SAMPLER);
    MtKind what = many ? t->of->kind : t->kind;
    if (what == MT_POINTER && t->space == 3) {
      Val v = one(g, t, apxg_slots(g->p, 2));
      if (q->m.index < 0) q->m.index = 0;
      apxg_bind(g->p, GX_IN_THREADGROUP, (uint32_t)q->m.index, 0, GX_UINT, v.r[0]);
      snprintf(q->m.role, sizeof q->m.role, "threadgroup");
      *GROW(l, arguments, narguments) = told(l, q->m, q->q.constant, 0);
      declare(g, q->m.name, t->reference ? at_pointer(g, v) : v);
      continue;
    }
    if (what == MT_POINTER || what == MT_TEXTURE || what == MT_SAMPLER) {
      int kind = what == MT_POINTER ? 0 : what == MT_TEXTURE ? 1 : 2, count = many ? (int)t->count : 1;
      if (many && t->count > 128) wrong(l, tok(l), "the argument '%s' has more textures or samplers than there can be", q->m.name);
      static const char *const roles[] = {"buffer", "texture", "sampler"};
      static const GxRole bind[] = {GX_IN_BUFFER, GX_IN_TEXTURE, GX_IN_SAMPLER};
      if (q->m.role[0] && strcmp(q->m.role, roles[kind])) wrong(l, tok(l), "[[%s]] of the argument '%s' is not supported", q->m.role, q->m.name);
      if (q->m.index < 0) { while (next[kind] < 160 && taken[kind][next[kind]]) next[kind]++; if (next[kind] + count > 160) wrong(l, tok(l), "more [[%s]] arguments than there can be, at '%s'", roles[kind], q->m.name); q->m.index = next[kind]; for (int c = 0; c < count; c++) taken[kind][next[kind]++] = true; }
      snprintf(q->m.role, sizeof q->m.role, "%s", roles[kind]);
      bool off = switched_off(g, &q->m);
      Val v = columns(g, t);
      for (int c = 0; c < count; c++) {
        v.r[c] = apxg_slots(g->p, 2);
        if (off) { int z = apxg_constant64(g->p, 0); apxg_emit(g->p, (GxInst){.op = GX_LMOV, .d = v.r[c], .a = z}); }
        else apxg_bind(g->p, bind[kind], (uint32_t)(q->m.index + c), 0, GX_UINT, v.r[c]);
      }
      if (!off) *GROW(l, arguments, narguments) = told(l, q->m, q->q.constant, 0);
      if (what == MT_POINTER && !t->reference) {
        // Buffer bindings persist across batches. Advancing a pointer passed by
        // value must change only this invocation's copy, even for constant data.
        Val local = variable(g, q->m.name, t);
        assign(g, local, v);
        v = local;
      }
      declare(g, q->m.name, t->reference ? at_pointer(g, v) : v);
      continue;
    }
    if (!strcmp(q->m.role, "stage_in")) {
      if (t->kind != MT_STRUCT) wrong(l, tok(l), "[[stage_in]] has to be a struct");
      Val v = variable(g, q->m.name, t);
      int first = 0;
      for (int m = 0; m < t->nmembers; m++) {
        MtMember *w = &t->members[m];
        Val to = part(g, v, w->type, first, w->offset), from = to.where == V_COLUMNS ? to : fresh(g, w->type);
        first += w->type->nflat;
        if (f->stage != 2) {
          if (strcmp(w->role, "attribute")) wrong(l, tok(l), "the member '%s' of [[stage_in]] has no [[attribute(n)]]", w->name);
          few(g, w, w->type);
          if (is_wide(element(w->type))) wrong(l, tok(l), "[[attribute(%d)]] of type '%s' is not supported", w->index, say(w->type));
          for (int c = 0; c < w->type->nflat; c++) {
            int r = from.r[c];
            const MtType *e = w->type->flat[c].type;
            apxg_bind(g->p, GX_IN_ATTRIBUTE, (uint32_t)w->index, c, class_of(e), r);
          }
          *GROW(l, inputs, ninputs) = *w;
        } else if (!bring(g, w, from)) {
          for (int c = 0; c < w->type->nflat; c++) {
            const MtType *e = w->type->flat[c].type;
            GxBinding *b = apxg_bind(g->p, GX_IN_VARYING, 0, c, class_of(e), from.r[c]);
            b->interpolation = w->interpolation, b->at = w->at;
            snprintf(b->name, sizeof b->name, "%s", w->text[0] ? w->text : w->name);
          }
        }
        if (to.where != V_COLUMNS) { to.assignable = true; assign(g, to, from); }
      }
      declare(g, q->m.name, v);
      continue;
    }
    Val v = variable(g, q->m.name, t), from = v.where == V_COLUMNS ? v : fresh(g, t);
    if (!bring(g, &q->m, from)) wrong(l, tok(l), q->m.role[0] ? "[[%s]] of the argument '%s' is not supported" : "%sthe argument '%s' has no attribute", q->m.role, q->m.name);
    if (v.where != V_COLUMNS) assign(g, v, from);
    declare(g, q->m.name, v);
  }
  if (!info->translated) info->arguments = arguments, info->narguments = narguments, info->inputs = inputs, info->ninputs = ninputs;
  info->translated = true;
  l->at = f->begin;
  MtType *returns = parse_type(l, true);
  if (f->stage == 3 && returns->kind != MT_VOID) wrong(l, &l->tokens.t[f->begin], "a kernel returns nothing");
  Val out = run_body(g, f, returns);
  if (returns->kind == MT_STRUCT) {
    int first = 0;
    for (int m = 0; m < returns->nmembers; m++) { leave(g, &returns->members[m], part(g, out, returns->members[m].type, first, returns->members[m].offset)); first += returns->members[m].type->nflat; }
  } else if (returns->kind != MT_VOID) {
    MtMember m = {.name = "result", .type = returns, .index = 0};
    snprintf(m.role, sizeof m.role, "%s", f->stage == 1 ? "position" : "color");
    leave(g, &m, out);
  }
}
static GxProgram *translate(L *l, MtFunction *info, const MtValue *values, int nvalues) {  // NULL: l->why
  const Func *f = NULL;
  for (int k = 0; k < l->nfuncs; k++) if (l->funcs[k].stage && l->funcs[k].body >= 0 && !strcmp(l->funcs[k].name, info->name)) f = &l->funcs[k];
  G *g = calloc(1, sizeof *g);
  GxProgram *volatile p = g ? apxg_program() : NULL;
  if (!p) { free(g); return NULL; }
  g->l = l, g->p = p, g->values = values, g->nvalues = nvalues;
  l->now = g;
  l->deep = 0, l->stack = __builtin_frame_address(0);
  for (int k = 0; k < l->nfuncs; k++) l->funcs[k].open = false;
  if (setjmp(l->fail)) { apxg_program_free(p); p = NULL; }
  else {
    entry(g, f, info);
    const char *bad = apxg_finish(p);
    if (bad) wrong(l, &l->tokens.t[f->begin], "%s", bad);
  }
  l->now = NULL;
  l->binding.type = NULL;
  sweep(&l->scratch);
  l->brief_bytes = 0;
  free(g);
  return p;
}
void apxm_retain(L *l) { __atomic_fetch_add(&l->references, 1, __ATOMIC_RELAXED); }
void apxm_release(L *l) {
  if (!l || __atomic_sub_fetch(&l->references, 1, __ATOMIC_ACQ_REL)) return;
  sweep(&l->arena);
  sweep(&l->scratch);
  apxg_program_free(l->loose);
  free(l->source); free(l->why);
  pthread_mutex_destroy(&l->lock);
  free(l);
}
L *apxm_compile(const char *source, const char *const *macros, int nmacros, char **why) {
  L *l = calloc(1, sizeof *l);
  if (l) l->source = strdup(source);
  if (!l || !l->source) { if (why) *why = strdup("no memory"); free(l); return NULL; }
  l->references = 1;
  l->unbound = (MtType){.kind = MT_STRUCT, .align = 1, .open = true};
  pthread_mutex_init(&l->lock, NULL);
  volatile bool ok = false;
  begin(l);
  if (!setjmp(l->fail)) {
    static const char *const own[] = {"__METAL_VERSION__", "310", "__METAL__", "1", "__METAL_IOS__", "1", "TARGET_OS_IPHONE", "1", "TARGET_OS_IOS", "1", "TARGET_OS_SIMULATOR", "0", "TARGET_OS_OSX", "0"};
    for (int k = 0; k < 14 + nmacros * 2; k += 2) {
      const char *name = k < 14 ? own[k] : macros[k - 14], *value = k < 14 ? own[k + 1] : macros[k - 13];
      char *line = room(l, strlen(name) + strlen(value) + 2);
      sprintf(line, "%s %s", name, value);
      Tokens w = words(l, line);
      if (w.n > 1) define(l, w.t, w.n - 1);
    }
    if (strstr(source, "IndirectArguments")) { preprocess(l, words(l, indirect)); l->tokens.n--; }
    if (strstr(source, "SwiftUI")) { preprocess(l, words(l, swiftui)); l->tokens.n--; }  // without its end
    if (strstr(source, "scn_metal")) { preprocess(l, words(l, scene)); l->tokens.n--; }
    preprocess(l, words(l, l->source));
    l->tokens.t = copy_of(l, l->tokens.t, sizeof *l->tokens.t * (size_t)l->tokens.n);
    top_level(l);
    ok = true;
  }
  // Every function is translated once, so that what is wrong with it is said now.
  for (int k = 0; ok && k < l->nfunctions; k++) {
    GxProgram *p = translate(l, &l->functions[k], NULL, 0);
    if (!p) ok = false;
    apxg_program_free(p);
  }
  if (!ok) { if (why) *why = l->why ? strdup(l->why) : NULL; apxm_release(l); return NULL; }
  return l;
}
int apxm_functions(const L *l, const MtFunction **out) { *out = l->functions; return l->nfunctions; }
int apxm_constants(const L *l, const MtConstant **out) { *out = l->constants; return l->nconstants; }
GxProgram *apxm_program(L *l, const char *name, const MtValue *values, int nvalues, char **why) {
  GxProgram *p = NULL;
  pthread_mutex_lock(&l->lock);
  begin(l);
  for (int k = 0; k < l->nfunctions; k++) if (!strcmp(l->functions[k].name, name)) { p = translate(l, &l->functions[k], values, nvalues); if (!p && why) *why = l->why ? strdup(l->why) : NULL; break; }
  pthread_mutex_unlock(&l->lock);
  return p;
}
bool apxm_library_function(GxProgram *p, const char *name, const MtNumbers *arguments, int n, MtKind *kind, int *result, int nresult, char **why) {
  L *l = calloc(1, sizeof *l);
  G *g = calloc(1, sizeof *g);
  const int blocks = p->nblocks;
  if (!l || !g || !*name) { free(l); free(g); return false; }
  for (int k = 0; k < n; k++) if (k > 7 || arguments[k].n < 1 || arguments[k].n > 4) { free(l); free(g); return false; }
  begin(l);
  Token word_ = {.kind = T_NAME, .at = name, .len = (int)strlen(name), .line = 1};
  l->tokens.t = &word_, l->tokens.n = 1;
  l->now = g, g->l = l, g->p = p;
  volatile bool ok = false;
  if (!setjmp(l->fail)) {
    Val a[8], out;
    for (int k = 0; k < n; k++) {
      a[k] = columns(g, vector(l, T(g, arguments[k].kind), arguments[k].n));
      memcpy(a[k].r, arguments[k].r, sizeof(int) * (size_t)arguments[k].n);
    }
    if (builtin(g, &word_, a, n, &out)) {
      if (p->nblocks != blocks) wrong(l, NULL, "the function %s", name);  // who calls this counts the blocks itself
      if (out.where != V_VOID) out = read_value(g, out);
      ok = out.type->nflat == nresult;
      if (ok && nresult) *kind = element(out.type)->kind, memcpy(result, out.r, sizeof(int) * (size_t)nresult);
    }
  } else if (why) *why = l->why ? strdup(l->why) : NULL;
  sweep(&l->arena);
  sweep(&l->scratch);
  free(l->why);
  free(g);
  free(l);
  return ok;
}
