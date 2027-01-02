// Part of libloaderfixture.so: functions of bionic that macOS or glibc has under the same name, but with other
// constants, structs or types (scripts/native-census.tsv, native/bionic_libc.c), so that the host's own would answer
// wrongly or write past the caller's struct. A device passes all of it. NativeLoaderTest runs it (checkLibc).
#define _GNU_SOURCE
#include <android/log.h>
#include <arpa/inet.h>
#include <ctype.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <fenv.h>
#include <float.h>
#include <fnmatch.h>
#include <glob.h>
#include <grp.h>
#include <ifaddrs.h>
#include <jni.h>
#include <langinfo.h>
#include <libgen.h>
#include <limits.h>
#include <link.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <locale.h>
#include <malloc.h>
#include <math.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <pwd.h>
#include <regex.h>
#include <sched.h>
#include <search.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/ptrace.h>
#include <sys/resource.h>
#include <sys/sendfile.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <sys/uio.h>
#include <sys/xattr.h>
#include <time.h>
#include <unistd.h>
#include <wchar.h>
#include <wctype.h>
#include <zlib.h>

static char err[400];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)
#define GUARDED(T, name) struct { T v; unsigned char after[512]; } name; memset(&name, 0xA5, sizeof name)
static int intact(const unsigned char *p, size_t n) {
  for (size_t i = 0; i < n; i++) if (p[i] != 0xA5) return 0;
  return 1;
}
#define INTACT(name) intact(name.after, sizeof name.after)

// The NDK aliases strerror_r to the GNU one under _GNU_SOURCE; this is the symbol the rest of the world links.
extern int posix_strerror_r(int, char *, size_t) __asm__("strerror_r");

static void *join_itself(void *arg) { return (void *)(intptr_t)pthread_join(pthread_self(), NULL); }

static long double quad_from_bits(uint64_t hi, uint64_t lo) {
  uint64_t b[2] = {lo, hi};
  long double v;
  memcpy(&v, b, 16);
  return v;
}
static void quad_to_bits(long double v, uint64_t *hi, uint64_t *lo) {
  uint64_t b[2];
  memcpy(b, &v, 16);
  *lo = b[0];
  *hi = b[1];
}
static int quad_is_nan(uint64_t hi, uint64_t lo) {
  return (hi >> 48 & 0x7fff) == 0x7fff && ((hi & ((1ull << 48) - 1)) || lo);
}

static const char *check_sqrtl(void) {
  // Exact 128-bit IEEE-754 binary128 vectors (specials, 113-bit precision, out-of-double exponents, subnormals).
  static const struct {
    const char *name;
    uint64_t in_hi, in_lo, want_hi, want_lo;
  } exact[] = {
      {"+0.0",     0x0000000000000000ull, 0x0000000000000000ull, 0x0000000000000000ull, 0x0000000000000000ull},
      {"-0.0",     0x8000000000000000ull, 0x0000000000000000ull, 0x8000000000000000ull, 0x0000000000000000ull},
      {"+Inf",     0x7fff000000000000ull, 0x0000000000000000ull, 0x7fff000000000000ull, 0x0000000000000000ull},
      {"1.0",      0x3fff000000000000ull, 0x0000000000000000ull, 0x3fff000000000000ull, 0x0000000000000000ull},
      {"4.0",      0x4001000000000000ull, 0x0000000000000000ull, 0x4000000000000000ull, 0x0000000000000000ull},
      {"2.0",      0x4000000000000000ull, 0x0000000000000000ull, 0x3fff6a09e667f3bcull, 0xc908b2fb1366ea95ull},
      {"3.0",      0x4000800000000000ull, 0x0000000000000000ull, 0x3fffbb67ae8584caull, 0xa73b25742d7078b8ull},
      {"0.5",      0x3ffe000000000000ull, 0x0000000000000000ull, 0x3ffe6a09e667f3bcull, 0xc908b2fb1366ea95ull},
      {"exact113", 0x3fff000020000100ull, 0x0200002000000001ull, 0x3fff000010000000ull, 0x0100000000000000ull},
      {"1-2^-113", 0x3ffeffffffffffffull, 0xffffffffffffffffull, 0x3ffeffffffffffffull, 0xffffffffffffffffull},
      {"1-2^-112", 0x3ffeffffffffffffull, 0xfffffffffffffffeull, 0x3ffeffffffffffffull, 0xffffffffffffffffull},
      {"1+2^-112", 0x3fff000000000000ull, 0x0000000000000001ull, 0x3fff000000000000ull, 0x0000000000000000ull},
      {"2^10000",  0x670f000000000000ull, 0x0000000000000000ull, 0x5387000000000000ull, 0x0000000000000000ull},
      {"2^-10000", 0x18ef000000000000ull, 0x0000000000000000ull, 0x2c77000000000000ull, 0x0000000000000000ull},
      {"LDBL_MAX", 0x7ffeffffffffffffull, 0xffffffffffffffffull, 0x5ffeffffffffffffull, 0xffffffffffffffffull},
      {"LDBL_MIN", 0x0001000000000000ull, 0x0000000000000000ull, 0x2000000000000000ull, 0x0000000000000000ull},
      {"sub_min",  0x0000000000000000ull, 0x0000000000000001ull, 0x1fc8000000000000ull, 0x0000000000000000ull},
      {"sub_odd",  0x0000000000000000ull, 0x0000000000000002ull, 0x1fc86a09e667f3bcull, 0xc908b2fb1366ea95ull},
      {"sub_hi",   0x0000000000000001ull, 0x0000000000000000ull, 0x1fe8000000000000ull, 0x0000000000000000ull},
      {"sub_max",  0x0000ffffffffffffull, 0xffffffffffffffffull, 0x1fffffffffffffffull, 0xffffffffffffffffull},
  };
  for (size_t i = 0; i < sizeof exact / sizeof exact[0]; i++) {
    volatile long double arg = quad_from_bits(exact[i].in_hi, exact[i].in_lo);
    uint64_t hi, lo;
    quad_to_bits(sqrtl(arg), &hi, &lo);
    if (hi != exact[i].want_hi || lo != exact[i].want_lo) {
      FAIL("sqrtl(%s) is %016llx_%016llx, want %016llx_%016llx", exact[i].name,
           (unsigned long long)hi, (unsigned long long)lo,
           (unsigned long long)exact[i].want_hi, (unsigned long long)exact[i].want_lo);
    }
  }
  long double (*volatile call_sqrtl)(long double) = sqrtl;
  static const struct {
    const char *name;
    uint64_t hi, lo;
  } nans[] = {
      {"-Inf",      0xffff000000000000ull, 0x0000000000000000ull},
      {"-1.0",      0xbfff000000000000ull, 0x0000000000000000ull},
      {"-sub_min",  0x8000000000000000ull, 0x0000000000000001ull},
      {"-LDBL_MAX", 0xfffeffffffffffffull, 0xffffffffffffffffull},
      {"+qNaN",     0x7fff800000000000ull, 0x0000000000001234ull},
      {"-qNaN",     0xffff800000000000ull, 0x0000000000000000ull},
      {"+sNaN",     0x7fff000000000000ull, 0x0000000000000001ull},
  };
  for (size_t i = 0; i < sizeof nans / sizeof nans[0]; i++) {
    uint64_t hi, lo;
    quad_to_bits(call_sqrtl(quad_from_bits(nans[i].hi, nans[i].lo)), &hi, &lo);
    if (!quad_is_nan(hi, lo) || !(hi & (1ull << 47))) {
      FAIL("sqrtl(%s) is %016llx_%016llx, want quiet NaN", nans[i].name,
           (unsigned long long)hi, (unsigned long long)lo);
    }
  }
  // Rounding modes: 2.0 rounds down in nearest and up in upward; 11.0 rounds up in nearest and down in downward;
  // 1-2^-113 carries out to 1.0 under FE_UPWARD. All three also pass under bionic's libm/compiler-rt.
  static const int modes[] = {FE_UPWARD, FE_DOWNWARD, FE_TOWARDZERO, FE_TONEAREST};
  static const struct {
    const char *name;
    uint64_t in_hi, in_lo;
    uint64_t want_hi[4], want_lo[4];
  } rounded[] = {
      {"2.0", 0x4000000000000000ull, 0x0000000000000000ull,
       {0x3fff6a09e667f3bcull, 0x3fff6a09e667f3bcull, 0x3fff6a09e667f3bcull, 0x3fff6a09e667f3bcull},
       {0xc908b2fb1366ea96ull, 0xc908b2fb1366ea95ull, 0xc908b2fb1366ea95ull, 0xc908b2fb1366ea95ull}},
      {"11.0", 0x4002600000000000ull, 0x0000000000000000ull,
       {0x4000a887293fd6f3ull, 0x4000a887293fd6f3ull, 0x4000a887293fd6f3ull, 0x4000a887293fd6f3ull},
       {0x4168ef24f1987216ull, 0x4168ef24f1987215ull, 0x4168ef24f1987215ull, 0x4168ef24f1987216ull}},
      {"1-2^-113", 0x3ffeffffffffffffull, 0xffffffffffffffffull,
       {0x3fff000000000000ull, 0x3ffeffffffffffffull, 0x3ffeffffffffffffull, 0x3ffeffffffffffffull},
       {0x0000000000000000ull, 0xffffffffffffffffull, 0xffffffffffffffffull, 0xffffffffffffffffull}},
  };
  for (int m = 0; m < 4; m++) {
    if (fesetround(modes[m])) FAIL("fesetround(%d) failed before sqrtl", modes[m]);
    for (size_t i = 0; i < sizeof rounded / sizeof rounded[0]; i++) {
      uint64_t hi, lo;
      quad_to_bits(call_sqrtl(quad_from_bits(rounded[i].in_hi, rounded[i].in_lo)), &hi, &lo);
      if (hi != rounded[i].want_hi[m] || lo != rounded[i].want_lo[m]) {
        fesetround(FE_TONEAREST);
        FAIL("sqrtl(%s) mode %d is %016llx_%016llx, want %016llx_%016llx", rounded[i].name, modes[m],
             (unsigned long long)hi, (unsigned long long)lo,
             (unsigned long long)rounded[i].want_hi[m], (unsigned long long)rounded[i].want_lo[m]);
      }
    }
  }
  return NULL;
}

// Strict IEEE-754 binary128 exception and directed-rounding checks (apksim Mac shim and Linux glibc both pass;
// bionic's compiler-rt soft-fp helpers leave FE_INVALID clear and ignore FE_TOWARDZERO in __divtf3).
const char *check_sqrtl_ieee(void) {
  long double (*volatile call_sqrtl)(long double) = sqrtl;
  static const struct {
    const char *name;
    uint64_t hi, lo;
    int invalid;
  } cases[] = {
      {"-Inf",      0xffff000000000000ull, 0x0000000000000000ull, 1},
      {"-1.0",      0xbfff000000000000ull, 0x0000000000000000ull, 1},
      {"-sub_min",  0x8000000000000000ull, 0x0000000000000001ull, 1},
      {"-LDBL_MAX", 0xfffeffffffffffffull, 0xffffffffffffffffull, 1},
      {"+qNaN",     0x7fff800000000000ull, 0x0000000000001234ull, 0},
      {"-qNaN",     0xffff800000000000ull, 0x0000000000000000ull, 0},
      {"+sNaN",     0x7fff000000000000ull, 0x0000000000000001ull, 1},
  };
  for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
    feclearexcept(FE_ALL_EXCEPT);
    uint64_t hi, lo;
    quad_to_bits(call_sqrtl(quad_from_bits(cases[i].hi, cases[i].lo)), &hi, &lo);
    int raised = fetestexcept(FE_INVALID) != 0;
    if (!quad_is_nan(hi, lo) || !(hi & (1ull << 47)) || raised != cases[i].invalid) {
      FAIL("sqrtl(%s) is %016llx_%016llx (FE_INVALID=%d, want %d)", cases[i].name,
           (unsigned long long)hi, (unsigned long long)lo, raised, cases[i].invalid);
    }
  }
  feclearexcept(FE_ALL_EXCEPT);
  (void)call_sqrtl(quad_from_bits(0x4001000000000000ull, 0));  // 4.0: exact
  if (fetestexcept(FE_INVALID | FE_INEXACT)) FAIL("sqrtl(4.0) raised an exception");
  feclearexcept(FE_ALL_EXCEPT);
  (void)call_sqrtl(quad_from_bits(0x4000000000000000ull, 0));  // 2.0: inexact
  if (!fetestexcept(FE_INEXACT) || fetestexcept(FE_INVALID)) FAIL("sqrtl(2.0) exceptions mismatch");
  static const int modes[] = {FE_UPWARD, FE_DOWNWARD, FE_TOWARDZERO, FE_TONEAREST};
  static const uint64_t want_lo[4] = {
      0xffffffffffffffffull, 0xfffffffffffffffeull, 0xfffffffffffffffeull, 0xffffffffffffffffull,
  };
  for (int m = 0; m < 4; m++) {
    if (fesetround(modes[m])) FAIL("fesetround(%d) failed", modes[m]);
    uint64_t hi, lo;
    quad_to_bits(call_sqrtl(quad_from_bits(0x3ffeffffffffffffull, 0xfffffffffffffffeull)), &hi, &lo);
    if (hi != 0x3ffeffffffffffffull || lo != want_lo[m]) {
      fesetround(FE_TONEAREST);
      FAIL("sqrtl(1-2^-112) mode %d is %016llx_%016llx, want 3ffeffffffffffff_%016llx",
           modes[m], (unsigned long long)hi, (unsigned long long)lo, (unsigned long long)want_lo[m]);
    }
  }
  return "ok";
}

