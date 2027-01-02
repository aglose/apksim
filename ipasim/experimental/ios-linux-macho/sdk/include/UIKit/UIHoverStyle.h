#ifndef APX_UIHOVERSTYLE_H
#define APX_UIHOVERSTYLE_H
#import <QuartzCore/CALayer.h>
#import <UIKit/UIShape.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
NS_REFINED_FOR_SWIFT
@protocol UIHoverEffect <NSObject, NSCopying>
@end
NS_REFINED_FOR_SWIFT
@interface UIHoverAutomaticEffect : NSObject <UIHoverEffect>
+ (instancetype)effect;
@end
NS_REFINED_FOR_SWIFT
@interface UIHoverHighlightEffect : NSObject <UIHoverEffect>
+ (instancetype)effect;
@end
NS_REFINED_FOR_SWIFT
@interface UIHoverLiftEffect : NSObject <UIHoverEffect>
+ (instancetype)effect;
@end
NS_SWIFT_UI_ACTOR
@interface UIHoverStyle : NSObject <NSCopying>
+ (instancetype)styleWithEffect:(id<UIHoverEffect>)effect shape:(nullable UIShape *)shape NS_REFINED_FOR_SWIFT;
+ (instancetype)styleWithShape:(nullable UIShape *)shape NS_REFINED_FOR_SWIFT;
+ (instancetype)automaticStyle NS_REFINED_FOR_SWIFT;
@property (nonatomic, strong) id<UIHoverEffect> effect NS_REFINED_FOR_SWIFT;
@property (nonatomic, strong, nullable) UIShape *shape NS_REFINED_FOR_SWIFT;
@property (nonatomic, getter=isEnabled) BOOL enabled;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface UIView (UIHoverStyle)
@property (nonatomic, copy, nullable) UIHoverStyle *hoverStyle;
@end
NS_SWIFT_UI_ACTOR
@interface UIHoverEffectLayer : CALayer
- (instancetype)initWithContainerView:(UIView *)containerView style:(nullable UIHoverStyle *)style;
@property (nonatomic, weak, nullable) UIView *containerView;
@property (nonatomic, copy, null_resettable) UIHoverStyle *hoverStyle;
@end
NS_ASSUME_NONNULL_END
#endif
