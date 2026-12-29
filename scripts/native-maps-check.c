// /proc/self/maps and smaps (native/devicepaths.c), what the test app's native code cannot check:
// - a private mapping of a file has its path, inode and offset after it was written to, split and forked, page by page;
//   where macOS no longer tells the offset it has no file, and never a wrong offset;
// - opens in a signal handler that interrupted malloc or a holder of devicepaths.c's lock. apksim does not run an app's
//   own handlers but for Go's (native.md "Signals"), so this is a program of its own, with that file in it.
//   native-maps-check FOLDER   (native-loader-check.sh)
#include "../native/devicepaths.c"
#include <signal.h>
#include <sys/wait.h>
#define PAGE 16384L

static int failed;
static const char *const FILES[] = {"/proc/self/maps", "/proc/self/smaps"};
static int file_fd;
static struct stat file_stat;

static void check(int ok, const char *what, const char *detail) {
  if (!ok) failed = 1;
  printf("%s %s%s%s\n", ok ? "ok   " : "FAIL ", what, detail[0] ? ": " : "", detail);
  fflush(stdout);
}

/** For each page from [at] on a letter in [got]: n for [ino]'s with the right offset, u for one without a file, X for a wrong one, ? for none. */
static void pages(const char *file, const char *at, int count, long offset, unsigned long ino, char *got) {
  memset(got, '?', (size_t)count);
  got[count] = 0;
  int fd = dp_open(file, O_RDONLY | O_CLOEXEC);
  FILE *f = fd < 0 ? NULL : fdopen(fd, "r");
  char line[2048];
  while (f && fgets(line, sizeof line, f)) {
    unsigned long lo, hi, off, inode;
    unsigned major, minor;
    char perms[8], path[1100] = "";
    if (sscanf(line, "%lx-%lx %7s %lx %x:%x %lu %1099[^\n]", &lo, &hi, perms, &off, &major, &minor, &inode, path) < 7) continue;
    for (int i = 0; i < count; i++) {
      unsigned long a = (unsigned long)at + (unsigned long)(PAGE * i);
      if (a < lo || a >= hi) continue;
      got[i] = !path[0] && !inode && !off ? 'u' : path[0] && inode == ino && off + (a - lo) == (unsigned long)(offset + PAGE * i) ? 'n' : 'X';
    }
  }
  if (f) fclose(f);
}
static const long OFFSET = PAGE * 5;
static void shape(const char *what, const char *at, const char *want) {
  for (int i = 0; i < 2; i++) {
    char got[65], detail[256] = "", name[128];
    pages(FILES[i], at, (int)strlen(want), OFFSET, file_stat.st_ino, got);
    snprintf(name, sizeof name, "%s, %s", FILES[i], what);
    if (strcmp(got, want)) snprintf(detail, sizeof detail, "%s, not %s", got, want);
    check(!detail[0], name, detail);
  }
}
static char *map_private(int count) {
  char *p = mmap(NULL, (size_t)(PAGE * count), PROT_READ | PROT_WRITE, MAP_PRIVATE, file_fd, OFFSET);
  if (p == MAP_FAILED) perror("mmap"), exit(2);
  return p;
}
static void private_writes(const char *folder) {
  char name[PATH_MAX];
  snprintf(name, sizeof name, "%s/private.bin", folder);
  file_fd = open(name, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (file_fd < 0 || ftruncate(file_fd, PAGE * 1000) || fstat(file_fd, &file_stat)) perror(name), exit(2);

  char *p = map_private(4);
  shape("not written to", p, "nnnn");
  p[PAGE] = 1;
  shape("a page written", p, "nnnn");
  mprotect(p + PAGE, PAGE, PROT_READ);
  shape("the written page split off", p, "nnnn");
  p = map_private(3);
  p[0] = 1;
  mprotect(p, PAGE, PROT_READ);
  shape("the first page written and split off", p, "nnn");
  p = map_private(4);
  p[0] = p[PAGE] = p[PAGE * 2] = 1;
  mprotect(p, PAGE, PROT_READ);
  mprotect(p + PAGE, PAGE, PROT_NONE);
  shape("only a later region tells", p, "nnnn");
  p = map_private(600);
  for (int i = 0; i < 599; i++) p[PAGE * i] = 1;
  shape("only the last of many pages tells", p, "nnnnnnnnnnnnnnnnnnnn");
  p = map_private(4);
  p[0] = 1;
  fflush(stdout);
  pid_t child = fork();
  if (!child) {
    alarm(20);
    failed = 0;
    p[PAGE] = 1;
    shape("written to in a forked child", p, "nnnn");
    _exit(failed);
  }
  int status = 1;
  waitpid(child, &status, 0);
  p[PAGE * 2] = 1;
  shape("written to after a fork", p, "nnnn");
  if (status) failed = 1;

  // What macOS cannot tell: no file, not a wrong one.
  p = map_private(3);
  for (int i = 0; i < 3; i++) p[PAGE * i] = 1;
  shape("all pages written", p, "uuu");
  p = map_private(4);
  mprotect(p + PAGE, PAGE, PROT_READ);
  p[0] = p[PAGE * 2] = 1;
  shape("split, then all of the first region written", p, "unnn");

  unlink(name);
  p = map_private(2);
  p[0] = 1;
  shape("a deleted file", p, "nn");
}

// Two private mappings in turns at one address, both written to, as the list is read.
static atomic_int stop;
static char *turns_at;
static int turns_fd;
static void *take_turns(void *unused) {
  (void)unused;
  while (!stop) {
    mmap(turns_at, PAGE * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, file_fd, OFFSET);
    turns_at[0] = 1;
    mmap(turns_at, PAGE * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, turns_fd, PAGE * 9);
    turns_at[0] = 1;
  }
  return NULL;
}
static void remapped(const char *folder) {
  char name[PATH_MAX], detail[96];
  struct stat other;
  snprintf(name, sizeof name, "%s/turns.bin", folder);
  turns_fd = open(name, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (turns_fd < 0 || ftruncate(turns_fd, PAGE * 20) || fstat(turns_fd, &other)) perror(name), exit(2);
  turns_at = map_private(2);
  pthread_t t;
  pthread_create(&t, NULL, take_turns, NULL);
  int wrong = 0, named = 0, reads = 1500;
  for (int i = 0; i < reads; i++) {
    char line[2048];
    int fd = dp_open(FILES[0], O_RDONLY | O_CLOEXEC);
    FILE *f = fdopen(fd, "r");
    while (f && fgets(line, sizeof line, f)) {
      unsigned long lo, hi, off, inode;
      if (sscanf(line, "%lx-%lx %*s %lx %*s %lu", &lo, &hi, &off, &inode) != 4 || (unsigned long)turns_at < lo || (unsigned long)turns_at >= hi || !inode) continue;
      off += (unsigned long)turns_at - lo;
      named++;
      wrong += inode == file_stat.st_ino ? off != (unsigned long)OFFSET : inode == other.st_ino ? off != (unsigned long)PAGE * 9 : 1;
    }
    if (f) fclose(f);
  }
  stop = 1;
  pthread_join(t, NULL);
  unlink(name);
  snprintf(detail, sizeof detail, "%d wrong of %d with a file, in %d reads", wrong, named, reads);
  check(!wrong && named, "two files mapped in turns at one address", detail);
}

static const char *volatile handler_file;
static atomic_int opened, bad, done;
static int interrupted;
static int look(void) {
  char text[256];
  int fd = dp_open(handler_file, O_RDONLY | O_CLOEXEC);
  ssize_t n = fd < 0 ? -1 : read(fd, text, sizeof text);
  if (fd >= 0) close(fd);
  return n > 32 && memchr(text, '-', 32);
}
static void on_signal(int signal) {
  (void)signal;
  int was = errno;
  if (!look()) bad++;
  opened++;
  errno = was;
}
static const char *const INTERRUPTED[] = {"malloc", "an open of /proc/self/status", "the naming of the app's folders", "another open of it"};
static void *be_interrupted(void *folder) {
  void *kept[64] = {0};
  char *names[2][OWN_MAX] = {{folder, "/tmp"}, {"/usr", "/etc"}};
  for (unsigned i = 0; !done; i++) {
    if (interrupted == 0) free(kept[i % 64]), kept[i % 64] = malloc(16 + i * 37 % 40000);
    if (interrupted == 1) close(dp_open("/proc/self/status", O_RDONLY | O_CLOEXEC));
    if (interrupted == 2) pthread_mutex_lock(&proc_lock), own_set(names[i & 1]), pthread_mutex_unlock(&proc_lock);
    if (interrupted == 3 && !look()) bad++;
  }
  for (int i = 0; i < 64; i++) free(kept[i]);
  return NULL;
}
static void handlers(char *folder) {
  struct sigaction act = {.sa_handler = on_signal, .sa_flags = SA_RESTART};
  sigaction(SIGUSR1, &act, NULL);
  for (interrupted = 0; interrupted < 4; interrupted++) {
    for (int i = 0; i < 2; i++) {
      char name[128], detail[64];
      int times = i ? 40 : 700;
      handler_file = FILES[i];
      opened = bad = done = 0;
      snprintf(name, sizeof name, "%s in a handler that interrupts %s", FILES[i], INTERRUPTED[interrupted]);
      pthread_t t;
      pthread_create(&t, NULL, be_interrupted, folder);
      for (int k = 0; k < times; k++) {
        int before = opened;
        pthread_kill(t, SIGUSR1);
        for (int waited = 0; opened == before; waited++) {
          if (waited == 50000) check(0, name, "no answer: its thread is stuck"), _exit(1);
          usleep(100);
        }
      }
      done = 1;
      pthread_join(t, NULL);
      snprintf(detail, sizeof detail, "%d opens, %d bad", (int)opened, (int)bad);
      check(!bad, name, detail);
    }
  }
}

int main(int argc, char **argv) {
  if (argc != 2 || !realpath(argv[1], proc_root)) return fprintf(stderr, "usage: native-maps-check FOLDER\n"), 2;
  char *folder = strdup(proc_root);
  strlcat(proc_root, "/proc-files", sizeof proc_root);
  proc_root_len = strlen(proc_root);
  proc_on = 1;
  private_writes(folder);
  remapped(folder);
  handlers(folder);
  DIR *d = opendir(proc_root);
  int left = 0;
  for (struct dirent *e; d && (e = readdir(d));) left += !strncmp(e->d_name, "open.", 5);
  check(d && !left, "no text's file is left", "");
  return failed;
}
