// The app under test, for UI tests (--xcuitest): a second process of this runner, started, driven and ended by the
// process that runs the tests, as a phone keeps the tests' runner app and the app apart. frameworks/System/XCTest/DESIGN.md has the whole.
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include "host.h"

// Launch options that are the app's too, as they were given: the device, what permissions answer, plugins and so on.
static char *options[128];
static int noptions;
void apx_target_option(const char *name, const char *value) {
  for (int i = 0; i + 1 < noptions; i++) {  // the last one counts, except for repeatable options
    if (!value || strcmp(options[i], name) || !strcmp(name, "--plugin") || !strcmp(name, "--clock")) continue;
    free(options[i + 1]);
    options[i + 1] = strdup(value);
    return;
  }
  if (noptions + 2 > 100) return;
  options[noptions++] = strdup(name);
  if (value) options[noptions++] = strdup(value);
}

static void find_tests(const char *dir, int depth, char **found, int *count) {
  size_t n = strlen(dir);
  while (n > 1 && dir[n - 1] == '/') n--;
  if (n > 7 && !strncmp(dir + n - 7, ".xctest", 7)) {
    char plist[4096];
    snprintf(plist, sizeof plist, "%.*s/Info.plist", (int)n, dir);
    if (!access(plist, R_OK) && !(*count)++) *found = strndup(dir, n);
    return;
  }
  DIR *d = depth < 5 ? opendir(dir) : NULL;
  for (struct dirent *e; d && (e = readdir(d));) {
    char path[4096];
    struct stat st;
    if (e->d_name[0] == '.' || snprintf(path, sizeof path, "%s/%s", dir, e->d_name) >= (int)sizeof path) continue;
    if (!lstat(path, &st) && S_ISDIR(st.st_mode)) find_tests(path, depth + 1, found, count);
  }
  if (d) closedir(d);
}
char *apx_find_tests(const char *dir) {
  char *found = NULL;
  int count = 0;
  find_tests(dir, 0, &found, &count);
  if (count == 1) return found;
  free(found);
  return NULL;
}

// ---- Lines ----
typedef struct {
  int fd;
  char *text;
  size_t size, cap;
} Lines;
// The next line without its end, malloc'd; NULL at the end of it all, or once apx_now() is at `until`. Not stdio's: whoever waits in there has
// the stream's lock, and no other thread could flush all streams meanwhile, as the end of a process does.
static char *next_line(Lines *l, double until) {
  for (size_t seen = 0;;) {
    char *end = l->size > seen ? memchr(l->text + seen, '\n', l->size - seen) : NULL;
    if (end) {
      size_t n = (size_t)(end - l->text);
      char *line = strndup(l->text, n);
      memmove(l->text, end + 1, l->size -= n + 1);
      return line;
    }
    seen = l->size;
    double rest = until - apx_now();
    struct pollfd p = {l->fd, POLLIN, 0};
    int ready = rest > 0 ? poll(&p, 1, rest > 1e6 ? -1 : (int)(rest * 1000) + 1) : 0;
    if (ready < 0 && errno == EINTR) continue;
    if (ready <= 0) return NULL;
    if (l->size + 65536 > l->cap) l->text = realloc(l->text, l->cap = l->cap * 2 + 65536);
    ssize_t n = read(l->fd, l->text + l->size, l->cap - l->size);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) return NULL;
    l->size += (size_t)n;
  }
}
static bool send_line(int fd, const char *text) {
  size_t n = strlen(text), done = 0;
  char *line = malloc(n + 1);
  memcpy(line, text, n);
  line[n++] = '\n';
  while (done < n) {
    ssize_t k = send(fd, line + done, n - done, MSG_NOSIGNAL);
    if (k > 0) done += (size_t)k;
    else if (k < 0 && errno != EINTR) break;
  }
  free(line);
  return done == n;
}

