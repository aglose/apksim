// Host-side probe of the shim: after a fork, a signalfd from before it reads each process's own signals. NativeLoaderTest
// asks the same of a library (forked in signalfixture.c), but not on a Mac, where a fork there spoils another test.
#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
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
  puts("ok: a signalfd from before a fork reads each process's own signals");
}