const char *check_numbers(void) {
  // Error 35 is EDEADLK here and EAGAIN on macOS.
  char text[128] = "";
  if (!strstr(strerror(EDEADLK), "eadlock")) FAIL("strerror(EDEADLK) is \"%.80s\"", strerror(EDEADLK));
  int r = posix_strerror_r(EDEADLK, text, sizeof text);
  if (r || !strstr(text, "eadlock")) FAIL("strerror_r(EDEADLK) is %d, \"%.80s\"", r, text);
  if (!posix_strerror_r(EDEADLK, text, 4)) FAIL("strerror_r into 4 bytes says nothing");
  // long double is an IEEE quad: 112 bits of fraction, in a vector register.
  char *end;
  locale_t c = newlocale(LC_ALL_MASK, "C", NULL);
  static const double values[] = {0.5, -2.5, 1.5e300, -1e-300, 4.9406564584124654e-324, 0.0};
  for (size_t i = 0; i < sizeof values / sizeof values[0]; i++) {
    char s[64];
    wchar_t w[64];
    snprintf(s, sizeof s, "%.17gx", values[i]);
    for (size_t k = 0; k <= strlen(s); k++) w[k] = (wchar_t)s[k];
    wchar_t *wend;
    if ((double)strtold(s, &end) != values[i] || *end != 'x') FAIL("strtold(\"%s\") is %.17g, strtod %.17g at \"%s\"", s, (double)strtold(s, &end), strtod(s, NULL), end);
    if ((double)strtold_l(s, NULL, c) != values[i]) FAIL("strtold_l(\"%s\") is %.17g", s, (double)strtold_l(s, NULL, c));
    if ((double)wcstold(w, &wend) != values[i] || *wend != L'x') FAIL("wcstold(L\"%s\") is %.17g", s, (double)wcstold(w, &wend));
  }
  freelocale(c);
  if (!isinf((double)strtold("-inf", NULL)) || !isnan((double)strtold("nan", NULL))) FAIL("strtold of inf or nan");
  volatile double zero = 0, nothing = NAN;
  if (ilogb(zero) != FP_ILOGB0 || ilogb(nothing) != FP_ILOGBNAN || ilogbf((float)zero) != FP_ILOGB0) FAIL("ilogb(0) is %d, of NAN %d", ilogb(zero), ilogb(nothing));
  if (ilogb(1024) != 10 || ilogbf(0.5f) != -1) FAIL("ilogb(1024) is %d", ilogb(1024));
  // A half goes away from zero, and a fraction a double cannot hold beside its integer counts.
  volatile long double wide[] = {0.5L, -2.5L, 0.4999999999999999999999999L, 4611686018427387904.5L, -9223372036854775807.6L, 0x1p-16000L, 1e30L};
  static const long long nearest[] = {1, -3, 0, 4611686018427387905LL, LLONG_MIN, 0, LLONG_MAX};
  for (size_t i = 0; i < sizeof nearest / sizeof nearest[0]; i++) {
    if (llroundl(wide[i]) != nearest[i] || lroundl(wide[i]) != nearest[i]) FAIL("llroundl of number %zu is %lld", i, llroundl(wide[i]));
  }
  const char *sqrtl_err = check_sqrtl();
  if (sqrtl_err) return sqrtl_err;
  static const int modes[] = {FE_UPWARD, FE_DOWNWARD, FE_TOWARDZERO, FE_TONEAREST};
  static const double up[] = {2, 1, 1, 1}, down[] = {-1, -2, -1, -1};
  volatile double plus = 1.2, minus = -1.2;
  for (int i = 0; i < 4; i++) {
    if (fesetround(modes[i])) FAIL("fesetround(%d) failed", modes[i]);
    int mode = fegetround();
    double a = nearbyint(plus), b = nearbyint(minus);
    if (mode != modes[i] || a != up[i] || b != down[i]) {
      fesetround(FE_TONEAREST);
      FAIL("fesetround(%d): fegetround %d, 1.2 is %g, -1.2 is %g", modes[i], mode, a, b);
    }
  }
  struct lconv *l = localeconv();
  if (strcmp(l->decimal_point, ".") || l->int_frac_digits != CHAR_MAX || l->p_sign_posn != CHAR_MAX) FAIL("localeconv: \"%s\", %d", l->decimal_point, l->int_frac_digits);
  if (sched_get_priority_max(SCHED_FIFO) != 99 || sched_get_priority_min(SCHED_RR) != 1 || sched_get_priority_max(SCHED_OTHER)) FAIL("sched_get_priority_max(SCHED_FIFO) is %d", sched_get_priority_max(SCHED_FIFO));
  pthread_mutexattr_t attr;
  int type = -1;
  pthread_mutexattr_init(&attr);
  pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
  if (pthread_mutexattr_setprotocol(&attr, PTHREAD_PRIO_INHERIT)) FAIL("pthread_mutexattr_setprotocol failed");
  if (pthread_mutexattr_gettype(&attr, &type) || type != PTHREAD_MUTEX_RECURSIVE) FAIL("the mutex type is %d after its protocol", type);
  pthread_mutex_t m;
  pthread_mutex_init(&m, &attr);
  if (pthread_mutex_lock(&m) || pthread_mutex_trylock(&m)) FAIL("a recursive mutex with a protocol does not recurse");
  pthread_mutex_unlock(&m);
  pthread_mutex_unlock(&m);
  pthread_mutex_destroy(&m);
  // The types a static initialiser carries, which glibc keeps in another place (on x86_64 the first lock hung).
  static pthread_mutex_t recursive = PTHREAD_RECURSIVE_MUTEX_INITIALIZER_NP, checked = PTHREAD_ERRORCHECK_MUTEX_INITIALIZER_NP;
  if (pthread_mutex_lock(&recursive) || pthread_mutex_lock(&recursive) || pthread_mutex_trylock(&recursive)) FAIL("a static recursive mutex does not recurse");
  for (int i = 0; i < 3; i++) if (pthread_mutex_unlock(&recursive)) FAIL("unlock %d of a static recursive mutex", i);
  if (pthread_mutex_trylock(&checked) || pthread_mutex_lock(&checked) != EDEADLK || pthread_mutex_unlock(&checked)) FAIL("a static error-checking mutex");
  pthread_t thread;
  void *joined = NULL;
  if (pthread_create(&thread, NULL, join_itself, NULL) || pthread_join(thread, &joined) || (intptr_t)joined != EDEADLK) FAIL("pthread_join of the thread itself is %ld", (long)(intptr_t)joined);
  struct passwd *pw = getpwuid(getuid());
  if (!pw || pw->pw_uid != getuid() || !pw->pw_name[0] || pw->pw_dir[0] != '/' || !strstr(pw->pw_shell, "sh")) FAIL("getpwuid(getuid()) is %s", pw ? pw->pw_name : "NULL");
  GUARDED(struct passwd, own);
  struct passwd *out = NULL;
  char buf[512];
  if (getpwuid_r(getuid(), &own.v, buf, sizeof buf, &out) || out != &own.v || strcmp(own.v.pw_name, pw->pw_name)) FAIL("getpwuid_r");
  if (!INTACT(own)) FAIL("getpwuid_r wrote past struct passwd");
  return "ok";
}

// Android's locale is always "C" with UTF-8, whatever this process's is, and its *_l functions ignore theirs.
const char *check_locale(void) {
  static const struct { nl_item item; const char *text; } items[] = {
      {CODESET, "UTF-8"}, {RADIXCHAR, "."}, {THOUSEP, ""}, {D_FMT, "%F"}, {DAY_1, "Sunday"}, {ABDAY_7, "Sat"}, {MON_1, "January"}, {ABMON_12, "Dec"}, {YESEXPR, "^[yY]"}, {CRNCYSTR, ""}, {9999, ""}};
  for (size_t i = 0; i < sizeof items / sizeof items[0]; i++) {
    const char *text = nl_langinfo(items[i].item);
    if (!text || strcmp(text, items[i].text)) FAIL("nl_langinfo(%d) is \"%.40s\"", items[i].item, text ? text : "NULL");
  }
  if (strcmp(nl_langinfo_l(CODESET, LC_GLOBAL_LOCALE), "UTF-8") || MB_CUR_MAX != 4) FAIL("MB_CUR_MAX is %zu", MB_CUR_MAX);
  static const int bytes[] = {0xe9, 0xa0, 0x85, 0xc9, EOF};
  for (size_t i = 0; i < 5; i++) {
    volatile int c = bytes[i];
    if (isalpha(c) || isspace(c) || isupper(c) || isalnum(c) || isprint(c) || ispunct(c) || iscntrl(c) || tolower(c) != c || toupper(c) != c) FAIL("byte %#x has a class", c);
  }
  static int (*const tests[])(int) = {isupper, islower, isdigit, isspace, ispunct, iscntrl, isxdigit, isblank};
  static const char *const members[] = {"AZ", "az", "09", " \t\r", "!~_", "\n\x7f", "afAF09", " \t"};
  for (size_t i = 0; i < 8; i++) for (const char *p = members[i]; *p; p++) if (!tests[i](*p)) FAIL("class %zu lacks %#x", i, *p);
  if (!isalpha_l('a', LC_GLOBAL_LOCALE) || strtol_l("12x", NULL, 10, LC_GLOBAL_LOCALE) != 12 || strtod_l("1.5", NULL, LC_GLOBAL_LOCALE) != 1.5 || strtold_l("1.5", NULL, LC_GLOBAL_LOCALE) != 1.5L || wcstold_l(L"1.5", NULL, LC_GLOBAL_LOCALE) != 1.5L || towupper_l(0xe9, LC_GLOBAL_LOCALE) != 0xc9) FAIL("a function with LC_GLOBAL_LOCALE");
  float scanned[2] = {0, 0};  // glibc's own %as allocates a string
  if (sscanf("1.5s", "%as", scanned) != 1 || scanned[0] != 1.5f || swscanf(L"2.5s", L"%as", scanned) != 1 || scanned[0] != 2.5f) FAIL("sscanf(%%as) is %g", scanned[0]);
  volatile wint_t wide = 0xe9;
  if (towupper(wide) != 0xc9 || !iswalpha(wide) || !iswlower(wide) || !iswctype(0x4e2d, wctype("alpha")) || towctrans(0x3b1, wctrans("toupper")) != 0x391) FAIL("wide classes: towupper(0xe9) is %#x", towupper(wide));
  if (wcwidth(0x4e2d) != 2 || wcwidth('a') != 1 || wcwidth(0x301) != 0 || wcwidth(7) != -1 || wcswidth(L"a\u4e2d", 9) != 3) FAIL("wcwidth(U+4E2D) is %d", wcwidth(0x4e2d));
  if (wcscasecmp(L"\u00e9t\u00e9", L"\u00c9T\u00c9") || strcasecmp("Content-Type", "content-type") || !strcasecmp("\xe9", "\xc9") || !strncasecmp("\xe9", "\xc9", 1)) FAIL("strcasecmp or wcscasecmp");
  char sorted[8];
  if (strcoll("a", "B") <= 0 || strcoll_l("a", "B", LC_GLOBAL_LOCALE) <= 0 || wcscoll(L"a", L"B") <= 0 || strxfrm(sorted, "abc", sizeof sorted) != 3 || strcmp(sorted, "abc")) FAIL("strcoll(\"a\", \"B\") is %d", strcoll("a", "B"));
  struct tm t = {.tm_year = 70, .tm_mday = 1, .tm_wday = 4}, parsed = {0};
  char text[64];
  if (!strftime(text, sizeof text, "%A %B %x", &t) || strcmp(text, "Thursday January 01/01/70")) FAIL("strftime is \"%s\"", text);
  if (!strptime("Thursday 2 March 1972", "%A %d %B %Y", &parsed) || parsed.tm_mon != 2 || parsed.tm_year != 72) FAIL("strptime: month %d", parsed.tm_mon);
  if (strcmp(strsignal(SIGUSR1), "User signal 1") || strcmp(sys_siglist[SIGBUS], "Bus error") || strcmp(sys_signame[SIGCHLD], "CHLD")) FAIL("signal 10 is \"%s\"", strsignal(SIGUSR1));
  // liblog's levels, which answered -1 (loggable, whatever the priority). API 30: looked up.
  int (*loggable)(int, const char *, size_t, int) = (int (*)(int, const char *, size_t, int))dlsym(RTLD_DEFAULT, "__android_log_is_loggable_len");
  int32_t (*minimum)(void) = (int32_t (*)(void))dlsym(RTLD_DEFAULT, "__android_log_get_minimum_priority");
  if (loggable && (loggable(ANDROID_LOG_VERBOSE, "t", 1, ANDROID_LOG_INFO) || !loggable(ANDROID_LOG_ERROR, "t", 1, ANDROID_LOG_INFO))) FAIL("__android_log_is_loggable_len(VERBOSE)");
  if (minimum && minimum() < 0) FAIL("__android_log_get_minimum_priority is %d", minimum());
  if (!dlvsym(RTLD_DEFAULT, "strlen", "LIBC")) FAIL("dlvsym(strlen): %s", dlerror());
  void *libc = dlopen("libc.so", RTLD_NOW);
  if (!libc || !dlvsym(libc, "strlen", "LIBC")) FAIL("dlvsym(libc.so, strlen): %s", dlerror());
  return "ok";
}

static int glob_names(const glob_t *g, const char *const *names, size_t n) {
  if (g->gl_pathc != n) return 0;
  for (size_t i = 0; i < n; i++) if (!strstr(g->gl_pathv[g->gl_offs + i], names[i])) return 0;
  return !g->gl_pathv[g->gl_offs + n];
}
static int told;
static int glob_failed(const char *path, int e) { return told = e; }

// glibc's glob_t, flags and results are others, and macOS's gl_matchc is an int.
const char *check_glob(const char *dir) {
  char made[300], pattern[400];
  snprintf(made, sizeof made, "%s/globXXXXXX", dir);
  if (!mkdtemp(made)) FAIL("mkdtemp: errno %d", errno);
  static const char *const files[] = {"B.txt", "a.txt", "c.dat"};
  for (int i = 0; i < 3; i++) {
    snprintf(pattern, sizeof pattern, "%s/%s", made, files[i]);
    close(open(pattern, O_CREAT | O_WRONLY, 0600));
  }
  GUARDED(glob_t, g);
  snprintf(pattern, sizeof pattern, "%s/*.txt", made);
  int r = glob(pattern, 0, NULL, &g.v);
  if (r || !glob_names(&g.v, files, 2) || g.v.gl_matchc != 2 || g.v.gl_offs) FAIL("glob is %d with %zu paths, %zu matches", r, g.v.gl_pathc, g.v.gl_matchc);
  snprintf(pattern, sizeof pattern, "%s/*.dat", made);
  r = glob(pattern, GLOB_APPEND, NULL, &g.v);
  if (r || !glob_names(&g.v, files, 3) || g.v.gl_matchc != 1) FAIL("glob(GLOB_APPEND) is %d with %zu paths, %zu matches", r, g.v.gl_pathc, g.v.gl_matchc);
  globfree(&g.v);
  if (!INTACT(g)) FAIL("glob wrote past glob_t");
  g.v.gl_offs = 2;
  snprintf(pattern, sizeof pattern, "%s/{c,a}.*", made);
  r = glob(pattern, GLOB_DOOFFS | GLOB_NOSORT | GLOB_BRACE, NULL, &g.v);
  if (r || g.v.gl_pathc != 2 || g.v.gl_pathv[0] || g.v.gl_pathv[1] || !strstr(g.v.gl_pathv[2], "c.dat")) FAIL("glob(GLOB_DOOFFS | GLOB_BRACE) is %d with %zu paths", r, g.v.gl_pathc);
  globfree(&g.v);
  snprintf(pattern, sizeof pattern, "%s/none*", made);
  if ((r = glob(pattern, 0, NULL, &g.v)) != GLOB_NOMATCH) FAIL("glob of nothing is %d", r);
  r = glob(pattern, GLOB_NOCHECK, NULL, &g.v);
  if (r || g.v.gl_pathc != 1 || g.v.gl_matchc || strcmp(g.v.gl_pathv[0], pattern)) FAIL("glob(GLOB_NOCHECK) is %d with %zu paths, %zu matches", r, g.v.gl_pathc, g.v.gl_matchc);
  globfree(&g.v);
  snprintf(pattern, sizeof pattern, "%s/a.txt/*", made);
  r = glob(pattern, GLOB_ERR, glob_failed, &g.v);
  if (r != GLOB_NOMATCH && (r != GLOB_ABORTED || (told && told != ENOTDIR))) FAIL("glob below a file is %d, error %d", r, told);
  for (int i = 0; i < 3; i++) {
    snprintf(pattern, sizeof pattern, "%s/%s", made, files[i]);
    unlink(pattern);
  }
  rmdir(made);

  // macOS's popen refuses "e", its hdestroy frees the app's keys and its CRC table has 64-bit entries.
  FILE *f = popen("echo hi", "re");
  char line[16] = "";
  if (!f || !fgets(line, sizeof line, f) || strcmp(line, "hi\n") || pclose(f)) FAIL("popen(\"re\") read \"%s\", errno %d", line, errno);
  if (!hcreate(16)) FAIL("hcreate");
  ENTRY *e = hsearch((ENTRY){"key", line}, ENTER), *found = hsearch((ENTRY){"key", NULL}, FIND);
  if (!e || found != e || e->data != line || hsearch((ENTRY){"none", NULL}, FIND)) FAIL("hsearch");
  hdestroy();
  const unsigned *crc = (const unsigned *)get_crc_table();
  if (crc[0] || crc[1] != 0x77073096u || crc[255] != 0x2d02ef8du) FAIL("get_crc_table()[1] is %#x", crc[1]);
  struct group *group = getgrgid(getgid());
  if (!group || group->gr_gid != getgid() || !group->gr_name[0] || !group->gr_mem) FAIL("getgrgid(getgid()) is %s", group ? group->gr_name : "NULL");
  return "ok";
}

