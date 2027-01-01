// There is no other process to connect to. A connection to the endpoint of a listener of this process (an extension of the app runs in it) reaches
// it: calls go to the queue of the other side. The arguments are the objects themselves and no copies, and a reply runs where it is called.
// To anything else the connection is one whose service does not exist: calls go to the error handler of the proxy they are made on, and the
// connection says that it is invalid.
#import "Foundation_Private.h"
#include <objc/runtime.h>

@implementation NSXPCInterface {
  NSMutableDictionary *_classes, *_interfaces;
}
+ (NSXPCInterface *)interfaceWithProtocol:(Protocol *)protocol {
  NSXPCInterface *i = [self new];
  i.protocol = protocol;
  return i;
}
static NSString *place(SEL sel, NSUInteger arg, BOOL reply) {
  return [NSString stringWithFormat:@"%s %lu %d", sel_getName(sel), (unsigned long)arg, reply];
}
- (void)setClasses:(NSSet<Class> *)classes forSelector:(SEL)sel argumentIndex:(NSUInteger)arg ofReply:(BOOL)reply {
  if (!_classes) _classes = [NSMutableDictionary new];
  _classes[place(sel, arg, reply)] = classes;
}
- (NSSet<Class> *)classesForSelector:(SEL)sel argumentIndex:(NSUInteger)arg ofReply:(BOOL)reply {
  return _classes[place(sel, arg, reply)] ?: [NSSet set];
}
- (void)setInterface:(NSXPCInterface *)i forSelector:(SEL)sel argumentIndex:(NSUInteger)arg ofReply:(BOOL)reply {
  if (!_interfaces) _interfaces = [NSMutableDictionary new];
  _interfaces[place(sel, arg, reply)] = i;
}
- (NSXPCInterface *)interfaceForSelector:(SEL)sel argumentIndex:(NSUInteger)arg ofReply:(BOOL)reply {
  return _interfaces[place(sel, arg, reply)];
}
@end
@interface NSXPCListener ()
- (BOOL)_apxOpen;
@end
@interface NSXPCListenerEndpoint () { @package __weak NSXPCListener *_listener; }
@end
@implementation NSXPCListenerEndpoint
@end

