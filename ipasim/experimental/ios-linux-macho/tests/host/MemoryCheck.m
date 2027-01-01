// Reference counting without ARC's help: pools, weak references, destruction order, and what ARC's entry points hand over.
// APX_NO_ARC
#include "Check.h"
#include <Block.h>

id objc_autoreleaseReturnValue(id), objc_retainAutoreleaseReturnValue(id), objc_retainAutoreleasedReturnValue(id), objc_unsafeClaimAutoreleasedReturnValue(id);
id objc_storeWeakOrNil(id *, id), objc_initWeakOrNil(id *, id), objc_loadWeak(id *);
void objc_copyWeak(id *, id *), objc_moveWeak(id *, id *), objc_storeStrong(id *, id);
id objc_getProperty(id, SEL, ptrdiff_t, BOOL);
void pthread_exit(void *) __attribute__((noreturn));

@interface NSObject (Counting) - (id)retain; - (oneway void)release; - (id)autorelease; - (unsigned long)retainCount; - (void)dealloc; @end

static _Atomic int gone;
@interface Thing : NSObject { @public id slot; } @end
@implementation Thing
- (void)dealloc { gone++; [slot release]; [super dealloc]; }
@end

static void pools(void) {
  Thing *t = [Thing new];
  void *outer = objc_autoreleasePoolPush();
  [[t retain] autorelease];
  void *inner = objc_autoreleasePoolPush();
  [[t retain] autorelease];
  [[t retain] autorelease];
  CHECK([t retainCount] == 4);
  objc_autoreleasePoolPop(inner);
  CHECK([t retainCount] == 2);
  (void)objc_autoreleasePoolPush();  // left open, as when an exception skips its pop
  [[t retain] autorelease];
  objc_autoreleasePoolPop(outer);
  CHECK([t retainCount] == 1 && gone == 0);
  outer = objc_autoreleasePoolPush();
  Thing *chain = nil;
  for (int i = 0; i < 1000; i++) { Thing *n = [Thing new]; n->slot = chain; chain = n; }
  [chain autorelease];
  objc_autoreleasePoolPop(outer);
  CHECK(gone == 1000);
  [t release];
  CHECK(gone == 1001);
}

// One that is autoreleased in its dealloc is gone when the pool empties, which must not release it again.
@interface Going : NSObject @end
@implementation Going
- (void)dealloc { gone++; [[self retain] autorelease]; [super dealloc]; }
@end
static void pool_in_dealloc(void) {
  gone = 0;
  void *pool = objc_autoreleasePoolPush();
  [[Going new] release];
  objc_autoreleasePoolPop(pool);
  CHECK(gone == 1);
}

// A thread's pool is emptied when it ends, however it ends.
static void *leaves(void *how) {
  [[Thing new] autorelease];
  if (how) pthread_exit((void *)3);
  return NULL;
}
static void thread_pools(void) {
  for (long how = 0; how < 2; how++) {
    gone = 0;
    pthread_t t;
    void *r = NULL;
    CHECK(pthread_create(&t, NULL, leaves, (void *)how) == 0);
    pthread_join(t, &r);
    CHECK((long)r == (how ? 3 : 0));
    CHECK(gone == 1);
  }
}

// ---- What a method hands to its caller without a pool ----
@interface Maker : NSObject @end
@implementation Maker
+ (id)make { return objc_autoreleaseReturnValue([Thing new]); }
+ (id)makeForwarded { return [self make]; }
@end
#define MARKED(call, claim) ({ id r_; __asm__ volatile("mov x0, %1\nmov x1, %2\nbl _objc_msgSend\nmov x29, x29\nbl _" claim "\nmov %0, x0" : "=r"(r_) : "r"([Maker class]), "r"(sel_registerName(call)) \
  : "x0", "x1", "x2", "x3", "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15", "x16", "x17", "x30", "memory", "cc", "d0", "d1", "d2", "d3", "d4", "d5", "d6", "d7", "d16", "d17", "d18", "d19", "d20", "d21", "d22", "d23", "d24", "d25", "d26", "d27", "d28", "d29", "d30", "d31"); r_; })
#define UNMARKED(call, claim) ({ id r_; __asm__ volatile("mov x0, %1\nmov x1, %2\nbl _objc_msgSend\nbl _" claim "\nmov %0, x0" : "=r"(r_) : "r"([Maker class]), "r"(sel_registerName(call)) \
  : "x0", "x1", "x2", "x3", "x4", "x5", "x6", "x7", "x8", "x9", "x10", "x11", "x12", "x13", "x14", "x15", "x16", "x17", "x30", "memory", "cc", "d0", "d1", "d2", "d3", "d4", "d5", "d6", "d7", "d16", "d17", "d18", "d19", "d20", "d21", "d22", "d23", "d24", "d25", "d26", "d27", "d28", "d29", "d30", "d31"); r_; })

