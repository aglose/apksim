// The preprocessor of GLSL: #define with and without parameters, #if and its kin; #version, #extension, #pragma and "precision ...;" are taken out.
// Lines stay where they were, so that a message names the right one.
#include "KernelLanguage.h"
#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { MACROS = 256, PARAMETERS = 8, NESTED = 24, LONGEST = 1 << 20, WORK = 1 << 22 };
typedef struct { char *at; size_t n, space; } Text;
typedef struct { char name[64], parameter[PARAMETERS][64]; char *body; int count; bool call, busy; } Macro;
typedef struct {
  Macro macro[MACROS];
  int macros, line, work;
  bool bad;
  char *message;
} Work;

static void fail(Work *w, const char *what, const char *name) {
  if (!w->bad) snprintf(w->message, 200, "line %d: %s%s", w->line, what, name);
  w->bad = true;
}
static void add(Work *w, Text *t, const char *from, size_t n) {
  if (w->bad) return;
  if (t->n + n + 1 > t->space) {
    size_t space = 2 * (t->n + n) + 64;
    char *more = t->n + n < LONGEST ? realloc(t->at, space) : NULL;
    if (!more) { fail(w, "the text becomes too long", ""); return; }
    t->at = more, t->space = space;
  }
  memcpy(t->at + t->n, from, n), t->at[t->n += n] = 0;
}
static bool starts(char c) { return isalpha((unsigned char)c) || c == '_'; }
static bool goes(char c) { return isalnum((unsigned char)c) || c == '_'; }
static const char *blank(const char *p, const char *end) {
  while (p < end && isspace((unsigned char)*p)) p++;
  return p;
}
static const char *word(const char *p, const char *end, char into[64]) {  // empty when there is none, or too long a one
  size_t n = 0;
  if (p < end && starts(*p)) while (p < end && goes(*p)) { if (n < 63) into[n] = *p; n++, p++; }
  into[n < 64 ? n : 0] = 0;
  return p;
}
static Macro *find(Work *w, const char *name) {
  for (int i = w->macros - 1; i >= 0; i--) if (*name && !strcmp(w->macro[i].name, name)) return &w->macro[i];
  return NULL;
}
static void drop(Work *w, const char *name) {
  Macro *m = find(w, name);
  if (!m) return;
  free(m->body);
  *m = w->macro[--w->macros];
}
static void define(Work *w, const char *p, const char *end) {  // "NAME VALUE", "NAME(a, b) VALUE"
  Macro m = {0};
  p = word(blank(p, end), end, m.name);
  if (!m.name[0]) { fail(w, "a name is expected after #define", ""); return; }
  if (p < end && *p == '(') {
    m.call = true;
    for (p = blank(p + 1, end); p < end && *p != ')'; p = blank(p, end)) {
      if (m.count == PARAMETERS) { fail(w, "too many parameters: ", m.name); return; }
      const char *from = p;
      p = blank(word(p, end, m.parameter[m.count++]), end);
      if (p == from || (*p != ',' && *p != ')')) { fail(w, "that is not a parameter of ", m.name); return; }
      if (*p == ',') p++;
    }
    if (p >= end) { fail(w, "\")\" is expected: ", m.name); return; }
    p++;
  }
  p = blank(p, end);
  while (end > p && isspace((unsigned char)end[-1])) end--;
  drop(w, m.name);
  if (w->macros == MACROS || !(m.body = malloc((size_t)(end - p) + 1))) { fail(w, "too many names", ""); return; }
  memcpy(m.body, p, (size_t)(end - p)), m.body[end - p] = 0;
  w->macro[w->macros++] = m;
}
// Copies the text with the macros in it replaced. No macro is replaced in its own value, so that this ends.
static void expand(Work *w, const char *p, const char *end, Text *out, int deep) {
  if (deep > NESTED) { fail(w, "macros in macros too deep", ""); return; }
  while (p < end && !w->bad) {
    if (++w->work > WORK) { fail(w, "the macros become too much", ""); return; }
    const char *from = p;
    if (!starts(*p)) {
      if (isdigit((unsigned char)*p)) while (p < end && (goes(*p) || *p == '.')) p++;  // "1e5" has no name in it
      else p++;
      add(w, out, from, (size_t)(p - from));
      continue;
    }
    char name[64];
    p = word(p, end, name);
    Macro *m = find(w, name);
    const char *open = blank(p, end);
    if (!m || m->busy || (m->call && (open >= end || *open != '('))) { add(w, out, from, (size_t)(p - from)); continue; }
    Text value[PARAMETERS] = {0}, body = {0};
    if (m->call) {
      int depth = 0, count = 0;
      for (p = from = open + 1; p < end && !w->bad; p++) {
        if (*p == '(' || *p == '[') depth++;
        else if (depth && (*p == ')' || *p == ']')) depth--;
        else if (!depth && (*p == ')' || *p == ',')) {
          if (count < m->count) expand(w, from, p, &value[count], deep + 1);
          if (count < m->count || blank(from, p) < p) count++;
          from = p + 1;
          if (*p == ')') break;
        }
      }
      if (p >= end || count != m->count) fail(w, "that is not how to use ", name);
      else p++;
      for (const char *q = m->body; *q && !w->bad;) {
        const char *at = q;
        char part[64];
        int which = -1;
        if (starts(*q)) {
          q = word(q, q + strlen(q), part);
          for (int i = 0; i < m->count; i++) if (!strcmp(part, m->parameter[i])) which = i;
        } else q++;
        if (++w->work > WORK) fail(w, "the macros become too much", "");
        else if (which >= 0) add(w, &body, value[which].at ?: "", value[which].n);
        else add(w, &body, at, (size_t)(q - at));
      }
    } else add(w, &body, m->body, strlen(m->body));
    m->busy = true;
    if (body.at) expand(w, body.at, body.at + body.n, out, deep + 1);
    m->busy = false;
    for (int i = 0; i < PARAMETERS; i++) free(value[i].at);
    free(body.at);
  }
}

