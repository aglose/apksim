// The launcher's fast path: hands a launch to a standby JVM that has already booted the framework (Standby.java,
// native/standby.c), instead of starting a JVM.
//
//   apksim-client launch LAUNCHER ROOT FLAGS -- ARG...   hand ARG... (-D options, then the APK) to the standby for this
//                                                        folder; if there is none, run LAUNCHER again for a cold launch
//   apksim-client sock ROOT FLAGS [N]                    print the standby socket path for ROOT and FLAGS (N: the
//                                                        paths of pool slots 0 to N-1, a line each)
//   apksim-client detach LOG CMD ARG...                  run CMD in a session of its own, output to LOG
//   apksim-client launch-art LAUNCHER ROOT FLAGS -- ARG... [-- ORIG...]
//                                                        as launch, for `--engine art`: the last ARG is the APK, which
//                                                        goes along open, and the next standby is started from here
//   apksim-client listen SOCK CMD ARG...                 run CMD in this process with SOCK listening on descriptor 3
//   apksim-client offer LAUNCHER STATE N ORIG... CMD ARG...
//                                                        run CMD (a launch) and end as it does, but when it leaves a new
//                                                        crash record that is likely apksim's, run LAUNCHER --after-crash,
//                                                        which asks the person at the terminal. ORIG: the launch's N arguments
//
// The ART engine's standby runs in that engine's sandbox, whose profile is fixed before the APK is known and lets it
// neither write the socket's folder nor read an APK. So the name is bound here, outside the sandbox, the launch brings
// its APK as an open descriptor, and this process removes the names once the launch is taken. A connect succeeds as
// soon as the name exists, so that standby says it is ready with a first byte ('G').
//
// A standby is per apksim folder and sandbox flags (FLAGS: "", "n" no network, "s" no sandbox): those are fixed
// when its JVM starts. Several may wait for the same folder and flags (APKSIM_STANDBYS, a pool of up to POOL_MAX
// slots, so that several apps opened one after another all launch warm): slot 0 has the name a lone standby always
// had, and a launch takes whichever slot answers first. It changes to the launch's working directory when it takes the launch. While a launch runs, this process stands in for it: the instance writes to
// this process's terminal, and its exit code becomes this process's. If this process is killed, the instance quits.
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

// Pool slots a launch looks in (APKSIM_STANDBYS is capped to this by the launcher). A connect to a name nobody
// listens on fails at once, so looking in empty slots costs microseconds.
#define POOL_MAX 8

// Sockets an instance hands the one that takes its place (`adb install` of a new build: the adb connection), at most.
#define HAND_MAX 8

static void sock_path(char *out, size_t n, const char *root, const char *flags, int slot) {
  // FNV-1a over everything a standby's JVM fixes at its start: the apksim folder and the sandbox flags, and the pool
  // slot past the first, so that slot 0 keeps the name a lone standby always had. (Not the working directory: the
  // standby moves to the launch's.)
  uint64_t h = 1469598103934665603ULL;
  char slotname[16];
  snprintf(slotname, sizeof slotname, "p%d", slot);
  const char *parts[3] = {root, flags, slotname};
  for (int i = 0; i < (slot > 0 ? 3 : 2); i++) {
    for (const char *p = parts[i]; *p; p++) h = (h ^ (unsigned char) *p) * 1099511628211ULL;
    h = (h ^ '|') * 1099511628211ULL;
  }
  const char *tmp = getenv("TMPDIR");
  if (!tmp || !*tmp) tmp = "/tmp/";
  snprintf(out, n, "%s%sapksim-standby-%016llx.sock", tmp, tmp[strlen(tmp) - 1] == '/' ? "" : "/", (unsigned long long) h);
}

