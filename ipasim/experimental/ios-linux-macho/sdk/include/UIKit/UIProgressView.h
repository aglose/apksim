#ifndef APX_UIPROGRESSVIEW_H
#define APX_UIPROGRESSVIEW_H
#import <UIKit/UIView.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIImage.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIProgressViewStyle) { UIProgressViewStyleDefault, UIProgressViewStyleBar } NS_SWIFT_NAME(UIProgressView.Style);
NS_SWIFT_UI_ACTOR
@interface UIProgressView : UIView <NSCoding>
- (instancetype)initWithProgressViewStyle:(UIProgressViewStyle)style;
@property (nonatomic) UIProgressViewStyle progressViewStyle;
@property (nonatomic) float progress;
@property(nonatomic, strong, nullable) UIColor *progressTintColor;
@property(nonatomic, strong, nullable) UIColor *trackTintColor;
@property(nonatomic, strong, nullable) UIImage *progressImage;
@property(nonatomic, strong, nullable) UIImage *trackImage;
- (void)setProgress:(float)progress animated:(BOOL)animated;
@property(nonatomic, strong, nullable) NSProgress *observedProgress;
@end
NS_ASSUME_NONNULL_END
#endif
