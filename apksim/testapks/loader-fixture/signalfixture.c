// Part of libloaderfixture.so: signal masks, and signals a library blocks, sends to itself and takes (issue 1174). What
// is sent to one thread passes on a device too; what is sent to the process (check_process_signals) does not, where
// ART's other threads block none of it. NativeLoaderTest runs it.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <semaphore.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/resource.h>
#include <sys/signalfd.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static char err[300];
#define FAIL(...) do { snprintf(err, sizeof err, __VA_ARGS__); return err; } while (0)

static sigset64_t set_of(int a, int b) {
  sigset64_t s;
  sigemptyset64(&s);
  if (a) sigaddset64(&s, a);
  if (b) sigaddset64(&s, b);
  return s;
}
static int blocked(int s) {
  sigset64_t now;
  return pthread_sigmask64(SIG_BLOCK, NULL, &now) ? -1 : sigismember64(&now, s);
}
static int waiting(int s) {
  sigset64_t now;
  return sigpending64(&now) ? -1 : sigismember64(&now, s);
}

// Each check has a thread of its own, which leaves no mask and nothing pending behind.
static void *run(void *check) { return (void *)((const char *(*)(void))check)(); }
static const char *on_a_thread(const char *(*check)(void)) {
  pthread_t t;
  void *bad;
  if (pthread_create(&t, NULL, run, (void *)check) || pthread_join(t, &bad)) FAIL("no thread");
  return bad ? bad : "ok";
}

static void *child_mask(void *unused) {
  long was = blocked(SIGALRM) | blocked(SIGTERM) << 1;
  sigset64_t alarm = set_of(SIGALRM, 0);
  pthread_sigmask64(SIG_UNBLOCK, &alarm, NULL);
  return (void *)(was | (long)blocked(SIGALRM) << 2);
}
static const char *masks(void) {
  // ART's, in every thread that did not choose another. So this one is pending, and does not end the process.
  if (blocked(SIGPIPE) != 1 || blocked(SIGQUIT) != 1 || blocked(SIGUSR1) != 1 || blocked(SIGALRM) || blocked(SIGSEGV)) FAIL("a new thread's mask");
  if (raise(SIGUSR1) || waiting(SIGUSR1) != 1) FAIL("raise(SIGUSR1) is not pending");
  sigset64_t user = set_of(SIGUSR1, 0);
  const struct timespec none = {0, 0};
  if (sigtimedwait64(&user, NULL, &none) != SIGUSR1) FAIL("sigtimedwait of SIGUSR1: errno %d", errno);  // or unblocking it ends the process

  sigset64_t two = set_of(SIGALRM, SIGRTMIN), alarm = set_of(SIGALRM, 0), old, now;
  if (pthread_sigmask64(SIG_BLOCK, &two, &old) || sigismember64(&old, SIGALRM)) FAIL("SIG_BLOCK");
  if (blocked(SIGALRM) != 1 || blocked(SIGRTMIN) != 1 || blocked(SIGUSR1) != 1 || blocked(SIGRTMIN + 1)) FAIL("the mask after SIG_BLOCK");
  if (sigprocmask64(SIG_UNBLOCK, &alarm, &old) || sigismember64(&old, SIGALRM) != 1 || blocked(SIGALRM) || blocked(SIGRTMIN) != 1) FAIL("SIG_UNBLOCK");
  sigset_t plain;
  sigemptyset(&plain);
  sigaddset(&plain, SIGALRM);
  if (sigprocmask(SIG_SETMASK, &plain, NULL) || blocked(SIGALRM) != 1 || blocked(SIGRTMIN)) FAIL("SIG_SETMASK");

  pthread_t t;
  void *child;
  if (pthread_create(&t, NULL, child_mask, NULL) || pthread_join(t, &child)) FAIL("pthread_create");
  if ((long)child != 1 || blocked(SIGALRM) != 1) FAIL("a new thread's mask is not its maker's, or not its own: %ld", (long)child);

  errno = 0;
  if (sigprocmask(77, &plain, NULL) != -1 || errno != EINVAL || pthread_sigmask(77, &plain, NULL) != EINVAL) FAIL("a how there is none of: errno %d", errno);
  if (sigprocmask(77, NULL, &plain)) FAIL("the mask read with a how there is none of: errno %d", errno);
  // The kernel's call has the same mask.
  uint64_t raw = 0;
  if (syscall(__NR_rt_sigprocmask, SIG_BLOCK, NULL, &raw, 8L) || !(raw >> (SIGALRM - 1) & 1)) FAIL("rt_sigprocmask reads %llx", (unsigned long long)raw);

  sigfillset64(&now);
  if (pthread_sigmask64(SIG_SETMASK, &now, NULL) || blocked(SIGTERM) != 1 || blocked(SIGRTMAX) != 1 || blocked(SIGKILL) || blocked(SIGSTOP)) FAIL("a full mask");
  return NULL;
}
const char *check_signal_masks(void) { return on_a_thread(masks); }