static long long now_ms(void) {
  struct timeval tv;
  gettimeofday(&tv, NULL);
  return (long long) tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

static long long written_ms(const struct stat *st) {
#ifdef __APPLE__
  return (long long) st->st_mtimespec.tv_sec * 1000 + st->st_mtimespec.tv_nsec / 1000000;
#else
  return (long long) st->st_mtim.tv_sec * 1000 + st->st_mtim.tv_nsec / 1000000;
#endif
}

// How long ago a standby started booting (its pid file's age), in ms, or -1.
static long long age_ms(const char *pidfile) {
  struct stat st;
  return stat(pidfile, &st) != 0 ? -1 : now_ms() - written_ms(&st);
}

static int pid_alive(const char *pidfile) {
  FILE *f = fopen(pidfile, "r");
  if (!f) return 0;
  long pid = 0;
  int ok = fscanf(f, "%ld", &pid) == 1;
  fclose(f);
  return ok && pid > 0 && (kill((pid_t) pid, 0) == 0 || errno == EPERM);
}

static int try_connect(const char *path) {
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof addr);
  addr.sun_family = AF_UNIX;
  strncpy(addr.sun_path, path, sizeof addr.sun_path - 1);
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return -1;
  if (connect(fd, (struct sockaddr *) &addr, sizeof addr) != 0) {
    close(fd);
    return -1;
  }
  return fd;
}

static int read_full(int fd, void *buf, size_t n) {
  size_t got = 0;
  while (got < n) {
    ssize_t r = read(fd, (char *) buf + got, n - got);
    if (r < 0 && errno == EINTR) continue;
    if (r <= 0) return -1;
    got += (size_t) r;
  }
  return 0;
}

// The sockets the instance before this launch handed over, open in this process: "fds=N:N" in APKSIM_RESTART (below, or
// passed on by a launcher this process ran). Returns how many.
static int handed_fds(int *out) {
  const char *s = getenv("APKSIM_RESTART");
  if (!s || !(s = strstr(s, ";fds="))) return 0;
  int n = 0;
  for (s += 5; n < HAND_MAX && *s >= '0' && *s <= '9'; s++) {
    char *end;
    out[n] = (int) strtol(s, &end, 10);
    if (fcntl(out[n], F_GETFD) < 0) return 0;  // not a launch's own: nothing is handed over
    n++;
    s = end;
    if (*s != ':') break;
  }
  return n;
}

// Reads the instance's answer's first bytes, and the sockets that came with them. Returns -1 at the connection's end.
static int read_answer(int fd, unsigned char x[5], int *fds, int *n) {
  char control[CMSG_SPACE(HAND_MAX * sizeof(int))];
  struct iovec iov = {x, 5};
  struct msghdr msg;
  memset(&msg, 0, sizeof msg);
  msg.msg_iov = &iov;
  msg.msg_iovlen = 1;
  msg.msg_control = control;
  msg.msg_controllen = sizeof control;
  ssize_t r;
  do r = recvmsg(fd, &msg, 0); while (r < 0 && errno == EINTR);
  if (r <= 0) return -1;
  struct cmsghdr *cm = CMSG_FIRSTHDR(&msg);
  if (cm && cm->cmsg_level == SOL_SOCKET && cm->cmsg_type == SCM_RIGHTS) {
    *n = (int) ((cm->cmsg_len - CMSG_LEN(0)) / sizeof(int));
    memcpy(fds, CMSG_DATA(cm), (size_t) *n * sizeof(int));
  }
  return r < 5 ? read_full(fd, x + r, (size_t) (5 - r)) : 0;
}

// Waits until the other end of fd has closed, at most ms.
static void await_end(int fd, int ms) {
  struct pollfd pf = {fd, POLLIN, 0};
  long long until = now_ms() + ms;
  char b;
  while (now_ms() < until) {
    if (poll(&pf, 1, 200) <= 0) continue;
    ssize_t r = read(fd, &b, 1);
    if (r == 0 || (r < 0 && errno != EINTR)) break;
  }
}

