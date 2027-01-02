#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// The two screens a photo flies between.
@protocol GAZoomTransitionEnd <NSObject>
- (CGRect)zoomTransitionFrameInView:(UIView *)view;  // CGRectNull: fade instead
- (nullable UIImage *)zoomTransitionImage;
- (void)setZoomTransitionImageHidden:(BOOL)hidden;
@end

@interface GAZoomTransition : NSObject <UIViewControllerAnimatedTransitioning>
- (instancetype)initWithOperation:(UINavigationControllerOperation)operation;
@end

@interface GANavigationDelegate : NSObject <UINavigationControllerDelegate>
@end

NS_ASSUME_NONNULL_END
