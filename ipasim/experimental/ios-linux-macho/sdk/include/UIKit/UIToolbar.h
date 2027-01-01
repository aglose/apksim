#ifndef APX_UITOOLBAR_H
#define APX_UITOOLBAR_H
#import <UIKit/UIBarAppearance.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@protocol UIToolbarDelegate <UIBarPositioningDelegate>
@end
NS_SWIFT_UI_ACTOR
@interface UIToolbar : UIView <UIBarPositioning>
@property (nonatomic) UIBarStyle barStyle;
@property(nonatomic, copy, nullable) NSArray<UIBarButtonItem *> *items;
@property (nonatomic, getter=isTranslucent) BOOL translucent;
- (void)setItems:(NSArray<UIBarButtonItem *> *_Nullable)items animated:(BOOL)animated;
@property(nonatomic, strong, null_resettable) UIColor *tintColor;
@property(nonatomic, strong, nullable) UIColor *barTintColor;
- (void)setBackgroundImage:(nullable UIImage *)image forToolbarPosition:(UIBarPosition)position barMetrics:(UIBarMetrics)barMetrics;
- (nullable UIImage *)backgroundImageForToolbarPosition:(UIBarPosition)position barMetrics:(UIBarMetrics)barMetrics;
- (void)setShadowImage:(nullable UIImage *)image forToolbarPosition:(UIBarPosition)position;
- (nullable UIImage *)shadowImageForToolbarPosition:(UIBarPosition)position;
@property (nonatomic, weak, nullable) id<UIToolbarDelegate> delegate;
@property (nonatomic, copy) UIToolbarAppearance *standardAppearance;
@property(nonatomic, copy, nullable) UIToolbarAppearance *compactAppearance;
@property(nonatomic, copy, nullable) UIToolbarAppearance *scrollEdgeAppearance;
@end
NS_ASSUME_NONNULL_END
#endif
