#ifndef CGPATH_H
#define CGPATH_H
#include <CoreGraphics/CGAffineTransform.h>
typedef CF_ENUM(int32_t, CGLineJoin) { kCGLineJoinMiter, kCGLineJoinRound, kCGLineJoinBevel };
typedef CF_ENUM(int32_t, CGLineCap) { kCGLineCapButt, kCGLineCapRound, kCGLineCapSquare };
typedef CF_ENUM(int32_t, CGPathElementType) {
  kCGPathElementMoveToPoint, kCGPathElementAddLineToPoint, kCGPathElementAddQuadCurveToPoint,
  kCGPathElementAddCurveToPoint, kCGPathElementCloseSubpath
};
typedef struct CGPathElement { CGPathElementType type; CGPoint *_Nonnull points; } CGPathElement;
typedef void (*CGPathApplierFunction)(void *_Nullable info, const CGPathElement *_Nonnull element);
#ifdef __BLOCKS__
typedef void (^CGPathApplyBlock)(const CGPathElement *_Nonnull element);
#endif
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGPathGetTypeID(void) CF_SWIFT_NAME(getter:CGPath.typeID());
CG_EXTERN CGMutablePathRef CGPathCreateMutable(void) CF_SWIFT_NAME(CGMutablePath.init());
CG_EXTERN CGPathRef _Nullable CGPathCreateCopy(CGPathRef path);
CG_EXTERN CGPathRef _Nullable CGPathCreateCopyByTransformingPath(CGPathRef path, const CGAffineTransform *_Nullable transform);
CG_EXTERN CGMutablePathRef _Nullable CGPathCreateMutableCopy(CGPathRef path);
CG_EXTERN CGMutablePathRef _Nullable CGPathCreateMutableCopyByTransformingPath(CGPathRef path,
                                                                     const CGAffineTransform *_Nullable transform);
CG_EXTERN CGPathRef CGPathCreateWithRect(CGRect rect, const CGAffineTransform *_Nullable transform)
    CF_SWIFT_NAME(CGPath.init(rect:transform:));
CG_EXTERN CGPathRef CGPathCreateWithEllipseInRect(CGRect rect, const CGAffineTransform *_Nullable transform)
    CF_SWIFT_NAME(CGPath.init(ellipseIn:transform:));
CG_EXTERN CGPathRef CGPathCreateWithRoundedRect(CGRect rect, CGFloat cornerWidth, CGFloat cornerHeight,
                                                const CGAffineTransform *_Nullable transform)
    CF_SWIFT_NAME(CGPath.init(roundedRect:cornerWidth:cornerHeight:transform:));
CG_EXTERN CGPathRef _Nullable CGPathCreateCopyByDashingPath(CGPathRef path, const CGAffineTransform *_Nullable transform, CGFloat phase,
                                                  const CGFloat *_Nullable lengths, size_t count);
CG_EXTERN CGPathRef CGPathCreateCopyByNormalizing(CGPathRef path, bool evenOddFillRule);
CG_EXTERN CGPathRef CGPathCreateCopyByUnioningPath(CGPathRef path, CGPathRef _Nullable maskPath, bool evenOddFillRule);
CG_EXTERN CGPathRef CGPathCreateCopyByIntersectingPath(CGPathRef path, CGPathRef _Nullable maskPath, bool evenOddFillRule);
CG_EXTERN CGPathRef CGPathCreateCopyBySubtractingPath(CGPathRef path, CGPathRef _Nullable maskPath, bool evenOddFillRule);
CG_EXTERN CGPathRef CGPathCreateCopyBySymmetricDifferenceOfPath(CGPathRef path, CGPathRef _Nullable maskPath, bool evenOddFillRule);
CG_EXTERN CGPathRef CGPathCreateCopyOfLineBySubtractingPath(CGPathRef path, CGPathRef _Nullable maskPath, bool evenOddFillRule);
CG_EXTERN CGPathRef CGPathCreateCopyOfLineByIntersectingPath(CGPathRef path, CGPathRef _Nullable maskPath, bool evenOddFillRule);
CG_EXTERN bool CGPathIntersectsPath(CGPathRef path1, CGPathRef path2, bool evenOddFillRule);
CG_EXTERN CGPathRef _Nullable CGPathCreateCopyByStrokingPath(CGPathRef path, const CGAffineTransform *_Nullable transform,
                                                   CGFloat lineWidth, CGLineCap lineCap, CGLineJoin lineJoin,
                                                   CGFloat miterLimit);