static const struct timespec at_once = {0, 0}, soon = {0, 50000000}, long_after = {10, 0};

static pthread_t waiter;
static volatile int woken;
// Once, or again until it is taken: one that comes before the wait of a thread that does not block it goes to its handler.
static void *wake(void *again) {
  int bad;
  do {
    usleep(30000);
    bad = pthread_sigqueue(waiter, SIGRTMIN + 1, (union sigval){.sival_ptr = (void *)0x123456789abcL});
  } while (again && !woken && !bad);
  return (void *)(long)bad;
}
static void nothing(int s) {}

static const char *queue(void) {
  siginfo_t i;
  int s = 0, first = SIGRTMIN;
  sigset64_t alarm = set_of(SIGALRM, 0), real = set_of(first, first + 1), both = set_of(SIGALRM, first), all;
  sigset_t old_alarm;
  sigemptyset(&old_alarm);
  sigaddset(&old_alarm, SIGALRM);
  sigfillset64(&all);
  if (pthread_sigmask64(SIG_SETMASK, &all, NULL)) FAIL("pthread_sigmask64");

  // A standard signal is pending once, however often it is sent.
  if (raise(SIGALRM) || pthread_kill(pthread_self(), SIGALRM) || tgkill(getpid(), gettid(), SIGALRM)) FAIL("sending a blocked signal: errno %d", errno);
  if (waiting(SIGALRM) != 1 || waiting(SIGTERM)) FAIL("sigpending");
  memset(&i, 0xA5, sizeof i);
  if (sigtimedwait(&old_alarm, &i, &at_once) != SIGALRM) FAIL("sigtimedwait: errno %d", errno);
  if (i.si_signo != SIGALRM || i.si_code != SI_TKILL || i.si_pid != getpid() || i.si_uid != getuid() || i.si_errno) FAIL("raise's siginfo: %d, code %d, pid %d", i.si_signo, i.si_code, i.si_pid);
  errno = 0;
  if (waiting(SIGALRM) || sigtimedwait(&old_alarm, &i, &at_once) != -1 || errno != EAGAIN) FAIL("a standard signal sent three times was there twice: errno %d", errno);

  // Real-time ones are all kept, with their values and in their order; a lower number comes first.
  union sigval v = {.sival_int = 1};
  if (pthread_sigqueue(pthread_self(), first + 1, v)) FAIL("pthread_sigqueue");
  for (int n = 2; n < 5; n++) {
    v.sival_int = n;
    if (pthread_sigqueue(pthread_self(), first, v)) FAIL("pthread_sigqueue");
  }
  for (int n = 0; n < 4; n++) {
    int want = n < 3 ? first : first + 1, value = n < 3 ? n + 2 : 1;
    if ((s = n ? sigtimedwait64(&real, &i, &at_once) : sigwaitinfo64(&real, &i)) != want || i.si_code != SI_QUEUE || i.si_value.sival_int != value) FAIL("queued signal %d is %d, code %d, value %d", n, s, i.si_code, i.si_value.sival_int);
  }

  // sigwait: 0 and the number.
  if (raise(SIGALRM) || sigwait(&old_alarm, &s) || s != SIGALRM) FAIL("sigwait gives %d", s);
  if (raise(first) || sigwait64(&both, &s) || s != first) FAIL("sigwait64 gives %d", s);

  // Nothing there: EAGAIN after the timeout, not before.
  struct timespec from, to;
  clock_gettime(CLOCK_MONOTONIC, &from);
  errno = 0;
  if (sigtimedwait64(&alarm, NULL, &soon) != -1 || errno != EAGAIN) FAIL("sigtimedwait of nothing: errno %d", errno);
  clock_gettime(CLOCK_MONOTONIC, &to);
  long ms = (to.tv_sec - from.tv_sec) * 1000 + (to.tv_nsec - from.tv_nsec) / 1000000;
  if (ms < 49) FAIL("sigtimedwait waited %ld ms of 50", ms);
  struct timespec wrong = {0, 1000000000};
  errno = 0;
  if (sigtimedwait64(&alarm, NULL, &wrong) != -1 || errno != EINVAL) FAIL("a timeout there is none of: errno %d", errno);

  // Another thread's wakes a wait, also when this thread does not block it.
  waiter = pthread_self();
  sigset64_t next = set_of(first + 1, 0);
  for (int open = 0; open < 2; open++) {
    pthread_t t;
    void *sent;
    if (open) signal(first + 1, nothing), pthread_sigmask64(SIG_UNBLOCK, &next, NULL);
    woken = 0;
    if (pthread_create(&t, NULL, wake, open ? &waiter : NULL)) FAIL("pthread_create");
    s = open ? sigtimedwait64(&next, &i, &long_after) : sigwaitinfo64(&next, &i);
    woken = 1;
    if (pthread_join(t, &sent) || sent || s != first + 1 || i.si_value.sival_ptr != (void *)0x123456789abcL) FAIL("sigwaitinfo woken: %d, sent %ld, %p", s, (long)sent, i.si_value.sival_ptr);
  }

  signal(first + 1, SIG_DFL);
  if (pthread_sigqueue(pthread_self(), 65, v) != EINVAL || pthread_kill(pthread_self(), 65) != EINVAL) FAIL("signal 65 to a thread");
  errno = 0;
  if (raise(65) != -1 || errno != EINVAL) FAIL("raise(65): errno %d", errno);
  if (pthread_sigqueue(pthread_self(), 0, v)) FAIL("signal 0 to a thread");

  // The kernel's calls have the same queue.
  if (raise(SIGALRM) || syscall(__NR_rt_sigtimedwait, &alarm, &i, &at_once, 8L) != SIGALRM || i.si_signo != SIGALRM) FAIL("rt_sigtimedwait: errno %d", errno);
  memset(&i, 0, sizeof i);
  i.si_code = SI_QUEUE, i.si_value.sival_int = 9;
  if (syscall(__NR_rt_tgsigqueueinfo, getpid(), gettid(), first, &i) || sigtimedwait64(&real, &i, &at_once) != first || i.si_value.sival_int != 9) FAIL("rt_tgsigqueueinfo: errno %d", errno);
  return NULL;
}
const char *check_signal_queue(void) { return on_a_thread(queue); }

