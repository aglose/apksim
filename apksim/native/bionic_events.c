// Linux's event plumbing for ELF code on macOS: pipe2, eventfd (on a pipe) and epoll (on kqueue), as Dart's event
// handler (every Flutter app) and Rust's mio use them; inotify is bionic_inotify.c's. Linux's own image has glibc's. Each check is in
// testapks/loader-fixture (`pipe2`, `eventfd`, `epoll`); docs/internals/native.md says what is not done.
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

void bionic_set_errno(int host);
int bionic_keeps_output(int oldfd, int newfd);  // bionic_common.c

// Android's (Linux arm64's) flag values.
#define A_O_NONBLOCK 04000
#define A_O_CLOEXEC 02000000

static int fd_flags(int fd, int flags) {
  if ((flags & A_O_NONBLOCK) && fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) < 0) return -1;
  if ((flags & A_O_CLOEXEC) && fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) return -1;
  return 0;
}

// ---------------------------------------------------------------- pipe2

static int s_pipe2(int fds[2], int flags) {
  if (flags & ~(A_O_NONBLOCK | A_O_CLOEXEC)) { bionic_set_errno(EINVAL); return -1; }
  int p[2];
  if (pipe(p)) { bionic_set_errno(errno); return -1; }
  if (fd_flags(p[0], flags) || fd_flags(p[1], flags)) {
    int e = errno;
    close(p[0]);
    close(p[1]);
    bionic_set_errno(e);
    return -1;
  }
  fds[0] = p[0];
  fds[1] = p[1];
  return 0;
}

// ---------------------------------------------------------------- eventfd

// The counter lives here; the fd the app holds is one end of a socket pair whose other end sends it a byte at every
// write that adds to the counter (so an edge-triggered epoll sees each one, as on Linux) and whose bytes are drained
// when the counter goes back to zero, so poll, select, epoll and ALooper see it readable exactly while it is not, and
// always writable (a pipe's read end never is). read and write of ELF code come through
// s_read/s_write, which check a byte per fd before anything else.
#define A_EFD_SEMAPHORE 1
#define EFD_FDS 65536
typedef struct EventFd {
  int rd, wr, semaphore, waiters, dead;
  uint64_t count;
  pthread_mutex_t mu;
  pthread_cond_t cv;
  struct EventFd *next;
} EventFd;
static unsigned char efd_mark[EFD_FDS];
static EventFd *efds;
static pthread_mutex_t efd_mu = PTHREAD_MUTEX_INITIALIZER;

static int s_eventfd(unsigned initval, int flags) {
  if (flags & ~(A_EFD_SEMAPHORE | A_O_NONBLOCK | A_O_CLOEXEC)) { bionic_set_errno(EINVAL); return -1; }
  int p[2];
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, p)) { bionic_set_errno(errno); return -1; }
  if (p[0] >= EFD_FDS || fd_flags(p[0], flags) || fcntl(p[1], F_SETFD, FD_CLOEXEC) < 0) {
    int e = p[0] >= EFD_FDS ? EMFILE : errno;
    close(p[0]);
    close(p[1]);
    bionic_set_errno(e);
    return -1;
  }
  EventFd *e = calloc(1, sizeof *e);
  if (!e) { close(p[0]); close(p[1]); bionic_set_errno(ENOMEM); return -1; }
  e->rd = p[0];
  e->wr = p[1];
  e->semaphore = flags & A_EFD_SEMAPHORE;
  e->count = initval;
  pthread_mutex_init(&e->mu, NULL);
  pthread_cond_init(&e->cv, NULL);
  if (initval) { ssize_t w = send(e->wr, "", 1, MSG_DONTWAIT); (void)w; }
  pthread_mutex_lock(&efd_mu);
  e->next = efds;
  efds = e;
  efd_mark[e->rd] = 1;
  pthread_mutex_unlock(&efd_mu);
  return e->rd;
}

