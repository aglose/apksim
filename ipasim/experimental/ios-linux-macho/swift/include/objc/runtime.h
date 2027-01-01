// What Swift's runtime calls of the Objective-C one beyond the SDK's header (there it is for code without ARC only, or
// newer than the header).
#pragma once
#include <assert.h>
#include_next <objc/runtime.h>
#ifdef __cplusplus
extern "C" {
#endif
id _Nonnull apx_object_create(Class _Nonnull cls, size_t size, size_t alignment);  // the runner's (runtime/objc.c)
void *_Nullable objc_destructInstance(id _Nullable obj);
id _Nullable object_dispose(id _Nullable obj);
id _Nullable objc_loadWeak(id _Nullable *_Nonnull location);
id _Nullable objc_storeWeak(id _Nullable *_Nonnull location, id _Nullable obj);
Class _Nullable _objc_realizeClassFromSwift(Class _Nullable cls, void *_Nullable previously);
typedef const char *_Nullable (*objc_hook_lazyClassNamer)(Class _Nonnull cls);
void objc_setHook_lazyClassNamer(objc_hook_lazyClassNamer _Nonnull newValue, objc_hook_lazyClassNamer _Nonnull *_Nonnull outOldValue);
typedef BOOL (*objc_hook_getImageName)(Class _Nonnull cls, const char *_Nullable *_Nonnull outImageName);
void objc_setHook_getImageName(objc_hook_getImageName _Nonnull newValue, objc_hook_getImageName _Nullable *_Nonnull outOldValue);
#ifdef __cplusplus
}
#endif