// Takes SIGALRM, and stays until nobody sends it any more.
static volatile int taken, sent_all;
static void *take_alarm(void *unused) {
  sigset64_t alarm = set_of(SIGALRM, 0);
  int s = sigtimedwait64(&alarm, NULL, &long_after);
  taken = 1;
  while (!sent_all) usleep(1000);
  return (void *)(long)s;
}

static int open_descriptors(void) {
  int n = 0;
  for (int fd = 0; fd < 4096; fd++) n += fcntl(fd, F_GETFD) >= 0;
  return n;
}

ssize_t __read_chk(int, void *, size_t, size_t);  // what read is with _FORTIFY_SOURCE

// The ways to read a burst of 1,001 signals to its end.
enum { WAYS = 6 };
static const char *const ways[WAYS] = {"read", "readv", "__read_chk", "syscall", "fread, one at a time", "fread, all at once"};
static struct { int way, fd; FILE *stream; sem_t done; struct signalfd_siginfo got[1001]; } burst;
static void *read_burst(void *unused) {
  long bad = 0;
  int first = SIGRTMIN;
  // Its own, as Linux gives a thread no other's.
  for (int n = 0; n < 1000 && !bad; n++) bad = pthread_sigqueue(pthread_self(), first, (union sigval){.sival_int = n});
  if (!bad && raise(SIGALRM)) bad = errno;
  for (size_t have = 0; have < sizeof burst.got && !bad;) {
    char *to = (char *)burst.got + have;
    size_t room = sizeof burst.got - have;
    struct iovec part = {to, room};
    ssize_t r = -1;
    switch (burst.way) {
      case 0: r = read(burst.fd, to, room); break;
      case 1: r = readv(burst.fd, &part, 1); break;
      case 2: r = __read_chk(burst.fd, to, room, room); break;
      case 3: r = syscall(SYS_read, burst.fd, to, room); break;
      case 4: r = (ssize_t)fread(to, 1, sizeof burst.got[0], burst.stream); break;
      case 5: r = (ssize_t)fread(to, 1, room, burst.stream); break;
    }
    if (r > 0) have += (size_t)r;
    else bad = errno ? errno : -1;
  }
  if (!bad && (waiting(first) || waiting(SIGALRM))) bad = -2;
  sem_post(&burst.done);
  return (void *)bad;
}

