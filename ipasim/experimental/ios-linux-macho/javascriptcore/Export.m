// Objects of the app in scripts: JSExport, blocks as functions, wrappers, and what scripts show of the user's language.
#import "Private.h"
#include <ctype.h>
#include <pthread.h>
#include <stdatomic.h>

// ---- What a class exports ----
typedef NS_ENUM(char, Kind) { METHOD, GETTER, SETTER, CONSTRUCTOR, BLOCK };
@interface APXExport : NSObject {
  @public
  Kind kind;
  Class class;  // NULL for a block
  BOOL static_;
  SEL selector;
  NSMethodSignature *signature;
  const char *types;
  id block;
  NSString *name;
}
@end
@implementation APXExport
@end
@interface APXExportedProperty : NSObject {
  @public
  NSString *name;
  BOOL static_;
  APXExport *getter, *setter;
}
@end
@implementation APXExportedProperty
@end
@interface APXExports : NSObject {
  @public
  NSMutableDictionary<NSString *, APXExport *> *methods, *statics;
  NSMutableArray<APXExportedProperty *> *properties;
  APXExport *init;
}
@end
@implementation APXExports
@end

static const char *unqualified(const char *t) { while (*t && strchr("rnNoORVA", *t)) t++; return t; }
static BOOL is_struct(const char *t, const char *name) { size_t n = strlen(name); return *t == '{' && !strncmp(t + 1, name, n) && t[n + 1] == '='; }
static BOOL can_convert(const char *t, BOOL result) {
  t = unqualified(t);
  return (*t && strchr("Bcsilq" "CSILQfd@#", *t)) || (result && *t == 'v') || is_struct(t, "CGPoint") || is_struct(t, "CGSize") || is_struct(t, "CGRect") ||
         is_struct(t, "_NSRange");
}
// "All colons are removed from the selector; any lowercase letter that had followed a colon is capitalized."
static NSString *name_of(SEL selector) {
  char name[512];
  size_t n = 0;
  BOOL up = NO;
  for (const char *p = sel_getName(selector); *p && n < sizeof name - 1; p++) {
    if (*p == ':') up = YES;
    else { name[n++] = up ? (char)toupper(*p) : *p; up = NO; }
  }
  name[n] = 0;
  return @(name);
}
static APXExport *export_of(Class class, BOOL is_static, SEL selector, Kind kind, const char *types) {
  Method m = is_static ? class_getClassMethod(class, selector) : class_getInstanceMethod(class, selector);
  if (!m) return nil;
  APXExport *e = [[APXExport alloc] init];
  e->kind = kind;
  e->class = class;
  e->static_ = is_static;
  e->selector = selector;
  e->types = types ?: method_getTypeEncoding(m);
  e->signature = [NSMethodSignature signatureWithObjCTypes:e->types];
  BOOL good = can_convert(e->signature.methodReturnType, YES);
  for (NSUInteger i = 2; i < e->signature.numberOfArguments; i++) good &= can_convert([e->signature getArgumentTypeAtIndex:i], NO);
  if (good) return e;
  // UNDOCUMENTED what a device does with such a method.
  apx_gap([NSString stringWithFormat:@"JSExport: %c[%s %s] (a type that scripts have no value for)", is_static ? '+' : '-', class_getName(class), sel_getName(selector)].UTF8String);
  return nil;
}
static BOOL is_init(SEL s) { const char *n = sel_getName(s); return !strncmp(n, "init", 4) && !islower(n[4]); }
static char *attribute(objc_property_t p, const char *which) { return property_copyAttributeValue(p, which); }
static void add_protocol(APXExports *x, Class class, Protocol *p, NSMutableSet *seen) {
  NSString *key = @(protocol_getName(p));
  if (protocol_isEqual(p, @protocol(JSExport)) || !protocol_conformsToProtocol(p, @protocol(JSExport)) || [seen containsObject:key]) return;
  [seen addObject:key];
  unsigned n;
  Protocol *__unsafe_unretained *up = protocol_copyProtocolList(p, &n);
  for (unsigned i = 0; i < n; i++) add_protocol(x, class, up[i], seen);
  free(up);

  NSMutableSet *accessors = [NSMutableSet set];
  for (int is_static = 0; is_static < 2; is_static++) {
    objc_property_t *properties = protocol_copyPropertyList2(p, &n, YES, !is_static);
    for (unsigned i = 0; i < n; i++) {
      const char *name = property_getName(properties[i]);
      char *get = attribute(properties[i], "G"), *set = attribute(properties[i], "S"), *readonly = attribute(properties[i], "R");
      char setter[strlen(name) + 5];
      snprintf(setter, sizeof setter, "set%c%s:", toupper(name[0]), name + 1);
      SEL g = sel_registerName(get ?: name), s = sel_registerName(set ?: setter);
      APXExportedProperty *e = [[APXExportedProperty alloc] init];
      e->name = @(name);
      e->static_ = is_static;
      e->getter = export_of(class, is_static, g, GETTER, _protocol_getMethodTypeEncoding(p, g, YES, !is_static));
      if (!readonly) e->setter = export_of(class, is_static, s, SETTER, _protocol_getMethodTypeEncoding(p, s, YES, !is_static));
      if (e->getter) [x->properties addObject:e];
      [accessors addObject:[NSString stringWithFormat:@"%d%s", is_static, sel_getName(g)]];
      [accessors addObject:[NSString stringWithFormat:@"%d%s", is_static, sel_getName(s)]];
      free(get);
      free(set);
      free(readonly);
    }
    free(properties);
    // The names that JSExportAs gives are in optional methods beside them.
    NSMutableDictionary *renamed = [NSMutableDictionary dictionary];
    NSMutableArray *others = [NSMutableArray array];
    struct objc_method_description *methods = protocol_copyMethodDescriptionList(p, NO, !is_static, &n);
    for (unsigned i = 0; i < n; i++) {
      NSString *s = @(sel_getName(methods[i].name));
      NSRange mark = [s rangeOfString:@"_apxExportedAs_"];
      if (mark.length) renamed[[s substringToIndex:mark.location]] = [s substringWithRange:NSMakeRange(NSMaxRange(mark), s.length - NSMaxRange(mark) - 1)];
      else [others addObject:s];
    }
    for (int required = 1; required >= 0; required--) {
      if (required) { free(methods); methods = protocol_copyMethodDescriptionList(p, YES, !is_static, &n); }
      else { free(methods); methods = protocol_copyMethodDescriptionList(p, NO, !is_static, &n); }
      for (unsigned i = 0; i < n; i++) {
        SEL s = methods[i].name;
        NSString *selector = @(sel_getName(s));
        if ([accessors containsObject:[NSString stringWithFormat:@"%d%@", is_static, selector]] || [selector containsString:@"_apxExportedAs_"]) continue;
        BOOL init = !is_static && is_init(s);
        APXExport *e = export_of(class, is_static, s, init ? CONSTRUCTOR : METHOD, _protocol_getMethodTypeEncoding(p, s, required, !is_static));
        if (!e) continue;
        if (init) {
          if (x->init) apx_gap([NSString stringWithFormat:@"JSExport: %s exports several initializers (the first is used)", class_getName(class)].UTF8String);
          else x->init = e;
          continue;
        }
        for (NSString *o in others)
          if (required && [selector hasSuffix:@":"] && [o hasPrefix:selector] && ![class instancesRespondToSelector:NSSelectorFromString(o)])
            apx_gap([NSString stringWithFormat:@"JSExportAs of an app that was built with Apple's SDK: %@ has the name %@ here", selector, name_of(s)].UTF8String);
        e->name = renamed[selector] ?: name_of(s);
        (is_static ? x->statics : x->methods)[e->name] = e;
      }
    }
    free(methods);
  }
}
static APXExports *exports_of(Class class) {
  static NSMapTable *known;
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
  pthread_mutex_lock(&lock);
  if (!known) known = [NSMapTable strongToStrongObjectsMapTable];
  APXExports *x = [known objectForKey:class];
  if (!x) {
    x = [[APXExports alloc] init];
    x->methods = [NSMutableDictionary dictionary];
    x->statics = [NSMutableDictionary dictionary];
    x->properties = [NSMutableArray array];
    unsigned n;
    Protocol *__unsafe_unretained *protocols = class_copyProtocolList(class, &n);
    NSMutableSet *seen = [NSMutableSet set];
    for (unsigned i = 0; i < n; i++) add_protocol(x, class, protocols[i], seen);
    free(protocols);
    if (!x->init && class_getSuperclass(class)) {
      pthread_mutex_unlock(&lock);
      APXExport *above = exports_of(class_getSuperclass(class))->init;
      pthread_mutex_lock(&lock);
      if (above) x->init = export_of(class, NO, above->selector, CONSTRUCTOR, above->types);
    }
    [known setObject:x forKey:(id)class];
  }
  pthread_mutex_unlock(&lock);
  return x;
}
// Asked for every object that is converted.
BOOL APXIsExported(Class class) {
  static _Atomic(uintptr_t) known[256];
  uintptr_t c = (uintptr_t)(__bridge void *)class;
  _Atomic(uintptr_t) *slot = &known[(c >> 4 ^ c >> 12) & 255];
  uintptr_t is = atomic_load(slot);
  if ((is & ~1ul) == c) return is & 1;
  BOOL yes = NO;
  for (Class k = class; k && !yes; k = class_getSuperclass(k)) yes = class_conformsToProtocol(k, @protocol(JSExport));
  atomic_store(slot, c | yes);
  return yes;
}

