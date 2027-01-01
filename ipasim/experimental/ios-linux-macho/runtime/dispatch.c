// The main run loop and Grand Central Dispatch.
//
// Each dispatch object is an Objective-C object (ARC retains it, collections hold it) whose one field points at a
// reference-counted C struct; queued work holds its own reference, so a queue released while busy finishes its work.
#include "host.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <poll.h>
#include <sys/eventfd.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static struct timespec abs_time(double t) {
  if (t > 4e9) t = 4e9;
  if (t < 0) t = 0;
  long ns = (long)((t - floor(t)) * 1e9) + 100;  // a wait must not end before its time by a rounding
  if (ns > 999999999) ns = 999999999;
  struct timespec ts = {(time_t)t, ns};
  return ts;
}
double apx_now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}
static void cond_init(pthread_cond_t *c) {
  pthread_condattr_t a;
  pthread_condattr_init(&a);
  pthread_condattr_setclock(&a, CLOCK_MONOTONIC);
  pthread_cond_init(c, &a);
  pthread_condattr_destroy(&a);
}

// ---- What is due when ----
typedef struct { double at; uint64_t order; void *what; int64_t wall; } Due;  // equal times go by order. wall: `at` is made of this date
typedef struct { Due *v; size_t n, cap; } Heap;  // v[1] to v[n], each due no later than the two at twice its index
static bool sooner(const Due *a, const Due *b) { return a->at < b->at || (a->at == b->at && a->order < b->order); }
static void heap_place(Heap *h, size_t i, Due d) {  // puts it at i, or where the order wants it instead
  for (size_t up; i > 1 && sooner(&d, &h->v[up = i / 2]); i = up) h->v[i] = h->v[up];
  for (size_t down; (down = 2 * i) <= h->n; i = down) {
    if (down < h->n && sooner(&h->v[down + 1], &h->v[down])) down++;
    if (!sooner(&h->v[down], &d)) break;
    h->v[i] = h->v[down];
  }
  h->v[i] = d;
}
static void heap_add(Heap *h, Due d) {
  if (h->n + 1 >= h->cap) h->v = realloc(h->v, (h->cap = h->cap ? h->cap * 2 : 64) * sizeof *h->v);
  h->n++;
  heap_place(h, h->n, d);
}
static void *heap_take(Heap *h, size_t i) {
  void *what = h->v[i].what;
  Due last = h->v[h->n--];
  if (i <= h->n) heap_place(h, i, last);
  return what;
}

// When a date comes, on apx_now()'s clock, as far as the wall clock says now: never while it stands still.
static double wall_at(int64_t wall) {
  int64_t left = wall - apx_wall_ns();
  return left > 0 && apx_clock_stands() ? INFINITY : apx_now() + (double)left / 1e9;
}
static void heap_clock_changed(Heap *h) {
  size_t n = h->n;
  bool any = false;
  for (size_t i = 1; i <= n; i++) if (h->v[i].wall) { h->v[i].at = wall_at(h->v[i].wall); any = true; }
  if (!any) return;
  for (h->n = 0; h->n < n;) { h->n++; heap_place(h, h->n, h->v[h->n]); }
}

// ---- Main loop ----
typedef struct Item { struct Item *next; apx_fn fn; void *ctx; unsigned long order; bool gcd; } Item;  // gcd: of the main queue
typedef struct { uintptr_t id; double interval; apx_fn fn; void *ctx; } Timer;
static pthread_mutex_t main_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t main_cond;
static pthread_t main_thread;
static Item *items, **items_tail = &items;
static unsigned long next_item = 1;
static Heap timers;
static uintptr_t next_timer = 1;
static unsigned wakes;
static int in_main_queue;  // main thread only: a block of the main queue is running

int apx_is_main_thread(void) { return pthread_equal(pthread_self(), main_thread); }
static void main_push(apx_fn fn, void *ctx, bool gcd) {
  Item *i = malloc(sizeof *i);
  pthread_mutex_lock(&main_lock);
  *i = (Item){NULL, fn, ctx, next_item++, gcd};
  *items_tail = i;
  items_tail = &i->next;
  pthread_cond_signal(&main_cond);
  pthread_mutex_unlock(&main_lock);
}
void apx_main_async(apx_fn fn, void *ctx) { main_push(fn, ctx, false); }
// The handle is a number that is never used twice, so stopping a timer that already fired or was stopped does nothing.
static ApxTimer *timer_start(double fire_at, int64_t wall, double interval, apx_fn fn, void *ctx) {
  Timer *t = malloc(sizeof *t);
  pthread_mutex_lock(&main_lock);
  if (wall) fire_at = wall_at(wall);  // with the lock: a change of the clock comes before it, or finds it in the heap
  uintptr_t handle = next_timer++;
  *t = (Timer){handle, interval, fn, ctx};
  heap_add(&timers, (Due){fire_at, handle, t, wall});
  pthread_cond_signal(&main_cond);
  pthread_mutex_unlock(&main_lock);
  return (ApxTimer *)handle;
}
ApxTimer *apx_timer_start(double fire_at, double interval, apx_fn fn, void *ctx) { return timer_start(fire_at, 0, interval, fn, ctx); }
ApxTimer *apx_timer_start_at_date(int64_t ns, apx_fn fn, void *ctx) { return timer_start(0, ns ? ns : 1, 0, fn, ctx); }
void apx_timer_stop(ApxTimer *handle) {
  pthread_mutex_lock(&main_lock);
  for (size_t i = 1; i <= timers.n; i++)
    if (timers.v[i].order == (uintptr_t)handle) { free(heap_take(&timers, i)); break; }
  pthread_mutex_unlock(&main_lock);
}
void apx_run_loop_wake(void) {
  pthread_mutex_lock(&main_lock);
  wakes++;
  pthread_cond_signal(&main_cond);
  pthread_mutex_unlock(&main_lock);
}
// Run loop observers (frameworks/Foundation/ApxLoop.h): fn(1) before the main loop waits, fn(0) after.
static void (*loop_observer)(int waiting);
void apx_loop_observe(void (*fn)(int waiting)) { loop_observer = fn; }
static int drawing;
void apx_drawing(int by) { __atomic_add_fetch(&drawing, by, __ATOMIC_SEQ_CST); }
int apx_is_drawing(void) { return __atomic_load_n(&drawing, __ATOMIC_SEQ_CST) > 0; }
static unsigned main_blocks;
unsigned apx_loop_main_blocks(void) { return main_blocks; }
// A one-shot timer takes precedence even if the renderer keeps filling the main queue.
enum ApxPending apx_loop_pending(double horizon) {
  double limit = apx_now() + horizon;
  pthread_mutex_lock(&main_lock);
  enum ApxPending busy = items ? APX_QUEUED : APX_IDLE;
  for (size_t i = 1; i <= timers.n; i++) {
    if (timers.v[i].at <= limit && ((Timer *)timers.v[i].what)->interval <= 0) { busy = APX_TIMER_DUE; break; }
  }
  pthread_mutex_unlock(&main_lock);
  return busy;
}
static void run(apx_fn fn, void *ctx) {
  void *pool = objc_autoreleasePoolPush();
  fn(ctx);
  objc_autoreleasePoolPop(pool);
}
static void observe(void *waiting) { if (loop_observer) loop_observer(waiting != NULL); }
// Where the first item that may run now hangs, or NULL. The main queue is serial: a run loop run inside one of its blocks
// leaves the others for later, as on iOS.
static Item **runnable(void) {
  Item **at = &items;
  while (*at && (*at)->gcd && in_main_queue) at = &(*at)->next;
  return *at ? at : NULL;
}
// Both with main_lock held, which they let go of meanwhile.
static void run_timer(double now) {  // the first one, which is due
  Due d = timers.v[1];
  Timer *t = heap_take(&timers, 1);
  apx_fn fn = t->fn;
  void *ctx = t->ctx;
  if (t->interval > 0) {
    d.at += t->interval;
    if (d.at <= now) d.at = now + t->interval - fmod(now - d.at, t->interval);  // missed ones are dropped
    heap_add(&timers, d);
  } else free(t);
  pthread_mutex_unlock(&main_lock);
  run(fn, ctx);
  pthread_mutex_lock(&main_lock);
}
static void run_item(Item **at) {
  Item *i = *at;
  if (!(*at = i->next)) items_tail = at;
  bool gcd = i->gcd;
  in_main_queue += gcd;
  main_blocks += gcd;
  pthread_mutex_unlock(&main_lock);
  apx_fn fn = i->fn;
  void *ctx = i->ctx;
  free(i);  // first: an exception may leave the loop (not one of a block of the main queue, see call)
  run(fn, ctx);
  in_main_queue -= gcd;
  pthread_mutex_lock(&main_lock);
}
unsigned apx_run_loop_wakes(void) {
  pthread_mutex_lock(&main_lock);
  unsigned n = wakes;
  pthread_mutex_unlock(&main_lock);
  return n;
}
int apx_run_loop_since(unsigned seen, double until, int once) {
  int handled = 0;
  pthread_mutex_lock(&main_lock);
  for (;;) {
    double now = apx_now(), next = until;
    int before = handled;
    if (timers.n && timers.v[1].at <= now) {
      run_timer(now);
      handled++;
      if (once) break;
    }
    Item **at = runnable();
    if (at) {
      run_item(at);
      handled++;
      if (once) break;
    }
    if (handled != before) { if (apx_now() >= until) break; continue; }
    if (once && wakes != seen) break;
    if (apx_now() >= until) break;
    if (loop_observer) {
      unsigned woken = wakes;
      uintptr_t newest = next_timer;
      pthread_mutex_unlock(&main_lock);
      run(observe, (void *)1);
      pthread_mutex_lock(&main_lock);
      if (runnable() || woken != wakes || newest != next_timer) continue;  // it made something to do
    }
    if (timers.n && timers.v[1].at < next) next = timers.v[1].at;
    if (next == INFINITY) pthread_cond_wait(&main_cond, &main_lock);
    else { struct timespec ts = abs_time(next); pthread_cond_timedwait(&main_cond, &main_lock, &ts); }
    if (loop_observer) {
      pthread_mutex_unlock(&main_lock);
      run(observe, NULL);
      pthread_mutex_lock(&main_lock);
    }
  }
  pthread_mutex_unlock(&main_lock);
  return handled;
}
int apx_run_loop(double until, int once) { return apx_run_loop_since(apx_run_loop_wakes(), until, once); }
// One pass of a run loop, without waiting: every timer and item that was ready when it began. A run whose time is over on a
// busy machine still gets a whole one: else the frame timer, which is due again by then, would keep the rest out.
int apx_run_loop_pass(void) {
  int handled = 0;
  pthread_mutex_lock(&main_lock);
  double now = apx_now();
  uintptr_t newest_timer = next_timer;
  unsigned long newest_item = next_item;
  for (; timers.n && timers.v[1].at <= now && timers.v[1].order < newest_timer; handled++) run_timer(now);
  for (Item **at; (at = runnable()) && (*at)->order < newest_item; handled++) run_item(at);
  pthread_mutex_unlock(&main_lock);
  return handled;
}
void apx_run_loop_forever(void) { for (;;) apx_run_loop(INFINITY, 0); }

