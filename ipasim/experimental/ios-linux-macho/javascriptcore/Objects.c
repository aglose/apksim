// Objects of JavaScriptCore's C API: JSClassDefinition with its callbacks, functions in C, properties and typed arrays; and the wrappers and
// nodes that the Objective-C half uses.
#include "Internal.h"

const JSClassDefinition kJSClassDefinitionEmpty;
// The same in every runtime, as they are asked for in the same order.
static JSClassID plain_id, callable_id, native_id, wrapper_id, node_id;

// ---- Classes ----
JSClassRef JSClassCreate(const JSClassDefinition *definition) {
  if (!definition) return NULL;
  JSClassRef k = calloc(1, sizeof *k);
  atomic_init(&k->refs, 1);
  k->d = *definition;
  k->d.className = strdup(definition->className ? definition->className : "Object");
  if (k->d.parentClass) JSClassRetain(k->d.parentClass);
  size_t n = 0, f = 0;
  while (definition->staticValues && definition->staticValues[n].name) n++;
  while (definition->staticFunctions && definition->staticFunctions[f].name) f++;
  k->values = calloc(n + 1, sizeof *k->values);
  k->value_names = calloc(n + 1, sizeof *k->value_names);
  k->functions = calloc(f + 1, sizeof *k->functions);
  for (size_t i = 0; i < n; i++) {
    k->values[i] = definition->staticValues[i];
    k->values[i].name = strdup(k->values[i].name);
    k->value_names[i] = JSStringCreateWithUTF8CString(k->values[i].name);
  }
  for (size_t i = 0; i < f; i++) { k->functions[i] = definition->staticFunctions[i]; k->functions[i].name = strdup(k->functions[i].name); }
  k->d.staticValues = k->values;
  k->d.staticFunctions = k->functions;
  return k;
}
JSClassRef JSClassRetain(JSClassRef k) { if (k) atomic_fetch_add(&k->refs, 1); return k; }
void JSClassRelease(JSClassRef k) {
  if (!k || atomic_fetch_sub(&k->refs, 1) != 1) return;
  for (size_t i = 0; k->values[i].name; i++) { free((char *)k->values[i].name); JSStringRelease(k->value_names[i]); }
  for (size_t i = 0; k->functions[i].name; i++) free((char *)k->functions[i].name);
  free(k->values);
  free(k->value_names);
  free(k->functions);
  free((char *)k->d.className);
  JSClassRelease(k->d.parentClass);
  free(k);
}
#define EACH(k, of) for (JSClassRef k = (of); k; k = k->d.parentClass)

// An object of such a class. Its properties are in another object, so that the callbacks are asked first each time.
typedef struct { JSClassRef cls; void *private; JSValue own; Home *global; } Object;
static Object *object_of(JSValueConst v) {
  JSClassID id = JS_GetClassID(v);
  return id == plain_id || id == callable_id ? JS_GetOpaque(v, id) : NULL;
}
// A global object is one of the engine's own, with no place for us. These are the contexts whose global object has a class, the newest first.
static pthread_mutex_t globals_lock = PTHREAD_MUTEX_INITIALIZER;
static Home *_Atomic globals;
static Home *home_of_global(JSValueRef object) {
  if (!atomic_load(&globals)) return NULL;
  pthread_mutex_lock(&globals_lock);
  Home *h = globals;
  while (h && h->global != object) h = h->next_global;
  pthread_mutex_unlock(&globals_lock);
  return h;
}
static JSClassRef class_of(JSValueConst v) {
  Object *o = object_of(v);
  Home *h = o || !JS_IsObject(v) ? NULL : home_of_global(ref_of(v));
  return o ? o->cls : h ? h->global_class : NULL;
}
// What the callbacks get as the object: for the class of a global object, that.
static JSValue self_of(JSContext *c, JSValueConst v, Object *o) { return o->global ? JS_GetGlobalObject(o->global->js) : JS_DupValue(c, v); }

typedef struct { VM *vm; bool ours; } Called;
static Called call_app(JSContext *c) {
  Called k = {home((JSContextRef)c)->vm, false};
  k.ours = k.vm->ours;
  k.vm->ours = false;
  return k;
}
static bool call_done(Called k, JSContext *c, JSValueRef exception) {  // false when the callback has thrown
  k.vm->ours = k.ours;
  if (!exception) return true;
  thrown(c, exception);
  return false;
}
// The name that callbacks get. They are not asked about symbols: UNDOCUMENTED, a JSStringRef has no way to say it.
static JSStringRef callback_name(JSContext *c, JSAtom atom) {
  JSValue v = JS_AtomToValue(c, atom);
  JSStringRef s = JS_IsSymbol(v) ? NULL : string_of(c, v);
  JS_FreeValue(c, v);
  return s;
}
static int flags_of(JSPropertyAttributes a) {
  return (a & kJSPropertyAttributeReadOnly ? 0 : JS_PROP_WRITABLE) | (a & kJSPropertyAttributeDontEnum ? 0 : JS_PROP_ENUMERABLE) |
         (a & kJSPropertyAttributeDontDelete ? 0 : JS_PROP_CONFIGURABLE);
}
static bool wants(JSClassRef k, size_t callback) { EACH(p, k) if (*(void **)((char *)&p->d + callback)) return true; return false; }
#define WANTS(k, callback) wants(k, offsetof(JSClassDefinition, callback))

