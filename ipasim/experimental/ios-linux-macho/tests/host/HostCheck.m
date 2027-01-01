// What compiled apps expect of the runtime, GCD and the C library, checked against the ELF host alone (tests/host.py).
#include <assert.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <objc/NSObject.h>
#include <objc/message.h>
#include <objc/objc-internal.h>
#include <objc/runtime.h>
#include <os/lock.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/utsname.h>
#include <dirent.h>
#include <time.h>
#include <unistd.h>
#include "apx.h"

@interface NSString : NSObject - (const char *)UTF8String; - (unsigned long)length; @end
static int failed, passed;
#define CHECK(...) do { if (__VA_ARGS__) passed++; else { failed++; printf("FAIL %s:%d %s\n", __func__, __LINE__, #__VA_ARGS__); } } while (0)

static int deallocs, loads, inits;
@protocol Shape <NSObject> - (double)area; @optional - (void)grow; + (int)sides; @end
@interface Base : NSObject <Shape> { int _count; } @property(nonatomic) int count; @property(nonatomic, strong) id child; @property(nonatomic, weak) id parent; @property(copy) dispatch_block_t action; @end
@implementation Base
+ (void)load { loads++; }
+ (void)initialize { if (self == [Base class]) inits++; }
- (double)area { return 1.5; }
- (void)dealloc { deallocs++; }
- (int)describe:(int)a with:(double)b { return a + (int)b; }
@end
typedef struct { double x, y, w, h; } Rect;
typedef struct { long a, b, c; } Big;
@interface Derived : Base { @public double _extra; Rect _rect; } @end
@implementation Derived
- (double)area { return [super area] * 2; }
- (Rect)rect { return (Rect){1, 2, 3, 4}; }
- (Big)big { return (Big){7, 8, 9}; }
- (float)scale:(float)s by:(double)f { return s * (float)f; }
+ (int)sides { return 4; }
@end
@interface Base (More) - (int)more; + (int)classMore; - (int)describe:(int)a with:(double)b; @end
@implementation Base (More)
- (int)more { return 42; }
+ (int)classMore { return 43; }
- (int)describe:(int)a with:(double)b { return 1000 + a + (int)b; }
@end
static int sum(int n, ...) { va_list ap; va_start(ap, n); int t = 0; while (n--) t += va_arg(ap, int); va_end(ap); return t; }
@interface Spread : NSObject @end
@implementation Spread
- (int)sum:(int)n, ... { va_list ap; va_start(ap, n); int t = 0; while (n--) t += va_arg(ap, int); va_end(ap); return t; }
- (id)forwardTo { return nil; }
@end
@interface Doc : NSObject @end
@implementation Doc
- (void)unused {}
@end

// __ARCLite__, which Xcode linked into every app that supported old systems: a class that only the list of classes with
// +load names, with a vtable pointer that is not 0.
typedef struct RawClass { const struct RawClass *isa, *super; const void *cache, *vtable; const void *data; } RawClass;
typedef struct { unsigned flags, start, size, reserved; const void *ivar_layout; const char *name; const void *methods, *protocols, *ivars, *weak_layout, *properties; } RawRO;
extern const RawClass NSObjectClass __asm__("_OBJC_CLASS_$_NSObject"), NSObjectMeta __asm__("_OBJC_METACLASS_$_NSObject");
extern char emptyCache __asm__("__objc_empty_cache"), emptyVtable __asm__("__objc_empty_vtable");
static int raw_loads;
static void rawLoad(id self, SEL s) { raw_loads++; }
static struct { unsigned entsize, count; struct { const char *name, *types; void *imp; } m[1]; } raw_methods = {24, 1, {{"load", "v16@0:8", rawLoad}}};
static const RawRO raw_meta_ro = {1, 40, 40, 0, 0, "OnlyInLoadList", &raw_methods}, raw_ro = {0, 8, 8, 0, 0, "OnlyInLoadList"};
static RawClass raw_meta = {&NSObjectMeta, &NSObjectMeta, &emptyCache, &emptyVtable, &raw_meta_ro};
static RawClass raw_class = {&raw_meta, &NSObjectClass, &emptyCache, &emptyVtable, &raw_ro};
__attribute__((used, section("__DATA,__objc_nlclslist,regular,no_dead_strip"))) static RawClass *raw_entry = &raw_class;