// Descriptors of the same signals, closed ones, and one through which more go than fit in it at once.
static const char *descriptors(void) {
  int first = SIGRTMIN;
  sigset64_t both = set_of(SIGALRM, first), alarm = set_of(SIGALRM, 0), all;
  sigfillset64(&all);
  pthread_sigmask64(SIG_SETMASK, &all, NULL);
  struct signalfd_siginfo i[4];
  int fd = signalfd64(-1, &both, SFD_CLOEXEC | SFD_NONBLOCK);
  struct pollfd p = {fd, POLLIN, 0};
  for (int n = 0; n < 1200; n++) {
    if (pthread_sigqueue(pthread_self(), first, (union sigval){.sival_int = n}) || poll(&p, 1, 0) != 1) FAIL("real-time signal %d is not readable", n);
    if (read(fd, i, sizeof i) != sizeof i[0] || i[0].ssi_int != n) FAIL("real-time signal %d: value %d", n, i[0].ssi_int);
  }

  // More unread at once than a pipe holds: the rest goes in as they are read, by whatever way, until none is pending.
  // The reads block, some inside the C library, so they have a thread of their own that can be given up.
  if (fcntl(fd, F_SETFL, 0)) FAIL("fcntl: errno %d", errno);
  burst.fd = fd, burst.stream = fdopen(dup(fd), "r");
  if (!burst.stream || sem_init(&burst.done, 0, 0)) FAIL("fdopen: errno %d", errno);
  for (burst.way = 0; burst.way < WAYS; burst.way++) {
    const char *way = ways[burst.way];
    memset(burst.got, 0, sizeof burst.got);
    pthread_t reader;
    struct timespec end;
    clock_gettime(CLOCK_REALTIME, &end);
    end.tv_sec += 20;
    if (pthread_create(&reader, NULL, read_burst, NULL)) FAIL("pthread_create");
    if (sem_timedwait(&burst.done, &end)) {
      int n = 0;
      while (n < 1001 && burst.got[n].ssi_signo) n++;
      FAIL("%s: only %d of 1001 signals came", way, n);
    }
    void *bad;
    if (pthread_join(reader, &bad) || bad) FAIL("%s: errno %ld (-2: some are still pending)", way, (long)bad);
    int next = 0, alarms = 0;
    for (int n = 0; n < 1001; n++) {
      if (burst.got[n].ssi_signo == SIGALRM) alarms++;
      else if (burst.got[n].ssi_int != next++) FAIL("%s: of 1000 signals, value %d in place %d", way, burst.got[n].ssi_int, next - 1);
    }
    if (alarms != 1 || poll(&p, 1, 0)) FAIL("%s: %d alarms, or signals left", way, alarms);
  }
  fclose(burst.stream), sem_destroy(&burst.done);
  if (fcntl(fd, F_SETFL, O_NONBLOCK)) FAIL("fcntl: errno %d", errno);

  // One closed while it is full is let go of, and the last signal, which had no room, is still pending.
  sigset64_t second = set_of(first + 1, 0);
  int open = open_descriptors(), full = signalfd64(-1, &second, 0), last = -1;
  for (int n = 0; n < 600; n++) if (pthread_sigqueue(pthread_self(), first + 1, (union sigval){.sival_int = n})) FAIL("pthread_sigqueue %d", n);
  close(full);
  for (siginfo_t one; sigtimedwait64(&second, &one, &at_once) == first + 1;) last = one.si_value.sival_int;
  if (last != 599) FAIL("a full descriptor was closed: the last signal pending is %d", last);
  for (int tries = 0; open_descriptors() > open; tries++, usleep(10000)) if (tries == 1000) FAIL("a full descriptor was closed: %d more are open", open_descriptors() - open);

  // One that was closed takes nothing, and leaves no descriptor behind.
  close(signalfd64(-1, &both, 0));
  if (raise(first) || poll(&p, 1, 0) != 1 || read(fd, i, sizeof i) != sizeof i[0]) FAIL("a signal after another descriptor of it was closed");
  int before = open_descriptors();
  for (int n = 0; n < 200; n++) close(signalfd64(-1, &both, 0));
  int after = open_descriptors();
  if (after - before > 100) FAIL("200 closed descriptors leave %d open", after - before);

  // Each thread's signals are its own: this one's unread SIGALRM does not stand in for another's.
  if (raise(SIGALRM) || poll(&p, 1, 0) != 1) FAIL("raise");
  taken = sent_all = 0;
  pthread_t t;
  void *got;
  if (pthread_create(&t, NULL, take_alarm, NULL)) FAIL("pthread_create");
  while (!taken) pthread_kill(t, SIGALRM), usleep(10000);
  sent_all = 1;
  if (pthread_join(t, &got) || (long)got != SIGALRM) FAIL("another thread's signal, with this one's unread: %ld", (long)got);
  while (read(fd, i, sizeof i) > 0) {}
  close(fd);
  if (raise(SIGALRM) || sigtimedwait64(&alarm, NULL, &at_once) != SIGALRM) FAIL("a signal after both were closed");
  return NULL;
}

