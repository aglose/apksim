#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "DYContainer.h"
#import "DYDefaults.h"
#import "DYProxies.h"
#import "DYRuntime.h"
#import "DYTestCase.h"
#import "Deal.h"
#import "Plugins.h"

@protocol Listener <NSObject>
- (void)heard:(NSString *)word times:(int)times;
- (BOOL)wantsMore;
@optional
- (void)area:(CGRect)rect scale:(double)scale;
- (void)nobodyHasThis:(NSString *)text;
@end

@interface Ear : NSObject <Listener>
@property (nonatomic, strong) NSMutableArray *log;
@property (nonatomic) BOOL more;
@end
@implementation Ear
- (instancetype)init {
  if ((self = [super init])) _log = [NSMutableArray array];
  return self;
}
- (void)heard:(NSString *)word times:(int)times { [self.log addObject:[NSString stringWithFormat:@"%@%d", word, times]]; }
- (BOOL)wantsMore { return self.more; }
@end
@interface BigEar : Ear
@end
@implementation BigEar
- (void)area:(CGRect)rect scale:(double)scale { [self.log addObject:@(rect.size.width * rect.size.height * scale)]; }
@end

@protocol Clock <NSObject>
- (NSString *)now;
@end
@protocol Greeter <NSObject>
- (NSString *)greet;
@end
@protocol Loop <NSObject>
@end
@interface FixedClock : NSObject <Clock>
@end
@implementation FixedClock
- (NSString *)now { return @"noon"; }
@end
@interface PoliteGreeter : NSObject <Greeter>
@property (nonatomic, strong) id<Clock, DYInject> clock;
@property (nonatomic, strong) id<NSObject> untouched;
@end
@implementation PoliteGreeter
- (NSString *)greet { return [@"Good " stringByAppendingString:self.clock.now]; }
@end

// Reports its own end, for objects tied to another object's life.
@interface Bomb : NSObject
@property (nonatomic, copy) void (^onDealloc)(void);
@end
@implementation Bomb
- (void)dealloc { if (_onDealloc) _onDealloc(); }
@end

@interface Parent : NSObject
- (NSString *)name;
- (CGRect)frameWithInset:(double)inset;
@end
@implementation Parent
- (NSString *)name { return @"parent"; }
- (CGRect)frameWithInset:(double)inset { return CGRectInset(CGRectMake(0, 0, 100, 50), inset, inset); }
@end
@interface Child : Parent
@end
@implementation Child
@end
@interface Child (Hook)
@end
@implementation Child (Hook)
- (NSString *)hook_name { return [[self hook_name] stringByAppendingString:@"+child"]; }
@end

static NSArray *Collect(id first, ...) NS_REQUIRES_NIL_TERMINATION;
static NSArray *Collect(id first, ...) {
  NSMutableArray *all = [NSMutableArray array];
  va_list list;
  va_start(list, first);
  for (id item = first; item; item = va_arg(list, id)) [all addObject:item];
  va_end(list);
  return all;
}

static NSString *Mixed(const char *types, ...) {  // d: double, i: int, @: object, r: rectangle
  NSMutableString *text = [NSMutableString string];
  va_list list, again;
  va_start(list, types);
  va_copy(again, list);
  for (const char *t = types; *t; t++) {
    if (*t == 'd') [text appendFormat:@"%g ", va_arg(list, double)];
    if (*t == 'i') [text appendFormat:@"%d ", va_arg(list, int)];
    if (*t == '@') [text appendFormat:@"%@ ", va_arg(list, id)];
    if (*t == 'r') [text appendFormat:@"%@ ", NSStringFromCGRect(va_arg(list, CGRect))];
  }
  if (types[0] == 'd') [text appendFormat:@"%g", va_arg(again, double)];  // the first one once more
  va_end(again);
  va_end(list);
  return text;
}

@interface RuntimeTests : DYTestCase
@end

@implementation RuntimeTests