// ---- Objects ----
typedef struct { void *isa; void *impl; } Object;
typedef struct { atomic_int refs; void (*destroy)(void *); } Counted;
static ObjcClass *cls_queue, *cls_static, *cls_group, *cls_sem, *cls_source, *cls_attr, *cls_other, *cls_log;
static void *counted(size_t n, void (*destroy)(void *)) {
  Counted *c = calloc(1, n);
  c->refs = 1;
  c->destroy = destroy;
  return c;
}
static void *hold(void *c) { atomic_fetch_add(&((Counted *)c)->refs, 1); return c; }
static void drop(void *p) {
  Counted *c = p;
  if (c && atomic_fetch_sub(&c->refs, 1) == 1) { if (c->destroy) c->destroy(c); free(c); }
}
static Object *object(ObjcClass *cls, void *impl) {
  Object *o = class_createInstance(cls, sizeof *o - sizeof(void *));
  o->impl = impl;
  return o;
}
static void object_dealloc(Object *o, SEL sel) { (void)sel; drop(o->impl); object_dispose(o); }
#define IMPL(type, o) ((type *)((Object *)(o))->impl)
ObjcClass *apx_os_log_class(void) { return cls_log; }
ObjcClass *apx_os_object_class(void) { return cls_other; }  // of static objects and of such that stay, so nothing counts them

// ---- Queues ----
typedef struct Waiter { pthread_cond_t cond; bool go; } Waiter;
typedef struct Work {
  struct Work *next;
  struct Queue *queue;
  void *block;       // or fn(ctx)
  apx_fn fn;
  void *ctx;
  struct Group *group;
  Waiter *waiter;    // a dispatch_sync caller, which runs the work itself
  bool barrier, borrowed;  // borrowed: a dispatch_sync, whose caller owns the block and the autoreleased objects
} Work;
typedef struct Specific { struct Specific *next; const void *key; void *value; apx_fn destroy; } Specific;
typedef struct Queue {
  Counted c;
  pthread_mutex_t lock;
  char *label;
  bool concurrent, main, global;
  uint8_t qos, slot;  // QOS_CLASS_* or 0; which global queue this is
  int8_t relative;
  Work *head, **tail;
  int running, suspended;
  bool barrier;      // the one running is a barrier
  bool inactive;     // made so, and not yet activated: suspended once
  Specific *specifics;
  struct Queue *_Atomic target;  // NULL: a global queue
  void *context;
  apx_fn finalizer;
  Object *object;    // what the app knows it by, as long as there is one
} Queue;
struct { void *isa; Queue *impl; char pad[48]; } apx_main_queue;
typedef struct { void *isa; bool concurrent, inactive; uint8_t qos; int8_t relative; char pad[48]; } Attr;  // apps retain them
static Attr queue_attr_concurrent = {.concurrent = true};
enum { GLOBAL_QUEUES = 5 };
static const struct { uint8_t qos; const char *name; } globals[GLOBAL_QUEUES] = {{0x21, "user-interactive"}, {0x19, "user-initiated"}, {0x15, "default"}, {0x11, "utility"}, {0x09, "background"}};
static Object global_queues[GLOBAL_QUEUES];
#define DEFAULT_QUEUE IMPL(Queue, &global_queues[2])

typedef struct Frame { struct Frame *up; Queue *q; } Frame;
static __thread Frame *frame;
static Queue *main_impl(void) { return apx_main_queue.impl; }
static Queue *current_queue(void) { return frame ? frame->q : apx_is_main_thread() ? main_impl() : NULL; }
static bool on_queue(Queue *q) {
  for (Frame *f = frame; f; f = f->up) if (f->q == q) return true;
  return q->main && apx_is_main_thread();
}

static void queue_destroy(void *p) {
  Queue *q = p;
  if (q->finalizer) q->finalizer(q->context);
  for (Specific *s = q->specifics, *n; s; s = n) { n = s->next; if (s->destroy) s->destroy(s->value); free(s); }
  drop(q->target);
  free(q->label);
  pthread_mutex_destroy(&q->lock);
}
static Queue *queue_new(const char *label, bool concurrent) {
  Queue *q = counted(sizeof *q, queue_destroy);
  pthread_mutex_init(&q->lock, NULL);
  q->label = strdup(label ? label : "");
  q->concurrent = concurrent;
  q->tail = &q->head;
  return q;
}
static Object *queue_create(const char *label, const Attr *attr, Queue *target) {
  Queue *q = queue_new(label, attr && attr->concurrent);
  if (attr) { q->qos = attr->qos; q->relative = attr->relative; q->suspended = q->inactive = attr->inactive; }
  if (target && !target->global) q->target = hold(target);
  return q->object = object(cls_queue, q);
}
static void queue_dealloc(Object *o, SEL sel) {
  Queue *q = o->impl;
  pthread_mutex_lock(&q->lock);
  if (q->object == o) q->object = NULL;
  pthread_mutex_unlock(&q->lock);
  object_dealloc(o, sel);
}
static Object *dispatch_queue_create(const char *label, const Attr *attr) { return queue_create(label, attr, NULL); }
static Object *dispatch_queue_create_with_target(const char *label, const Attr *attr, Object *target) {
  return queue_create(label, attr, target ? IMPL(Queue, target) : NULL);
}
static Attr *attr_copy(const Attr *from) {  // kept for good, as Apple's are
  Attr *a = calloc(1, sizeof *a);
  if (from) *a = *from;
  a->isa = cls_attr;
  return a;
}
static Attr *dispatch_queue_attr_make_with_qos_class(const Attr *from, unsigned qos, int rel) {
  static Attr made[2][2][64][16];  // by kind and class: apps make them over and over
  if (qos > 0x3f || rel > 0 || rel < -15) return (Attr *)from;
  Attr *a = &made[from && from->concurrent][from && from->inactive][qos][-rel];
  *a = (Attr){.isa = cls_attr, .concurrent = from && from->concurrent, .inactive = from && from->inactive, .qos = (uint8_t)qos, .relative = (int8_t)rel};
  return a;
}
static Attr *dispatch_queue_attr_make_initially_inactive(const Attr *from) { Attr *a = attr_copy(from); a->inactive = true; return a; }
static Attr *dispatch_queue_attr_make_with_autorelease_frequency(const Attr *from, unsigned long how) { (void)how; return (Attr *)from; }
static Object *dispatch_get_global_queue(intptr_t id, uintptr_t flags) {
  (void)flags;
  uint8_t qos = id == 2 ? 0x19 : id == 0 ? 0x15 : id == -2 ? 0x11 : id < 0 ? 0x09 : (uint8_t)id;
  for (int i = 0; i < GLOBAL_QUEUES; i++) if (globals[i].qos <= qos) return &global_queues[i];
  return &global_queues[GLOBAL_QUEUES - 1];
}
static const char *dispatch_queue_get_label(Object *o) { Queue *q = o ? IMPL(Queue, o) : current_queue(); return q ? q->label : ""; }

// Worker threads: started when nobody is idle, and gone after a few idle seconds. As on iOS, work of the global queues and of
// concurrent ones takes 64 threads at most, and each serial queue may have one more, so that queues whose blocks wait for
// each other do not run out.
enum { NORMAL, OVERCOMMIT, POOLS, MAX_NORMAL = 64, MAX_WORKERS = 512 };
static pthread_mutex_t pool_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t pool_cond;
static struct { Work *head, **tail; int queued, running; } pools[POOLS] = {{.tail = &pools[0].head}, {.tail = &pools[1].head}};
static int workers, idle;
static void work_run(Work *w);

static int startable(void) {  // how much of what is queued may have a thread now
  int room = MAX_NORMAL - pools[NORMAL].running;
  return pools[OVERCOMMIT].queued + (pools[NORMAL].queued < room ? pools[NORMAL].queued : room);
}
static void *worker(void *arg) {
  (void)arg;
  pthread_setname_np(pthread_self(), "dispatch");
  pthread_mutex_lock(&pool_lock);
  for (;;) {
    while (!startable()) {
      struct timespec ts = abs_time(apx_now() + 5);
      idle++;
      int r = pthread_cond_timedwait(&pool_cond, &pool_lock, &ts);
      idle--;
      if (r == ETIMEDOUT && !startable()) {
        workers--;
        pthread_mutex_unlock(&pool_lock);
        return NULL;
      }
    }
    typeof(&pools[0]) p = &pools[pools[OVERCOMMIT].queued ? OVERCOMMIT : NORMAL];
    Work *w = p->head;
    if (!(p->head = w->next)) p->tail = &p->head;
    p->queued--;
    p->running++;
    pthread_mutex_unlock(&pool_lock);
    work_run(w);
    pthread_mutex_lock(&pool_lock);
    p->running--;
  }
}
static void pool_submit(int pool, Work *w) {
  w->next = NULL;
  pthread_mutex_lock(&pool_lock);
  *pools[pool].tail = w;
  pools[pool].tail = &w->next;
  pools[pool].queued++;
  if (startable() > idle && workers < MAX_WORKERS) {
    pthread_t t;
    pthread_attr_t a;
    pthread_attr_init(&a);
    pthread_attr_setdetachstate(&a, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&a, 1 << 20);
    int error = pthread_create(&t, &a, worker, NULL);
    if (!error) workers++;
    else if (!workers) apx_fail(134, "cannot start a worker thread: %s", strerror(error));
    pthread_attr_destroy(&a);
  }
  pthread_cond_signal(&pool_cond);
  pthread_mutex_unlock(&pool_lock);
}

