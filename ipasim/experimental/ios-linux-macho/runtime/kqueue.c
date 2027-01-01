// kqueue(2) and kevent(2) on epoll: descriptors that can be read or written, timers and events of the app's own. A kqueue is an
// epoll descriptor, so it can be waited for and closed as any other.
#include "host.h"

#include <errno.h>
#include <pthread.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>

int apx_to_darwin(int e);  // libc.c

typedef struct { uintptr_t ident; int16_t filter; uint16_t flags; uint32_t fflags; intptr_t data; void *udata; } Kevent;
enum { READ = -1, WRITE = -2, TIMER = -7, USER = -10 };
enum { ADD = 1, DELETE = 2, ENABLE = 4, DISABLE = 8, ONESHOT = 0x10, CLEAR = 0x20, RECEIPT = 0x40, DISPATCH = 0x80, ERROR = 0x4000, END = 0x8000 };
enum { SECONDS = 1, USECONDS = 2, NSECONDS = 4, ABSOLUTE = 8, MACHTIME = 0x100 };  // of a timer
enum { TRIGGER = 0x01000000, FF_AND = 0x40000000, FF_OR = 0x80000000u, FF_COPY = 0xc0000000u, FF_BITS = 0x00ffffff };

typedef struct Note {
  Kevent e;
  int fd;  // the timer or the counter behind it, else the descriptor itself
  bool off, ready, always;  // disabled; triggered; a file, which epoll does not take and which can always be read
  dev_t dev;  // which file that is
  ino_t ino;
  struct Note *next;
} Note;
typedef struct Queue { int fd, numbers; Note *notes; } Queue;  // fd: the number that is in use now
typedef struct Number { int fd; Queue *q; struct Number *next; } Number;  // a queue has several after dup
static Number *numbers;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static void forget(Note **at) {
  Note *n = *at;
  *at = n->next;
  if (n->e.filter == TIMER || n->e.filter == USER) close(n->fd);
  free(n);
}
static Note **find(Queue *q, uintptr_t ident, int filter) {
  Note **at = &q->notes;
  while (*at && ((*at)->e.ident != ident || (*at)->e.filter != filter)) at = &(*at)->next;
  return at;
}
// A library closed the file of an `always` note, whose number may be another one's by now.
static bool is_gone(const Note *n) {
  struct stat s;
  return fstat(n->fd, &s) || s.st_dev != n->dev || s.st_ino != n->ino;
}
static bool is_open(int fd) { struct stat s; return !fstat(fd, &s); }
static Queue *queue_of(int fd) {
  Number *n = numbers;
  while (n && n->fd != fd) n = n->next;
  return n ? n->q : NULL;
}
// A closed queue is noticed when its number comes back.
static void number(int fd, Queue *q) {
  Number *n = numbers;
  while (n && n->fd != fd) n = n->next;
  if (!n) {
    if (!q) return;
    n = calloc(1, sizeof *n);
    *n = (Number){.fd = fd, .next = numbers};
    numbers = n;
  }
  Queue *was = n->q;
  if (q) q->numbers++;
  n->q = q;
  if (!was || --was->numbers) return;
  while (was->notes) forget(&was->notes);
  free(was);
}
static int sh_kqueue(void) {
  int fd = epoll_create1(EPOLL_CLOEXEC);
  if (fd < 0) return -1;
  Queue *q = calloc(1, sizeof *q);
  pthread_mutex_lock(&lock);
  number(fd, q);
  pthread_mutex_unlock(&lock);
  return fd;
}
// Whoever closes a descriptor takes back what was asked about it, also when a copy of it stays open, for which epoll would go on.
void apx_queue_closing(int fd) {
  pthread_mutex_lock(&lock);
  for (Number *n = numbers; n; n = n->next) {
    bool any = false;
    for (int filter = READ; n->q && filter >= WRITE; filter--) {
      Note **at = find(n->q, (uintptr_t)fd, filter);
      if (*at) forget(at), any = true;
    }
    for (Number *m = numbers; any && m; m = m->next)  // the queue may have closed some of its numbers
      if (m->q == n->q) epoll_ctl(m->fd, EPOLL_CTL_DEL, fd, NULL);
  }
  pthread_mutex_unlock(&lock);
}
int apx_queue_copied(int fd, int copy) {
  if (copy < 0 || copy == fd) return copy;
  pthread_mutex_lock(&lock);
  if (numbers) number(copy, queue_of(fd));
  pthread_mutex_unlock(&lock);
  return copy;
}