// ---- What follows #if ----
typedef struct { Work *w; const char *p, *end; int deep; } Test;
static bool sign(Test *t, const char *s) {
  t->p = blank(t->p, t->end);
  size_t n = strlen(s);
  if ((size_t)(t->end - t->p) < n || memcmp(t->p, s, n)) return false;
  if (n == 1 && t->end - t->p > 1 && strchr("<>=!&|", *s) && (t->p[1] == '=' || (t->p[1] == *s && *s != '!'))) return false;
  t->p += n;
  return true;
}
static long test(Test *t, int least) {
  if (++t->deep > NESTED) { fail(t->w, "#if is nested too deep", ""); return 0; }
  long v = 0;
  if (sign(t, "!")) v = !test(t, 9);
  else if (sign(t, "-")) v = -test(t, 9);
  else if (sign(t, "(")) {
    v = test(t, 1);
    if (!sign(t, ")")) fail(t->w, "\")\" is expected after #if", "");
  } else if (t->p < t->end && isdigit((unsigned char)*t->p)) {
    for (; t->p < t->end && isdigit((unsigned char)*t->p); t->p++) v = (v * 10 + *t->p - '0') % 1000000007;
  } else if (t->p < t->end && starts(*t->p)) {  // any name that is left is none: 0
    char name[64];
    t->p = word(t->p, t->end, name);
  } else fail(t->w, "#if needs a number", "");
  static const struct { const char *sign; int level; } all[] = {{"||", 1}, {"&&", 2}, {"==", 3}, {"!=", 3}, {"<=", 4}, {">=", 4}, {"<", 4}, {">", 4}, {"+", 5}, {"-", 5}, {"*", 6}, {"/", 6}, {"%", 6}};
  for (bool more = true; more && !t->w->bad;) {
    more = false;
    for (int i = 0; i < 13 && !more; i++) {
      if (all[i].level < least || !sign(t, all[i].sign)) continue;
      long b = test(t, all[i].level + 1);
      const long gives[] = {v || b, v && b, v == b, v != b, v <= b, v >= b, v < b, v > b, v + b, v - b, v % 1000000007 * (b % 1000000007), b ? v / b : 0, b ? v % b : 0};
      v = gives[i] % 1000000007, more = true;
    }
  }
  t->deep--;
  return v;
}
static bool holds(Work *w, const char *p, const char *end) {
  Text plain = {0}, full = {0};
  while (p < end && !w->bad) {  // "defined NAME" comes before the names are replaced
    char name[64];
    const char *from = p;
    if (!starts(*p)) { add(w, &plain, p++, 1); continue; }
    p = word(p, end, name);
    if (strcmp(name, "defined")) { add(w, &plain, from, (size_t)(p - from)); continue; }
    p = blank(p, end);
    bool open = p < end && *p == '(';
    p = blank(word(blank(p + open, end), end, name), end);
    if (open && p < end && *p == ')') p++;
    add(w, &plain, find(w, name) ? " 1 " : " 0 ", 3);
  }
  if (plain.at) expand(w, plain.at, plain.at + plain.n, &full, 0);
  Test t = {w, full.at ?: "", (full.at ?: "") + full.n, 0};
  long v = w->bad ? 0 : test(&t, 1);
  free(plain.at), free(full.at);
  return v != 0;
}

