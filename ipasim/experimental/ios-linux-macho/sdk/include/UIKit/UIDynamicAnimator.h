#ifndef APX_UIDYNAMICANIMATOR_H
#define APX_UIDYNAMICANIMATOR_H
#import <UIKit/UICollectionViewLayout.h>
#import <UIKit/UIDynamicBehavior.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UIDynamicAnimator;
NS_SWIFT_UI_ACTOR
@protocol UIDynamicAnimatorDelegate <NSObject>
@optional
- (void)dynamicAnimatorWillResume:(UIDynamicAnimator *)animator;
- (void)dynamicAnimatorDidPause:(UIDynamicAnimator *)animator;
@end
NS_SWIFT_UI_ACTOR
@interface UIDynamicAnimator : NSObject
- (instancetype)initWithReferenceView:(UIView *)view NS_DESIGNATED_INITIALIZER;
- (void)addBehavior:(UIDynamicBehavior *)behavior;
- (void)removeBehavior:(UIDynamicBehavior *)behavior;
- (void)removeAllBehaviors;
@property(nonatomic, readonly, nullable) UIView *referenceView;
@property(nonatomic, readonly, copy) NSArray<__kindof UIDynamicBehavior *> *behaviors;
- (NSArray<id<UIDynamicItem>> *)itemsInRect:(CGRect)rect;
- (void)updateItemUsingCurrentState:(id<UIDynamicItem>)item;
@property(nonatomic, readonly, getter=isRunning) BOOL running;
@property(nonatomic, readonly) NSTimeInterval elapsedTime;
@property(nonatomic, weak, nullable) id<UIDynamicAnimatorDelegate> delegate;
@end
@interface UIDynamicAnimator (UICollectionViewAdditions)
- (instancetype)initWithCollectionViewLayout:(UICollectionViewLayout *)layout;
- (nullable UICollectionViewLayoutAttributes *)layoutAttributesForCellAtIndexPath:(NSIndexPath *)indexPath;
- (nullable UICollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind
                                                                     atIndexPath:(NSIndexPath *)indexPath;
- (nullable UICollectionViewLayoutAttributes *)layoutAttributesForDecorationViewOfKind:(NSString *)decorationViewKind
                                                                  atIndexPath:(NSIndexPath *)indexPath;
@end
@interface UIView (UIDynamics) <UIDynamicItem>
@end
@interface UICollectionViewLayoutAttributes (UIDynamics) <UIDynamicItem>
@end
NS_ASSUME_NONNULL_END
#endif