// ---- The channel ----
// The two processes talk over a pair of sockets that only they have: a port would be open to every user of the machine. The first line comes from
// the app: the folder of its data, with the descriptor that has the lock on it. The tests keep that one until they end, and give it to each
// further launch, so that nobody gets the folder between two of them.
typedef struct { struct msghdr m; struct iovec text; union { char room[CMSG_SPACE(sizeof(int))]; struct cmsghdr align; }; } Message;
static void message(Message *m, char *text, size_t n) {
  *m = (Message){.text = {text, n}};
  m->m = (struct msghdr){.msg_iov = &m->text, .msg_iovlen = 1, .msg_control = m->room, .msg_controllen = sizeof m->room};
}
// The app's side, for as long as the process lives. answer: of one command, malloc'd; it ends the process itself after *over.
static struct { int fd; char *(*answer)(const char *line, bool *over); void (*over)(const char *why); } side;
static void *serve(void *arg) {
  (void)arg;
  Lines in = {.fd = side.fd};
  for (char *line; (line = next_line(&in, INFINITY)); free(line)) {
    bool over = false;
    char *text = side.answer(line, &over);
    send_line(side.fd, text);
    free(text);
    if (over) side.over(NULL);
  }
  side.over("the process of its tests has ended");
  return NULL;
}
int apx_under_test(int fd, int lock, const char *data, char *(*answer)(const char *, bool *), void (*over)(const char *)) {
  Message m;
  message(&m, (char *)data, strlen(data) + 1);  // the 0 at its end too: it is one message
  struct cmsghdr *c = CMSG_FIRSTHDR(&m.m);
  *c = (struct cmsghdr){.cmsg_len = CMSG_LEN(sizeof lock), .cmsg_level = SOL_SOCKET, .cmsg_type = SCM_RIGHTS};
  memcpy(CMSG_DATA(c), &lock, sizeof lock);
  if (sendmsg(fd, &m.m, MSG_NOSIGNAL) < 0) return -1;
  side.fd = fd;
  side.answer = answer;
  side.over = over;
  pthread_t t;
  return pthread_create(&t, NULL, serve, NULL);
}

typedef struct {
  pid_t pid;
  int log, sock, status;
  bool ended;
  pthread_t reader;
  Lines answers;
} Target;
static Target target = {.sock = -1, .log = -1};
static bool started;  // `reader` is there to be joined
static pthread_mutex_t whole = PTHREAD_MUTEX_INITIALIZER;    // held while the app is started or ended
static pthread_mutex_t talking = PTHREAD_MUTEX_INITIALIZER;  // held for a command and its answer: `sock` and `answers`; taken after `whole`
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
// Only one child at a time. The containers and their locks, unlike the channel, live across switches.
typedef struct {
  const char *identifier, *path;
  char *container;
  int held;
} App;
static App *apps, *current;
static int napp;
void apx_target_add(const char *identifier, const char *path) {
  apps = realloc(apps, (napp + 1) * sizeof *apps);
  apps[napp++] = (App){.identifier = identifier, .path = path, .held = -1};
}
const char *apx_target_id(int index) { return index >= 0 && index < napp ? apps[index].identifier : NULL; }

// The app's log goes on in ours. Its first and last lines are about its process, and must not read as if they were about this one.
static void *read_log(void *arg) {
  (void)arg;
  Lines in = {.fd = target.log};
  for (char *line; (line = next_line(&in, INFINITY)); free(line)) {
    bool own = !strncmp(line, "[apksim] control port ", 22) || !strncmp(line, "[apksim] data slot ", 19) || !strncmp(line, "[apksim] exit ", 14);
    fprintf(stderr, own ? "[apksim] app under test: %s\n" : "%s\n", own ? line + 9 : line);
  }
  if (in.size) fprintf(stderr, "%.*s\n", (int)in.size, in.text);
  free(in.text);
  int status = 0;
  while (waitpid(target.pid, &status, 0) < 0 && errno == EINTR) {}
  pthread_mutex_lock(&lock);
  target.ended = true;
  target.status = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
  pthread_cond_broadcast(&changed);
  pthread_mutex_unlock(&lock);
  return NULL;
}
static bool wait_until(bool (*there)(void), double seconds) {
  double end = apx_now() + seconds;
  pthread_mutex_lock(&lock);
  while (!there() && apx_now() < end) {
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    if ((t.tv_nsec += 50000000) >= 1000000000) { t.tv_sec++; t.tv_nsec -= 1000000000; }
    pthread_cond_timedwait(&changed, &lock, &t);
  }
  bool ok = there();
  pthread_mutex_unlock(&lock);
  return ok;
}
static bool has_ended(void) { return target.ended; }