// The eventfd behind fd, with its waiters count raised (efd_put lowers it); NULL if fd is not one.
static EventFd *efd_get(int fd) {
  if ((unsigned)fd >= EFD_FDS || !efd_mark[fd]) return NULL;
  pthread_mutex_lock(&efd_mu);
  EventFd *e = efds;
  while (e && e->rd != fd) e = e->next;
  if (e) {
    pthread_mutex_lock(&e->mu);
    e->waiters++;
  }
  pthread_mutex_unlock(&efd_mu);
  return e;
}
static void efd_put(EventFd *e) {
  int last = --e->waiters == 0 && e->dead;
  pthread_mutex_unlock(&e->mu);
  if (last) {
    pthread_mutex_destroy(&e->mu);
    pthread_cond_destroy(&e->cv);
    free(e);
  }
}
static int nonblocking(int fd) { return (fcntl(fd, F_GETFL) & O_NONBLOCK) != 0; }

static ssize_t efd_read(EventFd *e, void *buf, size_t n) {
  if (n < 8) { efd_put(e); bionic_set_errno(EINVAL); return -1; }
  while (!e->count) {
    if (e->dead) { efd_put(e); bionic_set_errno(EBADF); return -1; }
    if (nonblocking(e->rd)) { efd_put(e); bionic_set_errno(EAGAIN); return -1; }
    pthread_cond_wait(&e->cv, &e->mu);
  }
  uint64_t v = e->semaphore ? 1 : e->count;
  e->count -= v;
  if (!e->count) {
    char drain[256];
    while (recv(e->rd, drain, sizeof drain, MSG_DONTWAIT) > 0) {
    }
  }
  pthread_cond_broadcast(&e->cv);
  efd_put(e);
  memcpy(buf, &v, 8);
  return 8;
}
static ssize_t efd_write(EventFd *e, const void *buf, size_t n) {
  uint64_t v;
  if (n < 8) { efd_put(e); bionic_set_errno(EINVAL); return -1; }
  memcpy(&v, buf, 8);
  if (v == UINT64_MAX) { efd_put(e); bionic_set_errno(EINVAL); return -1; }
  while (UINT64_MAX - 1 - e->count < v) {  // the counter's limit is 2^64 - 2
    if (e->dead) { efd_put(e); bionic_set_errno(EBADF); return -1; }
    if (nonblocking(e->rd)) { efd_put(e); bionic_set_errno(EAGAIN); return -1; }
    pthread_cond_wait(&e->cv, &e->mu);
  }
  if (v) {
    ssize_t w = send(e->wr, "", 1, MSG_DONTWAIT);  // a full buffer is still readable: no edge lost but this one
    (void)w;
    e->count += v;
    pthread_cond_broadcast(&e->cv);
  }
  efd_put(e);
  return 8;
}

int timerfd_settled(int fd);  // bionic.c
int inotify_reads(int fd, void *buf, size_t n, ssize_t *r);  // bionic_inotify.c
void inotify_closing(int fd);
void *inotify_lookup(const char *name);
ssize_t events_read(int fd, void *buf, size_t n) {
  EventFd *e = efd_get(fd);
  if (e) return efd_read(e, buf, n);
  ssize_t r;
  if (inotify_reads(fd, buf, n, &r)) return r;
  r = read(fd, buf, n);
  if (r < 0 && errno == EAGAIN) {
    if (timerfd_settled(fd)) r = read(fd, buf, n);
    else errno = EAGAIN;
  }
  if (r < 0) bionic_set_errno(errno);  // Android code may have cleared its errno before the call (bionic_net.c)
  return r;
}
ssize_t events_write(int fd, const void *buf, size_t n) {
  EventFd *e = efd_get(fd);
  ssize_t r = e ? efd_write(e, buf, n) : write(fd, buf, n);
  if (r < 0) bionic_set_errno(errno);
  return r;
}

static void eventfd_closing(int fd) {
  if ((unsigned)fd >= EFD_FDS || !efd_mark[fd]) return;
  pthread_mutex_lock(&efd_mu);
  EventFd **p = &efds, *e = NULL;
  while (*p && (*p)->rd != fd) p = &(*p)->next;
  if (*p) {
    e = *p;
    *p = e->next;
    efd_mark[fd] = 0;
    pthread_mutex_lock(&e->mu);
    e->waiters++;
  }
  pthread_mutex_unlock(&efd_mu);
  if (!e) return;
  close(e->wr);
  e->dead = 1;
  pthread_cond_broadcast(&e->cv);
  efd_put(e);
}
static int s_eventfd_read(int fd, uint64_t *v) { return events_read(fd, v, sizeof *v) == sizeof *v ? 0 : -1; }
static int s_eventfd_write(int fd, uint64_t v) { return events_write(fd, &v, sizeof v) == sizeof v ? 0 : -1; }