const char *check_text(const char *dir) {
  // bionic's regex_t is 32 bytes against glibc's 64, its regmatch_t 16 against 8; REG_NEWLINE and REG_NOSUB swap.
  GUARDED(regex_t, re);
  regmatch_t m[4];
  int r = regcomp(&re.v, "^([a-z]+)=(.*)$", REG_EXTENDED | REG_NEWLINE);
  if (r || !INTACT(re)) FAIL("regcomp is %d%s", r, INTACT(re) ? "" : " and wrote past regex_t");
  if (re.v.re_nsub != 2) FAIL("re_nsub is %zu", re.v.re_nsub);
  r = regexec(&re.v, "one\nkey=value\ntwo", 4, m, 0);
  if (r || m[0].rm_so != 4 || m[0].rm_eo != 13 || m[1].rm_so != 4 || m[1].rm_eo != 7 || m[2].rm_so != 8 || m[3].rm_so != -1) FAIL("regexec is %d, %d to %d, %d to %d", r, (int)m[0].rm_so, (int)m[0].rm_eo, (int)m[1].rm_so, (int)m[1].rm_eo);
  if (regexec(&re.v, "nothing", 4, m, 0) != REG_NOMATCH) FAIL("regexec matched nothing");
  regfree(&re.v);
  r = regcomp(&re.v, "(", REG_EXTENDED);
  char text[80] = "";
  if (r != REG_EPAREN || !regerror(r, &re.v, text, sizeof text) || !text[0]) FAIL("regcomp(\"(\") is %d, \"%s\"", r, text);
  if (fnmatch("a/*", "a/b/c", FNM_PATHNAME) != FNM_NOMATCH || fnmatch("a/*", "a/b/c", 0)) FAIL("fnmatch(FNM_PATHNAME)");
  if (fnmatch("\\*", "\\x", FNM_NOESCAPE) || fnmatch("\\*", "\\x", 0) != FNM_NOMATCH) FAIL("fnmatch(FNM_NOESCAPE)");
  // In read-only memory: bionic's leave the path alone, glibc's dirname writes into it.
  if (strcmp(basename("/usr/lib/"), "lib") || strcmp(dirname("/usr/lib/"), "/usr")) FAIL("basename is \"%s\", dirname \"%s\"", basename("/usr/lib/"), dirname("/usr/lib/"));
  if (strcmp(basename("/"), "/") || strcmp(basename(""), ".") || strcmp(dirname("file"), ".") || strcmp(dirname("/file"), "/")) FAIL("basename or dirname of a short path");
  int fd = open(dir, O_RDONLY | O_DIRECTORY);
  if (pathconf(dir, _PC_NAME_MAX) != 255 || fpathconf(fd, _PC_NAME_MAX) != 255) FAIL("pathconf(_PC_NAME_MAX) is %ld", pathconf(dir, _PC_NAME_MAX));
  close(fd);
  // The streams of code built for an old Android, &__sF[0..2], each 152 bytes.
  extern char old_streams[] __asm__("__sF");
  FILE *old_in = (FILE *)old_streams, *old_err = (FILE *)(old_streams + 304);
  if (fileno(old_in) != 0 || fileno(old_err) != 2 || ferror(old_err) || fputs("", old_err) < 0 || fflush(old_err)) FAIL("__sF[2] is file %d", fileno(old_err));
  if (fileno(stdin) != 0 || fileno(stderr) != 2 || ferror(stderr) || isatty(2)) FAIL("stderr is file %d", fileno(stderr));
  return "ok";
}

const char *check_transfers(const char *dir) {
  char a[512], buf[64] = "";
  snprintf(a, sizeof a, "%s/hostfixtureXXXXXX", dir);
  int in = mkostemp(a, O_CLOEXEC | O_APPEND);
  if (in < 0) FAIL("mkostemp: errno %d", errno);
  if (!(fcntl(in, F_GETFD) & FD_CLOEXEC) || !(fcntl(in, F_GETFL) & O_APPEND)) FAIL("mkostemp: no O_CLOEXEC or O_APPEND");
  unlink(a);
  if (write(in, "0123456789", 10) != 10) FAIL("write: errno %d", errno);
  if (lseek(in, 0, SEEK_DATA) != 0 || lseek(in, 0, SEEK_HOLE) != 10) FAIL("lseek: data at %ld, a hole at %ld", (long)lseek(in, 0, SEEK_DATA), (long)lseek(in, 0, SEEK_HOLE));
  if (posix_fadvise(in, 0, 0, POSIX_FADV_SEQUENTIAL)) FAIL("posix_fadvise failed");
  // sendfile's arguments are out, in, offset, count; macOS's another order, and to a socket only.
  int pair[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) FAIL("socketpair: errno %d", errno);
  off_t at = 2;
  if (sendfile(pair[0], in, &at, 5) != 5 || at != 7 || read(pair[1], buf, sizeof buf) != 5 || memcmp(buf, "23456", 5)) FAIL("sendfile: offset %ld, \"%.5s\"", (long)at, buf);
  lseek(in, 6, SEEK_SET);
  if (sendfile(pair[0], in, NULL, 100) != 4 || lseek(in, 0, SEEK_CUR) != 10 || read(pair[1], buf, sizeof buf) != 4 || memcmp(buf, "6789", 4)) FAIL("sendfile from the position: \"%.4s\"", buf);
  close(pair[0]);
  close(pair[1]);
  if (ftruncate64(in, 4) || pread64(in, buf, sizeof buf, 1) != 3) FAIL("ftruncate64 or pread64");
  close(in);
  snprintf(a, sizeof a, "%s/hostfixture_iovXXXXXX", dir);
  int iovfd = mkstemp(a);
  if (iovfd < 0) FAIL("mkstemp: errno %d", errno);
  unlink(a);
  if (write(iovfd, "0123456789", 10) != 10) FAIL("write iovfd: errno %d", errno);
  struct iovec wiov[2] = {{"ab", 2}, {"cde", 3}};
  if (pwritev64(iovfd, wiov, 2, 2) != 5) FAIL("pwritev64: errno %d", errno);
  char v1[3] = "", v2[4] = "";
  struct iovec riov[2] = {{v1, 2}, {v2, 3}};
  if (preadv64(iovfd, riov, 2, 1) != 5 || memcmp(v1, "1a", 2) || memcmp(v2, "bcd", 3)) {
    FAIL("preadv64: errno %d, \"%.2s\" \"%.3s\"", errno, v1, v2);
  }
  close(iovfd);
  int event = eventfd(0, 0);
  eventfd_t count = 0;
  if (eventfd_write(event, 3) || eventfd_read(event, &count) || count != 3) FAIL("eventfd_read gave %llu", (unsigned long long)count);
  close(event);
  void *p = memalign(4096, 100);
  if (!p || (uintptr_t)p % 4096) FAIL("memalign(4096) is %p", p);
  free(p);
  if (memrchr("a/b/c", '/', 5) == NULL || *(const char *)memrchr("a/b/c", '/', 5) != '/' || memrchr("abc", '/', 3)) FAIL("memrchr");

  struct sockaddr_in6 six = {.sin6_family = AF_INET6, .sin6_port = htons(80), .sin6_addr = in6addr_loopback};
  struct sockaddr_in four = {.sin_family = AF_INET, .sin_port = htons(443), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  char host[NI_MAXHOST] = "", service[NI_MAXSERV] = "";
  int r = getnameinfo((struct sockaddr *)&six, sizeof six, host, sizeof host, service, sizeof service, NI_NUMERICHOST | NI_NUMERICSERV);
  if (r || strcmp(host, "::1") || strcmp(service, "80")) FAIL("getnameinfo(IPv6) is %d, %s, %s", r, host, service);
  r = getnameinfo((struct sockaddr *)&four, sizeof four, host, sizeof host, service, sizeof service, NI_NUMERICHOST | NI_NUMERICSERV);
  if (r || strcmp(host, "127.0.0.1") || strcmp(service, "443")) FAIL("getnameinfo(IPv4) is %d, %s, %s", r, host, service);
  struct ifaddrs *list = NULL;
  if (getifaddrs(&list)) FAIL("getifaddrs: errno %d", errno);
  int loopback = 0;
  for (struct ifaddrs *i = list; i; i = i->ifa_next) {
    if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET || !i->ifa_netmask) continue;
    const struct sockaddr_in *mask = (const struct sockaddr_in *)i->ifa_netmask;
    if (((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr == htonl(INADDR_LOOPBACK) && (i->ifa_flags & IFF_LOOPBACK) && (i->ifa_flags & IFF_UP) && mask->sin_family == AF_INET && mask->sin_addr.s_addr == htonl(0xff000000)) loopback = 1;
  }
  freeifaddrs(list);
  if (!loopback) FAIL("getifaddrs has no 127.0.0.1/8");

  int listener = socket(AF_INET, SOCK_STREAM, 0), client = socket(AF_INET, SOCK_STREAM, 0);
  four.sin_port = 0;
  socklen_t len = sizeof four;
  if (bind(listener, (struct sockaddr *)&four, sizeof four) || listen(listener, 1) || getsockname(listener, (struct sockaddr *)&four, &len)) FAIL("listen: errno %d", errno);
  if (connect(client, (struct sockaddr *)&four, sizeof four)) FAIL("connect: errno %d", errno);
  struct sockaddr_in peer = {0};
  len = sizeof peer;
  int server = accept4(listener, (struct sockaddr *)&peer, &len, SOCK_NONBLOCK | SOCK_CLOEXEC);
  if (server < 0 || peer.sin_family != AF_INET) FAIL("accept4: errno %d, family %d", errno, peer.sin_family);
  if (!(fcntl(server, F_GETFL) & O_NONBLOCK) || !(fcntl(server, F_GETFD) & FD_CLOEXEC)) FAIL("accept4: no SOCK_NONBLOCK or SOCK_CLOEXEC");
  close(server);
  close(client);
  close(listener);
  return "ok";
}

// recvmmsg and sendmmsg (QUIC libraries): several datagrams a call, the kernel's rules for how many and when it waits.
const char *check_messages(void) {
  struct sockaddr_in to = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)}, from = to, names[4];
  socklen_t len = sizeof to;
  int in = socket(AF_INET, SOCK_DGRAM, 0), out = socket(AF_INET, SOCK_DGRAM, 0), pair[2];
  if (bind(in, (struct sockaddr *)&to, sizeof to) || getsockname(in, (struct sockaddr *)&to, &len)) FAIL("bind: errno %d", errno);
  if (bind(out, (struct sockaddr *)&from, sizeof from) || getsockname(out, (struct sockaddr *)&from, &len)) FAIL("bind: errno %d", errno);
  if (socketpair(AF_UNIX, SOCK_DGRAM, 0, pair)) FAIL("socketpair: errno %d", errno);
  static char big[70000], buf[4][8];
  struct iovec sent[4] = {{"one", 3}, {"tw", 2}, {"o!", 2}, {"thirteen here", 13}}, got[4];
  struct mmsghdr s[3] = {{{&to, sizeof to, &sent[0], 1}}, {{&to, sizeof to, &sent[1], 2}}, {{&to, sizeof to, &sent[3], 1}}}, own[3];
  struct mmsghdr fresh[4], many[4];
  for (int i = 0; i < 4; i++) {
    got[i] = (struct iovec){buf[i], sizeof buf[i]};
    fresh[i] = (struct mmsghdr){{&names[i], sizeof names[i], &got[i], 1}, 77};
  }
#define RECV(fd, n, flags, t) (memcpy(many, fresh, sizeof many), recvmmsg(fd, many, n, flags, t))
  errno = 0;
  if (RECV(in, 4, MSG_DONTWAIT, NULL) != -1 || errno != EAGAIN) FAIL("recvmmsg of nothing: errno %d", errno);
  int n = sendmmsg(out, s, 3, 0);
  if (n != 3 || s[0].msg_len != 3 || s[1].msg_len != 4 || s[2].msg_len != 13) FAIL("sendmmsg is %d (errno %d), %u %u %u bytes", n, errno, s[0].msg_len, s[1].msg_len, s[2].msg_len);
  n = RECV(in, 3, 0, NULL);  // waits for all three
  if (n != 3) FAIL("recvmmsg of three is %d, errno %d", n, errno);
  if (many[0].msg_len != 3 || many[1].msg_len != 4 || many[2].msg_len != 8 || memcmp(buf[0], "one", 3) || memcmp(buf[1], "two!", 4) || memcmp(buf[2], "thirteen", 8))
    FAIL("recvmmsg gave %u, %u, %u bytes: %.3s, %.4s, %.8s", many[0].msg_len, many[1].msg_len, many[2].msg_len, buf[0], buf[1], buf[2]);
  if (many[3].msg_len != 77) FAIL("recvmmsg wrote a fourth message: %u bytes", many[3].msg_len);
  if ((many[1].msg_hdr.msg_flags & MSG_TRUNC) || !(many[2].msg_hdr.msg_flags & MSG_TRUNC)) FAIL("MSG_TRUNC: %#x, %#x", many[1].msg_hdr.msg_flags, many[2].msg_hdr.msg_flags);
  if (many[1].msg_hdr.msg_namelen != sizeof from || names[1].sin_family != AF_INET || names[1].sin_port != from.sin_port || names[1].sin_addr.s_addr != from.sin_addr.s_addr)
    FAIL("the sender: %u bytes, family %d, port %d", many[1].msg_hdr.msg_namelen, names[1].sin_family, ntohs(names[1].sin_port));
  // How many, on a pair whose datagrams are there once sent (macOS's loopback takes a moment).
  for (int i = 0; i < 3; i++) own[i] = (struct mmsghdr){{NULL, 0, s[i].msg_hdr.msg_iov, s[i].msg_hdr.msg_iovlen}};
  if (sendmmsg(pair[0], own, 3, 0) != 3) FAIL("sendmmsg to a pair: errno %d", errno);
  // On a socket that waits: the first at least, then what is there.
  if ((n = RECV(pair[1], 4, MSG_WAITFORONE, NULL)) != 3) FAIL("recvmmsg(MSG_WAITFORONE) of three is %d, errno %d", n, errno);
  // The time limit is looked at after each datagram, and what is left of it is written back.
  struct timespec none = {0, 0}, some = {30, 0}, bad = {0, 1000000000};
  if (sendmmsg(pair[0], own, 3, 0) != 3) FAIL("sendmmsg to a pair: errno %d", errno);
  if ((n = RECV(pair[1], 4, 0, &none)) != 1 || none.tv_sec || none.tv_nsec) FAIL("recvmmsg without time is %d", n);
  if ((n = RECV(pair[1], 2, 0, &some)) != 2 || some.tv_sec < 1 || some.tv_sec > 29) FAIL("recvmmsg with 30 s is %d, %ld s left", n, (long)some.tv_sec);
  errno = 0;
  if (RECV(pair[1], 1, 0, &bad) != -1 || errno != EINVAL) FAIL("recvmmsg with 10^9 ns: errno %d", errno);
  // Sending stops at the first that fails: the ones before it are the answer, its error the next call's.
  sent[1] = (struct iovec){big, sizeof big};
  if ((n = sendmmsg(out, s, 3, 0)) != 1) FAIL("sendmmsg with a second datagram too large is %d, errno %d", n, errno);
  errno = 0;
  if (sendmmsg(out, s + 1, 2, 0) != -1 || errno != EMSGSIZE) FAIL("sendmmsg of one too large: errno %d", errno);
  if (RECV(in, 1, 0, NULL) != 1 || RECV(in, 4, MSG_DONTWAIT, NULL) != -1) FAIL("more than the first datagram was sent");
  // None at all, and descriptors that are no sockets.
  int file = open("/dev/null", O_RDWR);
  if (RECV(in, 0, 0, NULL) || sendmmsg(out, s, 0, 0)) FAIL("no messages: errno %d", errno);
  errno = 0;
  if (recvmmsg(-1, many, 0, 0, NULL) != -1 || errno != EBADF) FAIL("recvmmsg(-1): errno %d", errno);
  errno = 0;
  if (sendmmsg(file, s, 1, 0) != -1 || errno != ENOTSOCK) FAIL("sendmmsg to a file: errno %d", errno);
  // As system calls, which Go's runtime makes itself (rawfixture.c).
  errno = 0;
  if (syscall(__NR_sendmmsg, file, s, 1, 0) != -1 || errno != ENOTSOCK) FAIL("the sendmmsg system call: errno %d", errno);
  if (sendmmsg(pair[0], own, 1, 0) != 1 || syscall(__NR_recvmmsg, pair[1], memcpy(many, fresh, sizeof many), 4, MSG_DONTWAIT, NULL) != 1 || many[0].msg_len != 3)
    FAIL("the recvmmsg system call: errno %d", errno);
  // The addresses of the interfaces, whose socket is not a real one on a Mac.
  struct { struct nlmsghdr h; struct ifaddrmsg m; } ask = {{sizeof ask, RTM_GETADDR, NLM_F_REQUEST | NLM_F_DUMP, 7, 0}, {0}};
  struct iovec question = {&ask, sizeof ask}, answer = {big, sizeof big};
  struct mmsghdr q = {{NULL, 0, &question, 1}}, a = {{NULL, 0, &answer, 1}};
  int nl = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_ROUTE);
  if (nl < 0 || sendmmsg(nl, &q, 1, 0) != 1 || q.msg_len != sizeof ask) FAIL("sendmmsg to netlink: errno %d", errno);
  struct nlmsghdr *first = (struct nlmsghdr *)big;
  if ((n = recvmmsg(nl, &a, 1, 0, NULL)) != 1 || a.msg_len < sizeof *first || first->nlmsg_type != RTM_NEWADDR || first->nlmsg_seq != 7)
    FAIL("recvmmsg from netlink is %d (errno %d), %u bytes, type %d", n, errno, a.msg_len, first->nlmsg_type);
  close(nl);
  close(file);
  close(in);
  close(out);
  close(pair[0]);
  close(pair[1]);
  return "ok";
}

