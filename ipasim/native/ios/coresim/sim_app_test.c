// sim_app.c against a stand-in for the app's shim on a loopback port: no simulator. ios-install-check.py builds it with short
// limits (sim_limits.h).
#include "sim_app.h"
#include "sim_limits.h"

#include <arpa/inet.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

struct ApksimSimPool {
  bool shim;
  _Atomic int port;
  pid_t app;
};
bool sim_pool_has_shim(const ApksimSimPool *pool) { return pool->shim; }
int sim_pool_shim_port(const ApksimSimPool *pool) { return pool->port; }
pid_t sim_pool_app_pid(const ApksimSimPool *pool) { return pool->app; }

typedef struct {
  int port_after_ms;  // since the start
  int busy_ms;        // before each reply
  int ready_ms;       // until then the reply is `early`
  const char *early, *reply;
  size_t repeat;
} App;

static App app;
static pthread_t server, publisher;
static int lfd = -1, port;
static _Atomic bool stopping;
static struct ApksimSimPool pool;
static _Atomic int asked;
static int64_t started;
static int failures;

static int64_t clock_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void *serve(void *arg) {
  (void)arg;
  struct pollfd listener = {.fd = lfd, .events = POLLIN};
  while (!stopping) {
    if (poll(&listener, 1, 50) <= 0) continue;
    int fd = accept(lfd, NULL, NULL);
    if (fd < 0) return NULL;
    char line[256];
    (void)!read(fd, line, sizeof(line));
    asked++;
    usleep((useconds_t)app.busy_ms * 1000);
    const char *say = clock_ms() - started < app.ready_ms ? app.early : app.reply;
    for (size_t i = 0; say && i <= app.repeat; i++) {
      if (write(fd, say, strlen(say)) < 0) break;
    }
    close(fd);
  }
  return NULL;
}

static void *publish(void *arg) {
  usleep((useconds_t)app.port_after_ms * 1000);
  pool.port = *(int *)arg;
  return NULL;
}

// After a timeout the previous reply or port can still be on its way. Finish both before reusing the fixture.
static void stop(void) {
  if (lfd < 0) return;
  stopping = true;
  if (pthread_join(server, NULL)) exit(9);
  if (app.port_after_ms && pthread_join(publisher, NULL)) exit(9);
  close(lfd);
  lfd = -1;
}

static void start(App a) {
  stop();
  stopping = false;
  app = a;
  asked = 0;
  started = clock_ms();
  pool = (struct ApksimSimPool){.shim = true, .app = getpid()};
  struct sockaddr_in addr = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t len = sizeof(addr);
  lfd = socket(AF_INET, SOCK_STREAM, 0);
  if (bind(lfd, (struct sockaddr *)&addr, len) || listen(lfd, 8) || getsockname(lfd, (struct sockaddr *)&addr, &len)) exit(9);
  port = ntohs(addr.sin_port);
  if (pthread_create(&server, NULL, serve, NULL)) exit(9);
  if (a.port_after_ms) {
    if (pthread_create(&publisher, NULL, publish, &port)) exit(9);
  } else {
    pool.port = port;
  }
}

static void check(bool ok, const char *what, const char *got) {
  printf("%s %s\n", ok ? "ok  " : "FAIL", what);
  if (!ok) printf("     after %lld ms, asked %d times, got '%s'\n", (long long)(clock_ms() - started), asked, got ? got : "(null)");
  failures += !ok;
}

static void check_ask(void) {
  bool silent = true;
  start((App){.reply = "window 0"});
  char *got = sim_app_ask(&pool, "viewtree", &silent);
  check(got && !strcmp(got, "window 0") && !silent, "a reply is passed on", got);
  free(got);

  start((App){.reply = "0123456789", .repeat = 9999});
  got = sim_app_ask(&pool, "viewtree", NULL);
  check(got && strlen(got) == 100000, "also a long one, whole", got ? "other length" : NULL);
  free(got);

  start((App){.reply = "window 0", .busy_ms = SIM_APP_REPLY_MS / 2});
  got = sim_app_ask(&pool, "viewtree", &silent);
  check(got && !silent, "an app that is busy for less than the limit gets its time", got);
  free(got);

  start((App){.reply = "window 0", .busy_ms = SIM_APP_REPLY_MS * 2});
  got = sim_app_ask(&pool, "viewtree", &silent);
  int64_t took = clock_ms() - started;
  check(!got && silent && asked == 1 && took >= SIM_APP_REPLY_MS - 20 && took < SIM_APP_REPLY_MS * 2,
        "one that is busy for longer is silent, and asked once", got);
  free(got);

  start((App){.reply = NULL});
  got = sim_app_ask(&pool, "viewtree", &silent);
  check(!got && !silent, "one that hangs up is not silent", got);
  free(got);

  pool.port = 0;
  got = sim_app_ask(&pool, "viewtree", &silent);
  check(!got && !silent, "nor is one without a shim", got);
  free(got);
}

