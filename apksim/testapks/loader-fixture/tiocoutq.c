// The shim takes the Android request number and a register argument, unlike a Mac variadic call.
#include <dlfcn.h>
#include <netinet/in.h>
#include <stdio.h>
#include <sys/socket.h>
#include <unistd.h>
#include <util.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "failed: %s (guest errno %d)\n", #expr, *guest); return 1; } } while (0)

int main(int argc, char **argv) {
  void *lib = dlopen(argc > 1 ? argv[1] : "work/runtime/libelfloader.dylib", RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  void *(*lookup)(const char *) = dlsym(lib, "bionic_lookup");
  if (!lookup) return 2;
  int *(*location)(void) = lookup("__errno");
  int (*control)(int, int, void *) = lookup("ioctl");
  if (!control || !location) return 2;
  int *guest = location();
  int server = socket(AF_INET, SOCK_STREAM, 0), client = socket(AF_INET, SOCK_STREAM, 0);
  CHECK(server >= 0 && client >= 0);
  struct sockaddr_in addr = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t len = sizeof addr;
  CHECK(bind(server, (struct sockaddr *)&addr, len) == 0);
  CHECK(listen(server, 1) == 0);
  CHECK(getsockname(server, (struct sockaddr *)&addr, &len) == 0);
  CHECK(connect(client, (struct sockaddr *)&addr, len) == 0);
  int pending = -1;
  CHECK(control(client, 0x5411, &pending) == 0 && pending == 0);
  CHECK(send(client, "hello", 5, 0) == 5);
  pending = -1;
  CHECK(control(client, 0x5411, &pending) == 0 && pending >= 0 && pending <= 5);
  CHECK(control(client, 0x5411, NULL) == -1 && *guest == 14);
  CHECK(control(client, 0x5411, (void *)1) == -1 && *guest == 14);
  CHECK(control(-1, 0x5411, &pending) == -1 && *guest == 9);
  close(client);
  close(server);
  // A terminal takes the ENOTSOCK fallback. Use a fresh pair so the output queue is empty.
  int master, slave;
  CHECK(openpty(&master, &slave, NULL, NULL, NULL) == 0);
  pending = -1;
  CHECK(control(slave, 0x5411, &pending) == 0 && pending == 0);
  CHECK(control(slave, 0x5411, (void *)1) == -1 && *guest == 14);
  close(slave);
  close(master);
  puts("ok: Android TIOCOUTQ on TCP and a pseudo-terminal");
}