// ---- Arguments and results ----
typedef union { BOOL b; char c; short s; int i; long long q; float f; double d; CGPoint p; CGSize z; CGRect r; NSRange n; void *o; } Any;
static JSValueRef refuse(JSContextRef ctx, NSString *text) { return jsc_error(ctx, "TypeError", text.UTF8String); }
// What an object is converted to follows from the class that the protocol or the block names.
static id object_argument(JSContext *context, JSValueRef v, const char *type, JSValueRef *e) {
  JSContextRef ctx = context.JSGlobalContextRef;
  BOOL none = JSValueIsNull(ctx, v) || JSValueIsUndefined(ctx, v);
  if (type[1] == '?') {
    id block = none ? nil : APXNativeOf(v);
    if (block && [block isKindOfClass:NSClassFromString(@"NSBlock")]) return block;
    if (!none) *e = refuse(ctx, @"a function of JavaScript cannot be passed as a block");  // UNDOCUMENTED
    return nil;
  }
  char name[256];
  const char *end = type[1] == '"' ? type + 2 + strcspn(type + 2, "\"<") : type;
  if (end <= type + 2 || end - type > 250) return APXToObject(context, v, e);
  snprintf(name, sizeof name, "%.*s", (int)(end - type - 2), type + 2);
  Class class = objc_getClass(name);
  if (class == [JSValue class]) return APXValue(context, v);
  if (class == [NSString class]) return APXToString(ctx, v, e);
  if (class == [NSNumber class]) return APXToNumber(ctx, v, e);
  if (class == [NSDate class]) return APXToDate(ctx, v, e);
  if (class == [NSArray class]) return APXToArray(context, v, e);
  if (class == [NSDictionary class]) return APXToDictionary(context, v, e);
  if (none) return nil;
  id object = class == [NSObject class] ? APXToObject(context, v, e) : APXNativeOf(v);
  if (class && ![object isKindOfClass:class] && !*e) *e = refuse(ctx, [NSString stringWithFormat:@"the argument is no %s", name]);
  return *e ? nil : object;
}
static BOOL convert_argument(JSContext *context, JSValueRef v, const char *type, Any *a, JSValueRef *e, NSMutableArray *hold) {
  JSContextRef ctx = context.JSGlobalContextRef;
  type = unqualified(type);
  switch (*type) {
    case 'B': a->b = JSValueToBoolean(ctx, v); break;
    case 'c': case 'C': a->c = (char)JSValueToInt32(ctx, v, e); break;
    case 's': case 'S': a->s = (short)JSValueToInt32(ctx, v, e); break;
    case 'i': case 'I': case 'l': case 'L': a->i = JSValueToInt32(ctx, v, e); break;
    case 'q': a->q = JSValueToInt64(ctx, v, e); break;
    case 'Q': a->q = (long long)JSValueToUInt64(ctx, v, e); break;
    case 'f': a->f = (float)JSValueToNumber(ctx, v, e); break;
    case 'd': a->d = JSValueToNumber(ctx, v, e); break;
    case '@': case '#': {
      id o = *type == '@' ? object_argument(context, v, type, e) : APXNativeOf(v);
      if (*type == '#' && !object_isClass(o)) o = nil;
      if (o) [hold addObject:o];
      a->o = (__bridge void *)o;
      break;
    }
    default: {
      JSValue *value = APXValue(context, v);
      if (is_struct(type, "CGPoint")) a->p = [value toPoint];
      else if (is_struct(type, "CGSize")) a->z = [value toSize];
      else if (is_struct(type, "CGRect")) a->r = [value toRect];
      else a->n = [value toRange];
    }
  }
  return !*e;
}
static JSValueRef convert_result(JSContext *context, const char *type, Any *a) {
  JSContextRef ctx = context.JSGlobalContextRef;
  type = unqualified(type);
  switch (*type) {
    case 'v': return JSValueMakeUndefined(ctx);
    case 'B': return JSValueMakeBoolean(ctx, a->b);
    case 'c': return JSValueMakeNumber(ctx, (signed char)a->c);
    case 'C': return JSValueMakeNumber(ctx, (unsigned char)a->c);
    case 's': return JSValueMakeNumber(ctx, a->s);
    case 'S': return JSValueMakeNumber(ctx, (unsigned short)a->s);
    case 'i': case 'l': return JSValueMakeNumber(ctx, a->i);
    case 'I': case 'L': return JSValueMakeNumber(ctx, (unsigned)a->i);
    case 'q': return JSValueMakeNumber(ctx, (double)a->q);
    case 'Q': return JSValueMakeNumber(ctx, (double)(unsigned long long)a->q);
    case 'f': return JSValueMakeNumber(ctx, a->f);
    case 'd': return JSValueMakeNumber(ctx, a->d);
    case '@': case '#': return APXToJS(context, (__bridge id)a->o);
    default: break;
  }
  static const char *const names[] = {"x", "y", "width", "height"}, *const range[] = {"location", "length"};
  if (is_struct(type, "CGPoint")) return APXStruct(ctx, 2, names, (double[]){a->p.x, a->p.y});
  if (is_struct(type, "CGSize")) return APXStruct(ctx, 2, names + 2, (double[]){a->z.width, a->z.height});
  if (is_struct(type, "CGRect")) return APXStruct(ctx, 4, names, (double[]){a->r.origin.x, a->r.origin.y, a->r.size.width, a->r.size.height});
  return APXStruct(ctx, 2, range, (double[]){a->n.location, a->n.length});
}
static BOOL gives_ownership(SEL s) {  // by the name, as the compiler has it
  const char *n = sel_getName(s);
  while (*n == '_') n++;
  static const char *const families[] = {"alloc", "new", "copy", "mutableCopy"};
  for (int i = 0; i < 4; i++) { size_t k = strlen(families[i]); if (!strncmp(n, families[i], k) && !islower(n[k])) return YES; }
  return NO;
}
static JSValueRef call(JSContextRef ctx, JSObjectRef callee, JSValueRef this, size_t argc, const JSValueRef argv[], bool constructing, void *info, JSValueRef *exception) {
  @autoreleasepool {
    APXExport *x = (__bridge APXExport *)info;
    JSContext *context = APXContextFor(ctx);
    if (x->kind == CONSTRUCTOR && !x->selector) {
      *exception = refuse(ctx, [NSString stringWithFormat:@"%@ exports no initializer", x->name]);
      return NULL;
    }
    if (constructing && x->kind != CONSTRUCTOR) { *exception = refuse(ctx, [NSString stringWithFormat:@"%@ is not a constructor", x->name]); return NULL; }
    void *target = NULL;
    if (x->kind == BLOCK) {
      target = (__bridge void *)x->block;
      if (!x->signature) {
        apx_gap("JavaScriptCore: a block without a signature as a function");
        *exception = refuse(ctx, @"the block has no signature");
        return NULL;
      }
    } else if (x->static_) {
      target = (__bridge void *)x->class;
    } else if (x->kind != CONSTRUCTOR) {
      target = jsc_wrapped(this);
      if (!target || ![(__bridge id)target isKindOfClass:x->class]) {
        *exception = refuse(ctx, [NSString stringWithFormat:@"%s was called for something that is no %s", sel_getName(x->selector), class_getName(x->class)]);
        return NULL;
      }
    }
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:x->signature];
    NSMutableArray *hold = [NSMutableArray array];
    NSUInteger first = x->kind == BLOCK ? 1 : 2, n = x->signature.numberOfArguments;
    for (NSUInteger i = first; i < n; i++) {
      Any a = {.r = CGRectZero};
      JSValueRef v = i - first < argc ? argv[i - first] : JSValueMakeUndefined(ctx);
      if (!convert_argument(context, v, [x->signature getArgumentTypeAtIndex:i], &a, exception, hold)) return NULL;
      [invocation setArgument:&a atIndex:(NSInteger)i];
    }
    if (x->kind == CONSTRUCTOR) target = (void *)CFBridgingRetain([x->class alloc]);  // which the initializer takes over
    if (first == 2) [invocation setArgument:&x->selector atIndex:1];
    [invocation setArgument:&target atIndex:0];
    // "in sloppy mode" a function without `this` has the global object for it.
    if (JSValueIsUndefined(ctx, this) || JSValueIsNull(ctx, this)) this = JSContextGetGlobalObject(ctx);
    __block Any result = {.r = CGRectZero};
    const char *returns = x->signature.methodReturnType;
    JSValueRef thrown = APXCallback(context, callee, this, argc, argv, ^{
      [invocation invoke];
      if (*unqualified(returns) != 'v') [invocation getReturnValue:&result];
    });
    id owned = x->kind == CONSTRUCTOR || (first == 2 && *unqualified(returns) == '@' && gives_ownership(x->selector)) ? CFBridgingRelease(result.o) : nil;
    if (thrown) { *exception = thrown; return NULL; }
    JSValueRef value = convert_result(context, returns, &result);
    (void)owned;
    if (x->kind == CONSTRUCTOR && !JSValueIsObject(ctx, value)) { *exception = refuse(ctx, @"the initializer gave no object"); return NULL; }
    return value;
  }
}

