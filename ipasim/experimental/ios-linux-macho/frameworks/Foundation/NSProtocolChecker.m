// Lets only the messages of one protocol through to an object.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

@implementation NSProtocolChecker
+ (instancetype)protocolCheckerWithTarget:(NSObject *)target protocol:(Protocol *)protocol { return [[self alloc] initWithTarget:target protocol:protocol]; }
- (instancetype)initWithTarget:(NSObject *)target protocol:(Protocol *)protocol {
  _target = target, _protocol = protocol;  // NSProxy has no init
  return self;
}
static BOOL allows(Protocol *p, SEL s) {
  for (int kind = 0; p && kind < 4; kind++) if (protocol_getMethodDescription(p, s, kind & 1, kind < 2).name) return YES;
  return NO;
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s {
  NSMethodSignature *m = allows(_protocol, s) ? [_target methodSignatureForSelector:s] : nil;
  if (!m) [NSException raise:NSInvalidArgumentException format:@"NSProtocolChecker: %@ is not a message of the protocol %@ that the target has", NSStringFromSelector(s), NSStringFromProtocol(_protocol)];
  return m;
}
- (void)forwardInvocation:(NSInvocation *)i {
  [i invokeWithTarget:_target];
  if (strcmp(i.methodSignature.methodReturnType, "@")) return;
  __unsafe_unretained id back;
  [i getReturnValue:&back];
  __unsafe_unretained id me = self;
  if (back == _target) [i setReturnValue:&me];  // as documented: the checker stands for it
}
- (BOOL)respondsToSelector:(SEL)s { return allows(_protocol, s) ? [_target respondsToSelector:s] : class_respondsToSelector(object_getClass(self), s); }
- (BOOL)conformsToProtocol:(Protocol *)p { return protocol_conformsToProtocol(_protocol, p); }
@end