// ART: starts the next standby, ms from now, so that its boot does not compete with this launch. An instance in the
// sandbox may start nothing. Only what finds the engine and its folders is passed on: what else this launch's
// environment has must not reach the next one.
static void refill(const char *launcher, const char *flags, int ms) {
  pid_t pid = fork();
  if (pid > 0) while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
  if (pid != 0) return;
  if (fork() != 0) _exit(0);  // not this process's child: it would stay a zombie as long as the app runs
  setsid();
  signal(SIGHUP, SIG_IGN);
  int null = open("/dev/null", O_RDWR);
  for (int i = 0; i < 3; i++) dup2(null, i);
  for (int i = 3; i < 256; i++) close(i);
  static const char *const keep[] = {"HOME", "PATH", "TMPDIR", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE", "SHELL",
      "JAVA_HOME", "ANDROID_HOME", "ANDROID_SDK_ROOT", "APKSIM_HOME", "APKSIM_JDK", "APKSIM_SKINS_DIR", "APKSIM_SKINS",
      "APKSIM_NO_PIN", "MallocSpaceEfficient", "DISPLAY", "XAUTHORITY", "APKSIM_ART_WINDOW_STANDBY", NULL};
  char *env[32];
  int n = 0;
  for (int i = 0; keep[i]; i++) {
    const char *value = getenv(keep[i]);
    size_t len = strlen(keep[i]) + (value ? strlen(value) : 0) + 2;
    if (value && (env[n] = malloc(len))) snprintf(env[n++], len, "%s=%s", keep[i], value);
  }
  env[n++] = "APKSIM_STANDBY=1";
  env[n] = NULL;
  usleep((useconds_t) ms * 1000);
  char *args[] = {(char *) launcher, "--spawn-standby", (char *) flags, "1", NULL};
  execve(launcher, args, env);
  _exit(127);
}

// ART: whether the standby at the other end is ready, waiting at most ms for it to finish booting.
static int greeted(int fd, long long ms) {
  struct pollfd pf = {fd, POLLIN, 0};
  long long until = now_ms() + ms;
  char b;
  for (;;) {
    long long left = until - now_ms();
    int r = poll(&pf, 1, left > 0 ? (int) left : 0);
    if (r < 0 && errno == EINTR) continue;
    return r > 0 && read(fd, &b, 1) == 1 && b == 'G';
  }
}

// Hands the launch to the standby at the other end of fd. Returns -1 if it did not take it (it declined, or another
// launch got it first: a standby accepts one connection and closes its socket, so a second launch that connected in
// the meantime is never answered), and the instance's exit code once it has; an app's restart execs the launcher.
// ART: the APK's descriptor, and a test APK's, go along behind the stdio, and the names of the standby taken are removed (taken).
static int handoff(int fd, long long t0, const char *launcher, int argc, char **argv, int sep, const int *apks, int napk,
                   const char *taken, int *code) {
  // Message: T0, the working directory, then the launch's arguments, NUL-separated.
  char cwd[4096];
  if (!getcwd(cwd, sizeof cwd)) cwd[0] = 0;
  size_t len = 0;
  char t0s[32];
  snprintf(t0s, sizeof t0s, "%lld", t0);
  len += strlen(t0s) + 1 + strlen(cwd) + 1;
  for (int i = 6; i < sep; i++) len += strlen(argv[i]) + 1;
  char *body = malloc(len);
  char *p = body;
  p = stpcpy(p, t0s) + 1;
  p = stpcpy(p, cwd) + 1;
  for (int i = 6; i < sep; i++) p = stpcpy(p, argv[i]) + 1;
  uint32_t n = (uint32_t) len;
  int fds[3 + HAND_MAX] = {0, 1, 2};
  int handed = napk == 0 ? handed_fds(fds + 3) : napk;
  for (int i = 0; i < napk; i++) fds[3 + i] = apks[i];
  size_t fdlen = (size_t) (3 + handed) * sizeof(int);
  char control[CMSG_SPACE(sizeof fds)];
  memset(control, 0, sizeof control);
  struct iovec iov = {&n, sizeof n};
  struct msghdr msg;
  memset(&msg, 0, sizeof msg);
  msg.msg_iov = &iov;
  msg.msg_iovlen = 1;
  msg.msg_control = control;
  msg.msg_controllen = CMSG_SPACE(fdlen);
  struct cmsghdr *cm = CMSG_FIRSTHDR(&msg);
  cm->cmsg_level = SOL_SOCKET;
  cm->cmsg_type = SCM_RIGHTS;
  cm->cmsg_len = CMSG_LEN(fdlen);
  memcpy(CMSG_DATA(cm), fds, fdlen);
  signal(SIGPIPE, SIG_IGN);
  char ack = 0;
  if (sendmsg(fd, &msg, 0) == (ssize_t) sizeof n && write(fd, body, len) == (ssize_t) len && read_full(fd, &ack, 1) == 0 &&
      ack == 'A') {
    // The launch is the standby's now. Wait for its exit code; Ctrl-C or a kill ends this process, and the
    // instance, seeing the connection close, quits too.
    for (int i = 0; i < handed; i++) close(fds[3 + i]);  // the instance's own now: they close when it closes them
    if (taken) {
      char pidfile[1100];
      snprintf(pidfile, sizeof pidfile, "%s.pid", taken);
      unlink(taken);
      unlink(pidfile);
      refill(launcher, argv[4], 2000);
    }
    unsigned char x[5];
    int next[HAND_MAX], nnext = 0;
    if (read_answer(fd, x, next, &nnext) != 0) return *code = 134, 1;  // the instance died without an exit code (crashed)
    if (x[0] == 'X' && taken) await_end(fd, 5000);  // its port and scratch folder are free when the shell goes on
    if (x[0] == 'X') return *code = (x[1] << 24) | (x[2] << 16) | (x[3] << 8) | x[4], 1;
    if (x[0] == 'R') {
      // The app restarted its process (Restarts.java, issue 658): the same launch again, from this process, which
      // the shell and the terminal still know as the launch. What the new instance keeps of the old one (its data
      // slot, control port, window position) travels in APKSIM_RESTART, which the launcher passes on.
      uint32_t plen = ((uint32_t) x[1] << 24) | (x[2] << 16) | (x[3] << 8) | x[4];
      char payload[4097 + 5 + HAND_MAX * 12];
      if (plen > 4096 || read_full(fd, payload, plen) != 0) return *code = 134, 1;
      payload[plen] = 0;
      for (int i = 0; i < nnext; i++) {
        size_t at = strlen(payload);
        snprintf(payload + at, sizeof payload - at, "%s%d", i == 0 ? ";fds=" : ":", next[i]);
      }
      // Until the old instance has gone (its end closes the connection): it holds the data slot and the port. At
      // most 10 s; the new instance then waits for the slot itself.
      await_end(fd, 10000);
      close(fd);
      setenv("APKSIM_RESTART", payload, 1);
      char now[32];
      snprintf(now, sizeof now, "%lld", now_ms());
      setenv("APKSIM_T0", now, 1);
      char **again = calloc((size_t) argc + 2, sizeof(char *));
      int n = 0;
      again[n++] = (char *) launcher;
      for (int i = sep + 1; i < argc; i++) again[n++] = argv[i];
      again[n] = NULL;
      execv(launcher, again);
      perror("apksim-client: exec launcher");
      return *code = 127, 1;
    }
    return *code = 134, 1;
  }
  free(body);
  close(fd);
  return 0;
}

