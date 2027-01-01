// Grand Central Dispatch beyond what HostCheck.m covers: target queues, inactive and suspended queues, sources, block objects,
// times, and what runs in a nested run loop.
#include "Check.h"
#include <fcntl.h>

double apx_now(void);  // runtime/apx.h
int apx_run_loop(double until, int once);
unsigned apx_run_loop_wakes(void);  // frameworks/Foundation/ApxLoop.h
int apx_run_loop_since(unsigned seen, double until, int once);
void apx_run_loop_wake(void);
void apx_main_async(void (*fn)(void *), void *ctx);

static dispatch_queue_t serial(const char *name) { return dispatch_queue_create(name, DISPATCH_QUEUE_SERIAL); }
static int gone;
@interface Tracked : NSObject @end
@implementation Tracked - (void)dealloc { gone++; } @end

static void targets(void) {
  dispatch_queue_t bottom = serial("bottom"), a = dispatch_queue_create_with_target("a", NULL, bottom), b = dispatch_queue_create("b", DISPATCH_QUEUE_CONCURRENT);
  dispatch_set_target_queue(b, bottom);
  __block int inside = 0, overlap = 0, count = 0;
  dispatch_group_t g = dispatch_group_create();
  for (int i = 0; i < 60; i++) {
    dispatch_group_async(g, i & 1 ? a : b, ^{ if (inside++) overlap++; usleep(100); count++; inside--; });
    if (i % 10 == 0) dispatch_sync(i & 1 ? b : a, ^{ if (inside++) overlap++; usleep(100); count++; inside--; });
  }
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  CHECK(overlap == 0 && count == 66);
  dispatch_sync(a, ^{ dispatch_assert_queue(a); dispatch_assert_queue(bottom); dispatch_assert_queue_not(b); });
  dispatch_group_async(g, a, ^{ dispatch_assert_queue(a); dispatch_assert_queue(bottom); });
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  // A suspended target holds back what targets it.
  dispatch_suspend(bottom);
  __block int ran = 0;
  dispatch_group_async(g, a, ^{ ran = 1; });
  usleep(20000);
  CHECK(ran == 0);
  dispatch_resume(bottom);
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  CHECK(ran == 1);
}
static void inactive(void) {
  dispatch_queue_t q = dispatch_queue_create("inactive", dispatch_queue_attr_make_initially_inactive(DISPATCH_QUEUE_SERIAL));
  dispatch_queue_t c = dispatch_queue_create("inactive", dispatch_queue_attr_make_initially_inactive(DISPATCH_QUEUE_CONCURRENT));
  __block _Atomic int ran = 0;
  dispatch_group_t g = dispatch_group_create();
  dispatch_group_async(g, q, ^{ ran++; });
  dispatch_semaphore_t both = dispatch_semaphore_create(0);
  for (int i = 0; i < 2; i++) dispatch_group_async(g, c, ^{ ran++; dispatch_semaphore_signal(both); while (ran < 3) usleep(100); });
  usleep(20000);
  CHECK(ran == 0);
  dispatch_activate(q);
  dispatch_activate(q);  // again has no effect
  dispatch_activate(c);
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0 && ran == 3);
  dispatch_suspend(q); dispatch_suspend(q);
  dispatch_group_async(g, q, ^{ ran++; });
  dispatch_resume(q);
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC)) != 0);
  dispatch_resume(q);
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0 && ran == 4);
  // ARC retains these, and the constants too.
  id attr = (id)DISPATCH_QUEUE_CONCURRENT, attr2 = (id)dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
  objc_setAssociatedObject(g, "attr", attr, OBJC_ASSOCIATION_RETAIN);
  objc_setAssociatedObject(g, "attr2", attr2, OBJC_ASSOCIATION_RETAIN);
  int rel = 5;
  dispatch_queue_t utility = dispatch_queue_create("utility", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_UTILITY, -3));
  CHECK(dispatch_queue_get_qos_class(utility, &rel) == QOS_CLASS_UTILITY && rel == -3);
  CHECK(dispatch_queue_get_qos_class(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), NULL) == QOS_CLASS_BACKGROUND);
  CHECK(!strcmp(dispatch_queue_get_label(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0)), "com.apple.root.user-interactive-qos"));
  __block int two = 0;
  dispatch_semaphore_t s = dispatch_semaphore_create(0);
  dispatch_async(utility, ^{ dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)); two++; dispatch_semaphore_signal(s); });
  dispatch_async(utility, ^{ dispatch_semaphore_signal(s); });
  dispatch_barrier_sync(utility, ^{});
  CHECK(two == 1);
}
static void times(void) {
  double start = now_ms();
  dispatch_group_t g = dispatch_group_create();
  __block double wall = 0, plain = 0;
  dispatch_queue_t q = serial("times");
  dispatch_group_enter(g);
  dispatch_after(dispatch_walltime(NULL, 80 * NSEC_PER_MSEC), q, ^{ wall = now_ms() - start; dispatch_group_leave(g); });
  dispatch_group_enter(g);
  dispatch_after(dispatch_time(dispatch_walltime(NULL, 0), 60 * NSEC_PER_MSEC), q, ^{ plain = now_ms() - start; dispatch_group_leave(g); });
  __block double swift = 0;
  dispatch_group_enter(g);
  dispatch_after(dispatch_time(~1ull, 70 * NSEC_PER_MSEC), q, ^{ swift = now_ms() - start; dispatch_group_leave(g); });  // DISPATCH_WALLTIME_NOW
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0);
  CHECK(wall >= 79 && wall < 400 && plain >= 59 && plain < 400 && swift >= 69 && swift < 400);
  CHECK(dispatch_time(DISPATCH_TIME_FOREVER, 5) == DISPATCH_TIME_FOREVER && dispatch_time(DISPATCH_TIME_NOW, INT64_MAX) == DISPATCH_TIME_FOREVER);
  start = now_ms();
  dispatch_semaphore_t s = dispatch_semaphore_create(0);
  CHECK(dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC)) != 0 && now_ms() - start >= 29);
  CHECK(dispatch_semaphore_wait(s, DISPATCH_TIME_NOW) != 0 && dispatch_semaphore_signal(s) == 0 && dispatch_semaphore_wait(s, DISPATCH_TIME_NOW) == 0);
}
static void sources(void) {
  dispatch_queue_t c = dispatch_queue_create("sources", DISPATCH_QUEUE_CONCURRENT);
  dispatch_group_t g = dispatch_group_create();
  // A handler never runs beside itself, nor beside the cancel handler, whatever the queue.
  __block _Atomic int inside = 0, overlap = 0, fired = 0;
  dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, c);
  dispatch_source_set_timer(t, DISPATCH_TIME_NOW, 2 * NSEC_PER_MSEC, 0);
  dispatch_source_set_event_handler(t, ^{ if (inside++) overlap++; fired++; usleep(9000); inside--; });
  dispatch_group_enter(g);
  dispatch_source_set_cancel_handler(t, ^{ if (inside) overlap++; dispatch_group_leave(g); });
  dispatch_resume(t);
  usleep(50000);
  dispatch_source_cancel(t);
  CHECK(dispatch_source_testcancel(t));
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0);
  CHECK(overlap == 0 && fired >= 2 && fired < 12);  // what a handler missed comes as one event
  int was = fired;
  usleep(10000);
  CHECK(fired == was);
  // Merged data.
  dispatch_queue_t q = serial("merged");
  __block uintptr_t sum = 0, last = 0, bits = 0; __block int events = 0;
  dispatch_source_t add = dispatch_source_create(SOURCE(data_add), 0, 0, q), or = dispatch_source_create(SOURCE(data_or), 0, 0, q), put = dispatch_source_create(SOURCE(data_replace), 0, 0, q);
  __unsafe_unretained dispatch_source_t add_ = add, or_ = or, put_ = put;
  dispatch_source_set_event_handler(add, ^{ sum += dispatch_source_get_data(add_); events++; });
  dispatch_source_set_event_handler(or, ^{ bits |= dispatch_source_get_data(or_); });
  dispatch_source_set_event_handler(put, ^{ last = dispatch_source_get_data(put_); });
  __block int registered = 0;
  dispatch_source_set_registration_handler(add, ^{ registered++; });
  dispatch_activate(add); dispatch_resume(or); dispatch_resume(put);
  dispatch_sync(q, ^{ for (int i = 1; i <= 10; i++) { dispatch_source_merge_data(add, i); dispatch_source_merge_data(or, 1 << i % 3); dispatch_source_merge_data(put, i); } });
  usleep(10000);
  dispatch_sync(q, ^{});
  CHECK(sum == 55 && events == 1 && bits == 7 && last == 10 && registered == 1);
  // Suspended ones keep what comes; cancelling a suspended one waits for the resume.
  dispatch_suspend(add);
  dispatch_source_merge_data(add, 5);
  usleep(5000);
  dispatch_sync(q, ^{});
  CHECK(sum == 55);
  __block int cancelled = 0;
  dispatch_source_set_cancel_handler(add, ^{ cancelled++; });
  dispatch_resume(add);
  usleep(5000);
  dispatch_sync(q, ^{});
  CHECK(sum == 60);
  dispatch_source_cancel(add); dispatch_source_cancel(add);
  dispatch_source_merge_data(add, 5);
  usleep(5000);
  dispatch_sync(q, ^{});
  CHECK(sum == 60 && cancelled == 1);
  // The usual timer: retained by its handler until it is cancelled from inside, then all of it goes.
  gone = 0;
  dispatch_group_enter(g);
  @autoreleasepool {
    __block dispatch_source_t once = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    Tracked *held = [Tracked new];
    objc_setAssociatedObject(once, "held", [Tracked new], OBJC_ASSOCIATION_RETAIN);
    dispatch_source_set_timer(once, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC), DISPATCH_TIME_FOREVER, 0);
    dispatch_source_set_event_handler(once, ^{ (void)held; dispatch_source_cancel(once); once = nil; dispatch_group_leave(g); });
    dispatch_resume(once);
  }
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0);
  usleep(5000);
  dispatch_sync(q, ^{});
  CHECK(gone == 2);
  // Rescheduled while it runs, a timer follows the new schedule only.
  __block int ticks = 0;
  t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
  dispatch_source_set_event_handler(t, ^{ ticks++; });
  dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC), NSEC_PER_MSEC, 0);
  dispatch_resume(t);
  dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), 1000 * NSEC_PER_SEC, 0);
  usleep(30000);
  CHECK(ticks == 0);
  usleep(80000);
  dispatch_sync(q, ^{});
  CHECK(ticks == 1);
  dispatch_source_cancel(t);
}
// What the other handlers captured is gone when the cancel handler runs: that may tell another thread that all of it is over.
static void cancelled(void) {
  dispatch_queue_t q = serial("cancelled");
  for (int registered = 0; registered < 2; registered++) {
    gone = 0;
    __block int before = -1;
    dispatch_semaphore_t over = dispatch_semaphore_create(0);
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    @autoreleasepool {
      Tracked *one = [Tracked new], *two = [Tracked new];
      dispatch_source_set_event_handler(t, ^{ (void)one; });
      dispatch_source_set_registration_handler(t, ^{ (void)two; });
    }
    dispatch_source_set_cancel_handler(t, ^{ before = gone; dispatch_semaphore_signal(over); });
    if (registered) dispatch_resume(t);
    dispatch_sync(q, ^{});
    dispatch_source_cancel(t);
    if (!registered) dispatch_resume(t);
    CHECK(dispatch_semaphore_wait(over, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0 && before == 2);
  }
}
static void timers(void) {
  // Set again, a timer forgets the events of before, one whose handler is queued already too.
  dispatch_queue_t q = serial("timers");
  __block int ticks = 0;
  __block uintptr_t data = 9;
  dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
  __unsafe_unretained dispatch_source_t t_ = t;
  dispatch_source_set_event_handler(t, ^{ ticks++; data = dispatch_source_get_data(t_); });
  for (int suspended = 0; suspended < 2; suspended++) {
    dispatch_suspend(q);
    dispatch_source_set_timer(t, DISPATCH_TIME_NOW, DISPATCH_TIME_FOREVER, 0);
    if (!suspended) dispatch_resume(t);
    usleep(20000);  // it fires, and its queue holds the handler back
    if (suspended) dispatch_suspend(t);
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_SEC), DISPATCH_TIME_FOREVER, 0);
    if (suspended) dispatch_resume(t);
    dispatch_resume(q);
    usleep(5000);
    dispatch_sync(q, ^{});
    CHECK(ticks == 0);
  }
  dispatch_source_set_timer(t, DISPATCH_TIME_NOW, DISPATCH_TIME_FOREVER, 0);  // and goes on with the new ones
  for (int i = 0; i < 400 && !ticks; i++) usleep(5000);
  usleep(5000);
  dispatch_sync(q, ^{});
  CHECK(ticks == 1 && data == 1);
  // FOREVER is an interval for one event; 0 is one of a nanosecond, which has as many as there is time for.
  dispatch_source_set_timer(t, DISPATCH_TIME_NOW, 0, 0);
  for (int i = 0; i < 400 && ticks < 5; i++) usleep(5000);
  dispatch_source_cancel(t);
  dispatch_sync(q, ^{});
  CHECK(ticks >= 5);
}
static void regular_files(void) {
  // A file is always ready to poll; the source is for what is left to read.
  dispatch_queue_t q = serial("files");
  char path[] = "/tmp/apksim-gcd-XXXXXX";
  int fd = mkstemp(path), out = open(path, O_WRONLY | O_APPEND);
  unlink(path);
  CHECK(write(out, "0123456789", 10) == 10);
  __block int events = 0;
  static uintptr_t seen[8];
  dispatch_source_t r = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, q);
  __unsafe_unretained dispatch_source_t r_ = r;
  dispatch_source_set_event_handler(r, ^{
    char b[4];
    if (events < 8) seen[events] = dispatch_source_get_data(r_);
    events++;
    if (read(fd, b, 4) < 0) events = 1000;
  });
  dispatch_resume(r);
  for (int i = 0; i < 200 && events < 3; i++) usleep(5000);
  usleep(100000);
  dispatch_sync(q, ^{});
  CHECK(events == 3 && seen[0] == 10 && seen[1] == 6 && seen[2] == 2);
  CHECK(write(out, "abc", 3) == 3);  // it grows
  for (int i = 0; i < 400 && events < 4; i++) usleep(5000);
  dispatch_sync(q, ^{});
  CHECK(events == 4 && seen[3] == 3);
  lseek(fd, -1, SEEK_END);  // or is read again
  for (int i = 0; i < 400 && events < 5; i++) usleep(5000);
  dispatch_sync(q, ^{});
  CHECK(events == 5 && seen[4] == 1);
  dispatch_group_t g = dispatch_group_create();
  dispatch_group_enter(g);
  dispatch_source_set_cancel_handler(r, ^{ close(fd); dispatch_group_leave(g); });
  dispatch_source_cancel(r);
  CHECK(dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0);
  close(out);
}
static void woken(void) {
  // A wake between a look at what there is to do and the wait for more ends the wait: 0, as nothing was done in it.
  // One that finds a frame timer due says 1, but not every time.
  int ended = 0;
  for (int i = 0; i < 20 && !ended; i++) {
    unsigned seen = apx_run_loop_wakes();
    dispatch_sync(dispatch_get_global_queue(0, 0), ^{ apx_run_loop_wake(); });
    ended = !apx_run_loop_since(seen, apx_now() + 1000, 1);
  }
  CHECK(ended);
  double start = apx_now();
  // One before the look does not.
  CHECK(apx_run_loop_since(apx_run_loop_wakes(), start + 0.01, 1) || apx_now() - start >= 0.01);
}
static void *on_a_thread(void *p) {
  *(_Bool *)p = dispatch_get_current_queue() == dispatch_get_global_queue(0, 0);
  return NULL;
}
static void current_queue(void) {
  dispatch_queue_t q = serial("current"), c = dispatch_queue_create("current", DISPATCH_QUEUE_CONCURRENT);
  dispatch_group_t g = dispatch_group_create();
  __block _Atomic int right = 0;
  dispatch_queue_t all[] = {q, c, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0)};
  for (int i = 0; i < 3; i++) {
    __unsafe_unretained dispatch_queue_t it = all[i];
    dispatch_group_async(g, it, ^{
      right += dispatch_get_current_queue() == it && dispatch_get_current_queue() == it;
    });
    dispatch_sync(it, ^{ right += dispatch_get_current_queue() == it; });
  }
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  CHECK(right == 6 && dispatch_get_current_queue() == dispatch_get_main_queue());
  // The guard that it was used for.
  __block int worked = 0;
  dispatch_block_t work = ^{ worked++; };
  dispatch_sync(q, ^{ if (dispatch_get_current_queue() == q) work(); else dispatch_sync(q, work); });
  CHECK(worked == 1);
  pthread_t t;
  _Bool other = 0;
  pthread_create(&t, NULL, on_a_thread, &other);
  pthread_join(t, NULL);
  CHECK(other);
  // Let go of while its last block runs, it is still one object, which can be used.
  __block int same = 0;
  @autoreleasepool {
    dispatch_queue_t last = serial("last");
    dispatch_group_async(g, last, ^{
      usleep(20000);
      dispatch_queue_t a = dispatch_get_current_queue(), b = dispatch_get_current_queue();
      same = a == b && !strcmp(dispatch_queue_get_label(a), "last");
      dispatch_group_async(g, a, ^{ same++; });
    });
  }
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  CHECK(same == 2);
}
static void set_seven(void *p) { *(int *)p = 7; }
static void add_index(void *p, size_t i) { atomic_fetch_add((_Atomic long *)p, (long)i); }
static void functions(void) {
  dispatch_queue_t c = dispatch_queue_create("functions", DISPATCH_QUEUE_CONCURRENT), q = serial("functions.serial");
  int v = 0, w = 0;
  dispatch_barrier_sync_f(c, &v, set_seven);
  dispatch_async_and_wait_f(q, &w, set_seven);
  CHECK(v == 7 && w == 7);
  _Atomic long sum = 0;
  dispatch_apply_f(100, c, &sum, add_index);
  dispatch_apply_f(100, q, &sum, add_index);
  dispatch_apply_f(100, NULL, &sum, add_index);
  CHECK(sum == 3 * 4950);
  // dispatch_apply counts as work of its queue: a barrier waits for all of it.
  __block _Atomic int working = 0; __block int beside = 0;
  dispatch_group_t g = dispatch_group_create();
  dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{ dispatch_apply(16, c, ^(size_t i) { working++; usleep(3000); working--; }); });
  while (!working) usleep(100);
  dispatch_barrier_sync(c, ^{ beside = working; });
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  CHECK(beside == 0);
  static int finalized;
  @autoreleasepool {
    dispatch_queue_t f = serial("finalized");
    dispatch_set_context(f, &finalized);
    CHECK(dispatch_get_context(f) == &finalized);
    dispatch_set_finalizer_f(f, set_seven);
    dispatch_async(f, ^{ usleep(1000); });
    dispatch_sync(f, ^{});
  }
  usleep(5000);
  CHECK(finalized == 7);
}
static void block_objects(void) {
  dispatch_queue_t q = serial("blocks");
  __block int ran = 0, notified = 0;
  dispatch_block_t b = dispatch_block_create(0, ^{ ran++; }), c = dispatch_block_create(0, ^{ ran += 100; });
  dispatch_block_notify(b, q, ^{ notified = ran; });
  dispatch_block_notify(c, q, ^{ notified += 1000; });
  dispatch_suspend(q);
  dispatch_async(q, b);
  dispatch_async(q, c);
  CHECK(dispatch_block_wait(b, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_MSEC)) != 0);
  dispatch_block_cancel(c);
  dispatch_resume(q);
  CHECK(dispatch_block_wait(b, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0);
  usleep(2000);
  dispatch_sync(q, ^{});
  CHECK(ran == 1 && notified == 1001 && dispatch_block_testcancel(c) && !dispatch_block_testcancel(b));
  // A group that is used again tells each round apart.
  dispatch_group_t g = dispatch_group_create();
  __block int rounds = 0;
  for (int i = 0; i < 50; i++) {
    dispatch_group_enter(g);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ dispatch_group_leave(g); });
    dispatch_group_notify(g, q, ^{ rounds++; });
    dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  }
  dispatch_sync(q, ^{});
  usleep(2000);
  dispatch_sync(q, ^{});
  CHECK(rounds == 50);
}

