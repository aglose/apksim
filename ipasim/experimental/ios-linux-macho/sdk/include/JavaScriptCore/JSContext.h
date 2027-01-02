#ifndef APX_JSCONTEXT_H
#define APX_JSCONTEXT_H
#include <JavaScriptCore/JavaScript.h>
#if defined(__OBJC__) && JSC_OBJC_API_ENABLED
@class JSVirtualMachine, JSValue;
// Without nullability annotations, as documented: Swift sees all of it as implicitly unwrapped.
JS_EXPORT @interface JSContext : NSObject
- (instancetype)init;
- (instancetype)initWithVirtualMachine:(JSVirtualMachine *)virtualMachine;
- (JSValue *)evaluateScript:(NSString *)script;
- (JSValue *)evaluateScript:(NSString *)script withSourceURL:(NSURL *)sourceURL;
+ (JSContext *)currentContext;
+ (JSValue *)currentCallee;
+ (JSValue *)currentThis;
+ (NSArray *)currentArguments;
@property (readonly, strong) JSValue *globalObject;
@property (strong) JSValue *exception;
@property (copy) void (^exceptionHandler)(JSContext *context, JSValue *exception);
@property (readonly, strong) JSVirtualMachine *virtualMachine;
@property (copy) NSString *name;
@property (nonatomic, getter=isInspectable) BOOL inspectable;
@end
@interface JSContext (SubscriptSupport)
- (JSValue *)objectForKeyedSubscript:(id)key;
- (void)setObject:(id)object forKeyedSubscript:(NSObject<NSCopying> *)key;
@end
@interface JSContext (JSContextRefSupport)
+ (JSContext *)contextWithJSGlobalContextRef:(JSGlobalContextRef)jsGlobalContextRef;
@property (readonly) JSGlobalContextRef JSGlobalContextRef;
@end
#endif
#endif
