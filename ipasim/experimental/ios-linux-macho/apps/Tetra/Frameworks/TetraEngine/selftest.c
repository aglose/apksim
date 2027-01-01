// What the engine and its neighbours expect of the C library, CoreFoundation, threads and dispatch.
#include <ctype.h>
#include <dirent.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#include "engine.h"

typedef struct {
  void (*report)(void *context, const char *failure);
  void *context;
  int count;
} Run;

static void check(Run *run, bool ok, const char *text, int line) {
  run->count++;
  if (ok) return;
  char message[300];
  snprintf(message, sizeof message, "selftest.c:%d: %s", line, text);
  run->report(run->context, message);
}
#define CHECK(expression) check(run, (expression), #expression, __LINE__)
#define CHECK_TEXT(buffer, wanted) check(run, strcmp((buffer), (wanted)) == 0, #buffer " is not " wanted, __LINE__)

static void strings(Run *run) {
  char buffer[64], small[6];
  CHECK(snprintf(small, sizeof small, "%s", "truncated") == 9);
  CHECK_TEXT(small, "trunc");
  snprintf(buffer, sizeof buffer, "%05d|%-5s|%5.1f|%+d|%#x|%%|%c", 42, "ab", 3.14159, 7, 255, 'z');
  CHECK_TEXT(buffer, "00042|ab   |  3.1|+7|0xff|%|z");
  snprintf(buffer, sizeof buffer, "%.3s|%*d|%-*d|%lld|%zu|%hhd", "abcdef", 5, 12, 4, 7, LLONG_MIN, (size_t)9, 300);
  CHECK_TEXT(buffer, "abc|   12|7   |-9223372036854775808|9|44");
  snprintf(buffer, sizeof buffer, "%g %g %g %e %.0f %a", 100000.0, 1e6, 0.0001, 12345.678, 2.5, 1.0);
  CHECK_TEXT(buffer, "100000 1e+06 0.0001 1.234568e+04 2 0x1p+0");
  CHECK(strlcpy(small, "abcdefgh", sizeof small) == 8 && !strcmp(small, "abcde"));
  strlcpy(small, "ab", sizeof small);
  CHECK(strlcat(small, "cdef", sizeof small) == 6 && !strcmp(small, "abcde"));
  char fields[] = "a,,b", *cursor = fields;
  CHECK(!strcmp(strsep(&cursor, ","), "a") && !strcmp(strsep(&cursor, ","), "") && !strcmp(strsep(&cursor, ","), "b") && !cursor);
  char *text = NULL;
  CHECK(asprintf(&text, "%s-%d", "x", 5) == 3 && !strcmp(text, "x-5"));
  free(text);
  CHECK(strcasecmp("Harbour", "hARBOUR") == 0 && strncasecmp("north", "NOwhere", 2) == 0);
  CHECK(strspn("0042x", "0123456789") == 4 && !strcmp(strrchr("a/b/c", '/'), "/c") && !strcmp(strpbrk("key=value", "=:"), "=value"));
  CHECK(memmem("abcabd", 6, "abd", 3) != NULL && strnstr("lighthouse", "house", 7) == NULL);
  CHECK(isalpha('g') && !isalpha('1') && toupper('q') == 'Q' && isxdigit('F') && ispunct('!'));
}

static int compare_int(const void *a, const void *b) { return (*(const int *)a > *(const int *)b) - (*(const int *)a < *(const int *)b); }

static void numbers(Run *run) {
  char *end = NULL;
  CHECK(strtol("  -42rest", &end, 10) == -42 && !strcmp(end, "rest"));
  CHECK(strtol("0x1F", NULL, 0) == 31 && strtol("017", NULL, 0) == 15 && strtol("z", NULL, 36) == 35);
  errno = 0;
  CHECK(strtol("99999999999999999999", NULL, 10) == LONG_MAX && errno == ERANGE);
  CHECK(strtoull("18446744073709551615", NULL, 10) == ULLONG_MAX);
  CHECK(strtod("1.5e3,", &end) == 1500.0 && *end == ',');
  CHECK(strtod("0x1.8p1", NULL) == 3.0 && isinf(strtod("inf", NULL)) && isnan(strtod("nan", NULL)));
  int a = 0, b = 0, used = 0;
  char word[8] = "", set[8] = "";
  CHECK(sscanf("12 of 0x1f [abc]", "%d of %i [%7[a-z]]%n", &a, &b, set, &used) == 3 && a == 12 && b == 31 && !strcmp(set, "abc") && used == 16);
  CHECK(sscanf("abcdef", "%3s%*c%1s", word, set) == 2 && !strcmp(word, "abc") && !strcmp(set, "e"));
  CHECK(sscanf("", "%d", &a) == EOF && sscanf("x", "%d", &a) == 0);
  int values[] = {5, -3, 12, 0, 7}, key = 7;
  qsort(values, 5, sizeof *values, compare_int);
  CHECK(values[0] == -3 && values[4] == 12);
  CHECK((int *)bsearch(&key, values, 5, sizeof *values, compare_int) - values == 3);
  div_t parts = div(-7, 2);
  CHECK(parts.quot == -3 && parts.rem == -1);
  CHECK(lround(2.5) == 3 && rint(2.5) == 2.0 && fmod(-7, 3) == -1.0 && floor(-0.5) == -1.0 && hypot(3, 4) == 5.0);
  CHECK(fabs(atan2(1, 1) * 4 - 3.14159265358979) < 1e-12 && copysign(1, -0.0) == -1.0);
}