static void group_leave_impl(struct Group *g);
static void call(Queue *q, Work *w) {
  Frame f = {frame, q};
  frame = &f;
  void *pool = w->borrowed ? NULL : objc_autoreleasePoolPush();
  if (w->block) apx_callout((void *)((ApxBlock *)w->block)->invoke, w->block, 0);
  else apx_callout((void *)w->fn, w->ctx, 0);
  if (!w->borrowed) {
    // What the block captured goes before the queue moves on: the next block may rely on that.
    _Block_release(w->block);
    w->block = NULL;
    objc_autoreleasePoolPop(pool);
  }
  frame = f.up;
}
// What may start now, given what runs: everything up to the next barrier on a concurrent queue, one at a time on a serial one.
static void queue_admit(Queue *q, Work ***tail) {
  while (q->head && !q->suspended && !q->barrier && !(q->running && (!q->concurrent || q->head->barrier))) {
    Work *w = q->head;
    if (!(q->head = w->next)) q->tail = &q->head;
    q->running++;
    q->barrier = w->barrier || !q->concurrent;
    if (w->waiter) { w->waiter->go = true; pthread_cond_signal(&w->waiter->cond); }
    else { w->next = NULL; **tail = w; *tail = &w->next; }
  }
}
static void enqueue(Queue *q, Work *w);
static Work *work_fn(apx_fn fn, void *ctx) { Work *w = calloc(1, sizeof *w); w->fn = fn; w->ctx = ctx; return w; }
static void run_admitted(void *w) { work_run(w); }
// Work that its queue admits runs as work of the queue's target, so that queues with a common serial target take turns, and
// those that target the main queue run there.
static void start(Work *ready) {
  for (Work *n; ready; ready = n) {
    n = ready->next;
    Queue *q = ready->queue, *target = atomic_load(&q->target);
    if (target) enqueue(target, work_fn(run_admitted, ready));
    else pool_submit(q->concurrent ? NORMAL : OVERCOMMIT, ready);
  }
}
static void queue_done(Queue *q) {
  Work *ready = NULL, **tail = &ready;
  pthread_mutex_lock(&q->lock);
  q->running--;
  q->barrier = false;
  queue_admit(q, &tail);
  pthread_mutex_unlock(&q->lock);
  start(ready);
}
static void work_free(Work *w) {
  if (w->block) _Block_release(w->block);
  if (w->group) group_leave_impl(w->group);
  drop(w->queue);
  free(w);
}
static void work_run(Work *w) {
  Queue *q = w->queue;
  call(q, w);
  if (!q->global) queue_done(q);
  work_free(w);
}
static void work_main(void *p) { Work *w = p; call(w->queue, w); work_free(w); }
static void enqueue(Queue *q, Work *w) {
  w->queue = hold(q);
  if (q->main) { main_push(work_main, w, true); return; }
  if (q->global) { pool_submit(NORMAL, w); return; }
  Work *ready = NULL, **tail = &ready;
  pthread_mutex_lock(&q->lock);
  w->next = NULL;
  *q->tail = w;
  q->tail = &w->next;
  queue_admit(q, &tail);
  pthread_mutex_unlock(&q->lock);
  start(ready);
}
static Work *work_block(const void *block) {
  if (!block) apx_fail(134, "dispatch was given a NULL block");
  Work *w = calloc(1, sizeof *w);
  w->block = _Block_copy(block);
  return w;
}
static Queue *checked(Object *o) { if (!o) apx_fail(134, "dispatch was given a NULL queue"); return IMPL(Queue, o); }

static void dispatch_async(Object *q, void *block) { enqueue(checked(q), work_block(block)); }
static void dispatch_async_f(Object *q, void *ctx, apx_fn fn) { enqueue(checked(q), work_fn(fn, ctx)); }
static void dispatch_barrier_async(Object *q, void *block) { Work *w = work_block(block); w->barrier = true; enqueue(checked(q), w); }
static void dispatch_barrier_async_f(Object *q, void *ctx, apx_fn fn) { Work *w = work_fn(fn, ctx); w->barrier = true; enqueue(checked(q), w); }

typedef struct { Work *w; pthread_mutex_t lock; Waiter wait; } MainSync;
static void main_sync(void *p) {
  MainSync *s = p;
  call(main_impl(), s->w);
  pthread_mutex_lock(&s->lock);
  s->wait.go = true;
  pthread_cond_signal(&s->wait.cond);
  pthread_mutex_unlock(&s->lock);
}
static void sync_work(Queue *q, Work *w);
typedef struct { Queue *q; Work *w; } Admitted;
static void call_admitted(void *p) { Admitted *a = p; call(a->q, a->w); }
static void sync_work(Queue *q, Work *w) {
  w->borrowed = true;
  if (q->global) { call(q, w); return; }
  if (on_queue(q) && (!q->concurrent || w->barrier))
    apx_fail(134, "BUG IN CLIENT OF LIBDISPATCH: dispatch_sync called on queue \"%s\" already owned by current thread", q->label);
  if (q->main) {
    MainSync s = {.w = w, .lock = PTHREAD_MUTEX_INITIALIZER};
    cond_init(&s.wait.cond);
    main_push(main_sync, &s, true);
    pthread_mutex_lock(&s.lock);
    while (!s.wait.go) pthread_cond_wait(&s.wait.cond, &s.lock);
    pthread_mutex_unlock(&s.lock);
    pthread_cond_destroy(&s.wait.cond);
    return;
  }
  Waiter me = {.go = false};
  cond_init(&me.cond);
  w->waiter = &me;
  Work *ready = NULL, **tail = &ready;
  pthread_mutex_lock(&q->lock);
  w->next = NULL;
  *q->tail = w;
  q->tail = &w->next;
  queue_admit(q, &tail);
  if (ready) { pthread_mutex_unlock(&q->lock); start(ready); pthread_mutex_lock(&q->lock); }
  while (!me.go) pthread_cond_wait(&me.cond, &q->lock);
  pthread_mutex_unlock(&q->lock);
  pthread_cond_destroy(&me.cond);
  Queue *target = atomic_load(&q->target);
  if (target) {  // its turn there too; on the main thread, if that is where the chain ends
    Admitted a = {q, w};
    Work outer = {.fn = call_admitted, .ctx = &a};
    sync_work(target, &outer);
  } else call(q, w);
  queue_done(q);
}
static void sync_on(Object *o, Work w) {
  Queue *q = hold(checked(o));  // the work may release the queue
  if (!w.block && !w.fn) apx_fail(134, "dispatch was given a NULL block");
  sync_work(q, &w);
  drop(q);
}
static void dispatch_sync(Object *q, void *block) { sync_on(q, (Work){.block = block}); }
static void dispatch_sync_f(Object *q, void *ctx, apx_fn fn) { sync_on(q, (Work){.fn = fn, .ctx = ctx}); }
static void dispatch_barrier_sync(Object *q, void *block) { sync_on(q, (Work){.block = block, .barrier = true}); }
static void dispatch_barrier_sync_f(Object *q, void *ctx, apx_fn fn) { sync_on(q, (Work){.fn = fn, .ctx = ctx, .barrier = true}); }

static void dispatch_queue_set_specific(Object *o, const void *key, void *value, apx_fn destroy) {
  Queue *q = checked(o);
  pthread_mutex_lock(&q->lock);
  Specific **p = &q->specifics;
  while (*p && (*p)->key != key) p = &(*p)->next;
  Specific *old = *p;
  if (old) *p = old->next;
  if (value) { Specific *s = malloc(sizeof *s); *s = (Specific){q->specifics, key, value, destroy}; q->specifics = s; }
  pthread_mutex_unlock(&q->lock);
  if (old) { if (old->destroy) old->destroy(old->value); free(old); }
}
static void *specific_of(Queue *q, const void *key) {
  for (; q; q = q->target) {
    pthread_mutex_lock(&q->lock);
    for (Specific *s = q->specifics; s; s = s->next) if (s->key == key) { void *v = s->value; pthread_mutex_unlock(&q->lock); return v; }
    pthread_mutex_unlock(&q->lock);
  }
  return NULL;
}
static void *dispatch_get_specific(const void *key) { return specific_of(current_queue(), key); }
static void *dispatch_queue_get_specific(Object *o, const void *key) { return specific_of(IMPL(Queue, o), key); }
static void assert_queue(Object *o) {
  if (!on_queue(checked(o))) apx_fail(134, "BUG IN CLIENT OF LIBDISPATCH: Assertion failed: Block was expected to execute on queue [%s]", IMPL(Queue, o)->label);
}
static void assert_queue_not(Object *o) {
  if (on_queue(checked(o))) apx_fail(134, "BUG IN CLIENT OF LIBDISPATCH: Assertion failed: Block was not expected to execute on queue [%s]", IMPL(Queue, o)->label);
}
struct Source;
static void source_set_queue(struct Source *s, Queue *q);
static void dispatch_set_target_queue(Object *o, Object *target) {
  Queue *t = target ? IMPL(Queue, target) : NULL;
  if (o->isa == cls_source) { source_set_queue(o->impl, t ? t : DEFAULT_QUEUE); return; }
  if (o->isa != cls_queue) return;
  Queue *q = IMPL(Queue, o);
  for (Queue *up = t; up; up = up->target) if (up == q) apx_fail(134, "BUG IN CLIENT OF LIBDISPATCH: Cycle in target queues");
  // The old one stays for as long as the process does: another thread may be about to hand it work, and apps set targets once.
  atomic_store(&q->target, t && !t->global ? hold(t) : NULL);
}

// ---- Timers for dispatch_after and timer sources: one thread that hands due work to its queue ----
typedef struct { Queue *queue; Work *work; struct Source *source; } Alarm;  // the work for its queue, or the source to fire
static pthread_mutex_t alarm_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t alarm_cond;
static Heap alarms;
static uint64_t alarm_order;  // equal times run first come, first served
static bool alarm_thread;
static void source_fire(struct Source *s, double at, int64_t wall);

static void *alarm_main(void *arg) {
  (void)arg;
  pthread_setname_np(pthread_self(), "dispatch-timers");
  pthread_mutex_lock(&alarm_lock);
  for (;;) {
    if (!alarms.n) { pthread_cond_wait(&alarm_cond, &alarm_lock); continue; }
    double at = alarms.v[1].at;
    if (at > apx_now()) {
      struct timespec ts = abs_time(at);
      pthread_cond_timedwait(&alarm_cond, &alarm_lock, &ts);
      continue;
    }
    int64_t wall = alarms.v[1].wall;
    Alarm *a = heap_take(&alarms, 1);
    pthread_mutex_unlock(&alarm_lock);
    if (a->source) source_fire(a->source, at, wall);
    else { enqueue(a->queue, a->work); drop(a->queue); }
    drop(a->source);
    free(a);
    pthread_mutex_lock(&alarm_lock);
  }
  return NULL;
}
static void alarm_add(double at, int64_t wall, Alarm a) {
  Alarm *kept = malloc(sizeof *kept);
  *kept = a;
  pthread_mutex_lock(&alarm_lock);
  heap_add(&alarms, (Due){wall ? wall_at(wall) : at, alarm_order++, kept, wall});
  if (!alarm_thread) {
    pthread_t t;
    if (pthread_create(&t, NULL, alarm_main, NULL)) apx_fail(134, "cannot start the timer thread");
    pthread_detach(t);
    alarm_thread = true;
  }
  if (alarms.v[1].what == kept) pthread_cond_signal(&alarm_cond);
  pthread_mutex_unlock(&alarm_lock);
}
void apx_dispatch_clock_changed(void) {
  pthread_mutex_lock(&main_lock);
  heap_clock_changed(&timers);
  pthread_cond_signal(&main_cond);
  pthread_mutex_unlock(&main_lock);
  pthread_mutex_lock(&alarm_lock);
  heap_clock_changed(&alarms);
  if (alarm_thread) pthread_cond_signal(&alarm_cond);
  pthread_mutex_unlock(&alarm_lock);
}
static void alarm_remove(struct Source *s) {
  int found = 0;
  pthread_mutex_lock(&alarm_lock);
  for (size_t i = 1; i <= alarms.n; i++)
    if (((Alarm *)alarms.v[i].what)->source == s) { free(heap_take(&alarms, i)); found++; i = 0; }
  pthread_mutex_unlock(&alarm_lock);
  while (found--) drop(s);
}