// The same arguments through the launcher, for a cold launch.
static int cold(const char *launcher, long long t0, int argc, char **argv, int sep) {
  setenv("APKSIM_STANDBY", "cold", 1);
  char t0buf[32];
  snprintf(t0buf, sizeof t0buf, "%lld", t0);
  setenv("APKSIM_T0", t0buf, 1);
  char **args = calloc((size_t) argc + 2, sizeof(char *));
  int k = 0;
  args[k++] = (char *) launcher;
  for (int i = sep + 1; i < argc; i++) args[k++] = argv[i];
  args[k] = NULL;
  execv(launcher, args);
  perror("apksim-client: exec launcher");
  return 127;
}

static unsigned le(const unsigned char *p, int n) {
  unsigned v = 0;
  while (n-- > 0) v = v << 8 | p[n];
  return v;
}

// What an APK's native code asks of the JVM: 0 it has none, 1 the options for it, 2 the optimizing compiler (Flutter, or
// a JavaScript bundle), or that its list of files cannot be read here. The launcher does the same for a cold launch.
static int native_code(int fd, off_t size) {
  unsigned char tail[22 + 65535], *dir = NULL;
  size_t n = size < (off_t) sizeof tail ? (size_t) size : sizeof tail;
  if (n < 22 || pread(fd, tail, n, size - (off_t) n) != (ssize_t) n) return 2;
  long end = (long) n - 22;
  while (end >= 0 && memcmp(tail + end, "PK\5\6", 4) != 0) end--;
  if (end < 0) return 2;
  size_t length = le(tail + end + 12, 4);
  off_t at = le(tail + end + 16, 4);
  static const char LIB[] = "lib/arm64-v8a/", FLUTTER[] = "lib/arm64-v8a/libflutter.so", BUNDLE[] = "assets/index.android.bundle";
  if (at + (off_t) length > size || !(dir = malloc(length + 1)) || pread(fd, dir, length, at) != (ssize_t) length) {
    free(dir);
    return 2;
  }
  int native = 0, heavy = 0;
  for (size_t p = 0; p + 46 <= length && memcmp(dir + p, "PK\1\2", 4) == 0;) {
    size_t name = le(dir + p + 28, 2);
    const char *s = (const char *) dir + p + 46;
    if (p + 46 + name > length) break;
    if (name > sizeof LIB + 2 && memcmp(s, LIB, sizeof LIB - 1) == 0 && memcmp(s + name - 3, ".so", 3) == 0) native = 1;
    if ((name == sizeof FLUTTER - 1 && memcmp(s, FLUTTER, name) == 0) || (name == sizeof BUNDLE - 1 && memcmp(s, BUNDLE, name) == 0)) heavy = 1;
    p += 46 + name + le(dir + p + 30, 2) + le(dir + p + 32, 2);
  }
  free(dir);
  return !native ? 0 : heavy ? 2 : 1;
}

