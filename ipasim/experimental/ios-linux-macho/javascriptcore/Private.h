// What the Objective-C files share.
#ifndef APX_JSC_PRIVATE_H
#define APX_JSC_PRIVATE_H
#import <JavaScriptCore/JavaScriptCore.h>
#include <objc/runtime.h>
#include "Engine.h"
#pragma clang diagnostic ignored "-Wnonnull"
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
void apx_gap(const char *what);
const char *_Block_signature(const void *block);
const char *_protocol_getMethodTypeEncoding(Protocol *protocol, SEL selector, BOOL required, BOOL instance);

#define SCOPE __attribute__((cleanup(jsc_end))) JSCScope

@interface JSVirtualMachine ()
- (instancetype)_initApxWithGroup:(JSContextGroupRef)group;
@property (nonatomic, readonly) JSContextGroupRef _apxGroup;
@end
@interface JSValue ()
- (instancetype)_initApxWithRef:(JSValueRef)ref context:(JSContext *)context;
@end
@interface JSContext ()
// Tells the exception handler.
- (void)_apxHandle:(JSValue *)exception;
@end

JSContext *APXContextFor(JSContextRef ctx);
JSValue *APXValue(JSContext *context, JSValueRef ref);  // nil for NULL
// Runs `work` with the lock. What it gives back becomes a value, `undefined` if it tells of an exception, which the context's handler gets.
JSValue *APXRun(JSContext *context, JSValueRef (^work)(JSContextRef ctx, JSValueRef *exception));
// Inside a scope.
JSValueRef APXToJS(JSContext *context, id object);
id APXToObject(JSContext *context, JSValueRef value, JSValueRef *exception);
NSArray *APXToArray(JSContext *context, JSValueRef value, JSValueRef *exception);
NSDictionary *APXToDictionary(JSContext *context, JSValueRef value, JSValueRef *exception);
NSString *APXToString(JSContextRef ctx, JSValueRef value, JSValueRef *exception);
NSDate *APXToDate(JSContextRef ctx, JSValueRef value, JSValueRef *exception);
NSNumber *APXToNumber(JSContextRef ctx, JSValueRef value, JSValueRef *exception);
JSValueRef APXString(JSContextRef ctx, NSString *string);
double APXMember(JSContextRef ctx, JSValueRef object, const char *name, JSValueRef *exception);  // NaN if it is not there
JSValueRef APXStruct(JSContextRef ctx, int n, const char *const names[], const double values[]);

// Export.m
JSObjectRef APXFunctionForBlock(JSContext *context, id block);
JSObjectRef APXWrapperFor(JSContext *context, id object);
JSObjectRef APXConstructorFor(JSContext *context, Class class);
BOOL APXIsExported(Class class);
id APXNativeOf(JSValueRef value);  // the object behind a wrapper, the class of a constructor or the block of a function
// A call of the app's code with what currentContext and the others say meanwhile. Gives back the exception that it left in the context.
JSValueRef APXCallback(JSContext *context, JSValueRef callee, JSValueRef thisValue, size_t argc, const JSValueRef *argv, void (^call)(void));
void APXAttachManaged(JSContext *context, id object, JSObjectRef wrapper);
void APXLocale(JSContextRef ctx);
#endif