// A dispatch_time_t is nanoseconds of uptime, or minus the nanoseconds since 1970 for a wall time, whose two top bits are set
// then. With the first alone it is a time that also passes while the phone sleeps (Swift's ContinuousClock): here the same.
static uint64_t uptime_of(uint64_t t) { return t >> 62 == 2 ? t & ~(1ull << 63) : t; }
static uint64_t dispatch_time(uint64_t base, int64_t delta) {
  if (base == ~0ull) return base;
  if (base == ~1ull) base = (uint64_t)-apx_wall_ns();  // DISPATCH_WALLTIME_NOW
  base = uptime_of(base);
  if ((int64_t)base < 0) { int64_t w = -(int64_t)base + delta; return w > 1 ? (uint64_t)-w : ~0ull; }
  int64_t t = base ? (int64_t)base : (int64_t)(apx_now() * 1e9);
  if (delta > 0 && t > INT64_MAX - delta) return ~0ull;
  t += delta;
  return t > 0 ? (uint64_t)t : 1;
}
static uint64_t dispatch_walltime(const struct timespec *t, int64_t delta) {
  int64_t w = (t ? (int64_t)t->tv_sec * 1000000000 + t->tv_nsec : apx_wall_ns()) + delta;
  return w > 1 ? (uint64_t)-w : ~0ull;
}
// The date that it is, or 0: a time of uptime, or never.
static int64_t date_of(uint64_t t) {
  if (t == ~1ull) return apx_wall_ns();
  t = uptime_of(t);
  return t != ~0ull && (int64_t)t < 0 ? -(int64_t)t : 0;
}
// On apx_now()'s clock, for a wait. One for a date lasts as long as that is away when it begins, also when the clock stands still.
static double when(uint64_t t) {
  if (t == ~0ull) return INFINITY;
  if (!t || t == ~1ull) return apx_now();
  t = uptime_of(t);
  if ((int64_t)t < 0) return apx_now() + (double)(-(int64_t)t - apx_wall_ns()) / 1e9;
  return (double)t / 1e9;
}
static void main_due(void *w) { enqueue(main_impl(), w); }
static void after(uint64_t t, Object *o, Work *w) {
  Queue *q = checked(o);
  double at = when(t);
  int64_t wall = date_of(t);
  if (at == INFINITY) { w->queue = hold(q); work_free(w); return; }
  if (at <= apx_now()) { enqueue(q, w); return; }
  if (q->main) { timer_start(at, wall, 0, main_due, w); return; }  // a main-loop timer, which `settle` sees
  alarm_add(at, wall, (Alarm){.queue = hold(q), .work = w});
}
static void dispatch_after(uint64_t t, Object *q, void *block) { after(t, q, work_block(block)); }
static void dispatch_after_f(uint64_t t, Object *q, void *ctx, apx_fn fn) { after(t, q, work_fn(fn, ctx)); }

// ---- Sources: timers, merged data, descriptors that can be read or written, and files that change. Signals and memory
// pressure never come here; the other kinds (processes, Mach ports) never fire either and are reported ----
typedef struct Source {
  Counted c;
  pthread_mutex_t lock;
  enum { TIMER, DATA_ADD, DATA_OR, DATA_REPLACE, READ, WRITE, VNODE, NEVER } kind;
  Queue *queue;
  void *handler, *cancel_handler, *registration;
  apx_fn handler_f, cancel_f;
  void *context;
  int suspended;
  bool inactive;  // not yet activated or resumed: suspended once
  bool cancelled, cancel_sent, busy, armed;  // busy: one of its handlers is queued or running, and they never overlap
  double interval, next_at;
  int64_t next_wall;  // instead of next_at, for a timer that goes by the date: a frozen clock holds it, and a jump forward makes it due
  uint64_t pending, data;
  uintptr_t handle, mask;
  struct Source *next_watched;  // READ, WRITE, VNODE while armed
  int notify;                   // VNODE: its inotify descriptor
  uint32_t moved;               // VNODE: the last file that went to another name, as inotify numbers it
  int64_t size, links;          // VNODE: of the file when last looked at
} Source;
static char source_types[12][64];  // in the order of source_kinds
static const struct { const char *name; int kind; } source_kinds[12] = {
    {"timer", TIMER}, {"data_add", DATA_ADD}, {"data_or", DATA_OR}, {"data_replace", DATA_REPLACE}, {"read", READ}, {"write", WRITE},
    {"vnode", VNODE}, {"signal", NEVER}, {"memorypressure", NEVER}, {"proc", -1}, {"mach_recv", -1},
    {"mach_send", -1}};
static void source_destroy(void *p) {
  Source *s = p;
  if (s->kind == VNODE && s->notify >= 0) close(s->notify);
  _Block_release(s->handler); _Block_release(s->cancel_handler); _Block_release(s->registration);
  drop(s->queue);
  pthread_mutex_destroy(&s->lock);
}

