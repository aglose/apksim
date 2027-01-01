// JSValue, and the conversions between values of JavaScript and objects.
#import "Private.h"

NSString *const JSPropertyDescriptorWritableKey = @"writable", *const JSPropertyDescriptorEnumerableKey = @"enumerable",
               *const JSPropertyDescriptorConfigurableKey = @"configurable", *const JSPropertyDescriptorValueKey = @"value",
               *const JSPropertyDescriptorGetKey = @"get", *const JSPropertyDescriptorSetKey = @"set";

JSValueRef APXString(JSContextRef ctx, NSString *string) {
  JSStringRef s = JSStringCreateWithCFString((__bridge CFStringRef)string);
  JSValueRef v = JSValueMakeString(ctx, s);
  JSStringRelease(s);
  return v;
}
NSString *APXToString(JSContextRef ctx, JSValueRef value, JSValueRef *exception) {
  JSStringRef s = JSValueToStringCopy(ctx, value, exception);
  if (!s) return nil;
  NSString *string = CFBridgingRelease(JSStringCopyCFString(NULL, s));
  JSStringRelease(s);
  return string;
}
static JSValueRef member(JSContextRef ctx, JSValueRef object, const char *name, JSValueRef *exception) {
  JSStringRef s = JSStringCreateWithUTF8CString(name);
  JSValueRef v = JSObjectGetProperty(ctx, (JSObjectRef)object, s, exception);
  JSStringRelease(s);
  return v;
}
double APXMember(JSContextRef ctx, JSValueRef object, const char *name, JSValueRef *exception) {
  if (!JSValueIsObject(ctx, object)) return NAN;
  JSValueRef v = member(ctx, object, name, exception);
  return v ? JSValueToNumber(ctx, v, exception) : NAN;
}
JSValueRef APXStruct(JSContextRef ctx, int n, const char *const names[], const double values[]) {
  JSObjectRef o = JSObjectMake(ctx, NULL, NULL);
  for (int i = 0; i < n; i++) {
    JSStringRef s = JSStringCreateWithUTF8CString(names[i]);
    JSObjectSetProperty(ctx, o, s, JSValueMakeNumber(ctx, values[i]), 0, NULL);
    JSStringRelease(s);
  }
  return o;
}
NSNumber *APXToNumber(JSContextRef ctx, JSValueRef value, JSValueRef *exception) {
  if (JSValueIsBoolean(ctx, value)) return @(JSValueToBoolean(ctx, value));
  if (JSValueIsBigInt(ctx, value)) return @(JSValueToInt64(ctx, value, exception));  // UNDOCUMENTED
  return @(JSValueToNumber(ctx, value, exception));
}
NSDate *APXToDate(JSContextRef ctx, JSValueRef value, JSValueRef *exception) {
  double n = JSValueToNumber(ctx, value, exception);
  return [NSDate dateWithTimeIntervalSince1970:JSValueIsDate(ctx, value) ? n / 1000 : n];
}