static int launch_art(int argc, char **argv) {
  const char *launcher = argv[2], *root = argv[3], *flags = argv[4], *why = "no standby is waiting";
  int sep = argc;
  for (int i = 6; i < argc; i++) {
    if (strcmp(argv[i], "--") == 0) {
      sep = i;
      break;
    }
  }
  const char *t0env = getenv("APKSIM_T0");
  long long t0 = t0env && *t0env ? atoll(t0env) : now_ms();
  char path[1024], pidfile[1100], name[32];
  struct stat st;
  // The app's APK is the last argument. The launcher names a test APK in one of the options in front.
  const char *names[2] = {sep > 6 ? argv[sep - 1] : "", NULL}, test[] = "-Dapksim.art.test=";
  int apks[2], napk = 1;
  for (int i = 6; i < sep && strncmp(argv[i], "-D", 2) == 0; i++)
    if (strncmp(argv[i], test, sizeof test - 1) == 0) names[1] = argv[i] + sizeof test - 1, napk = 2;
  for (int i = 0; i < napk; i++) {
    apks[i] = open(names[i], O_RDONLY | O_CLOEXEC);
    if (apks[i] < 0 || fstat(apks[i], &st) != 0 || !S_ISREG(st.st_mode)) return cold(launcher, t0, argc, argv, sep);  // which says what is wrong
  }
  // j: the JVM options for native libraries. q: only if the APK has any.
  char *mark = snprintf(name, sizeof name, "%s", flags) < (int) sizeof name ? strpbrk(name, "jq") : NULL;
  if (mark) {
    int native = fstat(apks[0], &st) == 0 ? native_code(apks[0], st.st_size) : 2;
    if (native == 2) return cold(launcher, t0, argc, argv, sep);
    if (*mark == 'q' && native) *mark = 'j';
    else if (*mark == 'q') memmove(mark, mark + 1, strlen(mark));
    flags = argv[4] = name;  // also what the next standby is started as
  }
  sock_path(path, sizeof path, root, flags, 0);
  snprintf(pidfile, sizeof pidfile, "%s.pid", path);
  int fd = try_connect(path);
  if (fd >= 0) {
    // One just started saves nothing, and one that takes far longer than a cold launch is on a busy machine.
    long long age = age_ms(pidfile);
    long long ms = age < 700 ? 100 : age < 4000 ? 4000 - age : 500;
    int code;
    if (!greeted(fd, ms)) close(fd), why = "the standby is still booting, or another launch took it";
    else if (handoff(fd, t0, launcher, argc, argv, sep, apks, napk, path, &code)) return code;
    else why = "the standby declined the launch";
  } else if (age_ms(pidfile) > 10000) {
    // Its names outlived it: they are not its own to remove. Another process may have its PID by now.
    unlink(path);
    unlink(pidfile);
  }
  for (int i = 0; i < napk; i++) close(apks[i]);
  if (getenv("APKSIM_COLD_WHY_LOG")) fprintf(stderr, "[apksim] cold launch: %s (standby name \"%s\")\n", why, flags);
  refill(launcher, flags, 3000);
  return cold(launcher, t0, argc, argv, sep);
}

