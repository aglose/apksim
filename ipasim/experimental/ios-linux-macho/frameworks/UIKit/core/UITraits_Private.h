// The traits by name: those of the system, and those that an app defines.
#ifndef UITRAITS_PRIVATE_H
#define UITRAITS_PRIVATE_H
#import <ApxTraits.h>
#import <UIKit/UIKit.h>
NSString *ApxTraitIdentifier(UITrait trait);
NSArray<NSString *> *ApxTraitIdentifiers(NSArray<UITrait> *traits);  // of a list, in its order
int ApxTraitBitForIdentifier(NSString *identifier);                   // 0..13 for built-in traits, -1 for custom
NSString *ApxTraitIdentifierForBit(int bit);
@interface UITraitCollection (ApxValues)
- (BOOL)_apxDiffers:(UITraitCollection *)other in:(NSString *)identifier;
- (void)_apxChanged;                 // after each trait that is set
@end
// Those who asked for one that differs. `over`: that a callback has made another change, which was told by then.
void ApxTellTraits(id owner, UITraitCollection *before, UITraitCollection *now, BOOL (^over)(void));
// traitCollectionDidChange: and the registrations, if they are not as in *told (nil: `before`), which are what it knows from now on.
BOOL ApxTellOwner(id<UITraitEnvironment> owner, UITraitCollection *__strong *told, UITraitCollection *before, UITraitCollection *now);
void ApxTellScene(UIWindowScene *scene, UITraitCollection *was);
UITraitCollection *ApxOverridesOf(id owner);  // what it sets for itself and what is in it, or nil
UITraitCollection *ApxMergedTraits(UITraitCollection *outer, UITraitCollection *inner);  // nil: nothing
#endif