// Attributes of the app's files: names under "user.", which the calls by path, by descriptor and Java (FrameworkNativesTest) share.
const char *check_attributes(const char *dir) {
  char p[512], link[520], v[16], names[256];
  snprintf(p, sizeof p, "%s/attributesXXXXXX", dir);
  int fd = mkstemp(p);
  if (fd < 0) FAIL("mkstemp: errno %d", errno);
  snprintf(link, sizeof link, "%s.link", p);
  if (symlink(p, link)) FAIL("symlink: errno %d", errno);
#define ERRNO(call, e) do { errno = 0; if ((call) != -1 || errno != (e)) FAIL("%s: errno %d, not %d", #call, errno, e); } while (0)
  ERRNO(getxattr(p, "user.a", v, sizeof v), ENODATA);
  ERRNO(setxattr(p, "user.a", "1", 1, XATTR_REPLACE), ENODATA);
  if (setxattr(p, "user.a", "12345", 5, XATTR_CREATE)) FAIL("setxattr: errno %d", errno);
  ERRNO(setxattr(p, "user.a", "1", 1, XATTR_CREATE), EEXIST);
  if (getxattr(link, "user.a", NULL, 0) != 5 || fgetxattr(fd, "user.a", v, sizeof v) != 5 || memcmp(v, "12345", 5)) FAIL("getxattr: errno %d", errno);
  ERRNO(getxattr(p, "user.a", v, 2), ERANGE);
  if (syscall(__NR_getxattr, p, "user.a", v, sizeof v) != 5) FAIL("the getxattr system call: errno %d", errno);
  if (fsetxattr(fd, "user.bc", "", 0, 0) || getxattr(p, "user.bc", v, sizeof v)) FAIL("an empty value: errno %d", errno);
  ssize_t n = listxattr(p, NULL, 0);
  if (n < 15 || n > (ssize_t)sizeof names || flistxattr(fd, names, sizeof names) != n) FAIL("listxattr is %zd, errno %d", n, errno);
  int seen = 0;
  for (char *s = names; s < names + n; s += strlen(s) + 1) {
    if (!strcmp(s, "user.a") || !strcmp(s, "user.bc")) seen++;
    else if (strncmp(s, "security.", 9)) FAIL("listxattr has \"%s\"", s);
  }
  if (seen != 2) FAIL("listxattr has %d of 2", seen);
  ERRNO(listxattr(p, names, 3), ERANGE);
  // What an app may not: other namespaces, a link's own.
  ERRNO(setxattr(p, "plain", "1", 1, 0), EOPNOTSUPP);
  ERRNO(getxattr(p, "plain", v, sizeof v), EOPNOTSUPP);
  ERRNO(setxattr(p, "user.a", "1", 1, 4), EINVAL);
  ERRNO(setxattr(p, "", "1", 1, 0), ERANGE);
  ERRNO(lsetxattr(link, "user.a", "1", 1, 0), EPERM);
  ERRNO(lgetxattr(link, "user.a", v, sizeof v), ENODATA);
  ERRNO(getxattr("/no/such/file", "user.a", v, sizeof v), ENOENT);
  if (removexattr(p, "user.a") || fremovexattr(fd, "user.bc")) FAIL("removexattr: errno %d", errno);
  ERRNO(removexattr(p, "user.a"), ENODATA);
  ERRNO(fgetxattr(-1, "user.a", v, sizeof v), EBADF);
  close(fd);
  unlink(link);
  unlink(p);
  return "ok";
}

// The file "pushed" has apksim's own mark (NativeLoaderTest), which is not there for the app.
const char *check_pushed(const char *dir) {
  char p[512], v[16];
  snprintf(p, sizeof p, "%s/pushed", dir);
  ssize_t n = listxattr(p, v, sizeof v);
  if (n) FAIL("listxattr is %zd, errno %d", n, errno);
  ERRNO(getxattr(p, "user.apksim.pushed", v, sizeof v), ENODATA);
  ERRNO(removexattr(p, "user.apksim.pushed"), ENODATA);
  ERRNO(setxattr(p, "user.apksim.pushed", "", 0, 0), EPERM);
  return "ok";
}

// A library's own "let nobody debug this": answered, but whoever started this process does not become its tracer.
// Not for a device, where zygote would.
const char *check_traceme(void) {
  if (ptrace(PTRACE_TRACEME, 0, NULL, NULL)) FAIL("PTRACE_TRACEME: errno %d", errno);
  char line[256];
  int tracer = 0;
  FILE *f = fopen("/proc/self/status", "r");
  while (f && fgets(line, sizeof line, f)) sscanf(line, "TracerPid: %d", &tracer);
  if (f) fclose(f);
  if (tracer) FAIL("process %d traces this one", tracer);
  return "ok";
}

// What crash reporters and metrics libraries read of their own process, with fopen and with open: the pid, and a start
// that fits the clock native code reads (CLOCK_BOOTTIME, in ticks of _SC_CLK_TCK).
static const char *stat_of_self(char *stat) {
  int pid = 0;
  long long start = -1, hz = sysconf(_SC_CLK_TCK);
  const char *p = strrchr(stat, ')');
  if (sscanf(stat, "%d (", &pid) != 1 || pid != getpid() || !p) FAIL("not this process's stat: %s", stat);
  for (int field = 2; p && field < 22; field++) p = strchr(p + 1, ' ');
  if (!p || sscanf(p, " %lld", &start) != 1) FAIL("no start time: %s", stat);
  struct timespec now;
  clock_gettime(CLOCK_BOOTTIME, &now);
  long long age = now.tv_sec - start / hz;
  // A test's process is minutes old at most, a machine that counts from its own boot seldom. In apksim's Linux image, whose
  // /proc/version can be read (a device refuses it, a Mac has none), it is the kernel's own answer, of a JVM of any age.
  long long most = access("/proc/version", R_OK) ? 300 : 24 * 3600;
  if (age < -1 || age > most) FAIL("started %lld s ago (start %lld, %lld a second)", age, start, hz);
  return NULL;
}
const char *check_proc(void) {
  char stat[1024] = "", line[256];
  FILE *f = fopen("/proc/self/stat", "re");
  if (!f) FAIL("fopen /proc/self/stat: errno %d", errno);
  size_t n = fread(stat, 1, sizeof stat - 1, f);
  fclose(f);
  stat[n] = 0;
  const char *bad = stat_of_self(stat);
  if (bad) return bad;
  snprintf(line, sizeof line, "/proc/%d/stat", getpid());
  int fd = open(line, O_RDONLY | O_CLOEXEC);
  if (fd < 0) FAIL("open %s: errno %d", line, errno);
  ssize_t r = read(fd, stat, sizeof stat - 1);
  close(fd);
  stat[r < 0 ? 0 : r] = 0;
  if ((bad = stat_of_self(stat))) return bad;

  int pid = 0, tracer = -1, threads = 0;
  if (!(f = fopen("/proc/self/status", "re"))) FAIL("fopen /proc/self/status: errno %d", errno);
  while (fgets(line, sizeof line, f)) {
    sscanf(line, "Pid: %d", &pid);
    sscanf(line, "TracerPid: %d", &tracer);
    sscanf(line, "Threads: %d", &threads);
  }
  fclose(f);
  if (pid != getpid() || tracer != 0 || threads < 2) FAIL("status: Pid %d, TracerPid %d, Threads %d", pid, tracer, threads);
  if (access("/proc/self/stat", R_OK) || access("/proc/self/no-such-file", F_OK) != -1) FAIL("access: errno %d", errno);
  if ((fd = open("/proc/self/apksim-probe", O_RDWR | O_CREAT, 0600)) >= 0) FAIL("a file was made in /proc/self");
  if (!unlink("/proc/self/stat") || !rename("/proc/self/stat", "/proc/self/apksim-probe") || access("/proc/self/stat", R_OK)) FAIL("/proc/self/stat could be deleted or renamed");
  return "ok";
}

// The process's limits, open files and threads there, as crash reporters, leak monitors and native code that is handed a
// descriptor read them (issue 1095). [folder]: one the app may write to.
/** Whether the folder [dir] lists [name]; -1 when it cannot be opened. */
static int lists(const char *dir, long name) {
  char want[24];
  snprintf(want, sizeof want, "%ld", name);
  DIR *d = opendir(dir);
  if (!d) return -1;
  int found = 0;
  for (struct dirent *e; (e = readdir(d));) found |= !strcmp(e->d_name, want);
  closedir(d);
  return found;
}
static int limit_is(rlim_t v, const char *said) { return v == RLIM_INFINITY ? !strcmp(said, "unlimited") : strtoull(said, NULL, 10) == v; }
static const char *check_limits(void) {
  static const struct { const char *name; int resource; } rows[] = {
      {"Max open files", RLIMIT_NOFILE}, {"Max stack size", RLIMIT_STACK}, {"Max core file size", RLIMIT_CORE},
      {"Max address space", RLIMIT_AS}, {"Max pending signals", RLIMIT_SIGPENDING}, {"Max realtime timeout", RLIMIT_RTTIME}};
  char line[256];
  FILE *f = fopen("/proc/self/limits", "re");
  if (!f) FAIL("fopen /proc/self/limits: errno %d", errno);
  int seen = 0;
  while (fgets(line, sizeof line, f)) {
    for (size_t i = 0; i < sizeof rows / sizeof rows[0]; i++) {
      if (strncmp(line, rows[i].name, strlen(rows[i].name))) continue;
      char soft[32] = "", hard[32] = "";
      struct rlimit r;
      if (getrlimit(rows[i].resource, &r)) break;
      if (sscanf(line + 25, "%31s %31s", soft, hard) != 2 || !limit_is(r.rlim_cur, soft) || !limit_is(r.rlim_max, hard)) {
        fclose(f);
        FAIL("getrlimit says %llu %llu, the file %s", (unsigned long long)r.rlim_cur, (unsigned long long)r.rlim_max, line);
      }
      seen++;
    }
  }
  fclose(f);
  if (seen != (int)(sizeof rows / sizeof rows[0])) FAIL("%d of the limits in the file", seen);
  return NULL;
}
static const char *check_descriptors(const char *folder) {
  char path[512], link[64], target[512], text[8] = "";
  snprintf(path, sizeof path, "%s/proc-fd", folder);
  int fd = open(path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (fd < 0 || write(fd, "abcd", 4) != 4) FAIL("%s: errno %d", path, errno);
  snprintf(link, sizeof link, "/proc/self/fd/%d", fd);
  if (lists("/proc/self/fd", fd) != 1) FAIL("/proc/self/fd does not list %d: errno %d", fd, errno);
  struct stat s, l;
  if (stat(link, &s) || !S_ISREG(s.st_mode) || s.st_size != 4) FAIL("stat %s: errno %d", link, errno);
  if (lstat(link, &l) || !S_ISLNK(l.st_mode)) FAIL("lstat %s: errno %d", link, errno);
  ssize_t n = readlink(link, target, sizeof target - 1);
  if (n <= 0) FAIL("readlink %s: errno %d", link, errno);
  target[n] = 0;
  struct stat t;
  if (stat(target, &t) || t.st_ino != s.st_ino || !strstr(target, "/proc-fd")) FAIL("%s leads to %s", link, target);
  // Opening the link opens the file again, from its start: what a library given such a path does.
  int again = open(link, O_RDONLY | O_CLOEXEC);
  if (again < 0 || read(again, text, sizeof text) != 4 || memcmp(text, "abcd", 4)) FAIL("open %s: errno %d, \"%.4s\"", link, errno, text);
  close(again);
  unlink(path);
  n = readlink(link, target, sizeof target - 1);
  target[n < 0 ? 0 : n] = 0;
  if (!strstr(target, "/proc-fd (deleted)")) FAIL("a deleted file's is \"%s\"", target);
  close(fd);
  if (lists("/proc/self/fd", fd) == 1 && readlink(link, target, sizeof target - 1) > 0 && strstr(target, "/proc-fd")) FAIL("%d is still listed", fd);

  int p[2];
  if (pipe2(p, O_CLOEXEC)) FAIL("pipe2: errno %d", errno);
  char ends[2][64] = {"", ""};
  for (int i = 0; i < 2; i++) {
    snprintf(link, sizeof link, "/proc/self/fd/%d", p[i]);
    n = readlink(link, ends[i], sizeof ends[i] - 1);
    if (n <= 0 || strncmp(ends[i], "pipe:[", 6)) FAIL("a pipe's is \"%s\", errno %d", ends[i], errno);
  }
  if (strcmp(ends[0], ends[1])) FAIL("a pipe's two ends are %s and %s", ends[0], ends[1]);
  snprintf(link, sizeof link, "/proc/self/fd/%d", p[0]);
  if ((again = open(link, O_RDONLY | O_CLOEXEC)) < 0 || write(p[1], "xy", 2) != 2 || read(again, text, 2) != 2) FAIL("a pipe by its number: errno %d", errno);
  close(again), close(p[0]), close(p[1]);
  int k = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC, 0);
  snprintf(link, sizeof link, "/proc/self/fd/%d", k);
  n = readlink(link, target, sizeof target - 1);
  target[n < 0 ? 0 : n] = 0;
  close(k);
  if (strncmp(target, "socket:[", 8)) FAIL("a socket's is \"%s\"", target);
  if (access("/proc/self/fd/99999", F_OK) != -1 || errno != ENOENT) FAIL("a number that is not open: errno %d", errno);

  // Looking costs nothing: the next descriptor is the same after a hundred looks.
  int before = dup(0);
  close(before);
  for (int i = 0; i < 100; i++) lists("/proc/self/fd", 0);
  int after = dup(0);
  close(after);
  if (after > before + 20) FAIL("the next descriptor was %d, and is %d after 100 listings", before, after);
  return NULL;
}
struct worker { pthread_mutex_t lock; long tid; char own[16]; };
static void *named_worker(void *arg) {
  struct worker *w = arg;
  pthread_setname_np(pthread_self(), "proc-other");
  prctl(PR_SET_NAME, "proc-worker", 0L, 0L, 0L);  // the other way native code names a thread
  prctl(PR_GET_NAME, w->own, 0L, 0L, 0L);
  __atomic_store_n(&w->tid, (long)gettid(), __ATOMIC_SEQ_CST);
  pthread_mutex_lock(&w->lock);  // until the test has looked
  pthread_mutex_unlock(&w->lock);
  return NULL;
}
static const char *thread_is(long tid, const char *name) {
  char path[96], text[512] = "", want[64];
  snprintf(path, sizeof path, "/proc/self/task/%ld/stat", tid);
  FILE *f = fopen(path, "re");
  if (!f) FAIL("fopen %s: errno %d", path, errno);
  size_t n = fread(text, 1, sizeof text - 1, f);
  fclose(f);
  text[n] = 0;
  snprintf(want, sizeof want, "%ld (%s) ", tid, name);
  if (strncmp(text, want, strlen(want))) FAIL("%s is %s", path, text);
  snprintf(path, sizeof path, "/proc/%d/task/%ld/comm", getpid(), tid);
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  n = fd < 0 ? 0 : (size_t)read(fd, text, sizeof text - 1);
  close(fd);
  snprintf(want, sizeof want, "%s\n", name);
  if (n != strlen(want) || memcmp(text, want, n)) FAIL("%s is %.*s", path, (int)n, text);
  return NULL;
}
static const char *check_threads(void) {
  if (syscall(__NR_gettid) != gettid()) FAIL("gettid is %d, the system call %ld", gettid(), syscall(__NR_gettid));
  if (lists("/proc/self/task", gettid()) != 1) FAIL("/proc/self/task does not list this thread, %d: errno %d", gettid(), errno);
  struct worker w = {PTHREAD_MUTEX_INITIALIZER, 0, ""};
  pthread_mutex_lock(&w.lock);
  pthread_t t;
  if (pthread_create(&t, NULL, named_worker, &w)) FAIL("pthread_create");
  long tid;
  while (!(tid = __atomic_load_n(&w.tid, __ATOMIC_SEQ_CST))) usleep(1000);
  int listed = lists("/proc/self/task", tid);
  const char *bad = thread_is(tid, "proc-worker");
  // A thread may name another of its process, as the one that made it does.
  char name[16] = "";
  int named = pthread_setname_np(t, "proc-by-other"), read = pthread_getname_np(t, name, sizeof name), too_long = pthread_setname_np(t, "sixteen letters.");
  const char *renamed = thread_is(tid, "proc-by-other");
  pthread_mutex_unlock(&w.lock);
  pthread_join(t, NULL);
  if (bad) return bad;
  if (strcmp(w.own, "proc-worker")) FAIL("prctl(PR_GET_NAME) says \"%s\"", w.own);
  if (renamed) return renamed;
  if (named || read || strcmp(name, "proc-by-other")) FAIL("another thread's name: %d, %d, \"%s\"", named, read, name);
  if (too_long != ERANGE) FAIL("a name of 16 characters: %d", too_long);
  if (listed != 1) FAIL("/proc/self/task does not list a new thread, %ld", tid);
  for (int i = 0; i < 200 && lists("/proc/self/task", tid) == 1; i++) usleep(5000);  // the kernel lets go of it a moment later
  if (lists("/proc/self/task", tid) == 1) FAIL("an ended thread, %ld, is still listed", tid);
  return NULL;
}
static void *names_the_other(void *other) {
  return (void *)(long)pthread_setname_np(*(pthread_t *)other, "proc-by-other");
}
// Of the names a thread is given, by another and then by Java code of its own, the last is the one it has. On a Java thread, not the main one.
const char *check_java_names_last(JNIEnv *env) {
  pthread_t me = pthread_self(), t;
  void *named = NULL;
  char name[16] = "", own[16] = "";
  jclass c = (*env)->FindClass(env, "java/lang/Thread");
  jobject thread = (*env)->CallStaticObjectMethod(env, c, (*env)->GetStaticMethodID(env, c, "currentThread", "()Ljava/lang/Thread;"));
  jmethodID set = (*env)->GetMethodID(env, c, "setName", "(Ljava/lang/String;)V");
  if (pthread_create(&t, NULL, names_the_other, &me) || pthread_join(t, &named) || named) FAIL("naming a Java thread: %ld", (long)named);
  const char *other = thread_is(gettid(), "proc-by-other");
  if (other) return other;
  (*env)->CallVoidMethod(env, thread, set, (*env)->NewStringUTF(env, "proc-by-java"));
  const char *java = thread_is(gettid(), "proc-by-java");
  pthread_getname_np(me, name, sizeof name);
  prctl(PR_GET_NAME, own, 0L, 0L, 0L);
  if (java) return java;
  if (strcmp(name, "proc-by-java") || strcmp(own, name)) FAIL("named by Java last, a thread is \"%s\" and \"%s\"", name, own);
  return "ok";
}
const char *check_proc_lists(const char *folder) {
  const char *bad = check_limits();
  if (!bad) bad = check_descriptors(folder);
  if (!bad) bad = check_threads();
  return bad ? bad : "ok";
}

