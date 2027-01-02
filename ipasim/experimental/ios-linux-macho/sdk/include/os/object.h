#ifndef APX_OS_OBJECT_H
#define APX_OS_OBJECT_H
#include <objc/objc.h>
// Swift's importer says of what age the overlays are that it works with. From 2 on, these objects are of classes, not of protocols.
#if defined(SWIFT_SDK_OVERLAY_DISPATCH_EPOCH) && SWIFT_SDK_OVERLAY_DISPATCH_EPOCH >= 2
#define OS_OBJECT_SWIFT3 1
#else
#define OS_OBJECT_SWIFT3 0
#endif
// Dispatch objects are Objective-C objects for Objective-C code, which ARC then counts.
#ifndef OS_OBJECT_USE_OBJC
#ifdef __OBJC__
#define OS_OBJECT_USE_OBJC 1
#else
#define OS_OBJECT_USE_OBJC 0
#endif
#endif
#ifndef OS_OBJECT_USE_OBJC_RETAIN_RELEASE
#if OS_OBJECT_USE_OBJC && __has_feature(objc_arc)
#define OS_OBJECT_USE_OBJC_RETAIN_RELEASE 1
#else
#define OS_OBJECT_USE_OBJC_RETAIN_RELEASE 0
#endif
#endif
#if OS_OBJECT_SWIFT3
#include <objc/NSObject.h>
#define OS_OBJECT_DECL_CLASS(name) \
  @interface OS_##name : OS_object \
  - (instancetype)init __attribute__((unavailable)); \
  @end \
  typedef OS_##name *name##_t
@interface OS_object : NSObject
- (instancetype)init __attribute__((unavailable));
@end
#elif OS_OBJECT_USE_OBJC
#define OS_OBJECT_DECL_CLASS(name) OS_OBJECT_DECL(name)
#else
#define OS_OBJECT_DECL_CLASS(name) typedef struct name##_s *name##_t
#endif
#if OS_OBJECT_USE_OBJC
#include <objc/NSObject.h>
#define OS_OBJECT_DECL(name) @protocol OS_##name @end typedef NSObject<OS_##name> *name##_t
#endif
#endif
