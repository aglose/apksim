#ifndef APX_JSBASE_H
#define APX_JSBASE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif

#ifdef __cplusplus
#define JS_EXPORT extern "C" __attribute__((visibility("default")))
#else
#define JS_EXPORT extern __attribute__((visibility("default")))
#endif
#define JSC_OBJC_API_ENABLED 1
#define JSC_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define JSC_ASSUME_NONNULL_END _Pragma("clang assume_nonnull end")
#define JSC_NULL_UNSPECIFIED _Null_unspecified
#define JSC_NULLABLE _Nullable
#define JSC_NONNULL _Nonnull
#define JSC_CF_ENUM(enumName, ...) \
  enum __attribute__((enum_extensibility(open))) enumName : uint32_t { __VA_ARGS__ }; \
  typedef enum enumName enumName

typedef const struct OpaqueJSContextGroup *JSContextGroupRef;
typedef const struct OpaqueJSContext *JSContextRef;
typedef struct OpaqueJSContext *JSGlobalContextRef;
typedef struct OpaqueJSString *JSStringRef;
typedef struct OpaqueJSClass *JSClassRef;
typedef struct OpaqueJSPropertyNameArray *JSPropertyNameArrayRef;
typedef struct OpaqueJSPropertyNameAccumulator *JSPropertyNameAccumulatorRef;
typedef void (*JSTypedArrayBytesDeallocator)(void *bytes, void *deallocatorContext);
typedef const struct OpaqueJSValue *JSValueRef;
typedef struct OpaqueJSValue *JSObjectRef;

JS_EXPORT JSValueRef JSEvaluateScript(JSContextRef ctx, JSStringRef script, JSObjectRef thisObject, JSStringRef sourceURL, int startingLineNumber,
                                      JSValueRef *exception);
JS_EXPORT bool JSCheckScriptSyntax(JSContextRef ctx, JSStringRef script, JSStringRef sourceURL, int startingLineNumber, JSValueRef *exception);
JS_EXPORT void JSGarbageCollect(JSContextRef ctx);
#endif
