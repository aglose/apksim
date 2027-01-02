#import <UIKit/UIKit.h>

/// A pie that draws itself for every step of its own animatable property.
@interface DLRingLayer : CALayer
@property (nonatomic) CGFloat progress;
@property (nonatomic, strong) UIColor *color;
@end

@interface DLRingView : UIView
@property (nonatomic) CGFloat progress; // animates by itself
@end
