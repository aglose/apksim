// What our overlay of UIKit needs to have Swift's traits (overlays/UIKit/Traits.swift.gyb): by name, and as objects. No app imports it.
#pragma once
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface UITraitCollection (ApxByName)
- (nullable id)_apxValueOf:(NSString *)identifier;            // a number, a string or what an app has set; nil: not specified
- (void)_apxSet:(nullable id)value of:(NSString *)identifier;  // of one that may be changed; NSNull is a nil that was set
- (UITraitCollection *)_apxMutable;                            // a copy that may be changed until it is handed out
- (NSArray<NSString *> *)_apxChangesFrom:(nullable UITraitCollection *)other;
- (void)_apxTake:(UITraitCollection *)other;  // all of that one's in place of its own
@end
/// What a trait of an app is without a value, and whether colors depend on it.
UIKIT_EXTERN void ApxTraitDefine(NSString *identifier, id _Nullable value, BOOL affectsColor);
@protocol ApxTraitObservable
- (id<UITraitChangeRegistration>)_apxRegisterForTraits:(NSArray<NSString *> *)traits
                                               handler:(nullable UITraitChangeHandler)handler
                                                target:(nullable id)target
                                                action:(nullable SEL)action;
- (void)unregisterForTraitChanges:(id<UITraitChangeRegistration>)registration;
@end
NS_ASSUME_NONNULL_END
