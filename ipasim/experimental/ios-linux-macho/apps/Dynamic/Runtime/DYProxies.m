#import "DYProxies.h"
#import <objc/runtime.h>

@implementation DYMulticastDelegate {
  Protocol *_protocol;
  NSPointerArray *_order;
}

+ (id)multicastForProtocol:(Protocol *)protocol {
  DYMulticastDelegate *proxy = [self alloc];  // NSProxy has no -init
  proxy->_protocol = protocol;
  proxy->_order = [NSPointerArray weakObjectsPointerArray];
  return proxy;
}

- (void)addDelegate:(id)delegate { [_order addPointer:(__bridge void *)delegate]; }

- (void)removeDelegate:(id)delegate {
  for (NSUInteger i = _order.count; i-- > 0;) {
    if ([_order pointerAtIndex:i] == (__bridge void *)delegate) [_order removePointerAtIndex:i];
  }
}

- (BOOL)conformsToProtocol:(Protocol *)protocol { return protocol_conformsToProtocol(_protocol, protocol) || protocol_isEqual(_protocol, protocol); }

- (BOOL)respondsToSelector:(SEL)selector {
  for (id delegate in _order.allObjects) {
    if ([delegate respondsToSelector:selector]) return YES;
  }
  return NO;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
  for (int required = 1; required >= 0; required--) {
    struct objc_method_description method = protocol_getMethodDescription(_protocol, selector, required, YES);
    if (method.types) return [NSMethodSignature signatureWithObjCTypes:method.types];
  }
  return [super methodSignatureForSelector:selector];
}

- (void)forwardInvocation:(NSInvocation *)invocation {
  for (id delegate in _order.allObjects) {
    if ([delegate respondsToSelector:invocation.selector]) [invocation invokeWithTarget:delegate];
  }
}

@end

@interface DYRecordingProxy : NSProxy {
 @public
  Class _cls;
  NSMutableArray<NSInvocation *> *_invocations;
}
@end

@implementation DYRecordingProxy
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector { return [_cls instanceMethodSignatureForSelector:selector]; }
- (void)forwardInvocation:(NSInvocation *)invocation {
  invocation.target = nil;
  [invocation retainArguments];
  [_invocations addObject:invocation];
}
@end

@implementation DYRecorder {
  NSMutableArray<NSInvocation *> *_invocations;
}
- (instancetype)init {
  if ((self = [super init])) _invocations = [NSMutableArray new];
  return self;
}
- (id)recordFor:(Class)cls {
  DYRecordingProxy *proxy = [DYRecordingProxy alloc];
  proxy->_cls = cls;
  proxy->_invocations = _invocations;
  return proxy;
}
- (void)replayOn:(id)target { [_invocations makeObjectsPerformSelector:@selector(invokeWithTarget:) withObject:target]; }
- (NSUInteger)count { return _invocations.count; }
@end

@implementation DYWeakTarget {
  __weak id _object;
}
+ (instancetype)weakTargetWithObject:(id)object {
  DYWeakTarget *target = [self new];
  target->_object = object;
  return target;
}
- (id)forwardingTargetForSelector:(SEL)selector { return _object; }
// The object is gone: swallow the message.
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
  return [super methodSignatureForSelector:selector] ?: [NSMethodSignature signatureWithObjCTypes:"v@:@"];
}
- (void)forwardInvocation:(NSInvocation *)invocation { }
- (BOOL)respondsToSelector:(SEL)selector { return [_object respondsToSelector:selector]; }
@end

@implementation DYLazy {
  Class _cls;
  id (^_factory)(void);
  id _object;
}
+ (id)lazyObjectOfClass:(Class)cls with:(id (^)(void))factory {
  DYLazy *lazy = [self alloc];
  lazy->_cls = cls;
  lazy->_factory = [factory copy];
  return lazy;
}
- (id)object {
  if (!_object) {
    _object = _factory();
    _factory = nil;
  }
  return _object;
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector { return [_cls instanceMethodSignatureForSelector:selector]; }
- (void)forwardInvocation:(NSInvocation *)invocation { [invocation invokeWithTarget:[self object]]; }
- (Class)class { return _cls; }
- (BOOL)isEqual:(id)other { return [[self object] isEqual:other]; }
- (NSUInteger)hash { return [[self object] hash]; }
- (NSString *)description { return [[self object] description]; }
@end

@interface DYCollector : NSProxy {
 @public
  NSArray *_array;
}
@end

@implementation DYCollector
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
  return [_array.firstObject methodSignatureForSelector:selector] ?: [NSMethodSignature signatureWithObjCTypes:"@@:"];
}
- (void)forwardInvocation:(NSInvocation *)invocation {
  NSMutableArray *results = [NSMutableArray arrayWithCapacity:_array.count];
  for (id object in _array) {
    [invocation invokeWithTarget:object];
    __unsafe_unretained id result = nil;
    [invocation getReturnValue:&result];
    [results addObject:result ?: NSNull.null];
  }
  // The caller retains what it gets; the array must live until then.
  objc_setAssociatedObject(_array, _cmd, results, OBJC_ASSOCIATION_RETAIN);
  __unsafe_unretained id answer = results;
  [invocation setReturnValue:&answer];
}
@end

@implementation NSArray (DYHigherOrder)
- (id)dy_collect {
  DYCollector *collector = [DYCollector alloc];
  collector->_array = self;
  return collector;
}
@end
