#ifndef APX_UIKITDEFINES_H
#define APX_UIKITDEFINES_H
#include <Availability.h>
#include <TargetConditionals.h>
#ifdef __cplusplus
#define UIKIT_EXTERN extern "C" __attribute__((visibility("default")))
#else
#define UIKIT_EXTERN extern __attribute__((visibility("default")))
#endif
#define UIKIT_STATIC_INLINE static inline
#define UIKIT_AVAILABLE_IOS_ONLY(v)
#define UIKIT_CLASS_AVAILABLE_IOS_ONLY(v)
#define NS_CLASS_AVAILABLE_IOS(...)
#define UIKIT_DEFINE_AS_PROPERTIES 1
#endif
