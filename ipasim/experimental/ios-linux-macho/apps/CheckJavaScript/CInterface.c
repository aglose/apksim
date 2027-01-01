// The C interface: values, objects, classes with callbacks, functions, typed arrays, protection.
#include <JavaScriptCore/JavaScript.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "Check.h"

static JSGlobalContextRef ctx;
static JSStringRef S(const char *s) { return JSStringCreateWithUTF8CString(s); }  // leaks; the test is short
static JSValueRef run(const char *script) {
  JSValueRef e = NULL, v = JSEvaluateScript(ctx, S(script), NULL, S("test.js"), 1, &e);
  if (!v) { char b[200]; JSStringGetUTF8CString(JSValueToStringCopy(ctx, e, NULL), b, sizeof b); printf("%s threw %s\n", script, b); }
  return v;
}
static bool is(JSValueRef v, const char *text) { JSStringRef s = v ? JSValueToStringCopy(ctx, v, NULL) : NULL; return s && JSStringIsEqualToUTF8CString(s, text); }
static bool says(const char *script, const char *text) {
  JSValueRef v = run(script);
  if (is(v, text)) return true;
  char b[300] = "nothing";
  if (v) JSStringGetUTF8CString(JSValueToStringCopy(ctx, v, NULL), b, sizeof b);
  printf("%s gives %s, not %s\n", script, b, text);
  return false;
}
static bool throws(const char *script, const char *text) {
  JSValueRef e = NULL;
  return !JSEvaluateScript(ctx, S(script), NULL, NULL, 1, &e) && is(e, text);
}
static void set(const char *name, JSValueRef v) { JSObjectSetProperty(ctx, JSContextGetGlobalObject(ctx), S(name), v, kJSPropertyAttributeNone, NULL); }

