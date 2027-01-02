// The runner's command line, launch sequence, control commands, exits and crash reports.
// Options, replies and exit statuses follow docs/internals/ios-protocol.md and docs/exit-statuses.md.
#include "host.h"
#include "archive.h"
#include "ios_encoder.h"
#include "ios_protocol.h"
#include "plugin.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <malloc.h>
#include <math.h>
#include <semaphore.h>
#include <signal.h>
#include <stdarg.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

extern void ios_image_diff(int argc, char **argv, char *reply, size_t cap);
extern void apx_dispatch_early_init(void), apx_libc_init(void);
extern int apx_is_drawing(void);

int apx_argc = 1;
char **apx_argv;

// ---- Log, gaps, parameters ----
static atomic_bool log_on = true;
void apx_log(const char *line) { if (atomic_load(&log_on)) fprintf(stderr, "[app] %s\n", line); }

static pthread_mutex_t gap_lock = PTHREAD_MUTEX_INITIALIZER;
static char **gaps;
static size_t ngaps;
static long gap_uses;
static char last_gap[512];
long apx_gap_uses(char *last, size_t cap) {
  pthread_mutex_lock(&gap_lock);
  long n = gap_uses;
  if (cap) snprintf(last, cap, "%s", last_gap);
  pthread_mutex_unlock(&gap_lock);
  return n;
}
void apx_gap(const char *what) {
  pthread_mutex_lock(&gap_lock);
  gap_uses++;
  snprintf(last_gap, sizeof last_gap, "%s", what);
  size_t i = 0;
  while (i < ngaps && strcmp(gaps[i], what)) i++;
  if (i == ngaps) {
    gaps = realloc(gaps, sizeof *gaps * (ngaps + 1));
    gaps[ngaps++] = strdup(what);
    fprintf(stderr, "[apksim] gap: %s\n", what);
  }
  pthread_mutex_unlock(&gap_lock);
}
char *apx_gaps_text(void) {
  char *out;
  size_t n;
  FILE *f = open_memstream(&out, &n);
  pthread_mutex_lock(&gap_lock);
  for (size_t i = 0; i < ngaps; i++) fprintf(f, "%s%s", i ? "\n" : "", gaps[i]);
  if (!ngaps) fputs("none", f);
  pthread_mutex_unlock(&gap_lock);
  fclose(f);
  return out;
}

static char *say(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  char *s = NULL;
  if (vasprintf(&s, fmt, ap) < 0) s = NULL;
  va_end(ap);
  return s;
}

static atomic_long counts[APX_COUNT_KINDS];
void apx_count(int what) { atomic_fetch_add_explicit(&counts[what], 1, memory_order_relaxed); }
static char *counts_text(void) {
  static const char *const names[] = {
#define NAME(name) #name,
      APX_COUNTS(NAME)
#undef NAME
  };
  char *out;
  size_t n;
  FILE *f = open_memstream(&out, &n);
  for (int i = 0; i < APX_COUNT_KINDS; i++) fprintf(f, "%s%s=%ld", i ? " " : "", names[i], atomic_load(&counts[i]));
  fclose(f);
  return out;
}

static struct { char *key, *value; } params[64];
static pthread_mutex_t param_lock = PTHREAD_MUTEX_INITIALIZER;
const char *apx_param(const char *key) {
  const char *v = NULL;
  pthread_mutex_lock(&param_lock);
  for (int i = 0; i < 64 && params[i].key && !v; i++) if (!strcmp(params[i].key, key)) v = params[i].value;
  pthread_mutex_unlock(&param_lock);
  return v;
}
void apx_set_param(const char *key, const char *value) {
  pthread_mutex_lock(&param_lock);
  int i = 0;
  while (i < 63 && params[i].key && strcmp(params[i].key, key)) i++;
  if (!params[i].key) params[i].key = strdup(key);
  params[i].value = value ? strdup(value) : NULL;  // the old value may still be in use: a few bytes per change
  pthread_mutex_unlock(&param_lock);
}

// ---- `restart`: the process replaces itself, with the same data, device and connections ----
// $APKSIM_RESUME is the descriptor of a file with one "KEY TEXT" line per thing to keep, then what
// apksim_server_handover() wrote.
static char **first_environ;  // as it was given to us: main changes HOME, TMPDIR and TZ
static char **first_argv;
static int data_lock = -1;
static int channel = -1;  // to the tests, of an app under test
static double deadline;  // --timeout
static char *resumed, *resumed_server;

static void quote(FILE *f, const char *key, const char *text) {
  fprintf(f, "%s ", key);
  for (; *text; text++) if (*text == '\n') fputs("\\n", f); else if (*text == '\\') fputs("\\\\", f); else fputc(*text, f);
  fputc('\n', f);
}
// Calls fn for every line; without fn, returns the first text of that key.
static char *resume_each(const char *key, void (*fn)(const char *text)) {
  size_t n = strlen(key);
  for (const char *p = resumed; p && *p; p = strchr(p, '\n') + 1) {
    if (strncmp(p, key, n) || p[n] != ' ') continue;
    char *text = malloc(strcspn(p, "\n")), *w = text;
    for (const char *r = p + n + 1; *r != '\n'; r++) *w++ = *r != '\\' ? *r : *++r == 'n' ? '\n' : *r;
    *w = 0;
    if (!fn) return text;
    fn(text);
    free(text);
  }
  return NULL;
}
static void resume_param(const char *text) {  // "KEY" was taken away, "KEY=VALUE" is what it has now
  const char *eq = strchr(text, '=');
  char key[64];
  snprintf(key, sizeof key, "%.*s", (int)(eq ? eq - text : (long)strlen(text)), text);
  apx_set_param(key, eq ? eq + 1 : NULL);
}
static void resume_gap(const char *text) {
  gaps = realloc(gaps, sizeof *gaps * (ngaps + 1));
  gaps[ngaps++] = strdup(text);
}
static void read_resume(void) {
  const char *name = getenv("APKSIM_RESUME");
  if (!name) return;
  int fd = atoi(name);
  off_t size = lseek(fd, 0, SEEK_END);
  resumed = calloc(1, (size_t)(size > 0 ? size : 0) + 1);
  if (size <= 0 || pread(fd, resumed, (size_t)size, 0) != size) { fputs("apksim-ios-linux: cannot restart: no saved state\n", stderr); _exit(1); }
  close(fd);
  unsetenv("APKSIM_RESUME");
  char *server_part = strstr(resumed, "\nlisten ");
  if (server_part) { resumed_server = strdup(server_part + 1); server_part[1] = 0; }
}

// ---- Exits and crashes ----
static ApksimServer *server;
static atomic_bool exiting, test_command;
static __thread bool reporting;
static double started;

