// Host-side probe of the Mac shim. Call the exported Android entries through the same lookup as an ELF.
#include <dlfcn.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <unistd.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "failed: %s (guest errno %d)\n", #expr, *guest); return 1; } } while (0)
#define BADFD(call) do { *guest = 0; CHECK((call) == -1); CHECK(*guest == 9); } while (0)

int main(int argc, char **argv) {
  void *lib = dlopen(argc > 1 ? argv[1] : "work/runtime/libelfloader.dylib", RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  void *(*lookup)(const char *) = dlsym(lib, "bionic_lookup");
  if (!lookup) return 2;
  int *(*location)(void) = lookup("__errno");
  if (!location) return 2;
  int *guest = location();  // clang may keep this address across all the calls below
  ssize_t (*read_vec)(int, const struct iovec *, int) = lookup("readv");
  ssize_t (*write_vec)(int, const struct iovec *, int) = lookup("writev");
  CHECK(read_vec && write_vec);
  int pair[2];
  CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
  CHECK(fcntl(pair[0], F_SETFL, O_NONBLOCK) == 0);
  char b = 'a';
  struct iovec vec = {&b, 1};
  *guest = 0;
  CHECK(read_vec(pair[0], &vec, 1) == -1);
  CHECK(*guest == 11);  // EAGAIN is 35 on the host
  CHECK(write_vec(pair[1], &vec, 1) == 1);
  b = 0;
  CHECK(read_vec(pair[0], &vec, 1) == 1 && b == 'a');
  close(pair[0]);
  close(pair[1]);
  BADFD(read_vec(-1, &vec, 1));
  BADFD(write_vec(-1, &vec, 1));
  for (int i = 0; i < 2; i++) {
    ssize_t (*rd)(int, void *, size_t, off_t) = lookup(i ? "pread64" : "pread");
    ssize_t (*wr)(int, const void *, size_t, off_t) = lookup(i ? "pwrite64" : "pwrite");
    ssize_t (*rv)(int, const struct iovec *, int, off_t) = lookup(i ? "preadv64" : "preadv");
    ssize_t (*wv)(int, const struct iovec *, int, off_t) = lookup(i ? "pwritev64" : "pwritev");
    CHECK(rd && wr && rv && wv);
    BADFD(rd(-1, &b, 1, 0));
    BADFD(wr(-1, &b, 1, 0));
    BADFD(rv(-1, &vec, 1, 0));
    BADFD(wv(-1, &vec, 1, 0));
  }
  puts("ok: cached errno for vector and positional I/O");
}
