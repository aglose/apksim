#ifndef CATRANSACTION_H
#define CATRANSACTION_H
#import <Foundation/Foundation.h>
#include <QuartzCore/CABase.h>
NS_ASSUME_NONNULL_BEGIN
@class CAMediaTimingFunction;
@interface CATransaction : NSObject
+ (void)begin;
+ (void)commit;
+ (void)flush;
+ (void)lock;
+ (void)unlock;
+ (CFTimeInterval)animationDuration;
+ (void)setAnimationDuration:(CFTimeInterval)dur;
+ (nullable CAMediaTimingFunction *)animationTimingFunction;
+ (void)setAnimationTimingFunction:(nullable CAMediaTimingFunction *)function;
+ (BOOL)disableActions;
+ (void)setDisableActions:(BOOL)flag;
+ (void (^_Nullable )(void))completionBlock;
+ (void)setCompletionBlock:(void (^_Nullable )(void))block;
+ (nullable id)valueForKey:(NSString *)key;
+ (void)setValue:(nullable id)anObject forKey:(NSString *)key;
@end
CA_EXTERN NSString *const kCATransactionAnimationDuration, *const kCATransactionDisableActions,
    *const kCATransactionAnimationTimingFunction, *const kCATransactionCompletionBlock;
NS_ASSUME_NONNULL_END
#endif