static void returned(void) {
  void *pool = objc_autoreleasePoolPush();
  gone = 0;
  id a = MARKED("make", "objc_retainAutoreleasedReturnValue");
  CHECK([a retainCount] == 1);
  [a release];
  CHECK(gone == 1);
  a = MARKED("makeForwarded", "objc_retainAutoreleasedReturnValue");
  CHECK([a retainCount] == 1);
  [a release];
  CHECK(gone == 2);
  // What clang emits for iOS 16 and later has no marker.
  a = UNMARKED("make", "objc_claimAutoreleasedReturnValue");
  CHECK([a retainCount] == 1);
  [a release];
  CHECK(gone == 3);
  (void)MARKED("make", "objc_unsafeClaimAutoreleasedReturnValue");
  CHECK(gone == 4);
  // A caller that does neither gets an autoreleased object.
  a = [Maker make];
  CHECK([a retainCount] == 1 && gone == 4);
  Thing *kept = [Thing new];
  CHECK(objc_retainAutoreleaseReturnValue(kept) == kept && [kept retainCount] == 2);
  CHECK(objc_retainAutoreleasedReturnValue(kept) == kept && [kept retainCount] == 3);
  [kept release];
  objc_autoreleasePoolPop(pool);
  CHECK(gone == 5 && [kept retainCount] == 1);
  [kept release];
}

// ---- Weak references ----
@interface Dying : NSObject { @public id *location; id seen, stored; } @end
static int looked;
@implementation Dying
- (void)dealloc {
  looked++;
  seen = objc_loadWeakRetained(location);
  CHECK(seen == nil);
  id copy = (id)1;
  objc_copyWeak(&copy, location);
  CHECK(copy == nil);
  CHECK(objc_storeWeakOrNil(&stored, self) == nil && stored == nil);
  CHECK(objc_initWeakOrNil(&stored, self) == nil);
  [self retain]; [self release];  // balanced, as any helper called from here does
  [super dealloc];
}
@end
static void weak(void) {
  id w[300], other;
  Dying *d = [Dying new];
  for (int i = 0; i < 300; i++) objc_initWeak(&w[i], d);
  d->location = &w[0];
  objc_moveWeak(&other, &w[299]);
  CHECK(other == d && w[299] == nil);
  objc_copyWeak(&w[299], &other);
  CHECK(w[299] == d && other == d);
  objc_destroyWeak(&other);
  id s = objc_loadWeakRetained(&w[7]);
  CHECK(s == d && [d retainCount] == 2);
  [s release];
  [d release];
  CHECK(looked == 1);
  int left = 0;
  for (int i = 0; i < 300; i++) left += w[i] != nil;
  CHECK(left == 0);
  objc_storeWeak(&w[0], [Dying class]);  // a class never goes away
  CHECK(w[0] == (id)[Dying class]);
  objc_destroyWeak(&w[0]);
  int n = looked;
  dispatch_block_t b = Block_copy(^{ (void)n; });
  objc_initWeak(&w[1], (id)b);
  CHECK(w[1] == (id)b);
  Block_release(b);
  CHECK(w[1] == nil);
}

// ---- Overridden retain and release ----
static int retains, releases;
@interface Counted : NSObject @end
@implementation Counted
- (id)retain { retains++; return [super retain]; }
- (oneway void)release { releases++; [super release]; }
@end
@interface CountedMore : Counted @end
@implementation CountedMore @end
@interface Late : NSObject @end
@interface LateSub : Late @end
@implementation Late @end
@implementation LateSub @end
static id late_retain(id self, SEL _cmd) { retains++; return _objc_rootRetain(self); }
static void overridden(void) {
  id o = [CountedMore new], slot = nil;
  objc_storeStrong(&slot, o);
  objc_storeStrong(&slot, nil);
  CHECK(retains == 1 && releases == 1);
  objc_release(o);
  CHECK(releases == 2);
  // Added to a class whose subclass is already in use: ARC's functions must see it too.
  LateSub *l = [LateSub new];
  objc_release(objc_retain(l));
  retains = 0;
  CHECK(class_addMethod([Late class], @selector(retain), (IMP)late_retain, "@@:"));
  objc_retain(l);
  CHECK(retains == 1);
  [l release]; [l release];
}

// ---- dispatch_sync and the caller's pool: MRC code returns what a block autoreleased ----
static void across_queues(void) {
  gone = 0;
  dispatch_queue_t q = dispatch_queue_create("memory", DISPATCH_QUEUE_SERIAL);
  void *pool = objc_autoreleasePoolPush();
  __block Thing *t = nil;
  dispatch_sync(q, ^{ t = [[Thing new] autorelease]; });
  CHECK(gone == 0 && [t retainCount] == 1);
  objc_autoreleasePoolPop(pool);
  CHECK(gone == 1);
  // A block's captures go before the next block of its serial queue runs.
  int late = 0;
  for (int i = 0; i < 200; i++) {
    gone = 0;
    Thing *c = [Thing new];
    dispatch_async(q, ^{ (void)[c retainCount]; });
    [c release];
    __block int seen = 0;
    dispatch_sync(q, ^{ seen = gone; });
    late += !seen;
  }
  CHECK(late == 0);
}

int main(void) {
  if (crash_wanted("weak")) {
    static id w;
    Class c = objc_allocateClassPair([NSObject class], "FormsWeak", 0);
    class_addMethod(c, @selector(dealloc), imp_implementationWithBlock(^(id self) { objc_initWeak(&w, self); }), "v@:");
    objc_registerClassPair(c);
    [[c new] release];
    done();
  }
  pools();
  pool_in_dealloc();
  thread_pools();
  returned();
  weak();
  overridden();
  across_queues();
  done();
}