char *apx_shader_text(const char *text, size_t length, const char *const *names, size_t *after, char message[200]) {
  message[0] = 0, *after = 0;
  Work *w = length < LONGEST ? calloc(1, sizeof *w) : NULL;
  char *plain = malloc(length + 2);
  if (!w || !plain) { free(w), free(plain); return NULL; }
  w->message = message, w->line = 1;
  // Without remarks: each is one blank. A line's end stays; one after "\" goes to the end of the whole line.
  size_t n = 0;
  int owed = 0;
  for (size_t i = 0; i < length; i++) {
    char c = text[i], d = i + 1 < length ? text[i + 1] : 0;
    if (c == '/' && d == '/') {
      while (i + 1 < length && text[i + 1] != '\n') i++;
    } else if (c == '/' && d == '*') {
      size_t from = i += 2;
      for (; i < length && !(i > from && text[i] == '/' && text[i - 1] == '*'); i++) owed += text[i] == '\n';
      plain[n++] = ' ';
    } else if (c == '\\' && d == '\n') i++, owed++;
    else if (c == '\\' && d == '\r') i += 2, owed++;
    else if (c == '\n') {
      for (plain[n++] = c; owed; owed--) plain[n++] = c;
    } else plain[n++] = c ?: ' ';
  }
  plain[n++] = '\n';
  for (int i = 0; names && names[i]; i++) define(w, names[i], names[i] + strlen(names[i]));
  Text out = {0}, run = {0};  // run: lines that are not the preprocessor's, together, as a macro's parameters may go over several
  enum { SKIPPED, TAKEN, OVER } state[NESTED] = {TAKEN};  // OVER: a branch before it was taken
  int depth = 0;
  for (const char *p = plain, *end = plain + n; p < end && !w->bad;) {
    const char *stop = memchr(p, '\n', (size_t)(end - p)), *q = blank(p, stop);
    bool all = true;
    for (int i = 0; i <= depth; i++) all = all && state[i] == TAKEN;
    if (q < stop && *q == '#') {
      if (run.n) expand(w, run.at, run.at + run.n, &out, 0), run.n = 0;
      char is[64], name[64];
      q = word(blank(q + 1, stop), stop, is);
      word(blank(q, stop), stop, name);
      bool plainly = !strcmp(is, "ifdef"), not = !strcmp(is, "ifndef");
      if (plainly || not || !strcmp(is, "if")) {
        if (depth + 1 == NESTED) fail(w, "#if is nested too deep", "");
        else state[++depth] = !all ? OVER : (plainly || not ? !find(w, name) == not : holds(w, q, stop)) ? TAKEN : SKIPPED;
      } else if (!strcmp(is, "elif") || !strcmp(is, "else")) {
        if (!depth) fail(w, "there is no #if before #", is);
        else state[depth] = state[depth] != SKIPPED ? OVER : is[2] == 's' || holds(w, q, stop) ? TAKEN : SKIPPED;
      } else if (!strcmp(is, "endif")) {
        if (!depth) fail(w, "there is no #if before #", is);
        else depth--;
      } else if (all && !strcmp(is, "define")) define(w, q, stop);
      else if (all && !strcmp(is, "undef")) drop(w, name);
      else if (all && !strcmp(is, "error")) fail(w, "#error", "");
      add(w, &out, "\n", 1);
    } else if (all) add(w, &run, p, (size_t)(stop + 1 - p));
    else add(w, &run, "\n", 1);
    p = stop + 1, w->line++;
  }
  if (!w->bad && depth) fail(w, "#endif is missing", "");
  if (run.n) expand(w, run.at, run.at + run.n, &out, 0);
  free(run.at), free(plain);
  for (char *p = out.at; p && !w->bad && (p = strstr(p, "precision"));) {
    bool alone = (p == out.at || !goes(p[-1])) && !goes(p[9]);
    if (!alone) { p += 9; continue; }
    for (; *p && *p != ';'; p++) if (*p != '\n') *p = ' ';
    if (*p) *p = ' ';
  }
  for (int i = 0; i < w->macros; i++) free(w->macro[i].body);
  bool bad = w->bad;
  free(w);
  if (bad || !out.at) { free(out.at); return NULL; }
  *after = out.n;
  return out.at;
}