static void objects(void) {
  CHECK(loads == 1);
  CHECK(raw_loads == 1);
  CHECK(objc_getClass("OnlyInLoadList") == (__bridge Class)(void *)&raw_class);
  CHECK(inits == 0);
  Derived *d = [Derived new];
  CHECK(inits == 1);
  CHECK(d.area == 3.0);
  CHECK([d more] == 42);
  CHECK([Derived classMore] == 43);
  CHECK([d describe:1 with:2.0] == 1003);
  Rect r = [d rect];
  CHECK(r.x == 1 && r.y == 2 && r.w == 3 && r.h == 4);
  Big b = [d big];
  CHECK(b.a == 7 && b.b == 8 && b.c == 9);
  CHECK([d scale:2.5f by:4] == 10.0f);
  d->_extra = 5; d.count = 3;
  CHECK(d->_extra == 5 && d.count == 3);
  CHECK([d isKindOfClass:[Base class]] && ![d isKindOfClass:[Doc class]]);
  CHECK(class_conformsToProtocol([Base class], @protocol(Shape)));
  CHECK([d respondsToSelector:@selector(area)] && ![d respondsToSelector:@selector(grow)] && [Derived respondsToSelector:@selector(sides)]);
  CHECK(sum(4, 1, 2, 3, 4) == 10);
  CHECK([[Spread new] sum:3, 10, 20, 30] == 60);
  CHECK(((int (*)(id, SEL, int, double))objc_msgSend)(d, sel_registerName("describe:with:"), 5, 6) == 1011);
  id nothing = nil;
  CHECK([nothing length] == 0 && [(Derived *)nothing rect].w == 0 && [(Base *)nothing area] == 0);
  Class made = objc_allocateClassPair([Base class], "Made", 0);
  class_addMethod(made, sel_registerName("more"), imp_implementationWithBlock(^(id self) { return 99; }), "i@:");
  class_addIvar(made, "tag", 8, 3, "q");
  objc_registerClassPair(made);
  Base *m = [made new];
  CHECK([m more] == 99);
  CHECK(!strcmp(class_getName([m class]), "Made") && objc_getClass("Made") == made);
  Method a = class_getInstanceMethod([Base class], @selector(more)), c = class_getInstanceMethod([Doc class], @selector(unused));
  CHECK(a && c && !strcmp(sel_getName(method_getName(a)), "more"));
  unsigned n = 0;
  objc_property_t *props = class_copyPropertyList([Base class], &n);
  CHECK(n == 8 && !strcmp(property_getName(props[0]), "count") && !strcmp(property_getName(props[4]), "hash"));  // Shape is an NSObject
  free(props);
  static char key;
  objc_setAssociatedObject(d, &key, m, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  CHECK(objc_getAssociatedObject(d, &key) == m);
  CHECK(strcmp(@"constant".UTF8String, "constant") == 0 && @"constant".length == 8);
}
static void memory(void) {
  deallocs = 0;
  __weak Base *weak;
  @autoreleasepool {
    Base *parent = [Base new];
    parent.child = [Base new];
    ((Base *)parent.child).parent = parent;
    weak = parent.child;
    CHECK(weak != nil && weak.parent == parent);
    static char key;
    objc_setAssociatedObject(parent, &key, [Base new], OBJC_ASSOCIATION_RETAIN);
  }
  CHECK(weak == nil);
  CHECK(deallocs == 3);
  deallocs = 0;
  __block int calls = 0;
  @autoreleasepool {
    Base *owner = [Base new];
    __weak Base *w = owner;
    owner.action = ^{ if (w) calls++; };
    owner.action();
    Base *kept = [Base new];
    dispatch_block_t b = ^{ calls += kept ? 10 : 0; };
    b();
    b = [(id)b copy];
    b();
  }
  CHECK(calls == 21);
  CHECK(deallocs == 2);
  // Weak references raced against the last release.
  for (int round = 0; round < 200; round++) {
    __block Base *obj = [Base new];
    __weak Base *w = obj;
    dispatch_group_t g = dispatch_group_create();
    for (int t = 0; t < 3; t++) dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{ for (int i = 0; i < 20; i++) { Base *s = w; if (s) (void)[s more]; } });
    obj = nil;
    dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
    if (round == 199) CHECK(w == nil);
  }
}
static __thread int tls = 7;
static __thread char tls_zero[100];
static void gcd(void) {
  dispatch_queue_t serial = dispatch_queue_create("test.serial", DISPATCH_QUEUE_SERIAL), conc = dispatch_queue_create("test.conc", DISPATCH_QUEUE_CONCURRENT);
  CHECK(!strcmp(dispatch_queue_get_label(serial), "test.serial") && !strcmp(dispatch_queue_get_label(dispatch_get_main_queue()), "com.apple.main-thread"));
  __block int order = 0, wrong = 0;
  for (int i = 0; i < 500; i++) dispatch_async(serial, ^{ if (order++ != i) wrong++; });
  __block int seen = 0;
  dispatch_sync(serial, ^{ seen = order; });
  CHECK(seen == 500 && wrong == 0);
  __block _Atomic int readers = 0, bad = 0;
  __block int value = 0;
  for (int i = 0; i < 200; i++) {
    if (i % 10) dispatch_async(conc, ^{ readers++; if (value % 2) bad++; readers--; });
    else dispatch_barrier_async(conc, ^{ if (readers) bad++; value++; if (readers) bad++; value++; });
  }
  dispatch_barrier_sync(conc, ^{ CHECK(readers == 0); });
  CHECK(value == 40 && bad == 0);
  static dispatch_once_t once;
  __block _Atomic int ran = 0;
  dispatch_apply(100, dispatch_get_global_queue(0, 0), ^(size_t i) { dispatch_once(&once, ^{ usleep(2000); ran++; }); if (ran != 1) bad++; });
  CHECK(ran == 1 && bad == 0);
  dispatch_semaphore_t sem = dispatch_semaphore_create(0);
  double t = (double)clock_gettime_nsec_np(CLOCK_MONOTONIC);
  CHECK(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC)) != 0);
  double waited = ((double)clock_gettime_nsec_np(CLOCK_MONOTONIC) - t) / 1e6;
  CHECK(waited > 45 && waited < 2000);
  dispatch_async(conc, ^{ tls = 9; tls_zero[5] = 1; dispatch_semaphore_signal(sem); });
  CHECK(dispatch_semaphore_wait(sem, dispatch_walltime(NULL, 20 * NSEC_PER_SEC)) == 0);
  CHECK(tls == 7 && tls_zero[5] == 0);
  static char specific;
  dispatch_queue_set_specific(serial, &specific, &specific, NULL);
  dispatch_sync(serial, ^{ CHECK(dispatch_get_specific(&specific) == &specific); });
  CHECK(dispatch_get_specific(&specific) == NULL);
}
static int compare(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }
static int wrap(char *out, size_t n, const char *fmt, ...) { va_list ap; va_start(ap, fmt); int r = vsnprintf(out, n, fmt, ap); va_end(ap); return r; }
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER, recursive = PTHREAD_RECURSIVE_MUTEX_INITIALIZER;
static pthread_cond_t cond = PTHREAD_COND_INITIALIZER;
static int turn;
static void *thread(void *arg) { pthread_mutex_lock(&mutex); turn = 1; pthread_cond_signal(&cond); while (turn != 2) pthread_cond_wait(&cond, &mutex); pthread_mutex_unlock(&mutex); return arg; }
static void libc(void) {
  char s[256];
  CHECK(snprintf(s, sizeof s, "%d %s %.2f %c %5ld|%-5u|%llx %%", -3, "text", 2.5, 'x', 12345678901L, 7u, 0xabcdefULL) > 0);
  CHECK(!strcmp(s, "-3 text 2.50 x 12345678901|7    |abcdef %"));
  long double ld = 1.25L;
  CHECK(wrap(s, sizeof s, "%Lf %d", ld, 5) == 10 && !strcmp(s, "1.250000 5"));
  int a = 0; double d = 0; char w[16];
  CHECK(sscanf("12 3.5 word", "%d %lf %15s", &a, &d, w) == 3 && a == 12 && d == 3.5 && !strcmp(w, "word"));
  errno = 0;
  CHECK(open("/nonexistent/file", O_RDONLY) == -1 && errno == ENOENT);
  errno = 0;
  CHECK(strtol("99999999999999999999", NULL, 10) == __LONG_MAX__ && errno == ERANGE);
  char dir[64] = "/tmp/hostcheck.XXXXXX", path[128];
  CHECK(mkdtemp(dir) != NULL);
  snprintf(path, sizeof path, "%s/f", dir);
  int fd = open(path, O_CREAT | O_EXCL | O_RDWR, 0640);
  CHECK(fd >= 0 && write(fd, "hello", 5) == 5 && close(fd) == 0);
  CHECK(open(path, O_CREAT | O_EXCL | O_RDWR, 0640) == -1 && errno == EEXIST);
  struct stat st;
  CHECK(stat(path, &st) == 0 && st.st_size == 5 && S_ISREG(st.st_mode) && (st.st_mode & 0777) == 0640 && st.st_mtime > 1600000000);
  CHECK(rmdir(dir) == -1 && errno == ENOTEMPTY);
  DIR *dp = opendir(dir);
  int names = 0, f = 0;
  for (struct dirent *e; (e = readdir(dp));) { names++; if (!strcmp(e->d_name, "f") && e->d_type == DT_REG && e->d_namlen == 1) f++; }
  closedir(dp);
  CHECK(names == 3 && f == 1);
  unlink(path); rmdir(dir);
  int v[] = {5, 3, 9, 1};
  qsort(v, 4, sizeof *v, compare);
  CHECK(v[0] == 1 && v[3] == 9);
  qsort_b(v, 4, sizeof *v, ^(const void *x, const void *y) { return *(const int *)y - *(const int *)x; });
  CHECK(v[0] == 9 && v[3] == 1);
  volatile double x = 0.5;
  CHECK(fabs(sin(x) * sin(x) + cos(x) * cos(x) - 1) < 1e-12 && fabs(__sincospi_stret(x).__sinval - 1) < 1e-12);
  char pat[10];
  memset_pattern4(pat, "abcd", 10);
  CHECK(!memcmp(pat, "abcdabcdab", 10));
  struct utsname u;
  CHECK(uname(&u) == 0 && !strncmp(u.machine, "iPhone", 6));
  size_t n = sizeof s;
  CHECK(sysctlbyname("hw.machine", s, &n, NULL, 0) == 0 && !strncmp(s, "iPhone", 6));
  int cpus = 0; n = sizeof cpus;
  CHECK(sysctlbyname("hw.ncpu", &cpus, &n, NULL, 0) == 0 && cpus > 0);
  struct timespec t1, t2;
  clock_gettime(CLOCK_MONOTONIC, &t1); usleep(3000); clock_gettime(CLOCK_MONOTONIC, &t2);
  CHECK((t2.tv_sec - t1.tv_sec) * 1000000000 + t2.tv_nsec - t1.tv_nsec > 2000000);
  pthread_t t;
  void *r = NULL;
  CHECK(pthread_create(&t, NULL, thread, (void *)5) == 0);
  pthread_mutex_lock(&mutex);
  while (turn != 1) pthread_cond_wait(&cond, &mutex);
  turn = 2;
  pthread_cond_signal(&cond);
  pthread_mutex_unlock(&mutex);
  CHECK(pthread_join(t, &r) == 0 && r == (void *)5);
  CHECK(pthread_mutex_lock(&recursive) == 0 && pthread_mutex_trylock(&recursive) == 0 && pthread_mutex_unlock(&recursive) == 0 && pthread_mutex_unlock(&recursive) == 0);
  struct timespec past = {1, 0};
  pthread_mutex_lock(&mutex);
  CHECK(pthread_cond_timedwait(&cond, &mutex, &past) == ETIMEDOUT);
  pthread_mutex_unlock(&mutex);
  static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
  __block int total = 0;
  dispatch_apply(8, dispatch_get_global_queue(0, 0), ^(size_t i) { for (int k = 0; k < 2000; k++) { os_unfair_lock_lock(&lock); total++; os_unfair_lock_unlock(&lock); } });
  CHECK(total == 16000);
}
// ---- Exceptions ----
__attribute__((objc_exception)) @interface NSException : NSObject
+ (instancetype)exceptionWithName:(NSString *)name reason:(NSString *)reason;
- (NSString *)name; - (NSString *)reason;
@end
static _Atomic int thrown, freed;
@interface Range : NSException @end
@implementation Range
+ (instancetype)make { thrown++; return [self exceptionWithName:@"NSRangeException" reason:@"index 5 beyond bounds [0 .. 2]"]; }
- (void)dealloc { freed++; }
@end
@interface Narrow : Range @end
@implementation Narrow @end
@interface Plain : NSObject @end  // no NSException, and no objc_exception attribute
@implementation Plain @end
__attribute__((objc_exception)) @interface AbsentException : NSObject @end  // declared by an SDK, missing in the kit