static JSValue to_primitive(JSContext *c, JSValueConst this, int argc, JSValueConst *argv) {
  JSClassRef of = class_of(this);
  if (!of) return JS_ThrowTypeError(c, "not an object of the class");
  const char *hint = argc ? JS_ToCString(c, argv[0]) : NULL;
  JSType type = hint && !strcmp(hint, "string") ? kJSTypeString : kJSTypeNumber;
  if (hint) JS_FreeCString(c, hint);
  EACH(k, of) {
    if (!k->d.convertToType) continue;
    JSValueRef e = NULL;
    Called call = call_app(c);
    JSValueRef v = k->d.convertToType((JSContextRef)c, (JSObjectRef)ref_of(this), type, &e);
    if (!call_done(call, c, e)) return JS_EXCEPTION;
    if (v) return JS_DupValue(c, value_of(v));
  }
  static const char *const names[] = {"valueOf", "toString"};
  for (int i = 0; i < 2; i++) {
    JSValue f = JS_GetPropertyStr(c, this, names[(type == kJSTypeString) ^ i]);
    if (!JS_IsFunction(c, f)) { JS_FreeValue(c, f); continue; }
    JSValue v = JS_Call(c, f, this, 0, NULL);
    JS_FreeValue(c, f);
    if (!JS_IsObject(v)) return v;
    JS_FreeValue(c, v);
  }
  return JS_ThrowTypeError(c, "cannot convert the object to a primitive value");
}
static JSValue has_instance(JSContext *c, JSValueConst this, int argc, JSValueConst *argv) {
  if (argc) EACH(k, class_of(this)) {
    if (!k->d.hasInstance) continue;
    JSValueRef e = NULL;
    Called call = call_app(c);
    bool is = k->d.hasInstance((JSContextRef)c, (JSObjectRef)ref_of(this), ref_of(argv[0]), &e);
    return call_done(call, c, e) ? JS_NewBool(c, is) : JS_EXCEPTION;
  }
  return JS_FALSE;  // "If this callback is NULL, instanceof expressions that target your object return false."
}
// What the callbacks and static values have under the name. 1, 0 or -1 for an exception.
static int from_callbacks(JSContext *c, JSValueConst obj, Object *o, JSStringRef name, JSValue *value, int *flags) {
  if (!name) return 0;
  JSValue self = self_of(c, obj, o);
  JSObjectRef me = (JSObjectRef)ref_of(self);
  int found = 0;
  EACH(k, o->cls) {
    JSValueRef e = NULL, v = NULL;
    if (k->d.getProperty || k->d.hasProperty) {
      Called call = call_app(c);
      bool has = !k->d.hasProperty || k->d.hasProperty((JSContextRef)c, me, name);
      if (has && k->d.getProperty) v = k->d.getProperty((JSContextRef)c, me, name, &e);
      else if (has) v = JSValueMakeUndefined((JSContextRef)c);
      if (!call_done(call, c, e)) { found = -1; break; }
      if (v) { *value = JS_DupValue(c, value_of(v)); *flags = JS_PROP_C_W_E; found = 1; break; }
    }
    for (size_t i = 0; k->values[i].name; i++) {
      if (!JSStringIsEqual(k->value_names[i], name)) continue;
      Called call = call_app(c);
      if (k->values[i].getProperty) v = k->values[i].getProperty((JSContextRef)c, me, name, &e);
      if (!call_done(call, c, e)) { found = -1; break; }
      if (!v && k->values[i].getProperty) continue;  // "returns NULL": the request goes on
      *value = v ? JS_DupValue(c, value_of(v)) : JS_UNDEFINED;
      *flags = flags_of(k->values[i].attributes);
      found = 1;
      break;
    }
    if (found) break;
  }
  JS_FreeValue(c, self);
  return found;
}
static JSAtom symbol_atom(JSContext *c, const char *name) {
  JSValue g = JS_GetGlobalObject(c), s = JS_GetPropertyStr(c, g, "Symbol"), v = JS_GetPropertyStr(c, s, name);
  JSAtom a = JS_ValueToAtom(c, v);
  JS_FreeValue(c, g);
  JS_FreeValue(c, s);
  JS_FreeValue(c, v);
  return a;
}
static int get_own(JSContext *c, JSPropertyDescriptor *d, JSValueConst obj, JSAtom atom) {
  Object *o = object_of(obj);
  if (!o) return 0;
  JSValue v;
  int flags;
  JSStringRef name = callback_name(c, atom);
  int found = from_callbacks(c, obj, o, name, &v, &flags);
  if (!name) {
    JSAtom primitive = symbol_atom(c, "toPrimitive"), instance = symbol_atom(c, "hasInstance");
    found = (atom == primitive && WANTS(o->cls, convertToType)) || (atom == instance && (!o->global || WANTS(o->cls, hasInstance)));
    if (found) {
      v = atom == instance ? JS_NewCFunction(c, has_instance, "[Symbol.hasInstance]", 1) : JS_NewCFunction(c, to_primitive, "[Symbol.toPrimitive]", 1);
      flags = JS_PROP_CONFIGURABLE | JS_PROP_WRITABLE;
    }
    JS_FreeAtom(c, primitive);
    JS_FreeAtom(c, instance);
  }
  if (name) JSStringRelease(name);
  if (found < 0) return -1;
  if (found && (!name && JS_IsObject(o->own))) {  // the app may have its own symbols
    JSPropertyDescriptor own;
    if (JS_GetOwnProperty(c, &own, o->own, atom) > 0) { JS_FreeValue(c, v); if (d) *d = own; else { JS_FreeValue(c, own.value); JS_FreeValue(c, own.getter); JS_FreeValue(c, own.setter); } return 1; }
  }
  if (found) {
    if (d) *d = (JSPropertyDescriptor){flags, v, JS_UNDEFINED, JS_UNDEFINED};
    else JS_FreeValue(c, v);
    return 1;
  }
  return JS_IsObject(o->own) ? JS_GetOwnProperty(c, d, o->own, atom) : 0;
}
struct OpaqueJSPropertyNameAccumulator { JSContext *c; JSPropertyEnum *at; uint32_t n, room; Map known; };
static void add_name(JSPropertyNameAccumulatorRef a, JSAtom atom) {  // takes the atom
  if (map_find(&a->known, atom, 0)) { JS_FreeAtom(a->c, atom); return; }
  map_set(&a->known, atom, 0, a);
  if (a->n == a->room) a->at = js_realloc(a->c, a->at, (a->room = a->room ? a->room * 2 : 16) * sizeof *a->at);
  a->at[a->n++] = (JSPropertyEnum){true, atom};
}
void JSPropertyNameAccumulatorAddName(JSPropertyNameAccumulatorRef accumulator, JSStringRef propertyName) {
  if (accumulator && propertyName) add_name(accumulator, atom_of(accumulator->c, propertyName));
}
static int own_names(JSContext *c, JSPropertyEnum **names, uint32_t *n, JSValueConst obj) {
  struct OpaqueJSPropertyNameAccumulator a = {c};
  Object *o = object_of(obj);
  if (o) {
    JSValue self = self_of(c, obj, o);
    EACH(k, o->cls) {
      if (k->d.getPropertyNames) {
        Called call = call_app(c);
        k->d.getPropertyNames((JSContextRef)c, (JSObjectRef)ref_of(self), &a);
        call_done(call, c, NULL);
      }
      for (size_t i = 0; k->values[i].name; i++) add_name(&a, atom_of(c, k->value_names[i]));
    }
    JS_FreeValue(c, self);
    JSPropertyEnum *own = NULL;
    uint32_t count = 0;
    if (JS_IsObject(o->own) && !JS_GetOwnPropertyNames(c, &own, &count, o->own, JS_GPN_STRING_MASK | JS_GPN_SYMBOL_MASK)) {
      for (uint32_t i = 0; i < count; i++) add_name(&a, JS_DupAtom(c, own[i].atom));
      JS_FreePropertyEnum(c, own, count);
    }
  }
  map_free(&a.known);
  if (!a.at) a.at = js_malloc(c, sizeof *a.at);
  *names = a.at;
  *n = a.n;
  return 0;
}
static int delete_own(JSContext *c, JSValueConst obj, JSAtom atom) {
  Object *o = object_of(obj);
  if (!o) return 1;
  JSStringRef name = callback_name(c, atom);
  int result = 2;
  if (name) {
    JSValue self = self_of(c, obj, o);
    EACH(k, o->cls) {
      if (k->d.deleteProperty) {
        JSValueRef e = NULL;
        Called call = call_app(c);
        bool gone = k->d.deleteProperty((JSContextRef)c, (JSObjectRef)ref_of(self), name, &e);
        if (!call_done(call, c, e)) result = -1;
        else if (gone) result = 1;
        if (result != 2) break;
      }
      for (size_t i = 0; k->values[i].name && result == 2; i++)
        if (JSStringIsEqual(k->value_names[i], name)) result = !(k->values[i].attributes & kJSPropertyAttributeDontDelete);
      if (result != 2) break;
    }
    JS_FreeValue(c, self);
    JSStringRelease(name);
  }
  return result != 2 ? result : JS_IsObject(o->own) ? JS_DeleteProperty(c, o->own, atom, 0) : 1;
}
static JSValue own_properties(JSContext *c, Object *o) {
  if (!JS_IsObject(o->own)) o->own = JS_NewObjectProto(c, JS_NULL);
  return o->own;
}
static int define_own(JSContext *c, JSValueConst obj, JSAtom atom, JSValueConst value, JSValueConst getter, JSValueConst setter, int flags) {
  Object *o = object_of(obj);
  return o ? JS_DefineProperty(c, own_properties(c, o), atom, value, getter, setter, flags) : 0;
}
static int refuse(JSContext *c, int flags, JSAtom atom) {
  if (!(flags & JS_PROP_THROW)) {  // only for strict code, and the engine does not tell whether that is running, but by what it does
    if (!(flags & JS_PROP_THROW_STRICT)) return 0;
    JSValue sealed = JS_NewObjectProto(c, JS_NULL);
    JS_PreventExtensions(c, sealed);
    int strict = JS_DefinePropertyValue(c, sealed, atom, JS_UNDEFINED, JS_PROP_C_W_E | JS_PROP_THROW_STRICT);
    JS_FreeValue(c, sealed);
    if (strict >= 0) return 0;
    JS_FreeValue(c, JS_GetException(c));
  }
  const char *name = JS_AtomToCString(c, atom);
  JS_ThrowTypeError(c, "'%s' is read-only", name ? name : "");
  if (name) JS_FreeCString(c, name);
  return -1;
}
static int set_any(JSContext *c, JSValueConst obj, JSAtom atom, JSValueConst value, JSValueConst receiver, int flags) {
  Object *o = object_of(obj);
  if (!o) return 0;
  bool mine = o->global || (JS_IsObject(receiver) && JS_VALUE_GET_PTR(receiver) == JS_VALUE_GET_PTR(obj));
  JSStringRef name = mine ? callback_name(c, atom) : NULL;
  int result = 2;
  if (name) {
    JSValue self = self_of(c, obj, o);
    JSObjectRef me = (JSObjectRef)ref_of(self);
    EACH(k, o->cls) {
      JSValueRef e = NULL;
      if (k->d.setProperty) {
        Called call = call_app(c);
        bool done = k->d.setProperty((JSContextRef)c, me, name, ref_of(value), &e);
        if (!call_done(call, c, e)) result = -1;
        else if (done) result = 1;
        if (result != 2) break;
      }
      for (size_t i = 0; k->values[i].name && result == 2; i++) {
        if (!JSStringIsEqual(k->value_names[i], name)) continue;
        if (k->values[i].attributes & kJSPropertyAttributeReadOnly) { result = refuse(c, flags, atom); break; }
        if (!k->values[i].setProperty) continue;
        Called call = call_app(c);
        bool done = k->values[i].setProperty((JSContextRef)c, me, name, ref_of(value), &e);
        if (!call_done(call, c, e)) result = -1;
        else if (done) result = 1;
      }
      if (result != 2) break;
    }
    JS_FreeValue(c, self);
    JSStringRelease(name);
    if (result != 2) return result;
  }
  // As for every object: the first property of that name on the way up says whether and how it can be set.
  JSValue at = JS_DupValue(c, obj);
  for (bool first = true; JS_IsObject(at); first = false) {
    JSPropertyDescriptor d;
    int has = first ? (JS_IsObject(o->own) ? JS_GetOwnProperty(c, &d, o->own, atom) : 0) : JS_GetOwnProperty(c, &d, at, atom);
    if (has < 0) { JS_FreeValue(c, at); return -1; }
    if (has) {
      JS_FreeValue(c, at);
      JS_FreeValue(c, d.value);
      result = 2;
      if (d.flags & JS_PROP_GETSET) {
        JSValue v = JS_IsFunction(c, d.setter) ? JS_Call(c, d.setter, receiver, 1, &value) : JS_UNDEFINED;
        result = JS_IsException(v) ? -1 : JS_IsUndefined(d.setter) ? refuse(c, flags, atom) : 1;
        JS_FreeValue(c, v);
        JS_FreeValue(c, d.getter);
        JS_FreeValue(c, d.setter);
        return result;
      }
      if (!(d.flags & JS_PROP_WRITABLE)) return refuse(c, flags, atom);
      if (first && mine && !o->global) return JS_DefinePropertyValue(c, o->own, atom, JS_DupValue(c, value), JS_PROP_HAS_VALUE);
      at = JS_UNDEFINED;
      break;
    }
    JSValue up = JS_GetPrototype(c, at);
    JS_FreeValue(c, at);
    at = up;
  }
  if (!JS_IsObject(receiver)) return refuse(c, flags, atom);
  return JS_DefinePropertyValue(c, mine && !o->global ? own_properties(c, o) : receiver, atom, JS_DupValue(c, value), JS_PROP_C_W_E);
}
static JSValue call_object(JSContext *c, JSValueConst f, JSValueConst this, int argc, JSValueConst *argv, int flags) {
  Object *o = object_of(f);
  JSValueRef e = NULL, result = NULL, few[8], *args = argc > 8 ? malloc((size_t)argc * sizeof *args) : few;
  for (int i = 0; i < argc; i++) args[i] = ref_of(argv[i]);
  JSValue answer = JS_UNDEFINED, self = JS_UNDEFINED;
  bool construct = flags & JS_CALL_FLAG_CONSTRUCTOR, found = false;
  if (!construct) self = JS_IsUndefined(this) || JS_IsNull(this) ? JS_GetGlobalObject(c) : JS_ToObject(c, this);
  EACH(k, o ? o->cls : NULL) {
    if (construct ? !k->d.callAsConstructor : !k->d.callAsFunction) continue;
    found = true;
    Called call = call_app(c);
    result = construct ? k->d.callAsConstructor((JSContextRef)c, (JSObjectRef)ref_of(f), (size_t)argc, args, &e)
                       : k->d.callAsFunction((JSContextRef)c, (JSObjectRef)ref_of(f), (JSObjectRef)ref_of(self), (size_t)argc, args, &e);
    if (!call_done(call, c, e)) answer = JS_EXCEPTION;
    else if (result) answer = JS_DupValue(c, value_of(result));
    break;
  }
  JS_FreeValue(c, self);
  if (args != few) free(args);
  if (!found) return JS_ThrowTypeError(c, construct ? "not a constructor" : "not a function");
  if (construct && !JS_IsException(answer) && !JS_IsObject(answer)) { JS_FreeValue(c, answer); return JS_ThrowTypeError(c, "the constructor returned no object"); }
  return answer;
}
static void finalize(JSClassRef cls, JSObjectRef object) { EACH(k, cls) if (k->d.finalize) k->d.finalize(object); }
static void object_end(JSRuntime *rt, JSValueConst v) {
  Object *o = object_of(v);
  if (!o) return;
  if (!o->global) finalize(o->cls, (JSObjectRef)ref_of(v));
  else if (o->global->freed) global_class_end(o->global);  // the global object goes with this one. Otherwise a script has parted them.
  JS_FreeValueRT(rt, o->own);
  JSClassRelease(o->cls);
  free(o);
}
static void object_mark(JSRuntime *rt, JSValueConst v, JS_MarkFunc *mark) { Object *o = object_of(v); if (o) JS_MarkValue(rt, o->own, mark); }

