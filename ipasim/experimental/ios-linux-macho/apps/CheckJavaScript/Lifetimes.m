// Who keeps whom: contexts, values, wrappers, managed values, cycles between the two worlds, and threads.
#include "Check.h"
#import <stdatomic.h>

static atomic_int alive;
@protocol NodeExport <JSExport>
@property (nonatomic, strong) id next;
@property (nonatomic) JSValue *handler;
@end
@interface Node : NSObject <NodeExport> {
  JSManagedValue *_managed;
}
@end
@implementation Node
@synthesize next = _next;
- (instancetype)init { alive++; return [super init]; }
- (void)dealloc { alive--; }
- (JSValue *)handler { return _managed.value; }
- (void)setHandler:(JSValue *)v {
  JSVirtualMachine *vm = JSContext.currentContext.virtualMachine ?: v.context.virtualMachine;
  if (_managed) [vm removeManagedReference:_managed withOwner:self];
  _managed = [JSManagedValue managedValueWithValue:v andOwner:self];
}
@end
static void collect(JSContext *c) { JSGarbageCollect(c.JSGlobalContextRef); }

static void contexts(void) {
  __weak JSContext *weak;
  __weak JSVirtualMachine *machine;
  JSValue *value;
  @autoreleasepool {
    JSContext *c = [[JSContext alloc] init];
    weak = c;
    machine = c.virtualMachine;
    c[@"n"] = [Node new];
    value = [c evaluateScript:@"({k: 1})"];
    CHECK([JSContext contextWithJSGlobalContextRef:c.JSGlobalContextRef] == c && value.context == c);
  }
  CHECK(weak && [value[@"k"] toInt32] == 1 && alive == 1);  // a value keeps its context
  @autoreleasepool { value = nil; }
  CHECK(!weak && !machine && !alive);
  // A context that the C interface made.
  JSGlobalContextRef ref = JSGlobalContextCreate(NULL);
  @autoreleasepool {
    JSContext *c = [JSContext contextWithJSGlobalContextRef:ref];
    c[@"x"] = @4;
    CHECK([JSContext contextWithJSGlobalContextRef:ref] == c);
  }
  @autoreleasepool { CHECK([[JSContext contextWithJSGlobalContextRef:ref][@"x"] toInt32] == 4); }
  JSGlobalContextRelease(ref);
}
static void wrappers(void) {
  JSContext *c = [[JSContext alloc] init];
  @autoreleasepool {
    c[@"n"] = [Node new];
    [c evaluateScript:@"for (let i = 0; i < 100; i++) { let t = n; }"];
  }
  CHECK(alive == 1);
  @autoreleasepool { [c evaluateScript:@"n = null"]; collect(c); }
  CHECK(!alive);
  @autoreleasepool {
    c[@"make"] = ^{ return [Node new]; };
    [c evaluateScript:@"for (let i = 0; i < 3000; i++) make()"];
    collect(c);
  }
  CHECK(alive < 10);
  @autoreleasepool { [c evaluateScript:@"let a = make(), b = make(); a.link = b; b.link = a; a = b = null"]; collect(c); }
  CHECK(!alive);
}
static void managed(void) {
  JSContext *c = [[JSContext alloc] init];
  @autoreleasepool {
    // The handler of an object that scripts hold refers to that object: with a managed value both go when the scripts let go.
    c[@"n"] = [Node new];
    [c evaluateScript:@"(() => { let mine = n; n.handler = () => mine })()"];
    collect(c);
    CHECK(gives(c, @"n.handler() === n", @"true"));
  }
  @autoreleasepool { collect(c); CHECK(gives(c, @"n.handler() === n", @"true")); }
  @autoreleasepool { [c evaluateScript:@"n = null"]; collect(c); }
  CHECK(!alive);

  // A chain: the script holds the first, the app's objects hold each other, and the last one has a value.
  Node *second = [Node new];
  JSManagedValue *value;
  @autoreleasepool {
    c[@"first"] = [Node new];
    Node *first = c[@"first"].toObject;
    first.next = second;
    [c.virtualMachine addManagedReference:second withOwner:first];
    value = [JSManagedValue managedValueWithValue:[c evaluateScript:@"({far: 1})"] andOwner:second];
  }
  @autoreleasepool { collect(c); }
  @autoreleasepool { CHECK([value.value[@"far"] toInt32] == 1); }
  @autoreleasepool { [c evaluateScript:@"first = null"]; collect(c); }
  @autoreleasepool { CHECK(!value.value && alive == 1); }
  second = nil;

  // Without an owner, only as long as something else in JavaScript has it; and not without its context.
  JSManagedValue *alone, *number;
  @autoreleasepool {
    alone = [JSManagedValue managedValueWithValue:[c evaluateScript:@"var held = {}; held"]];
    number = [[JSManagedValue alloc] initWithValue:[c evaluateScript:@"'text'"]];
    collect(c);
    CHECK(alone.value.isObject);
  }
  @autoreleasepool { [c evaluateScript:@"held = null"]; collect(c); }
  @autoreleasepool { CHECK(!alone.value && [number.value.toString isEqual:@"text"] && !JSManagedValue.new.value); }
  @autoreleasepool { c = nil; }
  CHECK(!number.value && !alive);
}
static void threads(void) {
  JSContext *c = [[JSContext alloc] init];
  __block int plain = 0;  // only one thread at a time is inside
  c[@"count"] = ^{ plain++; };
  c[@"Node"] = ^{ return [Node new]; };
  @autoreleasepool { [c evaluateScript:@"var total = 0; function work(n) { let keep = []; for (let i = 0; i < n; i++) { total++; count(); keep.push(Node()) } return keep.length }"]; }
  dispatch_apply(8, dispatch_get_global_queue(0, 0), ^(size_t i) {
    for (int k = 0; k < 25; k++) @autoreleasepool {
      JSValue *f = c[@"work"], *r = [f callWithArguments:@[@5]];
      if (r.toInt32 != 5) CHECK(NO);
      if (k % 10 == 0) collect(c);
    }
  });
  CHECK(plain == 1000 && [c[@"total"] toInt32] == 1000);
  // Machines are independent of each other.
  __block atomic_int good = 0;
  dispatch_apply(4, dispatch_get_global_queue(0, 0), ^(size_t i) {
    @autoreleasepool {
      JSContext *own = [[JSContext alloc] init];
      own[@"i"] = @(i);
      if ([[own evaluateScript:@"let s = 0; for (let k = 0; k < 2000; k++) s += i; s"] toInt32] == (int)i * 2000) good++;
    }
  });
  CHECK(good == 4);
  @autoreleasepool { collect(c); }
  CHECK(!alive);
}
// One owner of many: each comes and goes without a look at all others.
// How long it takes for one of n values.
static double lives(int n) {
  JSContext *c = [[JSContext alloc] init];
  JSVirtualMachine *vm = c.virtualMachine;
  Node *owner = [Node new];
  c[@"owner"] = owner;
  NSMutableArray *all = [NSMutableArray array];
  double start = seconds();
  @autoreleasepool {
    JSValue *f = [c evaluateScript:@"(i => ({i}))"];
    for (int i = 0; i < n; i++) @autoreleasepool { [all addObject:[JSManagedValue managedValueWithValue:[f callWithArguments:@[@(i)]] andOwner:owner]]; }
  }
  collect(c);
  @autoreleasepool { CHECK([[(JSManagedValue *)all[n - 1] value][@"i"] toInt32] == n - 1); }
  @autoreleasepool { for (int i = 0; i < n / 2; i++) [vm removeManagedReference:all[i] withOwner:owner]; }
  collect(c);
  @autoreleasepool { CHECK(![all[n / 2 - 1] value] && [all[n / 2] value]); }
  @autoreleasepool { [all removeAllObjects]; }
  return (seconds() - start) / n;
}
// Eight times as many do not take much longer each: how fast the machine is says nothing.
static void many(void) {
  double few = INFINITY, much = INFINITY;
  for (int again = 0; again < 4 && (again < 2 || much >= 3 * few); again++) few = MIN(few, lives(1000)), much = MIN(much, lives(8000));
  CHECK(much < 3 * few);
  if (much >= 3 * few) printf("a managed value took %.1f us of 1000 and %.1f us of 8000\n", few * 1e6, much * 1e6);
}
void check_lifetimes(void) {
  @autoreleasepool { contexts(); }
  @autoreleasepool { wrappers(); }
  @autoreleasepool { managed(); }
  @autoreleasepool { many(); }
  @autoreleasepool { threads(); }
  CHECK(!alive);
}
