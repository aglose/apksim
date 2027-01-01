#ifndef APX_NSSYMBOLEFFECT_H
#define APX_NSSYMBOLEFFECT_H
#ifndef __swift__  // Swift has values of its own for these (overlays/Symbols)
#import <UIKit/UIImageView.h>
#import <UIKit/UISymbolContentTransition.h>
NS_ASSUME_NONNULL_BEGIN
// How symbols move, for Objective-C: the classes of Symbols.framework, and what UIKit does with them.
@interface NSSymbolEffectOptionsRepeatBehavior : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)behaviorContinuous;
+ (instancetype)behaviorPeriodic;
+ (instancetype)behaviorPeriodicWithCount:(NSInteger)count;
+ (instancetype)behaviorPeriodicWithDelay:(double)delay;
+ (instancetype)behaviorPeriodicWithCount:(NSInteger)count delay:(double)delay;
@end
@interface NSSymbolEffectOptions : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)options;
+ (instancetype)optionsWithRepeating;
- (instancetype)optionsWithRepeating;
+ (instancetype)optionsWithNonRepeating;
- (instancetype)optionsWithNonRepeating;
+ (instancetype)optionsWithRepeatCount:(NSInteger)count;
- (instancetype)optionsWithRepeatCount:(NSInteger)count;
+ (instancetype)optionsWithSpeed:(double)speed;
- (instancetype)optionsWithSpeed:(double)speed;
+ (instancetype)optionsWithRepeatBehavior:(NSSymbolEffectOptionsRepeatBehavior *)behavior;
- (instancetype)optionsWithRepeatBehavior:(NSSymbolEffectOptionsRepeatBehavior *)behavior;
@end

@interface NSSymbolEffect : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface NSSymbolPulseEffect : NSSymbolEffect
+ (instancetype)effect;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
@end
@interface NSSymbolBounceEffect : NSSymbolEffect
+ (instancetype)effect;
+ (instancetype)bounceUpEffect;
+ (instancetype)bounceDownEffect;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
@end
@interface NSSymbolVariableColorEffect : NSSymbolEffect
+ (instancetype)effect;
- (instancetype)effectWithIterative;
- (instancetype)effectWithCumulative;
- (instancetype)effectWithReversing;
- (instancetype)effectWithNonReversing;
- (instancetype)effectWithHideInactiveLayers;
- (instancetype)effectWithDimInactiveLayers;
@end
@interface NSSymbolScaleEffect : NSSymbolEffect
+ (instancetype)effect;
+ (instancetype)scaleUpEffect;
+ (instancetype)scaleDownEffect;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
@end
@interface NSSymbolAppearEffect : NSSymbolEffect
+ (instancetype)effect;
+ (instancetype)appearUpEffect;
+ (instancetype)appearDownEffect;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
@end
@interface NSSymbolDisappearEffect : NSSymbolEffect
+ (instancetype)effect;
+ (instancetype)disappearUpEffect;
+ (instancetype)disappearDownEffect;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
@end
@interface NSSymbolBreatheEffect : NSSymbolEffect
+ (instancetype)effect;
+ (instancetype)breathePulseEffect;
+ (instancetype)breathePlainEffect;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
@end
@interface NSSymbolRotateEffect : NSSymbolEffect
+ (instancetype)effect;
+ (instancetype)rotateClockwiseEffect;
+ (instancetype)rotateCounterClockwiseEffect;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
@end
@interface NSSymbolWiggleEffect : NSSymbolEffect
+ (instancetype)effect;
+ (instancetype)wiggleClockwiseEffect;
+ (instancetype)wiggleCounterClockwiseEffect;
+ (instancetype)wiggleLeftEffect;
+ (instancetype)wiggleRightEffect;
+ (instancetype)wiggleUpEffect;
+ (instancetype)wiggleDownEffect;
+ (instancetype)wiggleForwardEffect;
+ (instancetype)wiggleBackwardEffect;
+ (instancetype)wiggleCustomAngleEffect:(double)angle;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
@end
@interface NSSymbolDrawOnEffect : NSSymbolEffect
+ (instancetype)effect;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
- (instancetype)effectWithIndividually;
@end
@interface NSSymbolDrawOffEffect : NSSymbolEffect
+ (instancetype)effect;
- (instancetype)effectWithByLayer;
- (instancetype)effectWithWholeSymbol;
- (instancetype)effectWithIndividually;
- (instancetype)effectWithReversed;
- (instancetype)effectWithNonReversed;
@end

