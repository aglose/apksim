// Call the Android entries outside the JVM. A bad guest buffer must give EFAULT.
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
#include <unistd.h>

typedef struct { uint64_t cur, max; } Limits;
#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "failed: %s (guest errno %d)\n", #expr, *guest); return 1; } } while (0)
#define FAULT(call) do { *guest = 0; CHECK((call) == -1 && *guest == 14); } while (0)

int main(int argc, char **argv) {
  if (argc != 2) return 2;
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  void *(*lookup)(const char *) = dlsym(lib, "bionic_lookup");
  if (!lookup) return 2;
  int *(*location)(void) = lookup("__errno");
  if (!location) return 2;
  int *guest = location();
  size_t page = getpagesize();
  char *mem = mmap(NULL, 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  CHECK(mem != MAP_FAILED);
  Limits *edge = (Limits *)(mem + page - sizeof(Limits));
  Limits *across = (Limits *)(mem + page - sizeof(uint64_t));
  Limits *second = (Limits *)(mem + page);
  CHECK(mprotect(second, page, PROT_READ) == 0);
  for (int wide = 0; wide <= 1; wide++) {
    int (*get)(int, Limits *) = lookup(wide ? "getrlimit64" : "getrlimit");
    int (*set)(int, const Limits *) = lookup(wide ? "setrlimit64" : "setrlimit");
    int (*both)(int, int, const Limits *, Limits *) = lookup(wide ? "prlimit64" : "prlimit");
    CHECK(get && set && both);
    CHECK(get(15, edge) == 0 && edge->cur == UINT64_MAX && edge->max == UINT64_MAX);
    CHECK(get(7, edge) == 0 && edge->cur > 0 && edge->max >= edge->cur);
    Limits copy;
    CHECK(both(0, 7, NULL, &copy) == 0 && copy.cur == edge->cur && copy.max == edge->max);
    CHECK(set(15, second) == 0);  // readable input, a limit without a host equivalent
    CHECK(both(0, 15, edge, edge) == 0 && edge->cur == UINT64_MAX && edge->max == UINT64_MAX);
    copy = (Limits){24, 23};
    CHECK(both(0, 15, &copy, &copy) == -1 && *guest == 22);
    CHECK(copy.cur == 24 && copy.max == 23);
    CHECK(both(0, 15, &copy, second) == -1 && *guest == 22);
    CHECK(set(15, &copy) == -1 && *guest == 22);
    CHECK(get(16, NULL) == -1 && *guest == 22);
    FAULT(get(7, second));
    FAULT(get(7, across));
    FAULT(get(7, NULL));
    FAULT(both(0, 7, NULL, second));
    CHECK(mprotect(second, page, PROT_NONE) == 0);
    FAULT(set(7, second));
    FAULT(set(7, across));
    FAULT(set(7, NULL));
    copy = (Limits){17, 23};
    FAULT(both(0, 7, second, &copy));
    CHECK(copy.cur == 17 && copy.max == 23);
    CHECK(mprotect(second, page, PROT_READ) == 0);
  }
  CHECK(munmap(mem, 2 * page) == 0);
  puts("ok: resource limits and inaccessible guest buffers");
}