static void dates(Run *run) {
  struct tm broken = {.tm_year = 124, .tm_mon = 0, .tm_mday = 60, .tm_hour = 25};  // the 60th of January 2024, 25:00
  time_t when = timegm(&broken);
  CHECK(when == 1709254800 && broken.tm_mon == 2 && broken.tm_mday == 1 && broken.tm_hour == 1);  // a leap year
  char text[64];
  CHECK(strftime(text, sizeof text, "%Y-%m-%d %H:%M:%S %a %j", &broken) == 27);
  CHECK_TEXT(text, "2024-03-01 01:00:00 Fri 061");
  struct tm parsed = {0};
  CHECK(strptime("2001-02-03 04:05:06", "%Y-%m-%d %H:%M:%S", &parsed) != NULL && parsed.tm_year == 101 && parsed.tm_mon == 1 && parsed.tm_sec == 6);
  struct timespec before, after;
  clock_gettime(CLOCK_MONOTONIC, &before);
  usleep(2000);
  clock_gettime(CLOCK_MONOTONIC, &after);
  CHECK((after.tv_sec - before.tv_sec) * 1000000000LL + after.tv_nsec - before.tv_nsec >= 2000000);
  CHECK(fabs(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970 - (double)time(NULL)) < 2);
}

static void files(Run *run, const char *folder) {
  char path[1100], line[32];
  snprintf(path, sizeof path, "%s/selftest.txt", folder);
  FILE *file = fopen(path, "w+");
  CHECK(file != NULL);
  if (!file) return;
  fprintf(file, "one\ntwo\n%s", "three");
  CHECK(ftell(file) == 13);
  rewind(file);
  CHECK(fgets(line, sizeof line, file) && !strcmp(line, "one\n"));
  int c = fgetc(file);
  CHECK(c == 't' && ungetc(c, file) == 't' && fgetc(file) == 't');
  CHECK(fseek(file, -5, SEEK_END) == 0 && fread(line, 1, sizeof line, file) == 5 && feof(file) && !ferror(file));
  fclose(file);
  file = fopen(path, "a");
  fputc('!', file);
  fclose(file);
  struct stat info;
  CHECK(stat(path, &info) == 0 && info.st_size == 14 && S_ISREG(info.st_mode));
  bool found = false;
  DIR *directory = opendir(folder);
  for (struct dirent *entry; directory && (entry = readdir(directory));) found |= !strcmp(entry->d_name, "selftest.txt");
  if (directory) closedir(directory);
  CHECK(found);
  CHECK(unlink(path) == 0 && access(path, F_OK) == -1 && errno == ENOENT);
  CHECK(fopen("/no/such/file", "r") == NULL && !strcmp(strerror(ENOENT), "No such file or directory"));
}

static jmp_buf sEscape;
static _Noreturn void jump(int value) { longjmp(sEscape, value); }

static void jumps(Run *run) {
  volatile int rounds = 0;
  int value = setjmp(sEscape);
  rounds++;
  if (value < 3) jump(value + 1);
  CHECK(rounds == 4 && value == 3);
}

typedef struct {
  pthread_mutex_t lock;
  pthread_cond_t ready;
  int value, destroyed;
  pthread_key_t key;
} Shared;

static void key_destructor(void *value) { ((Shared *)value)->destroyed++; }
static pthread_once_t sOnce = PTHREAD_ONCE_INIT;
static _Atomic int sOnceCalls;
static void once(void) { sOnceCalls++; }
static __thread int tPerThread = 5;

static void *worker(void *context) {
  Shared *shared = context;
  pthread_setspecific(shared->key, shared);
  pthread_once(&sOnce, once);
  tPerThread++;
  for (int i = 0; i < 1000; i++) {
    pthread_mutex_lock(&shared->lock);
    shared->value++;
    pthread_mutex_unlock(&shared->lock);
  }
  pthread_cond_broadcast(&shared->ready);
  return (void *)(intptr_t)tPerThread;
}

