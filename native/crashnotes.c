// What a native crash's summary says besides the signal (apksim --crash-summary, docs/internals/host.md "Fatal signals"):
// - elf-missing: one line per library with imports nobody implements, "lib/ABI/NAME.so FUNCTION...", at its load.
// - elf-called: the last missing functions native code called, the last one first (a stub returns -1 and the library
//   goes on with it, so the crash that follows is often that call's).
// Both are in the process's scratch folder (APKSIM_SCRATCH, beside elf-modules), as the summary runs in a process of its
// own while the JVM dies. Nothing is written for a library that misses nothing.
// - first-frame: the app has drawn (EngineHint.java). Without it, and with a missing function called, the end of a native
//   crash names the other engine.
// - elf-gles: the line that says what to run when native code wanted OpenGL ES and this Mac has no library for it, or one
//   that does not load. The crash is then named after that and not another engine, drawn or not: most apps show a screen
//   before they open a native GL view.
// And on macOS the end of a library whose own Linux system call the loader did not rewrite (rawsyscalls.c: `svc #0` in
// its code; not one in code made at run time, nor another immediate): macOS answers with SIGSYS, which HotSpot does not
// handle, so the process ended with no line at all (issue 914). It still ends: the handler only says why.
#include "elfloader.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#ifdef __aarch64__
#define ENTRY "lib/arm64-v8a/"
#else
#define ENTRY "lib/x86_64/"
#endif

static int scratch(char *path, size_t n, const char *file) {
  const char *dir = getenv("APKSIM_SCRATCH");
  return dir && *dir && snprintf(path, n, "%s/%s", dir, file) < (int)n;
}

void crash_note_missing(const Module *m, const char *name) {
  char path[1100];
  if (!m->missing_count || !scratch(path, sizeof path, "elf-missing")) return;
  size_t len = strlen(name) + sizeof ENTRY + 2;
  for (int i = 0; i < m->missing_count; i++) len += strlen(m->missing_seen[i]) + 1;
  char *line = malloc(len);
  if (!line) return;
  size_t at = (size_t)snprintf(line, len, ENTRY "%s", name);
  for (int i = 0; i < m->missing_count; i++) at += (size_t)snprintf(line + at, len - at, " %s", m->missing_seen[i]);
  line[at++] = '\n';
  int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0600);
  if (fd >= 0) {
    (void)!write(fd, line, at);
    close(fd);
  }
  free(line);
}

// The last three different functions, the last one first. The file is mapped, as a library may go round between two of
// them in a loop: a call costs a copy in memory, and the pages outlive the process that crashes.
#define CALLED 3
#define CALLED_SIZE 1024
static const char *called[CALLED];
static char *called_file;
static pthread_mutex_t called_lock = PTHREAD_MUTEX_INITIALIZER;

static char *map_called(void) {
  static const char blank[CALLED_SIZE];
  char path[1100];
  if (!scratch(path, sizeof path, "elf-called")) return NULL;
  int fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) return NULL;
  // Written, not only extended: on a full disk this fails here, not with a SIGBUS at the copy.
  void *p = write(fd, blank, sizeof blank) == (ssize_t)sizeof blank
                ? mmap(NULL, CALLED_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0) : MAP_FAILED;
  close(fd);
  return p == MAP_FAILED ? NULL : p;
}

void crash_note_called(const char *name) {
  int saved = errno;
  pthread_mutex_lock(&called_lock);
  if (!called[0] || strcmp(called[0], name)) {
    if (!called[0]) called_file = map_called();
    int at = 0;
    while (at < CALLED - 1 && called[at] && strcmp(called[at], name)) at++;
    for (; at > 0; at--) called[at] = called[at - 1];
    called[0] = name;
    if (called_file) {
      char line[CALLED_SIZE];
      int n = 0;
      for (int i = 0; i < CALLED && called[i]; i++) {
        int more = snprintf(line + n, sizeof line - n, "%s%s", i ? " " : "", called[i]);
        if (more >= (int)sizeof line - n - 1) break;
        n += more;
      }
      line[n++] = '\n';  // the reader takes the first line: what an earlier, longer one left follows it
      memcpy(called_file, line, n);
    }
  }
  pthread_mutex_unlock(&called_lock);
  errno = saved;
}

static char drawn_path[1100];  // the first-frame file
static char gles_line[1700];
static _Atomic int gles_length;