// ---- The main queue ----
static int step, nested;
static void host_work(void *p) { step = 2; }
static void on_main(void) {
  dispatch_queue_t m = dispatch_queue_create_with_target("on main", NULL, dispatch_get_main_queue());
  dispatch_queue_t bg = serial("background");
  __block int ok = 0;
  dispatch_group_t g = dispatch_group_create();
  dispatch_group_async(g, m, ^{ if (pthread_main_np()) ok++; dispatch_assert_queue(dispatch_get_main_queue()); });
  dispatch_group_async(g, bg, ^{ dispatch_sync(m, ^{ if (pthread_main_np()) ok++; }); });
  dispatch_group_notify(g, dispatch_get_main_queue(), ^{
    CHECK(ok == 2);
    // A run loop run inside a block of the main queue does not start the next block, as on iOS: that queue is serial. Timers and
    // the frameworks' own work go on.
    dispatch_async(dispatch_get_main_queue(), ^{ nested = step; CHECK(nested == 3); done(); });
    dispatch_after(DISPATCH_TIME_NOW, dispatch_get_main_queue(), ^{ step = 9; });
    apx_main_async(host_work, NULL);
    apx_run_loop(apx_now() + 0.05, 0);
    CHECK(step == 2 && nested == 0);
    step = 3;
  });
}

