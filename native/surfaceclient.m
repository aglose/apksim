// The host's side of `surfacewatch`: surfaceclient.h says how to use it, docs/shared-surfaces.md what goes over the
// wire and why. The ring's Mach rights arrive on a service this client checks in under a random name; each ring
// message is checked to come from the instance (its audit token's pid against the pid the instance gave on the same
// control connection), since any process of the user could look the name up and send a screen of its own.
#import <Foundation/Foundation.h>
#include "surfaceclient.h"
#include <arpa/inet.h>
#include <bsm/libbsm.h>
#include <errno.h>
#include <mach/mach.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <servers/bootstrap.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#define RING 4         // the instance's ring (native/sharedsurface.m)
#define MSG_ID 0x51u

struct ApksimSurfaceClient {
  int fd;
  mach_port_t recv;
  int pid;
  IOSurfaceRef ring[RING];
  int gen, w, h;
  char buf[4096];
  size_t len;
};

typedef struct {
  mach_msg_header_t header;
  mach_msg_body_t body;
  mach_msg_port_descriptor_t ports[RING];
  int32_t gen, w, h, count;
  mach_msg_audit_trailer_t trailer;
} RingRcv;

static void fail(char *err, size_t n, const char *fmt, ...) {
  if (!err || !n) return;
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(err, n, fmt, ap);
  va_end(ap);
}