// However stuck the process is, it ends: this many seconds from now at the latest, and with the results of its tests.
static int end_code;
static void end_now(int sig) {
  (void)sig;
  apx_report_write("it hung while it ended");
  _exit(end_code);
}
static void end_within(unsigned seconds, int code) {
  if (!end_code) end_code = code;  // the first thing that went wrong
  struct sigaction a = {.sa_handler = end_now, .sa_flags = SA_ONSTACK};
  sigaction(SIGALRM, &a, NULL);
  sigset_t alarms;
  sigemptyset(&alarms);
  sigaddset(&alarms, SIGALRM);
  pthread_sigmask(SIG_UNBLOCK, &alarms, NULL);
  alarm(seconds);
}
static int in_test(int code) { return !code && (atomic_load(&test_command) || apx_report_running()) ? 1 : code; }
// exit(): the app's own handlers get a minute, and its streams what finish() has for everything. A thread that reads from one keeps its lock.
void apx_exit_begins(int code) {
  end_within(60, in_test(code));
  apx_exit_handlers();
  end_within(10, in_test(code));
  fflush(NULL);
}
// Every way out: the exit line, the gaps, then the process ends. The app's own exit handlers have run if it called exit or
// its main returned, and not after `quit`, a signal, a crash or --timeout: iOS kills an app too.
static void finish(int code, const char *why) {
  code = in_test(code);
  end_within(10, code);
  if (atomic_exchange(&exiting, true)) {  // another thread is at it
    if (reporting) { apx_report_write(why); _exit(code); }
    for (;;) pause();
  }
  fprintf(stderr, "[apksim] exit %d: %s\n", code, why);
  if (!pthread_mutex_trylock(&gap_lock)) {
    if (ngaps) {
      fputs("[apksim] known gaps in this run: ", stderr);
      for (size_t i = 0; i < ngaps; i++) fprintf(stderr, "%s%s", i ? ", " : "", gaps[i]);
      fputs("\n", stderr);
    }
    pthread_mutex_unlock(&gap_lock);
  }
  apx_report_write(why);
  fflush(NULL);  // waits for whoever has a stream's lock
  if (server && code != 134) apksim_server_destroy(server);  // removes the discovery files; bounded
  _exit(code);
}
// Reads memory that may not be mapped: the kernel refuses to copy a bad address into a pipe.
static bool peek(uint64_t addr, void *out, size_t n) {
  int p[2];
  if (pipe2(p, O_CLOEXEC | O_NONBLOCK)) return false;
  bool ok = write(p[1], (void *)addr, n) == (ssize_t)n && read(p[0], out, n) == (ssize_t)n;
  close(p[0]);
  close(p[1]);
  return ok;
}
// The first 64 frames, and after them the outermost 32: they say what began a recursion that ran out of stack.
static void backtrace_from(uint64_t fp, int depth) {
  enum { SHOWN = 64, OUTER = 32 };
  static uint64_t outer[OUTER];  // one report at a time, and there may be little stack
  uint64_t f[2], context = 0;
  char s[512];
  for (; depth < 1000000 && fp && !(fp & 15) && peek(fp, f, sizeof f) && f[1]; depth++) {
    // The frame of an asynchronous Swift function: the context of its call lies below, and who called it is not on the stack.
    if (f[0] >> 60 == 1 && !context && !peek(fp - 8, &context, 8)) context = 0;
    f[0] &= ~(1ull << 60);
    if (depth < SHOWN) {
      apx_symbolize((void *)(f[1] - 4), s, sizeof s);
      fprintf(stderr, "  #%d %s\n", depth, s);
    } else {
      outer[depth % OUTER] = f[1];
    }
    if (f[0] <= fp) { depth++; break; }
    fp = f[0];
  }
  int first = depth - OUTER > SHOWN ? depth - OUTER : SHOWN;
  if (first > SHOWN && depth > SHOWN) fprintf(stderr, "  ... %d more\n", first - SHOWN);
  for (int i = first; i < depth; i++) {
    apx_symbolize((void *)(outer[i % OUTER] - 4), s, sizeof s);
    fprintf(stderr, "  #%d %s\n", i, s);
  }
  for (int i = 0; i < 64 && context && !(context & 7) && peek(context, f, sizeof f) && f[1]; i++, context = f[0]) {
    apx_symbolize((void *)f[1], s, sizeof s);
    fprintf(stderr, "  %s %s\n", i ? "           " : "awaited by:", s);
  }
}
void apx_fail(int code, const char *fmt, ...) {
  char why[2048];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(why, sizeof why, fmt, ap);
  va_end(ap);
  if (code == 134 && !reporting) {
    reporting = true;
    end_within(60, code);  // the report takes its time under emulation
    fprintf(stderr, "[apksim] fatal: %s\n", why);
    backtrace_from((uint64_t)__builtin_frame_address(0), 0);
  }
  finish(code, why);
  _exit(code);
}
void apx_exit(int code, const char *why) { finish(code, why ? why : "the app ended"); }
static const char *_Atomic abort_message;
void apx_crash_message(const char *why) { abort_message = why; }
// What a library left for the crash report, as Swift's runtime does before it stops: {version, message, ...} in its own section.
static bool crash_info(char *why, size_t cap) {
  for (int i = 0; i < apx_image_count; i++) {
    unsigned long size;
    uint64_t *at = apx_image_section(apx_images[i], "__DATA", "__crash_info", &size), info[2];
    size_t n = 0;
    if (!at || size < sizeof info || !peek((uint64_t)at, info, sizeof info) || !info[1]) continue;
    while (n + 1 < cap && peek(info[1] + n, why + n, 1) && why[n]) n++;
    why[n] = 0;
    while (n && why[n - 1] == '\n') why[--n] = 0;
    if (n) return true;
  }
  return false;
}
// Swift ends when it reads the name of a type whose descriptor is not here, and says where the pointer is and what symbol is near.
static void name_absent(char *why, size_t cap) {
  const char *at = strstr(why, "pointer at 0x");
  const char *name = at && strstr(at, "missing weak symbol") ? apx_absent_at((void *)strtoull(at + 11, NULL, 16)) : NULL;
  if (!name) return;
  char *said = apx_swift_name(name), *what = strstr(said, " for ");  // "nominal type descriptor for X"
  snprintf(why, cap, "the app used %s, which the Linux runner does not have", what ? what + 5 : said);
}
static void on_crash(int sig, siginfo_t *info, void *context) {
  mcontext_t *at_call = &((ucontext_t *)context)->uc_mcontext;
  const char *called = sig == SIGSEGV || sig == SIGBUS ? apx_constant_called((void *)at_call->pc) : NULL;
  if (called) {  // as any other function that is missing (thunks.c): it does nothing and gives 0
    apx_missing_called(called);
    at_call->regs[0] = at_call->regs[1] = 0;
    at_call->pc = at_call->regs[30];
    return;
  }
  if (reporting) { apx_report_write("a crash, and another in the report of it"); _exit(134); }
  reporting = true;
  end_within(60, 134);
  const ucontext_t *u = context;
  const mcontext_t *m = &u->uc_mcontext;
  char at[512], why[2048];
  apx_symbolize((void *)m->pc, at, sizeof at);
  bool overflow = sig == SIGSEGV && llabs((int64_t)((uint64_t)info->si_addr - m->sp)) < 65536 && (uint64_t)info->si_addr > 4096;
  if (sig == SIGABRT && abort_message) snprintf(why, sizeof why, "%s", abort_message);
  else if (sig == SIGSEGV && apx_missing_at(info->si_addr))
    snprintf(why, sizeof why, "the app used %s, which the Linux runner does not have, in %s", apx_swift_name(apx_missing_at(info->si_addr)), at);
  else if ((sig == SIGTRAP || sig == SIGABRT || sig == SIGILL) && crash_info(why, sizeof why)) name_absent(why, sizeof why);
  else snprintf(why, sizeof why, "native crash: %s%s%s in %s", overflow ? "stack overflow (" : "", strsignal(sig), overflow ? ")" : "", at);
  fprintf(stderr, "[apksim] fatal: %s (address %p)\n  #0 %s\n", why, info->si_addr, at);
  char lr[512];
  apx_symbolize((void *)(m->regs[30] - 4), lr, sizeof lr);
  fprintf(stderr, "  lr %s\n", lr);
  backtrace_from(m->regs[29], 1);
  for (int i = 0; i < 31; i++) fprintf(stderr, "%s x%d=%llx", i % 8 ? "" : i ? "\n " : " ", i, (unsigned long long)m->regs[i]);
  fprintf(stderr, " sp=%llx pc=%llx\n", (unsigned long long)m->sp, (unsigned long long)m->pc);
  finish(134, why);
  _exit(134);
}
// ---- What the main thread is doing, when it does not answer ----
static pthread_t main_thread;
static sem_t main_reported;
static _Atomic bool main_idle;
static void on_where(int sig, siginfo_t *info, void *context) {
  (void)sig; (void)info;
  int saved = errno;
  const mcontext_t *m = &((const ucontext_t *)context)->uc_mcontext;
  char s[512];
  uint64_t f[2], fp = m->regs[29];
  bool idle = false;
  for (int i = 0; i < 4 && !idle && fp && peek(fp, f, sizeof f); i++, fp = f[0]) {  // waiting in the loop itself?
    apx_symbolize((void *)(f[1] - 4), s, sizeof s);
    idle = strstr(s, "`apx_run_loop_since ") != NULL;
  }
  if (!idle) {
    apx_symbolize((void *)m->pc, s, sizeof s);
    fprintf(stderr, "[apksim] the main thread is busy at:\n  #0 %s\n", s);
    backtrace_from(m->regs[29], 1);
  }
  main_idle = idle;
  sem_post(&main_reported);
  errno = saved;
}
// Prints the main thread's stack if it is busy, from another thread. False when it is idle.
static bool report_main_thread(void) {
  static pthread_mutex_t one = PTHREAD_MUTEX_INITIALIZER;
  if (reporting || pthread_equal(pthread_self(), main_thread)) return false;
  pthread_mutex_lock(&one);
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  t.tv_sec += 3;
  bool busy = !pthread_kill(main_thread, SIGUSR2) && !sem_timedwait(&main_reported, &t) && !main_idle;
  pthread_mutex_unlock(&one);
  return busy;
}

