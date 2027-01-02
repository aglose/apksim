// The virtual machines and values of JavaScriptCore's C API over QuickJS-ng.
//
// A JSValueRef is 64 bits that say the whole value: an object is the engine's own pointer to it, other things of its heap have a mark in the
// low three bits, a number is a double with 2^49 added, which no pointer reaches. QuickJS counts references, and the API has no counts except for
// JSValueProtect: "The system doesn't collect JavaScript values that are on the machine stack, are in a register, are receiving protection from
// JSValueProtect". So each value given out keeps one reference in a list, and from time to time the list is gone through (sweep): what is no
// longer found on the stack is let go of.
#include "Internal.h"

void (*jsc_release)(void *object);
void (*jsc_state_release)(void *state);
void (*jsc_created)(JSContextRef ctx);
void (*jsc_print)(const char *line) = apx_log;

// ---- A map of two words ----
#define GONE ((void *)-1)
static size_t map_slot(const Map *m, uintptr_t a, uintptr_t b) {
  uint64_t h = (a * 0x9e3779b97f4a7c15u) ^ (b * 0xc2b2ae3d27d4eb4fu);
  return (size_t)(h >> 20 ^ h) & (m->size - 1);
}
void **map_find(Map *m, uintptr_t a, uintptr_t b) {
  if (!m->size) return NULL;
  for (size_t i = map_slot(m, a, b);; i = (i + 1) & (m->size - 1)) {
    MapEntry *e = &m->at[i];
    if (!e->value) return NULL;
    if (e->value != GONE && e->a == a && e->b == b) return &e->value;
  }
}
void map_set(Map *m, uintptr_t a, uintptr_t b, void *value) {
  void **there = map_find(m, a, b);
  if (there) { *there = value; return; }
  if ((m->used + 1) * 4 > m->size * 3) {
    Map old = *m;
    size_t live = 0;
    for (size_t i = 0; i < old.size; i++) live += old.at[i].value && old.at[i].value != GONE;
    m->size = 16;
    while (m->size < (live + 1) * 2) m->size *= 2;
    m->used = 0;
    m->at = calloc(m->size, sizeof *m->at);
    for (size_t i = 0; i < old.size; i++)
      if (old.at[i].value && old.at[i].value != GONE) map_set(m, old.at[i].a, old.at[i].b, old.at[i].value);
    free(old.at);
  }
  size_t i = map_slot(m, a, b);
  while (m->at[i].value && m->at[i].value != GONE) i = (i + 1) & (m->size - 1);
  if (!m->at[i].value) m->used++;
  m->at[i] = (MapEntry){a, b, value};
}
void map_remove(Map *m, uintptr_t a, uintptr_t b) {
  void **there = map_find(m, a, b);
  if (there) *there = GONE;
}
bool map_next(Map *m, size_t *i, MapEntry **e) {
  for (; *i < m->size; ++*i)
    if (m->at[*i].value && m->at[*i].value != GONE) { *e = &m->at[(*i)++]; return true; }
  return false;
}
void map_free(Map *m) { free(m->at); *m = (Map){0}; }

// ---- Values ----
enum { OBJECT, STRING, SYMBOL, BIG, ROPE, SINGLE, SHORT_BIG };  // in the low three bits below 2^48
#define DOUBLES 0x0002000000000000u
#define SINGLE_OF(n) (((uint64_t)(n) << 3) | SINGLE)
enum { UNDEFINED = 1, NUL, FALSE_, TRUE_ };

JSValueRef ref_of(JSValue v) {
  uint64_t bits;
  int tag = JS_VALUE_GET_NORM_TAG(v);
  switch (tag) {
    case JS_TAG_OBJECT: return JS_VALUE_GET_PTR(v);
    case JS_TAG_STRING: bits = (uint64_t)JS_VALUE_GET_PTR(v) | STRING; break;
    case JS_TAG_STRING_ROPE: bits = (uint64_t)JS_VALUE_GET_PTR(v) | ROPE; break;
    case JS_TAG_SYMBOL: bits = (uint64_t)JS_VALUE_GET_PTR(v) | SYMBOL; break;
    case JS_TAG_BIG_INT: bits = (uint64_t)JS_VALUE_GET_PTR(v) | BIG; break;
    case JS_TAG_SHORT_BIG_INT: bits = (uint64_t)(uint32_t)JS_VALUE_GET_SHORT_BIG_INT(v) << 3 | SHORT_BIG; break;
    case JS_TAG_BOOL: bits = SINGLE_OF(JS_VALUE_GET_BOOL(v) ? TRUE_ : FALSE_); break;
    case JS_TAG_NULL: bits = SINGLE_OF(NUL); break;
    case JS_TAG_INT:
    case JS_TAG_FLOAT64: {
      double d = tag == JS_TAG_INT ? JS_VALUE_GET_INT(v) : JS_VALUE_GET_FLOAT64(v);
      if (d != d) d = NAN;  // one kind of it
      memcpy(&bits, &d, 8);
      bits += DOUBLES;
      break;
    }
    default: bits = SINGLE_OF(UNDEFINED);
  }
  return (JSValueRef)bits;
}
// UNDOCUMENTED what NULL is where a value is asked for: null.
JSValue value_of(JSValueRef ref) {
  uint64_t bits = (uint64_t)ref;
  if (!bits) return JS_NULL;
  if (bits >= DOUBLES) {
    double d;
    bits -= DOUBLES;
    memcpy(&d, &bits, 8);
    return d >= INT32_MIN && d <= INT32_MAX && d == (int32_t)d && !(d == 0 && signbit(d)) ? JS_MKVAL(JS_TAG_INT, (int32_t)d) : __JS_NewFloat64(d);
  }
  void *p = (void *)(bits & ~7ull);
  switch (bits & 7) {
    case OBJECT: return JS_MKPTR(JS_TAG_OBJECT, p);
    case STRING: return JS_MKPTR(JS_TAG_STRING, p);
    case ROPE: return JS_MKPTR(JS_TAG_STRING_ROPE, p);
    case SYMBOL: return JS_MKPTR(JS_TAG_SYMBOL, p);
    case BIG: return JS_MKPTR(JS_TAG_BIG_INT, p);
    case SHORT_BIG: return JS_MKVAL(JS_TAG_SHORT_BIG_INT, (int32_t)(bits >> 3));
    default: break;
  }
  return bits == SINGLE_OF(NUL) ? JS_NULL : bits == SINGLE_OF(TRUE_) ? JS_TRUE : bits == SINGLE_OF(FALSE_) ? JS_FALSE : JS_UNDEFINED;
}
bool jsc_is_heap(JSValueRef ref) { return ref && (uint64_t)ref < DOUBLES && ((uint64_t)ref & 7) < SINGLE; }

