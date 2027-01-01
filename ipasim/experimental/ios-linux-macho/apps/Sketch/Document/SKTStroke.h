#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// One line drawn with one finger. Immutable once it is in a document.
@interface SKTStroke : NSObject <NSSecureCoding>

@property (nonatomic, readonly) UIColor *color;
@property (nonatomic, readonly) CGFloat width;
@property (nonatomic, readonly) NSUInteger pointCount;
/// Smoothed; cached until the next point is added.
@property (nonatomic, readonly) UIBezierPath *path;
/// What the stroke covers, its width included.
@property (nonatomic, readonly) CGRect bounds;

- (instancetype)initWithColor:(UIColor *)color width:(CGFloat)width NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// The part of the screen that has to be drawn again.
- (CGRect)addPoint:(CGPoint)point;
- (void)draw;

@end

@interface UIBezierPath (SKTSmoothing)

/// Runs through the middles of the points with the points themselves as control points.
+ (instancetype)skt_smoothPathWithPoints:(const CGPoint *)points count:(NSUInteger)count;

@end

NS_ASSUME_NONNULL_END
