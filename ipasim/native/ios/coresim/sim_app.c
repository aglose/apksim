#include "sim_app.h"

#include "sim_limits.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define SIM_APP_REPLY_MAX (4u * 1024 * 1024)

static int64_t now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static bool limit_socket(int fd, int option, int64_t ms) {
  struct timeval tv;
  tv.tv_sec = ms / 1000;
  tv.tv_usec = (ms % 1000) * 1000;
  return ms > 0 && setsockopt(fd, SOL_SOCKET, option, &tv, sizeof(tv)) == 0;
}

// Connects within the time left. A shim that is stuck in an earlier question accepts no more, and once its queue is full
// the kernel leaves a connect without an answer: that is silence, and SO_SNDTIMEO does not end it on macOS.
static bool connect_until(int fd, const struct sockaddr_in *addr, int64_t end, bool *silent) {
  int flags = fcntl(fd, F_GETFL, 0);
  if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) != 0) return false;
  int error = connect(fd, (const struct sockaddr *)addr, sizeof(*addr)) == 0 ? 0 : errno;
  if (error == EINPROGRESS || error == EINTR) {
    struct pollfd p = {.fd = fd, .events = POLLOUT};
    int ready;
    do {
      int64_t left = end - now_ms();
      ready = poll(&p, 1, left > 0 ? (int)left : 0);
    } while (ready < 0 && errno == EINTR);
    socklen_t len = sizeof(error);
    if (ready == 0) error = ETIMEDOUT;
    else if (ready < 0 || getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &len) != 0) error = errno;
  }
  *silent = error == ETIMEDOUT;
  return error == 0 && fcntl(fd, F_SETFL, flags) == 0;
}

static bool send_line(int fd, const char *cmd) {
  size_t len = strlen(cmd);
  char *wire = (char *)malloc(len + 1);
  if (!wire) return false;
  memcpy(wire, cmd, len);
  wire[len] = '\n';
  size_t off = 0;
  while (off < len + 1) {
    ssize_t n = write(fd, wire + off, len + 1 - off);
    if (n > 0) off += (size_t)n;
    else if (n < 0 && errno == EINTR) continue;
    else break;
  }
  free(wire);
  return off == len + 1;
}

static char *ask(const ApksimSimPool *pool, const char *cmd, int64_t limit_ms, bool *silent) {
  *silent = false;
  int port = sim_pool_shim_port(pool);
  if (port <= 0) return NULL;
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return NULL;
#ifdef SO_NOSIGPIPE
  int one = 1;
  (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
  int64_t end = now_ms() + limit_ms;
  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  addr.sin_port = htons((uint16_t)port);
  if (!connect_until(fd, &addr, end, silent) || !limit_socket(fd, SO_SNDTIMEO, limit_ms) || !send_line(fd, cmd)) {
    close(fd);
    return NULL;
  }

  size_t cap = 8192, used = 0;
  char *buf = (char *)malloc(cap);
  bool complete = false;
  while (buf) {
    if (used + 4096 > cap) {
      if (cap >= SIM_APP_REPLY_MAX) break;
      char *grown = (char *)realloc(buf, cap * 2);
      if (!grown) break;
      buf = grown;
      cap *= 2;
    }
    if (!limit_socket(fd, SO_RCVTIMEO, end - now_ms())) {
      *silent = true;
      break;
    }
    ssize_t n = read(fd, buf + used, cap - 1 - used);
    if (n > 0) {
      used += (size_t)n;
    } else if (n < 0 && errno == EINTR) {
      continue;
    } else {
      complete = (n == 0);  // the shim ends a reply by closing
      *silent = (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK));
      break;
    }
  }
  close(fd);
  if (!buf || used == 0 || !complete) {
    free(buf);
    return NULL;
  }
  buf[used] = '\0';
  return buf;
}

char *sim_app_ask(const ApksimSimPool *pool, const char *cmd, bool *silent) {
  bool ignored = false;
  if (!silent) silent = &ignored;
  *silent = false;
  if (!pool || !cmd || !cmd[0]) return NULL;
  return ask(pool, cmd, SIM_APP_REPLY_MS, silent);
}

bool sim_app_wait_window(const ApksimSimPool *pool, int limit_ms, char *why, size_t why_cap) {
  if (!sim_pool_has_shim(pool)) return true;
  int64_t end = now_ms() + limit_ms;
  snprintf(why, why_cap, "it has not started");
  for (;;) {
    int64_t left = end - now_ms();
    if (left <= 0) return false;
    bool silent = false;
    char *reply = ask(pool, "activity", left, &silent);
    bool window = reply && strcmp(reply, "none") != 0;
    if (reply) snprintf(why, why_cap, "it has no window");
    else if (silent) snprintf(why, why_cap, "its main thread does not answer");
    free(reply);
    if (window) return true;
    pid_t pid = sim_pool_app_pid(pool);
    if (pid > 0 && kill(pid, 0) != 0 && errno == ESRCH) {
      snprintf(why, why_cap, "it has ended");
      return false;
    }
    usleep(50 * 1000);
  }
}