// One registration in epoll covers what is waited for on a descriptor.
static int arm(Queue *q, Note *n) {
  struct epoll_event e = {0};
  if (n->e.filter == TIMER || n->e.filter == USER) {
    e.events = n->off ? 0 : EPOLLIN;
    e.data.u64 = 1ull << 32 | (unsigned)n->fd;
  } else {
    Note *r = *find(q, n->e.ident, READ), *w = *find(q, n->e.ident, WRITE);
    e.data.u64 = (unsigned)n->fd;
    if (r && !r->off) e.events |= EPOLLIN | EPOLLRDHUP | (r->e.flags & CLEAR ? EPOLLET : 0);
    if (w && !w->off) e.events |= EPOLLOUT | (w->e.flags & CLEAR ? EPOLLET : 0);
  }
  if (!epoll_ctl(q->fd, EPOLL_CTL_MOD, n->fd, &e)) return 0;
  if (errno != ENOENT) return errno;
  return epoll_ctl(q->fd, EPOLL_CTL_ADD, n->fd, &e) ? errno : 0;
}
static int set_timer(Note *n) {
  int64_t count = n->e.data;
  int64_t ns = n->e.fflags & SECONDS ? count * 1000000000 : n->e.fflags & USECONDS ? count * 1000 : n->e.fflags & (NSECONDS | MACHTIME) ? count : count * 1000000;
  if (ns < 0) return EINVAL;
  if (n->e.fflags & ABSOLUTE) {  // a time of day, which does not come while the clock stands
    ns -= apx_wall_ns();
    if (ns > 0 && apx_clock_stands()) ns = 100ll * 366 * 86400 * 1000000000;
  }
  if (ns < 1) ns = 1;
  struct itimerspec t = {.it_value = {ns / 1000000000, ns % 1000000000}};
  if (!(n->e.flags & ONESHOT) && !(n->e.fflags & ABSOLUTE)) t.it_interval = t.it_value;
  return timerfd_settime(n->fd, 0, &t, NULL) ? errno : 0;
}
void apx_queues_clock_changed(void) {
  pthread_mutex_lock(&lock);
  for (Number *m = numbers; m; m = m->next)
    for (Note *n = m->q ? m->q->notes : NULL; n; n = n->next) {
      struct itimerspec left;
      if (n->e.filter != TIMER || !(n->e.fflags & ABSOLUTE)) continue;
      if (!timerfd_gettime(n->fd, &left) && (left.it_value.tv_sec || left.it_value.tv_nsec)) set_timer(n);  // it has not fired
    }
  pthread_mutex_unlock(&lock);
}
static int change(Queue *q, const Kevent *c) {
  Note **at = find(q, c->ident, c->filter), *n = *at;
  if (c->filter != READ && c->filter != WRITE && c->filter != TIMER && c->filter != USER) {
    char what[60];
    snprintf(what, sizeof what, "kevent: filter %d", c->filter);
    apx_gap(what);
    return ENOTSUP;
  }
  bool fd = c->filter == READ || c->filter == WRITE;
  if (c->flags & ADD) {
    if (fd && !is_open((int)c->ident)) return EBADF;
    if (fd && n) {  // the number of a descriptor that was closed, for another one: what was asked about the old one is gone
      struct epoll_event e = {.data.u64 = (unsigned)n->fd};
      if (n->always ? is_gone(n) : epoll_ctl(q->fd, EPOLL_CTL_MOD, n->fd, &e) && (errno == ENOENT || errno == EPERM))
        for (int f = READ; f >= WRITE; f--) { Note **old = find(q, c->ident, f); if (*old) forget(old); }
      at = find(q, c->ident, c->filter);
      n = *at;
    }
    if (!n) {
      n = calloc(1, sizeof *n);
      n->e = (Kevent){.ident = c->ident, .filter = c->filter};
      n->fd = c->filter == TIMER ? timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC | TFD_NONBLOCK) : c->filter == USER ? eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK) : (int)c->ident;
      if (n->fd < 0) { free(n); return errno; }
      n->next = q->notes;
      q->notes = n;
      at = &q->notes;
    }
    n->off = false;
    n->e.flags = c->flags & (ONESHOT | CLEAR | DISPATCH | RECEIPT);
    n->e.udata = c->udata;
    if (c->filter != USER) n->e.fflags = c->fflags;
    if (c->filter == TIMER) {
      n->e.flags |= CLEAR;
      n->e.data = c->data;
      int e = set_timer(n);
      if (e) { forget(at); return e; }
    }
  } else if (!n) return ENOENT;
  if (c->flags & DELETE) {
    int number = n->fd;
    forget(at);
    Note *left = fd ? *find(q, c->ident, c->filter == READ ? WRITE : READ) : NULL;
    if (left) return arm(q, left);
    if (fd) epoll_ctl(q->fd, EPOLL_CTL_DEL, number, NULL);
    return 0;
  }
  if (c->flags & ENABLE) n->off = false;
  if (c->flags & DISABLE) n->off = true;
  if (c->filter == USER) {
    uint32_t bits = c->fflags & FF_BITS;
    switch (c->fflags & FF_COPY) {
      case FF_AND: n->e.fflags &= bits; break;
      case FF_OR: n->e.fflags |= bits; break;
      case FF_COPY: n->e.fflags = bits; break;
    }
    if (c->fflags & TRIGGER) {
      n->ready = true;
      n->e.data = c->data;
      (void)!write(n->fd, &(uint64_t){1}, 8);
    }
  }
  int e = arm(q, n);
  if (e == EPERM) {
    struct stat s;
    if (fstat(n->fd, &s)) return errno;
    n->always = true;
    n->dev = s.st_dev;
    n->ino = s.st_ino;
    return 0;
  }
  if (e && c->flags & ADD) forget(find(q, c->ident, c->filter));
  return e;
}

