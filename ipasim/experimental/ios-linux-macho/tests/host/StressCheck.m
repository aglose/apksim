// Races: the same calls as the other checks, from several threads at once, for as long as a race needs to show.
#include "Check.h"
#include <glob.h>

IMP class_getMethodImplementation(Class, SEL);
enum { THREADS = 6 };
static _Atomic int stop;
static void together(void (^work)(long thread)) {
  pthread_t t[THREADS];
  for (long i = 0; i < THREADS; i++) {
    void *(^run)(void) = ^void *{ work(i); return NULL; };
    extern void *run_block(void *);
    pthread_create(&t[i], NULL, run_block, (__bridge_retained void *)[run copy]);
  }
  for (int i = 0; i < THREADS; i++) pthread_join(t[i], NULL);
}
void *run_block(void *b) { void *(^run)(void) = (__bridge_transfer id)b; return run(); }
#define SEND(type, o, s) ((type (*)(id, SEL))objc_msgSend)(o, s)

// ---- Methods replaced while others send ----
@interface Hot : NSObject - (int)one; - (int)two; @end
@implementation Hot - (int)one { return 1; } - (int)two { return 2; } @end
@interface HotSub : Hot @end
@implementation HotSub @end
static int zero_imp(id self, SEL _cmd) { return 1000; }
static int one_imp(id self, SEL _cmd) { return 1001; }

static void swizzled(void) {
  Hot *h = [HotSub new];
  SEL sel = sel_registerName("changing");
  class_addMethod([Hot class], sel, (IMP)zero_imp, "i@:");
  stop = 0;
  __block _Atomic int bad = 0;
  dispatch_group_t g = dispatch_group_create();
  for (int i = 0; i < THREADS; i++) dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{
    while (!stop) {
      int v = SEND(int, h, sel), a = [h one], b = [h two];
      if (v < 1000 || v > 1001 || a < 1 || a > 2 || b < 1 || b > 2) bad++;
    }
  });
  int stale = 0;
  Method m1 = class_getInstanceMethod([Hot class], @selector(one)), m2 = class_getInstanceMethod([Hot class], @selector(two));
  double end = now_ms() + 1200;
  int i = 0;
  for (; now_ms() < end; i++) {
    class_replaceMethod([Hot class], sel, (IMP)(i & 1 ? zero_imp : one_imp), "i@:");
    if (SEND(int, h, sel) != (i & 1 ? 1000 : 1001)) stale++;
    usleep(20);
    if (SEND(int, h, sel) != (i & 1 ? 1000 : 1001)) stale++;  // now from a cache that a sender may have filled
    method_exchangeImplementations(m1, m2);
    if ([h one] != (i & 1 ? 1 : 2)) stale++;
  }
  stop = 1;
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  CHECK(bad == 0);
  CHECK(stale == 0);
  CHECK(i > 100);
}

// ---- Weak references read while the object dies ----
static _Atomic long alive;
@interface Marked : NSObject { @public long magic; } @end
@implementation Marked
- (instancetype)init { magic = 0x600d; alive++; return self; }
- (void)dealloc { magic = 0xdead; alive--; }
@end
@interface Holder : NSObject { @public __weak Marked *weak; } @end
@implementation Holder @end

static void dying(void) {
  enum { SLOTS = 8, ROUNDS = 4000 };
  __block _Atomic int bad = 0;
  Holder *holders[SLOTS];
  for (int i = 0; i < SLOTS; i++) holders[i] = [Holder new];
  Holder *__strong *h = holders;
  stop = 0;
  dispatch_group_t g = dispatch_group_create();
  for (int i = 0; i < 4; i++) dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{
    for (unsigned n = i; !stop; n++) {
      Marked *m = h[n % SLOTS]->weak;
      if (!m) continue;
      if (m->magic != 0x600d) bad++;
      __weak Marked *again = m;
      if (again != m) bad++;
    }
  });
  dispatch_apply(2, dispatch_get_global_queue(0, 0), ^(size_t t) {
    for (int r = 0; r < ROUNDS; r++) @autoreleasepool {
      Marked *m = [Marked new];
      for (size_t i = t; i < SLOTS; i += 2) h[i]->weak = m;  // each slot has one writer
    }
  });
  stop = 1;
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  CHECK(bad == 0);
  CHECK(alive == 0);
  for (int i = 0; i < SLOTS; i++) CHECK(h[i]->weak == nil);
}

