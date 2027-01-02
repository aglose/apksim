// Observers that many objects get at once. Each object has them as if they had been added to it one by one.
#import "Foundation_Private.h"
#include <objc/runtime.h>

@interface ApxSharedObserver : NSObject {
 @public
  __weak NSObject *_observer;
  NSString *_key;
  NSKeyValueObservingOptions _options;
  void *_context;
}
@end
@implementation ApxSharedObserver
@end
@implementation NSKeyValueSharedObserversSnapshot {
 @public
  NSArray<ApxSharedObserver *> *_all;
  Class _of;
}
@end
@implementation NSKeyValueSharedObservers {
  NSMutableArray<ApxSharedObserver *> *_all;
  Class _of;
}
- (id)initWithObservableClass:(Class)cls {
  if ((self = [super init])) _of = cls, _all = [NSMutableArray array];
  return self;
}
- (void)addSharedObserver:(NSObject *)observer forKey:(NSString *)key options:(NSKeyValueObservingOptions)options context:(void *)context {
  // As documented: a key, not a path, and no word at the start.
  if (options & NSKeyValueObservingOptionInitial) APXRaise(NSInvalidArgumentException, @"NSKeyValueObservingOptionInitial is not supported for shared observers");
  if ([key containsString:@"."]) APXRaise(NSInvalidArgumentException, @"a shared observer takes a key, and no key path: %@", key);
  ApxSharedObserver *o = [ApxSharedObserver new];
  o->_observer = observer, o->_key = [key copy], o->_options = options, o->_context = context;
  [_all addObject:o];
}
- (NSKeyValueSharedObserversSnapshot *)snapshot {
  NSKeyValueSharedObserversSnapshot *s = [NSKeyValueSharedObserversSnapshot alloc];
  s->_all = [_all copy], s->_of = _of;
  return s;
}
@end
@implementation NSObject (NSKeyValueSharedObserverRegistration)
- (void)setSharedObservers:(NSKeyValueSharedObserversSnapshot *)now {
  static char key;
  NSKeyValueSharedObserversSnapshot *before = objc_getAssociatedObject(self, &key);
  if (now == before) return;
  if (now && ![self isKindOfClass:now->_of]) APXRaise(NSInvalidArgumentException, @"%@ is not of the class of these shared observers", self.class);
  if (before) for (ApxSharedObserver *o in before->_all) if (o->_observer) [self removeObserver:o->_observer forKeyPath:o->_key context:o->_context];
  objc_setAssociatedObject(self, &key, now, OBJC_ASSOCIATION_RETAIN);
  if (now) for (ApxSharedObserver *o in now->_all) if (o->_observer) [self addObserver:o->_observer forKeyPath:o->_key options:o->_options context:o->_context];
}
@end