static void add_one(void *n) { atomic_fetch_add((_Atomic int *)n, 1); }
static void add_ten(void *n) { atomic_fetch_add((_Atomic int *)n, 10); }
static void add_place(void *n, size_t i) { atomic_fetch_add((_Atomic int *)n, (int)i); }
static void with_functions(void) {  // what C files use, with the counts they keep themselves
  static _Atomic int n;
  dispatch_queue_t q = dispatch_queue_create("f", DISPATCH_QUEUE_CONCURRENT), global = dispatch_get_global_queue(0, 0);
  dispatch_group_t group = dispatch_group_create();
  for (int i = 0; i < 20; i++) dispatch_group_async_f(group, q, &n, add_one);
  dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
  CHECK(n == 20);
  dispatch_semaphore_t up = dispatch_semaphore_create(0);
  dispatch_group_enter(group);
  dispatch_group_notify_f(group, q, &n, add_ten);
  dispatch_group_notify(group, q, ^{ dispatch_barrier_async(q, ^{ dispatch_semaphore_signal(up); }); });
  CHECK(n == 20);
  dispatch_group_leave(group);
  dispatch_semaphore_wait(up, DISPATCH_TIME_FOREVER);
  CHECK(n == 30);
  dispatch_barrier_async_f(q, &n, add_ten);
  dispatch_barrier_sync_f(q, &n, add_one);
  CHECK(n == 41);
  dispatch_apply_f(5, global, &n, add_place);
  CHECK(n == 51);
  dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), q, &n, add_one);
  static dispatch_once_t once;
  dispatch_once_f(&once, &n, add_ten);
  dispatch_once_f(&once, &n, add_ten);
  CHECK(n == 61);
  for (int i = 0; i < 200 && n != 62; i++) usleep(10000);
  CHECK(n == 62);
  static _Atomic int ended;
  @autoreleasepool {
    dispatch_queue_t mine = dispatch_queue_create("ended", NULL);
    dispatch_set_context(mine, (void *)&ended);
    dispatch_set_finalizer_f(mine, add_one);
    dispatch_async(mine, ^{ usleep(20000); });  // the queue lives until its work is done
  }
  CHECK(ended == 0);
  for (int i = 0; i < 200 && !ended; i++) usleep(10000);
  CHECK(ended == 1);
}

int main(void) {
  if (crash_wanted("once")) {
    static dispatch_once_t token;
    static void (^again)(void);
    again = ^{ dispatch_once(&token, again); };
    again();
  }
  if (crash_wanted("target")) {
    dispatch_queue_t bottom = serial("bottom"), a = dispatch_queue_create_with_target("a", NULL, bottom);
    dispatch_sync(a, ^{ dispatch_sync(bottom, ^{}); });
  }
  targets();
  inactive();
  times();
  sources();
  cancelled();
  timers();
  woken();
  regular_files();
  current_queue();
  functions();
  with_functions();
  block_objects();
  on_main();
  dispatch_main();
}