// ---- To JavaScript ----
// `seen`: what this conversion has made already, so that a container can hold itself.
#define SEEN __attribute__((cleanup(forget))) CFMutableDictionaryRef seen = NULL
static void forget(CFMutableDictionaryRef *seen) { if (*seen) CFRelease(*seen); }
static const void *find(CFMutableDictionaryRef *seen, const void *key) { return *seen ? CFDictionaryGetValue(*seen, key) : NULL; }
static void remember(CFMutableDictionaryRef *seen, const void *key, const void *made) {
  if (!*seen) *seen = CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
  CFDictionarySetValue(*seen, key, made);
}
static JSValueRef to_js(JSContext *context, JSContextRef ctx, id object, CFMutableDictionaryRef *seen) {
  if (!object) return JSValueMakeUndefined(ctx);
  if ([object isKindOfClass:[JSValue class]]) {
    JSValue *value = object;
    if (value.context != context && !jsc_same_group(value.context.JSGlobalContextRef, ctx))
      [NSException raise:NSInvalidArgumentException format:@"a JSValue of another JSVirtualMachine cannot be used here"];
    return value.JSValueRef;
  }
  if (object_isClass(object)) return APXConstructorFor(context, object);
  if (!APXIsExported([object class])) {
    if ([object isKindOfClass:[NSString class]]) return APXString(ctx, object);
    if ([object isKindOfClass:[NSNumber class]])
      return CFGetTypeID((__bridge CFTypeRef)object) == CFBooleanGetTypeID() ? JSValueMakeBoolean(ctx, [object boolValue]) : JSValueMakeNumber(ctx, [object doubleValue]);
    if (object == [NSNull null]) return JSValueMakeNull(ctx);
    if ([object isKindOfClass:[NSDate class]]) {
      JSValueRef time = JSValueMakeNumber(ctx, [object timeIntervalSince1970] * 1000);
      return JSObjectMakeDate(ctx, 1, &time, NULL);
    }
    BOOL array = [object isKindOfClass:[NSArray class]];
    if (array || [object isKindOfClass:[NSDictionary class]]) {
      JSObjectRef made = (JSObjectRef)find(seen, (__bridge void *)object);
      if (made) return made;
      made = array ? JSObjectMakeArray(ctx, 0, NULL, NULL) : JSObjectMake(ctx, NULL, NULL);
      remember(seen, (__bridge void *)object, made);
      unsigned i = 0;
      if (array) for (id o in object) JSObjectSetPropertyAtIndex(ctx, made, i++, to_js(context, ctx, o, seen), NULL);
      else for (id key in object) if ([key isKindOfClass:[NSString class]])  // UNDOCUMENTED: other keys are left out
        JSObjectSetPropertyForKey(ctx, made, APXString(ctx, key), to_js(context, ctx, object[key], seen), 0, NULL);
      return made;
    }
    static Class block;
    if (!block) block = NSClassFromString(@"NSBlock");
    if (block && [object isKindOfClass:block]) return APXFunctionForBlock(context, object);
  }
  return APXWrapperFor(context, object);
}
JSValueRef APXToJS(JSContext *context, id object) {
  SEEN;
  return to_js(context, context.JSGlobalContextRef, object, &seen);
}

// ---- And back ----
static id to_object(JSContextRef ctx, JSValueRef value, CFMutableDictionaryRef *seen, JSValueRef *exception);
static id container(JSContextRef ctx, JSValueRef value, BOOL array, CFMutableDictionaryRef *seen, JSValueRef *exception) {
  id made = (__bridge id)find(seen, value);
  if (made) return made;
  made = array ? (id)[NSMutableArray array] : [NSMutableDictionary dictionary];
  remember(seen, value, (__bridge void *)made);
  JSObjectRef object = (JSObjectRef)value;
  if (array) {
    double n = APXMember(ctx, value, "length", exception);
    for (unsigned i = 0; i < n && !*exception; i++) {
      JSValueRef v = JSObjectGetPropertyAtIndex(ctx, object, i, exception);
      id o = *exception ? nil : to_object(ctx, v, seen, exception);
      if (!*exception) [made addObject:o ?: [NSNull null]];  // UNDOCUMENTED what `undefined` is in an array: this
    }
  } else {
    JSPropertyNameArrayRef names = JSObjectCopyPropertyNames(ctx, object);
    for (size_t i = 0; i < JSPropertyNameArrayGetCount(names) && !*exception; i++) {
      JSStringRef name = JSPropertyNameArrayGetNameAtIndex(names, i);
      JSValueRef v = JSObjectGetProperty(ctx, object, name, exception);
      id o = *exception ? nil : to_object(ctx, v, seen, exception);
      if (o) made[(__bridge_transfer NSString *)JSStringCopyCFString(NULL, name)] = o;
    }
    JSPropertyNameArrayRelease(names);
  }
  return *exception ? nil : made;
}
static id to_object(JSContextRef ctx, JSValueRef value, CFMutableDictionaryRef *seen, JSValueRef *exception) {
  switch (JSValueGetType(ctx, value)) {
    case kJSTypeUndefined: return nil;
    case kJSTypeNull: return [NSNull null];
    case kJSTypeBoolean: return @(JSValueToBoolean(ctx, value));
    case kJSTypeNumber: case kJSTypeBigInt: return APXToNumber(ctx, value, exception);
    case kJSTypeString: return APXToString(ctx, value, exception);
    case kJSTypeSymbol: return nil;  // UNDOCUMENTED
    default: break;
  }
  id native = APXNativeOf(value);
  if (native) return native;
  if (JSValueIsDate(ctx, value)) return APXToDate(ctx, value, exception);
  return container(ctx, value, JSValueIsArray(ctx, value), seen, exception);
}
id APXToObject(JSContext *context, JSValueRef value, JSValueRef *exception) {
  SEEN;
  return to_object(context.JSGlobalContextRef, value, &seen, exception);
}
// "If the value is null or undefined, nil. If it is no object, a TypeError."
static id to_container(JSContext *context, JSValueRef value, BOOL array, JSValueRef *exception) {
  JSContextRef ctx = context.JSGlobalContextRef;
  if (JSValueIsNull(ctx, value) || JSValueIsUndefined(ctx, value)) return nil;
  if (!JSValueIsObject(ctx, value)) {
    *exception = jsc_error(ctx, "TypeError", array ? "Cannot convert primitive to NSArray" : "Cannot convert primitive to NSDictionary");
    return nil;
  }
  id native = APXNativeOf(value);
  if ([native isKindOfClass:array ? [NSArray class] : [NSDictionary class]]) return native;
  SEEN;
  return container(ctx, value, array, &seen, exception);
}
NSArray *APXToArray(JSContext *context, JSValueRef value, JSValueRef *exception) { return to_container(context, value, YES, exception); }
NSDictionary *APXToDictionary(JSContext *context, JSValueRef value, JSValueRef *exception) { return to_container(context, value, NO, exception); }