static void strings(void) {
  JSStringRef s = S("h\xc3\xa9 \xf0\x9f\x98\x80");
  CHECK(JSStringGetLength(s) == 5 && JSStringGetCharactersPtr(s)[1] == 0xe9 && JSStringGetCharactersPtr(s)[3] == 0xd83d);
  char b[32];
  CHECK(JSStringGetMaximumUTF8CStringSize(s) >= 9);
  CHECK(JSStringGetUTF8CString(s, b, sizeof b) == 9 && !strcmp(b, "h\xc3\xa9 \xf0\x9f\x98\x80"));
  CHECK(JSStringGetUTF8CString(s, b, 3) == 2 && !strcmp(b, "h"));  // no half of a character
  JSChar chars[] = {'a', 0, 'b'};
  JSStringRef z = JSStringCreateWithCharacters(chars, 3);
  set("z", JSValueMakeString(ctx, z));
  CHECK(says("z.length + ':' + z.charCodeAt(1)", "3:0"));
  CHECK(JSStringIsEqual(JSValueToStringCopy(ctx, run("z"), NULL), z) && !JSStringIsEqual(z, s));
  CHECK(JSStringRetain(z) == z);
  JSStringRelease(z);
  JSStringRelease(s);
}
static void values(void) {
  CHECK(JSValueGetType(ctx, run("undefined")) == kJSTypeUndefined && JSValueGetType(ctx, run("null")) == kJSTypeNull);
  CHECK(JSValueGetType(ctx, run("true")) == kJSTypeBoolean && JSValueGetType(ctx, run("1.5")) == kJSTypeNumber);
  CHECK(JSValueGetType(ctx, run("'a'")) == kJSTypeString && JSValueGetType(ctx, run("({})")) == kJSTypeObject);
  CHECK(JSValueGetType(ctx, run("Symbol('q')")) == kJSTypeSymbol && JSValueGetType(ctx, run("10n ** 30n")) == kJSTypeBigInt && JSValueIsBigInt(ctx, run("5n")));
  double numbers[] = {0, -0.0, 1, -1, 2147483647, -2147483648.0, 2147483648.0, 4294967296.0, 1e300, -1e-300, INFINITY, -INFINITY, 5e-324, 9007199254740993.0};
  for (size_t i = 0; i < sizeof numbers / sizeof *numbers; i++) {
    double d = JSValueToNumber(ctx, JSValueMakeNumber(ctx, numbers[i]), NULL);
    CHECK(!memcmp(&d, &numbers[i], 8));
    set("n", JSValueMakeNumber(ctx, numbers[i]));
    d = JSValueToNumber(ctx, run("n"), NULL);
    CHECK(!memcmp(&d, &numbers[i], 8));
  }
  CHECK(isnan(JSValueToNumber(ctx, JSValueMakeNumber(ctx, NAN), NULL)) && says("1/-0", "-Infinity"));
  CHECK(JSValueToBoolean(ctx, run("'x'")) && !JSValueToBoolean(ctx, run("''")) && !JSValueToBoolean(ctx, run("NaN")) && !JSValueToBoolean(ctx, run("0n")));
  JSValueRef e = NULL;
  CHECK(isnan(JSValueToNumber(ctx, run("Symbol()"), &e)) && e && JSValueIsObject(ctx, e));
  e = NULL;
  CHECK(!JSValueToObject(ctx, JSValueMakeNull(ctx), &e) && e);
  e = NULL;
  CHECK(!JSValueToStringCopy(ctx, run("({toString() { throw 'no' }})"), &e) && is(e, "no"));
  CHECK(JSValueIsEqual(ctx, run("'1'"), run("1"), NULL) && !JSValueIsStrictEqual(ctx, run("'1'"), run("1")) && JSValueIsStrictEqual(ctx, run("'ab'"), run("'a'+'b'")));
  CHECK(JSValueIsArray(ctx, run("[1]")) && !JSValueIsArray(ctx, run("({length:1})")) && JSValueIsDate(ctx, run("new Date")) && !JSValueIsDate(ctx, run("1")));
  CHECK(JSValueIsInstanceOfConstructor(ctx, run("[]"), (JSObjectRef)run("Array"), NULL) && !JSValueIsInstanceOfConstructor(ctx, run("({})"), (JSObjectRef)run("Array"), NULL));
  CHECK(is(JSValueMakeSymbol(ctx, S("q")), "") == false && says("typeof Symbol.iterator", "symbol"));

  JSValueRef json = JSValueMakeFromJSONString(ctx, S("{\"a\":[1,2,{\"b\":null}]}"));
  CHECK(json && JSStringIsEqualToUTF8CString(JSValueCreateJSONString(ctx, json, 0, NULL), "{\"a\":[1,2,{\"b\":null}]}"));
  CHECK(JSStringIsEqualToUTF8CString(JSValueCreateJSONString(ctx, run("({a:1})"), 2, NULL), "{\n  \"a\": 1\n}"));
  CHECK(!JSValueMakeFromJSONString(ctx, S("{a:1}")));
  e = NULL;
  CHECK(!JSValueCreateJSONString(ctx, run("let r = {}; r.r = r; r"), 0, &e) && e);

  CHECK(JSValueToInt32(ctx, run("4294967295.7"), NULL) == -1 && JSValueToUInt32(ctx, run("-1"), NULL) == 4294967295u && JSValueToInt32(ctx, run("'12'"), NULL) == 12);
  CHECK(JSValueToInt64(ctx, run("2n**64n + 5n"), NULL) == 5 && JSValueToUInt64(ctx, run("-1n"), NULL) == UINT64_MAX && JSValueToInt64(ctx, run("9007199254740992"), NULL) == 1ll << 53);
  CHECK(is(JSBigIntCreateWithInt64(ctx, INT64_MIN, NULL), "-9223372036854775808") && is(JSBigIntCreateWithUInt64(ctx, UINT64_MAX, NULL), "18446744073709551615"));
  CHECK(is(JSBigIntCreateWithString(ctx, S("0xff"), NULL), "255") && is(JSBigIntCreateWithDouble(ctx, 1e21, NULL), "1000000000000000000000"));
  e = NULL;
  CHECK(!JSBigIntCreateWithDouble(ctx, 1.5, &e) && e);
  CHECK(JSValueCompare(ctx, run("1n"), run("1.5"), NULL) == kJSRelationConditionLessThan && JSValueCompare(ctx, run("NaN"), run("1"), NULL) == kJSRelationConditionUndefined);
  CHECK(JSValueCompareInt64(ctx, run("2n**70n"), INT64_MAX, NULL) == kJSRelationConditionGreaterThan && JSValueCompareUInt64(ctx, run("18446744073709551615n"), UINT64_MAX, NULL) == kJSRelationConditionEqual);
  CHECK(JSValueCompareDouble(ctx, run("0.5"), 0.25, NULL) == kJSRelationConditionGreaterThan);
}
static void scripts(void) {
  JSValueRef e = NULL;
  CHECK(!JSEvaluateScript(ctx, S("\n\nthrow new RangeError('far')"), NULL, S("app/far.js"), 10, &e));
  CHECK(is(e, "RangeError: far"));
  CHECK(is(JSObjectGetProperty(ctx, (JSObjectRef)e, S("line"), NULL), "12") && is(JSObjectGetProperty(ctx, (JSObjectRef)e, S("sourceURL"), NULL), "app/far.js"));
  e = NULL;
  CHECK(!JSCheckScriptSyntax(ctx, S("let = ;"), NULL, 1, &e) && e && JSCheckScriptSyntax(ctx, S("neverRun()"), NULL, 1, NULL));
  JSObjectRef o = (JSObjectRef)run("({v: 7})");
  CHECK(is(JSEvaluateScript(ctx, S("this.v"), o, NULL, 1, NULL), "7"));
  JSStringRef names[] = {S("a"), S("b")};
  JSObjectRef f = JSObjectMakeFunction(ctx, S("add"), 2, names, S("return a + b // no end"), NULL, 1, NULL);
  JSValueRef args[] = {JSValueMakeNumber(ctx, 2), JSValueMakeNumber(ctx, 3)};
  CHECK(f && JSObjectIsFunction(ctx, f) && is(JSObjectCallAsFunction(ctx, f, NULL, 2, args, NULL), "5") && is(JSObjectGetProperty(ctx, f, S("name"), NULL), "add"));
  e = NULL;
  CHECK(!JSObjectMakeFunction(ctx, NULL, 0, NULL, S("}) ; evil() ; (function(){"), NULL, 1, &e) && e);  // what is no body
  CHECK(!JSObjectCallAsFunction(ctx, o, NULL, 0, NULL, NULL) && !JSObjectIsConstructor(ctx, o));
  CHECK(is(JSObjectCallAsFunction(ctx, (JSObjectRef)run("(function() { return this.v })"), o, 0, NULL, NULL), "7"));
  JSObjectRef date = JSObjectCallAsConstructor(ctx, (JSObjectRef)run("Date"), 1, args, NULL);
  CHECK(JSValueIsDate(ctx, date) && JSValueToNumber(ctx, date, NULL) == 2);
  // Endless recursion is an exception, not the end of the app.
  CHECK(says("(function f() { try { return f() } catch (e) { return e instanceof RangeError } })()", "true"));
}
static void properties(void) {
  JSObjectRef o = JSObjectMake(ctx, NULL, NULL);
  JSObjectSetProperty(ctx, o, S("fixed"), JSValueMakeNumber(ctx, 1), kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete, NULL);
  JSObjectSetProperty(ctx, o, S("hidden"), JSValueMakeNumber(ctx, 2), kJSPropertyAttributeDontEnum, NULL);
  JSObjectSetProperty(ctx, o, S("plain"), JSValueMakeNumber(ctx, 3), 0, NULL);
  set("o", o);
  CHECK(says("o.fixed = 9; delete o.fixed; o.fixed + ' ' + Object.keys(o) + ' ' + o.hidden", "1 fixed,plain 2"));
  CHECK(JSObjectHasProperty(ctx, o, S("hidden")) && !JSObjectHasProperty(ctx, o, S("none")) && JSValueIsUndefined(ctx, JSObjectGetProperty(ctx, o, S("none"), NULL)));
  CHECK(JSObjectDeleteProperty(ctx, o, S("plain"), NULL) && !JSObjectDeleteProperty(ctx, o, S("fixed"), NULL));
  JSValueRef symbol = run("var key = Symbol('k'); o[key] = 'by symbol'; key");
  CHECK(is(JSObjectGetPropertyForKey(ctx, o, symbol, NULL), "by symbol") && JSObjectHasPropertyForKey(ctx, o, symbol, NULL) && JSObjectDeletePropertyForKey(ctx, o, symbol, NULL) &&
        !JSObjectHasPropertyForKey(ctx, o, symbol, NULL));
  JSValueRef three[] = {JSValueMakeNumber(ctx, 1), JSValueMakeString(ctx, S("two")), JSValueMakeNull(ctx)};
  JSObjectRef a = JSObjectMakeArray(ctx, 3, three, NULL);
  JSObjectSetPropertyAtIndex(ctx, a, 4, JSValueMakeBoolean(ctx, true), NULL);
  CHECK(is(a, "1,two,,,true") && is(JSObjectGetPropertyAtIndex(ctx, a, 1, NULL), "two"));
  JSPropertyNameArrayRef names = JSObjectCopyPropertyNames(ctx, (JSObjectRef)run("class A {}; A.prototype.up = 1; let a1 = new A; a1.own = 1; a1.b = 2; Object.defineProperty(A.prototype, 'b', {value: 1, enumerable: true}); a1"));
  CHECK(JSPropertyNameArrayGetCount(names) == 3 && JSStringIsEqualToUTF8CString(JSPropertyNameArrayGetNameAtIndex(names, 0), "own") &&
        JSStringIsEqualToUTF8CString(JSPropertyNameArrayGetNameAtIndex(names, 2), "up"));
  JSPropertyNameArrayRelease(names);
  JSObjectSetPrototype(ctx, o, run("({inherited: 'yes'})"));
  CHECK(says("o.inherited", "yes") && is(JSObjectGetProperty(ctx, (JSObjectRef)JSObjectGetPrototype(ctx, o), S("inherited"), NULL), "yes"));
}

