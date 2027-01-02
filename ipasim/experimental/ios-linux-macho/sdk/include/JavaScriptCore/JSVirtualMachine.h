#ifndef APX_JSVIRTUALMACHINE_H
#define APX_JSVIRTUALMACHINE_H
#include <JavaScriptCore/JavaScript.h>
#if defined(__OBJC__) && JSC_OBJC_API_ENABLED
JS_EXPORT @interface JSVirtualMachine : NSObject
- (instancetype)init;
- (void)addManagedReference:(id)object withOwner:(id)owner;
- (void)removeManagedReference:(id)object withOwner:(id)owner;
@end
#endif
#endif