@interface ApxXPCCall : NSObject { @public dispatch_block_t _work, _lost; }  // one of them runs
@end
@implementation ApxXPCCall
@end
@interface NSXPCConnection ()
- (void)_apxFailed:(void (^)(NSError *))handler;
- (BOOL)_apxSend:(NSInvocation *)call now:(BOOL)now failed:(void (^)(NSError *))handler;
@end
@interface ApxXPCProxy : NSProxy { @public __strong NSXPCConnection *_connection; void (^_handler)(NSError *); BOOL _now; }
@end
@implementation ApxXPCProxy
- (BOOL)conformsToProtocol:(Protocol *)p {
  Protocol *own = _connection.remoteObjectInterface.protocol;
  return own && protocol_conformsToProtocol(own, p);
}
static const char *types(NSXPCInterface *i, SEL sel) {
  Protocol *p = i.protocol;
  if (!p) return NULL;
  struct objc_method_description d = protocol_getMethodDescription(p, sel, YES, YES);
  return d.types ?: protocol_getMethodDescription(p, sel, NO, YES).types;
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel {
  const char *t = types(_connection.remoteObjectInterface, sel);
  return t ? [NSMethodSignature signatureWithObjCTypes:t] : nil;
}
- (BOOL)respondsToSelector:(SEL)sel { return [self methodSignatureForSelector:sel] != nil; }
- (void)forwardInvocation:(NSInvocation *)call {
  char none[256] = {0};  // what a method gives back (a progress, at most) does not come over
  if (call.methodSignature.methodReturnLength && call.methodSignature.methodReturnLength <= sizeof none) [call setReturnValue:none];
  if (![_connection _apxSend:call now:_now failed:_handler]) [_connection _apxFailed:_handler];
}
@end

@implementation NSXPCConnection {
  dispatch_queue_t _queue;
  BOOL _invalid, _started;
  NSXPCConnection *_accepted;             // the other side of one that an app made
  __weak NSXPCConnection *_from;          // and of one that a listener was given
  NSMutableArray<ApxXPCCall *> *_early;  // that came before it was resumed
}
static const char kLine;
static dispatch_queue_t line(void) {  // that knows itself
  dispatch_queue_t q = dispatch_queue_create("NSXPCConnection", NULL);
  dispatch_queue_set_specific(q, &kLine, (__bridge void *)q, NULL);
  return q;
}
@synthesize endpoint = _endpoint, serviceName = _serviceName;
- (instancetype)initWithListenerEndpoint:(NSXPCListenerEndpoint *)endpoint {
  if ((self = [super init])) {
    _endpoint = endpoint;
    _queue = line();
    if (!endpoint || ![endpoint->_listener _apxOpen]) apx_gap("NSXPCConnection: there is no other process to connect to");
  }
  return self;
}
- (NSXPCConnection *)_apxPeer {
  @synchronized (self) { return _invalid ? nil : _accepted ?: _from; }
}
// On the queue of the listener's side: it is asked whether it takes the connection, before any call arrives there.
- (void)_apxConnect {
  NSXPCListener *listener = _endpoint->_listener;
  if (_from || _accepted || ![listener _apxOpen]) return;
  NSXPCConnection *there = [NSXPCConnection new];
  there->_queue = line();
  there->_from = self;
  _accepted = there;
  __weak NSXPCConnection *weak = self;
  dispatch_async(there->_queue, ^{
    id<NSXPCListenerDelegate> d = listener.delegate;
    if (![d respondsToSelector:@selector(listener:shouldAcceptNewConnection:)] || ![d listener:listener shouldAcceptNewConnection:there]) [weak invalidate];
  });
}
- (void)_apxTake:(ApxXPCCall *)call {
  BOOL lost;
  @synchronized (self) {
    lost = _invalid;
    if (!lost && !_started) return [_early = _early ?: [NSMutableArray new] addObject:call];
  }
  if (lost) call->_lost();
  else call->_work();
}
static NSError *invalid(void) {
  return [NSError errorWithDomain:NSCocoaErrorDomain code:NSXPCConnectionInvalid userInfo:@{NSDebugDescriptionErrorKey:@"The connection was invalidated: there is no such service."}];
}
- (BOOL)_apxSend:(NSInvocation *)call now:(BOOL)now failed:(void (^)(NSError *))handler {
  NSXPCConnection *to = [self _apxPeer];
  if (!to || !_started) return NO;
  [call retainArguments];
  ApxXPCCall *work = [ApxXPCCall new];
  dispatch_queue_t mine = _queue;
  work->_lost = ^{ if (handler) dispatch_async(mine, ^{ handler(invalid()); }); };
  work->_work = ^{
    id object = to.exportedObject;
    if (types(to.exportedInterface, call.selector) && [object respondsToSelector:call.selector]) [call invokeWithTarget:object];
    else NSLog(@"NSXPCConnection: the other side does not export %@", NSStringFromSelector(call.selector));
  };
  if (!now) dispatch_async(to->_queue, ^{ [to _apxTake:work]; });
  else if (dispatch_get_specific(&kLine) == (__bridge void *)to->_queue) [to _apxTake:work];  // out of a reply, which runs there
  else dispatch_sync(to->_queue, ^{ [to _apxTake:work]; });
  return YES;
}
- (void)dealloc { [_accepted invalidate]; }
- (instancetype)initWithMachServiceName:(NSString *)name options:(NSUInteger)options {  // documented for macOS; apps for iOS try it too
  if ((self = [self initWithListenerEndpoint:[NSXPCListenerEndpoint new]])) _serviceName = [name copy];
  return self;
}
- (id)remoteObjectProxy { return [self remoteObjectProxyWithErrorHandler:nil]; }
- (id)remoteObjectProxyWithErrorHandler:(void (^)(NSError *))handler {
  ApxXPCProxy *p = [ApxXPCProxy alloc];
  p->_connection = self;
  p->_handler = [handler copy];
  return p;
}
- (id)synchronousRemoteObjectProxyWithErrorHandler:(void (^)(NSError *))handler {
  ApxXPCProxy *p = [self remoteObjectProxyWithErrorHandler:handler];
  p->_now = YES;
  return p;
}
- (void)_apxFailed:(void (^)(NSError *))handler {
  dispatch_async(_queue, ^{ if (handler) handler(invalid()); });
  [self invalidate];
}
- (void)activate { [self resume]; }
- (void)resume {
  NSArray<ApxXPCCall *> *early;
  @synchronized (self) {
    if (_started || _invalid) return;
    _started = YES;
    if (_endpoint) [self _apxConnect];
    early = _early, _early = nil;
  }
  for (ApxXPCCall *call in early) dispatch_async(_queue, ^{ [self _apxTake:call]; });
}
- (void)suspend {}
- (void)invalidate {
  NSArray<ApxXPCCall *> *early;
  @synchronized (self) {
    if (_invalid) return;
    _invalid = YES;
    early = _early, _early = nil;
  }
  for (ApxXPCCall *call in early) call->_lost();
  [_accepted ?: _from invalidate];
  dispatch_async(_queue, ^{
    self.exportedObject = nil;
    if (self.invalidationHandler) self.invalidationHandler();
    self.invalidationHandler = self.interruptionHandler = nil;
  });
}
- (void)scheduleSendBarrierBlock:(void (^)(void))block { dispatch_async(_queue, block); }
@end

@implementation NSXPCListener {
  BOOL _started, _invalid;
}
+ (NSXPCListener *)serviceListener {
  static NSXPCListener *listener;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    apx_gap("NSXPCListener: the app is no service that another process could connect to");
    listener = [self new];
  });
  return listener;
}
+ (NSXPCListener *)anonymousListener { return [self new]; }
@synthesize endpoint = _endpoint;
- (NSXPCListenerEndpoint *)endpoint {
  @synchronized (self) {
    if (!_endpoint) _endpoint = [NSXPCListenerEndpoint new], _endpoint->_listener = self;
    return _endpoint;
  }
}
- (BOOL)_apxOpen { return _started && !_invalid; }
- (void)activate { [self resume]; }
- (void)resume { _started = YES; }
- (void)suspend {}
- (void)invalidate { _invalid = YES; }
@end
