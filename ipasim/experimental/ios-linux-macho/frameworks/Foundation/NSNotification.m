// NSNotification, NSNotificationCenter, NSNotificationQueue. APX_NO_ARC
#import "Foundation_Private.h"
#include <objc/message.h>
#include <objc/runtime.h>
#include <pthread.h>

@implementation NSNotification {
  NSString *_name;
  id _object;
  NSDictionary *_userInfo;
}
- (id)init { return [self initWithName:@"" object:nil userInfo:nil]; }
- (id)initWithName:(NSNotificationName)name object:(id)object userInfo:(NSDictionary *)info {
  if (!name)
    APXRaise(NSInvalidArgumentException, @"*** %@: notification name cannot be nil", APXMethodName(self, _cmd));
  if ((self = [super init])) {
    _name = [name copy];
    _object = [object retain];
    _userInfo = [info retain];
  }
  return self;
}
- (id)initWithCoder:(NSCoder *)c {
  return [self initWithName:[c decodeObjectForKey:@"NS.name"] object:[c decodeObjectForKey:@"NS.object"]
                   userInfo:[c decodeObjectForKey:@"NS.userinfo"]];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_name forKey:@"NS.name"];
  [c encodeObject:_object forKey:@"NS.object"];
  [c encodeObject:_userInfo forKey:@"NS.userinfo"];
}
- (void)dealloc { [_name release]; [_object release]; [_userInfo release]; [super dealloc]; }
+ (id)notificationWithName:(NSNotificationName)name object:(id)object {
  return [self notificationWithName:name object:object userInfo:nil];
}
+ (id)notificationWithName:(NSNotificationName)name object:(id)object userInfo:(NSDictionary *)info {
  return [[[self alloc] initWithName:name object:object userInfo:info] autorelease];
}
- (NSNotificationName)name { return _name; }
- (id)object { return _object; }
- (NSDictionary *)userInfo { return _userInfo; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"%@ %p {name = %@", [self class], self, _name];
  if (_object) [s appendFormat:@"; object = %@", _object];
  if (_userInfo) [s appendFormat:@"; userInfo = %@", _userInfo];
  [s appendString:@"}"];
  return s;
}
@end

// One registration. It is in the list of its name and in the chain of its observer's address.
@interface _APXObservation : NSObject {
  @package
  const void *_address;  // the observer, to find it by; _weak is what is called
  id _weak;              // nil once the observer is gone, which takes the registration out at the next post
  SEL _selector;
  const void *_object;
  NSString *_name;
  void (^_block)(NSNotification *);
  NSOperationQueue *_queue;
  unsigned long _order;
  BOOL _gone;
  _APXObservation *_chain;
}
@end
@implementation _APXObservation
- (void)dealloc {
  objc_destroyWeak(&_weak);
  [_name release];
  [_block release];
  [_queue release];
  [super dealloc];
}
@end
@interface __NSObserver : NSObject  // what -addObserverForName:... returns
@end
@implementation __NSObserver
@end

