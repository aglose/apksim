#ifndef CGBASE_H
#define CGBASE_H
#include <CoreFoundation/CFBase.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef double CGFloat;
#define CGFLOAT_TYPE double
#define CGFLOAT_IS_DOUBLE 1
#define CGFLOAT_DEFINED 1
#define CGFLOAT_MIN 2.2250738585072014e-308
#define CGFLOAT_MAX 1.7976931348623157e+308
#define CGFLOAT_EPSILON 2.2204460492503131e-16
#ifdef __cplusplus
#define CG_EXTERN extern "C"
#else
#define CG_EXTERN extern
#endif
#define CG_INLINE static inline
// @(aRect) makes an NSValue.
#ifdef __OBJC__
#define CG_BOXABLE __attribute__((objc_boxable))
#else
#define CG_BOXABLE
#endif
#define CG_AVAILABLE_STARTING(...)
#define cg_nullable _Nullable
#define cg_nonnull _Nonnull
#define cg_null_unspecified _Null_unspecified
// Functions declared between these two follow the Create/Copy/Get naming rule, so ARC lets their results be cast to
// object types without __bridge, as with Apple's audited headers. What may be NULL says so.
#define CG_BEGIN_AUDITED _Pragma("clang arc_cf_code_audited begin") _Pragma("clang assume_nonnull begin")
#define CG_END_AUDITED _Pragma("clang assume_nonnull end") _Pragma("clang arc_cf_code_audited end")
typedef struct CGColor *CGColorRef;
typedef struct CGColorSpace *CGColorSpaceRef;
typedef struct CGContext *CGContextRef;
typedef struct CGDataConsumer *CGDataConsumerRef;
typedef struct CGDataProvider *CGDataProviderRef;
typedef struct CGFont *CGFontRef;
typedef struct CGFunction *CGFunctionRef;
typedef struct CGGradient *CGGradientRef;
typedef struct CGImage *CGImageRef;
typedef struct CGLayer *CGLayerRef;
typedef struct CGPath *CGMutablePathRef;
typedef const struct CGPath *CGPathRef;
typedef struct CGPattern *CGPatternRef;
typedef struct CGShading *CGShadingRef;
#endif
