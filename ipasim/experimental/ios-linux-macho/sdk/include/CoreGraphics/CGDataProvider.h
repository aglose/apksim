#ifndef CGDATAPROVIDER_H
#define CGDATAPROVIDER_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGBase.h>
typedef void (*CGDataProviderReleaseDataCallback)(void *_Nullable info, const void *_Nonnull data, size_t size);
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGDataProviderGetTypeID(void) CF_SWIFT_NAME(getter:CGDataProvider.typeID());
CG_EXTERN CGDataProviderRef _Nullable CGDataProviderCreateWithData(void *_Nullable info, const void *data, size_t size,
                                                         CGDataProviderReleaseDataCallback releaseData)
    CF_SWIFT_NAME(CGDataProvider.init(dataInfo:data:size:releaseData:));
CG_EXTERN CGDataProviderRef _Nullable CGDataProviderCreateWithCFData(CFDataRef data) CF_SWIFT_NAME(CGDataProvider.init(data:));
CG_EXTERN CGDataProviderRef _Nullable CGDataProviderCreateWithURL(CFURLRef url) CF_SWIFT_NAME(CGDataProvider.init(url:));
CG_EXTERN CGDataProviderRef _Nullable CGDataProviderCreateWithFilename(const char *filename) CF_SWIFT_NAME(CGDataProvider.init(filename:));
CG_EXTERN CGDataProviderRef _Nullable CGDataProviderRetain(CGDataProviderRef _Nullable provider);
CG_EXTERN void CGDataProviderRelease(CGDataProviderRef _Nullable provider);
CG_EXTERN CFDataRef _Nullable CGDataProviderCopyData(CGDataProviderRef provider);
CG_END_AUDITED
#endif