// ---- Classes in a context ----
@interface APXClassInContext : NSObject {
  @public
  JSObjectRef prototype, constructor;  // protected
}
@end
@implementation APXClassInContext
@end
@interface APXClasses : NSObject {
  @public
  JSContextRef ctx;
  NSMapTable<Class, APXClassInContext *> *classes;
}
@end
@implementation APXClasses
- (void)dealloc {
  for (Class c in classes) {
    APXClassInContext *k = [classes objectForKey:c];
    JSValueUnprotect(ctx, k->prototype);
    JSValueUnprotect(ctx, k->constructor);
  }
}
@end
static JSObjectRef function_for(JSContextRef ctx, APXExport *x, NSString *name, BOOL constructor) {
  JSStringRef s = JSStringCreateWithCFString((__bridge CFStringRef)name);
  NSUInteger n = x->signature.numberOfArguments, first = x->kind == BLOCK ? 1 : 2;
  JSObjectRef f = jsc_function_make(ctx, s, n > first ? (unsigned)(n - first) : 0, call, (void *)CFBridgingRetain(x), constructor);
  JSStringRelease(s);
  return f;
}
static APXClassInContext *class_in(JSContext *context, Class class) {
  JSContextRef ctx = context.JSGlobalContextRef;
  JSCContextData *data = jsc_context_data(ctx);
  if (!data->state) {
    APXClasses *all = [[APXClasses alloc] init];
    all->ctx = ctx;
    all->classes = [NSMapTable strongToStrongObjectsMapTable];
    data->state = (void *)CFBridgingRetain(all);
  }
  APXClasses *all = (__bridge APXClasses *)data->state;
  APXClassInContext *k = [all->classes objectForKey:class];
  if (k) return k;
  Class up = class_getSuperclass(class);
  APXClassInContext *above = up ? class_in(context, up) : nil;
  APXExports *x = exports_of(class);
  k = [[APXClassInContext alloc] init];
  // "the prototype of NSObject is the object prototype of the context"
  k->prototype = up ? JSObjectMake(ctx, NULL, NULL) : jsc_intrinsic_prototype(ctx, "Object");
  if (above) JSObjectSetPrototype(ctx, k->prototype, above->prototype);
  APXExport *init = x->init;
  NSString *name = @(class_getName(class));
  if (!init) {
    init = [[APXExport alloc] init];
    init->kind = CONSTRUCTOR;
    init->class = class;
  }
  init->name = name;
  k->constructor = function_for(ctx, init, name, YES);
  if (above) JSObjectSetPrototype(ctx, k->constructor, above->constructor);
  JSValueProtect(ctx, k->prototype);
  JSValueProtect(ctx, k->constructor);
  [all->classes setObject:k forKey:class];
  jsc_define(ctx, k->constructor, APXString(ctx, @"prototype"), k->prototype, NULL, NULL,
             kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum | kJSPropertyAttributeDontDelete);
  if (up) jsc_define(ctx, k->prototype, APXString(ctx, @"constructor"), k->constructor, NULL, NULL, kJSPropertyAttributeDontEnum);
  for (int s = 0; s < 2; s++)
    for (NSString *m in s ? x->statics : x->methods)
      jsc_define(ctx, s ? k->constructor : k->prototype, APXString(ctx, m), function_for(ctx, (s ? x->statics : x->methods)[m], m, NO), NULL, NULL, kJSPropertyAttributeDontEnum);
  for (APXExportedProperty *p in x->properties)  // "enumerable: false" for one that is only read, "true" for the others
    jsc_define(ctx, p->static_ ? k->constructor : k->prototype, APXString(ctx, p->name), NULL, function_for(ctx, p->getter, p->name, NO),
               p->setter ? function_for(ctx, p->setter, p->name, NO) : NULL, p->setter ? 0 : kJSPropertyAttributeDontEnum);
  return k;
}
JSObjectRef APXConstructorFor(JSContext *context, Class class) { return class_in(context, class)->constructor; }
JSObjectRef APXWrapperFor(JSContext *context, id object) {
  JSContextRef ctx = context.JSGlobalContextRef;
  JSObjectRef w = jsc_wrapper_find(ctx, (__bridge void *)object);
  if (w) return w;
  w = jsc_wrapper_make(ctx, (void *)CFBridgingRetain(object), class_in(context, [object class])->prototype);
  APXAttachManaged(context, object, w);
  return w;
}
JSObjectRef APXFunctionForBlock(JSContext *context, id block) {
  APXExport *x = [[APXExport alloc] init];
  x->kind = BLOCK;
  x->block = [block copy];
  x->name = @"";
  const char *types = _Block_signature((__bridge void *)block);
  if (types) {
    x->signature = [NSMethodSignature signatureWithObjCTypes:types];
    BOOL good = can_convert(x->signature.methodReturnType, YES);
    for (NSUInteger i = 1; i < x->signature.numberOfArguments; i++) good &= can_convert([x->signature getArgumentTypeAtIndex:i], NO);
    if (!good) { apx_gap("JavaScriptCore: a block with a type that scripts have no value for"); x->signature = nil; }
  }
  return function_for(context.JSGlobalContextRef, x, x->name, NO);
}
id APXNativeOf(JSValueRef value) {
  void *object = jsc_wrapped(value);
  if (object) return (__bridge id)object;
  JSCNative function = NULL;
  void *info = jsc_function_info(value, &function);
  if (!info || function != call) return nil;
  APXExport *x = (__bridge APXExport *)info;
  // A function for a method converts to a block on a device. UNDOCUMENTED which arguments that has: none here.
  return x->kind == BLOCK ? x->block : x->kind == CONSTRUCTOR ? (id)x->class : nil;
}