// ---- Counts, associations and locks shared by threads ----
@interface Atomic : NSObject @property(atomic, strong) Marked *object; @property(atomic, copy) dispatch_block_t block; @end
@implementation Atomic @end
static void shared(void) {
  Marked *m = [Marked new];
  Atomic *a = [Atomic new];
  __block long guarded = 0;
  __block _Atomic int bad = 0;
  static char keys[4];
  @autoreleasepool { together(^(long t) {
    for (int i = 0; i < 3000; i++) @autoreleasepool {
      __strong id x = m, y = m;
      (void)x; (void)y;
      objc_setAssociatedObject(m, &keys[i & 3], [Marked new], OBJC_ASSOCIATION_RETAIN);
      Marked *v = objc_getAssociatedObject(m, &keys[i + 1 & 3]);
      if (v && v->magic != 0x600d) bad++;
      a.object = [Marked new];
      Marked *o = a.object;
      if (o->magic != 0x600d) bad++;
      int n = i;
      a.block = ^{ if (n < 0) bad++; };
      a.block();
      @synchronized(m) { guarded++; }
    }
  }); }
  CHECK(bad == 0 && guarded == 3000 * THREADS);
  a.object = nil;
  CHECK(alive == 5);  // m and one for each key
  objc_removeAssociatedObjects(m);
  CHECK(alive == 1);
  m = nil;
  CHECK(alive == 0);
}

// ---- First use of a class from every thread ----
static _Atomic int inits, ready[200];
static void first_uses(void) {
  static Class c[200];
  for (int i = 0; i < 200; i++) {
    char name[32];
    snprintf(name, sizeof name, "First%d", i);
    Class made = c[i] = objc_allocateClassPair(i % 4 ? c[i - 1] : [NSObject class], name, 0);
    class_addMethod(object_getClass(made), sel_registerName("initialize"), imp_implementationWithBlock(^(Class self) { inits++; usleep(200); if (self == made) ready[i] = 1; }), "v@:");
    class_addMethod(object_getClass(made), sel_registerName("ready"), imp_implementationWithBlock(^(Class self) { return (int)ready[i]; }), "i@:");
    objc_registerClassPair(made);
  }
  __block _Atomic int early = 0;
  together(^(long t) { for (int i = 0; i < 200; i++) if (!SEND(int, c[i], sel_registerName("ready"))) early++; });
  CHECK(early == 0);
  CHECK(inits == 200);
}