// ---- A class with everything ----
static int alive, order[8], orders;
typedef struct { double value; } Box;
static void box_base_init(JSContextRef c, JSObjectRef o) { order[orders++ & 7] = 1; }
static void box_init(JSContextRef c, JSObjectRef o) { order[orders++ & 7] = 2; alive++; }
static void box_base_final(JSObjectRef o) { order[orders++ & 7] = 4; }
static void box_final(JSObjectRef o) { order[orders++ & 7] = 3; free(JSObjectGetPrivate(o)); alive--; }
static JSValueRef box_get(JSContextRef c, JSObjectRef o, JSStringRef name, JSValueRef *e) { return JSValueMakeNumber(c, ((Box *)JSObjectGetPrivate(o))->value); }
static bool box_set(JSContextRef c, JSObjectRef o, JSStringRef name, JSValueRef v, JSValueRef *e) { ((Box *)JSObjectGetPrivate(o))->value = JSValueToNumber(c, v, e); return true; }
static JSValueRef box_any(JSContextRef c, JSObjectRef o, JSStringRef name, JSValueRef *e) {
  if (JSStringIsEqualToUTF8CString(name, "dynamic")) return JSValueMakeString(c, S("made"));
  if (JSStringIsEqualToUTF8CString(name, "bad")) *e = JSValueMakeString(c, S("bad was asked for"));
  return NULL;
}
static bool box_any_set(JSContextRef c, JSObjectRef o, JSStringRef name, JSValueRef v, JSValueRef *e) { return JSStringIsEqualToUTF8CString(name, "swallowed"); }
static bool box_delete(JSContextRef c, JSObjectRef o, JSStringRef name, JSValueRef *e) { return JSStringIsEqualToUTF8CString(name, "dynamic"); }
static void box_names(JSContextRef c, JSObjectRef o, JSPropertyNameAccumulatorRef a) { JSPropertyNameAccumulatorAddName(a, S("dynamic")); }
static JSValueRef box_twice(JSContextRef c, JSObjectRef f, JSObjectRef this, size_t n, const JSValueRef argv[], JSValueRef *e) {
  Box *b = JSObjectGetPrivate(this);
  if (!b) { *e = JSValueMakeString(c, S("no box")); return NULL; }
  return JSValueMakeNumber(c, b->value * 2);
}
static JSValueRef box_call(JSContextRef c, JSObjectRef f, JSObjectRef this, size_t n, const JSValueRef argv[], JSValueRef *e) { return JSValueMakeNumber(c, ((Box *)JSObjectGetPrivate(f))->value + (double)n); }
static JSClassRef box_class;
static JSObjectRef box_new(JSContextRef c, JSObjectRef f, size_t n, const JSValueRef argv[], JSValueRef *e) {
  Box *b = malloc(sizeof *b);
  b->value = n ? JSValueToNumber(c, argv[0], e) : 0;
  return JSObjectMake(c, box_class, b);
}
static bool box_instance(JSContextRef c, JSObjectRef o, JSValueRef v, JSValueRef *e) { return JSValueIsObjectOfClass(c, v, box_class); }
static JSValueRef box_convert(JSContextRef c, JSObjectRef o, JSType type, JSValueRef *e) {
  return type == kJSTypeNumber ? JSValueMakeNumber(c, ((Box *)JSObjectGetPrivate(o))->value) : type == kJSTypeString ? JSValueMakeString(c, S("[box]")) : NULL;
}
static void classes(void) {
  JSClassDefinition base = kJSClassDefinitionEmpty, d = kJSClassDefinitionEmpty;
  JSStaticFunction shared[] = {{"base", box_twice, kJSPropertyAttributeNone}, {0}};
  base.className = "Base";
  base.staticFunctions = shared;
  base.initialize = box_base_init;
  base.finalize = box_base_final;
  JSClassRef parent = JSClassCreate(&base);
  JSStaticValue values[] = {{"value", box_get, box_set, kJSPropertyAttributeDontDelete}, {"locked", box_get, NULL, kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum}, {0}};
  JSStaticFunction functions[] = {{"twice", box_twice, kJSPropertyAttributeDontEnum | kJSPropertyAttributeReadOnly}, {0}};
  d.className = "Box";
  d.parentClass = parent;
  d.staticValues = values;
  d.staticFunctions = functions;
  d.initialize = box_init;
  d.finalize = box_final;
  d.getProperty = box_any;
  d.setProperty = box_any_set;
  d.deleteProperty = box_delete;
  d.getPropertyNames = box_names;
  d.callAsFunction = box_call;
  d.callAsConstructor = box_new;
  d.hasInstance = box_instance;
  d.convertToType = box_convert;
  box_class = JSClassCreate(&d);
  JSClassRelease(parent);
  Box *b = malloc(sizeof *b);
  b->value = 21;
  JSObjectRef o = JSObjectMake(ctx, box_class, b);
  CHECK(orders == 2 && order[0] == 1 && order[1] == 2);
  CHECK(JSObjectGetPrivate(o) == b && JSValueIsObjectOfClass(ctx, o, box_class) && JSValueIsObjectOfClass(ctx, o, parent) && !JSValueIsObjectOfClass(ctx, run("({})"), box_class));
  set("box", o);
  CHECK(says("box.value + ' ' + box.locked + ' ' + box.twice() + ' ' + box.base()", "21 21 42 42"));
  CHECK(says("box.value = 5; box.locked = 9; box.value + ' ' + box.locked", "5 5") && throws("'use strict'; box.locked = 1", "TypeError: 'locked' is read-only"));
  CHECK(says("box.dynamic + ' ' + box.none", "made undefined") && throws("box.bad", "bad was asked for"));
  CHECK(says("box.swallowed = 1; box.kept = 2; box.swallowed + ' ' + box.kept", "undefined 2"));
  CHECK(says("delete box.dynamic && delete box.kept && !delete box.value && box.kept === undefined", "true"));
  CHECK(says("box.own = 1; let seen = []; for (let k in box) seen.push(k); seen.join()", "dynamic,value,own,base"));
  CHECK(says("'value' in box && 'dynamic' in box && !('nope' in box) && 'twice' in box", "true"));
  CHECK(throws("box.twice.call({})", "no box"));
  CHECK(says("box(1, 2, 3)", "8") && says("(new box(3)).value", "3") && says("typeof box", "function"));
  CHECK(says("(new box(1)) instanceof box && !({} instanceof box)", "true"));
  CHECK(says("box + 1", "6") && says("`${box}`", "[box]") && says("box > 4", "true") && says("Object.prototype.toString.call(box).length > 0", "true"));
  CHECK(says("let heir = Object.create(box); heir.value + ' ' + heir.dynamic; ", "5 made") && says("heir.fresh = 3; heir.hasOwnProperty('fresh') && !box.hasOwnProperty('fresh')", "true"));
  CHECK(says("class Sub { get g() { return this.x * 2 } set g(v) { this.x = v } }; Object.setPrototypeOf(Object.getPrototypeOf(Object.getPrototypeOf(box)), Sub.prototype); box.g = 4; box.g", "8"));
  CHECK(JSObjectSetPrivate(o, b) && !JSObjectSetPrivate(JSObjectMake(ctx, NULL, NULL), b) && !JSObjectGetPrivate((JSObjectRef)run("[]")));

  JSObjectRef maker = JSObjectMakeConstructor(ctx, box_class, box_new);
  set("Box", maker);
  CHECK(says("let made = new Box(9); made.value + ' ' + (made instanceof Box) + ' ' + (Object.getPrototypeOf(made) === Box.prototype)", "9 true true"));
  set("Plain", JSObjectMakeConstructor(ctx, NULL, NULL));
  CHECK(says("typeof new Plain()", "object") && throws("Plain()", "TypeError: a constructor needs `new`"));
  // The class is not shared with an object that has it as the first of its kind: own functions.
  JSClassDefinition lone = kJSClassDefinitionEmpty;
  lone.attributes = kJSClassAttributeNoAutomaticPrototype;
  lone.staticFunctions = shared;
  JSClassRef lonely = JSClassCreate(&lone);
  set("lone", JSObjectMake(ctx, lonely, b));
  CHECK(says("lone.hasOwnProperty('base') && Object.getPrototypeOf(lone) === Object.prototype && lone.base()", "10"));
  JSClassRelease(lonely);

  run("box = made = heir = null; Box = null");
  int before = alive;
  CHECK(before > 1);
}
static void *burn(void *p) { return p; }
static __attribute__((noinline)) void clear_stack(void) { volatile char junk[8192]; for (size_t i = 0; i < sizeof junk; i++) junk[i] = 0; burn((void *)junk); }
static int freed;
static void tracked_final(JSObjectRef o) { freed++; }
static JSClassRef tracked;
static __attribute__((noinline)) void make_tracked(int n) { for (int i = 0; i < n; i++) JSObjectMake(ctx, tracked, NULL); }
static __attribute__((noinline)) void make_cycle(void) {
  JSObjectRef a = JSObjectMake(ctx, tracked, NULL), b = JSObjectMake(ctx, tracked, NULL);
  JSObjectSetProperty(ctx, a, S("b"), b, 0, NULL);
  JSObjectSetProperty(ctx, b, S("a"), a, 0, NULL);
}
static JSObjectRef *kept;
static __attribute__((noinline)) void make_kept(void) { *kept = JSObjectMake(ctx, tracked, NULL); JSValueProtect(ctx, *kept); JSValueProtect(ctx, *kept); }
static void lifetimes(void) {
  JSClassDefinition d = kJSClassDefinitionEmpty;
  d.finalize = tracked_final;
  tracked = JSClassCreate(&d);
  // What only the stack knows stays through collections and any number of other values.
  JSObjectRef local = JSObjectMake(ctx, tracked, NULL);
  JSObjectSetProperty(ctx, local, S("mark"), JSValueMakeNumber(ctx, 77), 0, NULL);
  make_tracked(5000);
  JSGarbageCollect(ctx);
  CHECK(freed > 4900 && is(JSObjectGetProperty(ctx, local, S("mark"), NULL), "77"));
  int before = freed;
  make_cycle();
  clear_stack();
  JSGarbageCollect(ctx);
  CHECK(freed >= before + 2);
  kept = malloc(sizeof *kept);
  make_kept();
  clear_stack();
  before = freed;
  JSGarbageCollect(ctx);
  JSValueUnprotect(ctx, *kept);
  JSGarbageCollect(ctx);
  CHECK(freed == before && JSValueIsObjectOfClass(ctx, *kept, tracked));
  JSValueUnprotect(ctx, *kept);
  *kept = NULL;
  clear_stack();
  JSGarbageCollect(ctx);
  CHECK(freed == before + 1);
  free(kept);
}

