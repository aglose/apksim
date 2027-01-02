#ifndef APX_JSVALUEREF_H
#define APX_JSVALUEREF_H
#include <JavaScriptCore/JSBase.h>
typedef enum {
  kJSTypeUndefined,
  kJSTypeNull,
  kJSTypeBoolean,
  kJSTypeNumber,
  kJSTypeString,
  kJSTypeObject,
  kJSTypeSymbol,
  kJSTypeBigInt,
} JSType;
typedef enum {
  kJSTypedArrayTypeInt8Array,
  kJSTypedArrayTypeInt16Array,
  kJSTypedArrayTypeInt32Array,
  kJSTypedArrayTypeUint8Array,
  kJSTypedArrayTypeUint8ClampedArray,
  kJSTypedArrayTypeUint16Array,
  kJSTypedArrayTypeUint32Array,
  kJSTypedArrayTypeFloat32Array,
  kJSTypedArrayTypeFloat64Array,
  kJSTypedArrayTypeArrayBuffer,
  kJSTypedArrayTypeNone,
  kJSTypedArrayTypeBigInt64Array,
  kJSTypedArrayTypeBigUint64Array,
} JSTypedArrayType;
JSC_CF_ENUM(JSRelationCondition,
  kJSRelationConditionUndefined,
  kJSRelationConditionEqual,
  kJSRelationConditionGreaterThan,
  kJSRelationConditionLessThan
);
JS_EXPORT JSType JSValueGetType(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT bool JSValueIsUndefined(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT bool JSValueIsNull(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT bool JSValueIsBoolean(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT bool JSValueIsNumber(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT bool JSValueIsString(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT bool JSValueIsSymbol(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT bool JSValueIsObject(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT bool JSValueIsObjectOfClass(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value, JSClassRef _Null_unspecified jsClass);
JS_EXPORT bool JSValueIsArray(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT bool JSValueIsDate(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT JSTypedArrayType JSValueGetTypedArrayType(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value, JSValueRef _Null_unspecified *_Null_unspecified exception);
JS_EXPORT bool JSValueIsEqual(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified a, JSValueRef _Null_unspecified b, JSValueRef _Null_unspecified *_Null_unspecified exception);
JS_EXPORT bool JSValueIsStrictEqual(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified a, JSValueRef _Null_unspecified b);
JS_EXPORT bool JSValueIsInstanceOfConstructor(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value, JSObjectRef _Null_unspecified constructor, JSValueRef _Null_unspecified *_Null_unspecified exception);
JS_EXPORT JSValueRef _Null_unspecified JSValueMakeUndefined(JSContextRef _Null_unspecified ctx);
JS_EXPORT JSValueRef _Null_unspecified JSValueMakeNull(JSContextRef _Null_unspecified ctx);
JS_EXPORT JSValueRef _Null_unspecified JSValueMakeBoolean(JSContextRef _Null_unspecified ctx, bool boolean);
JS_EXPORT JSValueRef _Null_unspecified JSValueMakeNumber(JSContextRef _Null_unspecified ctx, double number);
JS_EXPORT JSValueRef _Null_unspecified JSValueMakeString(JSContextRef _Null_unspecified ctx, JSStringRef _Null_unspecified string);
JS_EXPORT JSValueRef _Null_unspecified JSValueMakeSymbol(JSContextRef _Null_unspecified ctx, JSStringRef _Null_unspecified description);
JS_EXPORT JSValueRef _Null_unspecified JSValueMakeFromJSONString(JSContextRef _Null_unspecified ctx, JSStringRef _Null_unspecified string);
JS_EXPORT JSStringRef _Null_unspecified JSValueCreateJSONString(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value, unsigned indent, JSValueRef _Null_unspecified *_Null_unspecified exception);
JS_EXPORT bool JSValueToBoolean(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT double JSValueToNumber(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value, JSValueRef _Null_unspecified *_Null_unspecified exception);
JS_EXPORT JSStringRef _Null_unspecified JSValueToStringCopy(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value, JSValueRef _Null_unspecified *_Null_unspecified exception);
JS_EXPORT JSObjectRef _Null_unspecified JSValueToObject(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value, JSValueRef _Null_unspecified *_Null_unspecified exception);
JS_EXPORT void JSValueProtect(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
JS_EXPORT void JSValueUnprotect(JSContextRef _Null_unspecified ctx, JSValueRef _Null_unspecified value);
// iOS 18
JSC_ASSUME_NONNULL_BEGIN
JS_EXPORT bool JSValueIsBigInt(JSContextRef ctx, JSValueRef value);
JS_EXPORT JSValueRef JSBigIntCreateWithDouble(JSContextRef ctx, double value, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT JSValueRef JSBigIntCreateWithInt64(JSContextRef ctx, int64_t integer, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT JSValueRef JSBigIntCreateWithUInt64(JSContextRef ctx, uint64_t integer, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT JSValueRef JSBigIntCreateWithString(JSContextRef ctx, JSStringRef string, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT int32_t JSValueToInt32(JSContextRef ctx, JSValueRef value, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT uint32_t JSValueToUInt32(JSContextRef ctx, JSValueRef value, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT int64_t JSValueToInt64(JSContextRef ctx, JSValueRef value, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT uint64_t JSValueToUInt64(JSContextRef ctx, JSValueRef value, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT JSRelationCondition JSValueCompare(JSContextRef ctx, JSValueRef left, JSValueRef right, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT JSRelationCondition JSValueCompareInt64(JSContextRef ctx, JSValueRef left, int64_t right, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT JSRelationCondition JSValueCompareUInt64(JSContextRef ctx, JSValueRef left, uint64_t right, JSValueRef _Nullable *_Nullable exception);
JS_EXPORT JSRelationCondition JSValueCompareDouble(JSContextRef ctx, JSValueRef left, double right, JSValueRef _Nullable *_Nullable exception);
JSC_ASSUME_NONNULL_END
#endif