struct main_tid_worker { pthread_t main_t; pid_t pid; const char *err; };
static void *main_tid_worker_fn(void *arg) {
  struct main_tid_worker *w = arg;
  pid_t tid = gettid();
  long sys_tid = syscall(__NR_gettid);
  int self_np = pthread_gettid_np(pthread_self());
  int main_np = pthread_gettid_np(w->main_t);
  if (tid == w->pid) w->err = "worker gettid equals pid";
  else if (tid != sys_tid) w->err = "worker gettid != syscall(__NR_gettid)";
  else if (self_np != tid) w->err = "worker pthread_gettid_np(self) != gettid";
  else if (main_np != w->pid) w->err = "worker pthread_gettid_np(main) != pid";
  else if (lists("/proc/self/task", tid) != 1) w->err = "worker tid missing from /proc/self/task";
  else if (tgkill(w->pid, w->pid, 0) != 0) w->err = "tgkill(pid, pid, 0) from worker failed";
  return NULL;
}

// Run on the Android main thread: gettid(), syscall(__NR_gettid), pthread_gettid_np(), tgkill/tkill, /proc/self/task,
// and /proc/thread-self (when present) must all agree that the Android main thread's tid is pid.
const char *check_main_tid(void) {
  pid_t pid = getpid();
  pid_t tid = gettid();
  long sys_tid = syscall(__NR_gettid);
  int self_np = pthread_gettid_np(pthread_self());
  if (tid != pid) FAIL("gettid() is %d, pid is %d", tid, pid);
  if (sys_tid != pid) FAIL("syscall(__NR_gettid) is %ld, pid is %d", sys_tid, pid);
  if (self_np != pid) FAIL("pthread_gettid_np(self) is %d, pid is %d", self_np, pid);
  if (tgkill(pid, tid, 0)) FAIL("tgkill(pid, gettid(), 0): errno %d", errno);
  if (syscall(__NR_tkill, tid, 0)) FAIL("syscall(__NR_tkill, gettid(), 0): errno %d", errno);
  if (lists("/proc/self/task", pid) != 1) FAIL("/proc/self/task does not list pid %d", pid);

  char path[96], buf[512] = "", want[32];
  snprintf(path, sizeof path, "/proc/self/task/%d/stat", pid);
  FILE *f = fopen(path, "re");
  if (!f) FAIL("fopen %s: errno %d", path, errno);
  size_t n = fread(buf, 1, sizeof buf - 1, f);
  fclose(f);
  buf[n] = 0;
  snprintf(want, sizeof want, "%d (", pid);
  if (strncmp(buf, want, strlen(want))) FAIL("%s is %s", path, buf);

  snprintf(path, sizeof path, "/proc/self/task/%d/status", pid);
  f = fopen(path, "re");
  if (!f) FAIL("fopen %s: errno %d", path, errno);
  int spid = 0, stgid = 0;
  char line[256];
  while (fgets(line, sizeof line, f)) {
    sscanf(line, "Pid: %d", &spid);
    sscanf(line, "Tgid: %d", &stgid);
  }
  fclose(f);
  if (spid != pid || stgid != pid) FAIL("%s has Pid %d Tgid %d (want %d)", path, spid, stgid, pid);

  if (!access("/proc/thread-self/stat", R_OK)) {
    char target[64];
    memset(target, 'Z', sizeof target - 1);
    target[sizeof target - 1] = 0;
    ssize_t rl = readlink("/proc/thread-self", target, sizeof target - 1);
    snprintf(want, sizeof want, "%d/task/%d", pid, pid);
    if (rl <= 0 || rl != (ssize_t)strlen(want)) FAIL("readlink(/proc/thread-self) len %zd, want %zu", rl, strlen(want));
    if (target[rl] != 'Z') FAIL("readlink(/proc/thread-self) wrote past returned length %zd", rl);
    target[rl] = 0;
    if (strcmp(target, want)) FAIL("readlink(/proc/thread-self) is \"%s\", want \"%s\"", target, want);
    f = fopen("/proc/thread-self/stat", "re");
    if (!f) FAIL("fopen /proc/thread-self/stat: errno %d", errno);
    n = fread(buf, 1, sizeof buf - 1, f);
    fclose(f);
    buf[n] = 0;
    snprintf(want, sizeof want, "%d (", pid);
    if (strncmp(buf, want, strlen(want))) FAIL("/proc/thread-self/stat is %s", buf);

    // Dirfd-relative /proc accesses: from /proc, from /proc/self/task, and from an already-mapped task/<pid> dirfd.
    int proc_fd = open("/proc", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (proc_fd < 0) FAIL("open /proc: errno %d", errno);
    memset(target, 'Z', sizeof target - 1);
    rl = readlinkat(proc_fd, "thread-self", target, sizeof target - 1);
    snprintf(want, sizeof want, "%d/task/%d", pid, pid);
    if (rl <= 0 || rl != (ssize_t)strlen(want) || target[rl] != 'Z' || memcmp(target, want, (size_t)rl)) {
      close(proc_fd);
      FAIL("readlinkat(/proc, thread-self) len=%zd", rl);
    }
    int ts_fd = openat(proc_fd, "thread-self/stat", O_RDONLY | O_CLOEXEC);
    close(proc_fd);
    if (ts_fd < 0) FAIL("openat(/proc, thread-self/stat): errno %d", errno);
    ssize_t rn = read(ts_fd, buf, sizeof buf - 1);
    close(ts_fd);
    if (rn <= 0) FAIL("read thread-self/stat failed");
    buf[rn] = 0;
    snprintf(want, sizeof want, "%d (", pid);
    if (strncmp(buf, want, strlen(want))) FAIL("openat(/proc, thread-self/stat) is %s", buf);

    char main_comm[64] = "", rel_comm[64] = "";
    snprintf(path, sizeof path, "/proc/self/task/%d/comm", pid);
    f = fopen(path, "re");
    if (!f) FAIL("fopen %s: errno %d", path, errno);
    n = fread(main_comm, 1, sizeof main_comm - 1, f);
    fclose(f);
    main_comm[n] = 0;

    int task_fd = open("/proc/self/task", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (task_fd < 0) FAIL("open /proc/self/task: errno %d", errno);
    snprintf(path, sizeof path, "%d/comm", pid);
    int cfd = openat(task_fd, path, O_RDONLY | O_CLOEXEC);
    if (cfd < 0) { close(task_fd); FAIL("openat(task, %s): errno %d", path, errno); }
    rn = read(cfd, rel_comm, sizeof rel_comm - 1);
    close(cfd);
    if (rn <= 0) { close(task_fd); FAIL("read openat(task, %s) failed", path); }
    rel_comm[rn] = 0;
    if (strcmp(rel_comm, main_comm)) { close(task_fd); FAIL("openat(task, %s) is \"%s\", want \"%s\"", path, rel_comm, main_comm); }

    snprintf(path, sizeof path, "%d", pid);
    int main_fd = openat(task_fd, path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    close(task_fd);
    if (main_fd < 0) FAIL("openat(task, %s): errno %d", path, errno);
    int sfd = openat(main_fd, "stat", O_RDONLY | O_CLOEXEC);
    if (sfd < 0) { close(main_fd); FAIL("openat(task/%d, stat): errno %d", pid, errno); }
    rn = read(sfd, buf, sizeof buf - 1);
    close(sfd);
    if (rn <= 0) { close(main_fd); FAIL("read openat(task/%d, stat) failed", pid); }
    buf[rn] = 0;
    if (strncmp(buf, want, strlen(want))) { close(main_fd); FAIL("openat(task/%d, stat) is %s", pid, buf); }
    cfd = openat(main_fd, "comm", O_RDONLY | O_CLOEXEC);
    close(main_fd);
    if (cfd < 0) FAIL("openat(task/%d, comm): errno %d", pid, errno);
    rn = read(cfd, rel_comm, sizeof rel_comm - 1);
    close(cfd);
    if (rn <= 0) FAIL("read openat(task/%d, comm) failed", pid);
    rel_comm[rn] = 0;
    if (strcmp(rel_comm, main_comm)) FAIL("openat(task/%d, comm) is \"%s\", want \"%s\"", pid, rel_comm, main_comm);

    // Non-affinity scheduler APIs and their syscall forms (looked up via dlsym so macOS keeps zero missing imports).
    int (*fn_getsched)(pid_t) = dlsym(RTLD_DEFAULT, "sched_getscheduler");
    int (*fn_setsched)(pid_t, int, const struct sched_param *) = dlsym(RTLD_DEFAULT, "sched_setscheduler");
    int (*fn_getparam)(pid_t, struct sched_param *) = dlsym(RTLD_DEFAULT, "sched_getparam");
    int (*fn_setparam)(pid_t, const struct sched_param *) = dlsym(RTLD_DEFAULT, "sched_setparam");
    int (*fn_rr)(pid_t, struct timespec *) = dlsym(RTLD_DEFAULT, "sched_rr_get_interval");
    if (!fn_getsched || !fn_setsched || !fn_getparam || !fn_setparam || !fn_rr) FAIL("missing sched_* symbol");
    int pol0 = fn_getsched(0), pol_tid = fn_getsched(tid);
    if (pol0 < 0 || pol_tid != pol0) FAIL("sched_getscheduler(0)=%d, (tid)=%d", pol0, pol_tid);
    if (syscall(__NR_sched_getscheduler, tid) != pol0) FAIL("SYS_sched_getscheduler(tid) != %d", pol0);
    struct sched_param sp = {0};
    if (fn_getparam(tid, &sp) != 0 || fn_setparam(tid, &sp) != 0) FAIL("sched_{get,set}param(tid): errno %d", errno);
    if (syscall(__NR_sched_getparam, tid, &sp) != 0 || syscall(__NR_sched_setparam, tid, &sp) != 0) FAIL("SYS_sched_{get,set}param: errno %d", errno);
    struct timespec rr = {0};
    if (fn_rr(tid, &rr) != 0 || syscall(__NR_sched_rr_get_interval, tid, &rr) != 0) FAIL("sched_rr_get_interval(tid): errno %d", errno);
    // Changing policy via tid (SCHED_BATCH is unprivileged on Linux) must be observed via 0 on the Android main thread.
    if (pol0 == SCHED_OTHER && fn_setsched(tid, SCHED_BATCH, &sp) == 0) {
      int now0 = fn_getsched(0);
      int now_tid = fn_getsched(tid);
      (void)fn_setsched(tid, pol0, &sp);
      if (now0 != SCHED_BATCH || now_tid != SCHED_BATCH) {
        FAIL("sched_setscheduler(gettid(), SCHED_BATCH) left sched_getscheduler(0)=%d, (tid)=%d", now0, now_tid);
      }
      if (syscall(__NR_sched_setscheduler, tid, SCHED_BATCH, &sp) == 0) {
        now0 = (int)syscall(__NR_sched_getscheduler, 0);
        (void)syscall(__NR_sched_setscheduler, tid, pol0, &sp);
        if (now0 != SCHED_BATCH) FAIL("SYS_sched_setscheduler(gettid(), SCHED_BATCH) left (0)=%d", now0);
      }
    } else if (fn_setsched(tid, pol0, &sp) != 0) {
      FAIL("sched_setscheduler(tid, %d): errno %d", pol0, errno);
    }

    // fcntl(F_SETOWN_EX / F_GETOWN_EX) with F_OWNER_TID (libc and syscall forms).
    int pfds[2];
    if (pipe(pfds) != 0) FAIL("pipe for F_SETOWN_EX: errno %d", errno);
    struct f_owner_ex own = {.type = F_OWNER_TID, .pid = tid}, got = {.type = -1, .pid = -1};
    if (fcntl(pfds[0], F_SETOWN_EX, &own) != 0 || fcntl(pfds[0], F_GETOWN_EX, &got) != 0 ||
        got.type != F_OWNER_TID || got.pid != tid) {
      int e = errno;
      close(pfds[0]), close(pfds[1]);
      FAIL("fcntl(F_SETOWN_EX/F_GETOWN_EX): type=%d pid=%d want %d (errno %d)", got.type, got.pid, tid, e);
    }
    got.type = -1;
    got.pid = -1;
    if (syscall(__NR_fcntl, pfds[0], F_SETOWN_EX, &own) != 0 || syscall(__NR_fcntl, pfds[0], F_GETOWN_EX, &got) != 0 ||
        got.type != F_OWNER_TID || got.pid != tid) {
      int e = errno;
      close(pfds[0]), close(pfds[1]);
      FAIL("SYS_fcntl(F_SETOWN_EX/F_GETOWN_EX): type=%d pid=%d want %d (errno %d)", got.type, got.pid, tid, e);
    }
    close(pfds[0]), close(pfds[1]);

    // timer_create with SIGEV_THREAD_ID (looked up via dlsym so macOS keeps zero missing imports; delivery verified in rawfixture.c).
    int (*fn_timer_create)(clockid_t, struct sigevent *, timer_t *) = dlsym(RTLD_DEFAULT, "timer_create");
    int (*fn_timer_delete)(timer_t) = dlsym(RTLD_DEFAULT, "timer_delete");
    if (!fn_timer_create || !fn_timer_delete) FAIL("missing timer_create/timer_delete symbol");
    struct sigevent sev = {0};
    sev.sigev_notify = SIGEV_THREAD_ID;
    sev.sigev_signo = SIGURG;
    sev.sigev_notify_thread_id = tid;
    timer_t tmr = 0;
    if (fn_timer_create(CLOCK_MONOTONIC, &sev, &tmr) != 0) FAIL("timer_create(SIGEV_THREAD_ID): errno %d", errno);
    fn_timer_delete(tmr);
    int ktmr = -1;
    if (syscall(__NR_timer_create, CLOCK_MONOTONIC, &sev, &ktmr) != 0) FAIL("SYS_timer_create(SIGEV_THREAD_ID): errno %d", errno);
    (void)syscall(__NR_timer_delete, ktmr);
  }

  struct main_tid_worker w = {.main_t = pthread_self(), .pid = pid, .err = NULL};
  pthread_t t;
  if (pthread_create(&t, NULL, main_tid_worker_fn, &w)) FAIL("pthread_create failed");
  pthread_join(t, NULL);
  if (w.err) return w.err;
  return "ok";
}

// Character-device poll/ppoll on macOS: XNU reports POLLNVAL on /dev/urandom, /dev/random, /dev/null and /dev/zero,
// while Linux answers DEFAULT_POLLMASK or random_poll (POLLIN | POLLRDNORM when read-only).
static void *delayed_pipe_writer(void *arg) {
  int fd = *(int *)arg;
  usleep(15000);
  (void)write(fd, "x", 1);
  return NULL;
}

const char *check_char_devices(void) {
  int ufd = open("/dev/urandom", O_RDONLY | O_NONBLOCK | O_NOCTTY);
  if (ufd < 0) FAIL("open /dev/urandom: errno %d", errno);
  struct pollfd upfd = {.fd = ufd, .events = POLLIN};
  int ur = poll(&upfd, 1, 10);
  unsigned char entropy[32] = {0};
  ssize_t un = (ur == 1 && (upfd.revents & POLLIN) && !(upfd.revents & POLLNVAL)) ? read(ufd, entropy, sizeof entropy) : -1;
  close(ufd);
  int nz = 0;
  for (size_t i = 0; i < sizeof entropy; i++) nz += entropy[i] != 0;
  if (un != (ssize_t)sizeof entropy || !nz) FAIL("/dev/urandom poll: r=%d rev=%#x n=%zd nz=%d", ur, upfd.revents, un, nz);

  int rfd = open("/dev/random", O_RDONLY | O_NONBLOCK);
  if (rfd < 0) FAIL("open /dev/random: errno %d", errno);
  struct pollfd rpfd = {.fd = rfd, .events = POLLIN | POLLOUT};
  struct timespec ts = {0, 5000000};
  int ppr = ppoll(&rpfd, 1, &ts, NULL);
  struct pollfd rpfd_out = {.fd = rfd, .events = POLLOUT};
  int ppr_out = poll(&rpfd_out, 1, 10);
  close(rfd);
  if (ppr != 1 || (rpfd.revents & (POLLIN | POLLOUT | POLLNVAL)) != POLLIN) {
    FAIL("/dev/random ppoll: r=%d rev=%#x", ppr, rpfd.revents);
  }
  if (ppr_out != 0 || rpfd_out.revents != 0) FAIL("/dev/random O_RDONLY POLLOUT: r=%d rev=%#x", ppr_out, rpfd_out.revents);

  int nfd = open("/dev/null", O_RDWR | O_NONBLOCK);
  if (nfd < 0) FAIL("open /dev/null: errno %d", errno);
  struct pollfd npfd = {.fd = nfd, .events = POLLIN | POLLOUT};
  int nr = poll(&npfd, 1, 5);
  close(nfd);
  if (nr != 1 || (npfd.revents & (POLLIN | POLLOUT | POLLNVAL)) != (POLLIN | POLLOUT)) {
    FAIL("/dev/null poll: r=%d rev=%#x", nr, npfd.revents);
  }

  int zfd = open("/dev/zero", O_RDONLY | O_NONBLOCK);
  if (zfd < 0) FAIL("open /dev/zero: errno %d", errno);
  struct pollfd zpfd = {.fd = zfd, .events = POLLOUT};
  int zr = poll(&zpfd, 1, 5);
  close(zfd);
  if (zr != 1 || zpfd.revents != POLLOUT) FAIL("/dev/zero O_RDONLY POLLOUT: r=%d rev=%#x", zr, zpfd.revents);

  int p[2];
  if (pipe(p)) FAIL("pipe: errno %d", errno);
  ufd = open("/dev/urandom", O_RDONLY | O_NONBLOCK);
  struct pollfd mix[2] = {{.fd = p[0], .events = POLLIN}, {.fd = ufd, .events = POLLIN}};
  int mr = poll(mix, 2, 10);
  if (mr != 1 || mix[0].revents != 0 || (mix[1].revents & (POLLIN | POLLNVAL)) != POLLIN) {
    close(ufd), close(p[0]), close(p[1]);
    FAIL("mixed pipe + urandom poll: r=%d rev0=%#x rev1=%#x", mr, mix[0].revents, mix[1].revents);
  }
  // Retry path: an unready /dev/random POLLOUT beside a pipe that becomes readable after 15 ms.
  rfd = open("/dev/random", O_RDONLY | O_NONBLOCK);
  if (rfd < 0) {
    close(ufd), close(p[0]), close(p[1]);
    FAIL("reopen /dev/random: errno %d", errno);
  }
  pthread_t wt;
  if (pthread_create(&wt, NULL, delayed_pipe_writer, &p[1])) {
    close(rfd), close(ufd), close(p[0]), close(p[1]);
    FAIL("pthread_create failed");
  }
  struct pollfd retry[2] = {{.fd = rfd, .events = POLLOUT}, {.fd = p[0], .events = POLLIN}};
  int rr = poll(retry, 2, 500);
  pthread_join(wt, NULL);
  close(rfd), close(ufd);
  int closed_fd = dup(p[0]);
  close(closed_fd);
  struct pollfd bad = {.fd = closed_fd, .events = POLLIN};
  int br = poll(&bad, 1, 0);
  close(p[0]), close(p[1]);
  if (rr != 1 || retry[0].revents != 0 || !(retry[1].revents & POLLIN)) {
    FAIL("mixed unready /dev/random + delayed pipe poll: r=%d rev0=%#x rev1=%#x", rr, retry[0].revents, retry[1].revents);
  }
  if (br != 1 || !(bad.revents & POLLNVAL)) FAIL("closed fd poll: r=%d rev=%#x", br, bad.revents);
  return "ok";
}

static int close_peeked_rights(struct msghdr *msg, const char **err) {
  for (struct cmsghdr *c = CMSG_FIRSTHDR(msg); c; c = CMSG_NXTHDR(msg, c)) {
    if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_RIGHTS && c->cmsg_len >= CMSG_LEN(0)) {
      size_t count = (c->cmsg_len - CMSG_LEN(0)) / sizeof(int);
      int fds[4];
      if (count > 4) count = 4;
      memcpy(fds, CMSG_DATA(c), count * sizeof(int));
      for (size_t i = 0; i < count; i++) {
        if (fds[i] <= 2) {
          *err = "MSG_PEEK delivered bogus low fd";
          return -1;
        }
        close(fds[i]);
      }
    }
  }
  return 0;
}

// AF_UNIX SCM_RIGHTS descriptor passing over SOCK_DGRAM and SOCK_STREAM: MSG_PEEK must never close or deliver fd 0,
// MSG_CMSG_CLOEXEC applies FD_CLOEXEC, partial truncation and NULL/0 control buffers close excess descriptors with MSG_CTRUNC.
const char *check_unix_rights(void) {
  int sv[2];
  if (socketpair(AF_UNIX, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, sv)) {
    FAIL("socketpair(AF_UNIX, SOCK_DGRAM): errno %d", errno);
  }
  int p1[2], p2[2];
  if (pipe(p1) || pipe(p2)) {
    close(sv[0]), close(sv[1]);
    FAIL("pipe: errno %d", errno);
  }
  if (write(p1[1], "one", 3) != 3 || write(p2[1], "two", 3) != 3) {
    close(p1[0]), close(p1[1]), close(p2[0]), close(p2[1]), close(sv[0]), close(sv[1]);
    FAIL("write pipe: errno %d", errno);
  }
  int send_fds[2] = {p1[0], p2[0]};
  union { struct cmsghdr cm; char buf[CMSG_SPACE(sizeof send_fds)]; } cbuf = {0};
  char tx[2] = {'h', 'i'}, rx[8] = {0};
  struct iovec iov = {tx, sizeof tx};
  struct msghdr msg = {.msg_iov = &iov, .msg_iovlen = 1, .msg_control = cbuf.buf, .msg_controllen = sizeof cbuf.buf};
  struct cmsghdr *cm = CMSG_FIRSTHDR(&msg);
  cm->cmsg_level = SOL_SOCKET;
  cm->cmsg_type = SCM_RIGHTS;
  cm->cmsg_len = CMSG_LEN(sizeof send_fds);
  memcpy(CMSG_DATA(cm), send_fds, sizeof send_fds);
  if (sendmsg(sv[0], &msg, 0) != (ssize_t)sizeof tx) {
    int e = errno;
    close(p1[0]), close(p1[1]), close(p2[0]), close(p2[1]), close(sv[0]), close(sv[1]);
    FAIL("sendmsg(2 fds): errno %d", e);
  }
  close(p1[0]), close(p2[0]);

  // MSG_PEEK with room for 1 fd and room for 2 fds: must leave fd 0 open, never deliver fd <= 2, and keep rights queued.
  int stdin_was_open = fcntl(0, F_GETFD) != -1;
  union { struct cmsghdr cm; char buf[CMSG_SPACE(sizeof(int))]; } peek1_buf = {0};
  struct iovec piov = {rx, sizeof rx};
  struct msghdr pmsg1 = {.msg_iov = &piov, .msg_iovlen = 1, .msg_control = peek1_buf.buf, .msg_controllen = CMSG_LEN(sizeof(int))};
  ssize_t pn1 = recvmsg(sv[1], &pmsg1, MSG_PEEK);
  const char *perr = NULL;
  if (pn1 != 2 || memcmp(rx, "hi", 2) || (stdin_was_open && fcntl(0, F_GETFD) == -1) || close_peeked_rights(&pmsg1, &perr)) {
    close(p1[1]), close(p2[1]), close(sv[0]), close(sv[1]);
    FAIL("MSG_PEEK(1 fd): n=%zd fd0=%d err=%s", pn1, fcntl(0, F_GETFD), perr ? perr : "none");
  }
  union { struct cmsghdr cm; char buf[CMSG_SPACE(sizeof send_fds)]; } peek2_buf = {0};
  struct msghdr pmsg2 = {.msg_iov = &piov, .msg_iovlen = 1, .msg_control = peek2_buf.buf, .msg_controllen = sizeof peek2_buf.buf};
  ssize_t pn2 = recvmsg(sv[1], &pmsg2, MSG_PEEK);
  if (pn2 != 2 || memcmp(rx, "hi", 2) || (stdin_was_open && fcntl(0, F_GETFD) == -1) || close_peeked_rights(&pmsg2, &perr)) {
    close(p1[1]), close(p2[1]), close(sv[0]), close(sv[1]);
    FAIL("MSG_PEEK(2 fds): n=%zd fd0=%d err=%s", pn2, fcntl(0, F_GETFD), perr ? perr : "none");
  }

  // Real recvmsg after MSG_PEEK must still deliver both queued descriptors with MSG_CMSG_CLOEXEC.
  union { struct cmsghdr cm; char buf[CMSG_SPACE(sizeof send_fds)]; } rbuf = {0};
  struct iovec riov = {rx, sizeof rx};
  struct msghdr rmsg = {.msg_iov = &riov, .msg_iovlen = 1, .msg_control = rbuf.buf, .msg_controllen = sizeof rbuf.buf};
  ssize_t n = recvmsg(sv[1], &rmsg, MSG_CMSG_CLOEXEC);
  if (n != 2 || memcmp(rx, "hi", 2)) {
    close(p1[1]), close(p2[1]), close(sv[0]), close(sv[1]);
    FAIL("recvmsg after peek: %zd bytes, errno %d", n, errno);
  }
  struct cmsghdr *rcm = CMSG_FIRSTHDR(&rmsg);
  if (!rcm || rcm->cmsg_level != SOL_SOCKET || rcm->cmsg_type != SCM_RIGHTS || rcm->cmsg_len != CMSG_LEN(sizeof send_fds)) {
    close(p1[1]), close(p2[1]), close(sv[0]), close(sv[1]);
    FAIL("recvmsg missing SCM_RIGHTS");
  }
  int got_fds[2] = {-1, -1};
  memcpy(got_fds, CMSG_DATA(rcm), sizeof got_fds);
  int f0 = fcntl(got_fds[0], F_GETFD), f1 = fcntl(got_fds[1], F_GETFD);
  char s1[4] = "", s2[4] = "";
  ssize_t r1 = read(got_fds[0], s1, 3), r2 = read(got_fds[1], s2, 3);
  close(got_fds[0]), close(got_fds[1]), close(p1[1]), close(p2[1]);
  if (!(f0 & FD_CLOEXEC) || !(f1 & FD_CLOEXEC)) {
    close(sv[0]), close(sv[1]);
    FAIL("MSG_CMSG_CLOEXEC not applied: %#x %#x", f0, f1);
  }
  if (r1 != 3 || r2 != 3 || memcmp(s1, "one", 3) || memcmp(s2, "two", 3)) {
    close(sv[0]), close(sv[1]);
    FAIL("received pipe payloads: %zd/%zd '%s'/'%s'", r1, r2, s1, s2);
  }

  // Partial truncation: send 2 fds into a control buffer that fits only 1, and verify MSG_CTRUNC + dropped fd closed.
  int tp[2];
  if (pipe(tp)) {
    close(sv[0]), close(sv[1]);
    FAIL("truncation pipe: errno %d", errno);
  }
  int two_fds[2] = {tp[1], tp[1]};
  memset(&cbuf, 0, sizeof cbuf);
  char ping = 'z', pong = 0;
  struct iovec tiov = {&ping, 1};
  struct msghdr tmsg = {.msg_iov = &tiov, .msg_iovlen = 1, .msg_control = cbuf.buf, .msg_controllen = sizeof cbuf.buf};
  cm = CMSG_FIRSTHDR(&tmsg);
  cm->cmsg_level = SOL_SOCKET;
  cm->cmsg_type = SCM_RIGHTS;
  cm->cmsg_len = CMSG_LEN(sizeof two_fds);
  memcpy(CMSG_DATA(cm), two_fds, sizeof two_fds);
  if (sendmsg(sv[0], &tmsg, 0) != 1) {
    close(tp[0]), close(tp[1]), close(sv[0]), close(sv[1]);
    FAIL("truncation sendmsg: errno %d", errno);
  }
  close(tp[1]);
  union { struct cmsghdr cm; char buf[CMSG_SPACE(sizeof(int))]; } small_rbuf = {0};
  struct iovec triov = {&pong, 1};
  struct msghdr trmsg = {.msg_iov = &triov, .msg_iovlen = 1, .msg_control = small_rbuf.buf, .msg_controllen = CMSG_LEN(sizeof(int))};
  n = recvmsg(sv[1], &trmsg, MSG_CMSG_CLOEXEC);
  rcm = CMSG_FIRSTHDR(&trmsg);
  int kept = -1;
  if (rcm && rcm->cmsg_level == SOL_SOCKET && rcm->cmsg_type == SCM_RIGHTS && rcm->cmsg_len == CMSG_LEN(sizeof(int))) {
    memcpy(&kept, CMSG_DATA(rcm), sizeof kept);
  }
  if (kept >= 0) close(kept);
  char eof_buf = 0;
  ssize_t eof_r = read(tp[0], &eof_buf, 1);
  close(tp[0]);
  if (n != 1 || pong != 'z' || !(trmsg.msg_flags & MSG_CTRUNC) || kept < 0 || eof_r != 0) {
    close(sv[0]), close(sv[1]);
    FAIL("truncation recvmsg: n=%zd flags=%#x kept=%d eof=%zd", n, trmsg.msg_flags, kept, eof_r);
  }

  // No control buffer (msg_control = NULL, msg_controllen = 0): must set MSG_CTRUNC and close all incoming fds.
  int np[2];
  if (pipe(np)) {
    close(sv[0]), close(sv[1]);
    FAIL("no-control pipe: errno %d", errno);
  }
  int np_fds[2] = {np[1], np[1]};
  memset(&cbuf, 0, sizeof cbuf);
  ping = 'q';
  pong = 0;
  struct msghdr nmsg = {.msg_iov = &tiov, .msg_iovlen = 1, .msg_control = cbuf.buf, .msg_controllen = sizeof cbuf.buf};
  cm = CMSG_FIRSTHDR(&nmsg);
  cm->cmsg_level = SOL_SOCKET;
  cm->cmsg_type = SCM_RIGHTS;
  cm->cmsg_len = CMSG_LEN(sizeof np_fds);
  memcpy(CMSG_DATA(cm), np_fds, sizeof np_fds);
  if (sendmsg(sv[0], &nmsg, 0) != 1) {
    close(np[0]), close(np[1]), close(sv[0]), close(sv[1]);
    FAIL("no-control sendmsg: errno %d", errno);
  }
  close(np[1]);
  struct msghdr nrmsg = {.msg_iov = &triov, .msg_iovlen = 1};
  n = recvmsg(sv[1], &nrmsg, 0);
  fcntl(np[0], F_SETFL, fcntl(np[0], F_GETFL) | O_NONBLOCK);
  eof_r = read(np[0], &eof_buf, 1);
  close(np[0]), close(sv[0]), close(sv[1]);
  if (n != 1 || pong != 'q' || !(nrmsg.msg_flags & MSG_CTRUNC) || eof_r != 0) {
    FAIL("no-control recvmsg: n=%zd flags=%#x eof=%zd errno=%d", n, nrmsg.msg_flags, eof_r, errno);
  }

  // SOCK_STREAM SCM_RIGHTS as well.
  int ss[2], sp[2];
  if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, ss) || pipe(sp)) {
    FAIL("stream setup: errno %d", errno);
  }
  if (write(sp[1], "ok", 2) != 2) {
    close(sp[0]), close(sp[1]), close(ss[0]), close(ss[1]);
    FAIL("stream pipe write: errno %d", errno);
  }
  union { struct cmsghdr cm; char buf[CMSG_SPACE(sizeof(int))]; } scbuf = {0}, srbuf = {0};
  ping = 's';
  pong = 0;
  struct msghdr smsg = {.msg_iov = &tiov, .msg_iovlen = 1, .msg_control = scbuf.buf, .msg_controllen = sizeof scbuf.buf};
  cm = CMSG_FIRSTHDR(&smsg);
  cm->cmsg_level = SOL_SOCKET;
  cm->cmsg_type = SCM_RIGHTS;
  cm->cmsg_len = CMSG_LEN(sizeof(int));
  memcpy(CMSG_DATA(cm), &sp[0], sizeof(int));
  if (sendmsg(ss[0], &smsg, 0) != 1) {
    close(sp[0]), close(sp[1]), close(ss[0]), close(ss[1]);
    FAIL("stream sendmsg: errno %d", errno);
  }
  close(sp[0]);
  struct msghdr srmsg = {.msg_iov = &triov, .msg_iovlen = 1, .msg_control = srbuf.buf, .msg_controllen = sizeof srbuf.buf};
  n = recvmsg(ss[1], &srmsg, MSG_CMSG_CLOEXEC);
  rcm = CMSG_FIRSTHDR(&srmsg);
  int got = -1;
  if (rcm && rcm->cmsg_level == SOL_SOCKET && rcm->cmsg_type == SCM_RIGHTS && rcm->cmsg_len == CMSG_LEN(sizeof(int))) {
    memcpy(&got, CMSG_DATA(rcm), sizeof got);
  }
  int sf = got >= 0 ? fcntl(got, F_GETFD) : 0;
  char sb[3] = "";
  ssize_t sr = got >= 0 ? read(got, sb, 2) : -1;
  if (got >= 0) close(got);
  close(sp[1]), close(ss[0]), close(ss[1]);
  if (n != 1 || pong != 's' || !(sf & FD_CLOEXEC) || sr != 2 || memcmp(sb, "ok", 2)) {
    FAIL("stream recvmsg: n=%zd got=%d fl=%#x sr=%zd '%s'", n, got, sf, sr, sb);
  }
  return "ok";
}