// 1: it runs; 0: it does not, and *status is what it ended with (-1: it was never started).
int apx_target_running(int *status) {
  pthread_mutex_lock(&lock);
  int runs = started && !target.ended;
  if (status) *status = started ? target.status : -1;
  pthread_mutex_unlock(&lock);
  return runs;
}

static void hang_up(void) {  // with `talking` held
  if (target.sock >= 0) close(target.sock);
  target.sock = -1;
  free(target.answers.text);
  target.answers = (Lines){0};
}
// One command and its answer, which the caller frees; NULL when the app does not run or does not answer.
char *apx_target_command(const char *command, double seconds) {
  if (strpbrk(command, "\r\n")) return NULL;
  pthread_mutex_lock(&talking);
  double until = apx_now() + seconds;
  bool there = target.sock >= 0;
  char *answer = there && send_line(target.sock, command) ? next_line(&target.answers, until) : NULL;
  if (answer && !strcmp(answer, "error: the app has ended")) { free(answer); answer = NULL; }  // it says so, and is still there: main.c, invoke()
  if (!answer) hang_up();  // too late, or the end of the app: an answer that comes yet must not be taken for that of the next command
  pthread_mutex_unlock(&talking);
  // The channel goes before the process, which may have a crash to report first: the caller asks whether it runs, and with what it ended.
  if (!answer) wait_until(has_ended, there && apx_now() < until ? 60 : 2);
  return answer;
}
// The app's first line. false: it ended before, or took too long.
static bool greeted(double seconds) {
  struct pollfd p = {target.sock, POLLIN, 0};
  int ready;
  while ((ready = poll(&p, 1, (int)(seconds * 1000))) < 0 && errno == EINTR) {}
  char text[4096];
  Message m;
  message(&m, text, sizeof text);
  ssize_t n = ready > 0 ? recvmsg(target.sock, &m.m, MSG_CMSG_CLOEXEC) : -1;
  struct cmsghdr *c = n > 0 ? CMSG_FIRSTHDR(&m.m) : NULL;
  if (!c || c->cmsg_type != SCM_RIGHTS || text[n - 1]) return false;
  int held;
  memcpy(&held, CMSG_DATA(c), sizeof held);
  if (current->container) close(held);  // the same one again
  else current->container = strdup(text), current->held = held;
  return true;
}

// Ends the app if it runs: `kill` keeps its settings and does not tell it, as observed of terminate(); one that does not answer is killed.
static void end_app(void) {  // with `whole` held
  if (!started) return;
  if (apx_target_running(NULL)) {
    free(apx_target_command("kill ended by the UI test", 5));
    if (!wait_until(has_ended, 5)) kill(target.pid, SIGKILL);
  }
  pthread_join(target.reader, NULL);
  started = false;
  close(target.log);
  pthread_mutex_lock(&talking);
  hang_up();
  pthread_mutex_unlock(&talking);
}
void apx_target_end(void) {
  pthread_mutex_lock(&whole);
  end_app();
  pthread_mutex_unlock(&whole);
}