static char trace[64];
static void mark(char c) { size_t n = strlen(trace); trace[n] = c; trace[n + 1] = 0; }
static __attribute__((noinline)) void throw_range(void) { @throw [Range make]; }
static __attribute__((noinline)) void throw_plain(void) { @throw [Plain new]; }
#define ALL_SAVED "x19", "x20", "x21", "x22", "x23", "x24", "x25", "x26", "x27", "x28", "d8", "d9", "d10", "d11", "d12", "d13", "d14", "d15"
// Every frame saves the registers that belong to its caller, then overwrites them.
static __attribute__((noinline)) void spoil(int depth, void (*last)(void)) {
  __asm__ volatile("mov x19, #-1\n mov x20, x19\n mov x21, x19\n mov x22, x19\n mov x23, x19\n mov x24, x19\n mov x25, x19\n mov x26, x19\n"
                   "mov x27, x19\n mov x28, x19\n fmov d8, x19\n fmov d9, x19\n fmov d10, x19\n fmov d11, x19\n fmov d12, x19\n fmov d13, x19\n"
                   "fmov d14, x19\n fmov d15, x19" ::: ALL_SAVED);
  if (depth) spoil(depth - 1, last);
  else last();
  __asm__ volatile("" ::: ALL_SAVED);
}
// A frame that compact unwind information cannot describe, so that the linker keeps its DWARF.
extern void odd_frame(void (*fn)(void));
__asm__(".text\n.p2align 2\n_odd_frame:\n .cfi_startproc\n sub sp, sp, #64\n .cfi_def_cfa_offset 64\n str x30, [sp, #8]\n .cfi_offset w30, -56\n"
        " str x21, [sp, #32]\n .cfi_offset w21, -32\n str d11, [sp, #48]\n .cfi_offset b11, -16\n mov x21, #-1\n fmov d11, #1.0\n blr x0\n"
        " ldr x30, [sp, #8]\n ldr x21, [sp, #32]\n ldr d11, [sp, #48]\n add sp, sp, #64\n .cfi_def_cfa_offset 0\n ret\n .cfi_endproc\n");