void apx_install_crash_handler(void) {
  struct sigaction a = {.sa_sigaction = on_crash, .sa_flags = SA_SIGINFO | SA_ONSTACK};
  int sigs[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP};
  for (size_t i = 0; i < sizeof sigs / sizeof *sigs; i++) sigaction(sigs[i], &a, NULL);
  signal(SIGPIPE, SIG_IGN);
  main_thread = pthread_self();
  sem_init(&main_reported, 0, 0);
  struct sigaction w = {.sa_sigaction = on_where, .sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESTART};
  sigaddset(&w.sa_mask, SIGRTMIN);  // system.c's, which take the stack in use for a handler's
  sigaddset(&w.sa_mask, SIGRTMIN + 1);
  sigaction(SIGUSR2, &w, NULL);
}
// ---- `profile start [MS]`, `profile stop FILE`: where the main thread is, every few milliseconds ----
// FILE gets a line for each stack, the outermost function first: "a;b;c COUNT", as flame graph tools read it. A function of the app's is
// only "app": what the runner does for an app is the question here.
enum { SAMPLE_DEPTH = 200, SAMPLE_WORDS = 16 << 20 };
static uint64_t *samples;  // the number of addresses, then these
static atomic_size_t sample_words;
static atomic_bool sampling;
static uint64_t stack_end;
static void on_sample(int sig, siginfo_t *info, void *context) {
  (void)sig; (void)info;
  const mcontext_t *m = &((const ucontext_t *)context)->uc_mcontext;
  size_t at = atomic_load(&sample_words);
  if (!atomic_load(&sampling) || at + SAMPLE_DEPTH + 1 > SAMPLE_WORDS) return;
  uint64_t *s = samples + at, n = 0, fp = m->regs[29], low = m->sp;
  s[++n] = m->pc + 4;
  while (n < SAMPLE_DEPTH && fp >= low && fp + 16 <= stack_end && !(fp & 15)) {
    const uint64_t *f = (const uint64_t *)fp;
    if (!f[1]) break;
    s[++n] = f[1];
    low = fp + 16;
    fp = f[0] & ~(1ull << 60);
  }
  s[0] = n;
  atomic_store(&sample_words, at + n + 1);
}
static void *sample_thread(void *arg) {
  useconds_t pause_us = (useconds_t)(intptr_t)arg;
  while (atomic_load(&sampling)) { pthread_kill(main_thread, SIGPROF); usleep(pause_us); }
  return NULL;
}
static int by_address(const void *a, const void *b) {
  uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
  return x < y ? -1 : x > y;
}
static int by_stack(const void *a, const void *b) {
  const uint64_t *x = *(uint64_t *const *)a, *y = *(uint64_t *const *)b;
  return x[0] != y[0] ? (x[0] < y[0] ? -1 : 1) : memcmp(x, y, (x[0] + 1) * 8);
}
static char *function_at(uint64_t back) {
  const void *pc = (void *)(back - 4);
  const char *name;
  const uint8_t *start;
  ApxImage *img = apx_image_at(pc, &name, &start);
  if (img && img->is_app) return strdup("app");
  char s[4096];
  apx_symbolize(pc, s, sizeof s);
  char *plus = img && name ? strrchr(s, '+') : NULL;
  if (plus > s) plus[-1] = 0;
  for (char *p = s; *p; p++) if (*p == ';' || *p == ' ') *p = '_';
  return strdup(s);
}
static char *write_samples(const char *path) {
  FILE *f = fopen(path, "w");
  if (!f) return say("error: cannot write %s: %s", path, strerror(errno));
  size_t words = atomic_load(&sample_words), count = 0, n = 0, different = 0;
  uint64_t *all = malloc((words + 1) * sizeof *all), **stacks = malloc((words + 1) * sizeof *stacks);
  for (size_t at = 0; at < words; at += samples[at] + 1) {
    stacks[count++] = samples + at;
    for (uint64_t i = 1; i <= samples[at]; i++) all[n++] = samples[at + i];
  }
  qsort(all, n, sizeof *all, by_address);
  for (size_t i = 0; i < n; i++) if (!i || all[i] != all[i - 1]) all[different++] = all[i];
  char **names = calloc(different + 1, sizeof *names);
  for (size_t i = 0; i < different; i++) names[i] = function_at(all[i]);
  qsort(stacks, count, sizeof *stacks, by_stack);
  for (size_t i = 0, same = 1; i < count; i++, same++) {
    if (i + 1 < count && !by_stack(&stacks[i], &stacks[i + 1])) continue;
    for (uint64_t k = stacks[i][0]; k; k--)
      fprintf(f, "%s%c", names[(uint64_t *)bsearch(&stacks[i][k], all, different, sizeof *all, by_address) - all], k > 1 ? ';' : ' ');
    fprintf(f, "%zu\n", same);
    same = 0;
  }
  for (size_t i = 0; i < different; i++) free(names[i]);
  free(names), free(stacks), free(all);
  fclose(f);
  return say("ok %zu samples", count);
}
static char *profile(int argc, char **argv) {
  static pthread_t thread;
  if (argc > 1 && !strcmp(argv[1], "start") && !atomic_load(&sampling)) {
    int ms = argc > 2 ? atoi(argv[2]) : 10;
    if (ms < 1 || ms > 1000) return strdup("error: usage: profile start [1..1000]");
    if (!samples) {
      samples = mmap(NULL, SAMPLE_WORDS * sizeof *samples, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
      if (samples == MAP_FAILED) { samples = NULL; return strdup("error: no memory"); }
      pthread_attr_t a;
      void *low;
      size_t size;
      if (pthread_getattr_np(main_thread, &a) || pthread_attr_getstack(&a, &low, &size)) return strdup("error: the main thread's stack is not known");
      pthread_attr_destroy(&a);
      stack_end = (uint64_t)low + size;
      struct sigaction s = {.sa_sigaction = on_sample, .sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESTART};
      sigaction(SIGPROF, &s, NULL);
    }
    atomic_store(&sample_words, 0);
    atomic_store(&sampling, true);
    pthread_create(&thread, NULL, sample_thread, (void *)(intptr_t)(ms * 1000));
    return strdup("ok");
  }
  if (argc > 2 && !strcmp(argv[1], "stop") && atomic_load(&sampling)) {
    atomic_store(&sampling, false);
    pthread_join(thread, NULL);
    return write_samples(argv[2]);
  }
  return strdup("error: usage: profile start [MS], then profile stop FILE");
}

static sigset_t end_signals;
static void *signal_thread(void *arg) {  // Ctrl-C, SIGTERM: taken here, so that no handler runs on the app's stack
  (void)arg;
  int sig = 0;
  sigwait(&end_signals, &sig);
  if (sig != SIGINT) report_main_thread();
  finish(128 + sig, sig == SIGINT ? "interrupted" : "terminated");
  return NULL;
}
static void *timeout_thread(void *arg) {
  double seconds = fmax(deadline - apx_now(), 0);
  struct timespec t = {(time_t)seconds, (long)((seconds - floor(seconds)) * 1e9)};
  while (nanosleep(&t, &t)) {}
  end_within(60, 124);
  char why[64];
  snprintf(why, sizeof why, "--timeout %g reached%s", *(double *)arg, report_main_thread() ? " with the main thread busy" : "");
  finish(124, why);
  return NULL;
}

// ---- Frames ----
static ApxUI ui;
static bool have_ui;
void apx_ui_register(const ApxUI *u) { ui = *u; have_ui = true; }
static uint8_t *frame;
static int frame_w, frame_h, frame_stride;
static long frames;
static const char *shot_path;
static bool exit_after_first;
static double max_fps = 60, frame_cost;
enum { FRAME_HIST_CAP = 256 };
static double frame_ms_ring[FRAME_HIST_CAP];
static int frame_ms_count, frame_ms_head;
static double frame_trace_limit = -1;
static ApxTimer *ticker;
static bool streaming;
static bool current;  // `frame` is what the screen shows, but for what `needs_render` tells

static int cmp_double(const void *a, const void *b) {
  double x = *(const double *)a, y = *(const double *)b;
  return (x > y) - (x < y);
}
static void frame_stats(double *p50, double *p95, double *mx, double *mean) {
  int n = frame_ms_count < FRAME_HIST_CAP ? frame_ms_count : FRAME_HIST_CAP;
  if (!n) { *p50 = *p95 = *mx = *mean = 0; return; }
  double tmp[FRAME_HIST_CAP], sum = 0;
  for (int i = 0; i < n; i++) { tmp[i] = frame_ms_ring[i]; sum += tmp[i]; }
  qsort(tmp, (size_t)n, sizeof *tmp, cmp_double);
  *p50 = tmp[n / 2];
  *p95 = tmp[(int)((n - 1) * 0.95)];
  *mx = tmp[n - 1];
  *mean = sum / n;
}

static bool patient;
double apx_render_patience(void) { return patient ? 10 : 0; }

static bool draw(void) {
  int w = 0, h = 0;
  double scale = 0;
  if (!have_ui) return false;
  ui.screen_size(&w, &h, &scale);
  if (w <= 0 || h <= 0) return false;
  if (w != frame_w || h != frame_h) {
    free(frame);
    frame_w = w;
    frame_h = h;
    frame_stride = w * 4;
    frame = malloc((size_t)frame_stride * (size_t)h);
  }
  double t = apx_now();
  ui.render(frame, w, h, frame_stride);
  frame_cost = apx_now() - t;
  double ms = frame_cost * 1000.0;
  frame_ms_ring[frame_ms_head] = ms;
  frame_ms_head = (frame_ms_head + 1) % FRAME_HIST_CAP;
  if (frame_ms_count < FRAME_HIST_CAP) frame_ms_count++;
  if (frame_trace_limit < 0) {
    const char *env = getenv("APKSIM_FRAME_TRACE");
    frame_trace_limit = env && *env ? atof(env) : 0;
  }
  if (frame_trace_limit > 0 && ms >= frame_trace_limit)
    fprintf(stderr, "[apksim] slow frame #%ld %.1f ms (blurs=%ld displays=%ld texts=%ld)\n",
            frames + 1, ms, atomic_load(&counts[APX_COUNT_blurs]),
            atomic_load(&counts[APX_COUNT_displays]), atomic_load(&counts[APX_COUNT_texts]));
  current = true;
  apx_count(APX_COUNT_frames);
  if (!frames++) fprintf(stderr, "[apksim] first frame %.0f ms\n", (apx_now() - started) * 1000);
  return true;
}
static void push(void) { apksim_server_push_frame(server, frame, frame_w, frame_h, frame_stride, true); }
static void tick(void *ctx) {
  (void)ctx;
  if (!have_ui) return;
  if ((ui.needs_render() || (streaming && !current)) && draw() && streaming) push();
  if (streaming || !frames || exit_after_first || shot_path) return;
  apx_timer_stop(ticker);  // nobody watches: draw again when somebody asks
  ticker = NULL;
}
static void start_ticking(void *ctx) { (void)ctx; if (!ticker) ticker = apx_timer_start(apx_now(), 1 / max_fps, tick, NULL); }
static void stream_changed(void *ctx) { streaming = ctx != NULL; if (streaming) start_ticking(NULL); }
static void on_stream_active(void *ctx, bool active) { (void)ctx; apx_main_async(stream_changed, active ? (void *)1 : NULL); }
static void redraw(void *ctx) { (void)ctx; if (draw()) push(); }
static void request_redraw(void *ctx) { (void)ctx; apx_main_async(redraw, NULL); }

// ---- Commands: run on the main thread for a connection's thread ----
typedef struct {
  atomic_int refs;
  pthread_mutex_t lock;
  pthread_cond_t cond;
  bool begun, done, given_up;
  char *raw, *words;
  int argc;
  char *argv[64];
  char *(*fn)(char *raw, int argc, char **argv);
  char *reply;
} Call;
static void call_drop(Call *c) {
  if (atomic_fetch_sub(&c->refs, 1) != 1) return;
  free(c->raw); free(c->words); free(c->reply);
  free(c);
}
static void call_run(void *p) {
  Call *c = p;
  pthread_mutex_lock(&c->lock);
  bool nobody = c->given_up;  // who asked was told that it did not happen, and may have asked again
  c->begun = true;
  pthread_mutex_unlock(&c->lock);
  if (nobody) { call_drop(c); return; }
  char *r = c->fn(c->raw, c->argc, c->argv);
  pthread_mutex_lock(&c->lock);
  c->reply = r;
  c->done = true;
  pthread_cond_signal(&c->cond);
  pthread_mutex_unlock(&c->lock);
  call_drop(c);
}
// How long a command may take: less than the 30 s that scripts/drive.py waits, which would then learn nothing. The tests, on slow machines, have more.
static double patience(void) {
  const char *s = getenv("APKSIM_COMMAND_SECONDS");
  double seconds = s ? atof(s) : 0;
  return seconds > 0 ? seconds : 25;
}
// Runs fn on the main thread and waits. A main thread that hangs gives an error reply, not a hung connection.
static char *on_main(char *(*fn)(char *, int, char **), const char *raw, int argc, char **argv, double seconds) {
  Call *c = calloc(1, sizeof *c);
  c->refs = 2;
  pthread_mutex_init(&c->lock, NULL);
  pthread_cond_init(&c->cond, NULL);
  c->fn = fn;
  c->raw = strdup(raw);
  size_t n = 1;
  for (int i = 0; i < argc; i++) n += strlen(argv[i]) + 1;
  char *w = c->words = malloc(n);
  for (; c->argc < argc && c->argc < 63; c->argc++) { c->argv[c->argc] = w; w = stpcpy(w, argv[c->argc]) + 1; }
  apx_main_async(call_run, c);
  double end = apx_now() + seconds;
  pthread_mutex_lock(&c->lock);
  while (!c->done && !atomic_load(&exiting) && apx_now() < end) {  // in slices, to notice an app that ends meanwhile
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    if ((t.tv_nsec += 100000000) >= 1000000000) { t.tv_sec++; t.tv_nsec -= 1000000000; }
    pthread_cond_timedwait(&c->cond, &c->lock, &t);
  }
  char *reply = c->done ? c->reply : atomic_load(&exiting) ? strdup("error: the app has ended")
                             : say("error: the main thread did not answer for %.0f s, where it is busy is in the log%s", seconds,
                                   c->begun ? "; it is still at this command" : "");
  c->given_up = !c->done;
  if (c->done) c->reply = NULL;
  bool late = !c->done && !atomic_load(&exiting);
  pthread_mutex_unlock(&c->lock);
  if (late) report_main_thread();
  call_drop(c);
  return reply;
}

static char *cmd_ui(char *raw, int argc, char **argv) {
  char *r = have_ui ? ui.command(raw, argc, argv) : NULL;
  return r ? r : say("unknown command: %s", argv[0]);
}
static char *cmd_display(char *raw, int argc, char **argv) {
  (void)raw; (void)argc; (void)argv;
  int w = 0, h = 0;
  double scale = 1;
  if (have_ui) ui.screen_size(&w, &h, &scale);
  return say("%dx%d @%gx", w, h, scale);
}
static long proc_kb(const char *file, const char *key) {
  char line[256];
  long v = 0;
  FILE *f = fopen(file, "r");
  while (f && fgets(line, sizeof line, f)) if (!strncmp(line, key, strlen(key))) { v = atol(line + strlen(key)); break; }
  if (f) fclose(f);
  return v;
}
static char *cmd_stats(char *raw, int argc, char **argv) {
  (void)raw; (void)argc; (void)argv;
  int w = 0, h = 0;
  double scale = 1;
  if (have_ui) ui.screen_size(&w, &h, &scale);
  struct timespec cpu;
  clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &cpu);
  double p50, p95, mx, mean;
  frame_stats(&p50, &p95, &mx, &mean);
  return say("frames=%ld heapUsedMb=%zu footprintMb=%ld cpuMs=%ld renderMs=%.1f p50Ms=%.1f p95Ms=%.1f maxMs=%.1f pid=%d data=%s width=%d height=%d platform=ios backend=linux bundleId=%s",
             frames, mallinfo2().uordblks >> 20, proc_kb("/proc/self/smaps_rollup", "Pss_Anon:") / 1024,
             cpu.tv_sec * 1000 + cpu.tv_nsec / 1000000, frame_cost * 1000, p50, p95, mx, getpid(), apx_param("dataDir"), w, h, apx_param("bundleId"));
}
static char *cmd_frametimes(char *raw, int argc, char **argv) {
  (void)raw;
  if (argc > 1 && !strcmp(argv[1], "reset")) {
    frame_ms_count = frame_ms_head = 0;
    return strdup("ok");
  }
  double p50, p95, mx, mean;
  frame_stats(&p50, &p95, &mx, &mean);
  double fps = mean > 0 ? 1000.0 / mean : 0;
  return say("count=%d p50Ms=%.2f p95Ms=%.2f maxMs=%.2f meanMs=%.2f fps=%.1f",
             frame_ms_count, p50, p95, mx, mean, fps);
}
// What `frame` shows is still right: a screen that nobody touched is not painted again for each picture of it.
static bool still(void) {
  int w = 0, h = 0;
  double scale = 0;
  if (!have_ui || !current) return false;
  ui.commit();
  ui.screen_size(&w, &h, &scale);
  return w == frame_w && h == frame_h && !ui.needs_render() && !ui.busy() && !ui.late();
}
static char *shoot(const char *path) {
  bool shows = still();
  patient = true;
  if (!shows) shows = draw();
  patient = false;
  if (!shows) return say("error: the app has no window yet");
  if (!apksim_write_png_file(path, frame, frame_w, frame_h, frame_stride, true, true)) return say("error: cannot write %s: %s", path, strerror(errno));
  return strdup("ok");
}
static const char *rest(const char *raw) {  // what follows the first word, spaces and all: a path can have some
  raw += strcspn(raw, " \t");
  return raw + strspn(raw, " \t");
}
static char *cmd_shot(char *raw, int argc, char **argv) {
  const char *path = rest(raw);
  if (argc > 1 && (!strcmp(argv[1], "--display") || !strcmp(argv[1], "--skin"))) path = rest(path);
  return *path ? shoot(path) : strdup("error: usage: shot FILE.png");
}
static char *first_shot(char *raw, int argc, char **argv) {  // --shot: all of raw is the path
  (void)argc; (void)argv;
  return shoot(raw);
}
static char *cmd_clock(char *raw, int argc, char **argv) { (void)raw; return apx_clock_command(argc, argv); }
static double probe_horizon, probe_drawing;  // probe_drawing: until when graphics work counts
static const char probe_queued[] = "work is queued on the main thread";
static const char probe_repeat[] = "identical frames with work queued on the main thread";
static char *probe(char *raw, int argc, char **argv) {  // "" quiet, otherwise what is going on
  (void)raw; (void)argc; (void)argv;
  if (!have_ui) return strdup("the app has no window yet");
  bool unchanged = false;
  if (ui.needs_render() == 1) {
    // Engines can keep submitting the same IOSurface while editing text.
    // After the graphics grace period, compare actual frames. A changed
    // pixel or a resize restarts the wait, even for a very small caret.
    if (apx_now() >= probe_drawing && frames && !ui.busy()) {
      int w = frame_w, h = frame_h;
      size_t bytes = (size_t)frame_stride * h;
      uint8_t *previous = current ? malloc(bytes) : NULL;
      if (previous) memcpy(previous, frame, bytes);
      if (draw()) {
        unchanged = previous && w == frame_w && h == frame_h && !memcmp(previous, frame, bytes);
        if (streaming) push();
      }
      free(previous);
    } else if (streaming || !frames) {
      if (draw() && streaming) push();
    } else {  // nobody looks: it is painted when somebody does
      ui.commit();
      ui.seen();
      current = false;
    }
    if (!unchanged) return strdup("the screen is still changing");
  }
  if (ui.busy()) return strdup("animations running");
  if (apx_now() < probe_drawing && apx_is_drawing()) return strdup("graphics work is under way");
  enum ApxPending pending = apx_loop_pending(probe_horizon);
  if (pending == APX_QUEUED && unchanged) return strdup(probe_repeat);
  return strdup(pending == APX_IDLE ? "" : probe_queued);
}
static char *settle(int max_ms, int quiet_ms, int horizon_ms) {
  if (max_ms < 50) max_ms = 5000;
  if (max_ms > 60000) max_ms = 60000;
  if (quiet_ms < 20) quiet_ms = 200;
  if (quiet_ms > max_ms) quiet_ms = max_ms;
  probe_horizon = horizon_ms / 1000.0;
  // Work that comes again and again and never changes the picture (an app's clock that ticks as often as `quiet_ms`) ends the wait too.
  double start = apx_now(), quiet = -1, still = -1, repeated = -1;
  // An engine whose caret fades draws one frame after the other: its work is waited for so long, and then only what it shows counts.
  int work_ms = max_ms < 10000 ? max_ms / 2 : 5000;
  if (work_ms > max_ms - quiet_ms - 200) work_ms = max_ms - quiet_ms - 200;  // the quiet time has to fit in after it
  probe_drawing = start + work_ms / 1000.0;
  char *busy = NULL;
  for (;;) {
    double left = start + max_ms / 1000.0 - apx_now();
    char *r = on_main(probe, "", 0, NULL, fmin(patience(), fmax(0, left) + 5));
    double now = apx_now();
    // Under emulation a draw can take longer than one vsync. The next presentation
    // is then queued at every probe. Require consecutive pixel matches for the
    // longer wait. A probe without a comparison or with a due timer breaks it.
    bool same = !strcmp(r, probe_repeat);
    if (!same) repeated = -1;
    else if (repeated < 0) repeated = now;
    bool queued = same || !strcmp(r, probe_queued);
    if (*r && !queued) still = -1;
    else if (still < 0) still = now;
    if (*r) { quiet = -1; free(busy); busy = r; }
    else { free(r); if (quiet < 0) quiet = now; }
    if ((quiet >= 0 && (now - quiet >= quiet_ms / 1000.0 || now - still >= 5 * quiet_ms / 1000.0)) ||
        (repeated >= 0 && now - repeated >= 5 * quiet_ms / 1000.0)) { free(busy); return strdup("settled"); }
    if (now - start >= max_ms / 1000.0) { r = say("error: not settled within %d ms: %s", max_ms, busy ? busy : "it was quiet for too short a time"); free(busy); return r; }
    usleep(10000);
  }
}
// An engine that draws its own screen, as Flutter's, says what is on it only from when it is first asked, and with its next picture. That is
// waited for, once in a run: the question itself was heard by then, and an app that never says anything keeps nobody waiting again.
static char *words(double until) {  // NULL, or an answer for who waits: the main thread is busy
  static atomic_bool asked;
  if (!have_ui || atomic_load(&asked)) return NULL;
  for (double end = apx_now() + 5; apx_now() < end; usleep(50000)) {
    char *r = on_main(cmd_ui, "_silent", 1, (char *[]){"_silent", NULL}, until - apx_now());
    if (apx_now() >= until && !strncmp(r, "error", 5)) return r;
    bool silent = !strcmp(r, "yes");
    free(r);
    if (!silent) return NULL;
    atomic_store(&asked, true);
  }
  return NULL;
}
static void save_defaults(void) {
  ObjcClass *d = objc_lookUpClass("NSUserDefaults");
  if (d) ((id (*)(id, SEL))objc_msgSend)(((id (*)(id, SEL))objc_msgSend)(d, sel_registerName("standardUserDefaults")), sel_registerName("synchronize"));
}
static void tell_stores(const char *what) {  // a class method that those who keep a file of the container in memory have for cmd_import
  static const char *const stores[] = {"ApxStores", "NSUserDefaults", "NSHTTPCookieStorage"};
  for (size_t i = 0; i < sizeof stores / sizeof *stores; i++) {
    ObjcClass *c = objc_lookUpClass(stores[i]);
    if (c) ((id (*)(id, SEL))objc_msgSend)(c, sel_registerName(what));
  }
}
static const char *const container[] = {"Documents", "Library", "tmp", NULL};
static int make_container(const char *data) {  // the folders that iOS gives every app
  static const char *const dirs[] = {"Documents", "Library/Preferences", "Library/Caches",
                                     "Library/Application Support", "tmp"};
  char path[PATH_MAX];
  for (size_t i = 0; i < sizeof dirs / sizeof *dirs; i++) {
    snprintf(path, sizeof path, "%s/%s", data, dirs[i]);
    if (apx_mkdirs(path)) return -1;
  }
  return 0;
}
static char *cmd_export(char *raw, int argc, char **argv) {
  (void)argc; (void)argv;
  const char *path = rest(raw);
  if (!*path) return strdup("error: usage: export-data FILE.zip");
  save_defaults();
  long bytes = 0;
  char *err = apx_zip_dirs(path, apx_param("dataDir"), container, &bytes);
  char *r = err ? say("error: %s", err) : say("ok %ld", bytes);
  free(err);
  return r;
}
static char *cmd_import(char *raw, int argc, char **argv) {
  (void)argc; (void)argv;
  const char *path = rest(raw), *data = apx_param("dataDir");
  if (!*path) return strdup("error: usage: import-data FILE.zip");
  tell_stores("_apxHoldFiles");
  char *err = apx_unzip_dirs(path, data, container);
  if (!err) {
    make_container(data);  // an export has no caches
    tell_stores("_apxLoadFiles");
  }
  tell_stores("_apxLetGoOfFiles");
  char *r = err ? say("error: %s", err) : strdup("ok");
  free(err);
  return r;
}
static const char *state_dir;
static char *quit_why;
static char *cmd_quit(char *raw, int argc, char **argv) {
  (void)argc; (void)argv;
  if (have_ui && strcmp(argv[0], "kill")) free(ui.command("will-terminate", 1, (char *[]){"will-terminate", NULL}));
  save_defaults();
  const char *why = rest(raw);
  quit_why = say("quit%s%s", *why ? ": " : "", why);
  return strdup("ok");
}