// ---- GCD ----
static void timers(void) {
  enum { MANY = 10000 };
  __block _Atomic int fired = 0, wrong = 0;
  dispatch_group_t g = dispatch_group_create();
  dispatch_queue_t serial = dispatch_queue_create("stress.timers", NULL);
  double start = now_ms();
  uint64_t base = dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC);
  __block uint64_t last = 0;
  for (int i = 0; i < MANY; i++) {
    uint64_t at = base + (uint64_t)(i * 7919 % MANY) * 40000;  // over 400 ms, in no order
    dispatch_group_enter(g);
    // On a busy machine some are due before they are queued: those run at once, like dispatch_async, ahead of earlier ones.
    BOOL late = dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC) >= at;
    dispatch_after(at, serial, ^{ if (!late) { if (at < last) wrong++; last = at; } fired++; dispatch_group_leave(g); });
  }
  double queued = now_ms() - start;
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0);
  double all = now_ms() - start;
  printf("10000 timers: queued in %.0f ms, done after %.0f ms (due after 1000)\n", queued, all);
  CHECK(fired == MANY && wrong == 0);
  CHECK(all < 4000);
}
static void main_timers(void) {
  enum { MANY = 10000 };
  static int fired, wrong;
  static uint64_t last;
  dispatch_group_t g = dispatch_group_create();
  double start = now_ms();
  uint64_t base = dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC);
  for (int i = 0; i < MANY; i++) {
    uint64_t at = base + (uint64_t)(i * 7919 % MANY) * 40000;
    dispatch_group_enter(g);
    BOOL late = dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC) >= at;  // as above
    dispatch_after(at, dispatch_get_main_queue(), ^{ if (!late) { if (at < last) wrong++; last = at; } fired++; dispatch_group_leave(g); });
  }
  double queued = now_ms() - start;
  dispatch_group_notify(g, dispatch_get_main_queue(), ^{
    double all = now_ms() - start;
    printf("10000 timers on the main queue: queued in %.0f ms, done after %.0f ms (due after 800), %d out of order\n", queued, all, wrong);
    CHECK(fired == MANY && wrong == 0);
    CHECK(all < 4000);
    done();
  });
}
static void blocked(void) {
  // Each serial queue can block a thread of its own; those of the global queues have a limit.
  enum { MANY = 200 };
  dispatch_semaphore_t s = dispatch_semaphore_create(0);
  dispatch_group_t g = dispatch_group_create();
  __block _Atomic int waiting = 0;
  for (int i = 0; i < MANY; i++) {
    dispatch_queue_t q = dispatch_queue_create("stress.blocked", NULL);
    dispatch_group_async(g, q, ^{ waiting++; dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER); });
  }
  dispatch_queue_t last = dispatch_queue_create("stress.last", NULL);
  double start = now_ms();
  dispatch_group_async(g, last, ^{
    while (waiting < MANY && now_ms() - start < 5000) usleep(1000);
    for (int i = 0; i < MANY; i++) dispatch_semaphore_signal(s);
  });
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC)) == 0);
  CHECK(waiting == MANY);
  for (int i = 0; i < MANY; i++) dispatch_semaphore_signal(s);  // lets go of what is left
}
static void hierarchy(void) {
  dispatch_queue_t bottom = dispatch_queue_create("stress.bottom", NULL), q[THREADS];
  for (int i = 0; i < THREADS; i++) q[i] = dispatch_queue_create_with_target("stress.leaf", i & 1 ? DISPATCH_QUEUE_CONCURRENT : NULL, bottom);
  dispatch_queue_t __strong *qs = q;
  __block long count = 0;
  __block _Atomic int inside = 0, overlap = 0;
  dispatch_group_t g = dispatch_group_create();
  void (^one)(void) = ^{ if (inside++) overlap++; count++; if (count % 64 == 0) usleep(20); inside--; };
  together(^(long t) {
    for (int i = 0; i < 400; i++) {
      dispatch_group_async(g, qs[(t + i) % THREADS], one);
      if (i % 4 == 0) dispatch_sync(qs[(t + i) % THREADS], one);
      if (i % 16 == 0) dispatch_barrier_async(qs[t], ^{ one(); });
    }
  });
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  for (int i = 0; i < THREADS; i++) dispatch_barrier_sync(q[i], ^{});
  CHECK(overlap == 0);
  CHECK(count == THREADS * (400 + 100 + 25));
}
static void readers_writers(void) {
  dispatch_queue_t q = dispatch_queue_create("stress.rw", DISPATCH_QUEUE_CONCURRENT);
  __block long a = 0, b = 0;
  __block _Atomic int torn = 0;
  together(^(long t) {
    for (int i = 0; i < 1000; i++) {
      if (i % 5 == t % 5) dispatch_barrier_async(q, ^{ a++; b++; });
      else if (i % 50 == 7) dispatch_barrier_sync(q, ^{ a++; b++; });
      else dispatch_sync(q, ^{ if (a != b) torn++; });
    }
  });
  dispatch_barrier_sync(q, ^{});
  CHECK(torn == 0 && a == b && a >= 1000);
}
static void short_lived(void) {
  __block _Atomic int ran = 0;
  dispatch_group_t g = dispatch_group_create();
  together(^(long t) {
    for (int i = 0; i < 300; i++) @autoreleasepool {
      dispatch_queue_t q = dispatch_queue_create("stress.short", i & 1 ? DISPATCH_QUEUE_CONCURRENT : NULL);
      for (int k = 0; k < 3; k++) dispatch_group_async(g, q, ^{ ran++; });
      dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
      dispatch_source_set_timer(s, DISPATCH_TIME_NOW, NSEC_PER_MSEC, 0);
      dispatch_source_set_event_handler(s, ^{ (void)ran; });
      dispatch_group_enter(g);
      dispatch_source_set_cancel_handler(s, ^{ dispatch_group_leave(g); });
      dispatch_resume(s);
      if (i % 3) usleep(100);
      dispatch_source_cancel(s);
    }
  });
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0);
  CHECK(ran == THREADS * 300 * 3);
}

