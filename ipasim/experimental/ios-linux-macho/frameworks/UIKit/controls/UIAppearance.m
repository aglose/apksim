// The proxies record what they are sent, and it is sent again to each view of the class once, before it first gets a
// window: general containers first, then the ones that name containers.
#import "Bars_Private.h"
#import <objc/message.h>

@interface ApxAppearanceProxy : NSProxy {
 @public
  Class _kind;
  NSArray<Class> *_containers;
  NSMutableArray<NSInvocation *> *_calls;
}
@end
static NSMutableArray<ApxAppearanceProxy *> *proxies;
static BOOL recorded;  // whether there is anything to apply at all
static char kApplied;

@implementation ApxAppearanceProxy
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel { return [_kind instanceMethodSignatureForSelector:sel]; }
- (void)forwardInvocation:(NSInvocation *)call {
  SEL sel = call.selector;
  if (call.methodSignature.methodReturnLength > 0) {
    // A getter: what was set last with the setter of the same name.
    void *zero = calloc(1, call.methodSignature.methodReturnLength);
    [call setReturnValue:zero];
    free(zero);
    NSString *name = NSStringFromSelector(sel);
    if ([name hasSuffix:@":"]) return;
    NSString *setter =
        [NSString stringWithFormat:@"set%@%@:", [name substringToIndex:1].uppercaseString, [name substringFromIndex:1]];
    for (NSInvocation *old in _calls.reverseObjectEnumerator)
      if ([NSStringFromSelector(old.selector) isEqualToString:setter] &&
          [old.methodSignature getArgumentTypeAtIndex:2][0] == '@' && call.methodSignature.methodReturnType[0] == '@') {
        __unsafe_unretained id value = nil;
        [old getArgument:&value atIndex:2];
        [call setReturnValue:&value];
        return;
      }
    return;
  }
  [call retainArguments];
  // The same setter for the same state replaces the one before.
  NSUInteger n = call.methodSignature.numberOfArguments;
  for (NSUInteger i = 0; i < _calls.count; i++) {
    NSInvocation *old = _calls[i];
    if (old.selector != sel) continue;
    BOOL same = YES;
    for (NSUInteger a = 3; a < n && same; a++) {
      unsigned long long x = 0, y = 0;
      NSUInteger size = 0;
      NSGetSizeAndAlignment([call.methodSignature getArgumentTypeAtIndex:a], &size, NULL);
      if (size > sizeof x) break;
      [call getArgument:&x atIndex:(NSInteger)a];
      [old getArgument:&y atIndex:(NSInteger)a];
      same = x == y;
    }
    if (same) {
      [_calls removeObjectAtIndex:i];
      break;
    }
  }
  [_calls addObject:call];
  recorded = YES;
}
- (BOOL)respondsToSelector:(SEL)sel { return [_kind instancesRespondToSelector:sel]; }
- (NSString *)description { return [NSString stringWithFormat:@"<Appearance proxy for %@>", _kind]; }
@end

static id proxy(Class kind, NSArray<Class> *containers) {
  if (!proxies) proxies = [NSMutableArray array];
  for (ApxAppearanceProxy *p in proxies)
    if (p->_kind == kind && (p->_containers == containers || [p->_containers isEqualToArray:containers])) return p;
  ApxAppearanceProxy *p = [ApxAppearanceProxy alloc];
  p->_kind = kind;
  p->_containers = [containers copy];
  p->_calls = [NSMutableArray array];
  [proxies addObject:p];
  return p;
}

// The first class named is the innermost container.
static BOOL contained(UIView *view, NSArray<Class> *containers) {
  NSUInteger next = 0;
  for (UIResponder *r = view.nextResponder; r && next < containers.count; r = r.nextResponder)
    if ([r isKindOfClass:containers[next]]) next++;
  return next == containers.count;
}

