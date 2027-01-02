#ifndef APX_UIPUSHBEHAVIOR_H
#define APX_UIPUSHBEHAVIOR_H
#import <UIKit/UIDynamicBehavior.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIPushBehaviorMode) { UIPushBehaviorModeContinuous, UIPushBehaviorModeInstantaneous }
    NS_SWIFT_NAME(UIPushBehavior.Mode);
NS_SWIFT_UI_ACTOR
@interface UIPushBehavior : UIDynamicBehavior
- (instancetype)initWithItems:(NSArray<id<UIDynamicItem>> *)items
                         mode:(UIPushBehaviorMode)mode NS_DESIGNATED_INITIALIZER;
- (void)addItem:(id<UIDynamicItem>)item;
- (void)removeItem:(id<UIDynamicItem>)item;
@property(nonatomic, readonly, copy) NSArray<id<UIDynamicItem>> *items;
- (UIOffset)targetOffsetFromCenterForItem:(id<UIDynamicItem>)item;
- (void)setTargetOffsetFromCenter:(UIOffset)o forItem:(id<UIDynamicItem>)item;
@property(nonatomic, readonly) UIPushBehaviorMode mode;
@property(nonatomic, readwrite) BOOL active;
@property(readwrite, nonatomic) CGFloat angle;
@property(readwrite, nonatomic) CGFloat magnitude;
@property(readwrite, nonatomic) CGVector pushDirection;
- (void)setAngle:(CGFloat)angle magnitude:(CGFloat)magnitude;
@end
NS_ASSUME_NONNULL_END
#endif