// ---- Threads ----
static pthread_key_t thread_key;
static pthread_once_t thread_once = PTHREAD_ONCE_INIT;
static __thread Thread *this_thread;
static __thread uintptr_t stack_low, stack_top;
static void thread_release(Thread *t) { if (atomic_fetch_sub(&t->refs, 1) == 1) free(t); }
static void thread_ended(void *p) { atomic_store(&((Thread *)p)->ended, true); thread_release(p); }
static void thread_setup(void) { pthread_key_create(&thread_key, thread_ended); }
static Thread *thread_now(void) {
  if (this_thread) return this_thread;
  pthread_once(&thread_once, thread_setup);
  Thread *t = pthread_getspecific(thread_key);
  if (!t) {
    t = calloc(1, sizeof *t);
    atomic_store(&t->refs, 1);
    pthread_setspecific(thread_key, t);
  }
  pthread_t me = pthread_self();
  stack_top = (uintptr_t)pthread_get_stackaddr_np(me);
  stack_low = stack_top - pthread_get_stacksize_np(me);
  return this_thread = t;
}

// ---- What was given out ----
static void drop(VM *vm, Recent *r) {
  thread_release(r->thread);
  JS_FreeValueRT(vm->rt, value_of(r->ref));
}
static __attribute__((noinline)) void search_stack(Map *wanted) {
  uintptr_t sp;
  __asm__("mov %0, sp" : "=r"(sp));
  for (uintptr_t *p = (uintptr_t *)(sp & ~7ul); (uintptr_t)p < stack_top; p++) {
    void **there = *p && *p < DOUBLES ? map_find(wanted, *p, 0) : NULL;
    if (there) *there = (void *)2;
  }
}
// Those of another thread stay until that has ended, and those that are only kept for now go at once.
// Those of a scope stay as well: its end is known.
static bool stays(Recent *r, Thread *me, Map *wanted) {
  if (r->kind == YOUNG) return false;
  if (r->thread != me) return !atomic_load(&r->thread->ended);
  void **found = map_find(wanted, (uintptr_t)r->ref, 0);
  return r->kind == OURS || *found == (void *)2;
}
static void sweep(VM *vm) {
  Thread *me = thread_now();
  uintptr_t here = (uintptr_t)__builtin_frame_address(0);
  if (here < stack_low || here >= stack_top) return;  // a stack of the app's own making
  uint64_t registers[10];
  __asm__ volatile("stp x19, x20, [%0]\n stp x21, x22, [%0, #16]\n stp x23, x24, [%0, #32]\n stp x25, x26, [%0, #48]\n stp x27, x28, [%0, #64]"
                   :: "r"(registers) : "memory");
  Map wanted = {0};
  for (size_t i = 0; i < vm->recents; i++) if (vm->recent[i].thread == me && vm->recent[i].kind != YOUNG) map_set(&wanted, (uintptr_t)vm->recent[i].ref, 0, (void *)1);
  search_stack(&wanted);
  __asm__ volatile("" :: "r"(registers) : "memory");
  // Out of the list first: letting go can run finalizers of the app.
  Recent *old = vm->recent;
  size_t n = vm->recents, kept = 0;
  Recent *gone = malloc((n + 1) * sizeof *gone);
  size_t goners = 0;
  for (JSCScope *s = vm->scopes; s; s = s->up) {
    size_t mark = 0;
    for (size_t i = 0; i < s->mark && i < n; i++) mark += stays(&old[i], me, &wanted);
    s->mark = mark;
  }
  for (size_t i = 0; i < n; i++) {
    Recent r = old[i];
    if (stays(&r, me, &wanted)) old[kept++] = r;
    else gone[goners++] = r;
  }
  vm->recents = kept;
  vm->limit = kept * 2 > 1024 ? kept * 2 : 1024;
  for (size_t i = 0; i < goners; i++) drop(vm, &gone[i]);
  free(gone);
  map_free(&wanted);
}
static void keep(VM *vm, JSValueRef ref, RefKind kind) {  // takes a reference over
  if (vm->recents >= vm->limit) sweep(vm);
  Thread *me = thread_now();
  for (size_t i = vm->recents, n = 0; i-- && n < 4; n++)
    if (vm->recent[i].ref == ref && vm->recent[i].kind == kind && vm->recent[i].thread == me) { JS_FreeValueRT(vm->rt, value_of(ref)); return; }
  if (vm->recents == vm->room) vm->recent = realloc(vm->recent, (vm->room = vm->room ? vm->room * 2 : 64) * sizeof *vm->recent);
  atomic_fetch_add(&me->refs, 1);
  vm->recent[vm->recents++] = (Recent){ref, me, kind};
}
JSValueRef give(VM *vm, JSValue v) {
  JSValueRef ref = ref_of(v);
  if (jsc_is_heap(ref)) keep(vm, ref, vm->ours ? OURS : APP);
  return ref;
}
void jsc_keep_for_now(JSContextRef ctx, JSValueRef value) {
  if (!jsc_is_heap(value)) return;
  IN(ctx);
  keep(vm, value, YOUNG);
  JS_DupValue(c, value_of(value));
  vm_leave(vm);
}
void jsc_begin(JSContextRef ctx, JSCScope *s) {
  VM *vm = home(ctx)->vm;
  vm_enter(vm);
  *s = (JSCScope){ctx, vm, vm->recents, vm->ours, vm->scopes};
  vm->scopes = s;
  vm->ours = true;
}
void jsc_end(JSCScope *s) {
  VM *vm = s->vm;
  size_t kept = s->mark, n = 0;
  Recent some[32], *gone = vm->recents - kept > 32 ? malloc((vm->recents - kept) * sizeof *gone) : some;
  for (size_t i = s->mark; i < vm->recents; i++) {
    if (vm->recent[i].kind == OURS) gone[n++] = vm->recent[i];
    else vm->recent[kept++] = vm->recent[i];
  }
  vm->recents = kept;
  vm->scopes = s->up;
  vm->ours = s->ours;
  for (size_t i = 0; i < n; i++) drop(vm, &gone[i]);
  if (gone != some) free(gone);
  vm_leave(vm);
}
bool jsc_app_begin(JSContextRef ctx) {
  VM *vm = home(ctx)->vm;
  bool before = vm->ours;
  vm->ours = false;
  return before;
}
void jsc_app_end(JSContextRef ctx, bool before) { home(ctx)->vm->ours = before; }