enum { BUCKETS = 512 };
@implementation NSNotificationCenter {
  pthread_mutex_t _lock;
  NSMutableDictionary *_named;   // name -> array of observations
  NSMutableArray *_unnamed;
  _APXObservation *_byObserver[BUCKETS];
  unsigned long _order;
}
+ (NSNotificationCenter *)defaultCenter {
  static NSNotificationCenter *center;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ center = [[self alloc] init]; });
  return center;
}
- (id)init {
  if ((self = [super init])) {
    pthread_mutexattr_t recursive;  // an observer freed while observations are walked removes itself
    pthread_mutexattr_init(&recursive);
    pthread_mutexattr_settype(&recursive, 2);
    pthread_mutex_init(&_lock, &recursive);
    pthread_mutexattr_destroy(&recursive);
    _named = [[NSMutableDictionary alloc] init];
    _unnamed = [[NSMutableArray alloc] init];
  }
  return self;
}
- (void)dealloc {
  [_named release];
  [_unnamed release];
  pthread_mutex_destroy(&_lock);
  [super dealloc];
}
static NSUInteger bucket(const void *p) { return ((uintptr_t)p >> 4 ^ (uintptr_t)p >> 13) % BUCKETS; }
- (void)_apxAdd:(_APXObservation *)o observer:(id)observer name:(NSString *)name object:(id)object {
  o->_address = (const void *)observer;
  o->_object = (const void *)object;
  o->_name = [name copy];
  objc_initWeak(&o->_weak, observer);
  pthread_mutex_lock(&_lock);
  o->_order = ++_order;
  NSMutableArray *list = _unnamed;
  if (name && !(list = [_named objectForKey:name])) [_named setObject:list = [NSMutableArray array] forKey:name];
  [list addObject:o];
  o->_chain = _byObserver[bucket(o->_address)];
  _byObserver[bucket(o->_address)] = o;
  pthread_mutex_unlock(&_lock);
}
- (void)addObserver:(id)observer selector:(SEL)sel name:(NSNotificationName)name object:(id)object {
  if (!observer || !sel) return;
  _APXObservation *o = [[_APXObservation alloc] init];
  o->_selector = sel;
  [self _apxAdd:o observer:observer name:name object:object];
  [o release];
}
- (id<NSObject>)addObserverForName:(NSNotificationName)name object:(id)object queue:(NSOperationQueue *)queue
                        usingBlock:(void (^)(NSNotification *))block {
  __NSObserver *token = [[__NSObserver alloc] init];
  _APXObservation *o = [[_APXObservation alloc] init];
  o->_block = [block copy];
  o->_queue = [queue retain];
  [self _apxAdd:o observer:token name:name object:object];
  objc_setAssociatedObject(o, @selector(_apxAdd:observer:name:object:), token, OBJC_ASSOCIATION_RETAIN);
  [o release];
  return [token autorelease];
}
- (void)removeObserver:(id)observer { [self removeObserver:observer name:nil object:nil]; }
- (void)removeObserver:(id)observer name:(NSNotificationName)name object:(id)object {
  if (!observer) return;
  NSMutableArray *dead = nil;
  pthread_mutex_lock(&_lock);
  for (_APXObservation **p = &_byObserver[bucket((const void *)observer)]; *p;) {
    _APXObservation *o = *p;
    if (o->_address != (const void *)observer || (object && o->_object != (const void *)object) ||
        (name && ![name isEqualToString:o->_name ?: @""])) { p = &o->_chain; continue; }
    *p = o->_chain;
    o->_gone = YES;
    if (!dead) dead = [[NSMutableArray alloc] init];  // released outside the lock: a block may own a lot
    [dead addObject:o];
    NSMutableArray *list = o->_name ? [_named objectForKey:o->_name] : _unnamed;
    [list removeObjectIdenticalTo:o];
    if (o->_name && ![list count]) [_named removeObjectForKey:o->_name];
  }
  pthread_mutex_unlock(&_lock);
  [dead release];
}
- (void)postNotificationName:(NSNotificationName)name object:(id)object {
  [self postNotificationName:name object:object userInfo:nil];
}
- (void)postNotificationName:(NSNotificationName)name object:(id)object userInfo:(NSDictionary *)info {
  NSNotification *n = [[NSNotification alloc] initWithName:name object:object userInfo:info];
  [self postNotification:n];
  [n release];
}
static NSUInteger collect(NSArray *list, const void *object, _APXObservation **out, BOOL *gone) {
  NSUInteger n = 0;
  for (_APXObservation *o in list) {
    if (!o->_weak) *gone = YES;
    else if (!o->_object || o->_object == object) out[n++] = [o retain];
  }
  return n;
}
// Takes the registrations of observers that are gone out of a list; the caller releases them outside the lock.
- (void)_apxForgetGoneIn:(NSMutableArray *)list into:(NSMutableArray *)dead {
  NSMutableIndexSet *at = [NSMutableIndexSet indexSet];
  NSUInteger i = 0;
  for (_APXObservation *o in list) {
    if (!o->_weak) {
      _APXObservation **p = &_byObserver[bucket(o->_address)];
      while (*p && *p != o) p = &(*p)->_chain;
      if (*p) *p = o->_chain;
      o->_gone = YES;
      [dead addObject:o];
      [at addIndex:i];
    }
    i++;
  }
  [list removeObjectsAtIndexes:at];
}
- (void)postNotification:(NSNotification *)note {
  if (!note) APXRaise(NSInvalidArgumentException, @"*** %@: notification is nil", APXMethodName(self, _cmd));
  const void *object = (const void *)[note object];
  pthread_mutex_lock(&_lock);
  NSMutableArray *named = [_named objectForKey:[note name]], *dead = nil;
  NSUInteger max = [named count] + [_unnamed count];
  _APXObservation **all = max ? malloc(max * sizeof *all) : NULL;
  BOOL gone = NO;
  NSUInteger a = collect(named, object, all, &gone), n = a + collect(_unnamed, object, all + a, &gone);
  if (gone) {
    dead = [[NSMutableArray alloc] init];
    [self _apxForgetGoneIn:named into:dead];
    [self _apxForgetGoneIn:_unnamed into:dead];
    if (named && ![named count]) [_named removeObjectForKey:[note name]];
  }
  pthread_mutex_unlock(&_lock);
  [dead release];
  // Both lists are in the order of registration: take the older of the two heads.
  for (NSUInteger i = 0, j = a; i < a || j < n;) {
    _APXObservation *o = j == n || (i < a && all[i]->_order < all[j]->_order) ? all[i++] : all[j++];
    if (!o->_gone) {
      if (o->_block) {
        if (!o->_queue || o->_queue == [NSOperationQueue currentQueue]) {
          o->_block(note);
        } else {  // the poster waits for the block, as on iOS
          void (^block)(NSNotification *) = o->_block;
          [o->_queue addOperations:@[ [NSBlockOperation blockOperationWithBlock:^{ block(note); }] ]
                 waitUntilFinished:YES];
        }
      } else {
        id observer = objc_loadWeakRetained(&o->_weak);
        if (observer) ((void (*)(id, SEL, id))objc_msgSend)(observer, o->_selector, note);
        [observer release];
      }
    }
    [o release];
  }
  free(all);
}
@end

