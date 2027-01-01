#ifndef APX_UISYMBOLCONTENTTRANSITION_H
#define APX_UISYMBOLCONTENTTRANSITION_H
#import <UIKit/UIBarItem.h>
NS_ASSUME_NONNULL_BEGIN
/// How one symbol gives way to the next in a button or a bar item. The effects are Swift's (overlays/Symbols), and so is what makes one:
/// overlays/UIKit/SymbolEffects.swift. The classes of Objective-C for them are in NSSymbolEffect.h.
NS_SWIFT_UI_ACTOR
@interface UISymbolContentTransition : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
/// The new symbol comes from this size; `effect` is kept for Swift.
- (instancetype)initWith_apxStart:(double)start speed:(double)speed effect:(nullable id)effect NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(_apxStart:speed:effect:));
@property(nonatomic, readonly, nullable) id _apxEffect;
@end
@interface UIBarButtonItem (ApxSymbolTransition)
- (void)_apxSetSymbolImage:(UIImage *)image transition:(UISymbolContentTransition *)transition;
@end
NS_ASSUME_NONNULL_END
#endif