static atomic_bool restarting;
static void *restart_thread(void *arg) {
  (void)arg;
  FILE *f = tmpfile();
  if (!f) finish(1, "cannot restart: no temporary file");
  quote(f, "state", state_dir);
  quote(f, "bundle", apx_param("bundlePath"));
  quote(f, "data", apx_param("dataDir"));
  fprintf(f, "lock %d\ndeadline %.6f\nmaxfps %g\n", data_lock, deadline, max_fps);
  pthread_mutex_lock(&param_lock);
  for (int i = 0; i < 64 && params[i].key; i++) {
    char *text = params[i].value ? say("%s=%s", params[i].key, params[i].value) : strdup(params[i].key);
    quote(f, "param", text);
    free(text);
  }
  pthread_mutex_unlock(&param_lock);
  pthread_mutex_lock(&gap_lock);
  for (size_t i = 0; i < ngaps; i++) quote(f, "gap", gaps[i]);
  pthread_mutex_unlock(&gap_lock);
  char *connections = apksim_server_handover(server, 2000), exe[PATH_MAX];
  fputs(connections, f);
  fflush(NULL);
  int fd = dup(fileno(f));  // without FD_CLOEXEC, which tmpfile's own may have
  fcntl(data_lock, F_SETFD, 0);
  ssize_t n = readlink("/proc/self/exe", exe, sizeof exe - 1);
  exe[n < 0 ? 0 : n] = 0;
  size_t count = 0;
  while (first_environ[count]) count++;
  char **env = calloc(count + 2, sizeof *env);
  memcpy(env, first_environ, count * sizeof *env);
  env[count] = say("APKSIM_RESUME=%d", fd);
  if (atomic_exchange(&exiting, true)) for (;;) pause();  // the app ended meanwhile
  fputs("[apksim] restart\n", stderr);
  sigset_t none;
  sigemptyset(&none);
  pthread_sigmask(SIG_SETMASK, &none, NULL);
  execve(exe, first_argv, env);
  fprintf(stderr, "[apksim] exit 1: cannot restart: %s\n", strerror(errno));
  _exit(1);
}
static void replace_process(void *ctx) {
  (void)ctx;
  pthread_t t;
  if (pthread_create(&t, NULL, restart_thread, NULL)) finish(1, "cannot restart: no thread");
}