JSValue *APXValue(JSContext *context, JSValueRef ref) { return ref ? [[JSValue alloc] _initApxWithRef:ref context:context] : nil; }

@implementation JSValue {
  JSContext *_context;
  JSValueRef _ref;
}
- (instancetype)_initApxWithRef:(JSValueRef)ref context:(JSContext *)context {
  if (!(self = [super init])) return nil;
  _context = context;
  _ref = ref;
  JSValueProtect(context.JSGlobalContextRef, ref);
  return self;
}
- (void)dealloc { if (_context) jsc_unprotect_soon(_context.virtualMachine._apxGroup, _ref); }
- (JSContext *)context { return _context; }

+ (JSValue *)valueWithObject:(id)value inContext:(JSContext *)context {
  return APXRun(context, ^(JSContextRef ctx, JSValueRef *e) { return APXToJS(context, value); });
}
#define MAKE(expression) return APXRun(context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) { return expression; })
+ (JSValue *)valueWithBool:(BOOL)value inContext:(JSContext *)context { MAKE(JSValueMakeBoolean(ctx, value)); }
+ (JSValue *)valueWithDouble:(double)value inContext:(JSContext *)context { MAKE(JSValueMakeNumber(ctx, value)); }
+ (JSValue *)valueWithInt32:(int32_t)value inContext:(JSContext *)context { MAKE(JSValueMakeNumber(ctx, value)); }
+ (JSValue *)valueWithUInt32:(uint32_t)value inContext:(JSContext *)context { MAKE(JSValueMakeNumber(ctx, value)); }
+ (JSValue *)valueWithNewObjectInContext:(JSContext *)context { MAKE(JSObjectMake(ctx, NULL, NULL)); }
+ (JSValue *)valueWithNewArrayInContext:(JSContext *)context { MAKE(JSObjectMakeArray(ctx, 0, NULL, e)); }
+ (JSValue *)valueWithNewRegularExpressionFromPattern:(NSString *)pattern flags:(NSString *)flags inContext:(JSContext *)context {
  return APXRun(context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    JSValueRef args[] = {APXString(ctx, pattern ?: @""), APXString(ctx, flags ?: @"")};
    return JSObjectMakeRegExp(ctx, 2, args, e);
  });
}
+ (JSValue *)valueWithNewErrorFromMessage:(NSString *)message inContext:(JSContext *)context {
  return APXRun(context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    JSValueRef text = APXString(ctx, message ?: @"");
    return JSObjectMakeError(ctx, 1, &text, e);
  });
}
+ (JSValue *)valueWithNewPromiseInContext:(JSContext *)context fromExecutor:(void (^)(JSValue *, JSValue *))callback {
  return APXRun(context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    JSObjectRef resolve, reject, promise = JSObjectMakeDeferredPromise(ctx, &resolve, &reject, e);
    if (!promise || !callback) return promise;
    JSValueRef thrown = APXCallback(context, NULL, promise, 0, NULL, ^{ callback(APXValue(context, resolve), APXValue(context, reject)); });
    if (thrown) JSObjectCallAsFunction(ctx, reject, NULL, 1, &thrown, e);
    return promise;
  });
}
static JSValue *settled(JSContext *context, id with, BOOL good) {
  return APXRun(context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    JSObjectRef does[2], promise = JSObjectMakeDeferredPromise(ctx, &does[0], &does[1], e);
    JSValueRef value = APXToJS(context, with);
    if (promise) JSObjectCallAsFunction(ctx, does[!good], NULL, 1, &value, e);
    return promise;
  });
}
+ (JSValue *)valueWithNewPromiseResolvedWithResult:(id)result inContext:(JSContext *)context { return settled(context, result, YES); }
+ (JSValue *)valueWithNewPromiseRejectedWithReason:(id)reason inContext:(JSContext *)context { return settled(context, reason, NO); }
+ (JSValue *)valueWithNewSymbolFromDescription:(NSString *)description inContext:(JSContext *)context {
  return APXRun(context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    JSStringRef s = JSStringCreateWithCFString((__bridge CFStringRef)(description ?: @""));
    JSValueRef v = JSValueMakeSymbol(ctx, s);
    JSStringRelease(s);
    return v;
  });
}
+ (JSValue *)valueWithNullInContext:(JSContext *)context { MAKE(JSValueMakeNull(ctx)); }
+ (JSValue *)valueWithUndefinedInContext:(JSContext *)context { MAKE(JSValueMakeUndefined(ctx)); }
static JSValue *or_nil(JSValue *v) { return v.isUndefined ? nil : v; }  // after an exception
+ (JSValue *)valueWithNewBigIntFromString:(NSString *)string inContext:(JSContext *)context {
  return or_nil(APXRun(context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    JSStringRef s = JSStringCreateWithCFString((__bridge CFStringRef)string);
    JSValueRef v = JSBigIntCreateWithString(ctx, s, e);
    JSStringRelease(s);
    return v;
  }));
}
+ (JSValue *)valueWithNewBigIntFromInt64:(int64_t)n inContext:(JSContext *)context { MAKE(JSBigIntCreateWithInt64(ctx, n, e)); }
+ (JSValue *)valueWithNewBigIntFromUInt64:(uint64_t)n inContext:(JSContext *)context { MAKE(JSBigIntCreateWithUInt64(ctx, n, e)); }
+ (JSValue *)valueWithNewBigIntFromDouble:(double)n inContext:(JSContext *)context {
  return or_nil(APXRun(context, ^(JSContextRef ctx, JSValueRef *e) { return JSBigIntCreateWithDouble(ctx, n, e); }));
}