@implementation NSNotificationQueue {
  NSNotificationCenter *_center;
  NSMutableArray *_waiting;
  BOOL _scheduled;
}
+ (NSNotificationQueue *)defaultQueue {
  NSMutableDictionary *d = [[NSThread currentThread] threadDictionary];
  NSNotificationQueue *q = [d objectForKey:@"NSDefaultNotificationQueue"];
  if (!q) {
    q = [[[self alloc] initWithNotificationCenter:[NSNotificationCenter defaultCenter]] autorelease];
    [d setObject:q forKey:@"NSDefaultNotificationQueue"];
  }
  return q;
}
- (id)init { return [self initWithNotificationCenter:[NSNotificationCenter defaultCenter]]; }
- (id)initWithNotificationCenter:(NSNotificationCenter *)c {
  if ((self = [super init])) { _center = [c retain]; _waiting = [[NSMutableArray alloc] init]; }
  return self;
}
- (void)dealloc { [_center release]; [_waiting release]; [super dealloc]; }
- (void)enqueueNotification:(NSNotification *)n postingStyle:(NSPostingStyle)style {
  [self enqueueNotification:n postingStyle:style
               coalesceMask:NSNotificationCoalescingOnName | NSNotificationCoalescingOnSender
                   forModes:nil];
}
- (void)enqueueNotification:(NSNotification *)n
               postingStyle:(NSPostingStyle)style
               coalesceMask:(NSNotificationCoalescing)mask
                   forModes:(NSArray *)modes {
  if (mask) [self dequeueNotificationsMatching:n coalesceMask:mask];
  if (style == NSPostNow) { [_center postNotification:n]; return; }
  [_waiting addObject:n];
  if (_scheduled) return;
  _scheduled = YES;  // both other styles are posted on the next turn of the loop
  [self performSelector:@selector(_apxPost) withObject:nil afterDelay:0];
}
- (void)_apxPost {
  NSArray *now = [[_waiting copy] autorelease];
  [_waiting removeAllObjects];
  _scheduled = NO;
  for (NSNotification *n in now) [_center postNotification:n];
}
- (void)dequeueNotificationsMatching:(NSNotification *)n coalesceMask:(NSUInteger)mask {
  for (NSUInteger i = [_waiting count]; i--;) {
    NSNotification *o = [_waiting objectAtIndex:i];
    if (mask & NSNotificationCoalescingOnName && ![[o name] isEqualToString:[n name]]) continue;
    if (mask & NSNotificationCoalescingOnSender && [o object] != [n object]) continue;
    [_waiting removeObjectAtIndex:i];
  }
}
@end