// ---------------------------------------------------------------- epoll

// An epoll instance is a kqueue. Each registered fd gets an EVFILT_READ knote (for EPOLLIN or EPOLLRDHUP) and an
// EVFILT_WRITE one (EPOLLOUT); udata carries the caller's epoll_data, so a wait needs no lookup for it. EPOLLET is
// EV_CLEAR, EPOLLONESHOT is EV_DISPATCH (and the fd's other knote is disabled once one fires). This side keeps
// what was asked per fd, for EEXIST/ENOENT and to report only that.
#define A_EPOLLIN 0x001
#define A_EPOLLPRI 0x002
#define A_EPOLLOUT 0x004
#define A_EPOLLERR 0x008
#define A_EPOLLHUP 0x010
#define A_EPOLLRDHUP 0x2000
#define A_EPOLLONESHOT (1u << 30)
#define A_EPOLLET (1u << 31)
#define A_EPOLL_CLOEXEC A_O_CLOEXEC

typedef struct { uint32_t events; uint32_t pad; uint64_t data; } AEpollEvent;  // arm64: not packed
typedef struct { uint32_t events; unsigned char added, sock; } EpReg;
// One per kqueue. A duplicate of the descriptor (dup, fcntl F_DUPFD: a Rust async runtime keeps one as its registry)
// is the same instance, as the same kqueue is behind it: each descriptor has an Epoll, and they share this.
typedef struct EpShared {
  int cap;
  EpReg *regs;  // by fd
  int refs;
} EpShared;
typedef struct Epoll {
  int kq;
  EpShared *s;
  struct Epoll *next;
} Epoll;
static Epoll *epolls;
static pthread_mutex_t ep_mu = PTHREAD_MUTEX_INITIALIZER;

static int ep_create(int flags) {
  if (flags & ~A_EPOLL_CLOEXEC) { bionic_set_errno(EINVAL); return -1; }
  int kq = kqueue();
  if (kq < 0) { bionic_set_errno(errno); return -1; }
  if (flags & A_EPOLL_CLOEXEC) fcntl(kq, F_SETFD, FD_CLOEXEC);
  Epoll *ep = calloc(1, sizeof *ep);
  EpShared *shared = calloc(1, sizeof *shared);
  if (!ep || !shared) { free(ep); free(shared); close(kq); bionic_set_errno(ENOMEM); return -1; }
  ep->kq = kq;
  ep->s = shared;
  shared->refs = 1;
  pthread_mutex_lock(&ep_mu);
  ep->next = epolls;
  epolls = ep;
  pthread_mutex_unlock(&ep_mu);
  return kq;
}
static int s_epoll_create1(int flags) { return ep_create(flags); }
static int s_epoll_create(int size) {
  if (size <= 0) { bionic_set_errno(EINVAL); return -1; }
  return ep_create(0);
}
static Epoll *ep_find_locked(int epfd) {
  for (Epoll *e = epolls; e; e = e->next)
    if (e->kq == epfd) return e;
  return NULL;
}

static void ep_closing(int fd) {
  pthread_mutex_lock(&ep_mu);
  for (Epoll **p = &epolls; *p;) {
    Epoll *e = *p;
    if (e->kq == fd) {
      *p = e->next;
      if (--e->s->refs == 0) {
        free(e->s->regs);
        free(e->s);
      }
      free(e);
      continue;
    }
    if (fd >= 0 && fd < e->s->cap) e->s->regs[fd].added = 0;  // the kernel drops a closed fd's knotes, as epoll forgets it
    p = &e->next;
  }
  pthread_mutex_unlock(&ep_mu);
}

