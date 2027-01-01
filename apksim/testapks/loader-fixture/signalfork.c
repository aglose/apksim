// Host-side probe of the shim: after a fork, a signalfd from before it reads each process's own signals, or goes on as
// it was if one of its numbers cannot be replaced. NativeLoaderTest asks the same of a library (forked in signalfixture.c),
// but not on a Mac, where a fork there spoils another test.
#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "failed in the %s: %s\n", child ? "parent" : "child", #expr); return 1; } } while (0)
enum { ALARM = 14, SETMASK = 2 };  // Android's numbers
typedef struct { uint32_t signo, error, code, pid, rest[28]; } Record;

int main(int argc, char **argv) {
  pid_t child = -1;
  void *lib = dlopen(argc > 1 ? argv[1] : "work/runtime/libelfloader.dylib", RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  void *(*lookup)(const char *) = dlsym(lib, "bionic_lookup");
  if (!lookup) return 2;
  int (*mask)(int, const uint64_t *, uint64_t *) = lookup("pthread_sigmask64"), (*pending)(uint64_t *) = lookup("sigpending64");
  int (*descriptor)(int, const uint64_t *, int) = lookup("signalfd64"), (*send)(int) = lookup("raise");
  CHECK(mask && pending && descriptor && send);
  uint64_t alarm = 1ull << (ALARM - 1), now = 0;
  CHECK(!mask(SETMASK, &alarm, NULL));
  int first = descriptor(-1, &alarm, 04000), second = fcntl(first, F_DUPFD_CLOEXEC, 0);  // SFD_NONBLOCK
  CHECK(first >= 0 && second >= 0 && !send(ALARM));
  struct pollfd both[2] = {{first, POLLIN, 0}, {second, POLLIN, 0}};
  CHECK(poll(both, 2, 0) == 2);
  Record r = {0};
  int status;
  child = fork();
  if (!child) {
    CHECK(!pending(&now) && !(now & alarm) && !poll(both, 2, 0));  // the parent's own
    CHECK(!fcntl(first, F_GETFD) && fcntl(second, F_GETFD) == FD_CLOEXEC);
    CHECK(fcntl(first, F_GETFL) & O_NONBLOCK && fcntl(second, F_GETFL) & O_NONBLOCK);
    CHECK(!send(ALARM) && poll(both, 2, 0) == 2);
    CHECK(read(second, &r, sizeof r) == sizeof r && r.signo == ALARM && r.pid == (uint32_t)getpid());
    CHECK(!send(ALARM));  // left unread
    return 0;
  }
  CHECK(child > 0 && waitpid(child, &status, 0) == child && WIFEXITED(status) && !WEXITSTATUS(status));
  CHECK(read(first, &r, sizeof r) == sizeof r && r.signo == ALARM && r.pid == (uint32_t)getpid());
  CHECK(!poll(both, 2, 0) && !pending(&now) && !(now & alarm));  // the child's
  close(first), close(second);

  // With a number that cannot be replaced, as it is above the limit by now, none is: alone (0), and next to one below (1).
  // 2: only the shim's end is above the limit, the next number after the app's.
  struct rlimit limit;
  CHECK(!getrlimit(RLIMIT_NOFILE, &limit));
  for (int which = 0; which < 3; which++) {
    int room[] = {dup(0), dup(0), dup(0)};  // below them, for the child's pipe
    first = descriptor(-1, &alarm, 04000), second = fcntl(first, F_DUPFD_CLOEXEC, 128);
    CHECK(first >= 0 && second >= 0);
    for (int i = 0; i < 3; i++) close(room[i]);
    rlim_t above = (rlim_t)(which == 2 ? first + 1 : second);
    if (which == 0) close(first), first = -1;
    if (which == 2) close(second), second = -1;
    int any = first < 0 ? second : first, all = (first >= 0) + (second >= 0);
    both[0].fd = first, both[1].fd = second;
    CHECK(!setrlimit(RLIMIT_NOFILE, &(struct rlimit){above, limit.rlim_max}));
    child = fork();
    if (!child) {
      CHECK(!send(ALARM) && poll(both, 2, 0) == all);
      CHECK((first < 0 || !fcntl(first, F_GETFD)) && (second < 0 || fcntl(second, F_GETFD) == FD_CLOEXEC) && fcntl(any, F_GETFL) & O_NONBLOCK);
      CHECK((first < 0 || descriptor(first, &alarm, 0) == first) && (second < 0 || descriptor(second, &alarm, 0) == second));  // still a signalfd
      CHECK(read(any, &r, sizeof r) == sizeof r && r.signo == ALARM && r.pid == (uint32_t)getpid() && !poll(both, 2, 0));
      return 0;
    }
    CHECK(child > 0 && waitpid(child, &status, 0) == child && WIFEXITED(status) && !WEXITSTATUS(status));
    CHECK(!setrlimit(RLIMIT_NOFILE, &limit));
    if (first >= 0) close(first);
    if (second >= 0) close(second);
  }
  puts("ok: a signalfd from before a fork reads each process's own signals");
}
