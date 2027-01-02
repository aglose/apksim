// What is told of changes of the traits, and what sets traits of its own for itself and what is in it: views, controllers, presentation
// controllers and window scenes.
#import "UIKitCore_Private.h"
#import "UITraits_Private.h"
#import <objc/message.h>
#import <objc/runtime.h>

@interface UIView (ApxRare)
- (id)_apxRare:(NSString *)key;
- (void)_apxSetRare:(id)value for:(NSString *)key;
@end
// ---- Where each keeps them ----
static id kept(id owner, NSString *key, const void *slot) {
  return [owner isKindOfClass:[UIView class]] ? [owner _apxRare:key] : objc_getAssociatedObject(owner, slot);
}
static void keep(id owner, NSString *key, const void *slot, id value) {
  if ([owner isKindOfClass:[UIView class]]) [owner _apxSetRare:value for:key];
  else objc_setAssociatedObject(owner, slot, value, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static const char kRegistrations, kOverrides;

// ---- Registrations ----
@interface ApxTraitRegistration : NSObject <UITraitChangeRegistration> {
 @package
  NSArray<NSString *> *_traits;
  UITraitChangeHandler _handler;
  __weak id _target;
  SEL _action;
  UITraitCollection *_heard;  // while changes are told: those that it knows of, when one of them makes another
}
@end
@implementation ApxTraitRegistration
- (id)copyWithZone:(NSZone *)zone {
  return self;
}
@end

static id<UITraitChangeRegistration> observe(id owner, NSArray<NSString *> *traits, UITraitChangeHandler handler, id target, SEL action) {
  ApxTraitRegistration *r = [ApxTraitRegistration new];
  r->_traits = [traits copy];
  r->_handler = [handler copy];
  r->_target = target;
  r->_action = action;
  NSMutableArray *all = kept(owner, @"traits", &kRegistrations);
  if (!all) keep(owner, @"traits", &kRegistrations, all = [NSMutableArray array]);
  [all addObject:r];
  return r;
}
void ApxTellTraits(id owner, UITraitCollection *before, UITraitCollection *now, BOOL (^over)(void)) {
  NSMutableArray<ApxTraitRegistration *> *live = kept(owner, @"traits", &kRegistrations);
  NSArray<ApxTraitRegistration *> *all = [live copy];
  for (ApxTraitRegistration *r in all)
    if (!r->_heard) r->_heard = before;
  for (ApxTraitRegistration *r in all) {
    if ([live indexOfObjectIdenticalTo:r] == NSNotFound) continue;  // one before it has taken it off
    UITraitCollection *was = r->_heard;
    r->_heard = now;
    BOOL changed = NO;
    for (NSString *t in r->_traits)
      if ((changed = [now _apxDiffers:was in:t])) break;
    if (!changed) continue;
    id target = r->_target;
    if (r->_handler) r->_handler(owner, was);
    else if (target) ((void (*)(id, SEL, id, id))objc_msgSend)(target, r->_action, owner, was);  // it may take fewer
    if (over()) return;  // it made another change, of which all have been told by now
  }
  for (ApxTraitRegistration *r in all) r->_heard = nil;
}
BOOL ApxTellOwner(id<UITraitEnvironment> owner, UITraitCollection *__strong *told, UITraitCollection *before, UITraitCollection *now) {
  UITraitCollection *was = *told ?: before;
  *told = now;
  if (was == now || [was isEqual:now]) return NO;
  UITraitCollection *current = ApxSwapTraits(now);
  [owner traitCollectionDidChange:was];
  if (*told == now) ApxTellTraits(owner, was, now, ^{ return (BOOL)(*told != now); });
  ApxSwapTraits(current);
  return YES;
}
void ApxTellScene(UIWindowScene *scene, UITraitCollection *was) {
  UITraitCollection *now = scene.traitCollection;
  if ([was isEqual:now]) return;
  [scene traitCollectionDidChange:was];
  ApxTellTraits(scene, was, now, ^{ return (BOOL)![scene.traitCollection isEqual:now]; });
}

// ---- Overrides ----
UITraitCollection *ApxMergedTraits(UITraitCollection *outer, UITraitCollection *inner) {
  return !outer ? inner : !inner ? outer : [UITraitCollection traitCollectionWithTraitsFromCollections:@[ outer, inner ]];
}
static void changed(id owner, UITraitCollection *before) {
  UIView *top = nil;
  if ([owner isKindOfClass:[UIView class]]) top = owner;
  else if ([owner isKindOfClass:[UIViewController class]]) top = [owner viewIfLoaded];
  else if ([owner isKindOfClass:[UIPresentationController class]]) top = [owner presentedViewController].viewIfLoaded;
  else {
    UITraitCollection *was = ApxMergedTraits(ApxMainTraits(), before);
    ApxTellScene(owner, was);
    for (UIWindow *w in [ApxWindows copy])
      if (w.windowScene == owner) [w _apxTraitsChanged:was];
  }
  [top _apxTraitsChanged:ApxMainTraits()];
  ApxCASetDirty();
}
// UNDOCUMENTED: that a trait which is set to "unspecified" is not overridden any more, and that this shows at once, as with
// `overrideUserInterfaceStyle`, not with the next frame.
@interface ApxTraitOverrides : UITraitCollection <UITraitOverrides> {
 @package
  __weak id _owner;
  UITraitCollection *_said;  // the same, which nobody changes; nil without any
}
@end
@implementation ApxTraitOverrides
- (void)_apxChanged {
  UITraitCollection *before = _said, *now = [self _apxMutable];
  if ([now isEqual:[UITraitCollection new]]) now = nil;
  if (before == now || [before isEqual:now]) return;
  _said = now;
  apx_vc_overrides_traits = YES;
  id owner = _owner;
  if (owner) changed(owner, before);
}
- (id)copyWithZone:(NSZone *)zone {
  return [self _apxMutable];
}
- (BOOL)containsTrait:(UITrait)trait {
  return [self _apxValueOf:ApxTraitIdentifier(trait)] != nil;
}
- (void)removeTrait:(UITrait)trait {
  [self _apxSet:nil of:ApxTraitIdentifier(trait)];
}
@end
UITraitCollection *ApxOverridesOf(id owner) {
  ApxTraitOverrides *o = owner ? kept(owner, @"overrides", &kOverrides) : nil;
  return o ? o->_said : nil;
}
static id<UITraitOverrides> overrides(id owner) {
  ApxTraitOverrides *o = kept(owner, @"overrides", &kOverrides);
  if (!o) {
    o = [ApxTraitOverrides new];
    o->_owner = owner;
    keep(owner, @"overrides", &kOverrides, o);
  }
  return o;
}

#define TELLS(name)                                                                                              \
  @interface name (ApxTraits) <ApxTraitObservable>                                                               \
  @end                                                                                                           \
  @implementation name (ApxTraits)                                                                               \
  -(id<UITraitChangeRegistration>)_apxRegisterForTraits : (NSArray<NSString *> *)traits handler                  \
      : (UITraitChangeHandler)handler target : (id)target action : (SEL)action {                                 \
    return observe(self, traits, handler, target, action);                                                       \
  }                                                                                                              \
  @end
#define OBSERVABLE                                                                                               \
  -(id<UITraitChangeRegistration>)registerForTraitChanges : (NSArray<UITrait> *)traits withHandler               \
      : (UITraitChangeHandler)handler {                                                                          \
    return observe(self, ApxTraitIdentifiers(traits), handler, nil, NULL);                                       \
  }                                                                                                              \
  -(id<UITraitChangeRegistration>)registerForTraitChanges : (NSArray<UITrait> *)traits withTarget                \
      : (id)target action : (SEL)action {                                                                        \
    return observe(self, ApxTraitIdentifiers(traits), nil, target, action);                                      \
  }                                                                                                              \
  -(id<UITraitChangeRegistration>)registerForTraitChanges : (NSArray<UITrait> *)traits withAction : (SEL)action { \
    return observe(self, ApxTraitIdentifiers(traits), nil, self, action);                                        \
  }                                                                                                              \
  -(void)unregisterForTraitChanges : (id<UITraitChangeRegistration>)registration {                               \
    [(NSMutableArray *)kept(self, @"traits", &kRegistrations) removeObjectIdenticalTo:registration];             \
  }                                                                                                              \
  -(id<UITraitOverrides>)traitOverrides {                                                                        \
    return overrides(self);                                                                                      \
  }
TELLS(UIView)
@implementation UIView (UITraitChangeObservable)
OBSERVABLE
@end
TELLS(UIViewController)
@implementation UIViewController (UITraitChangeObservable)
OBSERVABLE
@end
TELLS(UIPresentationController)
@implementation UIPresentationController (UITraitChangeObservable)
OBSERVABLE
@end
TELLS(UIWindowScene)
@implementation UIWindowScene (UITraitChangeObservable)
OBSERVABLE
@end

@implementation UIView (UpdateTraits)
- (void)updateTraitsIfNeeded {
  [self _apxTraitsChanged:ApxMainTraits()];
}
@end
@implementation UIViewController (UpdateTraits)
- (void)updateTraitsIfNeeded {
  [self.viewIfLoaded _apxTraitsChanged:ApxMainTraits()];
}
@end