static int64_t nowMs(void) {
  struct timeval tv;
  gettimeofday(&tv, NULL);
  return (int64_t)tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

// One line from the connection, without its newline. 1, 0 on a timeout, -1 at its end.
static int readLine(ApksimSurfaceClient *c, char *line, size_t n, int timeoutMs) {
  int64_t end = timeoutMs < 0 ? -1 : nowMs() + timeoutMs;
  for (;;) {
    char *nl = memchr(c->buf, '\n', c->len);
    if (nl) {
      size_t k = (size_t)(nl - c->buf);
      size_t m = k < n - 1 ? k : n - 1;
      memcpy(line, c->buf, m);
      line[m] = 0;
      if (m && line[m - 1] == '\r') line[m - 1] = 0;
      memmove(c->buf, nl + 1, c->len - k - 1);
      c->len -= k + 1;
      return 1;
    }
    if (c->len == sizeof c->buf) return -1;  // no line is this long
    int wait = -1;
    if (end >= 0) {
      int64_t left = end - nowMs();
      if (left <= 0) return 0;
      wait = (int)left;
    }
    struct pollfd p = {c->fd, POLLIN, 0};
    int r = poll(&p, 1, wait);
    if (r < 0 && errno == EINTR) continue;
    if (r == 0) return 0;
    if (r < 0) return -1;
    ssize_t got = read(c->fd, c->buf + c->len, sizeof c->buf - c->len);
    if (got <= 0) return -1;
    c->len += (size_t)got;
  }
}

static int sendLine(ApksimSurfaceClient *c, const char *line) {
  size_t n = strlen(line);
  while (n) {
    ssize_t w = write(c->fd, line, n);
    if (w < 0 && errno == EINTR) continue;
    if (w <= 0) return -1;
    line += w;
    n -= (size_t)w;
  }
  return 0;
}

static void freeRing(ApksimSurfaceClient *c) {
  for (int i = 0; i < RING; i++) {
    if (c->ring[i]) CFRelease(c->ring[i]);
    c->ring[i] = NULL;
  }
}

// The ring the instance just announced (`s GEN W H N`): its message is already on the port.
static int takeRing(ApksimSurfaceClient *c, int gen, int w, int h) {
  for (;;) {
    RingRcv m;
    memset(&m, 0, sizeof m);
    kern_return_t kr = mach_msg(&m.header,
                                MACH_RCV_MSG | MACH_RCV_TIMEOUT | MACH_RCV_TRAILER_TYPE(MACH_MSG_TRAILER_FORMAT_0) |
                                    MACH_RCV_TRAILER_ELEMENTS(MACH_RCV_TRAILER_AUDIT),
                                0, sizeof m, c->recv, 1000, MACH_PORT_NULL);
    if (kr == MACH_RCV_TOO_LARGE) continue;  // not ours (MACH_RCV_LARGE is off, so the kernel dropped it)
    if (kr != KERN_SUCCESS) {
      fprintf(stderr, "[surfaceclient] no ring message for generation %d: %s\n", gen, mach_error_string(kr));
      return -1;
    }
    int ok = m.header.msgh_id == MSG_ID && (m.header.msgh_bits & MACH_MSGH_BITS_COMPLEX) &&
             m.body.msgh_descriptor_count == RING && m.count == RING &&
             m.header.msgh_size == offsetof(RingRcv, trailer);
    int sender = audit_token_to_pid(m.trailer.msgh_audit);
    if (!ok || sender != c->pid) {
      if (sender != c->pid)
        fprintf(stderr, "[surfaceclient] a ring message from pid %d, not the instance's %d: dropped\n", sender, c->pid);
      mach_msg_destroy(&m.header);
      if (sender != c->pid) return -1;  // someone else knows the name: stop trusting the port
      continue;
    }
    if (m.gen != gen || m.w != w || m.h != h) {  // an older ring the instance replaced: its rights go
      mach_msg_destroy(&m.header);
      continue;
    }
    freeRing(c);
    int found = 1;
    for (int i = 0; i < RING; i++) {
      c->ring[i] = IOSurfaceLookupFromMachPort(m.ports[i].name);
      mach_port_deallocate(mach_task_self(), m.ports[i].name);
      found &= c->ring[i] != NULL;
    }
    if (!found) {
      freeRing(c);
      return -1;
    }
    c->gen = gen;
    c->w = w;
    c->h = h;
    return 0;
  }
}

ApksimSurfaceClient *apksim_surface_attach(int controlPort, const char *token, char *err, size_t errLen) {
  ApksimSurfaceClient *c = calloc(1, sizeof *c);
  if (!c) return NULL;
  c->recv = MACH_PORT_NULL;
  c->fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(controlPort)};
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (c->fd < 0 || connect(c->fd, (struct sockaddr *)&a, sizeof a) != 0) {
    fail(err, errLen, "connect to port %d: %s", controlPort, strerror(errno));
    goto bad;
  }
  int one = 1;
  setsockopt(c->fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
  setsockopt(c->fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
  char line[512];
  if (token) {
    snprintf(line, sizeof line, "auth %s\n", token);
    if (sendLine(c, line) || readLine(c, line, sizeof line, 5000) != 1 || strncmp(line, "ok", 2)) {
      fail(err, errLen, "auth refused");
      goto bad;
    }
  }
  // The instance's pid, which the ring messages must come from.
  if (sendLine(c, "stats\n") || readLine(c, line, sizeof line, 10000) != 1) {
    fail(err, errLen, "no answer to stats");
    goto bad;
  }
  char *p = strstr(line, " pid=");
  c->pid = p ? atoi(p + 5) : 0;
  if (c->pid <= 0) {
    fail(err, errLen, "no pid in: %s", line);
    goto bad;
  }
  char name[128];
  snprintf(name, sizeof name, "dev.apksim.surfaces.%d.%08x%08x", getpid(), arc4random(), arc4random());
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  kern_return_t kr = bootstrap_check_in(bootstrap_port, name, &c->recv);
#pragma clang diagnostic pop
  if (kr != KERN_SUCCESS) {
    fail(err, errLen, "bootstrap_check_in: %s (%d)", bootstrap_strerror(kr), kr);
    c->recv = MACH_PORT_NULL;
    goto bad;
  }
  // A port queues 2 messages by default (measured), so a host busy across three quick size changes (a live resize
  // can change it every 100 ms) would have the instance's send time out and the feed end.
  mach_port_limits_t limits = {.mpl_qlimit = 16};
  mach_port_set_attributes(mach_task_self(), c->recv, MACH_PORT_LIMITS_INFO, (mach_port_info_t)&limits,
                           MACH_PORT_LIMITS_INFO_COUNT);
  snprintf(line, sizeof line, "surfacewatch %s\n", name);
  if (sendLine(c, line) || readLine(c, line, sizeof line, 10000) != 1 || strcmp(line, "ok surfacewatch") != 0) {
    fail(err, errLen, "instance: %s", line);
    goto bad;
  }
  return c;
bad:
  apksim_surface_close(c);
  return NULL;
}

int apksim_surface_next(ApksimSurfaceClient *c, ApksimSurfaceFrame *f, int timeoutMs) {
  int64_t end = timeoutMs < 0 ? -1 : nowMs() + timeoutMs;
  char line[256];
  for (;;) {
    int left = end < 0 ? -1 : (int)(end - nowMs() > 0 ? end - nowMs() : 0);
    int r = readLine(c, line, sizeof line, left);
    if (r <= 0) return r;
    if (line[0] == 's') {
      int gen, w, h, n;
      if (sscanf(line, "s %d %d %d %d", &gen, &w, &h, &n) != 4 || n != RING || takeRing(c, gen, w, h) != 0) return -1;
    } else if (line[0] == 'f') {
      long long seq, presentUs, dropped;
      int idx, copyUs;
      if (sscanf(line, "f %lld %d %lld %d %lld", &seq, &idx, &presentUs, &copyUs, &dropped) != 5) continue;
      if (idx < 0 || idx >= RING || !c->ring[idx]) return -1;
      f->surface = c->ring[idx];
      f->seq = seq;
      f->index = idx;
      f->gen = c->gen;
      f->width = c->w;
      f->height = c->h;
      f->presentUs = presentUs;
      f->copyUs = copyUs;
      f->dropped = dropped;
      return 1;
    }
  }
}

void apksim_surface_release(ApksimSurfaceClient *c, int64_t seq) {
  char line[48];
  snprintf(line, sizeof line, "r %lld\n", (long long)seq);
  sendLine(c, line);
}

int apksim_surface_pid(ApksimSurfaceClient *c) {
  return c->pid;
}

void apksim_surface_interrupt(ApksimSurfaceClient *c) {
  shutdown(c->fd, SHUT_RDWR);
}

void apksim_surface_close(ApksimSurfaceClient *c) {
  if (!c) return;
  if (c->fd >= 0) close(c->fd);
  if (c->recv != MACH_PORT_NULL) mach_port_mod_refs(mach_task_self(), c->recv, MACH_PORT_RIGHT_RECEIVE, -1);
  freeRing(c);
  free(c);
}