// Binds SOCK and becomes CMD, which finds it listening on descriptor 3. The launcher has claimed SOCK.pid for this PID.
static int listen_for(int argc, char **argv) {
  const char *path = argv[2];
  char tmp[1100];
  snprintf(tmp, sizeof tmp, "%s.pid", path);
  FILE *f = fopen(tmp, "r");
  long pid = 0;
  if (!f || fscanf(f, "%ld", &pid) != 1 || pid != (long) getpid()) {
    fprintf(stderr, "[apksim] standby: another standby took this slot, quitting\n");
    return 0;
  }
  fclose(f);
  // Under a temporary name and then renamed, so that a client never finds the name before it accepts.
  snprintf(tmp, sizeof tmp, "%s.%d", path, (int) getpid());
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof addr);
  addr.sun_family = AF_UNIX;
  int fd = -1;
  if (strlen(tmp) >= sizeof addr.sun_path) errno = ENAMETOOLONG;
  else {
    strcpy(addr.sun_path, tmp);
    unlink(tmp);
    fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd >= 0 && bind(fd, (struct sockaddr *) &addr, sizeof addr) == 0 && chmod(tmp, 0600) == 0 && listen(fd, 4) == 0 &&
        rename(tmp, path) == 0 && (fd == 3 || dup2(fd, 3) == 3)) {
      if (fd != 3) close(fd);
      execvp(argv[3], argv + 3);
      unlink(path);
    }
  }
  perror("[apksim] standby");
  unlink(tmp);
  snprintf(tmp, sizeof tmp, "%s.pid", path);
  unlink(tmp);
  return 1;
}

static int launch(int argc, char **argv) {
  // argv: launch LAUNCHER ROOT FLAGS -- ARG...
  const char *launcher = argv[2], *root = argv[3], *flags = argv[4];
  // The message arguments run up to a second "--"; after it come the launcher's own arguments, for a cold launch.
  int sep = argc;
  for (int i = 6; i < argc; i++) {
    if (strcmp(argv[i], "--") == 0) {
      sep = i;
      break;
    }
  }
  const char *t0env = getenv("APKSIM_T0");
  long long t0 = t0env && *t0env ? atoll(t0env) : now_ms();
  char path[POOL_MAX][1024], pidfile[POOL_MAX][1100];
  for (int s = 0; s < POOL_MAX; s++) {
    sock_path(path[s], sizeof path[s], root, flags, s);
    snprintf(pidfile[s], sizeof pidfile[s], "%s.pid", path[s]);
  }
  // Any ready standby, slot 0 first (the only one unless APKSIM_STANDBYS asked for more).
  int fd = -1, declined = 0;
  for (int s = 0; s < POOL_MAX; s++) {
    if ((fd = try_connect(path[s])) < 0) continue;
    int code;
    if (handoff(fd, t0, launcher, argc, argv, sep, NULL, 0, NULL, &code)) return code;
    fd = -1, declined = 1;
  }
  // None ready, but one booting (~2.2 s to ready, a cold launch ~1.3 s): wait for the oldest that is past the first
  // second of it, and give up on one that is slow (a busy machine) after 6 s in all.
  int booting = -1;
  long long oldest = -1;
  for (int s = 0; s < POOL_MAX; s++) {
    if (!pid_alive(pidfile[s])) continue;
    long long age = age_ms(pidfile[s]);
    if (age > oldest) oldest = age, booting = s;
  }
  if (booting >= 0 && oldest >= 1000) {
    long long deadline = now_ms() + (6000 - oldest);
    while (fd < 0 && pid_alive(pidfile[booting]) && now_ms() < deadline) {
      usleep(2000);
      fd = try_connect(path[booting]);
    }
    if (fd >= 0) {
      int code;
      if (handoff(fd, t0, launcher, argc, argv, sep, NULL, 0, NULL, &code)) return code;
      declined = 1;
    }
  }
  // No standby (or it declined): a cold launch, the same arguments through the launcher, which says why when asked
  // (issue 577: a beamed launch's log).
  if (getenv("APKSIM_BEAM_SANDBOX") || getenv("APKSIM_COLD_WHY_LOG")) {
    char why[1300];
    if (declined) snprintf(why, sizeof why, "the standby %s declined the launch, or another launch took it", flags);
    else if (booting >= 0) {
      if (oldest < 1000) snprintf(why, sizeof why, "the standby %s was still booting (%lld ms old: the hand-off waits only for one past 1 s)", flags, oldest);
      else snprintf(why, sizeof why, "the standby %s was still booting after 6 s", flags);
    } else snprintf(why, sizeof why, "no standby named %s (%s)", flags, path[0]);
    setenv("APKSIM_COLD_WHY", why, 1);
  }
  return cold(launcher, t0, argc, argv, sep);
}

