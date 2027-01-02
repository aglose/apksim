// A datagram has a sender. A subsequent stream read has none, even if the same stack slot is reused.
#include <dlfcn.h>
#include <netinet/in.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

typedef struct { void *name; socklen_t namelen; struct iovec *iov; size_t iovlen; void *control; size_t controllen; int flags; } Msg;
#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "failed: %s at %d\n", #expr, __LINE__); return 1; } } while (0)

int main(int argc, char **argv) {
  CHECK(argc == 2);
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  CHECK(lib);
  void *(*lookup)(const char *) = dlsym(lib, "bionic_lookup");
  CHECK(lookup);
  ssize_t (*from)(int, void *, size_t, int, void *, socklen_t *) = lookup("recvfrom");
  ssize_t (*msg)(int, Msg *, int) = lookup("recvmsg");
  CHECK(from && msg);
  int pair[2], udp = socket(AF_INET, SOCK_DGRAM, 0);
  CHECK(udp >= 0 && socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
  struct sockaddr_in addr = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t len = sizeof addr;
  CHECK(bind(udp, (struct sockaddr *)&addr, len) == 0);
  CHECK(getsockname(udp, (struct sockaddr *)&addr, &len) == 0);
  for (int use_msg = 0; use_msg < 2; use_msg++) {
    CHECK(sendto(udp, "u", 1, 0, (struct sockaddr *)&addr, len) == 1);
    CHECK(write(pair[0], "s", 1) == 1);
    for (int stream = 0; stream < 2; stream++) {
      int fd = stream ? pair[1] : udp;
      unsigned char name[32], c;
      memset(name, 0xaa, sizeof name);
      struct iovec iov = {&c, 1};
      Msg h = {.name = name, .namelen = sizeof name, .iov = &iov, .iovlen = 1};
      ssize_t n = use_msg ? msg(fd, &h, 0) : from(fd, &c, 1, 0, name, &h.namelen);
      CHECK(n == 1 && c == (stream ? 's' : 'u'));
      if (stream) {
        CHECK(h.namelen == 0);
        for (size_t i = 0; i < sizeof name; i++) CHECK(name[i] == 0xaa);
      } else {
        CHECK(h.namelen == 16 && name[0] == 2 && name[1] == 0);
      }
    }
  }
  // A short address buffer still gets the full length and only the prefix that fits.
  CHECK(sendto(udp, "u", 1, 0, (struct sockaddr *)&addr, len) == 1);
  unsigned char short_name[] = {0xaa, 0xaa}, c;
  len = 1;
  CHECK(from(udp, &c, 1, 0, short_name, &len) == 1);
  CHECK(len == 16 && short_name[0] == 2 && short_name[1] == 0xaa);
  close(udp);
  close(pair[0]);
  close(pair[1]);
  puts("ok: datagram and stream source addresses");
}
