#ifndef CGFUNCTION_H
#define CGFUNCTION_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGBase.h>
typedef void (*CGFunctionEvaluateCallback)(void *_Nullable info, const CGFloat *_Nonnull in, CGFloat *_Nonnull out);
typedef void (*CGFunctionReleaseInfoCallback)(void *_Nullable info);
typedef struct CGFunctionCallbacks {
  unsigned int version;
  CGFunctionEvaluateCallback _Nullable evaluate;
  CGFunctionReleaseInfoCallback _Nullable releaseInfo;
} CGFunctionCallbacks;
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGFunctionGetTypeID(void) CF_SWIFT_NAME(getter:CGFunction.typeID());
CG_EXTERN CGFunctionRef _Nullable CGFunctionCreate(void *_Nullable info, size_t domainDimension, const CGFloat *_Nullable domain,
                                         size_t rangeDimension, const CGFloat *_Nullable range,
                                         const CGFunctionCallbacks *callbacks)
    CF_SWIFT_NAME(CGFunction.init(info:domainDimension:domain:rangeDimension:range:callbacks:));
CG_EXTERN CGFunctionRef _Nullable CGFunctionRetain(CGFunctionRef _Nullable function);
CG_EXTERN void CGFunctionRelease(CGFunctionRef _Nullable function);
CG_END_AUDITED
#endif