// What a note tells, and what telling it does.
static bool tell(Queue *q, Note *n, unsigned events, Kevent *out) {
  if (n->off) return false;
  Kevent e = n->e;
  uint64_t count = 0;
  int bytes = 0;
  if (n->e.filter == TIMER) {
    if (read(n->fd, &count, 8) != 8) return false;
    e.data = (intptr_t)count;
  } else if (n->e.filter == USER) {
    if (!n->ready) return false;
    if (n->e.flags & (CLEAR | ONESHOT | DISPATCH)) {
      n->ready = false;
      (void)!read(n->fd, &count, 8);
    }
  } else {
    int listens = 0, error = 0;
    socklen_t size = sizeof listens;
    if (n->e.filter == READ) {
      if (!getsockopt(n->fd, SOL_SOCKET, SO_ACCEPTCONN, &listens, &size) && listens) bytes = 1;
      else if (ioctl(n->fd, FIONREAD, &bytes)) bytes = 0;
    } else if (getsockopt(n->fd, SOL_SOCKET, SO_SNDBUF, &bytes, &size)) bytes = 4096;  // a pipe
    e.data = bytes;
    e.fflags = 0;
    if (events & (EPOLLHUP | EPOLLERR) || (n->e.filter == READ && events & EPOLLRDHUP)) {
      e.flags |= END;
      size = sizeof error;
      if (events & EPOLLERR && !getsockopt(n->fd, SOL_SOCKET, SO_ERROR, &error, &size) && error) e.fflags = (uint32_t)apx_to_darwin(error);
    }
  }
  *out = e;
  if (n->e.flags & ONESHOT) {
    Kevent gone = {.ident = n->e.ident, .filter = n->e.filter, .flags = DELETE};
    change(q, &gone);
  } else if (n->e.flags & DISPATCH) {
    n->off = true;
    if (!n->always) arm(q, n);
  }
  return true;
}