// ---- Functions in C ----
typedef struct {
  JSObjectCallAsFunctionCallback callback;
  JSObjectCallAsConstructorCallback construct;
  JSClassRef cls;  // of JSObjectMakeConstructor
  JSCNative function;
  void *info;
  Home *home;
} Native;
static JSValue call_native(JSContext *c, JSValueConst f, JSValueConst this, int argc, JSValueConst *argv, int flags) {
  Native *n = JS_GetOpaque(f, native_id);
  if (!n->home->ended) c = n->home->js;
  JSContextRef ctx = (JSContextRef)c;
  JSValueRef e = NULL, result = NULL, few[8], *args = argc > 8 ? malloc((size_t)argc * sizeof *args) : few;
  JSObjectRef me = (JSObjectRef)ref_of(f);
  for (int i = 0; i < argc; i++) args[i] = ref_of(argv[i]);
  bool construct = flags & JS_CALL_FLAG_CONSTRUCTOR, needs_object = false;
  JSValue self = JS_UNDEFINED;
  if (n->function) {
    JSCScope scope;
    jsc_begin(ctx, &scope);
    result = n->function(ctx, me, construct ? JSValueMakeUndefined(ctx) : ref_of(this), (size_t)argc, args, construct, n->info, &e);
    JSValue answer = e ? thrown(c, e) : result ? JS_DupValue(c, value_of(result)) : JS_UNDEFINED;
    jsc_end(&scope);
    if (args != few) free(args);
    return answer;
  }
  Called call = call_app(c);
  if (n->callback) {
    self = JS_IsUndefined(this) || JS_IsNull(this) ? JS_GetGlobalObject(c) : JS_ToObject(c, this);
    result = n->callback(ctx, me, (JSObjectRef)ref_of(self), (size_t)argc, args, &e);
  } else if (!construct) {
    e = jsc_error(ctx, "TypeError", "a constructor needs `new`");
  } else {
    needs_object = true;
    result = n->construct ? n->construct(ctx, me, (size_t)argc, args, &e) : JSObjectMake(ctx, n->cls, NULL);
  }
  JSValue answer = !call_done(call, c, e) ? JS_EXCEPTION : result ? JS_DupValue(c, value_of(result)) : JS_UNDEFINED;
  JS_FreeValue(c, self);
  if (args != few) free(args);
  if (needs_object && !JS_IsException(answer) && !JS_IsObject(answer)) { JS_FreeValue(c, answer); return JS_ThrowTypeError(c, "the constructor returned no object"); }
  return answer;
}
static void native_end(JSRuntime *rt, JSValueConst v) {
  Native *n = JS_GetOpaque(v, native_id);
  if (!n) return;
  if (n->info) vm_later(JS_GetRuntimeOpaque(rt), n->info);
  if (n->cls) JSClassRelease(n->cls);
  free(n);
}
static JSValue native_make(JSContext *c, Native it, JSValueConst prototype, JSStringRef name, unsigned length, bool constructor) {
  JSValue f = JS_NewObjectProtoClass(c, prototype, native_id);
  Native *n = malloc(sizeof *n);
  *n = it;
  n->home = home((JSContextRef)c);
  JS_SetOpaque(f, n);
  JS_DefinePropertyValueStr(c, f, "length", JS_NewInt32(c, (int)length), JS_PROP_CONFIGURABLE);
  JS_DefinePropertyValueStr(c, f, "name", string_value(c, name), JS_PROP_CONFIGURABLE);
  if (constructor) JS_SetConstructorBit(c, f, true);
  return f;
}
JSValue native_function(JSContext *c, JSStringRef name, JSObjectCallAsFunctionCallback callback, JSCNative function, void *info, unsigned length) {
  JSValue prototype = JS_GetFunctionProto(c), f = native_make(c, (Native){.callback = callback, .function = function, .info = info}, prototype, name, length, false);
  JS_FreeValue(c, prototype);
  return f;
}
JSObjectRef JSObjectMakeFunctionWithCallback(JSContextRef ctx, JSStringRef name, JSObjectCallAsFunctionCallback callAsFunction) {
  if (!ctx) return NULL;
  IN(ctx);
  JSValueRef f = give(vm, native_function(c, name, callAsFunction, NULL, NULL, 0));
  vm_leave(vm);
  return (JSObjectRef)f;
}
JSObjectRef JSObjectMakeConstructor(JSContextRef ctx, JSClassRef jsClass, JSObjectCallAsConstructorCallback callAsConstructor) {
  if (!ctx) return NULL;
  IN(ctx);
  JSObjectRef objects = jsc_intrinsic_prototype(ctx, "Object");
  JSStringRef name = JSStringCreateWithUTF8CString(jsClass ? jsClass->d.className : "Object");
  // "The object's prototype is the default object prototype."
  JSValue f = native_make(c, (Native){.construct = callAsConstructor, .cls = JSClassRetain(jsClass)}, value_of(objects), name, 0, true);
  JSStringRelease(name);
  JS_DefinePropertyValueStr(c, f, "prototype", jsClass ? class_prototype(home(ctx), jsClass) : JS_DupValue(c, value_of(objects)), 0);
  JSValueRef r = give(vm, f);
  vm_leave(vm);
  return (JSObjectRef)r;
}
JSObjectRef jsc_function_make(JSContextRef ctx, JSStringRef name, unsigned length, JSCNative function, void *info, bool constructor) {
  IN(ctx);
  JSValue f = native_function(c, name, NULL, function, info, length);
  if (constructor) JS_SetConstructorBit(c, f, true);
  JSValueRef r = give(vm, f);
  vm_leave(vm);
  return (JSObjectRef)r;
}
void *jsc_function_info(JSValueRef value, JSCNative *function) {
  Native *n = JS_GetOpaque(value_of(value), native_id);
  if (n && function) *function = n->function;
  return n ? n->info : NULL;
}