static int handle_command(void *ctx, const char *raw, int argc, char **argv, char *reply, size_t cap, char **heap) {
  (void)ctx;
  const char *verb = argv[0];
  double until = apx_now() + patience();
  (void)cap;
  if (!strcmp(verb, "ping")) { strcpy(reply, "pong"); return 0; }
  if (!strcmp(verb, "counts")) { *heap = counts_text(); return 0; }
  if (!strcmp(verb, "diff")) { ios_image_diff(argc, argv, reply, cap); return 0; }
  if (!strcmp(verb, "profile")) { *heap = profile(argc, argv); return 0; }
  if (!strcmp(verb, "gaps")) { *heap = apx_gaps_text(); return 0; }
  if (!strcmp(verb, "plugins")) { *heap = apx_plugins_text(); return 0; }
  if (!strcmp(verb, "logcat")) {
    bool off = argc > 1 && !strcmp(argv[1], "off");
    atomic_store(&log_on, !off);
    apx_set_param("logcat", off ? "off" : NULL);  // a restart hands the parameters over
    strcpy(reply, "ok");
    return 0;
  }
  if (!strcmp(verb, "maxfps")) {
    double f = argc > 1 ? atof(argv[1]) : 0;
    if (f < 1 || f > 120) { strcpy(reply, "error: usage: maxfps 1..120"); return 0; }
    max_fps = f;  // for the next stream
    strcpy(reply, "ok");
    return 0;
  }
  if (!strcmp(verb, "settle")) {
    *heap = settle(argc > 1 ? atoi(argv[1]) : 0, argc > 2 ? atoi(argv[2]) : 0, argc > 3 ? atoi(argv[3]) : 0);
    return 0;
  }
  if (!strcmp(verb, "nodes") || !strcmp(verb, "xcui") || !strcmp(verb, "viewtree") || !strcmp(verb, "tap-text")) {
    if ((*heap = words(until))) return 0;
  }
  if (!strcmp(verb, "redraw")) { apksim_server_force_redraw(server); request_redraw(NULL); strcpy(reply, "ok"); return 0; }
  if (!strcmp(verb, "quit") || !strcmp(verb, "kill")) { *heap = on_main(cmd_quit, raw, argc, argv, 3); return 1; }
  if (!strcmp(verb, "restart")) {
    if (channel >= 0) { strcpy(reply, "error: it is for the test to launch the app again"); return 0; }
    if (strlen(raw) > cap - 32) { strcpy(reply, "error: the URL is too long"); return 0; }
    if (atomic_exchange(&restarting, true)) { strcpy(reply, "error: it is restarting already"); return 0; }
    free(on_main(cmd_quit, "restart", 1, (char *[]){"restart", NULL}, 3));
    apx_set_param("url", argc > 1 ? argv[1] : NULL);
    strcpy(reply, "restarted\n");
    return APKSIM_REPLACE_PROCESS;
  }
  if (!strcmp(verb, "restarted")) {  // what the new process reads first, for whoever asked for the restart
    for (int i = 0; i < 2000 && !frames; i++) usleep(10000);
    strcpy(reply, frames ? "ok" : "error: the app has drawn nothing 20 s after its restart");
    return 0;
  }
  static const struct { const char *verb; char *(*fn)(char *, int, char **); } own[] = {
      {"display", cmd_display}, {"stats", cmd_stats}, {"frametimes", cmd_frametimes}, {"shot", cmd_shot}, {"export-data", cmd_export}, {"import-data", cmd_import}, {"clock", cmd_clock}};
  char *(*fn)(char *, int, char **) = cmd_ui;
  for (size_t i = 0; i < sizeof own / sizeof *own; i++) if (!strcmp(verb, own[i].verb)) fn = own[i].fn;
  *heap = on_main(fn, raw, argc, argv, fn == cmd_export || fn == cmd_import ? 60 : until - apx_now());
  return 0;
}
// The same of a UI test, which has a channel of its own (uitest.c).
static char *answer_test(const char *line, bool *over) {
  char *raw = strdup(line), *words = strdup(line), *argv[64], *left, reply[4096] = "", *heap = NULL;
  int argc = 0;
  for (char *w = strtok_r(words, " \t", &left); w && argc < 64; w = strtok_r(NULL, " \t", &left)) argv[argc++] = w;
  int result = argc ? handle_command(NULL, raw, argc, argv, reply, sizeof reply, &heap) : 0;
  char *text = apksim_sanitize_one_line(heap ? heap : *reply ? reply : "ok");
  *over = result == 1;
  free(heap), free(words), free(raw);
  return text;
}
static void end_under_test(const char *why) { finish(why ? 1 : 0, why ? why : quit_why); }
static void *server_thread(void *arg) {  // ends the process after `quit`
  (void)arg;
  apksim_server_wait(server);
  if (atomic_load(&exiting)) return NULL;
  apksim_server_destroy(server);
  server = NULL;
  finish(0, quit_why ? quit_why : "quit");
  return NULL;
}