static int sh_kevent(int kq, const Kevent *changes, int nchanges, Kevent *events, int nevents, const struct timespec *timeout) {
  struct timespec start, now;
  clock_gettime(CLOCK_MONOTONIC, &start);
  pthread_mutex_lock(&lock);
  Queue *q = queue_of(kq);
  int out = 0;
  if (q) q->fd = kq;
  else out = -1, errno = EBADF;
  for (int i = 0; q && i < nchanges; i++) {
    Kevent c = changes[i];  // `events` may be the same memory
    int error = change(q, &c);
    if (!error && !(c.flags & RECEIPT)) continue;
    if (out < nevents) {
      events[out] = c;
      events[out].flags = ERROR;
      events[out++].data = apx_to_darwin(error);
    } else if (error) {
      out = -1;
      errno = error;
      break;
    }
  }
  if (out || !nevents) { pthread_mutex_unlock(&lock); return out; }
  for (;;) {
    bool file = false;
    for (Note **at = &q->notes; *at;) {
      if ((*at)->always && is_gone(*at)) { forget(at); continue; }
      file |= (*at)->always && !(*at)->off;
      at = &(*at)->next;
    }
    pthread_mutex_unlock(&lock);
    int ms = -1;
    if (file) ms = 0;
    else if (timeout) {
      clock_gettime(CLOCK_MONOTONIC, &now);
      int64_t left = (timeout->tv_sec - now.tv_sec + start.tv_sec) * 1000 + (timeout->tv_nsec - now.tv_nsec + start.tv_nsec + 999999) / 1000000;
      ms = left < 0 ? 0 : left > INT32_MAX ? INT32_MAX : (int)left;
    }
    struct epoll_event got[64];
    // Each may be told as two events, and what epoll has said once of a descriptor with CLEAR it does not say again. Of the last one
    // of an odd number the second event may find no room: see below.
    int n = epoll_wait(kq, got, nevents < 128 ? (nevents + 1) / 2 : 64, ms);
    if (n < 0 || (!n && !file)) return n;
    pthread_mutex_lock(&lock);
    if (queue_of(kq) != q) {  // closed meanwhile, and its number is in use again
      pthread_mutex_unlock(&lock);
      errno = EBADF;
      return -1;
    }
    q->fd = kq;
    for (int i = 0; i < n; i++) {
      int fd = (int)(uint32_t)got[i].data.u64;
      if (got[i].data.u64 >> 32) {
        Note *own = q->notes;
        while (own && (own->fd != fd || (own->e.filter != TIMER && own->e.filter != USER))) own = own->next;
        if (own && out < nevents && tell(q, own, got[i].events, &events[out])) out++;
        continue;
      }
      Note *r = *find(q, (uintptr_t)fd, READ);
      if (r && got[i].events & (EPOLLIN | EPOLLRDHUP | EPOLLHUP | EPOLLERR) && out < nevents && tell(q, r, got[i].events, &events[out])) out++;
      Note *w = *find(q, (uintptr_t)fd, WRITE);
      if (!w || !(got[i].events & (EPOLLOUT | EPOLLHUP | EPOLLERR))) continue;
      if (out < nevents) out += tell(q, w, got[i].events, &events[out]);
      else arm(q, w);  // told in the next call, also when only a change would have told it
    }
    for (Note *n = q->notes, *next; file && n && out < nevents; n = next) {
      next = n->next;
      if (n->always && tell(q, n, 0, &events[out])) out++;
    }
    if (out) { pthread_mutex_unlock(&lock); return out; }
  }
}

#define AS(name, fn) {name, (void *)fn}
const ApxSym apx_syms_kqueue[] = {
    // SYMBOLS-BEGIN
    AS("_kqueue", sh_kqueue), AS("_kevent", sh_kevent),
    // SYMBOLS-END
    {NULL, NULL}};