// ---- Prototypes and making ----
static void put_functions(JSContext *c, JSValueConst to, JSClassRef k) {
  for (size_t i = 0; k->functions[i].name; i++) {
    JSStringRef name = JSStringCreateWithUTF8CString(k->functions[i].name);
    JSAtom atom = atom_of(c, name);
    if (k->functions[i].callAsFunction)
      JS_DefinePropertyValue(c, to, atom, native_function(c, name, k->functions[i].callAsFunction, NULL, NULL, 0), flags_of(k->functions[i].attributes));
    JS_FreeAtom(c, atom);
    JSStringRelease(name);
  }
}
// "instantiating objects with a shared, automatically generated prototype that contains the class's function objects".
JSValue class_prototype(Home *h, JSClassRef cls) {
  while (cls && cls->d.attributes & kJSClassAttributeNoAutomaticPrototype) cls = cls->d.parentClass;
  JSContext *c = h->js;
  if (!cls) return JS_GetClassProto(c, 1);  // JS_CLASS_OBJECT
  for (size_t i = 0; i < h->prototype_count; i++) if (h->prototypes[i].cls == cls) return JS_DupValue(c, h->prototypes[i].prototype);
  JSValue above = class_prototype(h, cls->d.parentClass), p = JS_NewObjectProto(c, above);
  JS_FreeValue(c, above);
  put_functions(c, p, cls);
  h->prototypes = realloc(h->prototypes, (h->prototype_count + 1) * sizeof *h->prototypes);
  h->prototypes[h->prototype_count++] = (Prototype){JSClassRetain(cls), JS_DupValue(c, p)};
  return p;
}
static JSValue object_make(JSContext *c, JSClassRef cls, void *data, Home *global) {
  Home *h = home((JSContextRef)c);
  bool callable = !global && (WANTS(cls, callAsFunction) || WANTS(cls, callAsConstructor));
  JSValue prototype = class_prototype(h, cls), v = JS_NewObjectProtoClass(c, prototype, callable ? callable_id : plain_id);
  JS_FreeValue(c, prototype);
  Object *o = malloc(sizeof *o);
  *o = (Object){JSClassRetain(cls), data, JS_UNDEFINED, global};
  JS_SetOpaque(v, o);
  if (callable && WANTS(cls, callAsConstructor)) JS_SetConstructorBit(c, v, true);
  EACH(k, cls) if (k->d.attributes & kJSClassAttributeNoAutomaticPrototype && k->functions[0].name) put_functions(c, own_properties(c, o), k);
  return v;
}
static void initialize(JSContext *c, JSClassRef k, JSObjectRef object) {  // "the least-derived class first"
  if (k->d.parentClass) initialize(c, k->d.parentClass, object);
  if (k->d.initialize) k->d.initialize((JSContextRef)c, object);
}
JSObjectRef JSObjectMake(JSContextRef ctx, JSClassRef jsClass, void *data) {
  if (!ctx) return NULL;
  IN(ctx);
  JSObjectRef o = (JSObjectRef)give(vm, jsClass ? object_make(c, jsClass, data, NULL) : JS_NewObject(c));
  if (jsClass && WANTS(jsClass, initialize)) {
    Called call = call_app(c);
    initialize(c, jsClass, o);
    call_done(call, c, NULL);
  }
  vm_leave(vm);
  return o;
}
// The engine's global object is not of a class of ours. An object of the class stands right behind it instead, where every name that the
// global object itself does not have is looked for, and hands the callbacks the global object. The private data are in the context's Home.
void global_class_install(Home *h) {
  JSContext *c = h->js;
  JSValue global = JS_GetGlobalObject(c), v = object_make(c, h->global_class, NULL, h);
  JS_SetPrototype(c, global, v);
  h->global = (JSObjectRef)ref_of(global);
  pthread_mutex_lock(&globals_lock);
  h->next_global = globals;
  globals = h;
  pthread_mutex_unlock(&globals_lock);
  WANTS(h->global_class, initialize) ? initialize(c, h->global_class, (JSObjectRef)ref_of(global)) : (void)0;
  JS_FreeValue(c, global);
  JS_FreeValue(c, v);
}
// The last callbacks: when the global object is freed, or with the group.
void global_class_end(Home *h) {
  if (!h->global) return;
  finalize(h->global_class, h->global);
  pthread_mutex_lock(&globals_lock);
  Home *newest = globals, **at = &newest;
  while (*at != h) at = &(*at)->next_global;
  *at = h->next_global;
  globals = newest;
  h->global = NULL;
  pthread_mutex_unlock(&globals_lock);
}
static void **private_of(JSObjectRef object) {
  if (!object) return NULL;
  Object *o = object_of(value_of(object));
  Home *h = o ? NULL : home_of_global(object);
  return o ? &o->private : h ? &h->global_private : NULL;
}
void *JSObjectGetPrivate(JSObjectRef object) { void **p = private_of(object); return p ? *p : NULL; }
bool JSObjectSetPrivate(JSObjectRef object, void *data) { void **p = private_of(object); if (p) *p = data; return p; }
bool JSValueIsObjectOfClass(JSContextRef ctx, JSValueRef value, JSClassRef jsClass) {
  if (value && jsClass) EACH(k, class_of(value_of(value))) if (k == jsClass) return true;
  return false;
}

