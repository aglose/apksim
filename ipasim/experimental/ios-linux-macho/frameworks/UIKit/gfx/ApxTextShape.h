// The free stretches that a shape leaves a line of text: for Core Text's frames in a path that is no rectangle, and for
// NSTextContainer.exclusionPaths.
#import <CoreGraphics/CoreGraphics.h>
#import "ApxTextLayout.h"
@interface ApxTextShape : NSObject
// Text stays inside of the path (hole: outside of it), at least margin away from its outline. map goes from the path's
// coordinates to the layout's, which have y down.
- (void)addPath:(CGPathRef)path map:(CGAffineTransform)map evenOdd:(BOOL)evenOdd hole:(BOOL)hole margin:(CGSize)margin;
// For a layout of this width.
- (ApxTextSpans)spansInWidth:(CGFloat)width;
@end
