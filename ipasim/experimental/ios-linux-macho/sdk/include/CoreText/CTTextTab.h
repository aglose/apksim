#ifndef CTTEXTTAB_H
#define CTTEXTTAB_H
#include <CoreText/CTParagraphStyle.h>
typedef const struct __CTTextTab *CTTextTabRef;  // an NSTextTab
CG_BEGIN_AUDITED
CG_EXTERN const CFStringRef kCTTabColumnTerminatorsAttributeName;
CG_EXTERN CFTypeID CTTextTabGetTypeID(void);
CG_EXTERN CTTextTabRef CTTextTabCreate(CTTextAlignment alignment, double location, CFDictionaryRef _Nullable options);
CG_EXTERN CTTextAlignment CTTextTabGetAlignment(CTTextTabRef tab);
CG_EXTERN double CTTextTabGetLocation(CTTextTabRef tab);
CG_EXTERN CFDictionaryRef _Nullable CTTextTabGetOptions(CTTextTabRef tab);
CG_END_AUDITED
#endif