// ---- Built-in kinds ----
static JSValueRef done(JSContextRef ctx, JSValue v, JSValueRef *exception) {
  VM *vm = home(ctx)->vm;
  JSValueRef r = failed(ctx, v, exception) ? NULL : give(vm, v);
  vm_leave(vm);
  return r;
}
static JSObjectRef construct(JSContextRef ctx, int which, size_t n, const JSValueRef arguments[], JSValueRef *exception) {
  if (!ctx) return NULL;
  IN(ctx);
  JSValue *args = values_of(n, arguments), v = JS_CallConstructor(c, home(ctx)->intrinsic[which], (int)n, args);
  free(args);
  return (JSObjectRef)done(ctx, v, exception);
}
JSObjectRef JSObjectMakeDate(JSContextRef ctx, size_t n, const JSValueRef arguments[], JSValueRef *exception) { return construct(ctx, DATE, n, arguments, exception); }
JSObjectRef JSObjectMakeError(JSContextRef ctx, size_t n, const JSValueRef arguments[], JSValueRef *exception) { return construct(ctx, ERROR, n, arguments, exception); }
JSObjectRef JSObjectMakeRegExp(JSContextRef ctx, size_t n, const JSValueRef arguments[], JSValueRef *exception) { return construct(ctx, REGEXP, n, arguments, exception); }
JSObjectRef JSObjectMakeArray(JSContextRef ctx, size_t n, const JSValueRef arguments[], JSValueRef *exception) {
  if (!ctx) return NULL;
  IN(ctx);
  JSValue a = JS_NewArray(c);
  for (size_t i = 0; i < n; i++) JS_DefinePropertyValueUint32(c, a, (uint32_t)i, JS_DupValue(c, value_of(arguments[i])), JS_PROP_C_W_E);
  return (JSObjectRef)done(ctx, a, exception);
}
JSObjectRef JSObjectMakeDeferredPromise(JSContextRef ctx, JSObjectRef *resolve, JSObjectRef *reject, JSValueRef *exception) {
  if (!ctx) return NULL;
  IN(ctx);
  JSValue functions[2], p = JS_NewPromiseCapability(c, functions);
  if (!JS_IsException(p)) {
    JSObjectRef *const to[] = {resolve, reject};
    for (int i = 0; i < 2; i++) { if (to[i]) *to[i] = (JSObjectRef)give(vm, functions[i]); else JS_FreeValue(c, functions[i]); }
  }
  return (JSObjectRef)done(ctx, p, exception);
}