static void nothing(void) {}
static void through_odd(void) { odd_frame(throw_range); }
static __attribute__((noinline)) double keep(long s, void (*fn)(void)) {  // more live values than there are saved registers
  long a = s * 3, b = s * 5, c = s * 7, d = s * 11, e = s * 13, f = s * 17, g = s * 19, h = s * 23;
  double t = (double)s, i = t * 1.5, j = t * 2.5, k = t * 3.5, l = t * 4.5, m = t * 5.5, n = t * 6.5, o = t * 7.5, p = t * 8.5;
  __asm__ volatile("" : "+r"(a), "+r"(b), "+r"(c), "+r"(d), "+r"(e), "+r"(f), "+r"(g), "+r"(h), "+w"(i), "+w"(j), "+w"(k), "+w"(l), "+w"(m), "+w"(n), "+w"(o), "+w"(p));
  int caught = 0;
  @try { spoil(3, fn); } @catch (Range *x) { caught = 1; }
  return caught + (double)(a ^ b << 1 ^ c << 2 ^ d << 3 ^ e << 4 ^ f << 5 ^ g << 6 ^ h << 7) + i / j + k / l * 3 + m / n * 5 + o / p * 7 + (i + j * 2 + k * 3 + l * 4 + m * 5 + n * 6 + o * 7 + p * 8);
}
static const char *kind(void (*fn)(void)) {
  @try { fn(); }
  @catch (AbsentException *e) { return "absent"; }
  @catch (Narrow *e) { return "narrow"; }
  @catch (Range *e) { return [e.name UTF8String]; }
  @catch (NSException *e) { return "exception"; }
  @catch (id e) { return "id"; }
  return "none";
}
static __attribute__((noinline)) void owner(void) { Base *a = [Base new], *b = [Base new]; a.child = b; throw_range(); [a more]; }
static void *throw_often(void *n) {
  long ok = 0;
  for (long i = 0; i < (long)n; i++) @autoreleasepool { @try { spoil(2, throw_range); } @catch (Range *e) { ok += e != nil; } }
  return (void *)ok;
}
@interface Fragile : NSObject + (int)value; @end
@implementation Fragile
+ (void)initialize { throw_range(); }
+ (int)value { return 7; }
@end
@interface Bomb : NSObject @end
@implementation Bomb
- (void)dealloc { throw_plain(); }
@end
static void throw_twice(void) { Bomb *b = [Bomb new]; throw_range(); (void)[b class]; }
static int refuse(id self, SEL sel, ApxCallFrame *f) { throw_range(); return 1; }
static __attribute__((noinline)) int deeper(volatile int *n) { volatile int m = *n + 1; return m > 0 ? deeper(&m) + m : 0; }
static __attribute__((noinline)) void begin_deep(void) { volatile int n = 0; n = deeper(&n); }
static void run_throw(void *ctx) { throw_range(); }
extern int cxx_quiet(int n);
extern void cxx_through(void (*fn)(void), int *closed);

