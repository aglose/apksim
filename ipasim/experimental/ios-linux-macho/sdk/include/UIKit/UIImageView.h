#ifndef APX_UIIMAGEVIEW_H
#define APX_UIIMAGEVIEW_H
#import <UIKit/UIView.h>
#import <UIKit/UIImage.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIImageView : UIView
- (instancetype)initWithImage:(nullable UIImage *)image;
- (instancetype)initWithImage:(nullable UIImage *)image highlightedImage:(nullable UIImage *)highlightedImage;
@property(nonatomic, strong, nullable) UIImage *image;
@property(nonatomic, strong, nullable) UIImage *highlightedImage;
@property(nonatomic, strong, nullable) UIImageSymbolConfiguration *preferredSymbolConfiguration;
@property (nonatomic, getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
@property(nonatomic, copy, nullable) NSArray<UIImage *> *animationImages;
@property(nonatomic, copy, nullable) NSArray<UIImage *> *highlightedAnimationImages;
@property (nonatomic) NSTimeInterval animationDuration;
@property (nonatomic) NSInteger animationRepeatCount;
@property(nonatomic, strong, null_resettable) UIColor *tintColor;
- (void)startAnimating;
- (void)stopAnimating;
@property (nonatomic, readonly, getter=isAnimating) BOOL animating;
@property (nonatomic) BOOL adjustsImageSizeForAccessibilityContentSizeCategory;
/// Called when the view has another image or comes into a window: what lights up an image's layers begins again.
@property(nullable, nonatomic, copy) void (^_apxImageChanged)(void);
@end
NS_ASSUME_NONNULL_END
#endif