- (void)testSwizzlingAnInheritedMethod {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ DYSwizzle(Child.class, @selector(name), @selector(hook_name)); });
  DYAssertEqualObjects([Child new].name, @"parent+child");
  DYAssertEqualObjects([Parent new].name, @"parent");
}

- (void)testMessageSendCasts {
  Parent *object = [Parent new];
  CGRect frame = ((CGRect(*)(id, SEL, double))objc_msgSend)(object, @selector(frameWithInset:), 5);
  DYAssertEqualObjects(NSStringFromCGRect(frame), @"{{5, 5}, {90, 40}}");
  Child *child = [Child new];
  struct objc_super up = {child, Parent.class};
  DYAssertEqualObjects(((NSString * (*)(struct objc_super *, SEL)) objc_msgSendSuper)(&up, @selector(name)), @"parent");
  NSUInteger length = ((NSUInteger(*)(id, SEL))objc_msgSend)(@"four", NSSelectorFromString(@"length"));
  DYAssertEqual(length, 4u);
  double none = ((double (*)(id, SEL))objc_msgSend)(nil, @selector(doubleValue));
  DYAssertEqual(none, 0.0);
}

- (void)testDynamicSubclass {
  Parent *object = [Parent new], *other = [Parent new];
  Class sub = objc_allocateClassPair(Parent.class, "Parent_Hooked", 0);
  if (sub) {
    class_addMethod(sub, @selector(name), imp_implementationWithBlock(^NSString *(Parent *me) {
                      struct objc_super up = {me, Parent.class};
                      NSString *name = ((NSString * (*)(struct objc_super *, SEL)) objc_msgSendSuper)(&up, @selector(name));
                      return name.uppercaseString;
                    }), "@@:");
    class_addMethod(sub, @selector(class), imp_implementationWithBlock(^Class(id me) { return Parent.class; }), "#@:");
    objc_registerClassPair(sub);
  }
  sub = objc_getClass("Parent_Hooked");
  DYAssert(object_setClass(object, sub) == Parent.class);
  DYAssertEqualObjects(object.name, @"PARENT");
  DYAssertEqualObjects(other.name, @"parent");
  DYAssert(object.class == Parent.class && object_getClass(object) == sub);
  DYAssert(objc_allocateClassPair(Parent.class, "Parent_Hooked", 0) == Nil);  // the name is taken
}