// One thread polls the descriptors of all armed sources. Each is armed for one event, and again when its handler is through.
static pthread_mutex_t watch_lock = PTHREAD_MUTEX_INITIALIZER;
static Source *watched;
static int watch_wake = -1;  // an eventfd that makes the thread look at the list again
static void source_ready(Source *s);
static int source_fd(Source *s) { return s->kind == VNODE ? s->notify : (int)s->handle; }
static int64_t file_left(int fd) {  // of a regular file to read; -1: something else
  struct stat st;
  if (fstat(fd, &st) || !S_ISREG(st.st_mode)) return -1;
  off_t at = lseek(fd, 0, SEEK_CUR);
  return st.st_size > at ? st.st_size - at : 0;
}
// A socket that nobody has asked to connect or to listen yet has POLLHUP on Linux. On iOS it is not ready for anything.
static bool idle_socket(int fd) {
  struct pollfd p = {.fd = fd, .events = POLLIN | POLLOUT};
  struct stat st;
  if (poll(&p, 1, 0) <= 0 || (p.revents & (POLLIN | POLLHUP | POLLERR)) != POLLHUP) return false;
  return !fstat(fd, &st) && S_ISSOCK(st.st_mode);
}
static void *watch_main(void *arg) {
  (void)arg;
  pthread_setname_np(pthread_self(), "gcd-watch");
  struct pollfd *fds = NULL;
  Source **of = NULL;
  size_t cap = 0;
  for (;;) {
    size_t n = 1;
    pthread_mutex_lock(&watch_lock);
    for (Source *s = watched; s; s = s->next_watched) n++;
    if (n > cap) { cap = n * 2; fds = realloc(fds, cap * sizeof *fds); of = realloc(of, cap * sizeof *of); }
    if (!fds || !of) apx_fail(134, "out of memory");
    fds[0] = (struct pollfd){.fd = watch_wake, .events = POLLIN};
    n = 1;
    int wait = -1;
    for (Source *s = watched; s; s = s->next_watched, n++) {
      of[n] = s;
      fds[n] = (struct pollfd){.fd = source_fd(s), .events = s->kind == WRITE ? POLLOUT : POLLIN};
      // poll calls a regular file ready at its end too. The source waits until it grows or is rewound, so look again.
      if (s->kind == READ && !file_left(fds[n].fd)) { fds[n].fd = -1; wait = 50; }
      if ((s->kind == READ || s->kind == WRITE) && idle_socket(fds[n].fd)) fds[n].fd = -1;  // until apx_watch_again
    }
    pthread_mutex_unlock(&watch_lock);
    if (poll(fds, n, wait) < 0) continue;
    uint64_t count;
    if (fds[0].revents && read(watch_wake, &count, sizeof count) < 0) continue;
    for (size_t i = 1; i < n; i++) {
      if (!fds[i].revents) continue;
      pthread_mutex_lock(&watch_lock);  // it may have been cancelled meanwhile, and be gone
      Source **at = &watched;
      while (*at && *at != of[i]) at = &(*at)->next_watched;
      Source *s = *at;
      if (s) *at = s->next_watched;
      pthread_mutex_unlock(&watch_lock);
      // A closed descriptor has no events any more. The list may be older than that, and s a new source at the same address.
      if (s && (!(fds[i].revents & POLLNVAL) || fcntl(source_fd(s), F_GETFD) >= 0)) source_ready(s);
      drop(s);
    }
  }
}
static void watch_poke(void) { uint64_t one = 1; if (write(watch_wake, &one, sizeof one) < 0) return; }
void apx_watch_again(void) {
  int error = errno;
  if (watch_wake >= 0) watch_poke();
  errno = error;
}
static void watch_add(Source *s) {
  hold(s);
  pthread_mutex_lock(&watch_lock);
  s->next_watched = watched;
  watched = s;
  if (watch_wake < 0) {
    pthread_t t;
    if ((watch_wake = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK)) < 0 || pthread_create(&t, NULL, watch_main, NULL)) apx_fail(134, "cannot start the thread that watches descriptors");
    pthread_detach(t);
  }
  pthread_mutex_unlock(&watch_lock);
  watch_poke();
}
static void watch_remove(Source *s) {
  pthread_mutex_lock(&watch_lock);
  Source **at = &watched;
  while (*at && *at != s) at = &(*at)->next_watched;
  bool found = *at;
  if (found) *at = s->next_watched;
  pthread_mutex_unlock(&watch_lock);
  if (found) { watch_poke(); drop(s); }  // the app may close the descriptor now, and get its number for another file
}
static void watch_file(Source *s) {
  char path[40];
  struct stat st = {0};
  fstat((int)s->handle, &st);
  s->size = st.st_size;
  s->links = (int64_t)st.st_nlink;
  s->notify = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
  snprintf(path, sizeof path, "/proc/self/fd/%d", (int)s->handle);  // leads to the file itself, whatever its name is now
  if (s->notify < 0 || inotify_add_watch(s->notify, path, (S_ISDIR(st.st_mode) ? 0 : IN_MODIFY) | IN_ATTRIB | IN_MOVE_SELF | IN_DELETE_SELF | IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO) < 0) {
    char line[120];
    snprintf(line, sizeof line, "dispatch_source_create: descriptor %d cannot be watched: %s", (int)s->handle, strerror(errno));
    apx_log(line);
  }
}
enum { NOTE_DELETE = 1, NOTE_WRITE = 2, NOTE_EXTEND = 4, NOTE_ATTRIB = 8, NOTE_LINK = 16, NOTE_RENAME = 32 };
static uint64_t file_changes(Source *s) {
  _Alignas(struct inotify_event) char buf[4096];
  uint64_t out = 0;
  for (ssize_t n; (n = read(s->notify, buf, sizeof buf)) > 0;)
    for (char *p = buf; p < buf + n; p += sizeof(struct inotify_event) + ((struct inotify_event *)(void *)p)->len) {
      uint32_t m = ((struct inotify_event *)(void *)p)->mask;
      if (((struct inotify_event *)(void *)p)->len) m &= ~(uint32_t)IN_ATTRIB;  // of a file in the folder
      // A new name in the same folder is one change, also when its two events are read one after the other.
      uint32_t cookie = ((struct inotify_event *)(void *)p)->cookie;
      if (m & IN_MOVED_TO && cookie && cookie == s->moved) m &= ~(uint32_t)IN_MOVED_TO;
      if (m & IN_MOVED_FROM) s->moved = cookie;
      if (m & (IN_MODIFY | IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO)) out |= NOTE_WRITE;
      if (m & IN_MOVE_SELF) out |= NOTE_RENAME;
      if (m & IN_DELETE_SELF) out |= NOTE_DELETE;
      if (m & IN_ATTRIB) out |= NOTE_ATTRIB;
    }
  struct stat st;
  if (!fstat((int)s->handle, &st)) {
    if (!S_ISDIR(st.st_mode) && st.st_size > s->size) out |= NOTE_EXTEND;
    if ((int64_t)st.st_nlink != s->links) out = (out & ~(uint64_t)NOTE_ATTRIB) | NOTE_LINK;  // the open file keeps its last name's removal from being IN_DELETE_SELF
    if (!st.st_nlink && s->links) out |= NOTE_DELETE;
    s->size = st.st_size;
    s->links = (int64_t)st.st_nlink;
  }
  return out & s->mask;
}
// How much can be read or written without waiting, or -1 when nothing can: what was there may have been taken since.
static int64_t ready_bytes(Source *s) {
  int fd = (int)s->handle, n = 0;
  struct pollfd p = {.fd = fd, .events = s->kind == WRITE ? POLLOUT : POLLIN};
  if (poll(&p, 1, 0) <= 0 || p.revents & POLLNVAL) return -1;
  if (s->kind == WRITE) {
    int room = 0;
    socklen_t len = sizeof room;
    if (getsockopt(fd, SOL_SOCKET, SO_SNDBUF, &room, &len)) return 4096;
    return ioctl(fd, TIOCOUTQ, &n) || n >= room ? 1 : room - n;
  }
  int listening = 0;
  socklen_t len = sizeof listening;
  if (!getsockopt(fd, SOL_SOCKET, SO_ACCEPTCONN, &listening, &len) && listening) return 1;
  int64_t left = file_left(fd);
  if (left >= 0) return left ? left : -1;
  return ioctl(fd, FIONREAD, &n) ? 1 : n;  // 0 at the end
}
static void source_dealloc(Object *o, SEL sel) {
  (void)sel;
  Source *s = o->impl;
  pthread_mutex_lock(&s->lock);
  s->cancelled = true;
  pthread_mutex_unlock(&s->lock);
  alarm_remove(s);
  watch_remove(s);
  // A block that is part of the source may be running, so it is not touched here: the last reference releases it.
  drop(s);
  object_dispose(o);
}
static Object *dispatch_source_create(const void *type, uintptr_t handle, uintptr_t mask, Object *queue) {
  Source *s = counted(sizeof *s, source_destroy);
  pthread_mutex_init(&s->lock, NULL);
  s->handle = handle;
  s->mask = mask;
  size_t i = 0;
  while (i < 12 && type != source_types[i]) i++;
  s->kind = i < 12 && source_kinds[i].kind >= 0 ? source_kinds[i].kind : NEVER;
  if (i == 12 || source_kinds[i].kind < 0) apx_gap("dispatch_source_create for a process or a Mach port");
  if (s->kind == VNODE) watch_file(s);
  s->queue = hold(queue ? IMPL(Queue, queue) : DEFAULT_QUEUE);
  s->suspended = s->inactive = 1;
  s->next_at = INFINITY;
  return object(cls_source, s);
}
static void source_next(Source *s);
static void source_arm(Source *s);
static void source_ended(Source *s) {
  pthread_mutex_lock(&s->lock);
  s->busy = false;
  source_next(s);
  source_arm(s);
  pthread_mutex_unlock(&s->lock);
  drop(s);
}
static void source_event(void *p) {
  Source *s = p;
  pthread_mutex_lock(&s->lock);
  bool ok = !s->cancelled && !s->suspended && s->pending;  // nothing pending: the timer was set again since
  if (ok) { s->data = s->pending; s->pending = 0; }
  if (ok && (s->kind == READ || s->kind == WRITE)) {
    int64_t bytes = ready_bytes(s);
    ok = bytes >= 0;
    s->data = (uint64_t)bytes;
  }
  void *b = ok && s->handler ? _Block_copy(s->handler) : NULL;
  apx_fn f = ok ? s->handler_f : NULL;
  pthread_mutex_unlock(&s->lock);
  if (b) { CALL_BLOCK(b); _Block_release(b); }
  else if (f) f(s->context);
  source_ended(s);
}
static void source_registered(void *p) {
  Source *s = p;
  pthread_mutex_lock(&s->lock);
  void *b = s->registration;
  s->registration = NULL;
  bool ok = !s->cancelled;
  pthread_mutex_unlock(&s->lock);
  if (b && ok) CALL_BLOCK(b);
  _Block_release(b);
  source_ended(s);
}
static void source_cancelled(void *p) {
  Source *s = p;
  pthread_mutex_lock(&s->lock);
  void *h = s->handler, *r = s->registration, *c = s->cancel_handler;
  s->handler = s->registration = s->cancel_handler = NULL;
  pthread_mutex_unlock(&s->lock);
  _Block_release(h);  // first: the cancel handler may say that what the others captured is not used any more
  _Block_release(r);
  if (c) CALL_BLOCK(c);
  else if (s->cancel_f) s->cancel_f(s->context);
  _Block_release(c);
  drop(s);  // busy to the end: nothing follows
}
// Queues the handler whose turn it is. lock held
static void source_next(Source *s) {
  if (s->busy || s->suspended || s->cancel_sent) return;
  apx_fn fn = s->cancelled ? source_cancelled : s->registration ? source_registered : s->pending ? source_event : NULL;
  if (!fn) return;
  s->busy = true;
  s->cancel_sent = s->cancelled;
  enqueue(s->queue, work_fn(fn, hold(s)));
}
static void source_set_queue(Source *s, Queue *q) {
  pthread_mutex_lock(&s->lock);
  Queue *old = s->queue;
  s->queue = hold(q);
  pthread_mutex_unlock(&s->lock);
  drop(old);
}
static void source_arm(Source *s) {  // lock held
  if (s->armed || s->suspended || s->cancelled) return;
  if (s->kind >= READ && s->kind <= VNODE && !s->busy && !s->pending && source_fd(s) >= 0) {
    s->armed = true;
    watch_add(s);
  }
  if (s->kind != TIMER || (s->next_at == INFINITY && !s->next_wall)) return;
  s->armed = true;
  alarm_add(s->next_at, s->next_wall, (Alarm){.source = hold(s)});
}
static void source_ready(Source *s) {  // its descriptor is
  pthread_mutex_lock(&s->lock);
  s->armed = false;
  if (!s->cancelled) {
    s->pending |= s->kind == VNODE ? file_changes(s) : 1;
    source_next(s);
    source_arm(s);  // a change of a kind that the app did not ask for
  }
  pthread_mutex_unlock(&s->lock);
}
static void source_fire(Source *s, double at, int64_t wall) {
  pthread_mutex_lock(&s->lock);
  if (wall != s->next_wall || (!wall && at != s->next_at)) { pthread_mutex_unlock(&s->lock); return; }  // rescheduled meanwhile, which armed it anew
  s->armed = false;
  double now = apx_now();
  if (!s->cancelled && wall) {
    int64_t each = (int64_t)(s->interval * 1e9), late = apx_wall_ns() - wall, missed = each && late > 0 ? late / each : 0;
    s->pending += 1 + (uint64_t)missed;
    s->next_wall = each ? wall + (missed + 1) * each : 0;
    source_next(s);
  } else if (!s->cancelled && s->next_at <= now) {
    s->pending++;
    if (s->interval > 0) {
      double missed = floor((now - s->next_at) / s->interval);
      s->pending += (uint64_t)missed;
      s->next_at += (missed + 1) * s->interval;
    } else s->next_at = INFINITY;
    source_next(s);
  }
  source_arm(s);
  pthread_mutex_unlock(&s->lock);
}
static void dispatch_source_set_timer(Object *o, uint64_t start_at, uint64_t interval, uint64_t leeway) {
  (void)leeway;
  Source *s = IMPL(Source, o);
  alarm_remove(s);
  pthread_mutex_lock(&s->lock);
  s->armed = false;
  s->pending = 0;
  s->next_wall = date_of(start_at);
  s->next_at = s->next_wall ? INFINITY : when(start_at);
  // An interval of 0 is one of a nanosecond on iOS; FOREVER is for one event.
  s->interval = (int64_t)interval < 0 ? 0 : (double)(interval < 1000 ? 1000 : interval) / 1e9;
  source_arm(s);
  pthread_mutex_unlock(&s->lock);
}
static void set_block(Source *s, void **slot, void *block) {
  void *b = block ? _Block_copy(block) : NULL;
  pthread_mutex_lock(&s->lock);
  void *old = *slot;
  *slot = b;
  pthread_mutex_unlock(&s->lock);
  _Block_release(old);
}
static void dispatch_source_set_event_handler(Object *o, void *b) { Source *s = IMPL(Source, o); set_block(s, &s->handler, b); }
static void dispatch_source_set_cancel_handler(Object *o, void *b) { Source *s = IMPL(Source, o); set_block(s, &s->cancel_handler, b); }
static void dispatch_source_set_registration_handler(Object *o, void *b) { Source *s = IMPL(Source, o); set_block(s, &s->registration, b); }
static void dispatch_source_set_event_handler_f(Object *o, apx_fn f) { IMPL(Source, o)->handler_f = f; }
static void dispatch_source_set_cancel_handler_f(Object *o, apx_fn f) { IMPL(Source, o)->cancel_f = f; }
static void dispatch_source_cancel(Object *o) {
  Source *s = IMPL(Source, o);
  alarm_remove(s);
  pthread_mutex_lock(&s->lock);
  s->cancelled = true;
  watch_remove(s);  // before the cancel handler, which closes the descriptor
  source_next(s);
  pthread_mutex_unlock(&s->lock);
}
static intptr_t dispatch_source_testcancel(Object *o) { return IMPL(Source, o)->cancelled; }
static uintptr_t dispatch_source_get_data(Object *o) { return IMPL(Source, o)->data; }
static uintptr_t dispatch_source_get_handle(Object *o) { return IMPL(Source, o)->handle; }
static uintptr_t dispatch_source_get_mask(Object *o) { return IMPL(Source, o)->mask; }
static void dispatch_source_merge_data(Object *o, uintptr_t v) {
  Source *s = IMPL(Source, o);
  pthread_mutex_lock(&s->lock);
  s->pending = s->kind == DATA_OR ? s->pending | v : s->kind == DATA_REPLACE ? v : s->pending + v;
  source_next(s);
  pthread_mutex_unlock(&s->lock);
}

