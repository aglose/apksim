#ifndef CGSHADING_H
#define CGSHADING_H
#include <CoreGraphics/CGColorSpace.h>
#include <CoreGraphics/CGFunction.h>
#include <CoreGraphics/CGGeometry.h>
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGShadingGetTypeID(void) CF_SWIFT_NAME(getter:CGShading.typeID());
CG_EXTERN CGShadingRef _Nullable CGShadingCreateAxial(CGColorSpaceRef space, CGPoint start, CGPoint end, CGFunctionRef function,
                                            bool extendStart, bool extendEnd)
    CF_SWIFT_NAME(CGShading.init(axialSpace:start:end:function:extendStart:extendEnd:));
CG_EXTERN CGShadingRef _Nullable CGShadingCreateRadial(CGColorSpaceRef space, CGPoint start, CGFloat startRadius, CGPoint end,
                                             CGFloat endRadius, CGFunctionRef function, bool extendStart,
                                             bool extendEnd)
    CF_SWIFT_NAME(CGShading.init(radialSpace:start:startRadius:end:endRadius:function:extendStart:extendEnd:));
CG_EXTERN CGShadingRef _Nullable CGShadingRetain(CGShadingRef _Nullable shading);
CG_EXTERN void CGShadingRelease(CGShadingRef _Nullable shading);
CG_END_AUDITED
#endif
