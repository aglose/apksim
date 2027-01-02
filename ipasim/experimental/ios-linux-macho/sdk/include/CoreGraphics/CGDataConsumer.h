#ifndef CGDATACONSUMER_H
#define CGDATACONSUMER_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGBase.h>
typedef size_t (*CGDataConsumerPutBytesCallback)(void *_Nullable info, const void *_Nonnull buffer, size_t count);
typedef void (*CGDataConsumerReleaseInfoCallback)(void *_Nullable info);
typedef struct CGDataConsumerCallbacks {
  CGDataConsumerPutBytesCallback _Nullable putBytes;
  CGDataConsumerReleaseInfoCallback _Nullable releaseConsumer;
} CGDataConsumerCallbacks;
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGDataConsumerGetTypeID(void) CF_SWIFT_NAME(getter:CGDataConsumer.typeID());
CG_EXTERN CGDataConsumerRef _Nullable CGDataConsumerCreate(void *_Nullable info, const CGDataConsumerCallbacks *cbks)
    CF_SWIFT_NAME(CGDataConsumer.init(info:cbks:));
CG_EXTERN CGDataConsumerRef _Nullable CGDataConsumerCreateWithCFData(CFMutableDataRef data) CF_SWIFT_NAME(CGDataConsumer.init(data:));
CG_EXTERN CGDataConsumerRef _Nullable CGDataConsumerCreateWithURL(CFURLRef url) CF_SWIFT_NAME(CGDataConsumer.init(url:));
CG_EXTERN CGDataConsumerRef _Nullable CGDataConsumerRetain(CGDataConsumerRef _Nullable consumer);
CG_EXTERN void CGDataConsumerRelease(CGDataConsumerRef _Nullable consumer);
CG_END_AUDITED
#endif