static void resume_source(Source *s) {
  pthread_mutex_lock(&s->lock);
  if (s->suspended <= 0) apx_fail(134, "BUG IN CLIENT OF LIBDISPATCH: Over-resume of an object");
  s->suspended--;
  s->inactive = false;
  source_next(s);
  source_arm(s);
  pthread_mutex_unlock(&s->lock);
}
static void resume_queue(Queue *q) {
  Work *ready = NULL, **tail = &ready;
  pthread_mutex_lock(&q->lock);
  if (q->suspended <= 0) apx_fail(134, "BUG IN CLIENT OF LIBDISPATCH: Over-resume of an object");
  q->suspended--;
  q->inactive = false;
  queue_admit(q, &tail);
  pthread_mutex_unlock(&q->lock);
  start(ready);
}
static void dispatch_resume(Object *o) {
  if (o->isa == cls_source) resume_source(IMPL(Source, o));
  else if (o->isa == cls_queue) resume_queue(IMPL(Queue, o));
}
static void dispatch_suspend(Object *o) {
  if (o->isa == cls_source) { Source *s = IMPL(Source, o); pthread_mutex_lock(&s->lock); s->suspended++; pthread_mutex_unlock(&s->lock); }
  else if (o->isa == cls_queue) { Queue *q = IMPL(Queue, o); pthread_mutex_lock(&q->lock); q->suspended++; pthread_mutex_unlock(&q->lock); }
}
static void dispatch_activate(Object *o) {  // starts an inactive object; no effect on an active one
  if (o->isa == cls_source && IMPL(Source, o)->inactive) resume_source(IMPL(Source, o));
  else if (o->isa == cls_queue && IMPL(Queue, o)->inactive) resume_queue(IMPL(Queue, o));
}

// ---- dispatch_data: bytes in pieces, which are never copied until someone wants them in a row. An NSData too, as on iOS ----
typedef struct { Counted c; void *bytes, *destructor; Queue *queue; } Store;
typedef struct { Store *store; const uint8_t *at; size_t size; } Piece;
typedef struct Data { Counted c; pthread_mutex_t lock; size_t size, count; Store *flat; Piece pieces[]; } Data;
static ObjcClass *cls_data;
static Object data_empty;
static char data_free[64], data_munmap[64];  // blocks by name only: what they stand for is done here
static void *data_free_p = data_free, *data_munmap_p = data_munmap;
static void store_destroy(void *p) {
  Store *s = p;
  if (s->destructor) enqueue(s->queue ? s->queue : DEFAULT_QUEUE, work_block(s->destructor));
  else free(s->bytes);
  _Block_release(s->destructor);
  drop(s->queue);
}
static void data_destroy(void *p) {
  Data *d = p;
  for (size_t i = 0; i < d->count; i++) drop(d->pieces[i].store);
  drop(d->flat);
  pthread_mutex_destroy(&d->lock);
}
static Data *data_new(size_t count) {
  Data *d = counted(sizeof *d + count * sizeof(Piece), data_destroy);
  pthread_mutex_init(&d->lock, NULL);
  return d;
}
static void data_add(Data *d, Store *store, const uint8_t *at, size_t size) {
  if (!size) return;
  d->pieces[d->count++] = (Piece){hold(store), at, size};
  d->size += size;
}
static Object *data_object(Data *d) {
  if (d->size) return object(cls_data, d);
  drop(d);
  return &data_empty;
}
static Store *store_new(void *bytes, Object *q, void *destructor) {
  Store *s = counted(sizeof *s, store_destroy);
  s->bytes = bytes;
  s->destructor = destructor ? _Block_copy(destructor) : NULL;
  s->queue = q ? hold(checked(q)) : NULL;
  return s;
}
static Object *dispatch_data_create(const void *bytes, size_t size, Object *q, void *destructor) {
  Data *d = data_new(1);
  Store *s;
  if (!destructor || destructor == data_munmap) {
    void *copy = malloc(size ? size : 1);
    if (!copy) apx_fail(134, "out of memory");
    s = store_new(memcpy(copy, bytes, size), NULL, NULL);
    if (destructor) munmap((void *)(uintptr_t)bytes, size);
  } else s = store_new((void *)(uintptr_t)bytes, q, destructor == data_free ? NULL : destructor);
  data_add(d, s, s->bytes, size);
  drop(s);
  return data_object(d);
}
static const uint8_t *data_bytes(Data *d) {
  if (d->count < 2) return d->count ? d->pieces[0].at : NULL;
  pthread_mutex_lock(&d->lock);
  if (!d->flat) {
    uint8_t *p = malloc(d->size), *to = p;
    if (!p) apx_fail(134, "out of memory");
    for (size_t i = 0; i < d->count; to += d->pieces[i++].size) memcpy(to, d->pieces[i].at, d->pieces[i].size);
    d->flat = store_new(p, NULL, NULL);
  }
  pthread_mutex_unlock(&d->lock);
  return d->flat->bytes;
}
static Data *data_of(Object *o) {  // +1, of an NSData as well
  if (o == &data_empty || !o) return data_new(0);
  if (o->isa == cls_data) return hold(o->impl);
  size_t n = ((size_t (*)(Object *, SEL))objc_msgSend)(o, sel_registerName("length"));
  const void *p = ((const void *(*)(Object *, SEL))objc_msgSend)(o, sel_registerName("bytes"));
  Object *made = dispatch_data_create(p, n, NULL, NULL);
  if (made == &data_empty) return data_new(0);
  Data *d = hold(made->impl);
  objc_release(made);
  return d;
}
static size_t dispatch_data_get_size(Object *o) { Data *d = data_of(o); size_t n = d->size; drop(d); return n; }
static Object *dispatch_data_create_concat(Object *a, Object *b) {
  Data *x = data_of(a), *y = data_of(b), *d = data_new(x->count + y->count);
  for (size_t i = 0; i < x->count; i++) data_add(d, x->pieces[i].store, x->pieces[i].at, x->pieces[i].size);
  for (size_t i = 0; i < y->count; i++) data_add(d, y->pieces[i].store, y->pieces[i].at, y->pieces[i].size);
  drop(x); drop(y);
  return data_object(d);
}
static Object *dispatch_data_create_subrange(Object *o, size_t from, size_t size) {
  Data *x = data_of(o), *d = data_new(x->count);
  for (size_t i = 0; i < x->count && size; from = from > x->pieces[i].size ? from - x->pieces[i].size : 0, i++) {
    Piece *p = &x->pieces[i];
    if (from >= p->size) continue;
    size_t n = p->size - from < size ? p->size - from : size;
    data_add(d, p->store, p->at + from, n);
    size -= n;
  }
  drop(x);
  return data_object(d);
}
static Object *dispatch_data_create_map(Object *o, const void **bytes, size_t *size) {
  Data *x = data_of(o);
  const uint8_t *p = data_bytes(x);
  if (bytes) *bytes = p;
  if (size) *size = x->size;
  return data_object(x);  // the same data, whose bytes are in a row now
}
static int dispatch_data_apply(Object *o, void *block) {
  Data *x = data_of(o);
  int more = 1;
  size_t at = 0;
  for (size_t i = 0; i < x->count && more; at += x->pieces[i++].size) {
    Data *one = data_new(1);
    data_add(one, x->pieces[i].store, x->pieces[i].at, x->pieces[i].size);
    Object *region = data_object(one);
    // The block returns a bool, whose upper bits are anything.
    more = (uint8_t)((unsigned (*)(void *, Object *, size_t, const void *, size_t))((ApxBlock *)block)->invoke)(block, region, at, x->pieces[i].at, x->pieces[i].size);
    objc_release(region);
  }
  drop(x);
  return more;
}
static Object *dispatch_data_copy_region(Object *o, size_t location, size_t *offset) {
  Data *x = data_of(o), *d = data_new(1);
  size_t at = 0;
  for (size_t i = 0; i < x->count; at += x->pieces[i++].size)
    if (location < at + x->pieces[i].size) { data_add(d, x->pieces[i].store, x->pieces[i].at, x->pieces[i].size); break; }
  *offset = d->size ? at : x->size;
  drop(x);
  return data_object(d);
}
static size_t data_length(Object *o, SEL sel) { (void)sel; return o == &data_empty ? 0 : IMPL(Data, o)->size; }
static const void *data_row(Object *o, SEL sel) { (void)sel; return o == &data_empty ? NULL : data_bytes(o->impl); }
static id data_copy(Object *o, SEL sel, void *zone) { (void)sel, (void)zone; return objc_retain(o); }

// ---- Groups ----
typedef struct Group { Counted c; pthread_mutex_t lock; pthread_cond_t cond; long count; Work *notify, **notify_tail; } Group;
static void group_destroy(void *p) { Group *g = p; pthread_mutex_destroy(&g->lock); pthread_cond_destroy(&g->cond); }
static Object *dispatch_group_create(void) {
  Group *g = counted(sizeof *g, group_destroy);
  pthread_mutex_init(&g->lock, NULL);
  cond_init(&g->cond);
  g->notify_tail = &g->notify;
  return object(cls_group, g);
}
static void group_enter_impl(Group *g) { pthread_mutex_lock(&g->lock); g->count++; pthread_mutex_unlock(&g->lock); }
static void group_notify_all(Work *w) {
  for (Work *n; w; w = n) { n = w->next; Queue *q = w->queue; enqueue(q, w); drop(q); }
}
static void group_leave_impl(Group *g) {
  Work *notify = NULL;
  pthread_mutex_lock(&g->lock);
  if (g->count <= 0) apx_fail(134, "BUG IN CLIENT OF LIBDISPATCH: Unbalanced call to dispatch_group_leave()");
  if (!--g->count) { notify = g->notify; g->notify = NULL; g->notify_tail = &g->notify; pthread_cond_broadcast(&g->cond); }
  pthread_mutex_unlock(&g->lock);
  group_notify_all(notify);
  drop(g);
}
static void dispatch_group_enter(Object *o) { group_enter_impl(hold(IMPL(Group, o))); }
static void dispatch_group_leave(Object *o) { group_leave_impl(IMPL(Group, o)); }
static void group_async(Object *o, Object *q, Work *w) { w->group = hold(IMPL(Group, o)); group_enter_impl(w->group); enqueue(checked(q), w); }
static void dispatch_group_async(Object *o, Object *q, void *block) { group_async(o, q, work_block(block)); }
static void dispatch_group_async_f(Object *o, Object *q, void *ctx, apx_fn fn) { group_async(o, q, work_fn(fn, ctx)); }
static void group_notify(Object *o, Object *q, Work *w) {
  Group *g = IMPL(Group, o);
  w->queue = hold(checked(q));
  w->next = NULL;
  pthread_mutex_lock(&g->lock);
  bool now = !g->count;
  if (!now) { *g->notify_tail = w; g->notify_tail = &w->next; }
  pthread_mutex_unlock(&g->lock);
  if (now) group_notify_all(w);
}
static void dispatch_group_notify(Object *o, Object *q, void *block) { group_notify(o, q, work_block(block)); }
static void dispatch_group_notify_f(Object *o, Object *q, void *ctx, apx_fn fn) { group_notify(o, q, work_fn(fn, ctx)); }
static bool wait_until(pthread_cond_t *c, pthread_mutex_t *l, double at) {  // false: timed out
  if (at == INFINITY) return !pthread_cond_wait(c, l);
  struct timespec ts = abs_time(at);
  return pthread_cond_timedwait(c, l, &ts) != ETIMEDOUT;
}
static intptr_t dispatch_group_wait(Object *o, uint64_t t) {
  Group *g = IMPL(Group, o);
  double at = when(t);
  pthread_mutex_lock(&g->lock);
  while (g->count && wait_until(&g->cond, &g->lock, at)) {}
  intptr_t r = g->count != 0;
  pthread_mutex_unlock(&g->lock);
  return r;
}