static void *ask_one(void *arg) {
  bool *silent = (bool *)arg;
  char *got = sim_app_ask(&pool, "viewtree", silent);
  if (got) *silent = false;
  free(got);
  return NULL;
}

// The queue of a shim that hangs fills up: the questions that find no place in it are as silent as those in it.
static void check_full_queue(void) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in addr = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t len = sizeof(addr);
  if (bind(fd, (struct sockaddr *)&addr, len) || listen(fd, 8) || getsockname(fd, (struct sockaddr *)&addr, &len)) exit(9);
  pool = (struct ApksimSimPool){.shim = true, .app = getpid(), .port = ntohs(addr.sin_port)};
  enum { MANY = 14 };
  pthread_t th[MANY];
  bool silent[MANY] = {false};
  asked = 0;
  started = clock_ms();
  for (int i = 0; i < MANY; i++) pthread_create(&th[i], NULL, ask_one, &silent[i]);
  int count = 0;
  for (int i = 0; i < MANY; i++) {
    pthread_join(th[i], NULL);
    count += silent[i];
  }
  int64_t took = clock_ms() - started;
  char got[64];
  snprintf(got, sizeof(got), "%d of %d silent", count, MANY);
  check(count == MANY && took < SIM_APP_REPLY_MS * 2, "all questions to a shim that never accepts are silent, in time", got);
  close(fd);

  bool one = true;
  started = clock_ms();
  char *reply = sim_app_ask(&pool, "viewtree", &one);
  check(!reply && !one && clock_ms() - started < SIM_APP_REPLY_MS, "a refused connection is not silence", reply);
  free(reply);
}

static void check_wait(void) {
  char why[64] = "";
  start((App){.reply = "MainController", .early = "none", .ready_ms = 300, .port_after_ms = 150});
  bool ok = sim_app_wait_window(&pool, 5000, why, sizeof(why));
  int64_t took = clock_ms() - started;
  check(ok && took >= 300 && took < 3000, "the wait lasts until the app has started and has a window", why);

  start((App){.reply = "MainController", .busy_ms = SIM_APP_REPLY_MS * 3 / 2});
  ok = sim_app_wait_window(&pool, SIM_APP_REPLY_MS * 4, why, sizeof(why));
  check(ok && asked == 1, "it does not ask again while the app is busy", why);

  start((App){.reply = "none"});
  ok = sim_app_wait_window(&pool, 400, why, sizeof(why));
  took = clock_ms() - started;
  check(!ok && took >= 400 && took < 1500 && !strcmp(why, "it has no window"), "an app that never has one is given up on", why);

  start((App){.reply = "x", .busy_ms = 1500});
  ok = sim_app_wait_window(&pool, 400, why, sizeof(why));
  check(!ok && !strcmp(why, "its main thread does not answer"), "so is one that hangs", why);

  start((App){.reply = "x", .port_after_ms = 1500});
  ok = sim_app_wait_window(&pool, 400, why, sizeof(why));
  check(!ok && !strcmp(why, "it has not started"), "and one that never starts", why);

  start((App){.reply = "none"});
  pool.app = fork();
  if (pool.app == 0) _exit(0);
  waitpid(pool.app, NULL, 0);
  ok = sim_app_wait_window(&pool, 5000, why, sizeof(why));
  took = clock_ms() - started;
  check(!ok && took < 1500 && !strcmp(why, "it has ended"), "an app that ended is not waited for", why);

  pool.shim = false;
  check(sim_app_wait_window(&pool, 5000, why, sizeof(why)) && clock_ms() - started < 1500, "nor one without a shim", why);
}

int main(void) {
  signal(SIGPIPE, SIG_IGN);
  check_ask();
  stop();
  check_full_queue();
  check_wait();
  stop();
  printf("sim_app_test: %s\n", failures ? "FAILED" : "PASS");
  return failures ? 1 : 0;
}