// ---- Properties ----
JSValueRef JSObjectGetPrototype(JSContextRef ctx, JSObjectRef object) { IN(ctx); return done(ctx, JS_GetPrototype(c, value_of(object)), NULL); }
void JSObjectSetPrototype(JSContextRef ctx, JSObjectRef object, JSValueRef value) {
  IN(ctx);
  JSValue v = value_of(value);
  failed_int(ctx, JS_SetPrototype(c, value_of(object), JS_IsObject(v) ? v : JS_NULL), NULL);
  vm_leave(vm);
}
static bool property_has(JSContextRef ctx, JSObjectRef object, JSAtom name, JSValueRef *exception) {
  JSContext *c = js(ctx);
  int has = name ? JS_HasProperty(c, value_of(object), name) : -1;
  JS_FreeAtom(c, name);
  has = !failed_int(ctx, has, exception) && has;
  vm_leave(home(ctx)->vm);
  return has;
}
static JSValueRef property_get(JSContextRef ctx, JSObjectRef object, JSAtom name, JSValueRef *exception) {
  JSContext *c = js(ctx);
  JSValue v = name ? JS_GetProperty(c, value_of(object), name) : JS_EXCEPTION;
  JS_FreeAtom(c, name);
  return done(ctx, v, exception);
}
static void property_set(JSContextRef ctx, JSObjectRef object, JSAtom name, JSValueRef value, JSPropertyAttributes attributes, JSValueRef *exception) {
  JSContext *c = js(ctx);
  JSValue o = value_of(object);
  int r = -1;
  if (name) {
    bool make = false;
    // The attributes are for a property that comes to be: one that is there keeps its own. UNDOCUMENTED.
    if (attributes) { r = JS_HasProperty(c, o, name); if (r > 0) { r = JS_GetOwnProperty(c, NULL, o, name); } make = !r; }
    if (make) r = JS_DefinePropertyValue(c, o, name, JS_DupValue(c, value_of(value)), flags_of(attributes));
    else if (r >= 0 || !attributes) r = JS_SetProperty(c, o, name, JS_DupValue(c, value_of(value)));
  }
  JS_FreeAtom(c, name);
  failed_int(ctx, r, exception);
  vm_leave(home(ctx)->vm);
}
static bool property_delete(JSContextRef ctx, JSObjectRef object, JSAtom name, JSValueRef *exception) {
  JSContext *c = js(ctx);
  int r = name ? JS_DeleteProperty(c, value_of(object), name, 0) : -1;
  JS_FreeAtom(c, name);
  r = !failed_int(ctx, r, exception) && r;
  vm_leave(home(ctx)->vm);
  return r;
}
bool JSObjectHasProperty(JSContextRef ctx, JSObjectRef o, JSStringRef name) { IN(ctx); return property_has(ctx, o, atom_of(c, name), NULL); }
JSValueRef JSObjectGetProperty(JSContextRef ctx, JSObjectRef o, JSStringRef name, JSValueRef *exception) { IN(ctx); return property_get(ctx, o, atom_of(c, name), exception); }
void JSObjectSetProperty(JSContextRef ctx, JSObjectRef o, JSStringRef name, JSValueRef value, JSPropertyAttributes attributes, JSValueRef *exception) {
  IN(ctx);
  property_set(ctx, o, atom_of(c, name), value, attributes, exception);
}
bool JSObjectDeleteProperty(JSContextRef ctx, JSObjectRef o, JSStringRef name, JSValueRef *exception) { IN(ctx); return property_delete(ctx, o, atom_of(c, name), exception); }
#define KEY JS_ValueToAtom(c, value_of(key))
bool JSObjectHasPropertyForKey(JSContextRef ctx, JSObjectRef o, JSValueRef key, JSValueRef *exception) { IN(ctx); return property_has(ctx, o, KEY, exception); }
JSValueRef JSObjectGetPropertyForKey(JSContextRef ctx, JSObjectRef o, JSValueRef key, JSValueRef *exception) { IN(ctx); return property_get(ctx, o, KEY, exception); }
void JSObjectSetPropertyForKey(JSContextRef ctx, JSObjectRef o, JSValueRef key, JSValueRef value, JSPropertyAttributes attributes, JSValueRef *exception) {
  IN(ctx);
  property_set(ctx, o, KEY, value, attributes, exception);
}
bool JSObjectDeletePropertyForKey(JSContextRef ctx, JSObjectRef o, JSValueRef key, JSValueRef *exception) { IN(ctx); return property_delete(ctx, o, KEY, exception); }
JSValueRef JSObjectGetPropertyAtIndex(JSContextRef ctx, JSObjectRef o, unsigned index, JSValueRef *exception) {
  IN(ctx);
  return done(ctx, JS_GetPropertyUint32(c, value_of(o), index), exception);
}
void JSObjectSetPropertyAtIndex(JSContextRef ctx, JSObjectRef o, unsigned index, JSValueRef value, JSValueRef *exception) {
  IN(ctx);
  failed_int(ctx, JS_SetPropertyUint32(c, value_of(o), index, JS_DupValue(c, value_of(value))), exception);
  vm_leave(vm);
}
struct OpaqueJSPropertyNameArray { atomic_int refs; size_t count; JSStringRef names[]; };
// As a for-in loop has them: its own and those of the prototypes, but not one that something nearer hides.
JSPropertyNameArrayRef JSObjectCopyPropertyNames(JSContextRef ctx, JSObjectRef object) {
  if (!ctx || !object) return NULL;
  IN(ctx);
  struct OpaqueJSPropertyNameAccumulator all = {c};
  bool *enumerable = NULL;
  JSValue at = JS_DupValue(c, value_of(object));
  size_t shown = 0;
  while (JS_IsObject(at)) {
    JSPropertyEnum *own = NULL;
    uint32_t count = 0;
    if (failed_int(ctx, JS_GetOwnPropertyNames(c, &own, &count, at, JS_GPN_STRING_MASK | JS_GPN_SET_ENUM), NULL)) break;
    for (uint32_t i = 0; i < count; i++) {
      uint32_t before = all.n;
      add_name(&all, JS_DupAtom(c, own[i].atom));
      if (all.n == before) continue;
      enumerable = realloc(enumerable, all.n * sizeof *enumerable);
      shown += enumerable[before] = own[i].is_enumerable;
    }
    JS_FreePropertyEnum(c, own, count);
    JSValue up = JS_GetPrototype(c, at);
    JS_FreeValue(c, at);
    at = up;
  }
  JS_FreeValue(c, at);
  JSPropertyNameArrayRef array = malloc(sizeof *array + shown * sizeof(JSStringRef));
  atomic_init(&array->refs, 1);
  array->count = 0;
  for (uint32_t i = 0; i < all.n; i++) {
    if (enumerable[i]) {
      JSValue s = JS_AtomToString(c, all.at[i].atom);
      array->names[array->count++] = string_of(c, s);
      JS_FreeValue(c, s);
    }
    JS_FreeAtom(c, all.at[i].atom);
  }
  js_free(c, all.at);
  map_free(&all.known);
  free(enumerable);
  vm_leave(vm);
  return array;
}
JSPropertyNameArrayRef JSPropertyNameArrayRetain(JSPropertyNameArrayRef array) { if (array) atomic_fetch_add(&array->refs, 1); return array; }
void JSPropertyNameArrayRelease(JSPropertyNameArrayRef array) {
  if (!array || atomic_fetch_sub(&array->refs, 1) != 1) return;
  for (size_t i = 0; i < array->count; i++) JSStringRelease(array->names[i]);
  free(array);
}
size_t JSPropertyNameArrayGetCount(JSPropertyNameArrayRef array) { return array ? array->count : 0; }
JSStringRef JSPropertyNameArrayGetNameAtIndex(JSPropertyNameArrayRef array, size_t index) { return array && index < array->count ? array->names[index] : NULL; }

// ---- Calls ----
bool JSObjectIsFunction(JSContextRef ctx, JSObjectRef object) {
  if (!ctx || !object) return false;
  Object *o = object_of(value_of(object));
  return o ? WANTS(o->cls, callAsFunction) : JS_IsFunction(js(ctx), value_of(object));
}
bool JSObjectIsConstructor(JSContextRef ctx, JSObjectRef object) { return ctx && object && JS_IsConstructor(js(ctx), value_of(object)); }
JSValueRef JSObjectCallAsFunction(JSContextRef ctx, JSObjectRef object, JSObjectRef thisObject, size_t n, const JSValueRef arguments[], JSValueRef *exception) {
  if (!ctx || !object || !JSObjectIsFunction(ctx, object)) return NULL;
  IN(ctx);
  JSValue *args = values_of(n, arguments), this = thisObject ? JS_DupValue(c, value_of(thisObject)) : JS_GetGlobalObject(c);
  JSValue v = JS_Call(c, value_of(object), this, (int)n, args);
  JS_FreeValue(c, this);
  free(args);
  return done(ctx, v, exception);
}
JSObjectRef JSObjectCallAsConstructor(JSContextRef ctx, JSObjectRef object, size_t n, const JSValueRef arguments[], JSValueRef *exception) {
  if (!ctx || !object || !JSObjectIsConstructor(ctx, object)) return NULL;
  IN(ctx);
  JSValue *args = values_of(n, arguments), v = JS_CallConstructor(c, value_of(object), (int)n, args);
  free(args);
  return (JSObjectRef)done(ctx, v, exception);
}

