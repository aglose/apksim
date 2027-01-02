// The SDK's header, whose functions have C names here also where Swift's runtime declares one itself with this macro.
#pragma once
#include_next <objc/objc.h>
#ifdef __cplusplus
#undef OBJC_EXPORT
#define OBJC_EXPORT extern "C"
#endif