// ---- The lock ----
void vm_later(VM *vm, void *object) {
  if (vm->deads == vm->dead_room) vm->dead = realloc(vm->dead, (vm->dead_room = vm->dead_room ? vm->dead_room * 2 : 16) * sizeof *vm->dead);
  vm->dead[vm->deads++] = object;
}
void vm_enter(VM *vm) {
  pthread_mutex_lock(&vm->lock);
  if (vm->depth++) return;
  thread_now();
  uintptr_t here = (uintptr_t)__builtin_frame_address(0);
  JS_UpdateStackTop(vm->rt);
  if (here > stack_low && here < stack_top) {  // what is left of it, less some for what a script calls
    size_t left = here - stack_low, spare = left / 4 < 128 << 10 ? left / 4 : 128 << 10;
    JS_SetMaxStackSize(vm->rt, left - spare);
  } else {
    JS_SetMaxStackSize(vm->rt, 128 << 10);
  }
}
static void unprotect(VM *vm, JSValueRef value) {
  void **count = map_find(&vm->protected, (uintptr_t)value, 0);
  if (!count) return;  // more often than protected: the app's mistake
  size_t n = (size_t)*count - 1;
  if (n) *count = (void *)n;
  else map_remove(&vm->protected, (uintptr_t)value, 0);
  JS_FreeValueRT(vm->rt, value_of(value));
}
static void late_unprotects(VM *vm) {
  pthread_mutex_lock(&vm->late_lock);
  JSValueRef *late = vm->late;
  size_t n = vm->lates;
  vm->late = NULL;
  vm->lates = vm->late_room = 0;
  pthread_mutex_unlock(&vm->late_lock);
  for (size_t i = 0; i < n; i++) unprotect(vm, late[i]);
  free(late);
}
static void run_jobs(VM *vm) {
  JSContext *c;
  while (JS_IsJobPending(vm->rt))
    if (JS_ExecutePendingJob(vm->rt, &c) < 0 && c) JS_FreeValue(c, JS_GetException(c));
}
static void home_empty(Home *h) {  // of the values it holds, some of which hold the context
  for (int i = 0; i < INTRINSICS; i++) { JS_FreeValueRT(h->vm->rt, h->intrinsic[i]); h->intrinsic[i] = JS_UNDEFINED; }
  for (size_t i = 0; i < h->prototype_count; i++) { JS_FreeValueRT(h->vm->rt, h->prototypes[i].prototype); JSClassRelease(h->prototypes[i].cls); }
  free(h->prototypes);
  h->prototypes = NULL;
  h->prototype_count = 0;
}
static void context_end(Home *h) {
  if (h->freed) return;
  h->freed = true;
  if (h->objc.state && jsc_state_release) jsc_state_release(h->objc.state);
  h->objc = (JSCContextData){0};
  home_empty(h);
  JS_FreeContext(h->js);
}
static void vm_end(VM *vm) {
  for (Home *h = vm->homes; h; h = h->next) context_end(h);
  late_unprotects(vm);
  size_t n = vm->recents;
  vm->recents = 0;
  for (size_t i = 0; i < n; i++) drop(vm, &vm->recent[i]);
  MapEntry *e;
  for (size_t i = 0; map_next(&vm->protected, &i, &e);)  // that nobody unprotected
    for (size_t k = (size_t)e->value; k; k--) JS_FreeValueRT(vm->rt, value_of((JSValueRef)e->a));
  for (Home *h = vm->homes; h; h = h->next) home_empty(h);
  JS_FreeRuntime(vm->rt);
  for (Home *h = vm->homes, *next; h; h = next) {
    next = h->next;
    global_class_end(h);
    if (h->name) JSStringRelease(h->name);
    if (h->global_class) JSClassRelease(h->global_class);
    free(h);
  }
  map_free(&vm->protected);
  map_free(&vm->wrappers);
  free(vm->recent);
}
void vm_leave(VM *vm) {
  bool over = false;
  if (vm->depth == 1) {
    late_unprotects(vm);
    run_jobs(vm);
    bool collect = false;
    for (Home *h = vm->homes; h; h = h->next)
      if (h->ended && !h->freed) { context_end(h); collect = true; }
    if (vm->ending) { vm_end(vm); over = true; }
    else if (collect) { JS_RunGC(vm->rt); run_jobs(vm); }
  }
  void **dead = NULL;
  size_t n = 0;
  if (vm->depth == 1) { dead = vm->dead; n = vm->deads; vm->dead = NULL; vm->deads = vm->dead_room = 0; }
  vm->depth--;
  pthread_mutex_unlock(&vm->lock);
  if (over) {
    pthread_mutex_destroy(&vm->lock);
    pthread_mutex_destroy(&vm->late_lock);
    free(vm);
  }
  for (size_t i = 0; i < n; i++) if (jsc_release) jsc_release(dead[i]);  // whose -dealloc may use the API
  free(dead);
}
void jsc_lock(JSContextGroupRef group) { vm_enter((VM *)group); }
void jsc_unlock(JSContextGroupRef group) { vm_leave((VM *)group); }
JSContextRef jsc_any_context(JSContextGroupRef group) {
  for (Home *h = ((VM *)group)->homes; h; h = h->next) if (!h->ended) return (JSContextRef)h->js;
  return NULL;
}
void jsc_unprotect_soon(JSContextGroupRef group, JSValueRef value) {
  if (!jsc_is_heap(value)) return;
  VM *vm = (VM *)group;
  if (!pthread_mutex_trylock(&vm->lock)) {
    pthread_mutex_unlock(&vm->lock);  // vm_enter takes it again: nothing is lost if another is quicker
    vm_enter(vm);
    unprotect(vm, value);
    vm_leave(vm);
    return;
  }
  pthread_mutex_lock(&vm->late_lock);
  if (vm->lates == vm->late_room) vm->late = realloc(vm->late, (vm->late_room = vm->late_room ? vm->late_room * 2 : 16) * sizeof *vm->late);
  vm->late[vm->lates++] = value;
  pthread_mutex_unlock(&vm->late_lock);
}

