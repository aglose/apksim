// NSInvocation, forwarding, key-value coding and observing.
#import "Check.h"
#import <objc/runtime.h>
typedef struct { double x, y; } Pair;
typedef struct { long a, b, c; } Big;
typedef struct { float r, g, b; } Colour;
typedef struct { int n; float f; } Mixed;
@interface Callee : NSObject
@end
@implementation Callee
- (NSString *)many:(char)
                 a:(short)b
                  :(int)c
                  :(long)d
                  :(float)e
                  :(double)f
                  :(BOOL)g
                  :(id)h
                  :(Pair)p
                  :(Big)big
                  :(unsigned char)last
                  :(int)onStack {
  return F(@"%d %d %d %ld %g %g %d %@ %g,%g %ld,%ld,%ld %d %d", a, b, c, d, e, f, g, h, p.x, p.y, big.a, big.b, big.c,
           last, onStack);
}
- (Pair)pair:(double)x { return (Pair){x, x + 1}; }
- (Big)big:(long)x { return (Big){x, x * 2, x * 3}; }
- (Colour)colour { return (Colour){.1f, .2f, .3f}; }
- (Mixed)mixed { return (Mixed){7, 1.5f}; }
- (float)half:(float)x { return x / 2; }
- (short)minus { return -5; }
- (void)fill:(int *)p { *p = 9; }
@end
@interface Forwarder : NSObject
@property(strong) id target;
@property int seen;
@end
@implementation Forwarder
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s {
  return [super methodSignatureForSelector:s] ?: [self.target methodSignatureForSelector:s];
}
- (void)forwardInvocation:(NSInvocation *)i { self.seen++; [i invokeWithTarget:self.target]; }
@end
@interface Redirector : NSObject
@property(strong) id target;
@end
@implementation Redirector
- (id)forwardingTargetForSelector:(SEL)s { return self.target; }
@end
@interface Proxy : NSProxy { @public id real; }
@end
@implementation Proxy
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { return [real methodSignatureForSelector:s]; }
- (void)forwardInvocation:(NSInvocation *)i { [i invokeWithTarget:real]; }
@end
@protocol Pinging
- (void)pingWithReply:(void (^)(NSString *))reply;
@end
// Without other processes a connection is invalid, and says so to those who call through it.
static void check_connection(void) {
  NSXPCConnection *c = [[NSXPCConnection alloc] initWithListenerEndpoint:NSXPCListener.anonymousListener.endpoint];
  c.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(Pinging)];
  dispatch_semaphore_t failed = dispatch_semaphore_create(0), over = dispatch_semaphore_create(0);
  __block NSInteger code = 0;
  c.invalidationHandler = ^{ dispatch_semaphore_signal(over); };
  [c resume];
  id<Pinging> far = [c remoteObjectProxyWithErrorHandler:^(NSError *e) { code = e.code; dispatch_semaphore_signal(failed); }];
  CHECK([(id)far conformsToProtocol:@protocol(Pinging)] && [(id)far respondsToSelector:@selector(pingWithReply:)]);
  [far pingWithReply:^(NSString *s) { CHECK(!"a reply from nobody"); }];
  CHECK(!dispatch_semaphore_wait(failed, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)));
  INT(code, NSXPCConnectionInvalid);
  CHECK(!dispatch_semaphore_wait(over, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)));
}
// To a listener of the process itself calls go both ways, and either side can end it.
@interface Ponger : NSObject <Pinging, NSXPCListenerDelegate>
@property NSXPCConnection *with;
@property BOOL refuses;
@end
@implementation Ponger
- (void)pingWithReply:(void (^)(NSString *))reply { reply(@"pong"); }
- (BOOL)listener:(NSXPCListener *)l shouldAcceptNewConnection:(NSXPCConnection *)c {
  if (self.refuses) return NO;
  c.exportedInterface = c.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(Pinging)];
  c.exportedObject = self;
  self.with = c;
  [c resume];
  return YES;
}
@end
static void check_connection_inside(void) {
  Ponger *there = [Ponger new], *here = [Ponger new];
  NSXPCListener *listener = [NSXPCListener anonymousListener];
  listener.delegate = there;
  [listener resume];
  NSXPCConnection *c = [[NSXPCConnection alloc] initWithListenerEndpoint:listener.endpoint];
  c.exportedInterface = c.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(Pinging)];
  c.exportedObject = here;
  dispatch_semaphore_t said = dispatch_semaphore_create(0), over = dispatch_semaphore_create(0);
  __block int answers = 0;
  void (^count)(NSString *) = ^(NSString *s) {
    if ([s isEqual:@"pong"]) answers++;
    dispatch_semaphore_signal(said);
  };
  [c resume];
  [[c remoteObjectProxyWithErrorHandler:^(NSError *e) { dispatch_semaphore_signal(said); }] pingWithReply:count];
  dispatch_time_t late = dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC);
  CHECK(!dispatch_semaphore_wait(said, late) && answers == 1);
  [there.with.remoteObjectProxy pingWithReply:count];
  CHECK(!dispatch_semaphore_wait(said, late) && answers == 2);
  [[c synchronousRemoteObjectProxyWithErrorHandler:^(NSError *e) {}] pingWithReply:count];
  INT(answers, 3);
  dispatch_semaphore_wait(said, late);  // that of this answer
  // A call that waits, out of the reply to another
  [[c remoteObjectProxyWithErrorHandler:^(NSError *e) { dispatch_semaphore_signal(said); }] pingWithReply:^(NSString *s) {
    [[c synchronousRemoteObjectProxyWithErrorHandler:^(NSError *e) {}] pingWithReply:count];
  }];
  CHECK(!dispatch_semaphore_wait(said, late) && answers == 4);
  there.with.invalidationHandler = ^{ dispatch_semaphore_signal(over); };
  [c invalidate];
  CHECK(!dispatch_semaphore_wait(over, late));

  there.refuses = YES;
  c = [[NSXPCConnection alloc] initWithListenerEndpoint:listener.endpoint];
  c.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(Pinging)];
  c.invalidationHandler = ^{ dispatch_semaphore_signal(over); };
  [c resume];
  __block NSInteger code = 0;  // the call was made before the other side refused
  [[c remoteObjectProxyWithErrorHandler:^(NSError *e) { code = e.code; dispatch_semaphore_signal(said); }] pingWithReply:count];
  CHECK(!dispatch_semaphore_wait(over, late));
  CHECK(!dispatch_semaphore_wait(said, late));
  INT(code, NSXPCConnectionInvalid);
}
static NSInvocation *invocation(id target, SEL s) {
  NSInvocation *i = [NSInvocation invocationWithMethodSignature:[target methodSignatureForSelector:s]];
  i.selector = s;
  i.target = target;
  return i;
}
void check_invocation(void) {
  check_connection();
  check_connection_inside();
  Callee *c = [Callee new];
  NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:"d@:i@{Pair=dd}"];
  INT(sig.numberOfArguments, 5);
  INT(sig.methodReturnLength, 8);
  CHECK(!strcmp([sig getArgumentTypeAtIndex:4], "{Pair=dd}") && !strcmp(sig.methodReturnType, "d"));
  THROWS(NSInvalidArgumentException, [sig getArgumentTypeAtIndex:5]);
  sig = [NSMethodSignature signatureWithObjCTypes:"d48@?0@\"NSString\"8i16{Pair=dd}20r*36^{Pair}44"];
  INT(sig.numberOfArguments, 6);
  SAME(@(sig.methodReturnType), @"d");
  SAME(@([sig getArgumentTypeAtIndex:0]), @"@?");
  SAME(@([sig getArgumentTypeAtIndex:2]), @"i");
  SAME(@([sig getArgumentTypeAtIndex:3]), @"{Pair=dd}");
  SAME(@([sig getArgumentTypeAtIndex:5]), @"^{Pair}");
  THROWS(NSInvalidArgumentException, [NSObject performSelector:NSSelectorFromString(@"noSuchMethod")]);
  THROWS(NSInvalidArgumentException, [[NSObject new] performSelector:NSSelectorFromString(@"noSuchMethod:")
                                                          withObject:@1]);
  THROWS(NSInvalidArgumentException, [(id)[Callee class] performSelector:@selector(half:) withObject:nil]);
  NSInvocation *i = invocation(c, @selector(many::::::::::::));
  char a = -1;
  short b = -2;
  int n = 3, last = 77;
  long d = 1L << 40;
  float e = 1.5f;
  double f = 2.25;
  BOOL g = YES;
  id h = @"obj";
  Pair p = {8, 9};
  Big big = {1, 2, 3}; unsigned char u = 200;
  void *args[] = {&a, &b, &n, &d, &e, &f, &g, &h, &p, &big, &u, &last};
  for (int k = 0; k < 12; k++) [i setArgument:args[k] atIndex:k + 2];
  [i retainArguments];
  CHECK(i.argumentsRetained);
  [i invoke];
  __unsafe_unretained NSString *s = nil;
  [i getReturnValue:&s];
  SAME(s, @"-1 -2 3 1099511627776 1.5 2.25 1 obj 8,9 1,2,3 200 77");
  // A block, called by its signature.
  double (^area)(NSString *, CGSize, int) =
      ^(NSString *text, CGSize size, int times) { return text.length + size.width * size.height * times + n; };
  i = [NSInvocation
      invocationWithMethodSignature:[NSMethodSignature signatureWithObjCTypes:"d44@?0@8{CGSize=dd}16i32"]];
  CGSize size = {2, 5};
  [i setArgument:&h atIndex:1];
  [i setArgument:&size atIndex:2];
  [i setArgument:&n atIndex:3];
  [i invokeWithTarget:area];
  double result = 0;
  [i getReturnValue:&result];
  REAL(result, 36);
  i = invocation(c, @selector(pair:));
  double x = 4;
  [i setArgument:&x atIndex:2];
  [i invoke];
  Pair q = {0, 0};
  [i getReturnValue:&q];
  CHECK(q.x == 4 && q.y == 5);
  i = invocation(c, @selector(big:));
  long l = 5;
  [i setArgument:&l atIndex:2];
  [i invoke];
  Big r = {0};
  [i getReturnValue:&r];
  CHECK(r.a == 5 && r.b == 10 && r.c == 15);
  THROWS(NSInvalidArgumentException, [i setArgument:&l atIndex:9]);
  Forwarder *w = [Forwarder new];
  w.target = c;
  id any = w;
  s = [any many:1:2:3:4:5:6:NO:@"z":(Pair){1, 2}:(Big){3, 4, 5}:6:7];
  SAME(s, @"1 2 3 4 5 6 0 z 1,2 3,4,5 6 7");
  CHECK([any pair:1].y == 2);
  CHECK([any big:7].c == 21);
  Colour col = [any colour];
  CHECK(col.r == .1f && col.g == .2f && col.b == .3f);
  Mixed m = [any mixed];
  CHECK(m.n == 7 && m.f == 1.5f);
  CHECK([any half:3] == 1.5f);
  INT([any minus], -5);
  int filled = 0;
  [any fill:&filled];
  INT(filled, 9);
  INT(w.seen, 8);
  THROWS(NSInvalidArgumentException, [any objectAtIndex:1]);
  Redirector *to = [Redirector new];
  to.target = @[ @"x" ];
  SAME([(id)to objectAtIndex:0], @"x");
  Proxy *proxy = [Proxy alloc];
  proxy->real = [NSMutableArray array];
  [(id)proxy addObject:@1];
  INT([(id)proxy count], 1);
  CHECK([(id)proxy isKindOfClass:[NSArray class]]);
  SAME([(id)proxy description], F(@"<Proxy: %p>", proxy));
}