// The value of a line `NAME: value` in a crash record's head, or "" (CrashRecord.java). An app may have written the file.
static void field(const char *head, const char *name, char *out, size_t n) {
  size_t len = strlen(name);
  out[0] = 0;
  for (const char *p = head; p && *p && *p != '\n'; p = strchr(p, '\n') ? strchr(p, '\n') + 1 : NULL) {
    if (strncmp(p, name, len) != 0 || strncmp(p + len, ": ", 2) != 0) continue;
    snprintf(out, n, "%.*s", (int) strcspn(p + len + 2, "\n"), p + len + 2);
    return;
  }
}

// The crash record that a launch begun at since (ms) and ended with code left, if there is something to ask about it.
static const char *asked_about(const char *state, long long since, int code, char *other, size_t n) {
  static const char *const names[] = {"default.txt", "art.txt", "native.txt"};
  const char *found = NULL;
  since -= 20;  // Linux stamps files with a clock that ticks only every few milliseconds
  for (int i = 0; i < 3; i++) {
    char path[4096], head[1024], value[32], engine[32];
    struct stat st;
    snprintf(path, sizeof path, "%s/cache/crashes/%s", state, names[i]);
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) continue;
    ssize_t r = fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && written_ms(&st) >= since ? read(fd, head, sizeof head - 1) : 0;
    close(fd);
    if (r <= 0) continue;
    head[r] = 0;
    field(head, "exit", value, sizeof value);
    if (atoi(value) != code) continue;
    since = written_ms(&st);  // the newest: the engine before this one may have crashed a moment ago
    found = NULL;
    field(head, "other", engine, sizeof engine);
    // droidsim is another download with another license: it is only named.
    if (strcmp(engine, "art") != 0 && strcmp(engine, "default") != 0) strcpy(engine, "none");
    field(head, "likely", value, sizeof value);
    if (strcmp(value, "apksim") == 0 || strcmp(engine, "none") != 0) found = names[i], snprintf(other, n, "%s", engine);
  }
  return found;
}

static volatile pid_t offered;
static void pass_on(int sig, siginfo_t *info, void *context) {
  (void) context;
  // The terminal's own (Ctrl-C) reach the launch by themselves, and name no sender.
  if (offered > 0 && ((sig != SIGINT && sig != SIGQUIT) || info->si_pid > 0)) kill(offered, sig);
}