// ---- Groups and contexts ----
static VM *mutable(JSContextGroupRef group) { return (VM *)group; }
JSContextGroupRef JSContextGroupCreate(void) {
  VM *vm = calloc(1, sizeof *vm);
  pthread_mutexattr_t recursive;
  pthread_mutexattr_init(&recursive);
  pthread_mutexattr_settype(&recursive, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_init(&vm->lock, &recursive);
  pthread_mutexattr_destroy(&recursive);
  pthread_mutex_init(&vm->late_lock, NULL);
  vm->rt = JS_NewRuntime();
  vm->refs = 1;
  vm->limit = 1024;
  JS_SetRuntimeOpaque(vm->rt, vm);
  JS_SetGCThreshold(vm->rt, 1 << 20);
  classes_register(vm->rt);
  return vm;
}
JSContextGroupRef JSContextGroupRetain(JSContextGroupRef group) {
  if (!group) return NULL;
  VM *vm = mutable(group);
  vm_enter(vm);
  vm->refs++;
  vm_leave(vm);
  return group;
}
void JSContextGroupRelease(JSContextGroupRef group) {
  if (!group) return;
  VM *vm = mutable(group);
  vm_enter(vm);
  if (!--vm->refs) vm->ending = true;
  vm_leave(vm);
}
static JSValue where(JSContext *c, JSValueConst this, int argc, JSValueConst *argv, int which);
static JSValue where_set(JSContext *c, JSValueConst this, int argc, JSValueConst *argv, int which);
static JSValue absent(JSContext *c, JSValueConst this, int argc, JSValueConst *argv, int which);

JSGlobalContextRef JSGlobalContextCreate(JSClassRef globalObjectClass) { return JSGlobalContextCreateInGroup(NULL, globalObjectClass); }
JSGlobalContextRef JSGlobalContextCreateInGroup(JSContextGroupRef group, JSClassRef globalObjectClass) {
  VM *vm = mutable(group ? JSContextGroupRetain(group) : JSContextGroupCreate());
  vm_enter(vm);
  JSContext *c = JS_NewContext(vm->rt);
  Home *h = calloc(1, sizeof *h);
  h->js = c;
  h->vm = vm;
  h->refs = 1;
  h->next = vm->homes;
  vm->homes = h;
  for (int i = 0; i < INTRINSICS; i++) h->intrinsic[i] = JS_UNDEFINED;
  JS_SetContextOpaque(c, h);
  // Before a script can put something else in their places.
  static const char mine[] =
      "[Object.defineProperty,WeakRef,WeakRef.prototype.deref,Function,Date,Error,RegExp,BigInt,(a,b)=>a==b?1:a>b?2:a<b?3:0]";
  JSValue all = JS_Eval(c, mine, sizeof mine - 1, "", JS_EVAL_TYPE_GLOBAL);
  for (int i = 0; i < INTRINSICS; i++) h->intrinsic[i] = JS_GetPropertyUint32(c, all, (uint32_t)i);
  JS_FreeValue(c, all);
  // `line`, `column` and `sourceURL` of errors, which apps ask an exception for. UNDOCUMENTED.
  JSValue error = JS_GetPropertyStr(c, h->intrinsic[ERROR], "prototype"), global = JS_GetGlobalObject(c);
  static const char *const names[] = {"line", "column", "sourceURL"}, *const missing[] = {"Intl", "WebAssembly"};
  JSCFunctionType get, set;
  for (int i = 0; i < 3; i++) {
    get.generic_magic = where;
    set.generic_magic = where_set;
    JSAtom name = JS_NewAtom(c, names[i]);
    JS_DefinePropertyGetSet(c, error, name, JS_NewCFunction2(c, get.generic, names[i], 0, JS_CFUNC_generic_magic, i),
                            JS_NewCFunction2(c, set.generic, names[i], 1, JS_CFUNC_generic_magic, i), JS_PROP_CONFIGURABLE);
    JS_FreeAtom(c, name);
  }
  for (int i = 0; i < 2; i++) {
    get.generic_magic = absent;
    JSAtom name = JS_NewAtom(c, missing[i]);
    JS_DefinePropertyGetSet(c, global, name, JS_NewCFunction2(c, get.generic, missing[i], 0, JS_CFUNC_generic_magic, i), JS_UNDEFINED, JS_PROP_CONFIGURABLE);
    JS_FreeAtom(c, name);
  }
  JS_FreeValue(c, error);
  JS_FreeValue(c, global);
  jsc_console((JSContextRef)c);
  if (jsc_created) jsc_created((JSContextRef)c);
  if (globalObjectClass) { h->global_class = JSClassRetain(globalObjectClass); global_class_install(h); }
  vm_leave(vm);
  return (JSGlobalContextRef)c;
}
JSGlobalContextRef JSGlobalContextRetain(JSGlobalContextRef ctx) {
  if (!ctx) return NULL;
  IN(ctx);
  home(ctx)->refs++;
  vm_leave(vm);
  return ctx;
}
void JSGlobalContextRelease(JSGlobalContextRef ctx) {
  if (!ctx) return;
  IN(ctx);
  if (!--home(ctx)->refs) {
    home(ctx)->ended = true;
    if (!--vm->refs) vm->ending = true;
  }
  vm_leave(vm);
}
JSObjectRef JSContextGetGlobalObject(JSContextRef ctx) {
  if (!ctx) return NULL;
  IN(ctx);
  JSValueRef global = give(vm, JS_GetGlobalObject(c));
  vm_leave(vm);
  return (JSObjectRef)global;
}
JSContextGroupRef JSContextGetGroup(JSContextRef ctx) { return ctx ? home(ctx)->vm : NULL; }
JSGlobalContextRef JSContextGetGlobalContext(JSContextRef ctx) { return (JSGlobalContextRef)ctx; }
JSStringRef JSGlobalContextCopyName(JSGlobalContextRef ctx) {
  if (!ctx) return NULL;
  IN(ctx);
  JSStringRef name = JSStringRetain(home(ctx)->name);
  vm_leave(vm);
  return name;
}
void JSGlobalContextSetName(JSGlobalContextRef ctx, JSStringRef name) {
  if (!ctx) return;
  IN(ctx);
  JSStringRef old = home(ctx)->name;
  home(ctx)->name = name ? JSStringRetain(name) : NULL;
  if (old) JSStringRelease(old);
  vm_leave(vm);
}
// Nobody can inspect a context here, as on a phone that no Mac is connected to: the setting is only kept.
bool JSGlobalContextIsInspectable(JSGlobalContextRef ctx) { return ctx && home(ctx)->inspectable; }
void JSGlobalContextSetInspectable(JSGlobalContextRef ctx, bool inspectable) { if (ctx) home(ctx)->inspectable = inspectable; }
void *objc_initWeak(void **slot, void *object), *objc_loadWeakRetained(void **slot);
void objc_destroyWeak(void **slot);
void jsc_slot_set(void **slot, void *object) { objc_destroyWeak(slot); objc_initWeak(slot, object); }
void *jsc_slot_get(void **slot) { return objc_loadWeakRetained(slot); }
void jsc_slot_leave(void **slot, void *object) { if (!*slot || *slot == object) { objc_destroyWeak(slot); *slot = NULL; } }
JSCContextData *jsc_context_data(JSContextRef ctx) { return &home(ctx)->objc; }
void **jsc_group_data(JSContextGroupRef group) { return &mutable(group)->objc; }
bool jsc_same_group(JSContextRef a, JSContextRef b) { return home(a)->vm == home(b)->vm; }

void JSGarbageCollect(JSContextRef ctx) {
  if (!ctx) return;
  IN(ctx);
  sweep(vm);
  JS_RunGC(vm->rt);
  vm_leave(vm);
}
void JSValueProtect(JSContextRef ctx, JSValueRef value) {
  if (!ctx || !jsc_is_heap(value)) return;
  IN(ctx);
  JS_DupValue(c, value_of(value));
  void **count = map_find(&vm->protected, (uintptr_t)value, 0);
  map_set(&vm->protected, (uintptr_t)value, 0, (void *)(count ? (size_t)*count + 1 : 1));
  vm_leave(vm);
}
void JSValueUnprotect(JSContextRef ctx, JSValueRef value) {
  if (!ctx || !jsc_is_heap(value)) return;
  IN(ctx);
  // What the caller still works with is found on its stack, as if it had just been given out.
  if (map_find(&vm->protected, (uintptr_t)value, 0)) { give(vm, JS_DupValue(c, value_of(value))); unprotect(vm, value); }
  vm_leave(vm);
}

// ---- Exceptions ----
bool failed(JSContextRef ctx, JSValue v, JSValueRef *exception) {
  if (!JS_IsException(v)) return false;
  JSContext *c = js(ctx);
  JS_ResetUncatchableError(c);
  JSValue e = JS_GetException(c);
  if (exception) *exception = give(home(ctx)->vm, e);
  else JS_FreeValue(c, e);
  return true;
}
bool failed_int(JSContextRef ctx, int result, JSValueRef *exception) { return result < 0 && failed(ctx, JS_EXCEPTION, exception); }
JSValue thrown(JSContext *c, JSValueRef exception) { return JS_Throw(c, JS_DupValue(c, value_of(exception))); }
JSValue *values_of(size_t n, const JSValueRef refs[]) {
  JSValue *v = malloc((n + 1) * sizeof *v);
  for (size_t i = 0; i < n; i++) v[i] = value_of(refs[i]);
  v[n] = JS_UNDEFINED;
  return v;
}
static const char *line_end(const char *p) { while (*p && *p != 10) p++; return p; }
// From the first place that the stack names: "    at f (FILE:LINE:COLUMN)" or "    at FILE:LINE:COLUMN".
static JSValue where(JSContext *c, JSValueConst this, int argc, JSValueConst *argv, int which) {
  if (!JS_IsError(this)) return JS_UNDEFINED;
  JSValue stack = JS_GetPropertyStr(c, this, "stack"), answer = JS_UNDEFINED;
  const char *text = JS_IsString(stack) ? JS_ToCString(c, stack) : NULL;
  for (const char *line = text; line && *line && JS_IsUndefined(answer);) {
    const char *end = line_end(line), *last = end;
    if (last > line && last[-1] == ')') last--;
    const char *a = last;
    while (a > line && a[-1] >= '0' && a[-1] <= '9') a--;
    const char *b = a > line ? a - 1 : a;
    while (a < last && b > line && b[-1] >= '0' && b[-1] <= '9') b--;
    if (a < last && b > line && a[-1] == ':' && b < a - 1 && b[-1] == ':') {
      const char *start = line;
      for (const char *p = line; p + 1 < b; p++) if (p[0] == ' ' && p[1] == '(') { start = p + 2; break; }
      if (start == line) start += 7 <= end - line ? 7 : 0;
      if (which == 0) answer = JS_NewInt32(c, atoi(b));
      else if (which == 1) answer = JS_NewInt32(c, atoi(a));
      else if (b - 1 > start) answer = JS_NewStringLen(c, start, (size_t)(b - 1 - start));
      break;
    }
    line = *end ? end + 1 : end;
  }
  if (text) JS_FreeCString(c, text);
  JS_FreeValue(c, stack);
  if (JS_IsException(answer)) { JS_FreeValue(c, JS_GetException(c)); return JS_UNDEFINED; }
  return answer;
}
static JSValue where_set(JSContext *c, JSValueConst this, int argc, JSValueConst *argv, int which) {
  static const char *const names[] = {"line", "column", "sourceURL"};
  if (JS_IsObject(this)) JS_DefinePropertyValueStr(c, this, names[which], argc ? JS_DupValue(c, argv[0]) : JS_UNDEFINED, JS_PROP_C_W_E);
  return JS_UNDEFINED;
}
static JSValue absent(JSContext *c, JSValueConst this, int argc, JSValueConst *argv, int which) {
  apx_gap(which ? "JavaScriptCore: WebAssembly (the script engine has none)" : "JavaScriptCore: Intl (the script engine has none)");
  return JS_UNDEFINED;
}
JSValueRef jsc_error(JSContextRef ctx, const char *constructor, const char *message) {
  IN(ctx);
  JSValue e = !strcmp(constructor, "TypeError") ? JS_NewTypeError(c, "%s", message)
              : !strcmp(constructor, "RangeError") ? JS_NewRangeError(c, "%s", message) : JS_NewPlainError(c, "%s", message);
  JSValueRef ref = give(vm, e);
  vm_leave(vm);
  return ref;
}

// ---- Scripts ----
static JSValue evaluate(JSContext *c, const char *text, size_t n, JSValueConst this, JSStringRef url, int line, int flags) {
  char *file = url ? string_utf8(url, NULL) : strdup("");
  JSEvalOptions options = {.version = JS_EVAL_OPTIONS_VERSION, .eval_flags = JS_EVAL_TYPE_GLOBAL | flags, .filename = file, .line_num = line > 0 ? line : 1};
  JSValue v = JS_EvalThis2(c, this, text, n, &options);
  free(file);
  return v;
}
JSValueRef JSEvaluateScript(JSContextRef ctx, JSStringRef script, JSObjectRef thisObject, JSStringRef sourceURL, int startingLineNumber, JSValueRef *exception) {
  if (!ctx || !script) return NULL;
  IN(ctx);
  size_t n;
  char *text = string_utf8(script, &n);
  JSValue this = thisObject ? JS_DupValue(c, value_of(thisObject)) : JS_GetGlobalObject(c);
  JSValue v = evaluate(c, text, n, this, sourceURL, startingLineNumber, 0);
  JS_FreeValue(c, this);
  free(text);
  JSValueRef result = failed(ctx, v, exception) ? NULL : give(vm, v);
  vm_leave(vm);
  return result;
}
bool JSCheckScriptSyntax(JSContextRef ctx, JSStringRef script, JSStringRef sourceURL, int startingLineNumber, JSValueRef *exception) {
  if (!ctx || !script) return false;
  IN(ctx);
  size_t n;
  char *text = string_utf8(script, &n);
  JSValue v = evaluate(c, text, n, JS_UNDEFINED, sourceURL, startingLineNumber, JS_EVAL_FLAG_COMPILE_ONLY);
  free(text);
  bool good = !failed(ctx, v, exception);
  if (good) JS_FreeValue(c, v);
  vm_leave(vm);
  return good;
}
JSObjectRef JSObjectMakeFunction(JSContextRef ctx, JSStringRef name, unsigned parameterCount, const JSStringRef parameterNames[], JSStringRef body,
                                 JSStringRef sourceURL, int startingLineNumber, JSValueRef *exception) {
  if (!ctx || !body) return NULL;
  IN(ctx);
  // The Function constructor says whether the parts are what they claim to be. It has no place for the source's name and line.
  JSValue *parts = calloc(parameterCount + 1, sizeof *parts);
  size_t room = 64, bodies, n = 0;
  char *text = string_utf8(body, &bodies), *names = calloc(1, 1), *called = name ? string_utf8(name, NULL) : strdup("");
  for (unsigned i = 0; i < parameterCount; i++) {
    size_t length;
    char *p = string_utf8(parameterNames[i], &length);
    parts[i] = string_value(c, parameterNames[i]);
    names = realloc(names, n + length + 2);
    n += (size_t)snprintf(names + n, length + 2, "%s%s", i ? "," : "", p);
    free(p);
  }
  parts[parameterCount] = string_value(c, body);
  JSValue f = JS_CallConstructor(c, home(ctx)->intrinsic[FUNCTION], (int)parameterCount + 1, parts);
  for (unsigned i = 0; i <= parameterCount; i++) JS_FreeValue(c, parts[i]);
  free(parts);
  if (!JS_IsException(f)) {
    // UNDOCUMENTED what a name is that cannot stand in a declaration: only the function's `name`.
    char *source = malloc(room += n + bodies);
    int length = snprintf(source, room, "(function(%s){%s\n})", names, text);
    JS_FreeValue(c, f);
    f = evaluate(c, source, (size_t)length, JS_UNDEFINED, sourceURL, startingLineNumber, 0);
    if (!JS_IsException(f)) JS_DefinePropertyValueStr(c, f, "name", JS_NewString(c, called), JS_PROP_CONFIGURABLE);
    free(source);
  }
  free(names);
  free(called);
  free(text);
  JSValueRef result = failed(ctx, f, exception) ? NULL : give(vm, f);
  vm_leave(vm);
  return (JSObjectRef)result;
}

// ---- Strings ----
JSStringRef string_make(const JSChar *characters, size_t n) {
  JSStringRef s = malloc(sizeof *s + (n + 1) * sizeof(JSChar));
  atomic_init(&s->refs, 1);
  s->length = n;
  if (characters && n) memcpy(s->characters, characters, n * sizeof(JSChar));
  s->characters[n] = 0;
  return s;
}
JSStringRef JSStringCreateWithCharacters(const JSChar *chars, size_t numChars) { return string_make(chars, numChars); }
// UNDOCUMENTED what bytes that are not UTF-8 become: U+FFFD.
JSStringRef JSStringCreateWithUTF8CString(const char *string) {
  if (!string) return NULL;
  size_t n = strlen(string), at = 0;
  JSStringRef s = string_make(NULL, n);
  for (const uint8_t *p = (const uint8_t *)string; *p;) {
    int more = *p < 0x80 ? 0 : *p >= 0xc2 && *p < 0xe0 ? 1 : *p >= 0xe0 && *p < 0xf0 ? 2 : *p >= 0xf0 && *p < 0xf5 ? 3 : -1;
    uint32_t ch = more <= 0 ? *p : *p & (0x3f >> more);
    int i = 1;
    for (; i <= more && (p[i] & 0xc0) == 0x80; i++) ch = ch << 6 | (p[i] & 0x3f);
    bool bad = more < 0 || i <= more || (more == 2 && (ch < 0x800 || (ch >= 0xd800 && ch < 0xe000))) || (more == 3 && (ch < 0x10000 || ch > 0x10ffff));
    if (bad) { ch = 0xfffd; i = 1; }
    p += i;
    if (ch >= 0x10000) { s->characters[at++] = (JSChar)(0xd7c0 + (ch >> 10)); ch = 0xdc00 | (ch & 0x3ff); }
    s->characters[at++] = (JSChar)ch;
  }
  s->length = at;
  s->characters[at] = 0;
  return s;
}
JSStringRef JSStringRetain(JSStringRef string) { if (string) atomic_fetch_add(&string->refs, 1); return string; }
void JSStringRelease(JSStringRef string) { if (string && atomic_fetch_sub(&string->refs, 1) == 1) free(string); }
size_t JSStringGetLength(JSStringRef string) { return string ? string->length : 0; }
const JSChar *JSStringGetCharactersPtr(JSStringRef string) { return string ? string->characters : NULL; }
size_t JSStringGetMaximumUTF8CStringSize(JSStringRef string) { return string ? string->length * 3 + 1 : 1; }
// One half of a pair alone: as three bytes for the engine, which has such strings, and U+FFFD for the app.
static size_t to_utf8(JSStringRef s, char *out, size_t room, bool halves) {
  size_t at = 0;
  for (size_t i = 0; i < s->length; i++) {
    uint32_t ch = s->characters[i];
    if (ch >= 0xd800 && ch < 0xdc00 && i + 1 < s->length && (s->characters[i + 1] & 0xfc00) == 0xdc00) ch = 0x10000 + ((ch & 0x3ff) << 10) + (s->characters[++i] & 0x3ff);
    else if ((ch & 0xf800) == 0xd800 && !halves) ch = 0xfffd;
    size_t n = ch < 0x80 ? 1 : ch < 0x800 ? 2 : ch < 0x10000 ? 3 : 4;
    if (at + n >= room) break;
    if (n == 1) { out[at++] = (char)ch; continue; }
    out[at++] = (char)((0xf00 >> n) | ch >> (6 * (n - 1)));
    for (size_t k = n - 1; k--;) out[at++] = (char)(0x80 | ((ch >> (6 * k)) & 0x3f));
  }
  out[at++] = 0;
  return at;
}
size_t JSStringGetUTF8CString(JSStringRef string, char *buffer, size_t bufferSize) {
  return !string || !buffer || !bufferSize ? 0 : to_utf8(string, buffer, bufferSize, false);
}
char *string_utf8(JSStringRef s, size_t *n) {
  size_t room = JSStringGetMaximumUTF8CStringSize(s) + 1;
  char *out = malloc(room);
  size_t length = to_utf8(s, out, room, true);
  if (n) *n = length - 1;
  return out;
}
bool JSStringIsEqual(JSStringRef a, JSStringRef b) {
  return a == b || (a && b && a->length == b->length && !memcmp(a->characters, b->characters, a->length * sizeof(JSChar)));
}
bool JSStringIsEqualToUTF8CString(JSStringRef a, const char *b) {
  JSStringRef other = JSStringCreateWithUTF8CString(b);
  bool same = JSStringIsEqual(a, other);
  JSStringRelease(other);
  return same;
}
JSStringRef string_of(JSContext *c, JSValueConst v) {
  size_t n;
  const uint16_t *characters = JS_ToCStringLenUTF16(c, &n, v);
  if (!characters) return NULL;
  JSStringRef s = string_make(characters, n);
  JS_FreeCStringUTF16(c, characters);
  return s;
}
JSValue string_value(JSContext *c, JSStringRef s) { return s ? JS_NewStringUTF16(c, s->characters, s->length) : JS_NewString(c, ""); }
JSAtom atom_of(JSContext *c, JSStringRef s) {
  char ascii[64];
  size_t i = 0;
  if (s->length < sizeof ascii)
    while (i < s->length && s->characters[i] < 0x80 && s->characters[i]) { ascii[i] = (char)s->characters[i]; i++; }
  if (i && i == s->length) return JS_NewAtomLen(c, ascii, i);
  JSValue v = string_value(c, s);
  JSAtom a = JS_ValueToAtom(c, v);
  JS_FreeValue(c, v);
  return a;
}

// ---- JSValueRef.h ----
JSType JSValueGetType(JSContextRef ctx, JSValueRef value) {
  switch (JS_VALUE_GET_NORM_TAG(value_of(value))) {
    case JS_TAG_OBJECT: return kJSTypeObject;
    case JS_TAG_STRING: case JS_TAG_STRING_ROPE: return kJSTypeString;
    case JS_TAG_SYMBOL: return kJSTypeSymbol;
    case JS_TAG_BIG_INT: case JS_TAG_SHORT_BIG_INT: return kJSTypeBigInt;
    case JS_TAG_BOOL: return kJSTypeBoolean;
    case JS_TAG_NULL: return kJSTypeNull;
    case JS_TAG_INT: case JS_TAG_FLOAT64: return kJSTypeNumber;
    default: return kJSTypeUndefined;
  }
}
#define IS(name, type) bool JSValueIs##name(JSContextRef ctx, JSValueRef value) { return JSValueGetType(ctx, value) == kJSType##type; }
IS(Undefined, Undefined) IS(Null, Null) IS(Boolean, Boolean) IS(Number, Number) IS(String, String) IS(Symbol, Symbol) IS(Object, Object) IS(BigInt, BigInt)
bool JSValueIsArray(JSContextRef ctx, JSValueRef value) { return JS_IsArray(value_of(value)); }
bool JSValueIsDate(JSContextRef ctx, JSValueRef value) { return JS_IsDate(value_of(value)); }
bool JSValueIsEqual(JSContextRef ctx, JSValueRef a, JSValueRef b, JSValueRef *exception) {
  IN(ctx);
  int same = JS_IsEqual(c, value_of(a), value_of(b));
  bool result = !failed_int(ctx, same, exception) && same;
  vm_leave(vm);
  return result;
}
bool JSValueIsStrictEqual(JSContextRef ctx, JSValueRef a, JSValueRef b) {
  IN(ctx);
  bool same = JS_IsStrictEqual(c, value_of(a), value_of(b));
  vm_leave(vm);
  return same;
}
bool JSValueIsInstanceOfConstructor(JSContextRef ctx, JSValueRef value, JSObjectRef constructor, JSValueRef *exception) {
  IN(ctx);
  int is = JS_IsInstanceOf(c, value_of(value), value_of(constructor));
  bool result = !failed_int(ctx, is, exception) && is;
  vm_leave(vm);
  return result;
}
JSValueRef JSValueMakeUndefined(JSContextRef ctx) { return ref_of(JS_UNDEFINED); }
JSValueRef JSValueMakeNull(JSContextRef ctx) { return ref_of(JS_NULL); }
JSValueRef JSValueMakeBoolean(JSContextRef ctx, bool boolean) { return ref_of(boolean ? JS_TRUE : JS_FALSE); }
JSValueRef JSValueMakeNumber(JSContextRef ctx, double number) { return ref_of(__JS_NewFloat64(number)); }
JSValueRef JSValueMakeString(JSContextRef ctx, JSStringRef string) {
  if (!ctx) return NULL;
  IN(ctx);
  JSValueRef v = give(vm, string_value(c, string));
  vm_leave(vm);
  return v;
}
JSValueRef JSValueMakeSymbol(JSContextRef ctx, JSStringRef description) {
  if (!ctx) return NULL;
  IN(ctx);
  char *text = description ? string_utf8(description, NULL) : NULL;
  JSValueRef v = give(vm, JS_NewSymbol(c, text, false));
  free(text);
  vm_leave(vm);
  return v;
}
JSValueRef JSValueMakeFromJSONString(JSContextRef ctx, JSStringRef string) {
  if (!ctx || !string) return NULL;
  IN(ctx);
  size_t n;
  char *text = string_utf8(string, &n);
  JSValue v = JS_ParseJSON(c, text, n, "");
  free(text);
  JSValueRef result = failed(ctx, v, NULL) ? NULL : give(vm, v);
  vm_leave(vm);
  return result;
}
JSStringRef JSValueCreateJSONString(JSContextRef ctx, JSValueRef value, unsigned indent, JSValueRef *exception) {
  if (!ctx) return NULL;
  IN(ctx);
  JSValue v = JS_JSONStringify(c, value_of(value), JS_UNDEFINED, JS_NewInt32(c, indent > 10 ? 10 : (int)indent));
  JSStringRef s = failed(ctx, v, exception) || JS_IsUndefined(v) ? NULL : string_of(c, v);
  JS_FreeValue(c, v);
  vm_leave(vm);
  return s;
}
bool JSValueToBoolean(JSContextRef ctx, JSValueRef value) {
  if (!ctx || !jsc_is_heap(value)) return ctx && JS_ToBool(js(ctx), value_of(value)) > 0;
  IN(ctx);  // the engine counts a reference of its own meanwhile
  bool is = JS_ToBool(c, value_of(value)) > 0;
  vm_leave(vm);
  return is;
}
double JSValueToNumber(JSContextRef ctx, JSValueRef value, JSValueRef *exception) {
  if (!ctx) return NAN;
  if ((uint64_t)value >= DOUBLES) { uint64_t bits = (uint64_t)value - DOUBLES; double d; memcpy(&d, &bits, 8); return d; }
  IN(ctx);
  double d = NAN;
  if (failed_int(ctx, JS_ToFloat64(c, &d, value_of(value)), exception)) d = NAN;
  vm_leave(vm);
  return d;
}
JSStringRef JSValueToStringCopy(JSContextRef ctx, JSValueRef value, JSValueRef *exception) {
  if (!ctx) return NULL;
  IN(ctx);
  JSStringRef s = string_of(c, value_of(value));
  if (!s) failed(ctx, JS_EXCEPTION, exception);
  vm_leave(vm);
  return s;
}
JSObjectRef JSValueToObject(JSContextRef ctx, JSValueRef value, JSValueRef *exception) {
  if (!ctx) return NULL;
  IN(ctx);
  JSValue v = JS_ToObject(c, value_of(value));
  JSValueRef o = failed(ctx, v, exception) ? NULL : give(vm, v);
  vm_leave(vm);
  return (JSObjectRef)o;
}
// All integers of the iOS 18 functions come from here: a BigInt is cut to 64 bits, everything else goes by way of a number.
static int64_t to_integer(JSContextRef ctx, JSValueRef value, JSValueRef *exception) {
  if (!ctx) return 0;
  IN(ctx);
  int64_t n = 0;
  JSValue v = value_of(value);
  JSValue number = JS_IsBigInt(v) ? JS_DupValue(c, v) : JS_ToNumber(c, v);
  if (!failed(ctx, number, exception)) {
    if (JS_IsBigInt(number)) JS_ToBigInt64(c, &n, number);
    else JS_ToInt64(c, &n, number);
    JS_FreeValue(c, number);
  }
  vm_leave(vm);
  return n;
}
int32_t JSValueToInt32(JSContextRef ctx, JSValueRef value, JSValueRef *exception) { return (int32_t)to_integer(ctx, value, exception); }
uint32_t JSValueToUInt32(JSContextRef ctx, JSValueRef value, JSValueRef *exception) { return (uint32_t)to_integer(ctx, value, exception); }
int64_t JSValueToInt64(JSContextRef ctx, JSValueRef value, JSValueRef *exception) { return to_integer(ctx, value, exception); }
uint64_t JSValueToUInt64(JSContextRef ctx, JSValueRef value, JSValueRef *exception) { return (uint64_t)to_integer(ctx, value, exception); }

static JSValueRef made(JSContextRef ctx, JSValue v, JSValueRef *exception) {  // leaves the lock of the caller
  VM *vm = home(ctx)->vm;
  JSValueRef r = failed(ctx, v, exception) ? NULL : give(vm, v);
  vm_leave(vm);
  return r;
}
JSValueRef JSBigIntCreateWithInt64(JSContextRef ctx, int64_t integer, JSValueRef *exception) { IN(ctx); return made(ctx, JS_NewBigInt64(c, integer), exception); }
JSValueRef JSBigIntCreateWithUInt64(JSContextRef ctx, uint64_t integer, JSValueRef *exception) { IN(ctx); return made(ctx, JS_NewBigUint64(c, integer), exception); }
JSValueRef JSBigIntCreateWithDouble(JSContextRef ctx, double value, JSValueRef *exception) {
  IN(ctx);
  JSValue v = JS_NewFloat64(c, value);
  return made(ctx, JS_Call(c, home(ctx)->intrinsic[BIGINT], JS_UNDEFINED, 1, &v), exception);
}
JSValueRef JSBigIntCreateWithString(JSContextRef ctx, JSStringRef string, JSValueRef *exception) {
  IN(ctx);
  JSValue s = string_value(c, string), v = JS_Call(c, home(ctx)->intrinsic[BIGINT], JS_UNDEFINED, 1, &s);
  JS_FreeValue(c, s);
  return made(ctx, v, exception);
}
JSRelationCondition JSValueCompare(JSContextRef ctx, JSValueRef left, JSValueRef right, JSValueRef *exception) {
  IN(ctx);
  JSValue both[2] = {value_of(left), value_of(right)};
  JSValue v = JS_Call(c, home(ctx)->intrinsic[COMPARE], JS_UNDEFINED, 2, both);
  JSRelationCondition r = failed(ctx, v, exception) ? kJSRelationConditionUndefined : (JSRelationCondition)JS_VALUE_GET_INT(v);
  vm_leave(vm);
  return r;
}
JSRelationCondition JSValueCompareDouble(JSContextRef ctx, JSValueRef left, double right, JSValueRef *exception) {
  if (JSValueIsBigInt(ctx, left)) return JSValueCompare(ctx, left, JSValueMakeNumber(ctx, right), exception);
  JSValueRef e = NULL;
  double l = JSValueToNumber(ctx, left, &e);
  if (e && exception) *exception = e;
  return e || l != l || right != right ? kJSRelationConditionUndefined : l == right ? kJSRelationConditionEqual : l > right ? kJSRelationConditionGreaterThan : kJSRelationConditionLessThan;
}
// "left is converted to an integer": what comes after its point does not count. A BigInt is compared whole.
static JSRelationCondition compare_integer(JSContextRef ctx, JSValueRef left, JSValueRef right, JSValueRef *exception) {
  if (!JSValueIsBigInt(ctx, left)) {
    JSValueRef e = NULL;
    double l = JSValueToNumber(ctx, left, &e);
    if (e && exception) *exception = e;
    if (e || l != l) return kJSRelationConditionUndefined;
    left = JSValueMakeNumber(ctx, trunc(l));
  }
  return JSValueCompare(ctx, left, right, exception);
}
JSRelationCondition JSValueCompareInt64(JSContextRef ctx, JSValueRef left, int64_t right, JSValueRef *exception) {
  return compare_integer(ctx, left, JSBigIntCreateWithInt64(ctx, right, NULL), exception);
}
JSRelationCondition JSValueCompareUInt64(JSContextRef ctx, JSValueRef left, uint64_t right, JSValueRef *exception) {
  return compare_integer(ctx, left, JSBigIntCreateWithUInt64(ctx, right, NULL), exception);
}

// ---- For the Objective-C half ----
JSObjectRef jsc_weak_make(JSContextRef ctx, JSValueRef object) {
  IN(ctx);
  JSValue v = value_of(object);
  return (JSObjectRef)made(ctx, JS_CallConstructor(c, home(ctx)->intrinsic[WEAK_REF], 1, &v), NULL);
}
JSValueRef jsc_weak_get(JSContextRef ctx, JSValueRef weak) {
  IN(ctx);
  JSValueRef v = made(ctx, JS_Call(c, home(ctx)->intrinsic[DEREF], value_of(weak), 0, NULL), NULL);
  return JSValueIsObject(ctx, v) ? v : NULL;
}
void jsc_define_descriptor(JSContextRef ctx, JSValueRef object, JSValueRef key, JSValueRef descriptor, JSValueRef *exception) {
  IN(ctx);
  JSValue args[3] = {value_of(object), value_of(key), value_of(descriptor)};
  made(ctx, JS_Call(c, home(ctx)->intrinsic[DEFINE_PROPERTY], JS_UNDEFINED, 3, args), exception);
}
void jsc_define(JSContextRef ctx, JSObjectRef object, JSValueRef key, JSValueRef value, JSObjectRef getter, JSObjectRef setter, JSPropertyAttributes attributes) {
  IN(ctx);
  int flags = JS_PROP_HAS_CONFIGURABLE | JS_PROP_HAS_ENUMERABLE | (attributes & kJSPropertyAttributeDontDelete ? 0 : JS_PROP_CONFIGURABLE) |
              (attributes & kJSPropertyAttributeDontEnum ? 0 : JS_PROP_ENUMERABLE);
  if (value) flags |= JS_PROP_HAS_VALUE | JS_PROP_HAS_WRITABLE | (attributes & kJSPropertyAttributeReadOnly ? 0 : JS_PROP_WRITABLE);
  else flags |= JS_PROP_HAS_GET | JS_PROP_HAS_SET;
  JSAtom name = JS_ValueToAtom(c, value_of(key));
  failed_int(ctx, JS_DefineProperty(c, value_of(object), name, value ? value_of(value) : JS_UNDEFINED, getter ? value_of(getter) : JS_UNDEFINED,
                                    setter ? value_of(setter) : JS_UNDEFINED, flags), NULL);
  JS_FreeAtom(c, name);
  vm_leave(vm);
}
JSObjectRef jsc_intrinsic_prototype(JSContextRef ctx, const char *constructor) {
  IN(ctx);
  JSValue global = JS_GetGlobalObject(c), f = JS_GetPropertyStr(c, global, constructor);
  JSValueRef p = made(ctx, JS_GetPropertyStr(c, f, "prototype"), NULL);
  JS_FreeValue(c, global);
  JS_FreeValue(c, f);
  return (JSObjectRef)p;
}