// ---- KVC ----
@class Person;
@interface Address : NSObject
@property(copy) NSString *city;
@end
@implementation Address
@end
@interface Person : NSObject {
  @public
  NSString *_hidden;
  int plain;
  BOOL _isOpen;
  NSRange _edges;
}
@property(copy) NSString *name;
@property NSInteger age;
@property(getter=isHappy) BOOL happy;
@property NSRange span;
@property double weight;
@property(strong) Address *address;
@property(copy) NSArray *friends;
@property(copy) NSString *first, *last;
@property(readonly) NSString *full;
@property int fullChanges;
@end
@implementation Person
- (NSString *)getNick { return @"nick"; }
- (NSString *)full { return F(@"%@ %@", self.first, self.last); }
+ (NSSet *)keyPathsForValuesAffectingFull { return [NSSet setWithObjects:@"first", @"last", nil]; }
- (NSUInteger)countOfSquares { return 4; }
- (id)objectInSquaresAtIndex:(NSUInteger)i { return @(i * i); }
- (BOOL)validateAge:(id *)value error:(NSError **)error {
  if ([*value integerValue] >= 0) return YES;
  if (error) *error = [NSError errorWithDomain:@"age" code:1 userInfo:nil];
  return NO;
}
@end
@interface Strict : Person
@end
@implementation Strict
+ (BOOL)accessInstanceVariablesDirectly { return NO; }
- (id)valueForUndefinedKey:(NSString *)key { return [@"no " stringByAppendingString:key]; }
- (void)setNilValueForKey:(NSString *)key { [self setValue:@-1 forKey:key]; }
@end
// Collections that have only an instance variable.
@interface Bare : NSObject {
  @public
  NSMutableArray *_list, *_none;
  NSArray *_fixed;
  NSMutableSet *_group;
  NSSet *_fixedGroup;
  NSMutableOrderedSet *_row;
  NSOrderedSet *_fixedRow;
}
@property(copy) NSArray *set;  // has a setter
@property(copy) NSOrderedSet *steps;
@property(strong) Bare *next;
@end
@implementation Bare
@end
// Collections with accessors and no setter. What it keeps is not what it shows: each object is in an array of its own.
@interface Wrapped : NSObject {
  @public
  NSMutableArray *_items, *_steps;
  NSMutableSet *_tags;
}
@property(readonly) NSArray *items;
@property(readonly) NSOrderedSet *steps;
@property(readonly) NSSet *tags;
@end
@implementation Wrapped
- (instancetype)init {
  if ((self = [super init])) _items = [NSMutableArray new], _steps = [NSMutableArray new], _tags = [NSMutableSet new];
  return self;
}
- (NSArray *)items { return [_items valueForKeyPath:@"@unionOfArrays.self"]; }
- (void)insertObject:(id)o inItemsAtIndex:(NSUInteger)i { [_items insertObject:@[ o ] atIndex:i]; }
- (void)removeObjectFromItemsAtIndex:(NSUInteger)i { [_items removeObjectAtIndex:i]; }
- (NSOrderedSet *)steps { return [NSOrderedSet orderedSetWithArray:[_steps valueForKeyPath:@"@unionOfArrays.self"]]; }
- (void)insertObject:(id)o inStepsAtIndex:(NSUInteger)i { [_steps insertObject:@[ o ] atIndex:i]; }
- (void)removeObjectFromStepsAtIndex:(NSUInteger)i { [_steps removeObjectAtIndex:i]; }
- (NSSet *)tags { return [_tags valueForKeyPath:@"@distinctUnionOfSets.self"]; }
- (void)addTagsObject:(id)o { [_tags addObject:[NSSet setWithObject:o]]; }
- (void)removeTagsObject:(id)o { [_tags removeObject:[NSSet setWithObject:o]]; }
@end
static void check_accessors(void) {
  Wrapped *w = [Wrapped new];
  NSMutableArray *m = [w mutableArrayValueForKey:@"items"];
  [m addObjectsFromArray:@[ @1, @2, @3 ]];
  SAME(m[0], @1);
  INT([m indexOfObject:@2], 1);
  [m removeObject:@2];
  SAME(w->_items, (@[ @[ @1 ], @[ @3 ] ]));
  m[1] = @4;  // there is no accessor to replace: one goes and one comes
  SAME(w->_items, (@[ @[ @1 ], @[ @4 ] ]));
  SAME(m, (@[ @1, @4 ]));
  NSMutableOrderedSet *o = [w mutableOrderedSetValueForKey:@"steps"];
  [o addObjectsFromArray:@[ @1, @2, @1 ]];
  CHECK(o.count == 2 && [o containsObject:@2] && [o indexOfObject:@2] == 1);
  [o removeObject:@1];
  o[0] = @5;
  SAME(w->_steps, (@[ @[ @5 ] ]));
  NSMutableSet *s = [w mutableSetValueForKey:@"tags"];
  [s addObject:@1];
  [s addObject:@2];
  CHECK(s.count == 2 && [s containsObject:@1]);
  [s removeObject:@1];
  SAME(s.allObjects, @[ @2 ]);
  SAME(w->_tags, [NSSet setWithObject:[NSSet setWithObject:@2]]);
}
static void check_variables(void) {
  Bare *b = [Bare new];
  NSMutableArray *list = b->_list = [NSMutableArray arrayWithObjects:@1, @2, nil];
  NSMutableArray *m = [b mutableArrayValueForKey:@"list"];
  [m addObject:@3];
  [m removeObjectAtIndex:0];
  m[0] = @9;
  CHECK(b->_list == list);
  SAME(list, (@[ @9, @3 ]));
  [list addObject:@4];
  INT(m.count, 3);
  NSArray *fixed = b->_fixed = @[ @1 ];
  [[b mutableArrayValueForKey:@"fixed"] addObject:@2];
  SAME(b->_fixed, (@[ @1, @2 ]));
  SAME(fixed, @[ @1 ]);
  [[b mutableArrayValueForKey:@"none"] addObject:@2];
  SAME(b->_none, @[ @2 ]);
  NSMutableArray *given = [NSMutableArray arrayWithObject:@1];
  b.set = given;
  [[b mutableArrayValueForKey:@"set"] addObject:@2];
  SAME(b.set, (@[ @1, @2 ]));
  INT(given.count, 1);

  NSMutableSet *group = b->_group = [NSMutableSet setWithObject:@1];
  NSMutableSet *s = [b mutableSetValueForKey:@"group"];
  [s addObject:@2];
  [s removeObject:@1];
  CHECK(b->_group == group);
  SAME(group, [NSSet setWithObject:@2]);
  b->_fixedGroup = [NSSet setWithObject:@1];
  [[b mutableSetValueForKey:@"fixedGroup"] addObject:@2];
  SAME(b->_fixedGroup, ([NSSet setWithObjects:@1, @2, nil]));

  NSMutableOrderedSet *row = b->_row = [NSMutableOrderedSet orderedSetWithArray:@[ @1, @2, @3 ]];
  NSMutableOrderedSet *o = [b mutableOrderedSetValueForKey:@"row"];
  [o addObject:@4];
  [o addObject:@2];  // is there
  [o removeObject:@1];
  CHECK(b->_row == row && o.count == 3 && [o containsObject:@4] && ![o containsObject:@1] && [o indexOfObject:@3] == 1);
  SAME(row.array, (@[ @2, @3, @4 ]));
  [o exchangeObjectAtIndex:0 withObjectAtIndex:2];
  SAME(row.array, (@[ @4, @3, @2 ]));
  [o sortUsingComparator:^(id x, id y) { return [x compare:y]; }];
  SAME(o.array, (@[ @2, @3, @4 ]));
  o[1] = @7;
  [o moveObjectsAtIndexes:[NSIndexSet indexSetWithIndex:0] toIndex:2];
  SAME(row.array, (@[ @7, @4, @2 ]));
  CHECK([o isEqual:row] && [o.set isEqual:row.set] && [[o copy] isEqual:row]);
  b->_fixedRow = [NSOrderedSet orderedSetWithObject:@1];
  [[b mutableOrderedSetValueForKey:@"fixedRow"] insertObject:@0 atIndex:0];
  SAME(b->_fixedRow.array, (@[ @0, @1 ]));
  b.next = [Bare new];
  [[b mutableOrderedSetValueForKeyPath:@"next.steps"] unionSet:[NSSet setWithObject:@5]];
  SAME(b.next.steps.array, @[ @5 ]);
}
void check_kvc(void) {
  Person *p = [Person new];
  [p setValue:@"Ann" forKey:@"name"];
  SAME(p.name, @"Ann");
  SAME([p valueForKey:@"name"], @"Ann");
  [p setValue:@42 forKey:@"age"];
  INT(p.age, 42);
  [p setValue:@"43" forKey:@"age"];
  INT(p.age, 43);
  SAME([p valueForKey:@"age"], @43);
  [p setValue:@YES forKey:@"happy"];
  SAME([p valueForKey:@"happy"], @YES);
  CHECK(p.isHappy);
  [p setValue:[NSValue valueWithRange:NSMakeRange(1, 2)] forKey:@"span"];
  RANGE(p.span, 1, 2);
  RANGE([[p valueForKey:@"span"] rangeValue], 1, 2);
  CHECK(!strcmp([[p valueForKey:@"span"] objCType], @encode(NSRange)));
  CHECK(!strcmp([[p valueForKey:@"edges"] objCType], @encode(NSRange)));
  [p setValue:@1.5 forKey:@"weight"];
  SAME([p valueForKey:@"weight"], @1.5);
  SAME([p valueForKey:@"nick"], @"nick");
  [p setValue:@"secret" forKey:@"hidden"];
  SAME(p->_hidden, @"secret");
  SAME([p valueForKey:@"hidden"], @"secret");
  [p setValue:@5 forKey:@"plain"];
  INT(p->plain, 5);
  p->_isOpen = YES;
  SAME([p valueForKey:@"open"], @YES);
  SAME([p valueForKey:@"squares"], (@[ @0, @1, @4, @9 ]));
  THROWS(@"NSUnknownKeyException", [p valueForKey:@"nothing"]);
  THROWS(@"NSUnknownKeyException", [p setValue:@1 forKey:@"nothing"]);
  @try { [p valueForKey:@"nothing"]; } @catch (NSException *e) {
    SAME(e.reason,
         F(@"[<Person %p> valueForUndefinedKey:]: this class is not key value coding-compliant for the key nothing.",
           p));
  }
  THROWS(NSInvalidArgumentException, [p setValue:nil forKey:@"age"]);
  p.address = [Address new];
  [p setValue:@"Rome" forKeyPath:@"address.city"];
  SAME([p valueForKeyPath:@"address.city"], @"Rome");
  SAME([p valueForKeyPath:@"address.city.length"], @4);
  Strict *s = [Strict new];
  SAME([s valueForKey:@"hidden"], @"no hidden");
  [s setValue:nil forKey:@"age"];
  INT(s.age, -1);
  id value = @-3;
  NSError *error;
  CHECK(![p validateValue:&value forKey:@"age" error:&error] && error.code == 1);
  Person *q = [Person new];
  q.name = @"Bob"; q.age = 7; q.friends = @[ p ];
  p.friends = @[ q, s ];
  NSArray *all = @[ p, q ];
  SAME([all valueForKey:@"name"], (@[ @"Ann", @"Bob" ]));
  SAME(([@[ p, s ] valueForKey:@"name"]), (@[ @"Ann", [NSNull null] ]));
  SAME([all valueForKeyPath:@"@sum.age"], @50);
  SAME([all valueForKeyPath:@"@avg.age"], @25);
  SAME([all valueForKeyPath:@"@max.age"], @43);
  SAME([all valueForKeyPath:@"@min.name"], @"Ann");
  SAME([all valueForKeyPath:@"@count"], @2);
  SAME([all valueForKey:@"@count"], @2);
  SAME(([@[ @1, @2, @2 ] valueForKeyPath:@"@sum.self"]), @5);
  SAME(([[@[ @1, @2, @2 ] valueForKeyPath:@"@distinctUnionOfObjects.self"]
           sortedArrayUsingSelector:@selector(compare:)]),
       (@[ @1, @2 ]));
  SAME(([@[ @[ p ], @[ q ] ] valueForKeyPath:@"@unionOfArrays.name"]), (@[ @"Ann", @"Bob" ]));
  SAME([p valueForKeyPath:@"friends.name"], (@[ @"Bob", [NSNull null] ]));
  SAME([p valueForKeyPath:@"friends.@count"], @2);
  [all setValue:@1 forKey:@"age"];
  INT(p.age + q.age, 2);
  SAME([@{@"a" : @{@"b" : @3}} valueForKeyPath:@"a.b"], @3);
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  [d setValue:@1 forKey:@"k"];
  INT(d.count, 1);
  [d setValue:nil forKey:@"k"];
  INT(d.count, 0);
  SAME(([p dictionaryWithValuesForKeys:@[ @"name", @"first" ]]), (@{@"name" : @"Ann", @"first" : [NSNull null]}));
  [p setValuesForKeysWithDictionary:@{@"name" : @"Cy", @"first" : [NSNull null]}];
  SAME(p.name, @"Cy");
  [[p mutableArrayValueForKey:@"friends"] removeObjectAtIndex:1];
  INT(p.friends.count, 1);
  check_variables();
  check_accessors();
}