// ---- Semaphores ----
typedef struct { Counted c; pthread_mutex_t lock; pthread_cond_t cond; long value, waiting; } Semaphore;
static void sem_destroy_impl(void *p) { Semaphore *s = p; pthread_mutex_destroy(&s->lock); pthread_cond_destroy(&s->cond); }
static Object *dispatch_semaphore_create(intptr_t value) {
  if (value < 0) return NULL;
  Semaphore *s = counted(sizeof *s, sem_destroy_impl);
  pthread_mutex_init(&s->lock, NULL);
  cond_init(&s->cond);
  s->value = value;
  return object(cls_sem, s);
}
static intptr_t dispatch_semaphore_signal(Object *o) {
  Semaphore *s = IMPL(Semaphore, o);
  pthread_mutex_lock(&s->lock);
  s->value++;
  intptr_t woke = s->waiting > 0;
  pthread_cond_signal(&s->cond);
  pthread_mutex_unlock(&s->lock);
  return woke;
}
static intptr_t dispatch_semaphore_wait(Object *o, uint64_t t) {
  Semaphore *s = IMPL(Semaphore, o);
  double at = when(t);
  pthread_mutex_lock(&s->lock);
  s->waiting++;
  while (s->value <= 0 && wait_until(&s->cond, &s->lock, at)) {}
  s->waiting--;
  intptr_t r = s->value <= 0;
  if (!r) s->value--;
  pthread_mutex_unlock(&s->lock);
  return r;
}

// ---- once, apply, blocks ----
static pthread_mutex_t once_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t once_cond = PTHREAD_COND_INITIALIZER;
static void once(_Atomic long *p, void *block, apx_fn fn, void *ctx) {  // *p: 0, the thread that runs it, or ~0
  if (atomic_load(p) == ~0l) return;
  if (atomic_load(p) == gettid()) apx_fail(134, "BUG IN CLIENT OF LIBDISPATCH: trying to lock recursively: dispatch_once inside its own block");
  pthread_mutex_lock(&once_lock);
  while (atomic_load(p) != ~0l && atomic_load(p)) pthread_cond_wait(&once_cond, &once_lock);
  if (atomic_load(p) == ~0l) { pthread_mutex_unlock(&once_lock); return; }
  atomic_store(p, gettid());
  pthread_mutex_unlock(&once_lock);
  if (block) apx_callout((void *)((ApxBlock *)block)->invoke, block, 0);
  else apx_callout((void *)fn, ctx, 0);
  pthread_mutex_lock(&once_lock);
  atomic_store(p, ~0l);
  pthread_cond_broadcast(&once_cond);
  pthread_mutex_unlock(&once_lock);
}
static void dispatch_once(_Atomic long *p, void *block) { once(p, block, NULL, NULL); }
static void dispatch_once_f(_Atomic long *p, void *ctx, apx_fn fn) { once(p, NULL, fn, ctx); }

typedef struct { Counted c; pthread_mutex_t lock; pthread_cond_t cond; atomic_size_t next, done; size_t n; void *block; void (*fn)(void *, size_t); void *ctx; Queue *q; int helpers; } Apply;
static void apply_destroy(void *p) { Apply *a = p; pthread_mutex_destroy(&a->lock); pthread_cond_destroy(&a->cond); }
static void apply_run(void *p) {
  Apply *a = p;
  for (size_t i; (i = atomic_fetch_add(&a->next, 1)) < a->n;) {
    if (a->fn) apx_callout((void *)a->fn, a->ctx, i);
    else apx_callout((void *)((ApxBlock *)a->block)->invoke, a->block, i);
    if (atomic_fetch_add(&a->done, 1) + 1 == a->n) {
      pthread_mutex_lock(&a->lock);
      pthread_cond_signal(&a->cond);
      pthread_mutex_unlock(&a->lock);
    }
  }
}
static void apply_help(void *p) {
  Apply *a = p;
  Frame f = {frame, a->q};
  frame = &f;
  apply_run(a);
  frame = f.up;
  drop(a);
}
static void apply_all(void *p) {  // as work of its queue, which so counts it: a barrier waits for all of it
  Apply *a = p;
  for (int i = 0; i < a->helpers; i++) enqueue(DEFAULT_QUEUE, work_fn(apply_help, hold(a)));
  apply_run(a);  // the caller works too, so this ends even when every worker is taken; a late helper finds no index left
  pthread_mutex_lock(&a->lock);
  while (atomic_load(&a->done) < a->n) pthread_cond_wait(&a->cond, &a->lock);
  pthread_mutex_unlock(&a->lock);
}
static void apply(size_t n, Object *o, void *block, void (*fn)(void *, size_t), void *ctx) {
  Queue *q = o ? IMPL(Queue, o) : DEFAULT_QUEUE;
  if (!n) return;
  bool wide = true;
  for (Queue *up = q; up; up = up->target) wide &= up->concurrent;
  long cpus = sysconf(_SC_NPROCESSORS_ONLN);
  Apply *a = counted(sizeof *a, apply_destroy);
  pthread_mutex_init(&a->lock, NULL);
  cond_init(&a->cond);
  a->n = n;
  a->block = block;
  a->fn = fn;
  a->ctx = ctx;
  a->q = q;  // the caller's until every index is done, and later helpers only compare it
  if (wide) a->helpers = (int)((size_t)cpus < n ? (size_t)cpus : n) - 1;
  if (on_queue(q)) apply_all(a);
  else sync_work(q, &(Work){.fn = apply_all, .ctx = a});
  drop(a);
}
static void dispatch_apply(size_t n, Object *q, void *block) { apply(n, q, block, NULL, NULL); }
static void dispatch_apply_f(size_t n, Object *q, void *ctx, void (*fn)(void *, size_t)) { apply(n, q, NULL, fn, ctx); }

// A block made by dispatch_block_create wraps the original with a state that can be cancelled and waited for.
typedef struct { Counted c; atomic_int cancelled; Object *group; } BlockState;
typedef struct { ApxBlock b; void *inner; BlockState *state; } StateBlock;
static void state_destroy(void *p) { objc_release(((BlockState *)p)->group); }
static void state_copy(void *dst, const void *src) { const StateBlock *s = src; StateBlock *d = dst; d->inner = _Block_copy(s->inner); d->state = hold(s->state); }
static void state_dispose(const void *p) { const StateBlock *s = p; _Block_release(s->inner); drop(s->state); }
static void state_invoke(void *p, ...) {
  StateBlock *s = p;
  if (!atomic_load(&s->state->cancelled)) CALL_BLOCK(s->inner);
  if (atomic_fetch_or(&s->state->cancelled, 2) < 2) dispatch_group_leave(s->state->group);
}
static const struct { uintptr_t reserved, size; void (*copy)(void *, const void *); void (*dispose)(const void *); } state_desc = {0, sizeof(StateBlock), state_copy, state_dispose};
extern void *_NSConcreteStackBlock[];
static void *dispatch_block_create(unsigned long flags, void *block) {
  (void)flags;
  BlockState *st = counted(sizeof *st, state_destroy);
  st->group = dispatch_group_create();
  dispatch_group_enter(st->group);
  StateBlock s = {{_NSConcreteStackBlock, 1 << 25, 0, state_invoke, (void *)&state_desc}, block, st};
  void *r = _Block_copy(&s);
  drop(st);
  return r;
}
static void *dispatch_block_create_with_qos_class(unsigned long flags, unsigned qos, int rel, void *block) { (void)qos; (void)rel; return dispatch_block_create(flags, block); }
static BlockState *state_of(void *block) {
  if (((ApxBlock *)block)->invoke != state_invoke) apx_fail(134, "BUG IN CLIENT OF LIBDISPATCH: Invalid block object");
  return ((StateBlock *)block)->state;
}
static void dispatch_block_cancel(void *b) { atomic_fetch_or(&state_of(b)->cancelled, 1); }
static intptr_t dispatch_block_testcancel(void *b) { return atomic_load(&state_of(b)->cancelled) & 1; }
static intptr_t dispatch_block_wait(void *b, uint64_t t) { return dispatch_group_wait(state_of(b)->group, t); }
static void dispatch_block_notify(void *b, Object *q, void *block) { dispatch_group_notify(state_of(b)->group, q, block); }
static void dispatch_block_perform(unsigned long flags, void *block) { (void)flags; CALL_BLOCK(block); }