static void threads(Run *run) {
  Shared shared = {.lock = PTHREAD_MUTEX_INITIALIZER, .ready = PTHREAD_COND_INITIALIZER};
  pthread_t ids[4];
  pthread_key_create(&shared.key, key_destructor);
  for (int i = 0; i < 4; i++) CHECK(pthread_create(&ids[i], NULL, worker, &shared) == 0);
  pthread_mutex_lock(&shared.lock);
  while (shared.value < 4000) pthread_cond_wait(&shared.ready, &shared.lock);
  pthread_mutex_unlock(&shared.lock);
  intptr_t sum = 0;
  for (int i = 0; i < 4; i++) {
    void *result = NULL;
    pthread_join(ids[i], &result);
    sum += (intptr_t)result;
  }
  CHECK(sum == 24 && tPerThread == 5);  // a variable for each thread
  CHECK(shared.destroyed == 4 && sOnceCalls == 1);
  pthread_key_delete(shared.key);
  CHECK(pthread_main_np() == 1 && pthread_equal(pthread_self(), pthread_self()));
}

static void add_one(void *context) { atomic_fetch_add((_Atomic int *)context, 1); }

static void queues(Run *run) {
  __block _Atomic int total = 0;
  dispatch_apply(50, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) { atomic_fetch_add(&total, (int)i); });
  CHECK(total == 1225);
  dispatch_queue_t serial = dispatch_queue_create("dev.apksim.tetra.serial", DISPATCH_QUEUE_SERIAL);
  dispatch_group_t group = dispatch_group_create();
  _Atomic int plain = 0;
  __block int last = -1;
  __block bool ordered = true;
  for (int i = 0; i < 20; i++) {
    dispatch_group_async(group, serial, ^{
      ordered &= last == i - 1;
      last = i;
    });
    dispatch_group_async_f(group, dispatch_get_global_queue(0, 0), &plain, add_one);
  }
  CHECK(dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0 && ordered && last == 19 && plain == 20);
  dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
  CHECK(dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC)) != 0);  // timed out
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_MSEC), serial, ^{ dispatch_semaphore_signal(semaphore); });
  CHECK(dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0);
  dispatch_release(semaphore);
  dispatch_release(group);
  dispatch_release(serial);
}

static CFComparisonResult compare_pointers(const void *a, const void *b, void *context) {
  ++*(int *)context;
  return a < b ? kCFCompareLessThan : a > b ? kCFCompareGreaterThan : kCFCompareEqualTo;
}