// ---- KVO ----
@interface Watcher : NSObject
@property(strong) NSMutableArray *seen;
@property void *context;
@end
@implementation Watcher
- (instancetype)init { if ((self = [super init])) _seen = [NSMutableArray array]; return self; }
- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
  self.context = context;
  NSMutableString *s = [NSMutableString stringWithString:path];
  for (NSString *k in @[
         NSKeyValueChangeKindKey, NSKeyValueChangeOldKey, NSKeyValueChangeNewKey, NSKeyValueChangeIndexesKey,
         NSKeyValueChangeNotificationIsPriorKey
       ]) {
    id v = change[k];
    if ([v isKindOfClass:[NSIndexSet class]]) v = @([v firstIndex]);
    if ([v isKindOfClass:[NSArray class]])
      v = F(@"[%@]", [[v valueForKey:@"description"] componentsJoinedByString:@","]);
    if (v) [s appendFormat:@" %@=%@", k, v];
  }
  [self.seen addObject:s];
}
- (NSString *)take { NSString *s = [self.seen componentsJoinedByString:@"; "]; [self.seen removeAllObjects]; return s; }
@end
@interface Manual : NSObject
@property(nonatomic) int value;
@end
@implementation Manual
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
  return ![key isEqual:@"value"] && [super automaticallyNotifiesObserversForKey:key];
}
- (void)setValue:(int)v {
  if (v == _value) return;
  [self willChangeValueForKey:@"value"];
  _value = v;
  [self didChangeValueForKey:@"value"];
}
@end
@interface Selfish : NSObject
@property int n;
@property int got;
@end
@implementation Selfish
- (instancetype)init {
  if ((self = [super init])) [self addObserver:self forKeyPath:@"n" options:0 context:NULL];
  return self;
}
- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
  _got++;
}
- (void)dealloc { [self removeObserver:self forKeyPath:@"n"]; }
@end
// A property of each shape that a structure can have on its way to a setter.
#define SHAPES \
  SHAPE(struct { float v[1]; }, oneFloat, {{1}}) \
  SHAPE(struct { float a; float b; }, twoFloats, {1, 2}) \
  SHAPE(Colour, threeFloats, {1, 2, 3}) \
  SHAPE(struct { struct { float a; float b; } x[2]; }, fourFloats, {{{1, 2}, {3, 4}}}) \
  SHAPE(struct { float v[5]; }, fiveFloats, {{1, 2, 3, 4, 5}}) \
  SHAPE(struct { double v; }, oneDouble, {1}) \
  SHAPE(Pair, twoDoubles, {1, 2}) \
  SHAPE(struct { double v[3]; }, threeDoubles, {{1, 2, 3}}) \
  SHAPE(CGRect, rect, {{1, 2}, {3, 4}}) \
  SHAPE(CGAffineTransform, transform, {1, 2, 3, 4, 5, 6}) \
  SHAPE(Mixed, mixed, {7, 1.5f}) \
  SHAPE(struct { float f; double d; }, wide, {1.5f, 2.5}) \
  SHAPE(struct { double d; id __unsafe_unretained o; }, withObject, {2.5, @"o"}) \
  SHAPE(struct { char c[3]; }, bytes, {{1, 2, 3}}) \
  SHAPE(struct { int a; int b; int c; }, threeInts, {1, 2, 3}) \
  SHAPE(Big, big, {1, 2, 3})