// libandroid.so's <android/multinetwork.h> resolver entry points, looked up via dlopen/dlsym so libloaderfixture.so keeps
// zero missing strong imports on Linux (where only libc's getaddrinfo is shimmed).
const char *check_multinetwork_dns(void) {
  void *lib = dlopen("libandroid.so", RTLD_NOW);
  if (!lib) FAIL("dlopen(libandroid.so): %s", dlerror());
  int (*gai_net)(uint64_t, const char *, const char *, const struct addrinfo *, struct addrinfo **) =
      dlsym(lib, "android_getaddrinfofornetwork");
  int (*res_nquery)(uint64_t, const char *, int, int, uint32_t) = dlsym(lib, "android_res_nquery");
  int (*res_nsend)(uint64_t, const uint8_t *, size_t, uint32_t) = dlsym(lib, "android_res_nsend");
  int (*res_nresult)(int, int *, uint8_t *, size_t) = dlsym(lib, "android_res_nresult");
  void (*res_cancel)(int) = dlsym(lib, "android_res_cancel");
  if (!gai_net || !res_nquery || !res_nsend || !res_nresult || !res_cancel) FAIL("missing android_res_* symbol in libandroid.so");

  struct addrinfo hints = {.ai_socktype = SOCK_STREAM}, *res = NULL;
  int gr = gai_net(0, "localhost", "80", &hints, &res);
  if (gr != 0 || !res) FAIL("android_getaddrinfofornetwork(localhost): %d", gr);
  int fam = res->ai_family;
  freeaddrinfo(res);
  if (fam != AF_INET && fam != AF_INET6) FAIL("android_getaddrinfofornetwork family: %d", fam);

  if (res_nquery(0, NULL, 1, 1, 0) != -EINVAL) FAIL("android_res_nquery(NULL) expected -EINVAL");
  if (res_nquery(0, "", 1, 1, 0) != -EINVAL) FAIL("android_res_nquery(\"\") expected -EINVAL");
  if (res_nresult(-1, NULL, NULL, 0) != -EBADF) FAIL("android_res_nresult(-1) expected -EBADF");

  int qfd = res_nquery(0, "localhost", 1, 1, 0);
  if (qfd < 0) FAIL("android_res_nquery(localhost): %d", qfd);
  struct pollfd pfd = {.fd = qfd, .events = POLLIN};
  if (poll(&pfd, 1, 5000) <= 0) {
    res_cancel(qfd);
    FAIL("poll(android_res_nquery): timeout or errno %d", errno);
  }
  uint8_t ans[512] = {0};
  int rcode = -1;
  int an = res_nresult(qfd, &rcode, ans, sizeof ans);
  if (an < 12 || !(ans[2] & 0x80) || rcode != (ans[3] & 0x0f)) {
    FAIL("android_res_nresult: n=%d flags=%02x%02x rcode=%d", an, ans[2], ans[3], rcode);
  }
  if (fcntl(qfd, F_GETFD) != -1) FAIL("android_res_nresult left descriptor %d open", qfd);

  // Small answer buffer: AOSP resNetworkResult returns -EMSGSIZE and closes the descriptor.
  int tfd = res_nquery(0, "localhost", 1, 1, 0);
  if (tfd < 0) FAIL("android_res_nquery(trunc): %d", tfd);
  pfd = (struct pollfd){.fd = tfd, .events = POLLIN};
  if (poll(&pfd, 1, 5000) <= 0) {
    res_cancel(tfd);
    FAIL("poll(trunc): timeout or errno %d", errno);
  }
  uint8_t small[12] = {0};
  int trcode = -1;
  int tn = res_nresult(tfd, &trcode, small, sizeof small);
  if (tn != -EMSGSIZE || trcode != 0) FAIL("android_res_nresult(12): got %d rcode=%d want %d/0", tn, trcode, -EMSGSIZE);
  if (fcntl(tfd, F_GETFD) != -1) FAIL("android_res_nresult(12) left descriptor %d open", tfd);

  // Negative answers: SRV on localhost (NODATA: rcode=0, ancount=0 when res_nsend answers, or -EIO when no resolver
  // replies; deterministic NODATA is checked offline in dnsfallback.c) and a nonexistent .invalid host (NXDOMAIN:
  // rcode=3 via res_nsend when UDP DNS is reachable, or -EIO when no reply is received).
  int nfd = res_nquery(0, "localhost", 1, 33, 0);
  if (nfd < 0) FAIL("android_res_nquery(localhost SRV): %d", nfd);
  pfd = (struct pollfd){.fd = nfd, .events = POLLIN};
  if (poll(&pfd, 1, 5000) <= 0) {
    res_cancel(nfd);
    FAIL("poll(localhost SRV): timeout or errno %d", errno);
  }
  memset(ans, 0, sizeof ans);
  rcode = -1;
  an = res_nresult(nfd, &rcode, ans, sizeof ans);
  int ancount = an >= 12 ? (((int)ans[6] << 8) | ans[7]) : -1;
  if (an != -EIO && (an < 12 || !(ans[2] & 0x80) || rcode != 0 || ancount != 0)) {
    FAIL("android_res_nquery(localhost SRV): n=%d flags=%02x%02x rcode=%d an=%d", an, ans[2], ans[3], rcode, ancount);
  }

  int xfd = res_nquery(0, "nonexistent-apksim-test.invalid", 1, 1, 0);
  if (xfd < 0) FAIL("android_res_nquery(invalid): %d", xfd);
  pfd = (struct pollfd){.fd = xfd, .events = POLLIN};
  if (poll(&pfd, 1, 8000) <= 0) {
    res_cancel(xfd);
    FAIL("poll(invalid): timeout or errno %d", errno);
  }
  memset(ans, 0, sizeof ans);
  rcode = -1;
  an = res_nresult(xfd, &rcode, ans, sizeof ans);
  ancount = an >= 12 ? (((int)ans[6] << 8) | ans[7]) : -1;
  if (an != -EIO && (an < 12 || !(ans[2] & 0x80) || rcode != 3 || ancount != 0)) {
    FAIL("android_res_nquery(invalid): n=%d flags=%02x%02x rcode=%d an=%d", an, ans[2], ans[3], rcode, ancount);
  }

  // Raw DNS query for "localhost" IN A with transaction ID 0x4277.
  static const uint8_t raw_query[] = {
      0x42, 0x77, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      9, 'l', 'o', 'c', 'a', 'l', 'h', 'o', 's', 't', 0,
      0x00, 0x01, 0x00, 0x01,
  };
  int sfd = res_nsend(0, raw_query, sizeof raw_query, 0);
  if (sfd < 0) FAIL("android_res_nsend(localhost): %d", sfd);
  pfd = (struct pollfd){.fd = sfd, .events = POLLIN};
  if (poll(&pfd, 1, 5000) <= 0) {
    res_cancel(sfd);
    FAIL("poll(android_res_nsend): timeout or errno %d", errno);
  }
  memset(ans, 0, sizeof ans);
  rcode = -1;
  an = res_nresult(sfd, &rcode, ans, sizeof ans);
  if (an < 12 || ans[0] != 0x42 || ans[1] != 0x77 || !(ans[2] & 0x80) || rcode != (ans[3] & 0x0f)) {
    FAIL("android_res_nsend result: n=%d id=%02x%02x flags=%02x%02x rcode=%d", an, ans[0], ans[1], ans[2], ans[3], rcode);
  }

  int cfd = res_nquery(0, "localhost", 1, 1, 0);
  if (cfd < 0) FAIL("android_res_nquery for cancel: %d", cfd);
  res_cancel(cfd);
  if (fcntl(cfd, F_GETFD) != -1) FAIL("android_res_cancel left descriptor %d open", cfd);
  return "ok";
}

