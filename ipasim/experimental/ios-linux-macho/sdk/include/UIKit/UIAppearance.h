#ifndef APX_UIAPPEARANCE_H
#define APX_UIAPPEARANCE_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
#ifndef UI_APPEARANCE_SELECTOR
#define UI_APPEARANCE_SELECTOR
NS_ASSUME_NONNULL_BEGIN
#endif
@class UITraitCollection;
@protocol UIAppearanceContainer <NSObject>
@end
@protocol UIAppearance <NSObject>
+ (instancetype)appearance;
+ (instancetype)appearanceWhenContainedInInstancesOfClasses:(NSArray<Class<UIAppearanceContainer>> *)containerTypes;
+ (instancetype)appearanceForTraitCollection:(UITraitCollection *)trait;
+ (instancetype)appearanceForTraitCollection:(UITraitCollection *)trait
      whenContainedInInstancesOfClasses:(NSArray<Class<UIAppearanceContainer>> *)containerTypes;
@end
NS_ASSUME_NONNULL_END
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@interface UIView (UIAppearance) <UIAppearance, UIAppearanceContainer>
@end
NS_ASSUME_NONNULL_END
#endif