// ---- Conversions ----
#define CONVERT(type, zero, expression) \
  __block type result = zero; \
  APXRun(_context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) { result = expression; return JSValueMakeUndefined(ctx); }); \
  return result
- (id)toObject { CONVERT(id, nil, APXToObject(self->_context, self->_ref, e)); }
- (id)toObjectOfClass:(Class)expectedClass { id o = [self toObject]; return [o isKindOfClass:expectedClass] ? o : nil; }
- (BOOL)toBool { return JSValueToBoolean(_context.JSGlobalContextRef, _ref); }
- (double)toDouble { CONVERT(double, NAN, JSValueToNumber(ctx, self->_ref, e)); }
- (int32_t)toInt32 { CONVERT(int32_t, 0, JSValueToInt32(ctx, self->_ref, e)); }
- (uint32_t)toUInt32 { CONVERT(uint32_t, 0, JSValueToUInt32(ctx, self->_ref, e)); }
- (int64_t)toInt64 { CONVERT(int64_t, 0, JSValueToInt64(ctx, self->_ref, e)); }
- (uint64_t)toUInt64 { CONVERT(uint64_t, 0, JSValueToUInt64(ctx, self->_ref, e)); }
- (NSNumber *)toNumber { CONVERT(NSNumber *, nil, APXToNumber(ctx, self->_ref, e)); }
- (NSString *)toString { CONVERT(NSString *, nil, APXToString(ctx, self->_ref, e)); }
- (NSDate *)toDate { CONVERT(NSDate *, nil, APXToDate(ctx, self->_ref, e)); }
- (NSArray *)toArray { CONVERT(NSArray *, nil, APXToArray(self->_context, self->_ref, e)); }
- (NSDictionary *)toDictionary { CONVERT(NSDictionary *, nil, APXToDictionary(self->_context, self->_ref, e)); }
#define IS(name) - (BOOL)is##name { return JSValueIs##name(_context.JSGlobalContextRef, _ref); }
IS(Undefined) IS(Null) IS(Boolean) IS(Number) IS(String) IS(Object) IS(Array) IS(Date) IS(Symbol) IS(BigInt)
- (BOOL)isInstanceOf:(id)value {
  CONVERT(BOOL, NO, ({
    JSValueRef of = APXToJS(self->_context, value);
    // Not an error for a value without callable things in it: the operator would throw a TypeError.
    JSValueIsObject(ctx, of) ? JSValueIsInstanceOfConstructor(ctx, self->_ref, (JSObjectRef)of, e) : ({ *e = jsc_error(ctx, "TypeError", "invalid 'instanceof' right operand"); NO; });
  }));
}
- (BOOL)isEqualToObject:(id)value { CONVERT(BOOL, NO, JSValueIsStrictEqual(ctx, self->_ref, APXToJS(self->_context, value))); }
- (BOOL)isEqualWithTypeCoercionToObject:(id)value { CONVERT(BOOL, NO, JSValueIsEqual(ctx, self->_ref, APXToJS(self->_context, value), e)); }
#define COMPARE(expression) CONVERT(JSRelationCondition, kJSRelationConditionUndefined, expression)
- (JSRelationCondition)compareJSValue:(JSValue *)other { COMPARE(JSValueCompare(ctx, self->_ref, APXToJS(self->_context, other), e)); }
- (JSRelationCondition)compareInt64:(int64_t)other { COMPARE(JSValueCompareInt64(ctx, self->_ref, other, e)); }
- (JSRelationCondition)compareUInt64:(uint64_t)other { COMPARE(JSValueCompareUInt64(ctx, self->_ref, other, e)); }
- (JSRelationCondition)compareDouble:(double)other { COMPARE(JSValueCompareDouble(ctx, self->_ref, other, e)); }

