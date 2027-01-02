#import "Check.h"
#import <objc/Protocol.h>
#import <objc/runtime.h>
@protocol Speaks <NSObject>
- (NSString *)speak;
@optional
- (void)shout;
@end
@interface Animal : NSObject <Speaks, NSCopying>
@property(copy) NSString *name;
@property(readonly) NSInteger copies;
@end
@implementation Animal { @public NSInteger _made; }
- (NSString *)speak { return [@"I am " stringByAppendingString:self.name ?: @"nobody"]; }
- (id)copyWithZone:(NSZone *)zone {
  Animal *a = [[[self class] allocWithZone:zone] init];
  a.name = self.name;
  a->_copies = _copies + 1;
  return a;
}
@end
@interface Dog : Animal
@end
@implementation Dog
- (id)first:(id)a second:(id)b { return F(@"%@+%@", a, b); }
- (void)nothing {}
@end
static int freed;
@interface Tracked : NSObject
@end
@implementation Tracked
- (void)dealloc { freed++; }
@end
static volatile int asked;
static volatile BOOL refuses;
// Not inline: the compiler leaves out a read that it knows the answer to.
static __attribute__((noinline)) id read_weak(__weak id *from) { return *from; }
static id holder;
@interface Guarded : NSObject
@end
@implementation Guarded
- (BOOL)retainWeakReference {
  asked++;
  __weak id other = holder;  // the runtime's lock is no obstacle to weak references in here
  if (holder && !other) return NO;
  return !refuses && [super retainWeakReference];
}
@end
@interface Unweak : NSObject
@end
@implementation Unweak
- (BOOL)allowsWeakReference { return !refuses; }
@end
extern id objc_storeWeakOrNil(__weak id *to, id o);
static BOOL counts_itself(id self, SEL sel) { asked++; return !refuses; }
static int loaded, initialized;
@interface Early : NSObject
@end
@implementation Early
+ (void)load { loaded++; }
+ (void)initialize { initialized++; }
@end
@interface Late : Early
@end
@implementation Late
@end