// [problem]: nativegl_problem(). Called at a failed call, so only the first one does anything.
void crash_note_gles(const char *problem) {
  static _Atomic int noted;
  if (!problem[0] || atomic_exchange(&noted, 1)) return;
  int saved = errno;
  int n = snprintf(gles_line, sizeof gles_line, "[apksim] the app's native code draws with OpenGL ES%s\n", problem);
  if (n >= (int)sizeof gles_line) {
    n = sizeof gles_line - 1;
    gles_line[n - 1] = '\n';
  }
  atomic_store(&gles_length, n);
  char path[1100];
  int fd = scratch(path, sizeof path, "elf-gles") ? open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600) : -1;
  if (fd >= 0) {
    (void)!write(fd, gles_line, (size_t)n);
    close(fd);
  }
  errno = saved;
}

void crash_note_engine_install(void) {
  if (!scratch(drawn_path, sizeof drawn_path, "first-frame")) drawn_path[0] = 0;
}

// Only async-signal-safe calls. Not to stderr once a Go library has its pipe there: nobody may read that in time.
// The text is EngineHint.java's; droidsim runs on macOS arm64 and Linux x86_64.
void crash_note_engine(void) {
  int n = atomic_load(&gles_length);
  if (n) {
    (void)!write(bionic_log_fd(), gles_line, (size_t)n);
    return;
  }
#if defined(__APPLE__) || defined(__x86_64__)
  static const char hint[] = "[apksim] another engine may run this app: apksim --engine droidsim APP.apk (Google's Android "
      "CLI, which you install; docs/droidsim-engine.md)\n";
  if (called[0] && drawn_path[0] && access(drawn_path, F_OK)) (void)!write(bionic_log_fd(), hint, sizeof hint - 1);
#endif
}

#if defined(__APPLE__) && defined(__arm64__)
#include <mach/thread_status.h>
#include <sys/ucontext.h>

static char gaps_path[1100];  // KnownGaps.java's line for this run

static size_t put(char *b, size_t at, size_t n, const char *s) {
  while (*s && at < n) b[at++] = *s++;
  return at;
}

// Only async-signal-safe calls from here.
static void sigsys(int sig, siginfo_t *info, void *context) {
  (void)sig;
  (void)info;
  ucontext_t *uc = context;
  uintptr_t pc = (uintptr_t)arm_thread_state64_get_pc(uc->uc_mcontext->__ss) - 4;  // the svc: the pc is past it
  Module *m = elf_module_for((void *)pc);
  char line[1024];
  size_t at = put(line, 0, sizeof line, "[apksim] exit 134: native crash: SIGSYS");
  if (m) {
    const char *slash = strrchr(m->name, '/');
    at = put(line, at, sizeof line, " in " ENTRY);
    at = put(line, at, sizeof line, slash ? slash + 1 : m->name);
    at = put(line, at, sizeof line, "+0x");
    char hex[17];
    int d = 16;
    hex[d] = 0;
    uintptr_t off = pc - m->base;
    do hex[--d] = "0123456789abcdef"[off & 15]; while (off >>= 4);
    at = put(line, at, sizeof line, hex + d);
    if ((*(const uint32_t *)pc & 0xffe0001f) == 0xd4000001) {
      at = put(line, at, sizeof line, ": the library makes Linux system calls itself (svc), not through the C library. "
               "macOS refuses them, and apksim did not find this one when it loaded the library. "
               "https://apksim.dev/latest/limitations/");
    }
  }
  at = put(line, at, sizeof line - 1, "\n");
  (void)!write(2, line, at);
  int fd = gaps_path[0] ? open(gaps_path, O_RDONLY) : -1;
  if (fd >= 0) {
    ssize_t n;
    while ((n = read(fd, line, sizeof line)) > 0) (void)!write(2, line, (size_t)n);
    close(fd);
  }
  // Ends as every other native crash does, with abort's status: a signal's own (140) differs between a cold launch and
  // a warm one, whose client only sees its connection close.
  signal(SIGABRT, SIG_DFL);
  abort();
}

static void install(void) {
  struct sigaction sa;
  if (sigaction(SIGSYS, NULL, &sa) || (sa.sa_flags & SA_SIGINFO) || sa.sa_handler != SIG_DFL) return;
  if (!scratch(gaps_path, sizeof gaps_path, "known-gaps")) gaps_path[0] = 0;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = sigsys;
  sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
  sigemptyset(&sa.sa_mask);
  sigaction(SIGSYS, &sa, NULL);
}

void crash_notes_install(void) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, install);
}
#else
// Linux runs a library's own system calls; a seccomp filter that kills for one is the host's.
void crash_notes_install(void) {}
#endif