// ---- Calls ----
static JSValueRef *converted(JSContext *context, NSArray *arguments) {
  JSValueRef *args = malloc((arguments.count + 1) * sizeof *args);
  size_t n = 0;
  for (id o in arguments) args[n++] = APXToJS(context, o);
  return args;
}
- (JSValue *)callWithArguments:(NSArray *)arguments {
  if (!self.isObject || !JSObjectIsFunction(_context.JSGlobalContextRef, (JSObjectRef)_ref)) return nil;
  return APXRun(_context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    JSValueRef *args = converted(self->_context, arguments), v = JSObjectCallAsFunction(ctx, (JSObjectRef)self->_ref, NULL, arguments.count, args, e);
    free(args);
    return v;
  });
}
- (JSValue *)constructWithArguments:(NSArray *)arguments {
  if (!self.isObject || !JSObjectIsConstructor(_context.JSGlobalContextRef, (JSObjectRef)_ref)) return nil;
  return APXRun(_context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    JSValueRef *args = converted(self->_context, arguments), v = JSObjectCallAsConstructor(ctx, (JSObjectRef)self->_ref, arguments.count, args, e);
    free(args);
    return v;
  });
}
// UNDOCUMENTED what follows when there is no such method: the TypeError that a script would get.
- (JSValue *)invokeMethod:(NSString *)method withArguments:(NSArray *)arguments {
  return APXRun(_context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    JSObjectRef this = JSValueToObject(ctx, self->_ref, e);
    JSValueRef f = this ? JSObjectGetPropertyForKey(ctx, this, APXString(ctx, method ?: @""), e) : NULL;
    if (*e) return NULL;
    if (!JSValueIsObject(ctx, f) || !JSObjectIsFunction(ctx, (JSObjectRef)f)) {
      *e = jsc_error(ctx, "TypeError", [NSString stringWithFormat:@"%@ is not a function", method].UTF8String);
      return NULL;
    }
    JSValueRef *args = converted(self->_context, arguments), v = JSObjectCallAsFunction(ctx, (JSObjectRef)f, this, arguments.count, args, e);
    free(args);
    return v;
  });
}
- (NSString *)description { return [self toString] ?: [super description]; }
@end

@implementation JSValue (StructSupport)
static const char *const rect[] = {"x", "y", "width", "height"}, *const range[] = {"location", "length"};
+ (JSValue *)valueWithPoint:(CGPoint)p inContext:(JSContext *)context { MAKE(APXStruct(ctx, 2, rect, (double[]){p.x, p.y})); }
+ (JSValue *)valueWithRange:(NSRange)r inContext:(JSContext *)context { MAKE(APXStruct(ctx, 2, range, (double[]){r.location, r.length})); }
+ (JSValue *)valueWithRect:(CGRect)r inContext:(JSContext *)context {
  MAKE(APXStruct(ctx, 4, rect, (double[]){r.origin.x, r.origin.y, r.size.width, r.size.height}));
}
+ (JSValue *)valueWithSize:(CGSize)s inContext:(JSContext *)context { MAKE(APXStruct(ctx, 2, rect + 2, (double[]){s.width, s.height})); }
- (double)_apxMember:(const char *)name { CONVERT(double, NAN, APXMember(ctx, self->_ref, name, e)); }
- (CGPoint)toPoint { return CGPointMake([self _apxMember:"x"], [self _apxMember:"y"]); }
// "If the value is not a JavaScript object or does not have the appropriate properties, the resulting range is invalid."
- (NSRange)toRange {
  double location = [self _apxMember:"location"], length = [self _apxMember:"length"];
  return isnan(location) || isnan(length) ? NSMakeRange(NSNotFound, 0) : NSMakeRange((NSUInteger)(NSInteger)location, (NSUInteger)(NSInteger)length);
}
- (CGRect)toRect { return CGRectMake([self _apxMember:"x"], [self _apxMember:"y"], [self _apxMember:"width"], [self _apxMember:"height"]); }
- (CGSize)toSize { return CGSizeMake([self _apxMember:"width"], [self _apxMember:"height"]); }
@end

