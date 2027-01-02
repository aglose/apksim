// `console`: what scripts write goes to the runner's log, as a device's goes to the inspector.
#include "Internal.h"
#include <stdio.h>
#include <time.h>

enum { LOG, INFO, DEBUG, WARN, ERROR_, DIR, TRACE, ASSERT, TIME, TIME_END, COUNT, SILENT };
static const struct { const char *name, *prefix; int what; } functions[] = {
    {"log", "", LOG}, {"info", "", INFO}, {"debug", "", DEBUG}, {"warn", "warning: ", WARN}, {"error", "error: ", ERROR_}, {"dir", "", DIR},
    {"table", "", DIR}, {"group", "", LOG}, {"groupCollapsed", "", LOG}, {"trace", "trace: ", TRACE}, {"assert", "assertion failed: ", ASSERT},
    {"time", "", TIME}, {"timeEnd", "", TIME_END}, {"count", "", COUNT}, {"clear", "", SILENT}, {"groupEnd", "", SILENT}};

static void add(char **text, size_t *n, const char *more) {
  size_t m = strlen(more);
  *text = realloc(*text, *n + m + 1);
  memcpy(*text + *n, more, m + 1);
  *n += m;
}
static void add_value(JSContext *c, char **text, size_t *n, JSValueConst v) {
  JSValue s = JS_UNDEFINED;
  if (JS_IsObject(v) && !JS_IsError(v) && !JS_IsFunction(c, v)) {
    s = JS_JSONStringify(c, v, JS_UNDEFINED, JS_UNDEFINED);
    if (JS_IsException(s)) { JS_FreeValue(c, JS_GetException(c)); s = JS_UNDEFINED; }
  }
  const char *t = JS_IsSymbol(v) ? NULL : JS_ToCString(c, JS_IsString(s) ? s : v);
  if (!t && JS_HasException(c)) JS_FreeValue(c, JS_GetException(c));
  add(text, n, t ? t : "Symbol");
  if (t) JS_FreeCString(c, t);
  JS_FreeValue(c, s);
}
static JSValue say(JSContext *c, JSValueConst this, int argc, JSValueConst *argv, int which, JSValueConst *data) {
  int what = functions[which].what, from = what == ASSERT;
  if (what == SILENT || (what == ASSERT && argc && JS_ToBool(c, argv[0]) > 0)) return JS_UNDEFINED;
  char *text = NULL, number[64];
  size_t n = 0;
  add(&text, &n, "console: ");
  add(&text, &n, functions[which].prefix);
  if (what >= TIME) {
    char *label = NULL;
    size_t k = 0;
    if (argc) add_value(c, &label, &k, argv[0]); else add(&label, &k, "default");
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    double now = (double)t.tv_sec * 1000 + (double)t.tv_nsec / 1e6, before = 0;
    JSAtom key = JS_NewAtom(c, label);
    JSValue old = JS_GetProperty(c, data[what == COUNT], key);
    bool had = JS_IsNumber(old);
    JS_ToFloat64(c, &before, old);
    if (what == TIME_END) JS_DeleteProperty(c, data[0], key, 0);
    else JS_SetProperty(c, data[what == COUNT], key, JS_NewFloat64(c, what == COUNT ? (had ? before : 0) + 1 : now));
    JS_FreeAtom(c, key);
    snprintf(number, sizeof number, what == COUNT ? ": %.0f" : ": %.3f ms", what == COUNT ? (had ? before : 0) + 1 : now - before);
    add(&text, &n, label);
    add(&text, &n, number);
    free(label);
    if (what == TIME || (what == TIME_END && !had)) { free(text); return JS_UNDEFINED; }
  } else {
    for (int i = from; i < argc; i++) { if (i > from) add(&text, &n, " "); add_value(c, &text, &n, argv[i]); }
    if (what == TRACE) {
      JSValue e = JS_NewPlainError(c, "trace"), stack = JS_GetPropertyStr(c, e, "stack");
      add(&text, &n, "\n");
      add_value(c, &text, &n, stack);
      JS_FreeValue(c, e);
      JS_FreeValue(c, stack);
    }
  }
  jsc_print(text);
  free(text);
  return JS_UNDEFINED;
}
void jsc_console(JSContextRef ctx) {
  JSContext *c = js(ctx);
  JSValue global = JS_GetGlobalObject(c), console = JS_NewObject(c), data[2] = {JS_NewObjectProto(c, JS_NULL), JS_NewObjectProto(c, JS_NULL)};
  for (size_t i = 0; i < sizeof functions / sizeof *functions; i++)
    JS_DefinePropertyValueStr(c, console, functions[i].name, JS_NewCFunctionData(c, say, 0, (int)i, 2, data), JS_PROP_C_W_E);
  JS_DefinePropertyValueStr(c, global, "console", console, JS_PROP_CONFIGURABLE | JS_PROP_WRITABLE);
  JS_FreeValue(c, data[0]);
  JS_FreeValue(c, data[1]);
  JS_FreeValue(c, global);
}