static const char *descriptor(void) {
  int first = SIGRTMIN;
  sigset64_t both = set_of(SIGALRM, first), alarm = set_of(SIGALRM, 0), term = set_of(SIGTERM, 0), all;
  sigfillset64(&all);
  pthread_sigmask64(SIG_SETMASK, &all, NULL);
  if (raise(SIGALRM)) FAIL("raise");  // before there is a descriptor
  int fd = signalfd64(-1, &both, SFD_CLOEXEC | SFD_NONBLOCK), ep = epoll_create1(EPOLL_CLOEXEC);
  if (fd < 0 || !(fcntl(fd, F_GETFD) & FD_CLOEXEC) || !(fcntl(fd, F_GETFL) & O_NONBLOCK)) FAIL("signalfd64: %d, errno %d", fd, errno);
  struct epoll_event want = {.events = EPOLLIN, .data.fd = fd}, got;
  struct pollfd p = {fd, POLLIN, 0};
  if (epoll_ctl(ep, EPOLL_CTL_ADD, fd, &want)) FAIL("epoll_ctl: errno %d", errno);
  struct signalfd_siginfo i[4];
  if (poll(&p, 1, 0) != 1 || p.revents != POLLIN || epoll_wait(ep, &got, 1, 0) != 1 || got.data.fd != fd) FAIL("a pending signal is not readable");
  // Sent again while it is unread: still once.
  if (raise(SIGALRM) || waiting(SIGALRM) != 1) FAIL("an unread signal is not pending");
  if (read(fd, i, sizeof i) != sizeof i[0] || i[0].ssi_signo != SIGALRM || i[0].ssi_code != SI_TKILL || (pid_t)i[0].ssi_pid != getpid()) FAIL("its record: signal %u, code %d", i[0].ssi_signo, i[0].ssi_code);
  errno = 0;
  if (read(fd, i, sizeof i) != -1 || errno != EAGAIN || poll(&p, 1, 0) || epoll_wait(ep, &got, 1, 0) || waiting(SIGALRM)) FAIL("a signal read is still there: errno %d", errno);
  for (int n = 7; n < 9; n++) if (pthread_sigqueue(pthread_self(), first, (union sigval){.sival_ptr = (void *)(0x100000000L + n)})) FAIL("pthread_sigqueue");
  if (epoll_wait(ep, &got, 1, 1000) != 1 || read(fd, i, sizeof i) != 2 * sizeof i[0]) FAIL("two records");
  if (i[0].ssi_signo != (uint32_t)first || i[0].ssi_int != 7 || i[1].ssi_ptr != 0x100000008L || i[1].ssi_code != SI_QUEUE) FAIL("their values: %d and %llx", i[0].ssi_int, (unsigned long long)i[1].ssi_ptr);

  // Another set for the same descriptor.
  if (signalfd64(fd, &term, 0) != fd || raise(SIGALRM) || poll(&p, 1, 0) || waiting(SIGALRM) != 1) FAIL("a signal the descriptor has no more");
  if (raise(SIGTERM) || read(fd, i, sizeof i) != sizeof i[0] || i[0].ssi_signo != SIGTERM) FAIL("a signal it has now");
  if (sigtimedwait64(&alarm, NULL, &at_once) != SIGALRM) FAIL("the other one stays pending");

  sigset_t plain;
  sigemptyset(&plain);
  errno = 0;
  if (signalfd(-1, &plain, 1) != -1 || errno != EINVAL) FAIL("signalfd with a flag there is none of: errno %d", errno);
  if (signalfd(ep, &plain, 0) != -1 || errno != EINVAL) FAIL("signalfd of another descriptor: errno %d", errno);
  close(ep), close(fd);
  errno = 0;
  if (signalfd(fd, &plain, 0) != -1 || errno != EBADF) FAIL("signalfd of a closed descriptor: errno %d", errno);
  // Closed, it takes no signals any more.
  if (raise(SIGTERM) || sigtimedwait64(&term, NULL, &at_once) != SIGTERM) FAIL("a signal after the descriptor was closed: errno %d", errno);
  return NULL;
}
const char *check_signalfd(void) {
  const char *bad = on_a_thread(descriptor);
  return strcmp(bad, "ok") ? bad : on_a_thread(descriptors);
}

