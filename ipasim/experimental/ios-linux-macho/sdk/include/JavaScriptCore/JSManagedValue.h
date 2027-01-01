#ifndef APX_JSMANAGEDVALUE_H
#define APX_JSMANAGEDVALUE_H
#include <JavaScriptCore/JavaScript.h>
#if defined(__OBJC__) && JSC_OBJC_API_ENABLED
@class JSValue;
JS_EXPORT @interface JSManagedValue : NSObject
+ (JSManagedValue *)managedValueWithValue:(JSValue *)value;
+ (JSManagedValue *)managedValueWithValue:(JSValue *)value andOwner:(id)owner;
- (instancetype)initWithValue:(JSValue *)value;
@property (readonly, strong) JSValue *value;
@end
#endif
#endif