@implementation JSValue (PropertyAccess)
// Of an object, or of what a script would make of a value that is none; `null` and `undefined` give a TypeError.
#define OF_OBJECT(statement) \
  APXRun(self.context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) { \
    JSObjectRef object = JSValueToObject(ctx, self.JSValueRef, e); \
    if (!object) return NULL; \
    JSContext *context = self.context; \
    (void)context; \
    statement; \
  })
- (JSValue *)valueForProperty:(JSValueProperty)property { return OF_OBJECT(return JSObjectGetPropertyForKey(ctx, object, APXToJS(context, property), e)); }
- (void)setValue:(id)value forProperty:(JSValueProperty)property {
  OF_OBJECT(JSObjectSetPropertyForKey(ctx, object, APXToJS(context, property), APXToJS(context, value), 0, e); return NULL);
}
- (BOOL)deleteProperty:(JSValueProperty)property {
  __block BOOL result = NO;
  OF_OBJECT(result = JSObjectDeletePropertyForKey(ctx, object, APXToJS(context, property), e); return NULL);
  return result;
}
- (BOOL)hasProperty:(JSValueProperty)property {
  __block BOOL result = NO;
  OF_OBJECT(result = JSObjectHasPropertyForKey(ctx, object, APXToJS(context, property), e); return NULL);
  return result;
}
- (void)defineProperty:(JSValueProperty)property descriptor:(id)descriptor {
  APXRun(self.context, ^JSValueRef(JSContextRef ctx, JSValueRef *e) {
    jsc_define_descriptor(ctx, self.JSValueRef, APXToJS(self.context, property), APXToJS(self.context, descriptor), e);
    return NULL;
  });
}
- (JSValue *)valueAtIndex:(NSUInteger)index { return OF_OBJECT(return JSObjectGetPropertyForKey(ctx, object, JSValueMakeNumber(ctx, index), e)); }
- (void)setValue:(id)value atIndex:(NSUInteger)index {
  OF_OBJECT(JSObjectSetPropertyForKey(ctx, object, JSValueMakeNumber(ctx, index), APXToJS(context, value), 0, e); return NULL);
}
@end
@implementation JSValue (SubscriptSupport)
- (JSValue *)objectForKeyedSubscript:(id)key { return [self valueForProperty:key]; }
- (JSValue *)objectAtIndexedSubscript:(NSUInteger)index { return [self valueAtIndex:index]; }
- (void)setObject:(id)object forKeyedSubscript:(id)key { [self setValue:object forProperty:key]; }
- (void)setObject:(id)object atIndexedSubscript:(NSUInteger)index { [self setValue:object atIndex:index]; }
@end
@implementation JSValue (JSValueRefSupport)
+ (JSValue *)valueWithJSValueRef:(JSValueRef)value inContext:(JSContext *)context { return context ? APXValue(context, value) : nil; }
- (JSValueRef)JSValueRef { return _ref; }
@end

// ---- JSStringRefCF.h ----
JSStringRef JSStringCreateWithCFString(CFStringRef string) {
  CFIndex n = string ? CFStringGetLength(string) : 0;
  JSChar few[256], *characters = n > 256 ? malloc((size_t)n * sizeof *characters) : few;
  if (n) CFStringGetCharacters(string, CFRangeMake(0, n), characters);
  JSStringRef s = JSStringCreateWithCharacters(characters, (size_t)n);
  if (characters != few) free(characters);
  return s;
}
CFStringRef JSStringCopyCFString(CFAllocatorRef allocator, JSStringRef string) {
  return CFStringCreateWithCharacters(allocator, JSStringGetCharactersPtr(string), (CFIndex)JSStringGetLength(string));
}