// ---- Typed arrays ----
static const struct { JSTypedArrayType ours; JSTypedArrayEnum theirs; size_t size; } arrays[] = {
    {kJSTypedArrayTypeInt8Array, JS_TYPED_ARRAY_INT8, 1},         {kJSTypedArrayTypeInt16Array, JS_TYPED_ARRAY_INT16, 2},
    {kJSTypedArrayTypeInt32Array, JS_TYPED_ARRAY_INT32, 4},       {kJSTypedArrayTypeUint8Array, JS_TYPED_ARRAY_UINT8, 1},
    {kJSTypedArrayTypeUint8ClampedArray, JS_TYPED_ARRAY_UINT8C, 1}, {kJSTypedArrayTypeUint16Array, JS_TYPED_ARRAY_UINT16, 2},
    {kJSTypedArrayTypeUint32Array, JS_TYPED_ARRAY_UINT32, 4},     {kJSTypedArrayTypeFloat32Array, JS_TYPED_ARRAY_FLOAT32, 4},
    {kJSTypedArrayTypeFloat64Array, JS_TYPED_ARRAY_FLOAT64, 8},   {kJSTypedArrayTypeBigInt64Array, JS_TYPED_ARRAY_BIG_INT64, 8},
    {kJSTypedArrayTypeBigUint64Array, JS_TYPED_ARRAY_BIG_UINT64, 8}};
#define ARRAYS (sizeof arrays / sizeof *arrays)
static int array_kind(JSTypedArrayType type) { for (size_t i = 0; i < ARRAYS; i++) if (arrays[i].ours == type) return (int)i; return -1; }
// Float16Array, which the engine has and the API has no name for, and DataView are no typed array here. UNDOCUMENTED.
JSTypedArrayType JSValueGetTypedArrayType(JSContextRef ctx, JSValueRef value, JSValueRef *exception) {
  JSValue v = value_of(value);
  if (!JS_IsObject(v)) return kJSTypedArrayTypeNone;
  if (JS_IsArrayBuffer(v)) return kJSTypedArrayTypeArrayBuffer;
  int type = JS_GetTypedArrayType(v);
  for (size_t i = 0; i < ARRAYS && type >= 0; i++) if ((int)arrays[i].theirs == type) return arrays[i].ours;
  return kJSTypedArrayTypeNone;
}
static JSObjectRef array_make(JSContextRef ctx, JSTypedArrayType type, int n, JSValue *args, JSValueRef *exception) {
  JSValue v = JS_NewTypedArray(js(ctx), n, args, arrays[array_kind(type)].theirs);
  return (JSObjectRef)done(ctx, v, exception);
}
JSObjectRef JSObjectMakeTypedArray(JSContextRef ctx, JSTypedArrayType arrayType, size_t length, JSValueRef *exception) {
  if (!ctx || array_kind(arrayType) < 0) return NULL;
  IN(ctx);
  JSValue n = JS_NewInt64(c, (int64_t)length);
  return array_make(ctx, arrayType, 1, &n, exception);
}
JSObjectRef JSObjectMakeTypedArrayWithArrayBuffer(JSContextRef ctx, JSTypedArrayType arrayType, JSObjectRef buffer, JSValueRef *exception) {
  if (!ctx || array_kind(arrayType) < 0) return NULL;
  IN(ctx);
  JSValue b = value_of(buffer);
  if (!JS_IsArrayBuffer(b)) return (JSObjectRef)done(ctx, JS_ThrowTypeError(c, "not an ArrayBuffer"), exception);
  return array_make(ctx, arrayType, 1, &b, exception);
}
JSObjectRef JSObjectMakeTypedArrayWithArrayBufferAndOffset(JSContextRef ctx, JSTypedArrayType arrayType, JSObjectRef buffer, size_t byteOffset, size_t length,
                                                           JSValueRef *exception) {
  if (!ctx || array_kind(arrayType) < 0) return NULL;
  IN(ctx);
  JSValue args[3] = {value_of(buffer), JS_NewInt64(c, (int64_t)byteOffset), JS_NewInt64(c, (int64_t)length)};
  if (!JS_IsArrayBuffer(args[0])) return (JSObjectRef)done(ctx, JS_ThrowTypeError(c, "not an ArrayBuffer"), exception);
  return array_make(ctx, arrayType, 3, args, exception);
}
typedef struct { JSTypedArrayBytesDeallocator free; void *bytes, *context; } Borrowed;
static void *borrowed_change(JSRuntime *rt, void *opaque, void *bytes, size_t size) {  // only ever asked to free: the buffer cannot be resized
  Borrowed *b = opaque;
  if (!size && b) { if (b->free) b->free(b->bytes, b->context); free(b); }
  return NULL;
}
static JSValue buffer_make(JSContext *c, void *bytes, size_t n, JSTypedArrayBytesDeallocator deallocator, void *context) {
  Borrowed *b = malloc(sizeof *b);
  *b = (Borrowed){deallocator, bytes, context};
  JSValue v = JS_NewArrayBuffer(c, bytes, n, 0, borrowed_change, b, false);
  if (JS_IsException(v)) borrowed_change(NULL, b, bytes, 0);  // "it always calls the bytesDeallocator"
  return v;
}
JSObjectRef JSObjectMakeArrayBufferWithBytesNoCopy(JSContextRef ctx, void *bytes, size_t byteLength, JSTypedArrayBytesDeallocator bytesDeallocator,
                                                   void *deallocatorContext, JSValueRef *exception) {
  if (!ctx) return NULL;
  IN(ctx);
  return (JSObjectRef)done(ctx, buffer_make(c, bytes, byteLength, bytesDeallocator, deallocatorContext), exception);
}
JSObjectRef JSObjectMakeTypedArrayWithBytesNoCopy(JSContextRef ctx, JSTypedArrayType arrayType, void *bytes, size_t byteLength,
                                                  JSTypedArrayBytesDeallocator bytesDeallocator, void *deallocatorContext, JSValueRef *exception) {
  if (!ctx || array_kind(arrayType) < 0) return NULL;
  IN(ctx);
  JSValue b = buffer_make(c, bytes, byteLength, bytesDeallocator, deallocatorContext);
  if (JS_IsException(b)) return (JSObjectRef)done(ctx, b, exception);
  JSObjectRef a = array_make(ctx, arrayType, 1, &b, exception);
  vm_enter(vm);
  JS_FreeValue(c, b);
  vm_leave(vm);
  return a;
}
typedef struct { uint8_t *bytes; size_t offset, length, each; JSValue buffer; } View;
static bool view_of(JSContext *c, JSObjectRef object, View *w) {  // the caller frees w->buffer
  JSValue v = object ? value_of(object) : JS_UNDEFINED;
  *w = (View){.buffer = JS_UNDEFINED};
  if (!JS_IsObject(v) || JS_GetTypedArrayType(v) < 0) return false;
  size_t size;
  w->buffer = JS_GetTypedArrayBuffer(c, v, &w->offset, &w->length, &w->each);
  if (JS_IsException(w->buffer)) { failed((JSContextRef)c, w->buffer, NULL); w->buffer = JS_UNDEFINED; return false; }
  w->bytes = JS_GetArrayBuffer(c, &size, w->buffer);
  if (!w->bytes && JS_HasException(c)) JS_FreeValue(c, JS_GetException(c));
  return true;
}
#define VIEW(type, of, answer) \
  type JSObjectGetTypedArray##of(JSContextRef ctx, JSObjectRef object, JSValueRef *exception) { \
    if (!ctx) return 0; \
    IN(ctx); \
    View w; \
    type r = view_of(c, object, &w) ? (type)(answer) : (type)0; \
    JS_FreeValue(c, w.buffer); \
    vm_leave(vm); \
    return r; \
  }
