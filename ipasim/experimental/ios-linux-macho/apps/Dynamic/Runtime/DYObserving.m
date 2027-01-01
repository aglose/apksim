#import "DYObserving.h"
#import <objc/runtime.h>

static void *DYContext = &DYContext;
static const char kObservationsKey;

@implementation DYObservation {
  __unsafe_unretained id _object;  // it owns this observation, so it outlives it
  NSString *_keyPath;
  void (^_block)(id, NSDictionary *);
}

- (instancetype)initWithObject:(id)object keyPath:(NSString *)keyPath options:(NSKeyValueObservingOptions)options block:(id)block {
  if ((self = [super init])) {
    _object = object;
    _keyPath = [keyPath copy];
    _block = [block copy];
    [object addObserver:self forKeyPath:keyPath options:options context:DYContext];
  }
  return self;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  if (context != DYContext) return [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
  if (_block) _block(object, change);
}

- (void)stop {
  id object = _object;
  if (!object) return;
  _object = nil;
  _block = nil;
  [object removeObserver:self forKeyPath:_keyPath context:DYContext];
  [objc_getAssociatedObject(object, &kObservationsKey) removeObject:self];
}

@end

@implementation NSObject (DYObserving)

- (DYObservation *)dy_observe:(NSString *)keyPath
                      options:(NSKeyValueObservingOptions)options
                        block:(void (^)(id, NSDictionary<NSKeyValueChangeKey, id> *))block {
  NSMutableSet *observations = objc_getAssociatedObject(self, &kObservationsKey);
  if (!observations) {
    observations = [NSMutableSet set];
    objc_setAssociatedObject(self, &kObservationsKey, observations, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  DYObservation *observation = [[DYObservation alloc] initWithObject:self keyPath:keyPath options:options block:block];
  [observations addObject:observation];
  return observation;
}

@end
