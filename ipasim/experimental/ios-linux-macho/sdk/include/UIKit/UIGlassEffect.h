#ifndef APX_UIGLASSEFFECT_H
#define APX_UIGLASSEFFECT_H
#import <UIKit/UIVisualEffectView.h>
#import <UIKit/UIScrollView.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIGlassEffectStyle) { UIGlassEffectStyleRegular, UIGlassEffectStyleClear } NS_SWIFT_NAME(UIGlassEffect.Style);
NS_SWIFT_UI_ACTOR
@interface UIGlassEffect : UIVisualEffect
+ (UIGlassEffect *)effectWithStyle:(UIGlassEffectStyle)style;
@property (nonatomic, getter=isInteractive) BOOL interactive;
@property (nonatomic, copy, nullable) UIColor *tintColor;
@end
NS_SWIFT_UI_ACTOR
@interface UIGlassContainerEffect : UIVisualEffect
@property (nonatomic) CGFloat spacing;
@end
NS_SWIFT_UI_ACTOR
@interface UIColorEffect : UIVisualEffect
+ (instancetype)effectWithColor:(nullable UIColor *)color;
@end
NS_SWIFT_UI_ACTOR
@interface UIBackgroundExtensionView : UIView
@property (nonatomic, strong, nullable) UIView *contentView;
@property (nonatomic, assign) BOOL automaticallyPlacesContentView;
@end
NS_SWIFT_UI_ACTOR
@interface UIScrollEdgeElementContainerInteraction : NSObject <UIInteraction>
@property (nonatomic, weak, nullable) UIScrollView *scrollView;
@property (nonatomic) UIRectEdge edge;
@end
NS_ASSUME_NONNULL_END
#endif