typedef void *Bytes;
VIEW(Bytes, BytesPtr, w.bytes ? w.bytes + w.offset : NULL)
VIEW(size_t, Length, w.each ? w.length / w.each : 0)
VIEW(size_t, ByteLength, w.length)
VIEW(size_t, ByteOffset, w.offset)
JSObjectRef JSObjectGetTypedArrayBuffer(JSContextRef ctx, JSObjectRef object, JSValueRef *exception) {
  if (!ctx) return NULL;
  IN(ctx);
  View w;
  return view_of(c, object, &w) ? (JSObjectRef)done(ctx, w.buffer, exception) : (vm_leave(vm), NULL);
}
static uint8_t *buffer_bytes(JSContextRef ctx, JSObjectRef object, size_t *n) {
  *n = 0;
  if (!ctx || !object || !JS_IsArrayBuffer(value_of(object))) return NULL;
  IN(ctx);
  uint8_t *p = JS_GetArrayBuffer(c, n, value_of(object));
  if (!p && JS_HasException(c)) JS_FreeValue(c, JS_GetException(c));
  vm_leave(vm);
  return p;
}
void *JSObjectGetArrayBufferBytesPtr(JSContextRef ctx, JSObjectRef object, JSValueRef *exception) { size_t n; return buffer_bytes(ctx, object, &n); }
size_t JSObjectGetArrayBufferByteLength(JSContextRef ctx, JSObjectRef object, JSValueRef *exception) { size_t n; buffer_bytes(ctx, object, &n); return n; }

// ---- Wrappers and nodes ----
typedef struct { void *object; Home *home; JSValue node; } Wrapper;
typedef struct { JSObjectRef *slot; void *info; JSValue *holds; size_t n; } Node;
JSObjectRef jsc_wrapper_make(JSContextRef ctx, void *object, JSObjectRef prototype) {
  IN(ctx);
  JSValue v = JS_NewObjectProtoClass(c, value_of(prototype), wrapper_id);
  Wrapper *w = malloc(sizeof *w);
  *w = (Wrapper){object, home(ctx), JS_UNDEFINED};
  JS_SetOpaque(v, w);
  map_set(&vm->wrappers, (uintptr_t)w->home, (uintptr_t)object, JS_VALUE_GET_PTR(v));
  return (JSObjectRef)done(ctx, v, NULL);
}
JSObjectRef jsc_wrapper_find(JSContextRef ctx, void *object) {
  IN(ctx);
  void **there = map_find(&vm->wrappers, (uintptr_t)home(ctx), (uintptr_t)object);
  JSObjectRef o = there ? (JSObjectRef)give(vm, JS_DupValue(c, JS_MKPTR(JS_TAG_OBJECT, *there))) : NULL;
  vm_leave(vm);
  return o;
}
void jsc_wrapper_in_group(JSContextRef ctx, void *object, void (*each)(JSContextRef, JSObjectRef, void *), void *info) {
  IN(ctx);
  for (Home *h = vm->homes; h; h = h->next) {
    JSObjectRef w = h->ended ? NULL : jsc_wrapper_find((JSContextRef)h->js, object);
    if (w) each((JSContextRef)h->js, w, info);
  }
  vm_leave(vm);
}
bool jsc_wrapper_exists(JSContextRef ctx, void *object) {
  bool any = false;
  for (Home *h = home(ctx)->vm->homes; h; h = h->next) any |= !h->ended && map_find(&h->vm->wrappers, (uintptr_t)h, (uintptr_t)object);
  return any;
}
void *jsc_wrapped(JSValueRef value) {
  Wrapper *w = value ? JS_GetOpaque(value_of(value), wrapper_id) : NULL;
  return w ? w->object : NULL;
}
void jsc_wrapper_set_node(JSContextRef ctx, JSObjectRef wrapper, JSObjectRef node) {
  IN(ctx);
  Wrapper *w = JS_GetOpaque(value_of(wrapper), wrapper_id);
  JSValue old = w->node;
  w->node = JS_DupValue(c, value_of(node));
  JS_FreeValue(c, old);
  vm_leave(vm);
}
static void wrapper_end(JSRuntime *rt, JSValueConst v) {
  Wrapper *w = JS_GetOpaque(v, wrapper_id);
  if (!w) return;
  VM *vm = JS_GetRuntimeOpaque(rt);
  void **there = map_find(&vm->wrappers, (uintptr_t)w->home, (uintptr_t)w->object);
  if (there && *there == JS_VALUE_GET_PTR(v)) map_remove(&vm->wrappers, (uintptr_t)w->home, (uintptr_t)w->object);
  vm_later(vm, w->object);
  JS_FreeValueRT(rt, w->node);
  free(w);
}
static void wrapper_mark(JSRuntime *rt, JSValueConst v, JS_MarkFunc *mark) { Wrapper *w = JS_GetOpaque(v, wrapper_id); if (w) JS_MarkValue(rt, w->node, mark); }
JSObjectRef jsc_node_make(JSContextRef ctx, JSObjectRef *slot, void *info) {
  IN(ctx);
  JSValue v = JS_NewObjectProtoClass(c, JS_NULL, node_id);
  Node *n = calloc(1, sizeof *n);
  n->slot = slot;
  n->info = info;
  JS_SetOpaque(v, n);
  return *slot = (JSObjectRef)done(ctx, v, NULL);
}
void jsc_node_add(JSContextRef ctx, JSObjectRef node, JSValueRef value) {
  IN(ctx);
  Node *n = JS_GetOpaque(value_of(node), node_id);
  n->holds = realloc(n->holds, (n->n + 1) * sizeof *n->holds);
  n->holds[n->n++] = JS_DupValue(c, value_of(value));
  vm_leave(vm);
}
void jsc_node_remove(JSContextRef ctx, JSObjectRef node, JSValueRef value) {
  IN(ctx);
  Node *n = JS_GetOpaque(value_of(node), node_id);
  for (size_t i = 0; i < n->n; i++) {
    if (ref_of(n->holds[i]) != value) continue;
    JSValue v = n->holds[i];
    n->holds[i] = n->holds[--n->n];
    JS_FreeValue(c, v);
    break;
  }
  vm_leave(vm);
}
static void node_end(JSRuntime *rt, JSValueConst v) {
  Node *n = JS_GetOpaque(v, node_id);
  if (!n) return;
  *n->slot = NULL;
  vm_later(JS_GetRuntimeOpaque(rt), n->info);
  for (size_t i = 0; i < n->n; i++) JS_FreeValueRT(rt, n->holds[i]);
  free(n->holds);
  free(n);
}
static void node_mark(JSRuntime *rt, JSValueConst v, JS_MarkFunc *mark) {
  Node *n = JS_GetOpaque(v, node_id);
  for (size_t i = 0; n && i < n->n; i++) JS_MarkValue(rt, n->holds[i], mark);
}

void classes_register(JSRuntime *rt) {
  static JSClassExoticMethods asks = {.get_own_property = get_own, .get_own_property_names = own_names, .delete_property = delete_own,
                                      .define_own_property = define_own, .set_property = set_any};
  static const struct { JSClassID *id; JSClassDef d; } all[] = {
      {&plain_id, {"Object", object_end, object_mark, NULL, &asks}},     {&callable_id, {"Object", object_end, object_mark, call_object, &asks}},
      {&native_id, {"Function", native_end, NULL, call_native, NULL}},   {&wrapper_id, {"Object", wrapper_end, wrapper_mark, NULL, NULL}},
      {&node_id, {"Object", node_end, node_mark, NULL, NULL}}};
  static pthread_mutex_t once = PTHREAD_MUTEX_INITIALIZER;
  pthread_mutex_lock(&once);
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
    JSClassID id = 0;
    JS_NewClassID(rt, &id);
    *all[i].id = id;
    JS_NewClass(rt, id, &all[i].d);
  }
  pthread_mutex_unlock(&once);
}