static void exceptions(void) {
  // First, so that the images' tables are registered by several threads at once.
  pthread_t threads[8];
  for (int i = 0; i < 8; i++) pthread_create(&threads[i], NULL, throw_often, (void *)2000);
  for (int i = 0; i < 8; i++) { void *ok; pthread_join(threads[i], &ok); CHECK(ok == (void *)2000); }
  CHECK(thrown == 16000 && freed == 16000);

  CHECK(keep(1234567, throw_range) == keep(1234567, nothing) + 1);
  CHECK(keep(7654321, through_odd) == keep(7654321, nothing) + 1);

  trace[0] = 0;
  @try {
    mark('a');
    @try { mark('b'); throw_range(); mark('!'); } @finally { mark('c'); }
    mark('!');
  } @catch (NSException *e) { mark('d'); } @finally { mark('e'); }
  @try { mark('f'); } @catch (id e) { mark('!'); } @finally { mark('g'); }
  CHECK(!strcmp(trace, "abcdefg"));

  CHECK(!strcmp(kind(throw_range), "NSRangeException") && !strcmp(kind(throw_plain), "id") && !strcmp(kind(nothing), "none"));
  CHECK(!strcmp(kind((void *)imp_implementationWithBlock(^{ @throw [Narrow make]; })), "narrow"));
  CHECK(!strcmp(kind((void *)imp_implementationWithBlock(^{ @throw [NSException exceptionWithName:@"a" reason:nil]; })), "exception"));

  thrown = freed = 0;
  @autoreleasepool {
    NSException *first = [Range make], *second = [Narrow make];
    int steps = 0;
    @try {
      @try { @throw first; }
      @catch (NSException *e) {
        CHECK(e == first);
        @try { @throw second; } @catch (Narrow *n) { CHECK(n == second); steps++; }
        @try { @throw e; } @catch (NSException *same) { CHECK(same == first); steps++; }
        @try { @throw; } @catch (NSException *same) { CHECK(same == first); steps++; }
        @throw;
      }
    } @catch (NSException *e) { CHECK(e == first); steps++; }
    @try { @try { @throw first; } @catch (NSException *e) { @throw second; } @finally { steps++; } } @catch (NSException *e) { CHECK(e == second); steps++; }
    @try { @try { throw_range(); } @catch (Plain *e) { CHECK(!"caught by the wrong class"); } } @catch (...) { steps++; }
    CHECK(steps == 7);
  }
  CHECK(thrown == 3 && freed == 3);

  Base *lock = [Base new];
  @try { @synchronized(lock) { @synchronized(lock) { throw_range(); } } } @catch (NSException *e) {}
  dispatch_semaphore_t sem = dispatch_semaphore_create(0);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ @synchronized(lock) { dispatch_semaphore_signal(sem); } });
  CHECK(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0);

  deallocs = 0;
  @try { owner(); } @catch (NSException *e) { CHECK(deallocs == 2); }

  // Through the host's own frames.
  int got = 0;
  @try { [Fragile value]; } @catch (Range *e) { got++; }
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ if ([Fragile value] == 7) dispatch_semaphore_signal(sem); });
  CHECK(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0);
  apx_set_forward_handler(refuse);
  @try { [(Base *)[Doc new] more]; } @catch (Range *e) { got++; }
  apx_set_forward_handler(NULL);
  ApxCallFrame frame = {.x = {3}};
  @try { apx_invoke((void *)through_odd, &frame, 0); } @catch (Range *e) { got++; }
  int v[] = {5, 3, 9, 1};
  @try { qsort_b(v, 4, sizeof *v, ^(const void *x, const void *y) { throw_range(); return 0; }); } @catch (Range *e) { got++; }
  apx_timer_start(0, 0, run_throw, NULL);
  @try { apx_run_loop(apx_now() + 10, 0); } @catch (Range *e) { got++; }
  apx_main_async(run_throw, NULL);
  @try { apx_run_loop(apx_now() + 10, 0); } @catch (Range *e) { got++; }
  __block int inside = 0;
  dispatch_sync(dispatch_get_global_queue(0, 0), ^{ @try { throw_range(); } @catch (Range *e) { inside++; } });
  // With a pool: a worker empties its own only after dispatch_apply has returned, and `freed` is counted anew below.
  dispatch_apply(50, dispatch_get_global_queue(0, 0), ^(size_t i) { @autoreleasepool { @try { throw_range(); } @catch (Range *e) { @synchronized(lock) { inside++; } } } });
  CHECK(got == 6 && inside == 51);

  int closed = 0;
  CHECK(cxx_quiet(4) == 5);
  @try { cxx_through(throw_range, &closed); } @catch (Range *e) { closed += 10; }
  CHECK(closed == 11);

  thrown = freed = 0;
  uint64_t t = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);  // of this thread: other work on the machine does not count
  CHECK(throw_often((void *)100000) == (void *)100000);
  double ms = (double)(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t) / 1e6;
  printf("100000 exceptions through 4 frames: %.0f ms\n", ms);
  CHECK(freed == 100000 && ms < 40000);
}
static void on_uncaught(id e) { printf("handler got %s\n", [[(NSException *)e name] UTF8String]); fflush(stdout); }
static void uncaught(const char *how) {
  if (!strcmp(how, "throw")) { objc_setUncaughtExceptionHandler(on_uncaught); spoil(2, throw_range); }
  if (!strcmp(how, "throw-finally")) @try { throw_range(); } @finally { printf("finally ran\n"); fflush(stdout); }
  if (!strcmp(how, "throw-queue")) @try { dispatch_sync(dispatch_queue_create("q", NULL), ^{ throw_range(); }); } @catch (id e) { printf("not on iOS\n"); }
  if (!strcmp(how, "throw-cleanup")) @try { throw_twice(); } @catch (id e) { printf("not on iOS\n"); }
  if (!strcmp(how, "throw-thread")) { dispatch_async(dispatch_get_global_queue(0, 0), ^{ throw_plain(); }); sleep(20); }
}
static void done(void) {
  printf("host check: %d passed, %d failed\n", passed, failed);
  fflush(stdout);
  exit(failed ? 1 : 0);
}
static void loop(void) {
  __block int steps = 0;
  double t = (double)clock_gettime_nsec_np(CLOCK_MONOTONIC);
  dispatch_group_t g = dispatch_group_create();
  dispatch_group_enter(g);
  dispatch_async(dispatch_get_main_queue(), ^{ CHECK(pthread_main_np()); steps++; dispatch_group_leave(g); });
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    __block int got = 0;
    dispatch_sync(dispatch_get_main_queue(), ^{ got = pthread_main_np(); });
    CHECK(got == 1 && !pthread_main_np());
  });
  dispatch_block_t cancelled = dispatch_block_create(0, ^{ CHECK(!"cancelled block ran"); });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), cancelled);
  dispatch_block_cancel(cancelled);
  static dispatch_source_t timer;
  timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), 5 * NSEC_PER_MSEC, 0);
  dispatch_source_set_event_handler(timer, ^{ if (++steps == 6) dispatch_source_cancel(timer); });
  dispatch_source_set_cancel_handler(timer, ^{
    CHECK(steps >= 6);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
      double ms = ((double)clock_gettime_nsec_np(CLOCK_MONOTONIC) - t) / 1e6;
      CHECK(ms > 60);
      dispatch_group_notify(g, dispatch_get_main_queue(), ^{ done(); });
    });
  });
  dispatch_resume(timer);
}
int main(int argc, char **argv) {
  CHECK(argc == 1 && strstr(argv[0], "HostCheck"));
  const char *crash = getenv("HOSTCHECK_CRASH");
  if (crash && !strcmp(crash, "null")) { *(volatile int *)16 = 1; }
  if (crash && !strcmp(crash, "deep")) begin_deep();
  if (crash && !strcmp(crash, "selector")) { CHECK(((long (*)(id, SEL))objc_msgSend)([Doc new], sel_registerName("neverHeardOf")) == 0); done(); }
  if (crash && !strcmp(crash, "assert")) __assert_rtn("main", "HostCheck.m", 1, "0 == 1");
  if (crash && !strcmp(crash, "sync")) dispatch_sync(dispatch_get_main_queue(), ^{});
  if (crash && !strcmp(crash, "hang")) for (;;) usleep(1000);
  if (crash) uncaught(crash);
  @autoreleasepool { objects(); }
  @autoreleasepool { exceptions(); }
  memory();
  gcd();
  libc();
  loop();
  dispatch_main();
}
