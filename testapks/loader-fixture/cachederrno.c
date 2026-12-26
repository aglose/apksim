// Host-side probe of bidirectional cached __errno synchronization on macOS arm64 across host-same libc functions
// (strtol, strtod, fopen, dup, opendir/readdir), stack/variadic arguments, errno translation, and skipped/data symbols.
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <netinet/in.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <unistd.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "cachederrno failed: %s at %d (guest=%d host=%d)\n", #expr, __LINE__, *guest, errno); return 1; } } while (0)

static sigjmp_buf jump_env;
static void jump_on_sig(int sig) {
  (void)sig;
  siglongjmp(jump_env, 1);
}

typedef struct {
  int *(*location)(void);
  long (*strtol_fn)(const char *, char **, int);
  int (*dup_fn)(int);
  int failed;
} ThreadArgs;

static __attribute__((noinline)) void raise_nested(int (*raise_fn)(int), int android_sig) {
  volatile char pad[128];
  pad[0] = (char)android_sig;
  raise_fn(pad[0]);
}

static void *worker_thread(void *arg) {
  ThreadArgs *a = arg;
  int *guest = a->location();
  char *end = NULL;
  for (int i = 0; i < 200; i++) {
    *guest = 0;
    if (a->dup_fn(-1) != -1 || *guest != 9) { a->failed = 1; return NULL; }
    *guest = 0;
    if (a->strtol_fn("99999999999999999999999999999", &end, 10) != LONG_MAX || *guest != 34) { a->failed = 2; return NULL; }
    *guest = 17;
    if (a->strtol_fn("123", &end, 10) != 123 || *guest != 17) { a->failed = 3; return NULL; }
  }
  return NULL;
}

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  void *(*lookup)(const char *) = dlsym(lib, "bionic_lookup");
  if (!lookup) return 2;
  int *(*location)(void) = lookup("__errno");
  if (!location) return 2;
  int *guest = location();  // keep one cached __errno() pointer across the entire sequence

  int (*dup_fn)(int) = lookup("dup");
  long (*strtol_fn)(const char *, char **, int) = lookup("strtol");
  double (*strtod_fn)(const char *, char **) = lookup("strtod");
  FILE *(*fopen_fn)(const char *, const char *) = lookup("fopen");
  DIR *(*opendir_fn)(const char *) = lookup("opendir");
  struct dirent *(*readdir_fn)(DIR *) = lookup("readdir");
  int (*closedir_fn)(DIR *) = lookup("closedir");
  FILE **stdin_sym = lookup("stdin");
  CHECK(dup_fn && strtol_fn && strtod_fn && fopen_fn && opendir_fn && readdir_fn && closedir_fn && stdin_sym);

  // Lookup returns a stable pointer for the same symbol, and data symbols (including __TEXT,__const) are never wrapped.
  CHECK(lookup("strtol") == (void *)strtol_fn);
  CHECK(*stdin_sym == stdin);
  const struct in6_addr *lb = lookup("in6addr_loopback");
  const struct in6_addr *any6 = lookup("in6addr_any");
  CHECK(lb && any6);
  CHECK(memcmp(lb, &in6addr_loopback, sizeof *lb) == 0);
  CHECK(memcmp(any6, &in6addr_any, sizeof *any6) == 0);

  // host-same dup(-1) sets EBADF (9) through cached guest errno.
  *guest = 0;
  CHECK(dup_fn(-1) == -1 && *guest == 9);

  // host-same strtol overflow sets ERANGE (34); success preserves non-zero cached errno.
  char *end = NULL;
  *guest = 0;
  CHECK(strtol_fn("99999999999999999999999999999", &end, 10) == LONG_MAX && *guest == 34);
  *guest = 17;  // EEXIST
  errno = 0;    // simulate stale Darwin errno
  CHECK(strtol_fn("4242", &end, 10) == 4242 && *guest == 17);

  // host-same strtod overflow returns HUGE_VAL in d0 and sets ERANGE (34).
  *guest = 0;
  CHECK(strtod_fn("1e500", &end) == HUGE_VAL && *guest == 34);

  // host-same fopen translates Darwin ENAMETOOLONG (63) to Android ENAMETOOLONG (36) and ENOENT (2).
  *guest = 0;
  CHECK(fopen_fn("/no/such/folder/file", "r") == NULL && *guest == 2);
  char longname[300];
  longname[0] = '/';
  memset(longname + 1, 'a', sizeof longname - 2);
  longname[sizeof longname - 1] = '\0';
  *guest = 0;
  CHECK(fopen_fn(longname, "r") == NULL && *guest == 36);

  // readdir at EOF preserves both 0 and non-zero cached guest errno (EEXIST=17).
  DIR *dp = opendir_fn(argv[2]);
  CHECK(dp != NULL);
  *guest = 0;
  errno = ENOENT;  // stale Darwin errno must be cleared from t_errno=0 on entry
  while (readdir_fn(dp)) {}
  CHECK(*guest == 0);
  closedir_fn(dp);

  dp = opendir_fn(argv[2]);
  CHECK(dp != NULL);
  *guest = 17;  // EEXIST
  errno = 0;
  while (readdir_fn(dp)) {}
  CHECK(*guest == 17);
  closedir_fn(dp);

  // siglongjmp out of wrapped calls (> ESYNC_DEPTH=64 times), both from the same stack frame and a deeper frame,
  // must prune abandoned frames without exhausting slots. Android SIGUSR2 is 12 (Darwin SIGUSR2 is 31).
  int (*raise_fn)(int) = lookup("raise");
  CHECK(raise_fn);
  struct sigaction sa = {0}, old_sa = {0};
  sa.sa_handler = jump_on_sig;
  CHECK(sigaction(SIGUSR2, &sa, &old_sa) == 0);
  for (int i = 0; i < 80; i++) {
    if (sigsetjmp(jump_env, 1) == 0) {
      if (i & 1) raise_nested(raise_fn, 12);
      else raise_fn(12);
      CHECK(0);
    }
    *guest = 0;
    CHECK(strtol_fn("99999999999999999999999999999", &end, 10) == LONG_MAX && *guest == 34);
  }
  CHECK(sigaction(SIGUSR2, &old_sa, NULL) == 0);

  // Concurrent threads keep independent per-thread cached errno and return stacks.
  pthread_t th[4];
  ThreadArgs ta[4];
  for (int i = 0; i < 4; i++) {
    ta[i] = (ThreadArgs){.location = location, .strtol_fn = strtol_fn, .dup_fn = dup_fn, .failed = 0};
    CHECK(pthread_create(&th[i], NULL, worker_thread, &ta[i]) == 0);
  }
  for (int i = 0; i < 4; i++) {
    CHECK(pthread_join(th[i], NULL) == 0 && ta[i].failed == 0);
  }

  puts("ok: cached errno across host-same libc calls");
  return 0;
}
