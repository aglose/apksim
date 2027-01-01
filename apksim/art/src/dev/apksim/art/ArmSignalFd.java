package dev.apksim.art;

import java.util.HashMap;
import java.util.Map;

/**
 * signalfd over the queues of ArmSignals. As on Linux a descriptor is a set and holds no signals: a read, a poll or an
 * epoll_wait sees what is pending for the thread that makes the call. So a signal has one place, whether it is read here,
 * waited for or unblocked, and closing a descriptor loses none. Everything but sent() runs with the looper's monitor held.
 */
final class ArmSignalFd {
  static final int RECORD = 128; // sizeof(struct signalfd_siginfo)
  private static final int NONBLOCK = 0x800, CLOEXEC = 0x80000;

  /** What duplicates share. */
  private static final class Open {
    long set;
    boolean nonblocking;
  }
  private static final class Number {
    final Open open;
    boolean cloexec;
    Number(Open open) { this.open = open; }
  }

  private final ArmRuntime rt;
  private final Map<Integer, Number> numbers = new HashMap<>();
  private volatile boolean used; // a VM without descriptors pays nothing for each signal
  private int arrived;

  ArmSignalFd(ArmRuntime rt) { this.rt = rt; }

  private ArmLooper looper() { return rt.libc.looper; } // made after this

  boolean full() { return numbers.size() >= 1024; }

  /** signalfd4: a new descriptor for -1, else another set for the one there is. */
  long open(int fd, long mask, int flags, long tls) {
    long set;
    try { set = rt.mem.read(mask, 8) & ~ArmSignals.NEVER; }
    catch (ArmMemory.Fault badAddress) { return looper().error(tls, 14); }
    if ((flags & ~(NONBLOCK | CLOEXEC)) != 0) return looper().error(tls, 22);
    if (fd != -1) {
      Number number = numbers.get(fd);
      if (number == null) return looper().error(tls, exists(fd, tls) ? 22 : 9);
      number.open.set = set; // the flags count for a new one only
      changed();
      return fd;
    }
    if (full()) return looper().error(tls, 24);
    Open open = new Open();
    open.set = set;
    open.nonblocking = (flags & NONBLOCK) != 0;
    Number number = new Number(open);
    number.cloexec = (flags & CLOEXEC) != 0;
    fd = looper().newFd();
    numbers.put(fd, number);
    used = true;
    return fd;
  }

  private boolean exists(int fd, long tls) {
    return rt.libc.files.regular(fd) || rt.libc.files.directory(fd) || looper().call("fcntl", new long[]{fd, 1, 0}, tls) >= 0; // F_GETFD
  }

  /** A signal is in some thread's queue. The caller may hold the looper's monitor, but no inbox's. */
  void sent() {
    if (used) synchronized (looper()) { changed(); }
  }

  private void changed() {
    arrived++;
    looper().notifyAll();
  }

  boolean contains(int fd) { return numbers.containsKey(fd); }

  /** For an edge-triggered epoll. Linux too wakes one for every signal and only then looks whose it is. */
  int arrived() { return arrived; }

  int ready(int fd, long tls) {
    ArmRuntime.State thread = rt.signals.thread(tls);
    return thread != null && (ArmSignals.blocked(thread) & numbers.get(fd).open.set) != 0 ? 1 : 0;
  }

  /** As many whole records as there are signals and room. Waits for the first only. */
  long read(int fd, long to, long length, long tls) {
    if (length < RECORD) return looper().error(tls, 22);
    Open open = numbers.get(fd).open;
    ArmRuntime.State thread = rt.signals.thread(tls);
    long done = 0;
    while (length - done >= RECORD) {
      byte[] record = rt.signals.record(thread, open.set);
      if (record != null) {
        rt.mem.put(to + done, record);
        done += RECORD;
        continue;
      }
      if (done != 0) break;
      if (open.nonblocking) return looper().error(tls, 11);
      if (!looper().pause(Long.MAX_VALUE)) return looper().error(tls, 4);
      Number now = numbers.get(fd);
      if (now == null || now.open != open) return looper().error(tls, 9);
    }
    return done;
  }

  long fcntl(int fd, long command, long argument, long tls) {
    Number number = numbers.get(fd);
    switch ((int) command) {
      case 1: return number.cloexec ? 1 : 0;
      case 2: number.cloexec = (argument & 1) != 0; return 0;
      case 3: return number.open.nonblocking ? NONBLOCK | 2 : 2; // O_RDWR, though there is nothing to write
      case 4: number.open.nonblocking = (argument & NONBLOCK) != 0; return 0;
      default: return looper().error(tls, 22);
    }
  }

  void duplicate(int from, int to, boolean cloexec) {
    Number copy = new Number(numbers.get(from).open);
    copy.cloexec = cloexec;
    numbers.put(to, copy);
  }

  /** What duplicates share, for a message that carries one. Null if this is no signalfd. */
  Object shared(int fd) {
    Number number = numbers.get(fd);
    return number == null ? null : number.open;
  }

  void install(int fd, Object shared, boolean cloexec) {
    Number number = new Number((Open) shared);
    number.cloexec = cloexec;
    numbers.put(fd, number);
    used = true;
  }

  void close(int fd) {
    numbers.remove(fd);
    used = !numbers.isEmpty();
  }
}
