#ifndef CGGEOMETRY_H
#define CGGEOMETRY_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGBase.h>
typedef struct CG_BOXABLE CGPoint { CGFloat x, y; } CGPoint;
typedef struct CG_BOXABLE CGSize { CGFloat width, height; } CGSize;
typedef struct CG_BOXABLE CGVector { CGFloat dx, dy; } CGVector;
typedef struct CG_BOXABLE CGRect { CGPoint origin; CGSize size; } CGRect;
typedef struct CG_BOXABLE CGAffineTransform { CGFloat a, b, c, d, tx, ty; } CGAffineTransform;
typedef CF_ENUM(uint32_t, CGRectEdge) { CGRectMinXEdge, CGRectMinYEdge, CGRectMaxXEdge, CGRectMaxYEdge };
#define CGVECTOR_DEFINED 1
CG_EXTERN const CGPoint CGPointZero;
CG_EXTERN const CGSize CGSizeZero;
CG_EXTERN const CGRect CGRectZero;
CG_EXTERN const CGRect CGRectNull CF_SWIFT_NAME(CGRect.null);
CG_EXTERN const CGRect CGRectInfinite CF_SWIFT_NAME(CGRect.infinite);
CG_INLINE CGPoint CGPointMake(CGFloat x, CGFloat y) { CGPoint p = {x, y}; return p; }
CG_INLINE CGSize CGSizeMake(CGFloat w, CGFloat h) { CGSize s = {w, h}; return s; }
CG_INLINE CGVector CGVectorMake(CGFloat dx, CGFloat dy) { CGVector v = {dx, dy}; return v; }
CG_INLINE CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { CGRect r = {{x, y}, {w, h}}; return r; }
CG_INLINE bool CGPointEqualToPoint(CGPoint a, CGPoint b) { return a.x == b.x && a.y == b.y; }
CG_INLINE bool CGSizeEqualToSize(CGSize a, CGSize b) { return a.width == b.width && a.height == b.height; }
CG_EXTERN CGFloat CGRectGetMinX(CGRect) CF_SWIFT_NAME(getter:CGRect.minX(self:));
CG_EXTERN CGFloat CGRectGetMidX(CGRect) CF_SWIFT_NAME(getter:CGRect.midX(self:));
CG_EXTERN CGFloat CGRectGetMaxX(CGRect) CF_SWIFT_NAME(getter:CGRect.maxX(self:));
CG_EXTERN CGFloat CGRectGetMinY(CGRect) CF_SWIFT_NAME(getter:CGRect.minY(self:));
CG_EXTERN CGFloat CGRectGetMidY(CGRect) CF_SWIFT_NAME(getter:CGRect.midY(self:));
CG_EXTERN CGFloat CGRectGetMaxY(CGRect) CF_SWIFT_NAME(getter:CGRect.maxY(self:));
CG_EXTERN CGFloat CGRectGetWidth(CGRect) CF_SWIFT_NAME(getter:CGRect.width(self:));
CG_EXTERN CGFloat CGRectGetHeight(CGRect) CF_SWIFT_NAME(getter:CGRect.height(self:));
CG_EXTERN bool CGRectEqualToRect(CGRect, CGRect);
CG_EXTERN bool CGRectIsEmpty(CGRect);
CG_EXTERN bool CGRectIsNull(CGRect);
CG_EXTERN bool CGRectIsInfinite(CGRect);
CG_EXTERN bool CGRectContainsPoint(CGRect, CGPoint);
CG_EXTERN bool CGRectContainsRect(CGRect, CGRect);
CG_EXTERN bool CGRectIntersectsRect(CGRect, CGRect);
CG_EXTERN CGRect CGRectStandardize(CGRect);
CG_EXTERN CGRect CGRectIntegral(CGRect);
CG_EXTERN CGRect CGRectInset(CGRect, CGFloat dx, CGFloat dy);
CG_EXTERN CGRect CGRectOffset(CGRect, CGFloat dx, CGFloat dy);
CG_EXTERN CGRect CGRectUnion(CGRect, CGRect);
CG_EXTERN CGRect CGRectIntersection(CGRect, CGRect);
CG_BEGIN_AUDITED
CG_EXTERN void CGRectDivide(CGRect, CGRect *slice, CGRect *remainder, CGFloat amount, CGRectEdge);
CG_EXTERN CFDictionaryRef CGPointCreateDictionaryRepresentation(CGPoint) CF_RETURNS_RETAINED;
CG_EXTERN CFDictionaryRef CGSizeCreateDictionaryRepresentation(CGSize) CF_RETURNS_RETAINED;
CG_EXTERN CFDictionaryRef CGRectCreateDictionaryRepresentation(CGRect) CF_RETURNS_RETAINED;
CG_EXTERN bool CGPointMakeWithDictionaryRepresentation(CFDictionaryRef, CGPoint *);
CG_EXTERN bool CGSizeMakeWithDictionaryRepresentation(CFDictionaryRef, CGSize *);
CG_EXTERN bool CGRectMakeWithDictionaryRepresentation(CFDictionaryRef, CGRect *);
CG_END_AUDITED
#endif