// --shot and --exit-after-first-frame: once the first screen has been drawn and is quiet.
static void *first_frame_thread(void *arg) {
  (void)arg;
  free(settle(10000, 200, 0));
  if (shot_path) {
    char *r = on_main(first_shot, shot_path, 0, NULL, 30);
    if (strcmp(r, "ok")) fprintf(stderr, "[apksim] --shot: %s\n", r);
    if (exit_after_first && strcmp(r, "ok")) finish(1, "--exit-after-first-frame, but no frame could be written");
    free(r);
  }
  if (exit_after_first) finish(frames ? 0 : 1, frames ? "--exit-after-first-frame" : "--exit-after-first-frame, but the app drew nothing");
  return NULL;
}

// ---- Launch ----
static const char usage[] =
    "usage: apksim-ios-linux [options] APP.ipa|APP.app|APP.app.zip [-- the app's arguments]\n"
    "Runs an unencrypted arm64 iOS app written in Objective-C or Swift on Linux, without a Mac.\n"
    "  --control PORT|auto            TCP control channel (docs/internals/ios-protocol.md)\n"
    "  --control-bind ADDR            address to listen on (default 127.0.0.1)\n"
    "  --control-token-file FILE      ask for `auth TOKEN` first\n"
    "  --state DIR, --data DIR        where unpacked apps and app data go; the app's container itself\n"
    "  --data-slots NAME              app data of its own: the first free DIR/cache/data/BUNDLE-ID/NAME-0, NAME-1, ...\n"
    "  --fresh                        start with empty app data\n"
    "  --device NAME|WxH[@SCALE]  --appearance light|dark  --locale L  --timezone Z  --location LAT,LNG\n"
    "  --clock WORDS                  the app's date, as the control command `clock` takes it: INSTANT, or `freeze INSTANT`\n"
    "  --map JSON                  the places and routes that MapKit finds, as the control command `map` takes them (without: its requests fail)\n"
    "  --motion COMMAND[;COMMAND...]  what the sensors tell, as the control command `motion` takes it (without: there are none)\n"
    "  --health COMMAND[;COMMAND...]  what the Health store has, as the control command `health` takes it\n"
    "  --ios-version X.Y              the version of iOS that the app is told (default 17.0, or what the app needs)\n"
    "  --permissions allow|deny  --biometrics STATE  --max-fps N  --no-network  --ios-net-proxy HOST:PORT  --ios-ca-cert PEM\n"
    "  --audio on|mute|off            AVPlayer to the default ALSA output (default off)\n"
    "  --ios-metal on|off             a device for Metal (on), or none, as on hardware without it\n"
    "  --plugin ID|DIR                add what the runner lacks: trusted local code (repeatable, PLUGINS.md)\n"
    "  --timeout SEC                  end with status 124 after that long\n"
    "  --xctest [--only F] [--skip F] [--junit FILE.xml]  run XCTest cases in the loaded bundle\n"
    "  --xcuitest TESTS [--only F] [--skip F] [--junit FILE.xml] [--attachments DIR] APP\n"
    "                                 run a UI test bundle that Xcode built (NAME-Runner.app, NAME.xctest or a .zip of one) against the app\n"
    "  --xcui-app APP                 additional --xcuitest app by bundle ID (repeatable). Terminate before switching apps.\n"
    "  --shot FILE.png  --exit-after-first-frame\n";