// /proc/self/maps and smaps (issue 1095): what they say must be so, as hooking libraries write to the addresses there.
typedef struct { unsigned long lo, hi, offset, ino; unsigned major, minor; char perms[8], path[PATH_MAX]; } Mapping;
static int read_mapping(const char *line, Mapping *m) {
  m->path[0] = 0;
  return sscanf(line, "%lx-%lx %7s %lx %x:%x %lu %4095[^\n]", &m->lo, &m->hi, m->perms, &m->offset, &m->major, &m->minor, &m->ino, m->path) >= 7 &&
         m->lo < m->hi && strlen(m->perms) == 4 && strchr("ps", m->perms[3]);
}
// The kernel writes the list as it is read: memory that grows or merges between two reads is listed again, to its new end.
static int maps_by_kernel;
/** The mapping with [at] in it in [file]: 1, 0 when there is none, -1 when there is no file, -2 for a wrong line, -3 for lines out of order. */
static int find_mapping(const char *file, const void *at, Mapping *found) {
  FILE *f = fopen(file, "r");
  char line[PATH_MAX + 128];
  unsigned long end = 0;
  int r = 0;
  if (!f) return -1;
  while (r >= 0 && fgets(line, sizeof line, f)) {
    Mapping m;
    if (line[0] >= 'A' && line[0] <= 'Z') continue;  // smaps: what there is of the last one
    if (!read_mapping(line, &m)) r = -2;
    else if (maps_by_kernel ? m.hi <= end : m.lo < end) r = -3;
    else if (end = m.hi, (unsigned long)at >= m.lo && (unsigned long)at < m.hi) *found = m, r = 1;
  }
  fclose(f);
  return r;
}
static int ends_in(const char *s, const char *end) {
  size_t n = strlen(s), k = strlen(end);
  return n >= k && !strcmp(s + n - k, end);
}

