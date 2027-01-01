#ifndef CTRUNDELEGATE_H
#define CTRUNDELEGATE_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
typedef const struct __CTRunDelegate *CTRunDelegateRef;
typedef void (*CTRunDelegateDeallocateCallback)(void *_Nonnull refCon);
typedef CGFloat (*CTRunDelegateGetAscentCallback)(void *_Nonnull refCon);
typedef CGFloat (*CTRunDelegateGetDescentCallback)(void *_Nonnull refCon);
typedef CGFloat (*CTRunDelegateGetWidthCallback)(void *_Nonnull refCon);
typedef struct {
  CFIndex version;
  CTRunDelegateDeallocateCallback _Nonnull dealloc;
  CTRunDelegateGetAscentCallback _Nonnull getAscent;
  CTRunDelegateGetDescentCallback _Nonnull getDescent;
  CTRunDelegateGetWidthCallback _Nonnull getWidth;
} CTRunDelegateCallbacks;
enum { kCTRunDelegateVersion1 = 1, kCTRunDelegateCurrentVersion = kCTRunDelegateVersion1 };
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CTRunDelegateGetTypeID(void);
CG_EXTERN CTRunDelegateRef _Nullable CTRunDelegateCreate(const CTRunDelegateCallbacks *callbacks, void *_Nullable refCon);
CG_EXTERN void *CTRunDelegateGetRefCon(CTRunDelegateRef runDelegate);
CG_END_AUDITED
#endif