#define SHAPE(type, name, ...) typedef type T_##name;
SHAPES
#undef SHAPE
@interface Shapes : NSObject
#define SHAPE(type, name, ...) @property T_##name name;
SHAPES
#undef SHAPE
@end
@implementation Shapes
@end
static void check_shapes(void) {
#define SHAPE(type, name, ...) \
  { \
    T_##name value, zero, got; \
    memset(&value, 0, sizeof value); \
    memset(&zero, 0, sizeof zero); \
    value = (T_##name)__VA_ARGS__; \
    Shapes *o = [Shapes new]; \
    Watcher *w = [Watcher new]; \
    NSValue *boxed = [NSValue valueWithBytes:&value objCType:@encode(T_##name)]; \
    [o setValue:boxed forKey:@#name]; \
    got = o.name; \
    CHECK(!memcmp(&got, &value, sizeof got)); \
    [[o valueForKey:@#name] getValue:&got]; \
    CHECK(!memcmp(&got, &value, sizeof got)); \
    o.name = zero; \
    [o addObserver:w forKeyPath:@#name options:0 context:NULL]; \
    o.name = value; \
    got = o.name; \
    CHECK(!memcmp(&got, &value, sizeof got)); \
    SAME([w take], @#name " kind=1"); \
    [o removeObserver:w forKeyPath:@#name]; \
  }
  SHAPES
#undef SHAPE
}
// An observer that goes while the change is under way, here with the notice before it, or on another thread.
@interface Leaver : NSObject { @public void (^then)(void); }
@end
@implementation Leaver
- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
  if (!change[NSKeyValueChangeNotificationIsPriorKey]) return;
  [object removeObserver:self forKeyPath:path];
  if (then) then();
}
@end
static void leave_meanwhile(void) {
  enum { PRIOR = NSKeyValueObservingOptionPrior };
  __block _Atomic BOOL over = NO, stop = NO;
  BOOL (^ends)(void) = ^{
    for (double end = NSProcessInfo.processInfo.systemUptime + 60;
         !over && NSProcessInfo.processInfo.systemUptime < end;)
      usleep(1000);
    return (BOOL)over;
  };
  Leaver *l = [Leaver new];
  Person *p = [Person new];
  Wrapped *w = [Wrapped new];
  [NSThread detachNewThreadWithBlock:^{
    [p addObserver:l forKeyPath:@"age" options:PRIOR context:NULL];
    p.age = 3;
    [w addObserver:l forKeyPath:@"items" options:PRIOR context:NULL];
    [w insertObject:@1 inItemsAtIndex:0];
    [w addObserver:l forKeyPath:@"tags" options:PRIOR context:NULL];
    [w addTagsObject:@1];
    over = YES;
  }];
  CHECK(ends());
  if (!over) return;
  CHECK(p.age == 3 && w->_items.count == 1 && w->_tags.count == 1 && object_getClass(p) == [Person class]);
  over = NO;
  __block int wrong = 0;
  [NSThread detachNewThreadWithBlock:^{
    for (int i = 0; !stop; i++) {
      p.age = i;
      wrong += p.age != i;
    }
    over = YES;
  }];
  Watcher *quiet = [Watcher new];
  for (int i = 0; i < 3000; i++) {
    [p addObserver:quiet forKeyPath:@"age" options:0 context:NULL];
    [p removeObserver:quiet forKeyPath:@"age"];
  }
  stop = YES;
  CHECK(ends());
  INT(wrong, 0);
  // The first to hear of a change lets go of the object that a longer path starts from.
  __block Person *start = [Person new];
  Address *a = start.address = [Address new];
  Watcher *far = [Watcher new];
  l->then = ^{ @autoreleasepool { start = nil; } };
  [a addObserver:l forKeyPath:@"city" options:PRIOR context:NULL];
  [start addObserver:far forKeyPath:@"address.city" options:NSKeyValueObservingOptionOld context:NULL];
  __weak Person *weak = start;
  a.city = @"Oslo";
  CHECK(weak == nil && [[far take] isEqual:@""]);
}
void check_kvo(void) {
  enum { BOTH = NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld };
  static char context;
  Person *p = [Person new];
  Watcher *w = [Watcher new];
  p.name = @"a";
  [p addObserver:w forKeyPath:@"name" options:BOTH context:&context];
  CHECK([p class] == [Person class] && object_getClass(p) != [Person class]);
  SAME(NSStringFromClass(object_getClass(p)), @"NSKVONotifying_Person");
  SAME(p.description, F(@"<Person: %p>", p));
  p.name = @"b";
  SAME([w take], @"name kind=1 old=a new=b");
  CHECK(w.context == &context);
  p.name = nil;
  SAME([w take], @"name kind=1 old=b new=<null>");
  [p setValue:@"c" forKey:@"name"];
  SAME([w take], @"name kind=1 old=<null> new=c");
  p.age = 3;
  SAME([w take], @"");
  [p removeObserver:w forKeyPath:@"name" context:&context];
  p.name = @"d";
  SAME([w take], @"");
  CHECK(object_getClass(p) == [Person class]);
  THROWS(NSRangeException, [p removeObserver:w forKeyPath:@"name"]);
  for (NSString *key in @[ @"age", @"happy", @"span", @"weight" ])
    [p addObserver:w forKeyPath:key options:NSKeyValueObservingOptionNew context:NULL];
  p.age = 5; p.happy = YES; p.span = NSMakeRange(1, 2); p.weight = 2.5;
  SAME([w take], F(@"age kind=1 new=5; happy kind=1 new=1; span kind=1 new=%@; weight kind=1 new=2.5",
                   [NSValue valueWithRange:NSMakeRange(1, 2)]));
  for (NSString *key in @[ @"age", @"happy", @"span", @"weight" ]) [p removeObserver:w forKeyPath:key];
  [p addObserver:w forKeyPath:@"age"
         options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew | NSKeyValueObservingOptionPrior
         context:NULL];
  p.age = 6;
  SAME([w take], @"age kind=1 new=5; age kind=1 notificationIsPrior=1; age kind=1 new=6");
  [p removeObserver:w forKeyPath:@"age"];
  p.first = @"A"; p.last = @"B";
  [p addObserver:w forKeyPath:@"full" options:BOTH context:NULL];
  p.last = @"C";
  SAME([w take], @"full kind=1 old=A B new=A C");
  [p removeObserver:w forKeyPath:@"full"];
  p.address = [Address new];
  p.address.city = @"Rome";
  Address *old = p.address;
  [p addObserver:w forKeyPath:@"address.city" options:BOTH context:NULL];
  p.address.city = @"Oslo";
  Address *other = [Address new];
  other.city = @"Bern";
  p.address = other;
  old.city = @"x";
  other.city = @"Paris";
  SAME([w take], @"address.city kind=1 old=Rome new=Oslo; address.city kind=1 old=Oslo new=Bern; address.city kind=1 "
                 @"old=Bern new=Paris");
  [p removeObserver:w forKeyPath:@"address.city"];
  CHECK(object_getClass(other) == [Address class]);
  p.friends = @[ @1, @2 ];
  [p addObserver:w forKeyPath:@"friends" options:BOTH context:NULL];
  NSMutableArray *m = [p mutableArrayValueForKey:@"friends"];
  [m addObject:@3];
  [m removeObjectAtIndex:0];
  m[0] = @9;
  SAME([w take],
       @"friends kind=2 new=[3] indexes=2; friends kind=3 old=[1] indexes=0; friends kind=4 old=[2] new=[9] indexes=0");
  SAME(p.friends, (@[ @9, @3 ]));
  [p removeObserver:w forKeyPath:@"friends"];
  Bare *bare = [Bare new];
  bare->_list = [NSMutableArray arrayWithObject:@1];
  bare->_group = [NSMutableSet setWithObject:@1];
  bare->_row = [NSMutableOrderedSet orderedSetWithObject:@1];
  for (NSString *key in @[ @"list", @"group", @"row" ])
    [bare addObserver:w forKeyPath:key options:BOTH context:NULL];
  m = [bare mutableArrayValueForKey:@"list"];
  [m addObject:@2];
  [m removeObjectAtIndex:0];
  SAME([w take], @"list kind=2 new=[2] indexes=1; list kind=3 old=[1] indexes=0");
  [[bare mutableSetValueForKey:@"group"] addObject:@2];
  SAME([w take], F(@"group kind=2 new=%@", [NSSet setWithObject:@2]));
  [[bare mutableOrderedSetValueForKey:@"row"] addObject:@2];
  [[bare mutableOrderedSetValueForKey:@"row"] removeObject:@1];
  SAME([w take], @"row kind=2 new=[2] indexes=1; row kind=3 old=[1] indexes=0");
  for (NSString *key in @[ @"list", @"group", @"row" ]) [bare removeObserver:w forKeyPath:key];
  Wrapped *wrapped = [Wrapped new];
  [[wrapped mutableArrayValueForKey:@"items"] addObject:@1];
  [wrapped addObserver:w forKeyPath:@"items" options:BOTH context:NULL];
  [wrapped mutableArrayValueForKey:@"items"][0] = @2;
  SAME([w take], @"items kind=3 old=[1] indexes=0; items kind=2 new=[2] indexes=0");
  [wrapped removeObserver:w forKeyPath:@"items"];
  check_shapes();
  Manual *man = [Manual new];
  [man addObserver:w forKeyPath:@"value" options:BOTH context:NULL];
  man.value = 0;
  man.value = 4;
  SAME([w take], @"value kind=1 old=0 new=4");
  [man removeObserver:w forKeyPath:@"value"];
  @autoreleasepool {
    Selfish *s = [Selfish new];
    s.n = 1;
    INT(s.got, 1);
  }
  THROWS(NSInternalInconsistencyException, ({
           [p addObserver:p forKeyPath:@"age" options:0 context:NULL];
           p.age = 1;
         }));
  [p removeObserver:p forKeyPath:@"age"];
  leave_meanwhile();
}