// ---- Block objects cancelled at the moment they end ----
static void cancelled(void) {
  dispatch_queue_t q = dispatch_queue_create("stress.cancel", NULL);
  static _Atomic int running;
  int lost = 0;
  double end = now_ms() + 800;
  for (int i = 0; now_ms() < end; i++) @autoreleasepool {
    running = 0;
    dispatch_block_t b = dispatch_block_create(0, ^{ running = 1; });
    dispatch_async(q, b);
    while (!running) {}
    for (volatile int wait = i % 64; wait; wait--) {}
    dispatch_block_cancel(b);
    dispatch_sync(q, ^{});
    lost += !dispatch_block_testcancel(b);
  }
  CHECK(lost == 0);
}

// ---- Text drawn while another thread opens fonts ----
typedef struct ApxFont ApxFont;  // runtime/apx.h
ApxFont *apx_font(const char *family, int weight, int italic);
double apx_text_width(ApxFont *, double, const uint16_t *, size_t, double *);
void apx_text_draw(void *cr, ApxFont *font, double size, const uint16_t *text, size_t n, double x, double baseline);
void *cairo_image_surface_create(int format, int width, int height), *cairo_create(void *surface);
void cairo_destroy(void *cr), cairo_surface_destroy(void *surface);
static void fonts(void) {
  glob_t found;
  if (glob("/usr/share/fonts/truetype/*/*.ttf", 0, NULL, &found) || !found.gl_pathc) {
    printf("no font files to open\n");
    return;
  }
  ApxFont *font = apx_font("system", 400, 0);
  // Vowel before the base in the drawing, after it in the string. A Bengali
  // split vowel needs two glyphs. Neither is a separate caret position.
  uint16_t syllables[] = {0x915, 0x93f, 0x995, 0x9cb, 0x0e01, 0x0e49, 'A'};
  double advances[7];
  double width = apx_text_width(font, 18, syllables, 7, advances);
  CHECK(advances[0] > 0 && advances[1] == 0 && advances[2] > 0 && advances[3] == 0);
  CHECK(advances[4] > 0 && advances[5] == 0 && advances[6] > 0);
  double sum = advances[0] + advances[2] + advances[4] + advances[6];
  CHECK(width > sum - 0.001 && width < sum + 0.001);
  void *canvas = cairo_image_surface_create(0, 200, 48), *context = cairo_create(canvas);
  apx_text_draw(context, font, 18, syllables, 7, 0, 32);
  cairo_destroy(context);
  cairo_surface_destroy(canvas);
  uint16_t text[64];
  for (int i = 0; i < 64; i++) text[i] = i & 1 ? 0x2603 : 'A';  // from two fonts, so that each letter is drawn alone
  const uint16_t *letters = text;
  stop = 0;
  dispatch_group_t g = dispatch_group_create();
  for (int i = 0; i < THREADS; i++) dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{
    void *surface = cairo_image_surface_create(0, 64, 16), *cr = cairo_create(surface);
    while (!stop) apx_text_draw(cr, font, 12, letters, 64, 0, 12);
    cairo_destroy(cr);
    cairo_surface_destroy(surface);
  });
  // The list of files grows by doubling. A file has as many names as there are ways to write its folder.
  const char *path = found.gl_pathv[0], *name = strrchr(path, '/');
  int bad = 0;
  for (int i = 0; i < 1200; i++) {
    char other[1024];
    int at = snprintf(other, sizeof other, "%.*s", (int)(name - path), path);
    for (int bit = 0; bit < 11; bit++) at += snprintf(other + at, sizeof other - (size_t)at, i >> bit & 1 ? "/." : "/");
    snprintf(other + at, sizeof other - (size_t)at, "%s", name);
    usleep(200);  // the others are drawing again
    bad += !apx_font(other, 400, 0);
  }
  stop = 1;
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  globfree(&found);
  CHECK(bad == 0);
}

#define TIMED(f) do { double t_ = now_ms(); f(); printf("%s: %.0f ms\n", #f, now_ms() - t_); fflush(stdout); } while (0)
int main(void) {
  TIMED(swizzled);
  TIMED(dying);
  TIMED(shared);
  TIMED(first_uses);
  TIMED(readers_writers);
  TIMED(short_lived);
  TIMED(hierarchy);
  TIMED(blocked);
  TIMED(timers);
  TIMED(cancelled);
  TIMED(fonts);
  main_timers();
  dispatch_main();
}