@interface NSSymbolContentTransition : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface NSSymbolAutomaticContentTransition : NSSymbolContentTransition
+ (instancetype)transition;
@end
@interface NSSymbolMagicReplaceContentTransition : NSSymbolContentTransition
@end
@interface NSSymbolReplaceContentTransition : NSSymbolContentTransition
+ (instancetype)transition;
+ (instancetype)replaceDownUpTransition;
+ (instancetype)replaceUpUpTransition;
+ (instancetype)replaceOffUpTransition;
- (instancetype)transitionWithByLayer;
- (instancetype)transitionWithWholeSymbol;
+ (NSSymbolMagicReplaceContentTransition *)magicTransitionWithFallback:(NSSymbolReplaceContentTransition *)fallback;
@end

@interface UISymbolEffectCompletionContext : NSObject
@property(nonatomic, readonly, getter=isFinished) BOOL finished;
@property(nonatomic, weak, readonly, nullable) id sender;
@property(nonatomic, strong, readonly, nullable) NSSymbolEffect *effect;
@property(nonatomic, strong, readonly, nullable) NSSymbolContentTransition *contentTransition;
@end
typedef void (^UISymbolEffectCompletion)(UISymbolEffectCompletionContext *context);

@interface UIImageView (NSSymbolEffects)
- (void)addSymbolEffect:(NSSymbolEffect *)symbolEffect;
- (void)addSymbolEffect:(NSSymbolEffect *)symbolEffect options:(NSSymbolEffectOptions *)options;
- (void)addSymbolEffect:(NSSymbolEffect *)symbolEffect options:(NSSymbolEffectOptions *)options animated:(BOOL)animated;
- (void)addSymbolEffect:(NSSymbolEffect *)symbolEffect options:(NSSymbolEffectOptions *)options animated:(BOOL)animated completion:(nullable UISymbolEffectCompletion)completionHandler;
- (void)removeSymbolEffectOfType:(NSSymbolEffect *)symbolEffect;
- (void)removeSymbolEffectOfType:(NSSymbolEffect *)symbolEffect options:(NSSymbolEffectOptions *)options;
- (void)removeSymbolEffectOfType:(NSSymbolEffect *)symbolEffect options:(NSSymbolEffectOptions *)options animated:(BOOL)animated;
- (void)removeSymbolEffectOfType:(NSSymbolEffect *)symbolEffect options:(NSSymbolEffectOptions *)options animated:(BOOL)animated completion:(nullable UISymbolEffectCompletion)completionHandler;
- (void)removeAllSymbolEffects;
- (void)removeAllSymbolEffectsWithOptions:(NSSymbolEffectOptions *)options;
- (void)removeAllSymbolEffectsWithOptions:(NSSymbolEffectOptions *)options animated:(BOOL)animated;
- (void)setSymbolImage:(UIImage *)symbolImage withContentTransition:(NSSymbolContentTransition *)transition;
- (void)setSymbolImage:(UIImage *)symbolImage withContentTransition:(NSSymbolContentTransition *)transition options:(NSSymbolEffectOptions *)options;
- (void)setSymbolImage:(UIImage *)symbolImage withContentTransition:(NSSymbolContentTransition *)transition options:(NSSymbolEffectOptions *)options
            completion:(nullable UISymbolEffectCompletion)completionHandler;
@end
@interface UIBarButtonItem (NSSymbolEffects)
- (void)setSymbolImage:(UIImage *)symbolImage withContentTransition:(NSSymbolContentTransition *)transition;
- (void)setSymbolImage:(UIImage *)symbolImage withContentTransition:(NSSymbolContentTransition *)transition options:(NSSymbolEffectOptions *)options;
@end
@interface UISymbolContentTransition (NSSymbolEffects)
+ (instancetype)transitionWithContentTransition:(NSSymbolContentTransition *)contentTransition;
+ (instancetype)transitionWithContentTransition:(NSSymbolContentTransition *)contentTransition options:(NSSymbolEffectOptions *)options;
@property(nonatomic, readonly) NSSymbolContentTransition *contentTransition;
@property(nonatomic, readonly) NSSymbolEffectOptions *options;
@end
NS_ASSUME_NONNULL_END
#endif
#endif
