#ifndef CGLAYER_H
#define CGLAYER_H
#include <CoreGraphics/CGContext.h>
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGLayerGetTypeID(void) CF_SWIFT_NAME(getter:CGLayer.typeID());
CG_EXTERN CGLayerRef _Nullable CGLayerCreateWithContext(CGContextRef context, CGSize size, CFDictionaryRef _Nullable auxiliaryInfo);
CG_EXTERN CGLayerRef _Nullable CGLayerRetain(CGLayerRef _Nullable layer);
CG_EXTERN void CGLayerRelease(CGLayerRef _Nullable layer);
CG_EXTERN CGSize CGLayerGetSize(CGLayerRef layer) CF_SWIFT_NAME(getter:CGLayer.size(self:));
CG_EXTERN CGContextRef _Nullable CGLayerGetContext(CGLayerRef layer) CF_SWIFT_NAME(getter:CGLayer.context(self:));
CG_EXTERN void CGContextDrawLayerInRect(CGContextRef context, CGRect rect, CGLayerRef layer);
CG_EXTERN void CGContextDrawLayerAtPoint(CGContextRef context, CGPoint point, CGLayerRef layer);
CG_END_AUDITED
#endif
