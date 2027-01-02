#ifndef APX_UIMOTIONEFFECT_H
#define APX_UIMOTIONEFFECT_H
#import <Foundation/Foundation.h>
#import <UIKit/UIGeometry.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIMotionEffect : NSObject <NSCopying>
- (NSDictionary<NSString *, id> *_Nullable)keyPathsAndRelativeValuesForViewerOffset:(UIOffset)viewerOffset;
@end
typedef NS_ENUM(NSInteger, UIInterpolatingMotionEffectType) {
  UIInterpolatingMotionEffectTypeTiltAlongHorizontalAxis, UIInterpolatingMotionEffectTypeTiltAlongVerticalAxis
} NS_SWIFT_NAME(UIInterpolatingMotionEffect.EffectType);
NS_SWIFT_UI_ACTOR
@interface UIInterpolatingMotionEffect : UIMotionEffect
- (instancetype)initWithKeyPath:(NSString *)keyPath type:(UIInterpolatingMotionEffectType)type;
@property(readonly, nonatomic) NSString *keyPath;
@property(readonly, nonatomic) UIInterpolatingMotionEffectType type;
@property(strong, nonatomic, nullable) id minimumRelativeValue;
@property(strong, nonatomic, nullable) id maximumRelativeValue;
@end
NS_SWIFT_UI_ACTOR
@interface UIMotionEffectGroup : UIMotionEffect
@property(copy, nonatomic, nullable) NSArray<__kindof UIMotionEffect *> *motionEffects;
@end
NS_ASSUME_NONNULL_END
#endif