// ---- The user's language ----
// QuickJS has no ECMA-402: these functions would answer in English, or as toString does.
static NSLocale *locale_of(JSContextRef ctx, size_t argc, const JSValueRef argv[], JSValueRef *e) {
  if (!argc || JSValueIsUndefined(ctx, argv[0])) return [NSLocale currentLocale];
  JSValueRef v = argv[0];
  if (!JSValueIsString(ctx, v)) {  // a list, or something that is taken for an empty one
    JSObjectRef list = JSValueToObject(ctx, v, e);
    v = list ? JSObjectGetPropertyAtIndex(ctx, list, 0, e) : NULL;
  }
  NSString *name = v && !JSValueIsUndefined(ctx, v) ? APXToString(ctx, v, e) : nil;
  return name ? [NSLocale localeWithLocaleIdentifier:name] : [NSLocale currentLocale];
}
// What a script gives as options can be anything. As ECMA-402 has it, each is converted to the kind that it should be, which can throw, and what
// is then not in the range or in the list is a RangeError. After one exception all others are as if they were not there.
typedef struct { JSContextRef ctx; JSObjectRef object; JSValueRef *e; } Options;
static Options options_of(JSContextRef ctx, size_t argc, const JSValueRef argv[], JSValueRef *e, NSArray *known, const char *of) {
  Options o = {ctx, argc > 1 && !*e && !JSValueIsUndefined(ctx, argv[1]) ? JSValueToObject(ctx, argv[1], e) : NULL, e};
  JSPropertyNameArrayRef names = o.object ? JSObjectCopyPropertyNames(ctx, o.object) : NULL;
  for (size_t i = 0; i < JSPropertyNameArrayGetCount(names); i++) {
    NSString *key = CFBridgingRelease(JSStringCopyCFString(NULL, JSPropertyNameArrayGetNameAtIndex(names, i)));
    if (![known containsObject:key]) apx_gap([NSString stringWithFormat:@"JavaScriptCore: %s with the option %@", of, key].UTF8String);
  }
  JSPropertyNameArrayRelease(names);
  return o;
}
static void wrong(Options o, const char *kind, NSString *name) {
  if (!*o.e) *o.e = jsc_error(o.ctx, kind, [NSString stringWithFormat:@"the option %@ has a value that is not possible", name].UTF8String);
}
static JSValueRef option(Options o, NSString *name) {  // NULL if there is none
  JSValueRef v = o.object && !*o.e ? JSObjectGetPropertyForKey(o.ctx, o.object, APXString(o.ctx, name), o.e) : NULL;
  return v && !JSValueIsUndefined(o.ctx, v) ? v : NULL;
}
static NSString *word(Options o, NSString *name, NSArray *possible) {
  JSValueRef v = option(o, name);
  NSString *s = v ? APXToString(o.ctx, v, o.e) : nil;
  if (s && possible && ![possible containsObject:s]) { wrong(o, "RangeError", name); return nil; }
  return s;
}
static int digits(Options o, NSString *name) {  // -1 if there is none
  JSValueRef v = option(o, name);
  double n = v ? JSValueToNumber(o.ctx, v, o.e) : -1;
  if (!v || *o.e) return -1;
  if (n >= 0 && n <= 100) return (int)n;
  wrong(o, "RangeError", name);
  return -1;
}
static BOOL yes(Options o, NSString *name, BOOL otherwise) { JSValueRef v = option(o, name); return v ? JSValueToBoolean(o.ctx, v) : otherwise; }
static JSValueRef number_text(JSContextRef ctx, JSObjectRef f, JSValueRef this, size_t argc, const JSValueRef argv[], bool construct, void *info, JSValueRef *e) {
  @autoreleasepool {
    double n = JSValueToNumber(ctx, this, e);
    NSLocale *locale = locale_of(ctx, argc, argv, e);
    Options o = options_of(ctx, argc, argv, e, @[@"style", @"currency", @"minimumFractionDigits", @"maximumFractionDigits", @"useGrouping"], "Number.toLocaleString");
    NSString *style = word(o, @"style", @[@"decimal", @"percent", @"currency", @"unit"]), *currency = word(o, @"currency", nil).uppercaseString;
    BOOL money = [style isEqual:@"currency"], percent = [style isEqual:@"percent"];
    if (currency && [currency rangeOfString:@"^[A-Z]{3}$" options:NSRegularExpressionSearch].length != 3) wrong(o, "RangeError", @"currency");
    if (money && !currency) wrong(o, "TypeError", @"currency");
    int least = digits(o, @"minimumFractionDigits"), most = digits(o, @"maximumFractionDigits");
    if (least >= 0 && most >= 0 && least > most) wrong(o, "RangeError", @"maximumFractionDigits");
    JSValueRef groups = option(o, @"useGrouping");
    BOOL grouped = !groups || JSValueToBoolean(ctx, groups);
    if (grouped && groups && !JSValueIsBoolean(ctx, groups)) word(o, @"useGrouping", @[@"min2", @"auto", @"always", @"true", @"false"]);  // these last mean nothing
    if (*e) return NULL;
    if (isnan(n)) return APXString(ctx, @"NaN");
    NSNumberFormatter *format = [[NSNumberFormatter alloc] init];
    format.locale = locale;
    format.numberStyle = money ? NSNumberFormatterCurrencyStyle : percent ? NSNumberFormatterPercentStyle : NSNumberFormatterDecimalStyle;
    if (money) format.currencyCode = currency;
    if (!money) { format.minimumFractionDigits = 0; format.maximumFractionDigits = percent ? 0 : 3; }
    NSUInteger low = least >= 0 ? (NSUInteger)least : format.minimumFractionDigits, high = most >= 0 ? (NSUInteger)most : format.maximumFractionDigits;
    format.maximumFractionDigits = most < 0 ? MAX(low, high) : high;
    format.minimumFractionDigits = least < 0 ? MIN(low, high) : low;
    if (!grouped) format.usesGroupingSeparator = NO;
    return APXString(ctx, [format stringFromNumber:@(n)] ?: @"");
  }
}
static JSValueRef date_text(JSContextRef ctx, JSObjectRef f, JSValueRef this, size_t argc, const JSValueRef argv[], int which, JSValueRef *e) {
  @autoreleasepool {
    if (!JSValueIsDate(ctx, this)) { *e = jsc_error(ctx, "TypeError", "this is not a Date object"); return NULL; }
    double ms = JSValueToNumber(ctx, this, e);
    if (isnan(ms)) return APXString(ctx, @"Invalid Date");
    NSLocale *locale = locale_of(ctx, argc, argv, e);
    Options o = options_of(ctx, argc, argv, e, @[@"weekday", @"year", @"month", @"day", @"hour", @"minute", @"second", @"hour12", @"timeZone", @"dateStyle", @"timeStyle"],
                           "Date.toLocaleString");
    NSArray *numbers = @[@"numeric", @"2-digit"], *names = @[@"narrow", @"short", @"long"], *styles = @[@"short", @"medium", @"long", @"full"];
    NSMutableDictionary *parts = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"weekday", @"year", @"month", @"day", @"hour", @"minute", @"second"])
      parts[key] = word(o, key, [key isEqual:@"weekday"] ? names : [key isEqual:@"month"] ? [numbers arrayByAddingObjectsFromArray:names] : numbers);
    NSString *hour = !option(o, @"hour12") ? @"j" : yes(o, @"hour12", NO) ? @"h" : @"H", *zone = word(o, @"timeZone", nil);
    NSString *day_style = word(o, @"dateStyle", styles), *time_style = word(o, @"timeStyle", styles);
    NSTimeZone *in_zone = zone ? [NSTimeZone timeZoneWithName:zone] : nil;
    if (zone && !in_zone) wrong(o, "RangeError", @"timeZone");
    if (*e) return NULL;
    NSDateFormatter *format = [[NSDateFormatter alloc] init];
    format.locale = locale;
    if (in_zone) format.timeZone = in_zone;
    if (day_style || time_style) {
      format.dateStyle = day_style ? (NSDateFormatterStyle)([styles indexOfObject:day_style] + 1) : NSDateFormatterNoStyle;
      format.timeStyle = time_style ? (NSDateFormatterStyle)([styles indexOfObject:time_style] + 1) : NSDateFormatterNoStyle;
      return APXString(ctx, [format stringFromDate:[NSDate dateWithTimeIntervalSince1970:ms / 1000]]);
    }
    NSMutableString *days = [NSMutableString string], *times = [NSMutableString string];
    void (^add)(NSMutableString *, NSString *, NSString *, NSString *, NSString *, NSString *) =
        ^(NSMutableString *to, NSString *key, NSString *numeric, NSString *two, NSString *brief, NSString *full) {
          NSString *how = parts[key];
          if (how) [to appendString:[how isEqual:@"2-digit"] ? two : [how isEqual:@"short"] ? brief : [how isEqual:@"long"] ? full : [how isEqual:@"narrow"] ? [full stringByAppendingString:[full substringToIndex:1]] : numeric];
        };
    add(days, @"weekday", @"EEE", @"EEE", @"EEE", @"EEEE");
    add(days, @"year", @"y", @"yy", @"y", @"y");
    add(days, @"month", @"M", @"MM", @"MMM", @"MMMM");
    add(days, @"day", @"d", @"dd", @"d", @"d");
    add(times, @"hour", hour, [hour stringByAppendingString:hour], hour, hour);
    add(times, @"minute", @"mm", @"mm", @"mm", @"mm");
    add(times, @"second", @"ss", @"ss", @"ss", @"ss");
    BOOL any = days.length || times.length;
    if (which == 1 ? !days.length : which == 0 && !any) [days appendString:@"yMd"];
    if (which == 2 ? !times.length : which == 0 && !any) [times appendFormat:@"%@mmss", hour];
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:ms / 1000];
    NSMutableArray *texts = [NSMutableArray array];
    for (NSString *template in @[days, times]) {
      if (!template.length) continue;
      [format setLocalizedDateFormatFromTemplate:template];
      [texts addObject:[format stringFromDate:date]];
    }
    return APXString(ctx, [texts componentsJoinedByString:@", "]);
  }
}
#define DATE(name, which) \
  static JSValueRef name(JSContextRef ctx, JSObjectRef f, JSValueRef this, size_t argc, const JSValueRef argv[], bool construct, void *info, JSValueRef *e) { \
    return date_text(ctx, f, this, argc, argv, which, e); \
  }
