// Both local IFUNCs need their resolvers to run before the constructor.
#ifdef SHARED_PAGE
// No writable globals. Only RELRO follows the executable segment.
static int value(void) { return 23; }
static void *pick(void) { return value; }
int local(void) __attribute__((visibility("hidden"), ifunc("pick")));
long check(void) { return local(); }
#else
static int count, observed;
static int one(void) { return 1; }
static int two(void) { return 2; }
static void *first(unsigned long flags, const unsigned long *info) {
  if ((flags & (1UL << 62)) && info && info[0] == 3 * sizeof(long) && (info[1] | (1UL << 62)) == flags) count++;
  return one;
}
static void *second(void) { count++; return two; }
int a(void) __attribute__((visibility("hidden"), ifunc("first")));
int b(void) __attribute__((visibility("hidden"), ifunc("second")));
__attribute__((constructor)) static void init(void) { observed = 10 * count + a() + b(); }
long check(void) { return observed; }
#endif