// One 16 KB Mac page can have three different file offsets (header, code, RELRO). The moved data's offset
// belongs to its new address. Check both ends of each file-backed segment against the live program headers.
static int check_map_offsets(struct dl_phdr_info *info, size_t size, void *arg) {
  const char *name = arg;
  if (strcmp(info->dlpi_name, name)) return 0;
  for (int i = 0; i < info->dlpi_phnum; i++) {
    const ElfW(Phdr) *p = &info->dlpi_phdr[i];
    if (p->p_type != PT_LOAD || !p->p_filesz) continue;
    for (int last = 0; last < 2; last++) {
      unsigned long delta = last ? p->p_filesz - 1 : 0;
      unsigned long at = info->dlpi_addr + p->p_vaddr + delta;
      Mapping m = {0};
      if (find_mapping("/proc/self/maps", (void *)at, &m) != 1 || !ends_in(m.path, name) ||
          m.offset + (at - m.lo) != p->p_offset + delta ||
          ((p->p_flags & PF_X) && strcmp(m.perms, "r-xp")) ||
          ((p->p_flags & PF_W) && last && strcmp(m.perms, "rw-p"))) {
        snprintf(err, sizeof err, "%s: segment %d at %lx: expected offset %lx, got %lx-%lx %s %lx", name, i, at, (unsigned long)p->p_offset + delta, m.lo, m.hi, m.perms, m.offset);
        return -1;
      }
    }
  }
  return 1;
}
const char *check_page_maps(const char *name) {
  int result = dl_iterate_phdr(check_map_offsets, (void *)name);
  return result == 1 ? "ok" : result ? err : "library missing from dl_iterate_phdr";
}

static const char maps_constant[] = "a constant of /proc/self/maps' check";
static int maps_variable = 0x13572468;
static int maps_zeroed[1 << 14];

// Two files mapped in turns at one address, each in its own way, while the main thread reads the list.
typedef struct { int a, b; size_t page; char *at; atomic_int stop; } Churn;
static void *churn_mappings(void *arg) {
  Churn *c = arg;
  for (int i = 0; !atomic_load(&c->stop); i++) {
    if (i & 1) mmap(c->at, c->page, PROT_READ, MAP_PRIVATE | MAP_FIXED, c->a, 0);
    else mmap(c->at, c->page, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED, c->b, (off_t)c->page);
    void *other = mmap(NULL, c->page * 3, PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (other != MAP_FAILED) munmap(other, c->page * 3);
  }
  return NULL;
}
static const char *check_churn(const char *folder, size_t page) {
  char name[512];
  Churn c = {.page = page};
  struct stat sa, sb;
  snprintf(name, sizeof name, "%s/maps-a.bin", folder);
  c.a = open(name, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
  snprintf(name, sizeof name, "%s/maps-b.bin", folder);
  c.b = open(name, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
  if (c.a < 0 || c.b < 0 || ftruncate(c.a, (off_t)page) || ftruncate(c.b, (off_t)page * 2) || fstat(c.a, &sa) || fstat(c.b, &sb)) FAIL("maps: files: errno %d", errno);
  c.at = mmap(NULL, page, PROT_READ, MAP_PRIVATE, c.a, 0);
  if (c.at == MAP_FAILED) FAIL("maps: mmap: errno %d", errno);
  pthread_t t;
  if (pthread_create(&t, NULL, churn_mappings, &c)) FAIL("maps: no thread");
  Mapping m = {0};
  int seen_a = 0, seen_b = 0, r = 1, wrong = 0;
  for (int i = 0; i < 400 && r >= 0 && !wrong && (i < 60 || !seen_a || !seen_b); i++) {
    if ((r = find_mapping("/proc/self/maps", c.at, &m)) != 1) continue;
    int a = ends_in(m.path, "/maps-a.bin"), b = ends_in(m.path, "/maps-b.bin");
    seen_a += a, seen_b += b;
    wrong = a ? strcmp(m.perms, "r--p") || m.offset != 0 || m.ino != sa.st_ino : b ? strcmp(m.perms, "rw-s") || m.offset != page || m.ino != sb.st_ino : m.path[0] != 0;
  }
  atomic_store(&c.stop, 1);
  pthread_join(t, NULL);
  munmap(c.at, page);
  close(c.a);
  close(c.b);
  unlink(name);
  snprintf(name, sizeof name, "%s/maps-a.bin", folder);
  unlink(name);
  if (r < 0) FAIL("maps while memory is mapped: %d", r);
  if (wrong) FAIL("maps while memory is mapped: %s %lx %lu %.200s", m.perms, m.offset, m.ino, m.path);
  if (!seen_a || !seen_b) FAIL("maps while memory is mapped: the files were there %d and %d times", seen_a, seen_b);
  return "ok";
}

/**
 * Page [i] of a private mapping of [name] from [offset]: a list may leave a file out (a Mac's does where no page tells the
 * offset any more, [known] 0), but never says a wrong offset or inode.
 */
static const char *check_private_page(const char *what, const char *at, size_t page, int i, size_t offset, const struct stat *s, const char *name, int known) {
  for (int k = 0; k < 2; k++) {
    const char *file = k ? "/proc/self/smaps" : "/proc/self/maps";
    Mapping m = {0};
    int r = find_mapping(file, at + page * i, &m), named = ends_in(m.path, name);
    if (r != 1 || (!named && (known || m.path[0] || m.offset || m.ino)) ||
        (named && (m.offset + ((unsigned long)at + page * i - m.lo) != offset + page * i || m.ino != s->st_ino || m.perms[3] != 'p')))
      FAIL("%s: %s: page %d: %d %lx-%lx %s %lx %lu %.100s", file, what, i, r, m.lo, m.hi, m.perms, m.offset, m.ino, m.path);
  }
  return NULL;
}
// A private mapping that does not start at the file's start, before and after writes to it: they do not change what it is of.
static const char *check_private_writes(const char *folder, size_t page) {
  char name[512];
  struct stat s;
  const size_t offset = page * 5;
  const char *bad = NULL;
  snprintf(name, sizeof name, "%s/maps-private.bin", folder);
  int fd = open(name, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (fd < 0 || ftruncate(fd, (off_t)page * 16) || fstat(fd, &s)) FAIL("maps: private file: errno %d", errno);
  char *a = mmap(NULL, page * 4, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, (off_t)offset), *b = mmap(NULL, page * 4, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, (off_t)offset);
  if (a == MAP_FAILED || b == MAP_FAILED) FAIL("maps: private mmap: errno %d", errno);
  for (int step = 0; step < 4 && !bad; step++) {
    static const char *const steps[] = {"before a write", "after a write", "the written page protected", "all pages written"};
    if (step == 1) a[page] = 1;
    if (step == 2) mprotect(a + page, page, PROT_READ);
    if (step == 3) for (int i = 0; i < 4; i++) b[page * i] = 1;
    for (int i = 0; i < 4 && !bad; i++) bad = check_private_page(steps[step], step == 3 ? b : a, page, i, offset, &s, "/maps-private.bin", step < 3);
  }
  // The first page, all of whose region is written to: only what follows it still tells.
  mprotect(b, page * 4, PROT_READ);
  munmap(b, page * 4);
  if (!bad && (b = mmap(NULL, page * 4, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, (off_t)offset)) != MAP_FAILED) {
    b[0] = 1;
    mprotect(b, page, PROT_READ);
    for (int i = 0; i < 4 && !bad; i++) bad = check_private_page("the first page written and protected", b, page, i, offset, &s, "/maps-private.bin", 1);
    munmap(b, page * 4);
  }
  munmap(a, page * 4);
  close(fd);
  unlink(name);
  return bad ? bad : "ok";
}

/** [named]: this library's mappings have its name (in apksim's Linux image they are the loader's anonymous memory). [by_kernel]: not apksim's own list, a Mac's. */
const char *check_proc_maps(const char *folder, int named, int by_kernel) {
  maps_by_kernel = by_kernel;
  size_t page = (size_t)sysconf(_SC_PAGESIZE);
  maps_variable++;
  const struct { const void *at; const char *perms; int is_named; const char *what; } parts[] = {
      {(const void *)&check_proc_maps, "r-xp", 1, "code"}, {maps_constant, "r--p", 1, "constants"}, {&maps_variable, "rw-p", 1, "data"}, {&maps_zeroed[(1 << 14) - 1], "rw-p", 0, "zeroed data"}};
  Mapping m;
  for (int i = 0; i < 4; i++) {
    int r = find_mapping("/proc/self/maps", parts[i].at, &m);
    if (r != 1) FAIL("maps: %s: %d (errno %d)", parts[i].what, r, errno);
    if (!named) continue;
    if (strcmp(m.perms, parts[i].perms) || ends_in(m.path, "/libloaderfixture.so") != parts[i].is_named) FAIL("maps: %s: %s %.200s", parts[i].what, m.perms, m.path);
    if (!parts[i].is_named) continue;
    struct stat s;
    int fd = open(m.path, O_RDONLY | O_CLOEXEC);
    if (fd < 0 || fstat(fd, &s)) FAIL("maps: %.200s: errno %d", m.path, errno);
    if (s.st_ino != m.ino || s.st_dev != makedev(m.major, m.minor)) FAIL("maps: the library is file %lu on %x:%x, not %lu on %lx", m.ino, m.major, m.minor, (unsigned long)s.st_ino, (unsigned long)s.st_dev);
    // The offset leads to the same bytes in the file: hooking libraries read the symbols there.
    char there[sizeof maps_constant];
    if (parts[i].at == maps_constant &&
        (pread(fd, there, sizeof there, (off_t)(m.offset + ((unsigned long)maps_constant - m.lo))) != sizeof there || memcmp(there, maps_constant, sizeof there))) FAIL("maps: offset %lx is not where the constants are", m.offset);
    close(fd);
  }

  // The other ways to the file.
  char text[64], path[64];
  snprintf(path, sizeof path, "/proc/%d/maps", (int)getpid());
  int self = open("/proc/self", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  int fds[] = {open(path, O_RDONLY | O_CLOEXEC), openat(self, "maps", O_RDONLY | O_CLOEXEC), openat(AT_FDCWD, "/proc/self/maps", O_RDONLY | O_CLOEXEC),
               (int)syscall(SYS_openat, AT_FDCWD, "/proc/self/maps", O_RDONLY | O_CLOEXEC, 0), openat(self, "smaps", O_RDONLY | O_CLOEXEC)};
  for (int i = 0; i < 5; i++) {
    if (fds[i] < 0 || read(fds[i], text, sizeof text) != sizeof text) FAIL("maps: opened in way %d: errno %d", i, errno);
    if (!memchr(text, '-', 32)) FAIL("maps: opened in way %d: %.32s", i, text);
    close(fds[i]);
  }
  close(self);

  // Reuse an ordinary stream with unread buffered input. Both bionic entry points must open a fresh snapshot.
  for (int i = 0; i < 4; i++) {
    const char *file = i & 1 ? "/proc/self/smaps" : "/proc/self/maps";
    FILE *stream = fopen("/proc/self/stat", "r");
    if (!stream || fgetc(stream) == EOF) FAIL("maps: initial stream: errno %d", errno);
    FILE *again = i < 2 ? freopen(file, "re", stream) : freopen64(file, "re", stream);
    if (!again || again != stream) FAIL("maps: reopen %d: errno %d", i, errno);
    int fd = fileno(again);
    if ((fcntl(fd, F_GETFL) & O_ACCMODE) != O_RDONLY || !(fcntl(fd, F_GETFD) & FD_CLOEXEC) ||
        fread(text, 1, sizeof text, again) != sizeof text || !memchr(text, '-', 32))
      FAIL("maps: reopened stream %d: errno %d", i, errno);
    rewind(again);
    if (fgetc(again) != text[0]) FAIL("maps: rewind %d", i);
    fclose(again);
  }

  // Memory as it is mapped and unmapped.
  char *own = mmap(NULL, page * 3, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  char *shared = mmap(NULL, page, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
  if (own == MAP_FAILED || shared == MAP_FAILED || mprotect(own + page, page, PROT_NONE)) FAIL("maps: mmap: errno %d", errno);
  if (find_mapping("/proc/self/maps", own, &m) != 1 || strcmp(m.perms, "rw-p") || m.hi != (unsigned long)own + page) FAIL("maps: private memory: %lx-%lx %s", m.lo, m.hi, m.perms);
  if (find_mapping("/proc/self/maps", own + page, &m) != 1 || strcmp(m.perms, "---p") || m.lo != (unsigned long)own + page || m.hi != m.lo + page) FAIL("maps: protected memory: %lx-%lx %s", m.lo, m.hi, m.perms);
  if (find_mapping("/proc/self/maps", shared, &m) != 1 || strcmp(m.perms, "rw-s")) FAIL("maps: shared memory: %s", m.perms);
  munmap(shared, page);
  munmap(own, page * 3);
  const char *churn = check_churn(folder, page);
  if (strcmp(churn, "ok")) return churn;
  const char *writes = check_private_writes(folder, page);
  if (strcmp(writes, "ok")) return writes;

  // smaps: the constants' memory, read just now, and what maps has of them.
  FILE *f = fopen("/proc/self/smaps", "r");
  char line[PATH_MAX + 128];
  int here = 0, found = 0;
  unsigned long size = 0, rss = 0, value;
  while (f && fgets(line, sizeof line, f)) {
    if (read_mapping(line, &m)) {
      if ((here = (unsigned long)maps_constant >= m.lo && (unsigned long)maps_constant < m.hi)) found = 1, size = (m.hi - m.lo) >> 10;
    } else if (here && sscanf(line, "Size: %lu kB", &value) == 1) {
      if (value != size) FAIL("smaps: Size %lu, not %lu", value, size);
    } else if (here && sscanf(line, "Rss: %lu kB", &value) == 1) {
      rss = value;
    }
  }
  if (!f || !found || !rss || rss > size) FAIL("smaps: found %d, %lu of %lu kB", found, rss, size);
  fclose(f);

  if (!unlink("/proc/self/maps") || !unlink("/proc/self/smaps")) FAIL("maps deleted");
  if (geteuid() && (open("/proc/self/maps", O_WRONLY) >= 0 || fopen("/proc/self/smaps", "r+"))) FAIL("maps opened to be written");
  return "ok";
}