// [copy] is a new descriptor for what [fd] is (dup, dup2, fcntl F_DUPFD), or -1 when that failed: of an epoll
// descriptor, the same instance. Returns [copy]. An eventfd's duplicate is not one here (its counter is by descriptor).
int events_duplicated(int fd, int copy) {
  if (copy < 0 || copy == fd) return copy;
  int saved = errno;
  pthread_mutex_lock(&ep_mu);
  Epoll *e = ep_find_locked(fd);
  if (e) {
    Epoll *d = calloc(1, sizeof *d);
    if (d) {
      d->kq = copy;
      d->s = e->s;
      d->s->refs++;
      d->next = epolls;
      epolls = d;
    }
  }
  pthread_mutex_unlock(&ep_mu);
  errno = saved;
  return copy;
}

static int s_epoll_ctl(int epfd, int op, int fd, AEpollEvent *ev) {
  struct stat st;
  if (fstat(epfd, &st) || fstat(fd, &st)) { bionic_set_errno(EBADF); return -1; }
  if (op < 1 || op > 3 || (op != 2 && !ev)) { bionic_set_errno(op < 1 || op > 3 ? EINVAL : EFAULT); return -1; }
  if (S_ISREG(st.st_mode) || S_ISDIR(st.st_mode)) { bionic_set_errno(EPERM); return -1; }
  pthread_mutex_lock(&ep_mu);
  Epoll *e = ep_find_locked(epfd);
  // A duplicate names the same epoll instance. Reject it before looking up a registration,
  // even for DEL and MOD, where we would otherwise return ENOENT without reaching kqueue.
  Epoll *target = ep_find_locked(fd);
  if (!e || (target && target->s == e->s)) {
    pthread_mutex_unlock(&ep_mu);
    bionic_set_errno(EINVAL);
    return -1;
  }
  if (fd >= e->s->cap) {
    int cap = e->s->cap ? e->s->cap : 64;
    while (cap <= fd) cap *= 2;
    EpReg *r = realloc(e->s->regs, cap * sizeof *r);
    if (!r) { pthread_mutex_unlock(&ep_mu); bionic_set_errno(ENOMEM); return -1; }
    memset(r + e->s->cap, 0, (cap - e->s->cap) * sizeof *r);
    e->s->regs = r;
    e->s->cap = cap;
  }
  EpReg *reg = &e->s->regs[fd];
  if (op == 1 && reg->added) { pthread_mutex_unlock(&ep_mu); bionic_set_errno(EEXIST); return -1; }
  if (op != 1 && !reg->added) { pthread_mutex_unlock(&ep_mu); bionic_set_errno(ENOENT); return -1; }
  struct kevent ch[2];
  int n = 0, err = 0;
  if (op == 2) {
    EV_SET(&ch[n++], fd, EVFILT_READ, EV_DELETE | EV_RECEIPT, 0, 0, NULL);
    EV_SET(&ch[n++], fd, EVFILT_WRITE, EV_DELETE | EV_RECEIPT, 0, 0, NULL);
    reg->added = 0;
  } else {
    uint32_t want = ev->events;
    void *udata = (void *)(uintptr_t)ev->data;
    unsigned short flags = EV_ADD | EV_ENABLE | EV_RECEIPT | (want & A_EPOLLET ? EV_CLEAR : 0) | (want & A_EPOLLONESHOT ? EV_DISPATCH : 0);
    // EPOLLRDHUP means something on a socket only; on another fd without EPOLLIN it would fire for data nobody asked for.
    int rd = (want & A_EPOLLIN) || ((want & A_EPOLLRDHUP) && S_ISSOCK(st.st_mode)), wr = (want & A_EPOLLOUT) != 0;
    // EPOLLRDHUP without EPOLLIN: a socket's knote fires only at end of stream.
    unsigned fflags = !(want & A_EPOLLIN) && S_ISSOCK(st.st_mode) ? NOTE_LOWAT : 0;
    if (rd) EV_SET(&ch[n++], fd, EVFILT_READ, flags, fflags, fflags ? INT32_MAX : 0, udata);
    else if (op == 3) EV_SET(&ch[n++], fd, EVFILT_READ, EV_DELETE | EV_RECEIPT, 0, 0, NULL);
    if (wr) EV_SET(&ch[n++], fd, EVFILT_WRITE, flags, 0, 0, udata);
    else if (op == 3) EV_SET(&ch[n++], fd, EVFILT_WRITE, EV_DELETE | EV_RECEIPT, 0, 0, NULL);
    struct kevent out[2];
    static const struct timespec zero = {0, 0};
    int got = n ? kevent(e->kq, ch, n, out, 2, &zero) : 0;  // events no filter stands for (0, EPOLLPRI): nothing to add
    // A filter the fd cannot have (EVFILT_WRITE on a pipe's read end) is refused by kqueue; epoll takes it and
    // never reports it. Only a refusal of every filter asked for is an error.
    int asked = 0, refused = 0;
    for (int i = 0; i < got; i++) {
      if (!(out[i].flags & EV_ERROR) || !out[i].data) continue;
      if (ch[i].flags & EV_DELETE) continue;
      refused++;
      err = (int)out[i].data;
    }
    asked = rd + wr;
    if (got < 0) err = errno;
    else if (!asked || refused < asked) err = 0;
    if (err) { pthread_mutex_unlock(&ep_mu); bionic_set_errno(err); return -1; }
    reg->events = want;
    reg->added = 1;
    reg->sock = S_ISSOCK(st.st_mode);
    pthread_mutex_unlock(&ep_mu);
    return 0;
  }
  struct kevent out[2];
  static const struct timespec zero = {0, 0};
  kevent(e->kq, ch, n, out, 2, &zero);
  pthread_mutex_unlock(&ep_mu);
  return 0;
}

