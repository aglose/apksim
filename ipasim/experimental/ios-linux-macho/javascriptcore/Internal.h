// Shared by the files that see QuickJS.
#ifndef APX_JSC_INTERNAL_H
#define APX_JSC_INTERNAL_H
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "quickjs.h"
#include "Engine.h"

void apx_gap(const char *what);
void apx_log(const char *line);

typedef struct { uintptr_t a, b; void *value; } MapEntry;
typedef struct { MapEntry *at; size_t size, used; } Map;  // `used` counts the removed as well
void **map_find(Map *m, uintptr_t a, uintptr_t b);
void map_set(Map *m, uintptr_t a, uintptr_t b, void *value);
void map_remove(Map *m, uintptr_t a, uintptr_t b);
void map_free(Map *m);
bool map_next(Map *m, size_t *i, MapEntry **e);

typedef struct Thread { atomic_int refs; atomic_bool ended; } Thread;
typedef enum { APP, OURS, YOUNG } RefKind;
typedef struct { JSValueRef ref; Thread *thread; RefKind kind; } Recent;

typedef struct Home Home;
typedef struct OpaqueJSContextGroup {
  pthread_mutex_t lock;
  int depth;           // of the thread that has the lock
  long refs;           // under the lock
  JSRuntime *rt;
  bool ending, ours;
  Recent *recent;      // what was given out and is not known to be done with: each holds a reference
  size_t recents, room, limit;
  JSCScope *scopes;
  Map protected;       // value -> count
  Map wrappers;        // context, object -> wrapper
  void **dead;         // the app's objects to release after the lock
  size_t deads, dead_room;
  pthread_mutex_t late_lock;
  JSValueRef *late;    // JSValueUnprotect of other threads
  size_t lates, late_room;
  Home *homes;
  void *objc;
} VM;

enum { DEFINE_PROPERTY, WEAK_REF, DEREF, FUNCTION, DATE, ERROR, REGEXP, BIGINT, COMPARE, INTRINSICS };
typedef struct { JSClassRef cls; JSValue prototype; } Prototype;
struct Home {  // what we know of one context; freed with the group, as functions of a context can outlive it
  JSContext *js;
  VM *vm;
  Home *next;
  long refs;
  bool ended, freed, inspectable;
  JSStringRef name;
  JSValue intrinsic[INTRINSICS];
  Prototype *prototypes;
  size_t prototype_count;
  JSClassRef global_class;
  JSObjectRef global;  // while an object of that class: until its last callback
  void *global_private;
  Home *next_global;
  JSCContextData objc;
};
static inline Home *home(JSContextRef ctx) { return JS_GetContextOpaque((JSContext *)ctx); }
static inline JSContext *js(JSContextRef ctx) { return (JSContext *)ctx; }
void vm_enter(VM *vm);
void vm_leave(VM *vm);
#define IN(ctx) VM *const vm = home(ctx)->vm; JSContext *const c = js(ctx); vm_enter(vm); (void)c

JSValue value_of(JSValueRef ref);                    // borrowed
JSValueRef ref_of(JSValue v);                        // the same bits, no reference
JSValueRef give(VM *vm, JSValue v);                  // takes v, and keeps it for as long as the caller may need it
bool failed(JSContextRef ctx, JSValue v, JSValueRef *exception);  // tells of an exception, if v is that
bool failed_int(JSContextRef ctx, int result, JSValueRef *exception);
JSValue thrown(JSContext *c, JSValueRef exception);  // the other way
JSValue *values_of(size_t n, const JSValueRef refs[]);
void vm_later(VM *vm, void *object);

struct OpaqueJSString { atomic_int refs; size_t length; JSChar characters[]; };
JSStringRef string_make(const JSChar *characters, size_t n);
JSStringRef string_of(JSContext *c, JSValueConst v);  // NULL and an exception if it does not convert
JSValue string_value(JSContext *c, JSStringRef s);
JSAtom atom_of(JSContext *c, JSStringRef s);
char *string_utf8(JSStringRef s, size_t *n);          // malloc

struct OpaqueJSClass {
  atomic_int refs;
  JSClassDefinition d;
  JSStaticValue *values;
  JSStaticFunction *functions;
  JSStringRef *value_names;
};
void classes_register(JSRuntime *rt);
JSValue class_prototype(Home *h, JSClassRef cls);
void global_class_install(Home *h);
void global_class_end(Home *h);
JSValue native_function(JSContext *c, JSStringRef name, JSObjectCallAsFunctionCallback callback, JSCNative function, void *info, unsigned length);
#endif