static void core_foundation(Run *run) {
  char buffer[64];
  CFMutableStringRef text = CFStringCreateMutable(kCFAllocatorDefault, 0);
  CFStringAppendFormat(text, NULL, CFSTR("%@ %d %.2f %s"), CFSTR("Café"), 7, 1.5, "end");
  CHECK(CFStringGetLength(text) == 15 && CFStringGetCString(text, buffer, sizeof buffer, kCFStringEncodingUTF8));
  CHECK_TEXT(buffer, "Café 7 1.50 end");
  CHECK(!CFStringGetCString(text, buffer, 5, kCFStringEncodingUTF8));  // too small
  CHECK(CFStringFind(text, CFSTR("CAFÉ"), kCFCompareCaseInsensitive).location == 0 && CFStringFind(text, CFSTR("tea"), 0).location == kCFNotFound);
  CHECK(CFStringFindAndReplace(text, CFSTR(" "), CFSTR("_"), CFRangeMake(0, CFStringGetLength(text)), 0) == 3);
  CHECK(CFStringHasSuffix(text, CFSTR("_end")));
  CFRelease(text);
  CHECK(CFStringCompare(CFSTR("file10"), CFSTR("file9"), kCFCompareNumerically) == kCFCompareGreaterThan);
  CHECK(CFStringCompare(CFSTR("file10"), CFSTR("file9"), 0) == kCFCompareLessThan);
  CFArrayRef words = CFStringCreateArrayBySeparatingStrings(NULL, CFSTR("a//b"), CFSTR("/"));
  CHECK(CFArrayGetCount(words) == 3 && CFEqual(CFArrayGetValueAtIndex(words, 1), CFSTR("")) && CFGetTypeID(words) == CFArrayGetTypeID());
  CFRelease(words);

  // Plain integers in collections, without callbacks.
  CFMutableArrayRef array = CFArrayCreateMutable(NULL, 0, NULL);
  for (uintptr_t i = 1; i <= 5; i++) CFArrayAppendValue(array, (void *)(i * 7 % 5 + 1));
  int comparisons = 0;
  CFArraySortValues(array, CFRangeMake(0, 5), compare_pointers, &comparisons);
  CHECK(CFArrayGetValueAtIndex(array, 0) == (void *)1 && CFArrayGetValueAtIndex(array, 4) == (void *)5 && comparisons >= 4);
  CHECK(CFArrayContainsValue(array, CFRangeMake(0, 5), (void *)3) && !CFArrayContainsValue(array, CFRangeMake(0, 2), (void *)3));
  CFRelease(array);

  long long big = 1LL << 40;
  int narrow = 0;
  double real = 0;
  CFNumberRef number = CFNumberCreate(NULL, kCFNumberLongLongType, &big);
  CHECK(CFNumberGetValue(number, kCFNumberDoubleType, &real) && real == 1099511627776.0);
  CHECK(!CFNumberGetValue(number, kCFNumberIntType, &narrow));  // does not fit
  CFRelease(number);

  const void *keys[] = {CFSTR("score"), CFSTR("name")}, *values[] = {kCFBooleanTrue, CFSTR("Ada")};
  CFDictionaryRef dictionary = CFDictionaryCreate(NULL, keys, values, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  CFErrorRef error = NULL;
  CFDataRef data = CFPropertyListCreateData(NULL, dictionary, kCFPropertyListBinaryFormat_v1_0, 0, &error);
  CHECK(data && !error && CFDataGetLength(data) > 8 && !memcmp(CFDataGetBytePtr(data), "bplist00", 8));
  CFPropertyListRef back = data ? CFPropertyListCreateWithData(NULL, data, kCFPropertyListImmutable, NULL, NULL) : NULL;
  CHECK(back && CFEqual(back, dictionary) && CFDictionaryGetValue(back, CFSTR("score")) == kCFBooleanTrue);
  if (back) CFRelease(back);
  if (data) CFRelease(data);
  CFIndex count = CFGetRetainCount(dictionary);
  CFRetain(dictionary);
  CHECK(CFGetRetainCount(dictionary) == count + 1);
  CFRelease(dictionary);
  CFRelease(dictionary);
}

typedef struct { int fired; } Ticks;
static void tick(CFRunLoopTimerRef timer, void *info) {
  Ticks *ticks = info;
  if (++ticks->fired == 3) {
    CFRunLoopTimerInvalidate(timer);
    CFRunLoopStop(CFRunLoopGetCurrent());
  }
}
static void observe(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info) { *(CFOptionFlags *)info |= activity; }

static void *loop_thread(void *context) {  // a run loop away from the main thread
  Run *run = context;
  Ticks ticks = {0};
  CFOptionFlags seen = 0;
  CFRunLoopRef loop = CFRunLoopGetCurrent();
  CHECK(loop != CFRunLoopGetMain());
  CHECK(CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false) == kCFRunLoopRunFinished);  // nothing to wait for
  CFRunLoopTimerContext timer_context = {.info = &ticks};
  CFRunLoopTimerRef timer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 0.01, 0.01, 0, 0, tick, &timer_context);
  CFRunLoopObserverContext observer_context = {.info = &seen};
  CFRunLoopObserverRef observer = CFRunLoopObserverCreate(NULL, kCFRunLoopAllActivities, true, 0, observe, &observer_context);
  CFRunLoopAddTimer(loop, timer, kCFRunLoopDefaultMode);
  CFRunLoopAddObserver(loop, observer, kCFRunLoopDefaultMode);
  CHECK(CFRunLoopRunInMode(kCFRunLoopDefaultMode, 10, false) == kCFRunLoopRunStopped);
  CHECK(ticks.fired == 3 && !CFRunLoopTimerIsValid(timer));
  CHECK((seen & kCFRunLoopEntry) && (seen & kCFRunLoopBeforeWaiting) && (seen & kCFRunLoopAfterWaiting) && (seen & kCFRunLoopExit));
  CFRunLoopRemoveObserver(loop, observer, kCFRunLoopDefaultMode);
  CFRelease(observer);
  CFRelease(timer);
  return NULL;
}

static void run_loops(Run *run) {
  pthread_t thread;
  CHECK(pthread_create(&thread, NULL, loop_thread, run) == 0);
  pthread_join(thread, NULL);
}

int selftest_run(void (*report)(void *context, const char *failure), void *context, const char *folder) {
  Run run = {report, context, 0};
  strings(&run);
  numbers(&run);
  dates(&run);
  files(&run, folder);
  jumps(&run);
  threads(&run);
  queues(&run);
  core_foundation(&run);
  run_loops(&run);
  return run.count;
}
