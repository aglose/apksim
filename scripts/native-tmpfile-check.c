// Run with libdevicepaths on macOS. Give the worker and main thread different
// masks so that even one process-wide mask restore is visible after the join.
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

static int fdflags;

static void *worker(void *unused) {
  (void)unused;
  sigset_t set;
  sigemptyset(&set);
  sigaddset(&set, SIGBUS);
  assert(pthread_sigmask(SIG_BLOCK, &set, NULL) == 0);
  FILE *file = tmpfile();
  assert(file);
  int fd = fileno(file);
  fdflags = fcntl(fd, F_GETFD);
  struct stat st;
  assert(fstat(fd, &st) == 0 && st.st_nlink == 0 && !(st.st_mode & 077));
  assert(fputs("ok", file) >= 0);
  rewind(file);
  assert(fgetc(file) == 'o');
  assert(fclose(file) == 0);
  assert(pthread_sigmask(SIG_BLOCK, NULL, &set) == 0 && sigismember(&set, SIGBUS));
  return NULL;
}

int main(void) {
  sigset_t set;
  sigemptyset(&set);
  assert(pthread_sigmask(SIG_SETMASK, &set, NULL) == 0);
  pthread_t thread;
  assert(pthread_create(&thread, NULL, worker, NULL) == 0);
  assert(pthread_join(thread, NULL) == 0);
  assert(pthread_sigmask(SIG_BLOCK, NULL, &set) == 0);
  if (sigismember(&set, SIGBUS)) {
    fprintf(stderr, "tmpfile on the worker blocked SIGBUS on the main thread\n");
    return 1;
  }
  assert(fdflags >= 0 && (fdflags & FD_CLOEXEC));
  assert(setenv("APKSIM_TMPFILE_DIR", "/dev/null/invalid", 1) == 0);
  assert(tmpfile() == NULL && errno == ENOTDIR);
  puts("tmpfile kept the signal masks separate");
  return 0;
}