// ---- Typed arrays ----
static int deallocated;
static void deallocate(void *bytes, void *context) { deallocated++; CHECK(context == &deallocated); free(bytes); }
static void typed_arrays(void) {
  JSObjectRef a = JSObjectMakeTypedArray(ctx, kJSTypedArrayTypeInt16Array, 4, NULL);
  int16_t *p = JSObjectGetTypedArrayBytesPtr(ctx, a, NULL);
  CHECK(p && JSObjectGetTypedArrayLength(ctx, a, NULL) == 4 && JSObjectGetTypedArrayByteLength(ctx, a, NULL) == 8 && !JSObjectGetTypedArrayByteOffset(ctx, a, NULL));
  for (int i = 0; i < 4; i++) p[i] = (int16_t)(i * -100);
  set("shorts", a);
  CHECK(says("shorts.join() + ' ' + shorts.constructor.name", "0,-100,-200,-300 Int16Array") && JSValueGetTypedArrayType(ctx, a, NULL) == kJSTypedArrayTypeInt16Array);
  float *floats = malloc(16);
  for (int i = 0; i < 4; i++) floats[i] = (float)i / 2;
  JSObjectRef buffer = JSObjectMakeArrayBufferWithBytesNoCopy(ctx, floats, 16, deallocate, &deallocated, NULL);
  CHECK(JSObjectGetArrayBufferBytesPtr(ctx, buffer, NULL) == floats && JSObjectGetArrayBufferByteLength(ctx, buffer, NULL) == 16 && JSValueGetTypedArrayType(ctx, buffer, NULL) == kJSTypedArrayTypeArrayBuffer);
  JSObjectRef part = JSObjectMakeTypedArrayWithArrayBufferAndOffset(ctx, kJSTypedArrayTypeFloat32Array, buffer, 8, 2, NULL);
  set("part", part);
  CHECK(says("part[1] = 9; part.join()", "1,9") && floats[3] == 9 && JSObjectGetTypedArrayBytesPtr(ctx, part, NULL) == floats + 2 && JSObjectGetTypedArrayByteOffset(ctx, part, NULL) == 8);
  CHECK(JSValueIsStrictEqual(ctx, JSObjectGetTypedArrayBuffer(ctx, part, NULL), buffer) && JSObjectGetTypedArrayLength(ctx, JSObjectMakeTypedArrayWithArrayBuffer(ctx, kJSTypedArrayTypeUint8Array, buffer, NULL), NULL) == 16);
  JSValueRef e = NULL;
  CHECK(!JSObjectMakeTypedArrayWithArrayBufferAndOffset(ctx, kJSTypedArrayTypeFloat32Array, buffer, 2, 1, &e) && e);
  JSObjectRef big = JSObjectMakeTypedArrayWithBytesNoCopy(ctx, kJSTypedArrayTypeBigInt64Array, calloc(2, 8), 16, deallocate, &deallocated, NULL);
  set("big", big);
  CHECK(says("big[1] = -5n; big.join()", "0,-5"));
  int before = deallocated;
  e = NULL;
  CHECK(!JSObjectMakeTypedArrayWithBytesNoCopy(ctx, kJSTypedArrayTypeInt32Array, malloc(6), 6, deallocate, &deallocated, &e) && e && deallocated == before + 1);
  CHECK(JSValueGetTypedArrayType(ctx, run("[]"), NULL) == kJSTypedArrayTypeNone && !JSObjectGetTypedArrayBytesPtr(ctx, (JSObjectRef)run("[]"), NULL));
}
static JSValueRef remember(JSContextRef c, JSObjectRef f, JSObjectRef this, size_t n, const JSValueRef argv[], JSValueRef *e) {
  JSObjectSetProperty(c, JSContextGetGlobalObject(c), S("settled"), n ? argv[0] : JSValueMakeNull(c), 0, NULL);
  return NULL;
}
static void promises(void) {
  JSObjectRef resolve, reject, p = JSObjectMakeDeferredPromise(ctx, &resolve, &reject, NULL);
  set("p", p);
  set("remember", JSObjectMakeFunctionWithCallback(ctx, S("remember"), remember));
  run("settled = 'not yet'; p.then(v => remember(v + '!'))");
  CHECK(says("settled", "not yet") && says("remember.name", "remember"));
  JSValueRef done = JSValueMakeString(ctx, S("done"));
  JSObjectCallAsFunction(ctx, resolve, NULL, 1, &done, NULL);
  CHECK(says("settled", "done!"));  // "then" had its turn when the call was over
  run("(async () => { await null; try { await Promise.reject('r') } catch (e) { remember('caught ' + e) } })()");
  CHECK(says("settled", "caught r"));
}