static void die(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  char why[2048];
  vsnprintf(why, sizeof why, fmt, ap);
  va_end(ap);
  fprintf(stderr, "apksim-ios-linux: %s\n", why);
  finish(2, why);
}
// A container nobody else runs in: DIR, or DIR-2, DIR-3... while another instance holds it. A slot (--data-slots) is
// DIR-0, DIR-1..., with its lock inside, as on a Mac: `serve` erases that folder when the visitor has gone.
static char *claim_data(const char *base, bool slot) {
  for (int i = 1; i < 64; i++) {
    char *dir = slot ? say("%s-%d", base, i - 1) : i == 1 ? strdup(base) : say("%s-%d", base, i), lock[PATH_MAX];
    if (apx_mkdirs(dir)) die("cannot create %s: %s", dir, strerror(errno));
    snprintf(lock, sizeof lock, slot ? "%s/.lock" : "%s.lock", dir);
    int fd = open(lock, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
    if (fd < 0) die("cannot create %s: %s", lock, strerror(errno));
    if (!flock(fd, LOCK_EX | LOCK_NB)) { data_lock = fd; return dir; }  // held until the process ends
    close(fd);
    free(dir);
  }
  die("too many instances of this app are running");
  return NULL;
}
static uint64_t hash_text(uint64_t h, const char *s) { for (; *s; s++) h = (h ^ (uint8_t)*s) * 1099511628211u; return h; }
// Unpacks an archive once per version of the file; later launches find it there.
static char *unpack(const char *archive, const char *state, char *(*find)(const char *dir), const char *lacks) {
  struct stat st;
  if (stat(archive, &st)) die("cannot open %s: %s", archive, strerror(errno));
  char key[128], dir[PATH_MAX], tmp[PATH_MAX];
  char *real = realpath(archive, NULL);
  snprintf(key, sizeof key, "%lld-%lld-%ld", (long long)st.st_size, (long long)st.st_mtim.tv_sec, st.st_mtim.tv_nsec);
  snprintf(dir, sizeof dir, "%s/ios-linux/apps/%016llx", state, (unsigned long long)hash_text(hash_text(1469598103934665603u, real), key));
  free(real);
  char *app = find(dir);
  if (app) return app;
  snprintf(tmp, sizeof tmp, "%s.%d", dir, getpid());
  free(apx_remove_tree(tmp));
  if (apx_mkdirs(tmp)) die("cannot create %s: %s", tmp, strerror(errno));
  char *err = apx_unzip(archive, tmp);
  if (err) { free(apx_remove_tree(tmp)); die("%s", err); }
  if (rename(tmp, dir)) free(apx_remove_tree(tmp));  // another launch was first
  app = find(dir);
  if (!app) { free(apx_remove_tree(dir)); die("%s holds no %s", archive, lacks); }
  return app;
}

// Resolve even the primary ID before the tests run: a named proxy must never launch a different app to discover its ID.
static void register_ui_app(const char *input, const char *state) {
  struct stat st;
  if (stat(input, &st)) die("cannot open %s: %s", input, strerror(errno));
  char *bundle = S_ISDIR(st.st_mode) ? realpath(input, NULL) : unpack(input, state, apx_find_app, "app (Payload/NAME.app with an Info.plist)");
  if (!bundle) die("cannot resolve %s: %s", input, strerror(errno));
  char *path = say("%s/Info.plist", bundle);
  char *id = apx_plist_string(path, "CFBundleIdentifier");
  free(path);
  if (!id || !*id || id[0] == '.' || strpbrk(id, "/ \t\r\n")) die("%s: no usable CFBundleIdentifier in Info.plist", bundle);
  if (!strcmp(id, "com.apple.springboard")) die("--xcuitest: %s is reserved for system alerts", id);
  for (int i = 0; apx_target_id(i); i++)
    if (!strcmp(apx_target_id(i), id)) die("--xcuitest: duplicate bundle identifier %s", id);
  apx_target_add(id, bundle);
}

int main(int argc, char **argv) {
  setvbuf(stderr, NULL, _IOLBF, 0);
  started = apx_now();
  first_argv = argv;
  size_t nenv = 0;
  while (environ[nenv]) nenv++;
  read_resume();
  first_environ = memcpy(calloc(nenv + 1, sizeof *environ), environ, nenv * sizeof *environ);
  const char *state = getenv("APKSIM_STATE"), *data = NULL, *slots = NULL, *control = NULL, *target = NULL, *device = NULL, *tests = NULL;
  const char **companions = NULL, *under_id = NULL;
  int ncompanions = 0;
  static double timeout;
  bool fresh = false, xctest = false;
  ApksimControlConfig cfg = {.announce_port = true, .backend_name = "linux"};
  char **own = NULL;  // what follows --, for the app: as in `-AppleLanguages '(fr)'` of a scheme in Xcode
  for (int i = 1; i < argc; i++) {
    const char *a = argv[i], *v = NULL, *eq = strchr(a, '=');
    if (!strcmp(a, "--")) { own = argv + i + 1; break; }
    if (a[0] != '-') { if (target) die("more than one app given: %s and %s", target, a); target = a; continue; }
    if (!strcmp(a, "-h") || !strcmp(a, "--help")) { fputs(usage, stdout); return 0; }
    if (!strcmp(a, "--fresh")) { fresh = true; continue; }
    if (!strcmp(a, "--xctest")) { xctest = true; continue; }
    if (!strcmp(a, "--headless")) continue;
    if (!strcmp(a, "--no-network")) { apx_target_option(a, NULL); apx_set_param("noNetwork", "1"); continue; }
    if (!strcmp(a, "--exit-after-first-frame")) { exit_after_first = true; continue; }
    char name[64];
    snprintf(name, sizeof name, "%.*s", eq ? (int)(eq - a) : (int)strlen(a), a);
    static const struct { const char *opt, *param; } options[] = {
        {"--device", "device"}, {"--ios-device", "device"}, {"--appearance", "appearance"}, {"--locale", "locale"},
        {"--timezone", "timezone"}, {"--location", "location"}, {"--motion", "motion"}, {"--map", "map"}, {"--health", "health"}, {"--permissions", "permissions"}, {"--biometrics", "biometrics"}, {"--ios-version", "iosVersion"},
        {"--ios-net-proxy", "proxy"}, {"--ios-ca-cert", "caCert"}, {"--ios-metal", "metal"}, {"--audio", "audio"}, {"--state", NULL}, {"--data", NULL}, {"--control", NULL},
        {"--control-bind", NULL}, {"--control-token-file", NULL}, {"--timeout", NULL}, {"--shot", NULL}, {"--max-fps", NULL},
        {"--window", NULL}, {"--data-slots", NULL}, {"--ios-backend", NULL}, {"--ios-profile", NULL}, {"--ios-keep", NULL}, {"--owner", NULL}, {"--plugin", NULL},
        {"--clock", NULL}, {"--only", "xctOnly"}, {"--skip", "xctSkip"}, {"--junit", "xctJUnit"},
        {"--xcuitest", NULL}, {"--xcui-app", NULL}, {"--attachments", "uiAttachments"},
        {"--under-test", NULL}, {"--orientation", "orientation"}};  // uitest.c's, for the app
    size_t k = 0, count = sizeof options / sizeof *options;
    while (k < count && strcmp(options[k].opt, name)) k++;
    if (k == count) die("unknown option %s (see --help)", a);
    if (eq) v = eq + 1;
    else if (i + 1 < argc) v = argv[++i];
    else die("%s needs a value", a);
    if (!strcmp(name, "--audio") && strcmp(v, "on") && strcmp(v, "off") && strcmp(v, "mute"))
      die("--audio wants on, mute or off");
    int major, minor, patch, end = 0;
    if (!strcmp(name, "--ios-version") && (v[strspn(v, "0123456789.")] ||  // %d takes signs and spaces
                                           !((sscanf(v, "%2d.%2d%n", &major, &minor, &end) == 2 && !v[end]) ||
                                             (sscanf(v, "%2d.%2d.%2d%n", &major, &minor, &patch, &end) == 3 && !v[end]))))
      die("--ios-version wants a version such as 26.0, not %s", v);
    if (options[k].param) apx_set_param(options[k].param, v);
    char *wrong = !strcmp(name, "--clock") && !resumed ? apx_clock_option(v) : NULL;
    if (wrong) die("--clock: %s", wrong + 7);
    if ((options[k].param && strncmp(options[k].param, "xct", 3) && strncmp(options[k].param, "ui", 2)) ||
        !strcmp(name, "--plugin") || !strcmp(name, "--clock")) apx_target_option(name, v);
    if (!strcmp(name, "--state")) state = v;
    else if (!strcmp(name, "--data")) data = v;
    else if (!strcmp(name, "--data-slots")) slots = v;
    else if (!strcmp(name, "--xcuitest")) tests = v;
    else if (!strcmp(name, "--xcui-app")) {
      companions = realloc(companions, (ncompanions + 1) * sizeof *companions);
      companions[ncompanions++] = v;
    }
    else if (!strcmp(name, "--under-test")) {
      if (sscanf(v, "%d,%d", &channel, &data_lock) != 2 || channel < 0 || (data_lock >= 0 && !data) || i + 1 >= argc)
        die("--under-test is the runner's own");
      under_id = argv[++i];
    }
    else if (!strcmp(name, "--orientation") && (v[0] < '1' || v[0] > '4' || v[1])) die("--orientation wants 1 to 4, not %s", v);
    else if (!strcmp(name, "--control")) control = v;
    else if (!strcmp(name, "--control-bind")) cfg.bind_addr = v;
    else if (!strcmp(name, "--control-token-file")) cfg.token_file = v;
    else if (!strcmp(name, "--owner")) cfg.owner_name = v;
    else if (!strcmp(name, "--shot")) shot_path = v;
    else if (!strcmp(name, "--plugin")) {
      if (getenv("APKSIM_BEAM_SANDBOX")) die("--plugin is for local launches only");
      apx_plugin_name(v);
    }
    else if (!strcmp(name, "--timeout")) { timeout = atof(v); if (timeout <= 0) die("--timeout wants seconds, not %s", v); }
    else if (!strcmp(name, "--max-fps")) { max_fps = atof(v); if (max_fps < 1 || max_fps > 120) die("--max-fps wants 1..120, not %s", v); }
    else if (strstr(name, "device")) device = v;
  }
  if (ncompanions && !tests) die("--xcui-app requires --xcuitest");
  if (!target) { fputs(usage, stderr); return 2; }
  if (resumed) {
    for (int i = 0; i < 64 && params[i].key; i++) params[i].value = NULL;
    resume_each("param", resume_param);
    resume_each("gap", resume_gap);
    apx_clock_resume();
    atomic_store(&log_on, !(apx_param("logcat") && !strcmp(apx_param("logcat"), "off")));
    state = resume_each("state", NULL);
    target = resume_each("bundle", NULL);
    data = resume_each("data", NULL);
    data_lock = atoi(resume_each("lock", NULL));
    fcntl(data_lock, F_SETFD, FD_CLOEXEC);
    deadline = atof(resume_each("deadline", NULL));
    max_fps = atof(resume_each("maxfps", NULL));
    fresh = false;
    shot_path = NULL;
  }
  if (tests) {  // the tests are what runs here; the app is a process of its own (uitest.c), with the data that was asked for
    // Validate clock commands in order, then leave the driver on real time. Each launch replays them in the app.
    if (apx_clock_moved()) apx_clock_option("real");
    // With --control auto each launch of the app has a port as well, which the log says. The tests have a channel of their own.
    if (xctest || shot_path || exit_after_first || (control && strcmp(control, "auto"))) die("--xcuitest does not go with --xctest, --shot, --exit-after-first-frame or a --control other than auto");
    if (control) apx_target_option("--control", control);
    if (cfg.token_file) apx_target_option("--control-token-file", cfg.token_file);
    if (cfg.bind_addr) apx_target_option("--control-bind", cfg.bind_addr);
    control = NULL;
    if (own) die("--xcuitest: the app's arguments are the tests' to give (XCUIApplication.launchArguments), not what follows --");
    char *app = realpath(target, NULL);
    if (!app) die("cannot open %s: %s", target, strerror(errno));
    apx_set_param("uiTarget", app);
    if (data) { if (apx_mkdirs(data)) die("cannot create %s: %s", data, strerror(errno)); apx_set_param("uiData", realpath(data, NULL)); }
    if (slots) apx_target_option("--data-slots", slots);
    if (fresh) apx_set_param("uiFresh", "1");
    target = tests;
    data = slots = NULL;
    xctest = true;
  }
  // An initializer or a bundle observer can call exit(0) before the first test or after the last.
  atomic_store(&test_command, xctest);
  // Clear the previous report before the timeout thread, bundle initializers, observers or discovery can end the run.
  // Leave a pipe to ApxRunXCTests: its open can wait for a reader and must be covered by --timeout.
  const char *junit = xctest ? apx_param("xctJUnit") : NULL;
  struct stat output;
  if (junit && (stat(junit, &output) || !S_ISFIFO(output.st_mode))) {
    int wrong = apx_report_to(junit, "All tests");
    if (wrong) { fprintf(stderr, "XCTest: cannot write %s: %s\n", junit, strerror(wrong)); return 1; }
  }
  // Before anything of the app. A process that was replaced has the folders as they were: the app may be in another one since.
  char *refused = apx_plugin_configure(resumed ? apx_param("plugins") ? apx_param("plugins") : "" : NULL);
  if (refused) die("%s", refused);
  if (!resumed) {
    char *dirs = apx_plugin_dirs();
    if (dirs) apx_set_param("plugins", dirs);
    free(dirs);
  }
  if (control && strcmp(control, "auto")) {
    char *end;
    long port = strtol(control, &end, 10);
    if (*end || port < 0 || port > 65535 || !*control) die("--control wants a port or `auto`, not %s", control);
    cfg.port = (int)port;
  }

  apx_signals_init();
  apx_install_crash_handler();
  sigemptyset(&end_signals);
  sigaddset(&end_signals, SIGINT);
  sigaddset(&end_signals, SIGTERM);
  sigaddset(&end_signals, SIGHUP);
  pthread_sigmask(SIG_BLOCK, &end_signals, NULL);
  pthread_t t;
  pthread_create(&t, NULL, signal_thread, NULL);
  if (timeout > 0 && !resumed) deadline = started + timeout;
  if (timeout > 0) pthread_create(&t, NULL, timeout_thread, &timeout);

  char fallback[PATH_MAX], path[PATH_MAX], exe[PATH_MAX];
  if (!state || !*state) {
    const char *home = getenv("HOME");
    if (home && *home && !access(home, W_OK)) snprintf(fallback, sizeof fallback, "%s/.apksim", home);
    else snprintf(fallback, sizeof fallback, "/tmp/apksim-%u", getuid());
    state = fallback;
  }
  if (apx_mkdirs(state)) die("cannot create %s: %s", state, strerror(errno));
  state = state_dir = realpath(state, NULL);
  if (tests) {
    register_ui_app(apx_param("uiTarget"), state);
    for (int i = 0; i < ncompanions; i++) register_ui_app(companions[i], state);
    free(companions);
  }
  struct stat st;
  if (stat(target, &st)) die("cannot open %s: %s", target, strerror(errno));
  char *found = S_ISDIR(st.st_mode) ? tests ? apx_find_tests(target) : strdup(target)
                : tests ? unpack(target, state, apx_find_tests, "test bundle (NAME.xctest with an Info.plist), or more than one")
                        : unpack(target, state, apx_find_app, "app (Payload/NAME.app with an Info.plist)");
  if (!found) die("%s holds no test bundle (NAME.xctest with an Info.plist), or more than one", target);
  char *bundle = realpath(found, NULL);
  snprintf(path, sizeof path, "%s/Info.plist", bundle);
  if (access(path, R_OK)) die("%s has no Info.plist", bundle);
  char *exec = apx_plist_string(path, "CFBundleExecutable"), *id = apx_plist_string(path, "CFBundleIdentifier");
  if (!exec || strchr(exec, '/')) die("%s: no usable CFBundleExecutable in Info.plist", bundle);
  if (!id || strchr(id, '/') || id[0] == '.') die("%s: no usable CFBundleIdentifier in Info.plist", bundle);
  // Refuse a bundle replaced since registration before touching its data or executing its code.
  if (under_id && strcmp(under_id, id)) die("expected bundle identifier %s, found %s in %s", under_id, id, bundle);
  char *minimum = apx_plist_string(path, "MinimumOSVersion");
  // iOS would not install it. It starts here, and what it uses of the newer system is a gap when it does. It is told that this is the
  // oldest system that it knows: its compiler took out every question for a version that all of them have, but not in the descriptors of
  // Swift's opaque types, and a type that answers with the old system's layout does not fit code for the new one.
  // With --ios-version it is told that one, so that it takes the ways that it has for a newer system.
  const char *told = apx_param("iosVersion");
  int major = 0, minor = 0, told_major = APX_IOS_MAJOR, told_minor = APX_IOS_MINOR;
  if (told) sscanf(told, "%d.%d", &told_major, &told_minor);
  if (minimum && sscanf(minimum, "%d.%d", &major, &minor) >= 1 && (major > told_major || (major == told_major && minor > told_minor))) {
    if (told) die("the app is made for iOS %s and later, and --ios-version says %s", minimum, told);
    fprintf(stderr, "[apksim] the app is made for iOS %s and later, and is told that this is it; the runner is like iOS %s\n", minimum, APX_IOS_VERSION);
    apx_set_param("iosVersion", minimum);
  } else if (told) {
    fprintf(stderr, "[apksim] the app is told that this is iOS %s; the runner is like iOS %s\n", told, APX_IOS_VERSION);
  }
  free(minimum);
  apx_set_param("bundlePath", bundle);
  apx_set_param("stateDir", state);
  apx_set_param("bundleId", id);
  apx_set_param("execName", exec);

  // docs/internals/ios-protocol.md: NAME is one of the state folder's slots, a value with a slash the folder that holds the app's.
  bool named = slots && !strchr(slots, '/') && !data;
  if (named && (!*slots || *slots == '.' || slots[strspn(slots, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")]))
    die("--data-slots wants letters, digits, dots and dashes, or a folder, not %s", slots);
  if (data) snprintf(path, sizeof path, "%s", data);
  else if (named) snprintf(path, sizeof path, "%s/cache/data/%s/%s", state, id, slots);
  else if (slots) snprintf(path, sizeof path, "%s/%s", slots, id);
  else snprintf(path, sizeof path, "%s/ios-linux/data/%s", state, id);
  if (data_lock >= 0) fcntl(data_lock, F_SETFD, FD_CLOEXEC);  // it came with the folder
  char *slot = resumed || data_lock >= 0 ? strdup(data) : claim_data(path, named), *container_dir = realpath(slot, NULL);
  if (fresh) for (int i = 0; container[i]; i++) {
    snprintf(path, sizeof path, "%s/%s", container_dir, container[i]);
    char *err = apx_remove_tree(path);
    if (err) die("--fresh: %s", err);
  }
  if (make_container(container_dir)) die("cannot create the app's folders in %s: %s", container_dir, strerror(errno));
  apx_set_param("dataDir", container_dir);
  fprintf(stderr, "[apksim] data slot %s pid %d\n", container_dir, getpid());
  setenv("HOME", container_dir, 1);
  setenv("CFFIXED_USER_HOME", container_dir, 1);
  snprintf(path, sizeof path, "%s/tmp/", container_dir);
  setenv("TMPDIR", path, 1);
  if (!apx_param("locale")) apx_set_param("locale", "en_US");
  if (!apx_param("appearance")) apx_set_param("appearance", "light");
  if (apx_param("timezone")) setenv("TZ", apx_param("timezone"), 1);
  else apx_set_param("timezone", getenv("TZ") && *getenv("TZ") ? getenv("TZ") : "UTC");
  tzset();

  ssize_t n = readlink("/proc/self/exe", exe, sizeof exe - 1);
  exe[n < 0 ? 0 : n] = 0;
  *strrchr(exe, '/') = 0;
  const char *kit = getenv("APKSIM_IOS_KIT");
  if (!kit) { snprintf(path, sizeof path, "%s/ApksimKit.dylib", exe); kit = strdup(path); }
  snprintf(path, sizeof path, "%s/libc++.1.dylib", exe);
  apx_set_param("cxxLibrary", getenv("APKSIM_IOS_CXX") ? getenv("APKSIM_IOS_CXX") : path);
  snprintf(path, sizeof path, "%s/JavaScriptCore.dylib", exe);
  apx_set_param("javascriptLibrary", getenv("APKSIM_IOS_JAVASCRIPT") ? getenv("APKSIM_IOS_JAVASCRIPT") : path);
  snprintf(path, sizeof path, "%s/Metal.dylib", exe);
  apx_set_param("metalLibrary", getenv("APKSIM_IOS_METAL") ? getenv("APKSIM_IOS_METAL") : path);
  snprintf(path, sizeof path, "%s/swift/lib", exe);
  apx_set_param("swiftLibraries", getenv("APKSIM_IOS_SWIFT") ? getenv("APKSIM_IOS_SWIFT") : path);
  snprintf(path, sizeof path, "%s/%s", bundle, exec);
  apx_argv = calloc((size_t)argc + 2, sizeof *apx_argv);
  apx_argv[0] = strdup(path);
  while (own && *own) apx_argv[apx_argc++] = *own++;

  apx_dispatch_early_init();
  apx_objc_init();
  if (control) {
    cfg.state_dir = state;
    cfg.app_path = bundle;
    cfg.device_name = device ? device : "iPhone";
    cfg.bundle_id = id;
    static ApksimBackend backend = {NULL, handle_command, request_redraw, on_stream_active, replace_process};
    cfg.handover = resumed_server;
    server = apksim_server_start(&cfg, &backend);
    if (!server) die("cannot start the control channel");
    pthread_create(&t, NULL, server_thread, NULL);
  }
  if (channel >= 0) {
    fcntl(channel, F_SETFD, FD_CLOEXEC);
    if (apx_under_test(channel, data_lock, container_dir, answer_test, end_under_test)) die("cannot talk to the tests");
  }
  ApxImage *frameworks = apx_image_load(kit, false);
  apx_dispatch_init();
  apx_libc_init();
  apx_image_run_initializers(frameworks);
  ApxImage *app = apx_image_load(apx_argv[0], true);
  if (!xctest && !app->entryoff) die("%s has no entry point (LC_MAIN)", exec);
  apx_image_run_initializers(app);
  start_ticking(NULL);
  if (shot_path || exit_after_first) pthread_create(&t, NULL, first_frame_thread, NULL);
  if (xctest) {
    int (*run)(const char *, const char *, const char *) = apx_kit_part_symbol("XCTest", "_ApxRunXCTests", 1);
    if (!run) die("XCTest is unavailable");
    int result = run(apx_param("xctOnly"), apx_param("xctSkip"), junit);
    apx_target_end();
    apx_exit_handlers();
    atomic_store(&test_command, false);
    finish(result, "XCTest finished");
  }
  int code = ((int (*)(int, char **, char **, char **))(app->text + app->entryoff))(apx_argc, apx_argv, environ, (char *[]){NULL});
  apx_exit_handlers();
  finish(code, "the app's main returned");
}