static void apply(id object, UIView *view) {
  if (objc_getAssociatedObject(object, &kApplied)) return;
  objc_setAssociatedObject(object, &kApplied, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  NSMutableArray<ApxAppearanceProxy *> *fit = [NSMutableArray array];
  for (ApxAppearanceProxy *p in proxies)
    if ([object isKindOfClass:p->_kind] && p->_calls.count &&
        (!p->_containers.count || (view && contained(view, p->_containers))))
      [fit addObject:p];
  [fit sortUsingComparator:^NSComparisonResult(ApxAppearanceProxy *a, ApxAppearanceProxy *b) {
    if (a->_containers.count != b->_containers.count)
      return a->_containers.count < b->_containers.count ? NSOrderedAscending : NSOrderedDescending;
    return a->_kind == b->_kind                    ? NSOrderedSame
           : [b->_kind isSubclassOfClass:a->_kind] ? NSOrderedAscending
                                                   : NSOrderedDescending;
  }];
  for (ApxAppearanceProxy *p in fit)
    for (NSInvocation *call in p->_calls) {
      // What the view was given itself stays.
      NSString *name = NSStringFromSelector(call.selector);
      if (view && call.methodSignature.numberOfArguments == 3 && [name hasPrefix:@"set"] &&
          [call.methodSignature getArgumentTypeAtIndex:2][0] == '@' && [view _apxWasSet:name])
        continue;
      [call invokeWithTarget:object];
    }
}
void apx_apply_appearance(UIView *view) {
  if (recorded) apply(view, view);
}
void apx_apply_item_appearance(UIBarItem *item, UIView *bar) {
  if (recorded) apply(item, bar);
}

@implementation UIView (UIAppearance)
+ (instancetype)appearance { return proxy(self, nil); }
+ (instancetype)appearanceWhenContainedInInstancesOfClasses:(NSArray<Class> *)containers {
  return proxy(self, containers);
}
+ (instancetype)appearanceForTraitCollection:(UITraitCollection *)traits { return proxy(self, nil); }
+ (instancetype)appearanceForTraitCollection:(UITraitCollection *)traits
           whenContainedInInstancesOfClasses:(NSArray<Class> *)containers {
  return proxy(self, containers);
}
// For the properties a view keeps nil until they are set.
- (BOOL)_apxWasSet:(NSString *)setter {
  static NSSet *nullable;
  if (!nullable)
    nullable =
        [NSSet setWithObjects:@"setBarTintColor:", @"setOnTintColor:", @"setThumbTintColor:", @"setProgressTintColor:",
                              @"setTrackTintColor:", @"setMinimumTrackTintColor:", @"setMaximumTrackTintColor:",
                              @"setTitleTextAttributes:", @"setLargeTitleTextAttributes:", @"setBackgroundColor:",
                              @"setSelectedSegmentTintColor:", @"setUnselectedItemTintColor:", @"setShadowImage:",
                              @"setScrollEdgeAppearance:", @"setCompactAppearance:", @"setSeparatorColor:", nil];
  if (![nullable containsObject:setter]) return NO;
  NSString *name = [setter substringWithRange:NSMakeRange(3, setter.length - 4)];
  name = [[name substringToIndex:1].lowercaseString stringByAppendingString:[name substringFromIndex:1]];
  SEL getter = NSSelectorFromString(name);
  if (![self respondsToSelector:getter]) return NO;
  return ((id(*)(id, SEL))objc_msgSend)(self, getter) != nil;
}
@end
@implementation UIBarItem (UIAppearance)
+ (instancetype)appearance { return proxy(self, nil); }
+ (instancetype)appearanceWhenContainedInInstancesOfClasses:(NSArray<Class> *)containers {
  return proxy(self, containers);
}
+ (instancetype)appearanceForTraitCollection:(UITraitCollection *)traits { return proxy(self, nil); }
+ (instancetype)appearanceForTraitCollection:(UITraitCollection *)traits
           whenContainedInInstancesOfClasses:(NSArray<Class> *)containers {
  return proxy(self, containers);
}
@end