// ---- Global objects of a class ----
static JSValueRef global_get(JSContextRef c, JSObjectRef o, JSStringRef name, JSValueRef *e) {
  return JSStringIsEqualToUTF8CString(name, "answer") && JSValueIsStrictEqual(c, o, JSContextGetGlobalObject(c)) ? JSValueMakeNumber(c, 42) : NULL;
}
static JSValueRef global_print(JSContextRef c, JSObjectRef f, JSObjectRef this, size_t n, const JSValueRef argv[], JSValueRef *e) { return JSValueMakeNumber(c, (double)n); }
static void globals(void) {
  JSClassDefinition d = kJSClassDefinitionEmpty;
  JSStaticFunction functions[] = {{"print", global_print, kJSPropertyAttributeNone}, {0}};
  d.className = "Global";
  d.getProperty = global_get;
  d.staticFunctions = functions;
  JSClassRef k = JSClassCreate(&d);
  JSContextGroupRef group = JSContextGroupCreate();
  JSGlobalContextRef one = JSGlobalContextCreateInGroup(group, k), two = JSGlobalContextCreateInGroup(group, NULL), old = ctx;
  CHECK(JSContextGetGroup(one) == group && JSContextGetGroup(two) == group && JSContextGetGlobalContext(one) == one);
  ctx = one;
  CHECK(says("answer + print(1, 2) + typeof other", "44undefined") && says("x = 5; var y = 6; x + y + this.x", "16") && says("Array.isArray([]) && typeof Object", "function"));
  CHECK(JSValueIsObjectOfClass(one, JSContextGetGlobalObject(one), k));
  // Values go from one context of a group to the other.
  JSObjectRef shared = (JSObjectRef)run("({n: 1, up() { return ++this.n }})");
  ctx = two;
  set("shared", shared);
  CHECK(says("shared.up() + ' ' + (shared instanceof Object) + ' ' + typeof answer", "2 false undefined"));
  JSGlobalContextSetName(two, S("two"));
  CHECK(JSStringIsEqualToUTF8CString(JSGlobalContextCopyName(two), "two") && !JSGlobalContextCopyName(one) && !JSGlobalContextIsInspectable(two));
  JSGlobalContextRelease(one);
  CHECK(says("shared.up()", "3"));  // a function of a context that is gone
  JSGlobalContextRelease(two);
  JSContextGroupRelease(group);
  JSClassRelease(k);
  ctx = old;
}
// The private data of a global object with a class, from its first callback to its last.
static int state, begun, ended[4], ends;
static void state_first(JSContextRef c, JSObjectRef o) { CHECK(begun++ == 0 && !JSObjectGetPrivate(o)); }
static void state_begin(JSContextRef c, JSObjectRef o) { CHECK(begun++ == 1 && JSObjectSetPrivate(o, &state)); }
static void state_last(JSObjectRef o) { ended[ends++ & 3] = 2; }
static void state_end(JSObjectRef o) { CHECK(JSObjectGetPrivate(o) == &state); ended[ends++ & 3] = 1; }
static JSValueRef state_add(JSContextRef c, JSObjectRef f, JSObjectRef this, size_t n, const JSValueRef argv[], JSValueRef *e) {
  int *at = JSObjectGetPrivate(this);
  return at ? JSValueMakeNumber(c, ++*at) : JSValueMakeNull(c);
}
static JSValueRef state_get(JSContextRef c, JSObjectRef o, JSStringRef name, JSValueRef *e) {
  int *at = JSObjectGetPrivate(o);
  return at ? JSValueMakeNumber(c, *at) : NULL;
}
static JSValueRef state_text(JSContextRef c, JSObjectRef o, JSType type, JSValueRef *e) { return type == kJSTypeString ? JSValueMakeString(c, S("the state")) : NULL; }
static bool state_has(JSContextRef c, JSObjectRef o, JSValueRef v, JSValueRef *e) { return JSObjectGetPrivate(o) && JSValueIsNumber(c, v); }
static JSClassRef state_class(JSClassRef parent) {
  JSClassDefinition d = kJSClassDefinitionEmpty;
  JSStaticFunction functions[] = {{"add", state_add, kJSPropertyAttributeNone}, {0}};
  JSStaticValue values[] = {{"now", state_get, NULL, kJSPropertyAttributeReadOnly}, {0}};
  d.className = "State";
  d.parentClass = parent;
  d.initialize = state_begin;
  d.finalize = state_end;
  d.staticFunctions = functions;
  d.staticValues = values;
  d.convertToType = state_text;
  d.hasInstance = state_has;
  return JSClassCreate(&d);
}
static void global_state(void) {
  JSClassDefinition d = kJSClassDefinitionEmpty;
  d.initialize = state_first;
  d.finalize = state_last;
  JSClassRef base = JSClassCreate(&d), k = state_class(base);
  JSGlobalContextRef one = JSGlobalContextCreate(k), old = ctx;
  JSObjectRef g = JSContextGetGlobalObject(one);
  ctx = one;
  CHECK(begun == 2 && JSObjectGetPrivate(g) == &state && says("add(); add() + ' ' + now + ' ' + this.now", "2 2 2"));
  CHECK(JSValueIsObjectOfClass(one, g, k) && JSValueIsObjectOfClass(one, g, base) && !JSValueIsObjectOfClass(one, run("({})"), k));
  CHECK(says("`${this}` + (5 instanceof globalThis) + ('' instanceof globalThis)", "the statetruefalse"));
  // Data of its own for each, also in one group, and none for an ordinary object.
  JSGlobalContextRef two = JSGlobalContextCreateInGroup(JSContextGetGroup(one), NULL);
  int other = 0;
  CHECK(!JSObjectGetPrivate(JSContextGetGlobalObject(two)) && !JSObjectSetPrivate(JSContextGetGlobalObject(two), &other) && !JSObjectSetPrivate((JSObjectRef)run("({})"), &other));
  CHECK(!JSValueIsObjectOfClass(two, JSContextGetGlobalObject(two), k) && JSValueIsObjectOfClass(two, g, k));
  // A script that gives the global object another prototype does not end it.
  run("Object.setPrototypeOf(globalThis, null); 0");
  JSGarbageCollect(one);
  CHECK(!ends && JSObjectSetPrivate(g, &state) && JSObjectGetPrivate(g) == &state);
  JSGlobalContextRelease(two);
  JSGlobalContextRelease(one);
  CHECK(ends == 2 && ended[0] == 1 && ended[1] == 2);
  // The usual end, and one while a function of the context is still held.
  begun = ends = 0;
  JSGlobalContextRelease(JSGlobalContextCreate(k));
  CHECK(ends == 2);
  begun = ends = 0;
  two = JSGlobalContextCreate(NULL);
  ctx = one = JSGlobalContextCreateInGroup(JSContextGetGroup(two), k);
  JSObjectRef f = (JSObjectRef)run("(() => globalThis.add())");
  JSValueProtect(two, f);
  JSGlobalContextRelease(one);
  double before = state;
  CHECK(!ends && JSValueToNumber(two, JSObjectCallAsFunction(two, f, NULL, 0, NULL, NULL), NULL) == before + 1);
  JSValueUnprotect(two, f);
  f = NULL;
  JSGlobalContextRelease(two);
  CHECK(ends == 2);
  JSClassRelease(k);
  JSClassRelease(base);
  ctx = old;
}
// Questions that count references for a moment, beside a script that does the same with the same things.
static JSClassRef asked;
static atomic_bool asking;
static void *ask(void *text) {
  JSValueRef none = JSValueMakeNull(ctx), big = text;
  JSObjectRef plain = JSContextGetGlobalObject(ctx);
  while (atomic_load(&asking)) {
    JSValueIsObjectOfClass(ctx, none, asked);
    JSValueIsObjectOfClass(ctx, plain, asked);
    if (!JSValueToBoolean(ctx, big)) return NULL;
    JSStringRef name = JSGlobalContextCopyName((JSGlobalContextRef)ctx);
    if (!name) return NULL;
    JSStringRelease(name);
  }
  return text;
}
static void questions(void) {
  JSClassRef base = JSClassCreate(&kJSClassDefinitionEmpty), k = state_class(base);
  JSGlobalContextRef old = ctx;
  asked = base;
  begun = 1;
  ends = 0;
  ctx = JSGlobalContextCreate(k);
  JSGlobalContextSetName(ctx, S("asked"));
  JSValueRef text = run("var text = 'a' + Math.random(); text");
  JSValueProtect(ctx, text);
  atomic_store(&asking, true);
  pthread_t t;
  pthread_create(&t, NULL, ask, (void *)text);
  for (int i = 0; i < 40; i++) { run("for (let i = 0, g, s; i < 20000; i++) { g = globalThis; s = text; g = s = 0 }"); JSGlobalContextSetName(ctx, S("asked")); }
  atomic_store(&asking, false);
  void *well;
  pthread_join(t, &well);
  CHECK(well && says("text[0] + typeof globalThis.add", "afunction"));
  JSValueUnprotect(ctx, text);
  JSGlobalContextRelease(ctx);
  CHECK(ends == 1);  // no reference too many
  JSClassRelease(k);
  JSClassRelease(base);
  ctx = old;
}
// Names in a time that grows with their number.
static void many_names(void) {
  JSObjectRef o = (JSObjectRef)run("let many = {}; for (let i = 0; i < 100000; i++) many['id' + i] = i; Object.setPrototypeOf(many, {id5: 0, above: 1}); many");
  double start = seconds();
  JSPropertyNameArrayRef names = JSObjectCopyPropertyNames(ctx, o);
  double took = seconds() - start;
  CHECK(JSPropertyNameArrayGetCount(names) == 100001 && JSStringIsEqualToUTF8CString(JSPropertyNameArrayGetNameAtIndex(names, 100000), "above"));
  if (took >= 5) printf("100000 names took %.1f seconds\n", took);
  CHECK(took < 5);
  JSPropertyNameArrayRelease(names);
}
static void *thread(void *p) {
  JSObjectRef f = p;
  for (int i = 0; i < 300; i++) {
    JSValueRef arg = JSValueMakeNumber(ctx, 1);
    JSObjectCallAsFunction(ctx, f, NULL, 1, &arg, NULL);
    char text[64];
    snprintf(text, sizeof text, "[%d, 'a' + %d].join('-')", i, i);
    JSStringRef s = JSStringCreateWithUTF8CString(text);
    JSValueRef v = JSEvaluateScript(ctx, s, NULL, NULL, 1, NULL);
    snprintf(text, sizeof text, "%d-a%d", i, i);
    if (!is(v, text)) return NULL;
    JSStringRelease(s);
    if (i % 100 == 99) JSGarbageCollect(ctx);
  }
  return p;
}
static void threads(void) {
  JSObjectRef f = (JSObjectRef)run("total = 0; (n => { let before = total; for (let i = 0; i < 20; i++); total = before + n })");
  JSValueProtect(ctx, f);
  pthread_t t[4];
  for (int i = 0; i < 4; i++) pthread_create(&t[i], NULL, thread, f);
  for (int i = 0; i < 4; i++) { void *r; pthread_join(t[i], &r); CHECK(r == f); }
  JSValueUnprotect(ctx, f);
  CHECK(says("total", "1200"));
}
void check_c(void) {
  ctx = JSGlobalContextCreate(NULL);
  void (*all[])(void) = {strings, values, scripts, properties, classes, lifetimes, typed_arrays, promises, globals, global_state, questions, many_names, threads};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) all[i]();
  JSGlobalContextRelease(ctx);
  CHECK(!alive);
  CHECK(deallocated == 3);
  JSClassRelease(box_class);
}