static int64_t now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static int ep_disable(int kq, struct kevent *dis, int n) {
  struct kevent r[64];
  static const struct timespec zero = {0, 0};
  kevent(kq, dis, n, r, n, &zero);
  return 0;
}

static int s_epoll_wait(int epfd, AEpollEvent *events, int maxevents, int timeout) {
  if (maxevents <= 0) { bionic_set_errno(EINVAL); return -1; }
  struct stat st;
  if (fstat(epfd, &st)) { bionic_set_errno(EBADF); return -1; }
  pthread_mutex_lock(&ep_mu);
  int ok = ep_find_locked(epfd) != NULL;
  pthread_mutex_unlock(&ep_mu);
  if (!ok) { bionic_set_errno(EINVAL); return -1; }
  struct kevent stackbuf[64], *kev = maxevents <= 64 ? stackbuf : malloc(maxevents * sizeof *kev);
  if (!kev) { bionic_set_errno(ENOMEM); return -1; }
  int64_t deadline = timeout >= 0 ? now_ms() + timeout : 0;
  int out = 0;
  for (;;) {
    struct timespec ts, *tp = NULL;
    if (timeout >= 0) {
      int64_t left = deadline - now_ms();
      if (left < 0) left = 0;
      ts.tv_sec = left / 1000;
      ts.tv_nsec = (left % 1000) * 1000000;
      tp = &ts;
    }
    // At most maxevents knotes, so the merged events fit: an edge-triggered event not taken would be lost.
    int n = kevent(epfd, NULL, 0, kev, maxevents, tp);
    if (n < 0) {
      int e = errno;
      if (kev != stackbuf) free(kev);
      bionic_set_errno(e);
      return -1;
    }
    pthread_mutex_lock(&ep_mu);
    Epoll *ep = ep_find_locked(epfd);
    struct kevent dis[64];
    int ndis = 0;
    for (int i = 0; ep && i < n; i++) {
      int fd = (int)kev[i].ident;
      if (kev[i].flags & EV_ERROR) continue;
      if (fd >= ep->s->cap || !ep->s->regs[fd].added) continue;  // deleted or closed since
      EpReg *reg = &ep->s->regs[fd];
      uint32_t bits = 0;
      int eof = (kev[i].flags & EV_EOF) != 0;
      if (kev[i].filter == EVFILT_READ) {
        if (reg->sock) bits |= (kev[i].data > 0 || eof ? A_EPOLLIN : 0) | (eof ? A_EPOLLRDHUP : 0);
        else bits |= (kev[i].data > 0 ? A_EPOLLIN : 0) | (eof ? A_EPOLLHUP : 0);  // a pipe with no writer
        if (eof && kev[i].fflags) bits |= A_EPOLLERR;
      } else if (kev[i].filter == EVFILT_WRITE) {
        bits |= A_EPOLLOUT;
        if (eof) bits |= reg->sock ? A_EPOLLHUP : A_EPOLLERR;  // a pipe with no reader is EPOLLERR on Linux
      }
      bits &= reg->events | A_EPOLLHUP | A_EPOLLERR;
      if (!bits) continue;
      int j = 0;
      while (j < out && events[j].pad != (uint32_t)fd) j++;  // pad holds the fd until the end
      if (j == out) {
        events[out].events = 0;
        events[out].pad = (uint32_t)fd;
        events[out].data = (uint64_t)(uintptr_t)kev[i].udata;
        out++;
      }
      events[j].events |= bits;
      if (reg->events & A_EPOLLONESHOT) {
        // EV_DISPATCH disabled this knote; the fd's other one waits too until EPOLL_CTL_MOD.
        EV_SET(&dis[ndis++], fd, kev[i].filter == EVFILT_READ ? EVFILT_WRITE : EVFILT_READ, EV_DISABLE | EV_RECEIPT, 0, 0, NULL);
        if (ndis == 64) ndis = ep_disable(epfd, dis, ndis);
      }
    }
    if (ndis) ep_disable(epfd, dis, ndis);
    pthread_mutex_unlock(&ep_mu);
    if (out || n == 0 || !ep) break;
    if (timeout >= 0 && now_ms() >= deadline) break;
  }
  for (int i = 0; i < out; i++) events[i].pad = 0;
  if (kev != stackbuf) free(kev);
  return out;
}
// The signal mask is the JVM's (see sigaction): waiting with another one would change nothing a library expects.
static int s_epoll_pwait(int epfd, AEpollEvent *events, int maxevents, int timeout, const void *sigmask) {
  return s_epoll_wait(epfd, events, maxevents, timeout);
}

