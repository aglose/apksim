#ifndef APX_UIDYNAMICBEHAVIOR_H
#define APX_UIDYNAMICBEHAVIOR_H
#import <UIKit/UIGeometry.h>
#import <UIKit/UIInterface.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class UIBezierPath, UIDynamicAnimator;
typedef NS_ENUM(NSUInteger, UIDynamicItemCollisionBoundsType) {
  UIDynamicItemCollisionBoundsTypeRectangle,
  UIDynamicItemCollisionBoundsTypeEllipse,
  UIDynamicItemCollisionBoundsTypePath
};
NS_SWIFT_UI_ACTOR
@protocol UIDynamicItem <NSObject>
@property(nonatomic, readwrite) CGPoint center;
@property(nonatomic, readonly) CGRect bounds;
@property(nonatomic, readwrite) CGAffineTransform transform;
@optional
@property(nonatomic, readonly) UIDynamicItemCollisionBoundsType collisionBoundsType;
@property(nonatomic, readonly) UIBezierPath *collisionBoundingPath;
@end
NS_SWIFT_UI_ACTOR
@interface UIDynamicItemGroup : NSObject <UIDynamicItem>
- (instancetype)initWithItems:(NSArray<id<UIDynamicItem>> *)items;
@property(nonatomic, readonly, copy) NSArray<id<UIDynamicItem>> *items;
@end
NS_SWIFT_UI_ACTOR
@interface UIDynamicBehavior : NSObject
- (void)addChildBehavior:(UIDynamicBehavior *)behavior;
- (void)removeChildBehavior:(UIDynamicBehavior *)behavior;
@property(nonatomic, readonly, copy) NSArray<__kindof UIDynamicBehavior *> *childBehaviors;
@property(nonatomic, copy) void (^_Nullable action)(void);
- (void)willMoveToAnimator:(nullable UIDynamicAnimator *)dynamicAnimator;
@property(nonatomic, readonly, nullable) UIDynamicAnimator *dynamicAnimator;
@end
NS_ASSUME_NONNULL_END
#endif