// To the process: apksim keeps what the sender blocks. On a device another thread takes it, or the process ends.
static const char *process(void) {
  siginfo_t i;
  int first = SIGRTMIN;
  sigset64_t mine = set_of(SIGUSR1, first), alarm = set_of(SIGALRM, 0), urgent = set_of(SIGHUP, 0);
  sigaddset64(&mine, SIGALRM);
  pthread_sigmask64(SIG_BLOCK, &mine, NULL);
  // What another check sent the process and nobody took (check_signals' SIGUSR1): the next of its number would count as that one.
  while (sigtimedwait64(&mine, NULL, &at_once) > 0) {}
  if (sigqueue(getpid(), SIGUSR1, (union sigval){.sival_int = 5}) || waiting(SIGUSR1) != 1) FAIL("sigqueue: errno %d", errno);
  if (sigtimedwait64(&mine, &i, &at_once) != SIGUSR1 || i.si_code != SI_QUEUE || i.si_value.sival_int != 5 || i.si_pid != getpid()) FAIL("sigqueue's siginfo: %d, code %d", i.si_signo, i.si_code);
  if (kill(getpid(), SIGALRM) || sigtimedwait64(&mine, &i, &at_once) != SIGALRM || i.si_code != SI_USER) FAIL("kill's siginfo: %d, code %d", i.si_signo, i.si_code);
  // The process's and the thread's own of one number are two.
  struct signalfd_siginfo two[4];
  int fd = signalfd64(-1, &alarm, SFD_NONBLOCK);
  if (kill(getpid(), SIGALRM) || kill(getpid(), SIGALRM) || raise(SIGALRM) || read(fd, two, sizeof two) != 2 * sizeof two[0]) FAIL("kill's and raise's records: errno %d", errno);
  close(fd);
  // What another thread blocks and waits for is its, whoever sends it.
  sigset64_t next = set_of(first + 1, 0);
  waiter = pthread_self();
  pthread_sigmask64(SIG_BLOCK, &next, NULL);
  pthread_t t;
  void *sent;
  if (pthread_create(&t, NULL, wake, NULL) || sigwaitinfo64(&next, &i) != first + 1 || pthread_join(t, &sent) || sent) FAIL("sigwaitinfo: errno %d", errno);
  // Unblocked with a handler set: dropped, since no handler ever runs here.
  signal(SIGALRM, SIG_IGN);
  if (raise(SIGALRM) || waiting(SIGALRM) != 1 || pthread_sigmask64(SIG_UNBLOCK, &alarm, NULL) || waiting(SIGALRM)) FAIL("an ignored signal that is unblocked");
  signal(SIGALRM, SIG_DFL);
  // Ignored by default, or ART's request to collect garbage.
  if (kill(getpid(), SIGCHLD) || raise(SIGURG) || kill(getpid(), SIGWINCH)) FAIL("signals ignored by default");
  sigset64_t user = set_of(SIGUSR1, 0);
  pthread_sigmask64(SIG_UNBLOCK, &user, NULL);
  if (kill(getpid(), SIGUSR1)) FAIL("SIGUSR1 to the process");
  if (sigqueue(getpid(), 0, (union sigval){0}) || sigqueue(getpid(), 65, (union sigval){0}) != -1 || errno != EINVAL) FAIL("sigqueue(65): errno %d", errno);
  if (sigqueue(getppid(), SIGHUP, (union sigval){0}) != -1 || (errno != EPERM && errno != ESRCH)) FAIL("sigqueue to another process: errno %d", errno);
  if (sigqueue(0x7ffffff0, SIGHUP, (union sigval){0}) != -1 || errno != ESRCH) FAIL("sigqueue to no process: errno %d", errno);
  if (sigtimedwait64(&urgent, NULL, &at_once) != -1 || errno != EAGAIN) FAIL("a signal nobody sent");
  return NULL;
}
const char *check_process_signals(void) { return on_a_thread(process); }