CG_EXTERN CGPathRef _Nullable CGPathRetain(CGPathRef _Nullable path);
CG_EXTERN void CGPathRelease(CGPathRef _Nullable path);
CG_EXTERN bool CGPathEqualToPath(CGPathRef _Nullable path1, CGPathRef _Nullable path2);
CG_EXTERN void CGPathMoveToPoint(CGMutablePathRef path, const CGAffineTransform *_Nullable m, CGFloat x, CGFloat y);
CG_EXTERN void CGPathAddLineToPoint(CGMutablePathRef path, const CGAffineTransform *_Nullable m, CGFloat x, CGFloat y);
CG_EXTERN void CGPathAddQuadCurveToPoint(CGMutablePathRef path, const CGAffineTransform *_Nullable m, CGFloat cpx, CGFloat cpy,
                                         CGFloat x, CGFloat y);
CG_EXTERN void CGPathAddCurveToPoint(CGMutablePathRef path, const CGAffineTransform *_Nullable m, CGFloat cp1x, CGFloat cp1y,
                                     CGFloat cp2x, CGFloat cp2y, CGFloat x, CGFloat y);
CG_EXTERN void CGPathCloseSubpath(CGMutablePathRef path) CF_SWIFT_NAME(CGMutablePath.closeSubpath(self:));
CG_EXTERN void CGPathAddRect(CGMutablePathRef path, const CGAffineTransform *_Nullable m, CGRect rect);
CG_EXTERN void CGPathAddRects(CGMutablePathRef path, const CGAffineTransform *_Nullable m, const CGRect *_Nullable rects, size_t count);
CG_EXTERN void CGPathAddRoundedRect(CGMutablePathRef path, const CGAffineTransform *_Nullable transform, CGRect rect,
                                    CGFloat cornerWidth, CGFloat cornerHeight);
CG_EXTERN void CGPathAddLines(CGMutablePathRef path, const CGAffineTransform *_Nullable m, const CGPoint *_Nullable points, size_t count);
CG_EXTERN void CGPathAddEllipseInRect(CGMutablePathRef path, const CGAffineTransform *_Nullable m, CGRect rect);
CG_EXTERN void CGPathAddArc(CGMutablePathRef path, const CGAffineTransform *_Nullable m, CGFloat x, CGFloat y, CGFloat radius,
                            CGFloat startAngle, CGFloat endAngle, bool clockwise);
CG_EXTERN void CGPathAddRelativeArc(CGMutablePathRef path, const CGAffineTransform *_Nullable m, CGFloat x, CGFloat y,
                                    CGFloat radius, CGFloat startAngle, CGFloat delta);
CG_EXTERN void CGPathAddArcToPoint(CGMutablePathRef path, const CGAffineTransform *_Nullable m, CGFloat x1, CGFloat y1,
                                   CGFloat x2, CGFloat y2, CGFloat radius);
CG_EXTERN void CGPathAddPath(CGMutablePathRef path1, const CGAffineTransform *_Nullable m, CGPathRef path2);
CG_EXTERN bool CGPathIsEmpty(CGPathRef path);
CG_EXTERN bool CGPathIsRect(CGPathRef path, CGRect *_Nullable rect) CF_SWIFT_NAME(CGPath.isRect(self:_:));
CG_EXTERN CGPoint CGPathGetCurrentPoint(CGPathRef path) CF_SWIFT_NAME(getter:CGPath.currentPoint(self:));
CG_EXTERN CGRect CGPathGetBoundingBox(CGPathRef path) CF_SWIFT_NAME(getter:CGPath.boundingBox(self:));      // of the control points
CG_EXTERN CGRect CGPathGetPathBoundingBox(CGPathRef path);  // of the curves themselves
CG_EXTERN bool CGPathContainsPoint(CGPathRef path, const CGAffineTransform *_Nullable m, CGPoint point, bool eoFill);
CG_EXTERN void CGPathApply(CGPathRef path, void *_Nullable info, CGPathApplierFunction _Nullable function)
    CF_SWIFT_NAME(CGPath.apply(self:info:function:));
#ifdef __BLOCKS__
CG_EXTERN void CGPathApplyWithBlock(CGPathRef path, CGPathApplyBlock CF_NOESCAPE block) CF_SWIFT_NAME(CGPath.applyWithBlock(self:_:));
#endif
CG_END_AUDITED
#endif
