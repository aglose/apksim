// timerfd, wake pipes and epoll share a wait queue. The JVM's Java Looper
// watches the same descriptors that Dart arms from the raster and UI threads.
#include "events.h"
enum { FD_BASE = 16384, FD_COUNT = 4096, PIPE_RD = 1, PIPE_WR, TIMER, EPOLL, COUNTER, PAIR, NET, RANDOM_DEVICE };
typedef struct __attribute__((packed)) { uint32_t events; uint64_t data; } EpEvent;
typedef struct Watch {
  struct Watch *next;
  int fd;
  EpEvent event;
  unsigned seen;
  uint64_t read_epoch, write_epoch;
} Watch;
typedef struct Descriptor {
  int kind, flags, refs;
  SOCKET socket;
  struct Descriptor *peer;
  char *buffer;
  size_t size;
  int64_t deadline, period;
  uint64_t value;
  Watch *watches;
  uint64_t read_epoch, write_epoch;
} Descriptor;
static Descriptor *descriptors[FD_COUNT];
static SRWLOCK fd_lock = SRWLOCK_INIT;
static CONDITION_VARIABLE fd_changed = CONDITION_VARIABLE_INIT;
static Descriptor *descriptor(int fd) {
  if ((unsigned)fd - FD_BASE >= FD_COUNT) return NULL;
  return descriptors[fd-FD_BASE];
}
static int fd_new(int kind, int flags) {
  for (int i = 0; i < FD_COUNT; i++) {
    if (!descriptors[i]) {
      descriptors[i] = calloc(1,sizeof(Descriptor));
      if (!descriptors[i]) { errno = ENOMEM; return -1; }
      *descriptors[i] = (Descriptor){.kind=kind, .flags=flags, .refs=1};
      return i+FD_BASE;
    }
  }
  errno = EMFILE;
  return -1;
}
static int fd_done(int rc, int error) {
  ReleaseSRWLockExclusive(&fd_lock);
  if (error) errno = error;
  return rc;
}
static int64_t monotonic_ns(void) {
  Time now;
  b_clock_gettime(1, &now);
  return now.sec*1000000000 + now.sub;
}
static int64_t to_ns(Time t) {
  if (t.sec < 0 || (uint64_t)t.sub >= 1000000000 || t.sec > (INT64_MAX - t.sub)/1000000000) return -1;
  return t.sec*1000000000 + t.sub;
}
static Time from_ns(int64_t t) { return (Time){t/1000000000, t%1000000000}; }
static int GUEST B(timerfd_create)(int clock, int flags) {
  if (clock != 1 && clock != 7) return failure(EINVAL);
  AcquireSRWLockExclusive(&fd_lock);
  return result(fd_done(fd_new(TIMER, flags), 0));
}
static int GUEST B(timerfd_settime)(int fd, int flags, const Time *timer, Time *old) {
  int64_t period = to_ns(timer[0]), when = to_ns(timer[1]), now = monotonic_ns();
  if (period < 0 || when < 0 || (!(flags&1) && when > INT64_MAX-now)) return failure(EINVAL);
  AcquireSRWLockExclusive(&fd_lock);
  Descriptor *d = descriptor(fd);
  if (!d || d->kind != TIMER) return result(fd_done(-1, EBADF));
  if (old) {
    old[0] = from_ns(d->period);
    old[1] = from_ns(d->deadline > now ? d->deadline-now : 0);
  }
  d->deadline = !when || (flags&1) ? when : now+when;
  d->period = period;
  WakeAllConditionVariable(&fd_changed);
  return fd_done(0,0);
}
static int GUEST B(eventfd)(unsigned value, int flags) {
  AcquireSRWLockExclusive(&fd_lock);
  int fd = fd_new(COUNTER, flags);
  if (fd >= 0) descriptor(fd)->value = value;
  return result(fd_done(fd,0));
}
#define PIPE_CAPACITY 65536
static int make_pair(int *fds, int flags, int duplex) {
  AcquireSRWLockExclusive(&fd_lock);
  int r = fd_new(duplex ? PAIR : PIPE_RD, flags);
  if (r < 0) return fd_done(-1, EMFILE);
  Descriptor *rd = descriptor(r);
  rd->buffer = malloc(PIPE_CAPACITY);
  int w = rd->buffer ? fd_new(duplex ? PAIR : PIPE_WR, flags) : -1;
  if (duplex && w >= 0 && !(descriptor(w)->buffer = malloc(PIPE_CAPACITY))) {
    free(descriptor(w));
    descriptors[w-FD_BASE] = NULL;
    w = -1;
  }
  if (w < 0) {
    free(rd->buffer);
    free(rd);
    descriptors[r-FD_BASE] = NULL;
    return fd_done(-1, EMFILE);
  }
  rd->peer = descriptor(w);
  descriptor(w)->peer = rd;
  fds[0] = r;
  fds[1] = w;
  return fd_done(0,0);
}
int win_pipe(int *fds) { return make_pair(fds, 0, 0); }
static int GUEST B(pipe)(int *fds) { return result(win_pipe(fds)); }
static int GUEST B(pipe2)(int *fds, int flags) { return result(make_pair(fds, flags, 0)); }
static void remove_watch(Watch **w) {
  Watch *item = *w;
  *w = item->next;
  free(item);
}
int win_close(int fd) {
  // Flutter may close AT_FDCWD. UCRT treats a negative fd as a fatal invalid parameter.
  if (fd < 0) { errno = EBADF; return -1; }
  if (fd < FD_BASE) return _close(fd);
  AcquireSRWLockExclusive(&fd_lock);
  Descriptor *d = descriptor(fd);
  if (!d) return fd_done(-1, EBADF);
  descriptors[fd-FD_BASE] = NULL;
  for (int i=0; i<FD_COUNT; i++) {
    if (!descriptors[i] || descriptors[i]->kind != EPOLL) continue;
    Watch **w = &descriptors[i]->watches;
    while (*w && (*w)->fd != fd) w = &(*w)->next;
    if (*w) remove_watch(w);
  }
  if (!--d->refs) {
    if (d->kind == NET) closesocket(d->socket);
    if (d->peer) d->peer->peer = NULL;
    while (d->watches) remove_watch(&d->watches);
    free(d->buffer);
    free(d);
  }
  WakeAllConditionVariable(&fd_changed);
  return fd_done(0,0);
}
static int GUEST B(close)(int fd) { return result(win_close(fd)); }
int win_fcntl(int fd, int op, int arg) {
  AcquireSRWLockExclusive(&fd_lock);
  Descriptor *d = descriptor(fd);
  if (!d) return fd_done(-1, EBADF);
  if (op == 0 || op == 1030) {
    if (arg < 0) return fd_done(-1, EINVAL);
    for (int i=max(arg-FD_BASE,0); i<FD_COUNT; i++) {
      if (descriptors[i]) continue;
      descriptors[i] = d;
      d->refs++;
      return fd_done(i+FD_BASE,0);
    }
    return fd_done(-1,EMFILE);
  }
  if (op == 3) return fd_done(d->flags,0);
  if (op == 4 && d->kind == NET) {
    u_long mode = !!(arg&2048);
    if (ioctlsocket(d->socket,FIONBIO,&mode)) return fd_done(-1,EINVAL);
  }
  if (op == 4) d->flags = arg;
  if (op == 2 || op == 1 || op == 4) return fd_done(0,0);
  return fd_done(-1,EINVAL);
}
static void wait_fd(int64_t deadline) {
  int64_t left = deadline - monotonic_ns();
  if (left > 0) SleepConditionVariableSRW(&fd_changed, &fd_lock, min((left-1)/1000000+1, INFINITE-1), 0);
}
static int net_error(int wsa);
// A socket can drain and refill between two WSAPoll samples. Record that transition
// for EPOLLET, just as for pipes. The descriptor may have closed during recv.
// A short stream read is itself evidence of a drain. FIONREAD can already
// see the next TCP segment by the time recv returns to the bridge.
static void net_consumed(int fd, SOCKET s, int error, int short_read) {
  if (error && error != 11) return;
  u_long remaining = 0;
  if (!error && !short_read && (ioctlsocket(s,FIONREAD,&remaining) || remaining)) return;
  AcquireSRWLockExclusive(&fd_lock);
  Descriptor *d = descriptor(fd);
  if (d && d->kind == NET && d->socket == s) d->read_epoch++;
  ReleaseSRWLockExclusive(&fd_lock);
}
// The send buffer can fill and drain between WSAPoll samples. A short or
// blocked write rearms EPOLLOUT for each edge-triggered watch.
static void net_written(int fd, SOCKET s, int error, int short_write) {
  if (error ? error != EAGAIN : !short_write) return;
  AcquireSRWLockExclusive(&fd_lock);
  Descriptor *d = descriptor(fd);
  if (d && d->kind == NET && d->socket == s) d->write_epoch++;
  ReleaseSRWLockExclusive(&fd_lock);
}
static int transfer(int fd, void *buffer, size_t len, int writing) {
  AcquireSRWLockExclusive(&fd_lock);
  for (;;) {
    Descriptor *d = descriptor(fd);
    if (!d) return fd_done(-1,EBADF);
    if (d->kind == RANDOM_DEVICE) {
      ReleaseSRWLockExclusive(&fd_lock);
      if (writing) { errno = EBADF; return -1; }
      int count = (int)min(len,INT_MAX);
      if (count && BCryptGenRandom(NULL,buffer,count,BCRYPT_USE_SYSTEM_PREFERRED_RNG)) {
        errno = EIO;
        return -1;
      }
      return count;
    }
    if (d->kind == NET) {
      SOCKET socket = d->socket;
      ReleaseSRWLockExclusive(&fd_lock);
      int rc = writing ? send(socket,buffer,min(len,INT_MAX),0) : recv(socket,buffer,min(len,INT_MAX),0);
      int error = rc < 0 ? net_error(WSAGetLastError()) : 0;
      if (writing) net_written(fd,socket,error,rc < (int)min(len,INT_MAX));
      else if (rc != 0) net_consumed(fd,socket,error,rc < (int)min(len,INT_MAX));
      if (error) errno = error;
      return rc;
    }
    int64_t deadline = INT64_MAX;
    if (d->kind == TIMER || d->kind == COUNTER) {
      if (len < 8) return fd_done(-1, EINVAL);
      if (d->kind == TIMER) {
        if (writing) return fd_done(-1, EINVAL);
        int64_t now = monotonic_ns();
        if (d->deadline && d->deadline <= now) {
          d->value = 1 + (d->period ? (now-d->deadline)/d->period : 0);
          d->deadline = d->period ? d->deadline+d->value*d->period : 0;
        }
        if (d->deadline) deadline = d->deadline;
      }
      uint64_t value;
      if (writing) {
        memcpy(&value,buffer,8);
        if (value == UINT64_MAX) return fd_done(-1,EINVAL);
        if (UINT64_MAX-d->value > value) {
          // Linux wakes edge-triggered waiters on every successful eventfd
          // write. Tokio can leave the count unread across multiple wakes.
          d->value += value;
          d->read_epoch++;
          len = 8;
          break;
        }
      } else if (d->value) {
        value = d->kind == COUNTER && (d->flags&1) ? 1 : d->value;
        memcpy(buffer,&value,8);
        d->value -= value;
        if (d->kind == TIMER) d->read_epoch++;
        len = 8;
        break;
      }
    } else if (writing && (d->kind == PIPE_WR || d->kind == PAIR)) {
      Descriptor *peer = d->peer;
      if (!peer) return fd_done(-1,EPIPE);
      if (peer->size < PIPE_CAPACITY) {
        len = min(len, PIPE_CAPACITY-peer->size);
        memcpy(peer->buffer+peer->size,buffer,len);
        peer->size += len;
        break;
      }
    } else if (!writing && (d->kind == PIPE_RD || d->kind == PAIR)) {
      if (d->size || !d->peer) {
        len = min(len,d->size);
        memcpy(buffer,d->buffer,len);
        d->size -= len;
        if (!d->size) d->read_epoch++;
        memmove(d->buffer,d->buffer+len,d->size);
        break;
      }
    } else return fd_done(-1,EBADF);
    if (d->flags & 2048) return fd_done(-1,EAGAIN);
    wait_fd(deadline);
  }
  WakeAllConditionVariable(&fd_changed);
  return fd_done(len,0);
}
int win_read(int fd, void *buf, size_t n) {
  return fd < FD_BASE ? _read(fd,buf,min(n,INT_MAX)) : transfer(fd,buf,n,0);
}
int win_write(int fd, const void *buf, size_t n) {
  return fd < FD_BASE ? _write(fd,buf,min(n,INT_MAX)) : transfer(fd,(void *)buf,n,1);
}
static unsigned readiness(int fd, unsigned wanted, int64_t now, int64_t *next) {
  Descriptor *d = descriptor(fd);
  if (!d) return fd < FD_BASE && fd >= 0 ? wanted & 5 : 32;
  switch (d->kind) {
    case RANDOM_DEVICE: return wanted & 1;
    case NET: {
      // WSAPoll cannot wait on the looper condition variable. Bound the
      // next wait only when there is an actual socket to watch.
      WSAPOLLFD p = {d->socket, ((wanted&1) ? POLLRDNORM : 0) | ((wanted&4) ? POLLWRNORM : 0), 0};
      if (*next > now+10000000) *next = now+10000000;
      if (WSAPoll(&p,1,0) < 0) return 8;
      return ((p.revents&POLLRDNORM) ? 1 : 0) | ((p.revents&POLLWRNORM) ? 4 : 0) |
             ((p.revents&POLLERR) ? 8 : 0) | ((p.revents&POLLHUP) ? 16 : 0) | ((p.revents&POLLNVAL) ? 32 : 0);
    }
    case TIMER:
      if (!d->deadline) return 0;
      if (d->deadline <= now) return wanted & 1;
      if (d->deadline < *next) *next = d->deadline;
      break;
    case PAIR: return (d->size ? wanted & 1 : 0) | (!d->peer ? 16 : d->peer->size < PIPE_CAPACITY ? wanted & 4 : 0);
    case PIPE_RD: return (d->size ? wanted & 1 : 0) | (!d->peer ? 16 : 0);
    case PIPE_WR: return !d->peer ? 8 : d->peer->size < PIPE_CAPACITY ? wanted & 4 : 0;
    case COUNTER: return (d->value ? wanted & 1 : 0) | (wanted & 4);
  }
  return 0;
}
int win_poll(struct AndroidPoll *fds, size_t n, int timeout) {
  int64_t end = timeout < 0 ? INT64_MAX : monotonic_ns() + timeout*1000000LL;
  AcquireSRWLockExclusive(&fd_lock);
  for (;;) {
    int count = 0;
    int64_t now = monotonic_ns(), next = end;
    for (size_t i=0; i<n; i++) {
      fds[i].revents = fds[i].fd < 0 ? 0 : readiness(fds[i].fd,fds[i].events,now,&next);
      count += fds[i].revents != 0;
    }
    if (count || now >= end) return fd_done(count,0);
    wait_fd(next);
  }
}
static int GUEST B(poll)(struct AndroidPoll *fds, size_t n, int timeout) { return win_poll(fds,n,timeout); }
static int GUEST B(__poll_chk)(struct AndroidPoll *fds, size_t n, int timeout, size_t cap) {
  if (n > cap/sizeof *fds) abort();
  return win_poll(fds,n,timeout);
}
static int GUEST B(epoll_create1)(int flags) {
  AcquireSRWLockExclusive(&fd_lock);
  return result(fd_done(fd_new(EPOLL, flags),0));
}
static int GUEST B(epoll_ctl)(int ep, int op, int fd, EpEvent *event) {
  AcquireSRWLockExclusive(&fd_lock);
  Descriptor *d = descriptor(ep);
  if (!d || d->kind != EPOLL || !descriptor(fd)) return result(fd_done(-1,EBADF));
  Watch **w = &d->watches;
  while (*w && (*w)->fd != fd) w = &(*w)->next;
  if (op == 1) {
    if (*w) return result(fd_done(-1,EEXIST));
    *w = calloc(1,sizeof **w);
    if (!*w) return result(fd_done(-1,ENOMEM));
    (*w)->fd = fd;
  } else if (!*w) return result(fd_done(-1,ENOENT));
  if (op == 2) remove_watch(w);
  else {
    (*w)->event = *event;
    (*w)->seen = 0;
  }
  WakeAllConditionVariable(&fd_changed);
  return fd_done(0,0);
}
static int GUEST B(epoll_wait)(int ep, EpEvent *events, int limit, int timeout) {
  int64_t end = timeout < 0 ? INT64_MAX : monotonic_ns()+timeout*1000000LL;
  if (limit < 1) return failure(EINVAL);
  AcquireSRWLockExclusive(&fd_lock);
  for (;;) {
    Descriptor *d = descriptor(ep);
    if (!d || d->kind != EPOLL) return result(fd_done(-1,EBADF));
    int count = 0;
    int64_t now = monotonic_ns(), next = end;
    for (Watch *w=d->watches; w && count<limit; w=w->next) {
      Descriptor *source = descriptor(w->fd);
      // Track eventfd writes and drain/refill cycles between samples per watch.
      // Multiple wakes before a wait coalesce into one readable event.
      if (source && w->read_epoch != source->read_epoch) {
        w->seen &= ~1u;
        w->read_epoch = source->read_epoch;
      }
      if (source && w->write_epoch != source->write_epoch) {
        w->seen &= ~4u;
        w->write_epoch = source->write_epoch;
      }
      unsigned bits = readiness(w->fd,w->event.events,now,&next);
      unsigned ready = bits & ~w->seen;
      if (w->event.events & 0x80000000u) w->seen = bits;
      if (ready) {
        events[count++] = (EpEvent){ready, w->event.data};
        if (w->event.events & 0x40000000u) w->event.events = 0;
      }
    }
    if (count || now >= end) return fd_done(count,0);
    wait_fd(next);
  }
}

static int GUEST B(socketpair)(int family,int type,int protocol,int *fds) {
  if (family != 1 || (type&15) != 1 || protocol) return failure(97);
  return result(make_pair(fds,type&~15,1));
}