static int offer(int argc, char **argv) {
  const char *launcher = argv[2], *state = argv[3];
  int n = atoi(argv[4]), cmd = 5 + n;
  if (n < 0 || cmd >= argc) return 2;
  long long since = now_ms();
  setenv("APKSIM_OFFERED", "1", 1);  // the launchers under this one leave the asking to it
  static const int passed[] = {SIGINT, SIGQUIT, SIGTERM, SIGHUP, SIGUSR1, SIGUSR2};
  enum { PASSED = sizeof passed / sizeof *passed };
  sigset_t all, before;
  sigfillset(&all);
  sigprocmask(SIG_BLOCK, &all, &before);  // none may come between the fork and `offered`
  int life[2];
  if (pipe(life) != 0) life[0] = life[1] = -1;
  pid_t pid = fork();
  if (pid <= 0) {  // the launch, or no room for another process: the launch without the questions
    if (life[0] >= 0) close(life[0]), close(life[1]);
    sigprocmask(SIG_SETMASK, &before, NULL);
    execvp(argv[cmd], argv + cmd);
    perror("apksim-client: exec");
    if (pid < 0) return 127;
    _exit(127);
  }
  offered = pid;
  // Killed with SIGKILL this process can pass nothing on: a second one waits for its end, and ends the launch then.
  pid_t guard = life[0] >= 0 ? fork() : -1;
  if (guard == 0) {
    char b;
    close(life[1]);
    setsid();
    for (int i = 0; i < 256; i++) if (i != life[0]) close(i);  // nobody waits for an end of a terminal or pipe of ours
    if (read_full(life[0], &b, 1) != 0) kill(pid, SIGTERM);
    _exit(0);
  }
  if (life[0] >= 0) close(life[0]), fcntl(life[1], F_SETFD, FD_CLOEXEC);
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = pass_on;
  sa.sa_flags = SA_RESTART | SA_SIGINFO;
  struct sigaction old[PASSED];
  for (int i = 0; i < PASSED; i++) {
    sigaction(passed[i], NULL, &old[i]);
    if (old[i].sa_handler != SIG_IGN) sigaction(passed[i], &sa, NULL);  // nohup's stays
  }
  sigprocmask(SIG_SETMASK, &before, NULL);
  int status = 0;
  while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
  offered = 0;
  if (guard > 0) {
    signal(SIGPIPE, SIG_IGN);
    if (write(life[1], "q", 1) != 1) kill(guard, SIGKILL);
    close(life[1]);
    while (waitpid(guard, NULL, 0) < 0 && errno == EINTR) {}
    signal(SIGPIPE, SIG_DFL);
  }
  for (int i = 0; i < PASSED; i++) sigaction(passed[i], &old[i], NULL);
  int code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
  char other[32];
  // In the background nobody can answer: reading would stop this process.
  const char *record = code != 0 && tcgetpgrp(0) == getpgrp() ? asked_about(state, since, code, other, sizeof other) : NULL;
  if (record) {
    tcflush(0, TCIFLUSH);  // keys meant for the app are no answers
    char codes[16];
    snprintf(codes, sizeof codes, "%d", code);
    unsetenv("APKSIM_OFFERED");
    char **args = calloc((size_t) n + 6, sizeof(char *));
    int k = 0;
    args[k++] = (char *) launcher;
    args[k++] = "--after-crash";
    args[k++] = codes;
    args[k++] = (char *) record;
    args[k++] = other;
    for (int i = 0; i < n; i++) args[k++] = argv[5 + i];
    execv(launcher, args);
    return code;
  }
  if (WIFSIGNALED(status)) {
    signal(WTERMSIG(status), SIG_DFL);
    raise(WTERMSIG(status));
  }
  return code;
}

int main(int argc, char **argv) {
  if (argc >= 4 && strcmp(argv[1], "sock") == 0) {
    char path[1024];
    int n = argc >= 5 ? atoi(argv[4]) : 0;
    if (n > POOL_MAX) n = POOL_MAX;
    for (int s = 0; s < (n > 0 ? n : 1); s++) {
      sock_path(path, sizeof path, argv[2], argv[3], s);
      puts(path);
    }
    return 0;
  }
  if (argc >= 4 && strcmp(argv[1], "detach") == 0) {
    pid_t pid = fork();
    if (pid < 0) return 1;
    if (pid > 0) return 0;
    setsid();
    int in = open("/dev/null", O_RDONLY);
    int out = open(argv[2], O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (in >= 0) dup2(in, 0);
    if (out >= 0) {
      dup2(out, 1);
      dup2(out, 2);
    }
    for (int i = 3; i < 256; i++) close(i);
    signal(SIGHUP, SIG_IGN);
    execv(argv[3], argv + 3);
    _exit(127);
  }
  if (argc >= 6 && strcmp(argv[1], "launch") == 0 && strcmp(argv[5], "--") == 0) return launch(argc, argv);
  if (argc >= 7 && strcmp(argv[1], "launch-art") == 0 && strcmp(argv[5], "--") == 0) return launch_art(argc, argv);
  if (argc >= 6 && strcmp(argv[1], "offer") == 0) return offer(argc, argv);
  if (argc >= 4 && strcmp(argv[1], "listen") == 0) return listen_for(argc, argv);
  fprintf(stderr, "usage: apksim-client launch|launch-art LAUNCHER ROOT FLAGS -- ARG... [-- ORIG...] | listen SOCK CMD... | offer LAUNCHER STATE N ORIG... CMD... | sock ROOT FLAGS [N] | detach LOG CMD...\n");
  return 2;
}