- (void)testAssociatedObjects {
  static char keyA, keyB;
  __block int gone = 0;
  @autoreleasepool {
    NSObject *host = [NSObject new];
    Bomb *bomb = [Bomb new];
    bomb.onDealloc = ^{ gone++; };
    objc_setAssociatedObject(host, &keyA, bomb, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableString *text = [@"abc" mutableCopy];
    objc_setAssociatedObject(host, &keyB, text, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [text appendString:@"def"];
    DYAssertEqualObjects(objc_getAssociatedObject(host, &keyB), @"abc");
    objc_setAssociatedObject(host, &keyB, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    DYAssert(objc_getAssociatedObject(host, &keyB) == nil);
    bomb = nil;
    DYAssertEqual(gone, 0);
  }
  DYAssertEqual(gone, 1);
}

- (void)testDynamicProperties {
  DYDefaults *defaults = [[DYDefaults alloc] initWithSuite:@"dev.apksim.dynamic.tests"];
  [defaults removeAll];
  DYAssertEqual(defaults.zoom, 0.0);
  defaults.zoom = 1.25;
  defaults.compact = YES;
  defaults.lastDeal = @"Pier";
  NSUInteger resolved = defaults.resolvedCount;
  defaults.zoom += 1;
  DYAssertEqual(defaults.zoom, 2.25);
  DYAssert(defaults.isCompact);
  DYAssertEqualObjects(defaults.lastDeal, @"Pier");
  DYAssert([defaults respondsToSelector:@selector(setLaunches:)]);
  DYAssert(defaults.resolvedCount <= resolved + 3);  // each accessor once
  DYAssert(![defaults respondsToSelector:NSSelectorFromString(@"volume")]);
  defaults.lastDeal = nil;
  DYAssert(defaults.lastDeal == nil);
}

- (void)testMulticastDelegate {
  id multicast = [DYMulticastDelegate multicastForProtocol:@protocol(Listener)];
  Ear *ear = [Ear new];
  BigEar *big = [BigEar new];
  big.more = YES;
  [multicast addDelegate:ear];
  [multicast addDelegate:big];
  @autoreleasepool {
    [multicast addDelegate:[Ear new]];  // held weakly: gone at once
  }
  [multicast heard:@"tock" times:2];
  [(id<Listener>)multicast area:CGRectMake(0, 0, 4, 5) scale:0.5];
  [(id<Listener>)multicast nobodyHasThis:@"quiet"];
  DYAssertEqualObjects(ear.log, @[ @"tock2" ]);
  DYAssertEqualObjects(big.log, (@[ @"tock2", @10 ]));
  DYAssertEqual([multicast wantsMore], YES);
  DYAssert([multicast respondsToSelector:@selector(area:scale:)]);
  DYAssert(![multicast respondsToSelector:@selector(nobodyHasThis:)]);
  [multicast removeDelegate:big];
  DYAssertEqual([multicast wantsMore], NO);
}

- (void)testRecorder {
  DYRecorder *recorder = [DYRecorder new];
  UILabel *record = [recorder recordFor:UILabel.class];
  @autoreleasepool {
    record.text = [NSString stringWithFormat:@"%d files", 12];
  }
  record.frame = CGRectMake(1, 2, 30, 40);
  record.alpha = 0.5;
  UILabel *label = [UILabel new];
  DYAssertEqual(recorder.count, 3u);
  DYAssert(label.text == nil);
  [recorder replayOn:label];
  DYAssertEqualObjects(label.text, @"12 files");
  DYAssert(CGRectEqualToRect(label.frame, CGRectMake(1, 2, 30, 40)));
  DYAssertEqual(label.alpha, 0.5);
}

- (void)testLazyAndWeakProxies {
  __block int made = 0;
  NSMutableArray *lazy = [DYLazy lazyObjectOfClass:NSMutableArray.class with:^id { made++; return [NSMutableArray array]; }];
  DYAssertEqual(made, 0);
  [lazy addObject:@"x"];
  [lazy addObject:@"y"];
  DYAssertEqual(made, 1);
  DYAssertEqual(lazy.count, 2u);
  DYAssert([lazy isKindOfClass:NSArray.class]);
  DYAssertEqualObjects([lazy componentsJoinedByString:@"-"], @"x-y");

  Ear *ear = [Ear new];
  id weakTarget = [DYWeakTarget weakTargetWithObject:ear];
  [weakTarget heard:@"a" times:1];
  DYAssertEqualObjects(ear.log, @[ @"a1" ]);
  @autoreleasepool { ear = nil; }
  [weakTarget heard:@"b" times:1];  // no crash
}

- (void)testHigherOrderMessaging {
  NSArray *names = @[ @"ines", @"mats" ];
  DYAssertEqualObjects([[names dy_collect] uppercaseString], (@[ @"INES", @"MATS" ]));
  DYAssertEqualObjects([[names dy_collect] stringByAppendingString:@"!"], (@[ @"ines!", @"mats!" ]));
}

- (void)testBlockSignatures {
  NSMethodSignature *signature = DYBlockSignature(^double(NSString *text, int count, CGSize size) { return size.width * count; });
  DYAssertEqual(signature.numberOfArguments, 4u);  // with the block itself
  DYAssertEqual(strcmp(signature.methodReturnType, @encode(double)), 0);
  DYAssertEqual(strcmp([signature getArgumentTypeAtIndex:3], @encode(CGSize)), 0);
  int bonus = 3;
  id block = ^double(NSString *text, int count, CGSize size) { return text.length + size.width * count + bonus; };
  NSArray *arguments = @[ @"four", @2, [NSValue valueWithCGSize:CGSizeMake(10, 1)] ];
  DYAssertEqualObjects(DYCallBlock(block, arguments), @27.0);
  DYAssertEqualObjects(DYCallBlock(^NSString *(id nothing, NSString *text) { return nothing ? nil : text.capitalizedString; },
                                   @[ NSNull.null, @"abc" ]), @"Abc");
}

- (void)testBlocksInDictionaries {
  __block int total = 0;
  NSMutableDictionary<NSString *, void (^)(int)> *handlers = [NSMutableDictionary dictionary];
  for (int factor = 1; factor <= 3; factor++) handlers[[@(factor) stringValue]] = [^(int value) { total += value * factor; } copy];
  handlers[@"2"](10);
  handlers[@"3"](1);
  DYAssertEqual(total, 23);
  void (^missing)(int) = handlers[@"9"];
  DYAssert(missing == nil);
}

- (void)testContainer {
  DYContainer *container = [DYContainer new];
  [container bind:@protocol(Greeter) toClass:PoliteGreeter.class];
  DYAssertThrows([container resolve:@protocol(Greeter)], DYUnboundException);
  __block int clocks = 0;
  [container bind:@protocol(Clock) shared:YES toBlock:^id(DYContainer *_) { clocks++; return [FixedClock new]; }];
  id<Greeter> one = container[@protocol(Greeter)], two = container[@protocol(Greeter)];
  DYAssertEqualObjects(one.greet, @"Good noon");
  DYAssert(one != two && ((PoliteGreeter *)one).clock == ((PoliteGreeter *)two).clock && clocks == 1);
  DYAssert(((PoliteGreeter *)one).untouched == nil);
}

- (void)testContainerCycleAndCleanUp {
  DYContainer *container = [DYContainer new];
  [container bind:@protocol(Loop) shared:NO toBlock:^id(DYContainer *c) { return [c resolve:@protocol(Loop)]; }];
  DYContainerException *caught = nil;
  int order = 0;
  @try {
    @try {
      [container resolve:@protocol(Loop)];
    } @finally {
      order = 1;
    }
  } @catch (DYContainerException *exception) {
    caught = exception;
    order = order * 10 + 2;
  } @catch (id other) {
    order = -1;
  }
  DYAssertEqual(order, 12);
  DYAssertEqualObjects(caught.path, (@[ @"Loop", @"Loop" ]));
  DYAssertEqualObjects(caught.reason, @"DYCycleException: Loop > Loop");
  [container bind:@protocol(Loop) shared:NO toBlock:^id(DYContainer *c) { return @"cut"; }];
  DYAssertEqualObjects([container resolve:@protocol(Loop)], @"cut");  // the stack was unwound
}

static int ReturnThroughFinally(NSMutableArray *log) {
  @try {
    [log addObject:@"try"];
    return 1;
  } @finally {
    [log addObject:@"finally"];
  }
}

- (void)testExceptions {
  NSMutableArray *log = [NSMutableArray array];
  DYAssertEqual(ReturnThroughFinally(log), 1);
  DYAssertEqualObjects(log, (@[ @"try", @"finally" ]));
  @try {
    @try {
      [NSException raise:@"Inner" format:@"%d of %@", 1, @"many"];
    } @catch (NSException *exception) {
      DYAssertEqualObjects(exception.reason, @"1 of many");
      @throw;  // the same object again
    }
  } @catch (NSException *exception) {
    [log addObject:exception.name];
  }
  DYAssertEqualObjects(log.lastObject, @"Inner");
  @try { @throw @"a string"; } @catch (NSException *exception) { log = nil; } @catch (NSString *text) { [log addObject:text]; }
  DYAssertEqualObjects(log.lastObject, @"a string");
  // Out of a block called by a framework.
  __block NSUInteger reached = 0;
  @try {
    [@[ @1, @2, @3 ] enumerateObjectsUsingBlock:^(NSNumber *number, NSUInteger index, BOOL *stop) {
      reached = index;
      if (index == 1) [NSException raise:NSGenericException format:@"enough"];
    }];
  } @catch (NSException *exception) {
    DYAssertEqualObjects(exception.name, NSGenericException);
  }
  DYAssertEqual(reached, 1u);
}

- (void)testSystemExceptions {
  NSArray *empty = @[];
  NSMutableArray *list = [NSMutableArray array];
  NSMutableDictionary *map = [NSMutableDictionary dictionary];
  id nothing = nil;
  DYAssertThrows([empty objectAtIndex:0], NSRangeException);
  DYAssertThrows([list addObject:nothing], NSInvalidArgumentException);
  DYAssertThrows([map setObject:nothing forKey:@"k"], NSInvalidArgumentException);
  DYAssertThrows([@"abc" substringFromIndex:4], NSRangeException);
  DYAssertThrows([(id) @"abc" objectAtIndex:0], NSInvalidArgumentException);
  DYAssertThrows([NSClassFromString(@"NSObject") performSelector:NSSelectorFromString(@"noSuchMethod")], NSInvalidArgumentException);
  @try {
    [(id) @5 count];
  } @catch (NSException *exception) {
    DYAssert([exception.reason containsString:@"count]: unrecognized selector sent to instance"]);
  }
}

- (void)testVariadics {
  DYAssertEqualObjects(Collect(@"a", @2, @[], nil), (@[ @"a", @2, @[] ]));
  DYAssertEqualObjects(Collect(nil), @[]);
  DYAssertEqualObjects(Mixed("di@d", 1.5, 7, @"x", 2.25), @"1.5 7 x 2.25 1.5");
  DYAssertEqualObjects(Mixed("irdi@", 1, CGRectMake(1, 2, 3, 4), 0.5, 9, @"end"), @"1 {{1, 2}, {3, 4}} 0.5 9 end ");
}

- (void)testInvocations {
  Parent *object = [Child new];
  SEL selector = @selector(frameWithInset:);
  NSMethodSignature *signature = [object methodSignatureForSelector:selector];
  DYAssertEqual(signature.numberOfArguments, 3u);
  DYAssertEqual(signature.methodReturnLength, sizeof(CGRect));
  NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
  invocation.selector = selector;
  double inset = 10;
  [invocation setArgument:&inset atIndex:2];
  [invocation invokeWithTarget:object];
  CGRect frame = CGRectZero;
  [invocation getReturnValue:&frame];
  DYAssert(CGRectEqualToRect(frame, CGRectMake(10, 10, 80, 30)));
  inset = 0;
  [invocation getArgument:&inset atIndex:2];
  DYAssertEqual(inset, 10.0);
}

- (void)testClassesAndProtocols {
  DYAssert(class_conformsToProtocol(Ear.class, @protocol(Listener)));
  DYAssert(![Bomb conformsToProtocol:@protocol(Listener)]);
  DYAssert([BigEar instancesRespondToSelector:@selector(area:scale:)] && ![Ear instancesRespondToSelector:@selector(area:scale:)]);
  DYAssert(class_getInstanceMethod(BigEar.class, @selector(wantsMore)) == class_getInstanceMethod(Ear.class, @selector(wantsMore)));
  Ivar variable = class_getInstanceVariable(Ear.class, "_log");
  Ear *ear = [Ear new];
  DYAssert(object_getIvar(ear, variable) == ear.log);
  DYAssertEqualObjects(@(ivar_getTypeEncoding(variable)), @"@\"NSMutableArray\"");
  DYAssert(NSClassFromString(@"NoSuchClass") == Nil);
  DYAssert(protocol_isEqual(NSProtocolFromString(@"Listener"), @protocol(Listener)));
  NSMutableArray *names = [NSMutableArray array];
  for (Class<DYPlugin> plugin in DYPluginRegistry.plugins) [names addObject:[plugin displayName]];
  DYAssertEqualObjects(names, (@[ @"Summary", @"CSV", @"Markdown" ]));  // the missing one is skipped
}

@end
