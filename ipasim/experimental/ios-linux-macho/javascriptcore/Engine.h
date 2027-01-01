// What the Objective-C half of JavaScriptCore needs of the engine beyond the public C API. In terms of that API alone, as the engine has types
// called JSContext and JSValue as well: only Engine.c, Objects.c and Console.c see quickjs.h.
#ifndef APX_JSC_ENGINE_H
#define APX_JSC_ENGINE_H
#include <JavaScriptCore/JavaScript.h>
#include <JavaScriptCore/JSStringRefCF.h>

// Every use of a virtual machine (a context group) is inside a begin and an end, which nest: the lock is held, and what the C API gives out in
// between is let go of at the end, instead of when a search of the stack no longer finds it. What is kept needs JSValueProtect.
typedef struct JSCScope { JSContextRef ctx; void *vm; size_t mark; bool ours; struct JSCScope *up; } JSCScope;
void jsc_begin(JSContextRef ctx, JSCScope *scope);
void jsc_end(JSCScope *scope);
// The same lock without a context.
void jsc_lock(JSContextGroupRef group);
void jsc_unlock(JSContextGroupRef group);
JSContextRef jsc_any_context(JSContextGroupRef group);  // under it; NULL if there is none
// Around calls of the app's code inside a scope: what it asks the C API for is its own.
bool jsc_app_begin(JSContextRef ctx);
void jsc_app_end(JSContextRef ctx, bool before);

// Gives up one protection, now or, while another thread uses the virtual machine, when that is done: for -dealloc.
void jsc_unprotect_soon(JSContextGroupRef group, JSValueRef value);
// Keeps a value until the next collection, as a garbage collector would do anyway.
void jsc_keep_for_now(JSContextRef ctx, JSValueRef value);
bool jsc_is_heap(JSValueRef value);
bool jsc_same_group(JSContextRef a, JSContextRef b);

// A slot of a context and one of its group for the Objective-C half. `state` is released with the context, the others are weak.
typedef struct { void *context, *state; } JSCContextData;
JSCContextData *jsc_context_data(JSContextRef ctx);
void **jsc_group_data(JSContextGroupRef group);
// Weak references in such slots: nothing, or something else by now, stays as it is when `object` gives its place up.
void jsc_slot_set(void **slot, void *object);
void *jsc_slot_get(void **slot);  // retained
void jsc_slot_leave(void **slot, void *object);
extern void (*jsc_release)(void *object);  // of what objects of the engine hold; never under the lock
extern void (*jsc_state_release)(void *state);  // under the lock, before the context goes
extern void (*jsc_created)(JSContextRef ctx);

// The object of JavaScript that stands for an object of the app, one for each in a context. It owns a reference of the caller's.
JSObjectRef jsc_wrapper_make(JSContextRef ctx, void *object, JSObjectRef prototype);
JSObjectRef jsc_wrapper_find(JSContextRef ctx, void *object);
bool jsc_wrapper_exists(JSContextRef ctx, void *object);  // in any context of the group
void *jsc_wrapped(JSValueRef value);
// A function in C. `info` is owned as above.
typedef JSValueRef (*JSCNative)(JSContextRef ctx, JSObjectRef callee, JSValueRef thisValue, size_t argc, const JSValueRef argv[], bool constructing,
                                  void *info, JSValueRef *exception);
JSObjectRef jsc_function_make(JSContextRef ctx, JSStringRef name, unsigned length, JSCNative function, void *info, bool constructor);
void *jsc_function_info(JSValueRef value, JSCNative *function);

// Edges for the garbage collector. A node holds values and other nodes, and lives as long as wrappers and nodes hold it: then `*slot`, which
// is in `info`, is cleared and that released.
JSObjectRef jsc_node_make(JSContextRef ctx, JSObjectRef *slot, void *info);
void jsc_node_add(JSContextRef ctx, JSObjectRef node, JSValueRef value);
void jsc_node_remove(JSContextRef ctx, JSObjectRef node, JSValueRef value);
void jsc_wrapper_set_node(JSContextRef ctx, JSObjectRef wrapper, JSObjectRef node);
void jsc_wrapper_in_group(JSContextRef ctx, void *object, void (*each)(JSContextRef ctx, JSObjectRef wrapper, void *info), void *info);

// WeakRef, whatever a script made of the global of that name.
JSObjectRef jsc_weak_make(JSContextRef ctx, JSValueRef object);
JSValueRef jsc_weak_get(JSContextRef ctx, JSValueRef weak);  // NULL when it is gone

void jsc_define(JSContextRef ctx, JSObjectRef object, JSValueRef key, JSValueRef value, JSObjectRef getter, JSObjectRef setter, JSPropertyAttributes attributes);
void jsc_define_descriptor(JSContextRef ctx, JSValueRef object, JSValueRef key, JSValueRef descriptor, JSValueRef *exception);
JSObjectRef jsc_intrinsic_prototype(JSContextRef ctx, const char *constructor);
JSValueRef jsc_error(JSContextRef ctx, const char *constructor, const char *message);
extern void (*jsc_print)(const char *line);
void jsc_console(JSContextRef ctx);
#endif