static void dispatch_set_context(Object *o, void *ctx) {
  if (o->isa == cls_source) IMPL(Source, o)->context = ctx;
  else if (o->isa == cls_queue || o->isa == cls_static) IMPL(Queue, o)->context = ctx;
}
static void *dispatch_get_context(Object *o) { return o->isa == cls_source ? IMPL(Source, o)->context : o->isa == cls_queue || o->isa == cls_static ? IMPL(Queue, o)->context : NULL; }
static void dispatch_set_finalizer_f(Object *o, apx_fn fn) { if (o->isa == cls_queue) IMPL(Queue, o)->finalizer = fn; }
static unsigned dispatch_queue_get_qos_class(Object *o, int *rel) {
  Queue *q = checked(o);
  if (rel) *rel = q->relative;
  return q->qos;
}
static unsigned qos_class_self(void) {
  for (Frame *f = frame; f; f = f->up) if (f->q->qos) return f->q->qos;
  return apx_is_main_thread() ? 0x21 : 0x15;
}
static unsigned qos_class_main(void) { return 0x21; }
// Classes of service change nothing here. That of another thread is not kept: it has the usual one.
static int pthread_get_qos_class(pthread_t t, unsigned *qos, int *rel) {
  if (qos) *qos = pthread_equal(t, pthread_self()) ? qos_class_self() : pthread_equal(t, main_thread) ? 0x21 : 0x15;
  if (rel) *rel = 0;
  return 0;
}
static void *pthread_override_start(pthread_t t, unsigned qos, int rel) { (void)t; (void)qos; (void)rel; return malloc(1); }
static int pthread_override_end(void *override) { free(override); return 0; }
static Object *dispatch_get_current_queue(void) {
  Queue *q = current_queue();
  if (!q) q = DEFAULT_QUEUE;  // a thread that is not GCD's
  if (q->main) return (Object *)&apx_main_queue;
  if (q->global) return &global_queues[q->slot];
  // Apps compare it with the queue they made. When that is gone while its last work runs, a new object takes its place.
  pthread_mutex_lock(&q->lock);
  Object *o = q->object;
  if (!o || !apx_try_retain(o)) o = q->object = object(cls_queue, hold(q));
  pthread_mutex_unlock(&q->lock);
  return objc_autorelease(o);
}

void apx_dispatch_early_init(void) {
  main_thread = pthread_self();
  cond_init(&main_cond);
  cond_init(&pool_cond);
  cond_init(&alarm_cond);
}
void apx_dispatch_init(void) {
  ObjcClass *root = objc_lookUpClass("NSObject");
  if (!root) apx_fail(1, "the frameworks define no NSObject");
  // As documented, each of them descends from OS_object, and a queue is a dispatch object. Swift refers to the classes by name
  // (DispatchQueue is OS_dispatch_queue) and asks an object for its class in a cast.
  enum { IMMORTAL = 1 };
  static ObjcClass *cls_object, *cls_dispatch;
  static const struct { ObjcClass **cls, **super; const char *symbol; void *dealloc; int flags; } classes[] = {
      // SYMBOLS-BEGIN
      {&cls_object, NULL, "_OBJC_CLASS_$_OS_object", NULL, 0}, {&cls_dispatch, &cls_object, "_OBJC_CLASS_$_OS_dispatch_object", NULL, 0},
      {&cls_queue, &cls_dispatch, "_OBJC_CLASS_$_OS_dispatch_queue", (void *)queue_dealloc, 0},
      {&cls_group, &cls_dispatch, "_OBJC_CLASS_$_OS_dispatch_group", (void *)object_dealloc, 0},
      {&cls_sem, &cls_dispatch, "_OBJC_CLASS_$_OS_dispatch_semaphore", (void *)object_dealloc, 0},
      {&cls_source, &cls_dispatch, "_OBJC_CLASS_$_OS_dispatch_source", (void *)source_dealloc, 0},
      {&cls_attr, &cls_dispatch, "_OBJC_CLASS_$_OS_dispatch_queue_attr", NULL, IMMORTAL},
      {&cls_log, &cls_object, "_OBJC_CLASS_$_OS_os_log", NULL, IMMORTAL},
      // SYMBOLS-END
      {&cls_static, &cls_queue, "_OBJC_CLASS_$_OS_dispatch_queue_static", NULL, IMMORTAL},
      {&cls_other, &cls_object, "_OBJC_CLASS_$_OS_static_object", NULL, IMMORTAL}};
  for (size_t i = 0; i < sizeof classes / sizeof *classes; i++) {
    ObjcClass *c = *classes[i].cls = objc_allocateClassPair(classes[i].super ? *classes[i].super : root, classes[i].symbol + 14, 0);
    if (classes[i].dealloc) class_addMethod(c, sel_registerName("dealloc"), classes[i].dealloc, "v16@0:8");
    objc_registerClassPair(c);
    if (classes[i].flags) apx_class_set_immortal(c);
  }
  ObjcClass *data = objc_lookUpClass("NSData"), *empty;  // the tests' small kit has none
  for (int i = 0; i < 2; i++) {
    // SYMBOLS-BEGIN: "_OBJC_CLASS_$_OS_dispatch_data" and, of the frameworks, "_OBJC_CLASS_$_OS_dispatch_io"
    // SYMBOLS-END
    // Swift casts the empty singleton to OS_dispatch_data when a message has no bytes.
    ObjcClass *parent = i ? cls_data : (data ? data : root);
    ObjcClass *c = objc_allocateClassPair(parent, i ? "OS_dispatch_data_empty" : "OS_dispatch_data", 0);
    if (i) empty = c; else cls_data = c;
    if (!i) class_addMethod(c, sel_registerName("dealloc"), (void *)object_dealloc, "v16@0:8");
    class_addMethod(c, sel_registerName("length"), (void *)data_length, "Q16@0:8");
    class_addMethod(c, sel_registerName("bytes"), (void *)data_row, "r^v16@0:8");
    class_addMethod(c, sel_registerName("copyWithZone:"), (void *)data_copy, "@24@0:8^{_NSZone=}16");
    objc_registerClassPair(c);
  }
  apx_class_set_immortal(empty);
  data_empty.isa = empty;
  apx_main_queue.isa = cls_static;
  apx_main_queue.impl = queue_new("com.apple.main-thread", false);
  apx_main_queue.impl->main = true;
  apx_main_queue.impl->qos = 0x21;
  queue_attr_concurrent.isa = cls_attr;
  for (int i = 0; i < GLOBAL_QUEUES; i++) {
    char label[64];
    snprintf(label, sizeof label, "com.apple.root.%s-qos", globals[i].name);
    global_queues[i] = (Object){cls_static, queue_new(label, true)};
    Queue *q = IMPL(Queue, &global_queues[i]);
    q->global = true;
    q->slot = (uint8_t)i;
    q->qos = globals[i].qos;
  }
}

// Swift's inlined DispatchQueue code puts back the voucher of the caller; there are none here.
static void *voucher_adopt(void *voucher) { return NULL; }

#define AS(name, fn) {name, (void *)fn}
const ApxSym apx_syms_dispatch[] = {
    // SYMBOLS-BEGIN
    {"__dispatch_main_q", &apx_main_queue}, {"__dispatch_queue_attr_concurrent", &queue_attr_concurrent},
    {"__dispatch_source_type_timer", source_types[0]}, {"__dispatch_source_type_data_add", source_types[1]},
    {"__dispatch_source_type_data_or", source_types[2]}, {"__dispatch_source_type_data_replace", source_types[3]},
    {"__dispatch_source_type_read", source_types[4]}, {"__dispatch_source_type_write", source_types[5]},
    {"__dispatch_source_type_vnode", source_types[6]}, {"__dispatch_source_type_signal", source_types[7]},
    {"__dispatch_source_type_memorypressure", source_types[8]}, {"__dispatch_source_type_proc", source_types[9]},
    {"__dispatch_source_type_mach_recv", source_types[10]}, {"__dispatch_source_type_mach_send", source_types[11]},
    X(dispatch_queue_create) AS("_dispatch_queue_create_with_target$V2", dispatch_queue_create_with_target),
    AS("_dispatch_queue_create_with_target", dispatch_queue_create_with_target),
    X(dispatch_queue_attr_make_with_qos_class) X(dispatch_queue_attr_make_initially_inactive)
    X(dispatch_queue_attr_make_with_autorelease_frequency)
    X(dispatch_get_global_queue) X(dispatch_queue_get_label) X(dispatch_async) X(dispatch_async_f) X(dispatch_sync) X(dispatch_sync_f)
    X(dispatch_barrier_async) X(dispatch_barrier_async_f) X(dispatch_barrier_sync)
    X(dispatch_barrier_sync_f) AS("_dispatch_async_and_wait_f", dispatch_sync_f), AS("_dispatch_barrier_async_and_wait_f", dispatch_barrier_sync_f),
    AS("_dispatch_async_and_wait", dispatch_sync), AS("_dispatch_barrier_async_and_wait", dispatch_barrier_sync),
    X(dispatch_queue_set_specific) X(dispatch_queue_get_specific) X(dispatch_get_specific) X(dispatch_set_target_queue)
    AS("_dispatch_assert_queue$V2", assert_queue), AS("_dispatch_assert_queue_not$V2", assert_queue_not),
    AS("_dispatch_assert_queue_barrier", assert_queue), AS("_dispatch_assert_queue", assert_queue), AS("_dispatch_assert_queue_not", assert_queue_not),
    X(dispatch_time) X(dispatch_walltime) X(dispatch_after) X(dispatch_after_f) X(dispatch_once) X(dispatch_once_f) X(dispatch_apply) X(dispatch_apply_f)
    X(dispatch_group_create) X(dispatch_group_enter) X(dispatch_group_leave) X(dispatch_group_async) X(dispatch_group_async_f)
    X(dispatch_group_notify) X(dispatch_group_notify_f) X(dispatch_group_wait)
    X(dispatch_semaphore_create) X(dispatch_semaphore_signal) X(dispatch_semaphore_wait)
    X(dispatch_source_create) X(dispatch_source_set_timer) X(dispatch_source_set_event_handler) X(dispatch_source_set_event_handler_f)
    X(dispatch_source_set_cancel_handler) X(dispatch_source_set_cancel_handler_f) X(dispatch_source_set_registration_handler)
    X(dispatch_source_cancel) X(dispatch_source_testcancel) X(dispatch_source_get_data) X(dispatch_source_get_handle) X(dispatch_source_get_mask) X(dispatch_source_merge_data)
    {"__dispatch_data_empty", &data_empty}, {"__dispatch_data_destructor_free", &data_free_p}, {"__dispatch_data_destructor_munmap", &data_munmap_p},
    X(dispatch_data_create) X(dispatch_data_get_size) X(dispatch_data_create_concat) X(dispatch_data_create_subrange)
    X(dispatch_data_create_map) X(dispatch_data_apply) X(dispatch_data_copy_region)
    X(dispatch_resume) X(dispatch_suspend) X(dispatch_activate) AS("_dispatch_retain", objc_retain), AS("_dispatch_release", objc_release),
    AS("_os_retain", objc_retain), AS("_os_release", objc_release), X(voucher_adopt)
    X(dispatch_set_context) X(dispatch_get_context) X(dispatch_set_finalizer_f) X(dispatch_queue_get_qos_class) X(qos_class_self)
    AS("_pthread_get_qos_class_np", pthread_get_qos_class), AS("_pthread_override_qos_class_start_np", pthread_override_start),
    AS("_pthread_override_qos_class_end_np", pthread_override_end),
    X(qos_class_main) X(dispatch_get_current_queue) AS("_dispatch_main", apx_run_loop_forever),
    X(dispatch_block_create) X(dispatch_block_create_with_qos_class) X(dispatch_block_cancel) X(dispatch_block_testcancel)
    X(dispatch_block_wait) X(dispatch_block_notify) X(dispatch_block_perform)
    // SYMBOLS-END
    {NULL, NULL}};
