#ifndef APX_OBJC_INTERNAL_H
#define APX_OBJC_INTERNAL_H
// What a root class is written with. objc_retain/objc_release call an overriding -retain/-release, so NSObject's own
// methods must use the _objc_root functions.
#include <objc/runtime.h>
__BEGIN_DECLS
id _objc_rootRetain(id), _objc_rootAutorelease(id);
void _objc_rootRelease(id), _objc_rootDealloc(id);
uintptr_t _objc_rootRetainCount(id);
bool _objc_rootTryRetain(id);
id objc_retain(id), objc_autorelease(id), objc_retainAutorelease(id), objc_retainBlock(id);
id objc_autoreleaseReturnValue(id);  // `return objc_autoreleaseReturnValue(x)`: as an autorelease, but a caller that takes part has it without the pool
void objc_release(id);
id objc_loadWeakRetained(id *), objc_storeWeak(id *, id), objc_initWeak(id *, id);
void objc_destroyWeak(id *);
id object_dispose(id);  // destructs ivars, clears weak references and associations, frees
void *objc_destructInstance(id);
void objc_exception_throw(id) __attribute__((noreturn));
// Called with an exception nobody catches, before the process ends. Returns the previous handler.
typedef void (*objc_uncaught_exception_handler)(id);
objc_uncaught_exception_handler objc_setUncaughtExceptionHandler(objc_uncaught_exception_handler);
// Called with every exception thrown; what it returns is thrown.
typedef id (*objc_exception_preprocessor)(id);
objc_exception_preprocessor objc_setExceptionPreprocessor(objc_exception_preprocessor);
// NSInvocation's hooks. A message nobody implements arrives as a frame: x[0..8] and q[0..7] as at the call, sp the
// caller's stack arguments. The handler returns 1 if it dealt with the message and stored the result back in x/q.
typedef struct { uint64_t x[10]; __uint128_t q[8]; uint8_t *sp; } ApxCallFrame;
void apx_set_forward_handler(int (*handler)(id self, SEL sel, ApxCallFrame *frame));
int apx_class_missing(Class);  // a stand-in for a class that the frameworks lack, or a subclass of one
// Calls fn with the frame's registers and stack_len bytes from sp as stack arguments; results are stored back.
void apx_invoke(void *fn, ApxCallFrame *frame, size_t stack_len);
__END_DECLS
#endif