// In a process of its own, whose limit this lowers: a child that cannot replace one of the descriptor's numbers replaces
// none, whether that is its only number (0) or it has one below as well (1). 2: only the shim's end is above the limit.
// An O_PATH handle of it is none of its numbers: the last of all (3), alone above the limit (4), below one that is (5).
static int beyond_the_limit(int which) {
  sigset64_t alarm = set_of(SIGALRM, 0);
  struct rlimit limit;
  struct signalfd_siginfo one;
  struct stat mine, other;
  int room[] = {dup(0), dup(0), dup(0)};  // below them, for the child's pipe
  int low = signalfd64(-1, &alarm, SFD_NONBLOCK), high = fcntl(low, F_DUPFD_CLOEXEC, 1000), above = high, status;
  for (int i = 0; i < 3; i++) close(room[i]);
  if (low < 0 || high < 0 || getrlimit(RLIMIT_NOFILE, &limit) || fstat(low, &mine)) return 10;
  if (which == 0) close(low), low = -1;
  int path = -1;
  if (which > 2) {
    char name[32];
    snprintf(name, sizeof name, "/proc/self/fd/%d", low);
    path = open(name, O_PATH | O_CLOEXEC);
    if (which < 5) {
      int last = fcntl(path, F_DUPFD_CLOEXEC, 1000);
      close(path), path = last;
    }
    if (path < 0 || !(fcntl(path, F_GETFL) & O_PATH)) return 13;
  }
  if (which == 4) close(high), high = -1, above = path;
  if (which == 2) {
    close(high), high = -1;
    for (above = low + 1; above < 1000 && (fstat(above, &other) || other.st_ino != mine.st_ino || other.st_dev != mine.st_dev);) above++;
  }
  limit.rlim_cur = (rlim_t)above;
  if (which != 3 && setrlimit(RLIMIT_NOFILE, &limit)) return 11;
  pid_t child = fork();
  if (!child) {
    struct pollfd old[2] = {{low, POLLIN, 0}, {high, POLLIN, 0}};
    int any = low < 0 ? high : low;
    if (raise(SIGALRM) || poll(old, 2, 0) != (low >= 0) + (high >= 0)) _exit(1);
    if ((low >= 0 && fcntl(low, F_GETFD)) || (high >= 0 && fcntl(high, F_GETFD) != FD_CLOEXEC) || !(fcntl(any, F_GETFL) & O_NONBLOCK)) _exit(2);
    if ((low >= 0 && fcntl(low, F_GETFL) & O_PATH) || (high >= 0 && fcntl(high, F_GETFL) & O_PATH)) _exit(5);
    if (path >= 0 && (!(fcntl(path, F_GETFL) & O_PATH) || fcntl(path, F_GETFD) != FD_CLOEXEC)) _exit(6);
    if ((low >= 0 && signalfd64(low, &alarm, 0) != low) || (high >= 0 && signalfd64(high, &alarm, 0) != high)) _exit(3);
    _exit(read(any, &one, sizeof one) != sizeof one || one.ssi_pid != (uint32_t)getpid() || poll(old, 2, 0) ? 4 : 0);
  }
  return child < 0 || waitpid(child, &status, 0) != child || !WIFEXITED(status) ? 12 : WEXITSTATUS(status);
}

