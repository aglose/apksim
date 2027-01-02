#pragma once
#import <PencilKit/PencilKit.h>
#import "Foundation/Foundation_Private.h"
#include "Ink.h"

// A control point, or one of the curve between them.
typedef struct { double x, y, time, w, h, opacity, force, azimuth, altitude, second, threshold; } ApxPoint;

@interface PKTool ()
- (instancetype)_initApx;
@end
@interface PKStrokePoint ()
- (instancetype)_initApx:(ApxPoint)p;
- (ApxPoint)_apxPoint;
@end
@interface PKStrokePath ()
- (instancetype)_initApx:(NSData *)points date:(NSDate *)date;
- (const ApxPoint *)_apxPoints;
@end
@interface PKStroke ()
- (PKStroke *)_apxMasked:(UIBezierPath *)mask;
- (BOOL)_apxShows;                                            // something is left of it
- (BOOL)_apxWithin:(const CGPoint *)loop count:(NSUInteger)n;  // half of its line or more is in the loop
- (BOOL)_apxTouches:(const CGPoint *)line count:(NSUInteger)n radius:(double)r;  // the middle of the line comes that near
@end

@interface _ApxRuler : UIView
@property (nonatomic, readonly) CGPoint middle;  // from the corner of what is seen of the canvas
- (void)_apxFit:(CGSize)room;
- (CGPoint)_apxGuide:(CGPoint)p width:(double)width side:(int *)side;  // where a point of a stroke goes, on the canvas
@end

ApxPoint apx_point_at(const ApxPoint *p, NSUInteger n, double u);
// The part of a line from u to v (the points of the curve), where a drawing's points go through `to` into pixels.
void apx_ink_curve(ApxInkMask *m, const ApxPoint *p, NSUInteger n, double u, double v, CGAffineTransform to, const ApxInkLook *look);
ApxInkLook apx_ink_look(PKInkType type, uint32_t seed, CGAffineTransform to);
void apx_ink_color(PKInk *ink, BOOL dark, double rgba[4]);
double apx_ink_opacity(PKInkType type);
// The whole stroke over pixels, with a mask of the same rectangle to work in, which is empty before and after.
void apx_stroke_over(PKStroke *s, uint8_t *bgra, ApxInkMask *m, CGAffineTransform to, BOOL dark);
CGImageRef apx_ink_image(uint8_t *bgra, int w, int h);
