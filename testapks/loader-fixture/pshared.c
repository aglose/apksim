// A process-shared mutex of the Mac's shim holds a pointer, which only the process that made it can follow. libmdbx
// and LMDB keep such mutexes in a database's lock file, where an app's other process (--processes declared) finds
// them, and so does the next launch after this one is killed. For any process but its maker every call answers
// EINVAL, destroy leaves it alone, and making it again makes it one's own.
//   pshared LIBELFLOADER DIR       the check; it runs itself again as the other processes:
//   pshared LIBELFLOADER FILE use  lock the first mutex of FILE, which another process made and holds
//   pshared LIBELFLOADER FILE hold FD   make and lock the second, say so on FD, and wait to be killed
#include <dlfcn.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "pshared (%s): failed: %s at %d\n", who, #expr, __LINE__); return 1; } } while (0)
enum { SIZE = 16384, FIRST = 68, SECOND = 260, A_EINVAL = 22, A_ERRORCHECK = 2, A_SHARED = 1 };  // both mutexes at 4 mod 8

static int run(char **argv, const char *file, const char *mode, const char *fd, pid_t *pid) {
  char *args[] = {argv[0], argv[1], (char *)file, (char *)mode, (char *)fd, NULL};
  return posix_spawn(pid, argv[0], NULL, NULL, args, environ);
}

int main(int argc, char **argv) {
  const char *who = argc > 3 ? argv[3] : "first";
  CHECK(argc >= 3);
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
  void *(*lookup)(const char *) = dlsym(lib, "bionic_lookup");
  CHECK(lookup);
  int (*attr_init)(long *) = lookup("pthread_mutexattr_init");
  int (*attr_type)(long *, int) = lookup("pthread_mutexattr_settype");
  int (*attr_shared)(long *, int) = lookup("pthread_mutexattr_setpshared");
  int (*init)(void *, long *) = lookup("pthread_mutex_init");
  int (*lock)(void *) = lookup("pthread_mutex_lock");
  int (*trylock)(void *) = lookup("pthread_mutex_trylock");
  int (*unlock)(void *) = lookup("pthread_mutex_unlock");
  int (*destroy)(void *) = lookup("pthread_mutex_destroy");
  CHECK(attr_init && attr_type && attr_shared && init && lock && trylock && unlock && destroy);
  char path[1024];
  if (argc == 3) snprintf(path, sizeof path, "%s/pshared-lock.%d", argv[2], (int)getpid());
  else snprintf(path, sizeof path, "%s", argv[2]);
  int fd = open(path, O_RDWR | (argc == 3 ? O_CREAT | O_TRUNC : 0), 0600);
  CHECK(fd >= 0 && (argc > 3 || ftruncate(fd, SIZE) == 0));
  char *map = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  CHECK(map != MAP_FAILED);
  void *first = map + FIRST, *second = map + SECOND;
  long attr;
  CHECK(attr_init(&attr) == 0 && attr_shared(&attr, A_SHARED) == 0 && attr_type(&attr, A_ERRORCHECK) == 0);

  if (argc > 3 && !strcmp(argv[3], "use")) {
    char before[40], zeros[40] = {0};
    memcpy(before, first, sizeof before);
    CHECK(memcmp(before, zeros, sizeof before) != 0);  // its maker's mutex is there
    CHECK(trylock(first) == A_EINVAL && lock(first) == A_EINVAL && unlock(first) == A_EINVAL);
    CHECK(destroy(first) == 0 && memcmp(before, first, sizeof before) == 0);
    return 0;
  }
  if (argc > 4 && !strcmp(argv[3], "hold")) {
    CHECK(init(second, &attr) == 0 && lock(second) == 0);
    CHECK(write(atoi(argv[4]), "h", 1) == 1);
    for (;;) pause();
  }
  CHECK(argc == 3);

  // Another process, while this one holds the mutex it made.
  CHECK(init(first, &attr) == 0 && lock(first) == 0);
  pid_t pid;
  int status = -1;
  CHECK(run(argv, path, "use", NULL, &pid) == 0 && waitpid(pid, &status, 0) == pid);
  CHECK(WIFEXITED(status) && WEXITSTATUS(status) == 0);
  CHECK(trylock(first) != 0 && unlock(first) == 0 && lock(first) == 0);  // still this one's, and still held until here

  // A fork's child: it has a copy of the host's mutex, which shares nothing with its parent's.
  pid = fork();
  CHECK(pid >= 0);
  if (pid == 0) _exit(lock(first) == A_EINVAL && destroy(first) == 0 ? 0 : 1);
  CHECK(waitpid(pid, &status, 0) == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0);
  CHECK(unlock(first) == 0 && destroy(first) == 0);

  // One that a process made, locked, and was killed holding: what a database's lock file has at the next launch.
  int ready[2];
  char fdname[16], c;
  CHECK(pipe(ready) == 0);
  snprintf(fdname, sizeof fdname, "%d", ready[1]);
  CHECK(run(argv, path, "hold", fdname, &pid) == 0);
  close(ready[1]);
  CHECK(read(ready[0], &c, 1) == 1 && c == 'h');
  CHECK(kill(pid, SIGKILL) == 0 && waitpid(pid, &status, 0) == pid && WIFSIGNALED(status));
  CHECK(trylock(second) == A_EINVAL && lock(second) == A_EINVAL && unlock(second) == A_EINVAL && destroy(second) == 0);
  CHECK(init(second, &attr) == 0);  // as libmdbx does once it has the file to itself
  CHECK(lock(second) == 0 && lock(second) != 0 && unlock(second) == 0 && destroy(second) == 0);
  unlink(path);
  puts("pshared: ok");
  return 0;
}