DATE(date_both, 0) DATE(date_day, 1) DATE(date_time, 2)
static JSValueRef compare(JSContextRef ctx, JSObjectRef f, JSValueRef this, size_t argc, const JSValueRef argv[], bool construct, void *info, JSValueRef *e) {
  @autoreleasepool {
    NSString *a = APXToString(ctx, this, e), *b = *e ? nil : APXToString(ctx, argc ? argv[0] : JSValueMakeUndefined(ctx), e);
    if (*e) return NULL;
    NSLocale *locale = argc > 1 ? locale_of(ctx, argc - 1, argv + 1, e) : [NSLocale currentLocale];
    Options o = options_of(ctx, argc ? argc - 1 : 0, argv + 1, e, @[@"sensitivity", @"numeric"], "String.localeCompare");
    NSString *s = word(o, @"sensitivity", @[@"base", @"accent", @"case", @"variant"]);
    BOOL numeric = yes(o, @"numeric", NO);
    if (*e) return NULL;
    NSStringCompareOptions how = ([s isEqual:@"base"] ? NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch : [s isEqual:@"accent"] ? NSCaseInsensitiveSearch
                                  : [s isEqual:@"case"] ? NSDiacriticInsensitiveSearch : 0) | (numeric ? NSNumericSearch : 0);
    return JSValueMakeNumber(ctx, [a compare:b options:how range:NSMakeRange(0, a.length) locale:locale]);
  }
}
void APXLocale(JSContextRef ctx) {
  static const struct { const char *of, *name; JSCNative function; } all[] = {
      {"Number", "toLocaleString", number_text}, {"Date", "toLocaleString", date_both}, {"Date", "toLocaleDateString", date_day},
      {"Date", "toLocaleTimeString", date_time}, {"String", "localeCompare", compare}};
  SCOPE scope;
  jsc_begin(ctx, &scope);
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
    JSStringRef name = JSStringCreateWithUTF8CString(all[i].name);
    jsc_define(ctx, jsc_intrinsic_prototype(ctx, all[i].of), JSValueMakeString(ctx, name), jsc_function_make(ctx, name, i == 4, all[i].function, NULL, false), NULL, NULL,
               kJSPropertyAttributeDontEnum);
    JSStringRelease(name);
  }
}