// ---------------------------------------------------------------- table

// From the close shim (bionic_net.c's net_close, which every close of ELF code goes through).
void events_closing(int fd) {
  eventfd_closing(fd);
  ep_closing(fd);
  inotify_closing(fd);
}

// dup2 over an eventfd or an epoll fd (or a watched one) closes it, as close does.
static int s_dup2(int oldfd, int newfd) {
  if (bionic_keeps_output(oldfd, newfd)) return newfd;
  if (oldfd != newfd && fcntl(oldfd, F_GETFD) >= 0) events_closing(newfd);
  int r = events_duplicated(oldfd, dup2(oldfd, newfd));
  if (r < 0) bionic_set_errno(errno);
  return r;
}
static int s_dup3(int oldfd, int newfd, int flags) {
  if (oldfd == newfd || (flags & ~02000000)) return bionic_set_errno(EINVAL), -1;
  if (bionic_keeps_output(oldfd, newfd)) return newfd;
  int r = s_dup2(oldfd, newfd);
  if (r >= 0 && flags) fcntl(r, F_SETFD, FD_CLOEXEC);
  return r;
}
static int s_dup(int fd) {
  int r = events_duplicated(fd, dup(fd));
  if (r < 0) bionic_set_errno(errno);
  return r;
}

typedef struct { const char *name; void *fn; } Entry;
#define E(a, b) {a, (void *)b}
static const Entry table[] = {
    E("pipe2", s_pipe2), E("eventfd", s_eventfd), E("eventfd_read", s_eventfd_read), E("eventfd_write", s_eventfd_write), E("read", events_read), E("write", events_write), E("dup", s_dup), E("dup2", s_dup2), E("dup3", s_dup3),
    E("epoll_create", s_epoll_create), E("epoll_create1", s_epoll_create1), E("epoll_ctl", s_epoll_ctl),
    E("epoll_wait", s_epoll_wait), E("epoll_pwait", s_epoll_pwait),
};

void *events_lookup(const char *name) {
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++)
    if (!strcmp(table[i].name, name)) return table[i].fn;
  return inotify_lookup(name);
}