static char *launch_app(int index, const char *const *arguments, const char *const *variables, double seconds) {
  extern char **environ;
  char exe[4096], *why = NULL;
  if (!apx_target_id(index)) return strdup("there is no such app under test");
  if (current != &apps[index] && apx_target_running(NULL)) return strdup("terminate the running app before launching another");
  end_app();
  current = &apps[index];
  const char *data = current->container ?: (index == 0 ? apx_param("uiData") : NULL);
  int container_lock = current->held;
  ssize_t len = readlink("/proc/self/exe", exe, sizeof exe - 1);
  exe[len < 0 ? 0 : len] = 0;
  size_t nargs = 0, nvars = 0, nenv = 0, n = 0;
  while (arguments[nargs]) nargs++;
  while (variables[nvars]) nvars++;
  while (environ[nenv]) nenv++;
  const char **argv = calloc((size_t)noptions + nargs + 16, sizeof *argv), **env = calloc(nenv + nvars + 1, sizeof *env);
  int out[2], pair[2];
  char ends[32];
  if (pipe2(out, O_CLOEXEC)) return strdup("no pipe for the app's log");
  if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, pair)) { close(out[0]); close(out[1]); return strdup("no channel to the app"); }
  snprintf(ends, sizeof ends, "%d,%d", pair[1], container_lock);
  argv[n++] = exe;
  argv[n++] = "--state";
  argv[n++] = apx_param("stateDir");
  if (data) { argv[n++] = "--data"; argv[n++] = data; }
  if (!current->container && apx_param("uiFresh")) argv[n++] = "--fresh";
  argv[n++] = "--under-test";
  argv[n++] = ends;
  argv[n++] = current->identifier;
  for (int i = 0; i < noptions; i++) argv[n++] = options[i];
  argv[n++] = current->path;
  argv[n++] = "--";
  for (size_t i = 0; i < nargs; i++) argv[n++] = arguments[i];
  n = 0;
  for (size_t i = 0; i < nenv; i++) {  // main changed these for the tests' own process, and changes them for the app's
    size_t name = strcspn(environ[i], "=") + 1;
    bool given = !strncmp(environ[i], "TMPDIR=", 7) || !strncmp(environ[i], "CFFIXED_USER_HOME=", 18);
    for (size_t k = 0; k < nvars && !given; k++) given = !strncmp(environ[i], variables[k], name);
    if (!given) env[n++] = environ[i];
  }
  for (size_t i = 0; i < nvars; i++) env[n++] = variables[i];

  fflush(NULL);
  pid_t me = getpid(), pid = fork();
  if (!pid) {  // only calls that are safe after a fork
    prctl(PR_SET_PDEATHSIG, SIGKILL);  // no app is left behind, however this process ends
    if (getppid() != me) _exit(127);
    for (int s = 1; s < NSIG; s++) signal(s, SIG_DFL);
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);
    dup2(out[1], 1);
    dup2(out[1], 2);
    fcntl(pair[1], F_SETFD, 0);
    if (container_lock >= 0) fcntl(container_lock, F_SETFD, 0);
    execve(exe, (char *const *)argv, (char *const *)env);
    _exit(127);
  }
  int failed = errno;
  close(out[1]);
  close(pair[1]);
  free(argv);
  free(env);
  if (pid < 0) { close(out[0]); close(pair[0]); return strdup(strerror(failed)); }
  pthread_mutex_lock(&talking);  // until the app has said its first line: no command goes before
  pthread_mutex_lock(&lock);
  target = (Target){.pid = pid, .sock = pair[0], .log = out[0], .answers = {.fd = pair[0]}};
  started = true;
  pthread_mutex_unlock(&lock);
  if (pthread_create(&target.reader, NULL, read_log, NULL)) {
    started = false;
    kill(pid, SIGKILL);
    waitpid(pid, NULL, 0);
    hang_up();
    pthread_mutex_unlock(&talking);
    close(out[0]);
    return strdup("no thread for the app's log");
  }
  bool there = greeted(seconds);
  if (!there) hang_up();
  pthread_mutex_unlock(&talking);
  if (there) return NULL;
  if (!wait_until(has_ended, 5)) {
    end_app();
    return strdup("it did not say that it is there");
  }
  if (asprintf(&why, "it ended with status %d while it launched", target.status) < 0) why = NULL;
  return why;
}
// Starts it with these arguments and, over this process's own, these variables ("NAME=VALUE"). Returns NULL, or what went wrong, to be freed.
char *apx_target_launch(int index, const char *const *arguments, const char *const *variables, double seconds) {
  pthread_mutex_lock(&whole);
  char *why = launch_app(index, arguments, variables, seconds);
  pthread_mutex_unlock(&whole);
  return why;
}