void check_objects(void) {
  NSObject *o = [NSObject new];
  CHECK([o isEqual:o] && ![o isEqual:[NSObject new]]);
  INT(o.hash, (uintptr_t)o);
  SAME(o.description, F(@"<NSObject: %p>", o));
  SAME([NSObject description], @"NSObject");
  Dog *d = [Dog new];
  d.name = @"Rex";
  CHECK([d isKindOfClass:[Animal class]] && [d isMemberOfClass:[Dog class]] && ![d isMemberOfClass:[Animal class]]);
  CHECK([Dog isSubclassOfClass:[Animal class]] && ![Animal isSubclassOfClass:[Dog class]]);
  CHECK([d conformsToProtocol:@protocol(Speaks)] && [Dog conformsToProtocol:@protocol(NSCopying)] &&
        ![d conformsToProtocol:@protocol(NSCoding)]);
  CHECK([d respondsToSelector:@selector(speak)] && ![d respondsToSelector:@selector(shout)] &&
        [Dog instancesRespondToSelector:@selector(first:second:)]);
  SAME([d performSelector:@selector(speak)], @"I am Rex");
  SAME([d performSelector:@selector(first:second:) withObject:@1 withObject:@2], @"1+2");
  Dog *copy = [d copy];
  CHECK(copy != d && [copy isMemberOfClass:[Dog class]]);
  INT(copy.copies, 1);
  SAME(NSStringFromSelector(@selector(first:second:)), @"first:second:");
  SAME(NSStringFromClass([Dog class]), @"Dog");
  CHECK(NSClassFromString(@"Dog") == [Dog class] && NSClassFromString(@"NoSuchClass") == Nil);
  CHECK(NSSelectorFromString(@"speak") == @selector(speak));
  SAME(NSStringFromProtocol(@protocol(Speaks)), @"Speaks");
  CHECK(NSProtocolFromString(@"Speaks") == @protocol(Speaks) ||
        [NSProtocolFromString(@"Speaks") isEqual:@protocol(Speaks)]);
  CHECK([Dog superclass] == [Animal class] && [d superclass] == [Animal class]);
  THROWS(NSInvalidArgumentException, [(id)d objectAtIndex:3]);
  THROWS(NSInvalidArgumentException, [d performSelector:NSSelectorFromString(@"madeUpAtRunTime")]);
  THROWS(NSInvalidArgumentException,
         [NSClassFromString(@"NSObject") performSelector:NSSelectorFromString(@"madeUpAtRunTime")]);
  @try { [(id)d objectAtIndex:3]; } @catch (NSException *e) {
    SAME(e.reason, F(@"-[Dog objectAtIndex:]: unrecognized selector sent to instance %p", d));
    CHECK(e.callStackSymbols.count > 2 &&
          [[e.callStackSymbols componentsJoinedByString:@"\n"] containsString:@"check_objects"]);
  }
  @try { [(id)[Dog class] objectAtIndex:3]; } @catch (NSException *e) {
    SAME(e.reason, F(@"+[Dog objectAtIndex:]: unrecognized selector sent to class %p", [Dog class]));
  }
  __weak id weak;
  @autoreleasepool {
    Tracked *t = [Tracked new];
    weak = t;
    CHECK(weak == t);
    t = nil;
  }
  INT(freed, 1);
  CHECK(weak == nil);
  // Who counts the references of its objects itself is asked when a weak one is read. Kotlin's runtime puts its own
  // -_tryRetain into classes that it makes while the app runs, in place of NSObject's.
  @autoreleasepool {
    Guarded *g = [Guarded new];
    holder = [NSObject new];
    weak = g;
    asked = 0;
    @autoreleasepool { CHECK(read_weak(&weak) == g && asked == 1); refuses = YES; CHECK(!read_weak(&weak)); refuses = NO; CHECK(read_weak(&weak) == g); }
    g = nil;
  }
  CHECK(weak == nil);
  @autoreleasepool {
    Unweak *u = [Unweak new];
    CHECK(objc_storeWeakOrNil(&weak, u) == u && read_weak(&weak) == u);
    refuses = YES;
    CHECK(!objc_storeWeakOrNil(&weak, u) && !read_weak(&weak));
    refuses = NO;
  }
  SEL trying = NSSelectorFromString(@"_tryRetain");
  Method usual = class_getInstanceMethod([NSObject class], trying);
  CHECK(usual != NULL);
  Class made = objc_allocateClassPair([NSObject class], "MadeCounter", 0);
  CHECK(class_addMethod(made, trying, (IMP)counts_itself, method_getTypeEncoding(usual)));
  objc_registerClassPair(made);
  @autoreleasepool {
    id c = [made new];
    weak = c;
    asked = 0;
    refuses = YES;
    CHECK(!read_weak(&weak) && asked == 1);
    refuses = NO;
  }
  @autoreleasepool { id __autoreleasing a = [Tracked new]; INT(freed, 1); CHECK([a isKindOfClass:[Tracked class]]); }
  INT(freed, 2);
  INT(loaded, 1);
  INT(initialized, 0);
  [Late new];
  INT(initialized, 2);  // Early's own and Late's inherited
  static char key;
  @autoreleasepool {
    objc_setAssociatedObject(d, &key, [Tracked new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CHECK([objc_getAssociatedObject(d, &key) isKindOfClass:[Tracked class]]);
    INT(freed, 2);
    objc_setAssociatedObject(d, &key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  INT(freed, 3);
  int n = 0;
  int (^add)(int) = ^(int x) { return x + n; };
  id block = [add copy];
  CHECK([block isKindOfClass:NSClassFromString(@"NSBlock")]);
  INT(((int (^)(int))block)(4), 4);
  CHECK([NSNull null] == [[NSNull null] copy] && [[NSNull null].description isEqual:@"<null>"]);
  Method m = class_getInstanceMethod([Dog class], @selector(first:second:));
  INT([d methodSignatureForSelector:@selector(first:second:)].numberOfArguments, 4);
  CHECK([d methodForSelector:@selector(speak)] == [Animal instanceMethodForSelector:@selector(speak)] && m);
}
void check_errors(void) {
  NSError *e =
      [NSError errorWithDomain:@"Shop" code:7
                      userInfo:@{NSLocalizedDescriptionKey : @"Sold out", NSLocalizedFailureReasonErrorKey : @"Why"}];
  SAME(e.domain, @"Shop");
  INT(e.code, 7);
  SAME(e.localizedDescription, @"Sold out");
  SAME(e.localizedFailureReason, @"Why");
  SAME(e, [NSError errorWithDomain:@"Shop" code:7 userInfo:e.userInfo]);
  SAME([NSError errorWithDomain:@"Shop" code:7 userInfo:nil].localizedDescription,
       @"The operation couldn’t be completed. (Shop error 7.)");
  SAME([NSError errorWithDomain:@"Shop" code:7 userInfo:nil].description, @"Error Domain=Shop Code=7 \"(null)\"");
  SAME([NSError errorWithDomain:NSPOSIXErrorDomain code:2 userInfo:nil].localizedDescription,
       @"The operation couldn’t be completed. No such file or directory");
  NSException *x = [NSException exceptionWithName:@"Boom" reason:@"because" userInfo:@{@"a" : @1}];
  SAME(x.name, @"Boom");
  SAME(x.description, @"because");
  BOOL finally = NO;
  @try { @throw x; } @catch (NSException *c) { CHECK(c == x); } @finally { finally = YES; }
  CHECK(finally);
  THROWS(@"Boom", [x raise]);
  THROWS(@"Named", [NSException raise:@"Named" format:@"%d", 3]);
  THROWS(NSInternalInconsistencyException, ({ void (^f)(void) = ^{ NSCAssert(1 == 2, @"no %d", 1); }; f(); }));
  NSMutableArray *a = [@[ @1, @2, @3 ] mutableCopy];
  THROWS(NSGenericException, ({ for (id v in a) [a addObject:v]; }));
}