static const char *forked(void) {
  sigset64_t alarm = set_of(SIGALRM, 0), all;
  sigfillset64(&all);
  pthread_sigmask64(SIG_SETMASK, &all, NULL);
  // A forked child starts with none pending.
  if (raise(SIGUSR1) || waiting(SIGUSR1) != 1) FAIL("raise(SIGUSR1)");
  int status;
  pid_t child = fork();
  if (!child) _exit(waiting(SIGUSR1));
  if (child < 0 || waitpid(child, &status, 0) != child || !WIFEXITED(status)) FAIL("fork: errno %d", errno);
  sigset64_t user = set_of(SIGUSR1, 0);
  if (WEXITSTATUS(status) || sigtimedwait64(&user, NULL, &at_once) != SIGUSR1) FAIL("a signal pending before a fork: %d in the child, or gone here", WEXITSTATUS(status));

  // Nor is one that the parent has yet to read from a descriptor pending in it, or in the way of the same signal of its own.
  int unread = signalfd64(-1, &alarm, 0);
  if (unread < 0 || raise(SIGALRM) || waiting(SIGALRM) != 1) FAIL("a signal in a descriptor");
  child = fork();
  if (!child) {
    if (waiting(SIGALRM)) _exit(1);
    struct pollfd own = {signalfd64(-1, &alarm, 0), POLLIN, 0};
    if (raise(SIGALRM) || poll(&own, 1, 0) != 1) _exit(2);
    _exit(waiting(SIGALRM) != 1 ? 3 : tgkill(getpid(), gettid(), SIGUSR2) || waiting(SIGUSR2) != 1 ? 4 : 0);  // by its own number
  }
  if (child < 0 || waitpid(child, &status, 0) != child) FAIL("fork: errno %d", errno);
  if (WIFSIGNALED(status)) FAIL("signal %d, which a forked child blocks, ended it", WTERMSIG(status));
  if (WEXITSTATUS(status) || waiting(SIGALRM) != 1) FAIL("a signal unread before a fork: %d in the child, or gone here", WEXITSTATUS(status));

  // What each sends itself is read by that one alone, through the descriptor from before the fork, by either of its numbers.
  int second = fcntl(unread, F_DUPFD_CLOEXEC, 0);
  struct signalfd_siginfo one;
  fcntl(unread, F_SETFL, O_NONBLOCK);  // of both numbers
  child = fork();
  if (!child) {
    struct pollfd old[2] = {{unread, POLLIN, 0}, {second, POLLIN, 0}};
    if (poll(old, 2, 0)) _exit(1);  // the parent's own
    if (fcntl(unread, F_GETFD) || fcntl(second, F_GETFD) != FD_CLOEXEC || !(fcntl(unread, F_GETFL) & fcntl(second, F_GETFL) & O_NONBLOCK)) _exit(2);
    if (raise(SIGALRM) || poll(old, 2, 0) != 2) _exit(3);
    if (read(second, &one, sizeof one) != sizeof one || one.ssi_pid != (uint32_t)getpid() || waiting(SIGALRM)) _exit(4);
    _exit(signalfd64(second, &alarm, 0) != second ? 5 : 0);  // still a signalfd
  }
  if (child < 0 || waitpid(child, &status, 0) != child || !WIFEXITED(status)) FAIL("fork: errno %d", errno);
  if (WEXITSTATUS(status)) FAIL("a descriptor from before a fork: %d in the child", WEXITSTATUS(status));
  struct pollfd left = {unread, POLLIN, 0};
  if (read(unread, &one, sizeof one) != sizeof one || one.ssi_signo != SIGALRM || one.ssi_pid != (uint32_t)getpid()) FAIL("the parent's signal after a fork");
  if (poll(&left, 1, 0) || waiting(SIGALRM)) FAIL("a forked child's signal in its parent's descriptor");
  close(second), close(unread);
  for (int which = 0; which < 6; which++) {
    child = fork();
    if (!child) _exit(beyond_the_limit(which));
    if (child < 0 || waitpid(child, &status, 0) != child || !WIFEXITED(status)) FAIL("fork: errno %d", errno);
    if (WEXITSTATUS(status)) FAIL("a number that cannot be replaced, or a path handle (%d): %d in the child", which, WEXITSTATUS(status));
  }

  // Nor does a thread of the parent's wait in it, which would come before the child's own descriptor.
  taken = sent_all = 0;
  pthread_t waits;
  if (pthread_create(&waits, NULL, take_alarm, NULL)) FAIL("pthread_create");
  usleep(100000);  // until it waits
  child = fork();
  if (!child) {
    struct pollfd own = {signalfd64(-1, &alarm, 0), POLLIN, 0};
    _exit(kill(getpid(), SIGALRM) || poll(&own, 1, 0) != 1);
  }
  if (child < 0 || waitpid(child, &status, 0) != child || !WIFEXITED(status)) FAIL("fork: errno %d", errno);
  while (!taken) pthread_kill(waits, SIGALRM), usleep(10000);
  sent_all = 1;
  if (pthread_join(waits, NULL)) FAIL("pthread_join");
  if (WEXITSTATUS(status)) FAIL("in a forked child, a signal waits for a thread of its parent's");
  return NULL;
}
const char *check_forked_signals(void) { return on_a_thread(forked); }

// Everything blocked on the calling thread, or its mask as it was: whether the JVM's own signals still reach it.
const char *check_block_all(int block) {
  static __thread sigset64_t before;
  sigset64_t all;
  sigfillset64(&all);
  if (pthread_sigmask64(SIG_SETMASK, block ? &all : &before, block ? &before : NULL)) FAIL("pthread_sigmask64");
  // Not SIGSEGV: a device's libsigchain may leave ART's out.
  return blocked(SIGTERM) == block && blocked(SIGUSR2) == block ? "ok" : "the mask was not kept";
}
