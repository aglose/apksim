package dev.apksim.art;

import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/** Descriptor and frame callbacks run on the owning Java queue or a polling guest pthread.
 * Descriptor numbers and callback addresses are guest-side. No native fd or extra timer thread. */
final class ArmLooper {
  private final ArmRuntime rt;
  private final Loopers loops;
  private final Map<Integer, Timer> timers = new HashMap<>();
  private final Map<Integer, Counter> counters = new HashMap<>();
  private static final class Counter {
    long value;
    final boolean semaphore;
    int arrived;
    boolean nonblocking;
    Counter(long value, long flags) {
      this.value = value & 0xffffffffL;
      semaphore = (flags & 1) != 0;
      nonblocking = (flags & 0x800) != 0;
    }
  }
  private final Map<Integer, Pipe> pipes = new HashMap<>();
  // Only sockets handed to Java have a wrapper. The looper still owns the number and its only close.
  private final Map<Integer, Descriptors.Fd> adopted = new HashMap<>();
  private final Map<Integer, Map<Integer, Watch>> polls = new HashMap<>();
  // Interest sets that messages in flight hold, by identity, and how many do. A number that closes leaves these too.
  private final Map<Map<Integer, Watch>, Integer> sentPolls = new java.util.IdentityHashMap<>();
  private static final class Watch {
    int events, seen;
    long stamp; // of the descriptor at the last look
    final long data;
    Watch(int events, long data) { this.events = events; this.data = data; }
  }
  static class Pipe {
    final byte[] queue = new byte[65536];
    Pipe peer;
    boolean shut; // shutdown(SHUT_WR): the peer reads what is left, then the end
    int refs = 1;
    int ownerType, ownerId; // F_GETOWN_EX, shared by duplicate descriptors
    long ownerThread;
    int signal, asyncFd = -1;
    final int mode; // read-only, write-only, or a duplex local stream
    int count;
    int arrived, freed; // times that data came in, and that a full peer got room again
    boolean nonblocking, cloexec;
    Pipe(int mode, boolean nonblocking) { this(mode, nonblocking, false); }
    Pipe(int mode, boolean nonblocking, boolean cloexec) {
      this.mode = mode;
      this.nonblocking = nonblocking;
      this.cloexec = cloexec;
    }
    int take(byte[] to, int at, int limit, boolean peek) {
      int n = Math.min(limit, count);
      System.arraycopy(queue, 0, to, at, n);
      if (!peek) {
        if (n != 0 && count == queue.length) peer.freed++;
        count -= n;
        System.arraycopy(queue, n, queue, 0, count);
      }
      return n;
    }
    int put(byte[] from, int at, int length) {
      int n = Math.min(length, queue.length - count);
      System.arraycopy(from, at, queue, count, n);
      count += n;
      if (n != 0) arrived++;
      return n;
    }
  }

  /** The two ends of a stream inside this VM. */
  static Pipe[] pair() {
    Pipe a = new Pipe(2, false), b = new Pipe(2, false);
    a.peer = b;
    b.peer = a;
    return new Pipe[]{a, b};
  }
  final ArmSockets net;
  final ArmInotify inotify;
  private final ArmSignalFd signalfds;
  private final Map<Long, Long> workers = new HashMap<>();  // the looper of each thread
  private final Map<Long, Integer> loopers = new HashMap<>(); // their references
  private final java.util.Set<Long> wakes = new java.util.HashSet<>();
  final ArmChoreographer frames;
  private final Map<Long, Vm.Obj> queues = new HashMap<>();
  private long main;

  // A Java Looper has already prepared this thread. A plain pthread needs ALooper_prepare.
  long forThread(long tls, boolean prepare) {
    Vm.Obj queue = loops.looper();
    if (queue == loops.mainLooper()) {
      if (main == 0) {
        main = rt.mem.allocate(8);
        queues.put(main, queue);
      }
      return main;
    }
    Long id = workers.get(tls);
    if (id == null) {
      if (!prepare && queue == null) return 0;
      id = rt.mem.allocate(8);
      workers.put(tls, id);
      loopers.put(id, 1);
    }
    if (queue != null) queues.put(id, queue);
    return id;
  }

  private final Map<Long, Map<Integer, Listener>> listeners = new HashMap<>();

  // A queue's eventfd remains readable until the last event is taken. The same fd works
  // for poll(2), ALooper_pollOnce and callback-based delivery on the main thread.
  final class Signal {
    final int fd = newFd();
    private final Counter counter = new Counter(0, 0x800);
    private long owner;

    Signal() { counters.put(fd, counter); }

    void attach(long id, int ident, long callback, long data) {
      detach();
      if (counters.get(fd) != counter || id == 0 || id != main && !loopers.containsKey(id)) return;
      owner = id;
      listen(new Listener(id, fd, ident, 1, callback, data));
    }

    void detach() {
      if (counters.get(fd) == counter) unlisten(owner, fd);
      owner = 0;
      ArmLooper.this.notifyAll();
    }

    void close() {
      detach();
      if (counters.get(fd) == counter) ArmLooper.this.close(fd);
    }

    void set(boolean ready) {
      if (ready && counter.value == 0) counter.arrived++;
      counter.value = ready ? 1 : 0;
      changed(null);
    }
  }

  // Both ends and all duplicates of a pipe can change readiness in one transfer. A timer
  // that was read or reset needs a new deadline on every queue watching it.
  void changed(Timer reset) {
    notifyAll();
    if (listeners.isEmpty()) return;
    for (Long id : queues.keySet()) {
      var watching = listeners.get(id);
      if (watching == null) continue;
      for (Listener l : watching.values()) {
        if (timers.get(l.fd) != reset) continue;
        if (reset != null) l.cancel();
        l.schedule();
      }
    }
  }

  private boolean unlisten(long owner, int fd) {
    var watching = listeners.get(owner);
    Listener l = watching == null ? null : watching.remove(fd);
    if (l == null) return false;
    l.cancel();
    return true;
  }

  private void listen(Listener l) {
    unlisten(l.owner, l.fd);
    listeners.computeIfAbsent(l.owner, ignored -> new HashMap<>()).put(l.fd, l);
    l.schedule();
    notifyAll();
  }

  // A worker can call ALooper_pollOnce itself even when it has a Java queue.
  // Network sockets and inotify have no transition hook for automatic Java dispatch. What a signalfd
  // has depends on the thread that asks.
  private boolean pollOnly(int fd) { return net.pollOnly(fd) || inotify.contains(fd) || signalfds.contains(fd); }

  private final class Listener implements Runnable {
    final long owner, callback, data;
    final int fd, ident, mask;
    final Vm.Obj queue, task;
    boolean posted;

    Listener(long owner, int fd, int ident, int events, long callback, long data) {
      this.owner = owner;
      this.fd = fd;
      this.ident = ident;
      mask = events;
      this.callback = callback;
      this.data = data;
      queue = pollOnly(fd) ? null : queues.get(owner);
      task = queue == null || callback == 0 ? null : Loopers.task(this);
    }

    int events(long[] delay, long tls) {
      int bits = ready(fd, delay, tls);
      // POLLIN, POLLOUT, POLLERR and POLLHUP -> ALOOPER_EVENT_*.
      return ((bits & 1) | (bits & 28) >> 1) & (mask | 12);
    }

    void cancel() {
      if (posted) loops.remove(queue, task);
      posted = false;
    }

    void schedule() {
      if (task == null || posted) return;
      Timer timer = timers.get(fd);
      if (timer == null) {
        if (events(null, 0) != 0) posted = loops.post(queue, task, 0) != 0;
      } else if (timer.due != 0) {
        long delay = Math.max(0, timer.due - clock(timer.clock));
        posted = loops.post(queue, task, delay / 1_000_000 + (delay % 1_000_000 == 0 ? 0 : 1)) != 0;
      }
    }

    boolean current() {
      var watching = listeners.get(owner);
      return watching != null && watching.get(fd) == this;
    }

    // Recheck after dequeue. A read, a replacement or a close and reuse can win the race.
    public void run() {
      int bits;
      synchronized (ArmLooper.this) {
        if (!current()) return;
        // A timer can have been rearmed after this task was taken from the queue.
        if (timers.containsKey(fd)) cancel();
        else posted = false;
        bits = events(null, 0); // 0: a signalfd, the only one to ask, never gets here
        if (bits == 0) { schedule(); return; }
      }
      invoke(bits);
    }

    void invoke(int bits) {
      int keep = (int) rt.function(callback, fd, bits, data);
      synchronized (ArmLooper.this) {
        if (!current()) return;
        if (keep == 0) unlisten(owner, fd);
        else schedule();
      }
    }
  }

  ArmLooper(ArmRuntime rt) {
    this.rt = rt;
    frames = new ArmChoreographer(rt, this);
    net = new ArmSockets(rt, this);
    inotify = new ArmInotify(rt, this);
    signalfds = rt.signals.descriptors;
    loops = rt.vm.framework.loopers;
  }

  static long clock(int id) {
    return switch (id) {
      case 0 -> System.currentTimeMillis() * 1_000_000L;
      case 1, 4, 6, 7, 9 -> System.nanoTime();
      case 5 -> System.currentTimeMillis() * 1_000_000L; // coarse
      case 2 -> Stats.cpuMillis() * 1_000_000L;
      case 3 -> {
        // Match /proc and remote thread clocks on a JVM without CPU accounting for this worker.
        var bean = java.lang.management.ManagementFactory.getThreadMXBean();
        yield bean.isCurrentThreadCpuTimeSupported() ? Math.max(0, bean.getCurrentThreadCpuTime()) : 0;
      }
      default -> throw new UnsupportedOperationException("ARM64 clock " + id);
    };
  }

  long timespec(long ptr) {
    long sec = rt.mem.read(ptr, 8), ns = rt.mem.read(ptr + 8, 8);
    if (sec < 0 || ns < 0 || ns >= 1_000_000_000) return -1;
    long whole = TimeUnit.SECONDS.toNanos(sec);
    return Math.min(whole, Long.MAX_VALUE - ns) + ns;
  }

  void putTime(long ptr, long ns) {
    rt.mem.write(ptr, 8, Math.floorDiv(ns, 1_000_000_000));
    rt.mem.write(ptr + 8, 8, Math.floorMod(ns, 1_000_000_000));
  }

  private static final class Timer {
    final int clock;
    long due, period;
    boolean nonblocking;
    int arrived;
    Timer(int clock) { this.clock = clock; }
  }

  long error(long tls, int code) {
    rt.mem.write(tls + 96, 4, code);
    return -1;
  }

  int newFd() { return rt.libc.files.numbers.take(); }
  synchronized boolean socket(int fd) { return net.sockets.containsKey(fd); }
  synchronized long socketInode(int fd) {
    Pipe pair = pipes.get(fd);
    Object socket = pair != null && pair.mode == 2 ? pair : net.sockets.get(fd);
    return socket == null ? 0 : 1L << 32 | Integer.toUnsignedLong(System.identityHashCode(socket));
  }

  synchronized Descriptors.Fd socketDescriptor(int fd, boolean copy) {
    if (!socket(fd)) return null;
    if (copy) fd = (int) duplicate(fd, -1, 0, 0);
    return adopted.computeIfAbsent(fd, n -> new Descriptors.Fd(n, this));
  }

  boolean releaseSocket(Descriptors.Fd fd, boolean detach) {
    boolean done;
    synchronized (this) {
      if (!adopted.remove(fd.number, fd)) return false;
      fd.invalidate();
      done = detach || remove(fd.number);
    }
    net.unix.flush(); // as in close
    return done;
  }

  Pipe pipe(int fd) { return pipes.get(fd); }

  synchronized int addPipe(Pipe end) {
    if (pipes.size() >= 1024) return -24; // EMFILE
    int fd = newFd();
    pipes.put(fd, end);
    return fd;
  }

  /** A wait on one of the engine's own threads. False once the VM has ended. */
  boolean idle() {
    if (rt.vm.threads.closed) return false;
    try { wait(100); } catch (InterruptedException e) { return false; }
    return true;
  }

  boolean pause(long ns) {
    rt.vm.threads.checkFailure();
    if (rt.vm.threads.closed) throw new java.util.concurrent.CancellationException();
    try {
      int depth = rt.mem.idle.pause();
      try { TimeUnit.NANOSECONDS.timedWait(this, Math.min(ns, 100_000_000)); }
      finally { rt.mem.idle.resume(depth); }
      return true;
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return false;
    }
  }

  private long event(int fd, Counter counter, long ptr, long length, boolean read, long tls) {
    if (length < 8) return error(tls, 22);
    long add = read ? 0 : rt.mem.read(ptr, 8);
    if (add == -1L) return error(tls, 22);
    while (read ? counter.value == 0 : Long.compareUnsigned(add, -2L - counter.value) > 0) {
      if (counter.nonblocking) return error(tls, 11);
      if (!pause(Long.MAX_VALUE)) return error(tls, 4);
      if (!counters.containsKey(fd)) return error(tls, 9);
    }
    if (read) {
      long value = counter.semaphore ? 1 : counter.value;
      rt.mem.write(ptr, 8, value);
      counter.value -= value;
    } else {
      counter.value += add;
      counter.arrived++;
    }
    changed(null);
    return 8;
  }

  // Only an F_OWNER_TID within this guest can receive a pipe notification.
  private void notifyPipe(Pipe end, boolean input) {
    if (end.asyncFd < 0 || end.ownerThread == 0 || end.refs == 0) return;
    int signal = end.signal == 0 ? 29 : end.signal; // SIGIO by default
    rt.signals.send(end.ownerThread, signal, new ArmSignals.PipeEvent(end.asyncFd, input));
  }

  synchronized long transfer(int fd, long ptr, long length, boolean read, long tls) {
    if (read && inotify.contains(fd)) return inotify.read(fd, ptr, length, tls);
    if (inotify.contains(fd)) return error(tls, 22);
    if (signalfds.contains(fd)) return read ? signalfds.read(fd, ptr, length, tls) : error(tls, 22);
    if (read && timers.containsKey(fd)) return expired(fd, ptr, length, tls);
    Counter counter = counters.get(fd);
    if (counter != null) return event(fd, counter, ptr, length, read, tls);
    Pipe end = pipes.get(fd);
    if (end == null || end.mode == (read ? 1 : 0)) return error(tls, 9);
    Pipe p = read ? end : end.peer;
    if (length == 0) return 0;
    if (length < 0) return error(tls, 22);
    while (read ? p.count == 0 : p.count == p.queue.length) {
      if (!pipes.containsKey(fd)) return error(tls, 9);
      if (end.peer.refs == 0 || read && end.peer.shut) return read ? 0 : error(tls, 32);
      if (end.nonblocking) return error(tls, 11);
      if (!pause(Long.MAX_VALUE)) return error(tls, 4);
    }
    int n = (int) Math.min(length, read ? p.count : p.queue.length - p.count);
    if (read) {
      boolean full = p.count == p.queue.length;
      byte[] data = new byte[n];
      n = p.take(data, 0, n, true); // a bad address leaves the bytes where they are
      rt.mem.put(ptr, data, 0, n);
      p.take(data, 0, n, false);
      if (full) notifyPipe(p.peer, false);
    } else {
      if (end.peer.refs == 0) return error(tls, 32);
      System.arraycopy(rt.mem.get(ptr, n), 0, p.queue, p.count, n);
      p.count += n;
      p.arrived++;
      notifyPipe(p, true);
    }
    changed(null);
    return n;
  }

  int ready(Pipe p) {
    Pipe peer = p.peer;
    int events = p.count != 0 ? 1 : 0;
    if (peer.refs == 0) events |= p.mode == 1 ? 8 : p.mode == 2 ? 0x2015 : 16; // EPOLLRDHUP, EPOLLHUP, readable and writable
    else {
      if (p.mode != 0 && peer.count < peer.queue.length) events |= 4;
      if (peer.shut) events |= 0x2001;
    }
    return events;
  }

  /** poll(2) events that are true now, or 0. A timer that is still to fire shortens the wait. */
  private int ready(int fd, long[] wait, long tls) {
    if (inotify.contains(fd)) return inotify.ready(fd);
    if (signalfds.contains(fd)) return signalfds.ready(fd, tls);
    Counter counter = counters.get(fd);
    if (counter != null) return (counter.value != 0 ? 1 : 0) | (counter.value != -2L ? 4 : 0);
    Pipe p = pipes.get(fd);
    if (p != null) return ready(p);
    ArmSockets.Socket socket = net.sockets.get(fd);
    if (socket != null) return net.ready(fd, socket);
    Timer t = timers.get(fd);
    if (t == null || t.due == 0) return 0;
    long left = t.due - clock(t.clock);
    if (left <= 0) return 1;
    if (wait != null) wait[0] = Math.min(wait[0], left);
    return 0;
  }

  /**
   * How often data came in (high half) and room to write came back (low half). What is ready now cannot show an
   * edge-triggered wait that a reader emptied the queue and it filled again since the last look, and a phone wakes
   * the waiter for that.
   */
  private long stamp(int fd) {
    if (inotify.contains(fd)) return (long) inotify.arrived(fd) << 32;
    if (signalfds.contains(fd)) return (long) signalfds.arrived() << 32;
    Counter counter = counters.get(fd);
    if (counter != null) return (long) counter.arrived << 32;
    Timer t = timers.get(fd);
    if (t != null) return (long) t.arrived << 32;
    ArmSockets.Socket socket = net.sockets.get(fd);
    Pipe p = socket != null ? socket.end : pipes.get(fd);
    int arrived = (socket == null ? 0 : socket.arrived) + (p == null ? 0 : p.arrived);
    int freed = p != null ? p.freed : socket != null ? socket.freed : 0;
    return (long) arrived << 32 | freed & 0xffffffffL;
  }

  boolean known(int fd) { return net.sockets.containsKey(fd) || pipes.containsKey(fd) || timers.containsKey(fd) || counters.containsKey(fd) || inotify.contains(fd) || signalfds.contains(fd); }

  synchronized int available(int fd) {
    if (inotify.contains(fd)) return inotify.available(fd);
    ArmSockets.Socket socket = net.sockets.get(fd);
    if (socket != null) return net.available(socket);
    Pipe p = pipes.get(fd);
    return p != null ? p.count : counters.containsKey(fd) ? 8 : -1;
  }

  // Android AArch64 struct epoll_event places the opaque data word at offset eight.
  private long await(int poll, long ptr, int limit, int timeout, long tls) {
    if (limit <= 0) return error(tls, 22);
    long start = System.nanoTime();
    long[] wait = {0};
    while (true) {
      Map<Integer, Watch> watches = polls.get(poll);
      if (watches == null) return error(tls, 9);
      wait[0] = timeout < 0 ? Long.MAX_VALUE : TimeUnit.MILLISECONDS.toNanos(timeout) - (System.nanoTime() - start);
      int n = 0;
      for (var item : watches.entrySet()) {
        Watch watch = item.getValue();
        int events = ready(item.getKey(), wait, tls) & (watch.events | 24);
        if ((watch.events & 1 << 31) != 0) { // EPOLLET: only what became ready since the last time
          long stamp = stamp(item.getKey()), news = stamp ^ watch.stamp;
          int fresh = events & (~watch.seen | (news >>> 32 != 0 ? 1 : 0) | ((int) news != 0 ? 4 : 0));
          watch.seen = events;
          watch.stamp = stamp;
          if (fresh == 0) continue;
        }
        if (events == 0) continue;
        rt.mem.write(ptr + 16L * n, 4, events);
        rt.mem.write(ptr + 16L * n + 8, 8, watch.data);
        if ((watch.events & 1 << 30) != 0) watch.events = 0; // EPOLLONESHOT
        if (++n == limit) break;
      }
      if (n != 0 || wait[0] <= 0) return n;
      if (!pause(wait[0])) return error(tls, 4);
    }
  }

  // struct pollfd is an int and two shorts. A file is always ready.
  private long poll(long list, long count, long ns, long tls) {
    if (count < 0 || count > 4096) return error(tls, 22);
    long start = System.nanoTime();
    long[] wait = {0};
    while (true) {
      wait[0] = ns < 0 ? Long.MAX_VALUE : ns - (System.nanoTime() - start);
      int n = 0;
      for (int i = 0; i < count; i++) {
        long at = list + 8L * i;
        int fd = (int) rt.mem.read(at, 4), wanted = (int) rt.mem.read(at + 4, 2);
        int events = fd < 0 ? 0 : known(fd) ? ready(fd, wait, tls) & (wanted | 24)
            : rt.libc.files.poll(fd, wanted);
        rt.mem.write(at + 6, 2, events);
        if (events != 0) n++;
      }
      if (n != 0 || wait[0] <= 0) return n;
      if (!pause(wait[0])) return error(tls, 4);
    }
  }

  private long expired(int fd, long to, long length, long tls) {
    Timer t = timers.get(fd);
    if (length < 8) return error(tls, 22);
    while (true) {
      long now = clock(t.clock);
      if (t.due != 0 && now >= t.due) {
        long n = 1 + (t.period == 0 ? 0 : (now - t.due) / t.period);
        rt.mem.write(to, 8, n);
        t.due = t.period == 0 ? 0 : t.due + t.period * n;
        t.arrived++; // the next time it fires is news, whoever looked in between
        changed(t);
        return 8;
      }
      if (t.nonblocking) return error(tls, 11);
      if (!pause(t.due == 0 ? Long.MAX_VALUE : t.due - now)) return error(tls, 4);
      if (timers.get(fd) != t) return error(tls, 9);
    }
  }

  synchronized void detach(long tls) {
    Long id = workers.remove(tls);
    if (id != null) {
      wakes.remove(id);
      frames.detach(id);
      queues.remove(id);
      // Flutter can hold a reference and remove its timer after joining the worker.
      // Drop the dead Java queue and invalidate queued tasks, keeping the native registrations.
      var watching = listeners.get(id);
      if (watching != null) watching.replaceAll((fd, l) -> {
        l.cancel();
        return l.queue == null ? l : new Listener(id, fd, l.ident, l.mask, l.callback, l.data);
      });
      release(id);
    }
  }

  /** The last reference frees a looper. Its thread holds one, and another thread can outlive it with its own. */
  private void release(long id) {
    if (loopers.merge(id, -1, Integer::sum) > 0) return;
    loopers.remove(id);
    wakes.remove(id); // another holder may have signalled it after detach
    listeners.remove(id);
    rt.mem.free(id);
  }

  long poll(int timeout, long tls, long outFd, long outEvents, long outData) {
    long start = System.nanoTime();
    Runnable frame = null;
    Listener selected = null;
    int events = 0;
    synchronized (this) {
      long id = forThread(tls, false);
      if (id == 0) return -4; // ALOOPER_POLL_ERROR
      while (true) {
        rt.vm.threads.checkFailure();
        if (wakes.remove(id)) return -1;
        long wait = timeout < 0 ? Long.MAX_VALUE : TimeUnit.MILLISECONDS.toNanos(timeout) - (System.nanoTime() - start);
        long next = frames.next(id);
        if (next != Long.MAX_VALUE) {
          long now = System.nanoTime();
          if (now >= next) { frame = frames.take(id, now); break; }
          wait = Math.min(wait, next - now);
        }
        var watching = listeners.get(id);
        if (watching != null) {
          long[] delay = {wait};
          for (Listener l : watching.values()) {
            events = l.events(delay, tls);
            if (events == 0) continue;
            if (l.callback == 0) {
              if (outFd != 0) rt.mem.write(outFd, 4, l.fd);
              if (outEvents != 0) rt.mem.write(outEvents, 4, events);
              if (outData != 0) rt.mem.write(outData, 8, l.data);
              return l.ident;
            }
            l.cancel(); // pollOnce will consume the readiness before the Java queue runs
            selected = l;
            break;
          }
          if (selected != null) break;
          wait = delay[0];
        }
        if (wait <= 0) return -3;
        if (!pause(wait)) {
          if (rt.vm.threads.closed) throw new java.util.concurrent.CancellationException();
          return -1;
        }
      }
    }
    if (frame != null) frame.run();
    else selected.invoke(events);
    return -2;
  }

  long call(String name, long[] x, long tls) {
    if (name.equals("close")) return close((int) x[0]) ? 0 : error(tls, 9); // it takes the monitor itself
    return locked(name, x, tls);
  }

  private synchronized long locked(String name, long[] x, long tls) {
    long a = x[0], b = x[1], c = x[2];
    switch (name) {
      case "ALooper_forThread": case "ALooper_prepare":
        return forThread(tls, name.equals("ALooper_prepare"));
      case "ALooper_acquire": case "ALooper_release":
        if (a == 0 || a != main && !loopers.containsKey(a)) throw new IllegalArgumentException("ARM64 invalid ALooper");
        if (a != main) if (name.endsWith("acquire")) loopers.merge(a, 1, Integer::sum); else release(a);
        return 0;
      case "ALooper_wake":
        if (a == 0 || a != main && !loopers.containsKey(a)) throw new IllegalArgumentException("ARM64 invalid ALooper");
        // The main thread can be in a guest pollOnce instead of the Java control loop.
        wakes.add(a);
        notifyAll();
        if (a == main) rt.vm.wakeMain();
        return 0;
      case "eventfd": {
        if ((b & ~0x80801L) != 0) return error(tls, 22);
        if (counters.size() >= 1024) return error(tls, 24);
        int fd = newFd();
        counters.put(fd, new Counter(a, b));
        return fd;
      }
      case "timerfd_create": {
        if (a != 0 && a != 1 && a != 7) return error(tls, 22);
        if (timers.size() >= 1024) return error(tls, 24);
        int fd = newFd();
        Timer timer = new Timer((int) a);
        timer.nonblocking = (b & 0x800) != 0;
        timers.put(fd, timer);
        return fd;
      }
      case "socketpair": { // AF_UNIX inside this VM. No socket ever leaves it.
        long result = net.pair((int) a, (int) b, (int) c, x[3], tls);
        if (result == 0) for (int i = 0; i < 2; i++)
          rt.libc.files.numbers.cloexec((int) rt.mem.read(x[3] + 4L * i, 4), (b & 0x80000) != 0);
        return result;
      }
      case "pipe": case "pipe2": {
        if (pipes.size() >= 1024) return error(tls, 24);
        if (name.equals("pipe2") && (b & ~0x80800L) != 0) return error(tls, 22);
        int fd = newFd(), other = newFd();
        boolean nonblocking = !name.equals("pipe") && (b & 0x800) != 0;
        boolean cloexec = !name.equals("pipe") && (b & 0x80000) != 0;
        rt.mem.write(a, 4, fd);
        rt.mem.write(a + 4, 4, other);
        Pipe left = new Pipe(0, nonblocking, cloexec), right = new Pipe(1, nonblocking, cloexec);
        left.peer = right;
        right.peer = left;
        pipes.put(fd, left);
        pipes.put(other, right);
        return 0;
      }
      case "fcntl": {
        // Duplicates share the open descriptor, including the epoll interest set.
        if (b == 0 || b == 1030) {
          if ((int) c < 0 || c >= FdNumbers.LIMIT) return error(tls, 22);
          return duplicate((int) a, -1, (int) c, tls, b == 1030);
        }
        if (signalfds.contains((int) a)) return signalfds.fcntl((int) a, b, c, tls);
        if (inotify.contains((int) a)) return inotify.fcntl((int) a, b, c, tls);
        Pipe pipeFd = pipes.get((int) a);
        if (pipeFd != null && (b == 1 || b == 2)) {
          if (b == 1) return pipeFd.cloexec ? 1 : 0;
          pipeFd.cloexec = (c & 1) != 0;
          return 0;
        }
        if (b == 1 || b == 2) return known((int) a) || polls.containsKey((int) a) ? b == 1 ? 1 : 0 : error(tls, 9); // FD_CLOEXEC
        ArmSockets.Socket socket = net.sockets.get((int) a);
        if (socket != null) {
          if (b == 3) return (socket.nonblocking ? 0x800 : 0) | 2;
          if (b == 4) { socket.nonblocking = (c & 0x800) != 0; return 0; }
          return error(tls, 22);
        }
        Timer timer = timers.get((int) a);
        if (timer != null) {
          if (b == 3) return timer.nonblocking ? 0x802 : 2;
          if (b == 4) { timer.nonblocking = (c & 0x800) != 0; return 0; }
          return error(tls, 22);
        }
        Counter counter = counters.get((int) a);
        if (counter != null) {
          if (b == 3) return (counter.nonblocking ? 0x800 : 0) | 2;
          if (b == 4) { counter.nonblocking = (c & 0x800) != 0; return 0; }
          return error(tls, 22);
        }
        Pipe p = pipes.get((int) a);
        if (p == null) return error(tls, 9);
        if (b == 15) { // F_SETOWN_EX on a guest pipe
          int type = (int) rt.mem.read(c, 4), id = (int) rt.mem.read(c + 4, 4);
          if (type < 0 || type > 2) return error(tls, 22);
          if (id != 0 && (type == 0 ? rt.vm.threads.findByTid(id) == null : id != ProcessHandle.current().pid()))
            return error(tls, 3);
          p.ownerType = type;
          p.ownerId = id;
          p.ownerThread = type == 0 && id != 0 && rt.host == null ? rt.signals.pthread(id) : 0;
          return 0;
        }
        if (b == 16) { // F_GETOWN_EX
          rt.mem.write(c, 4, p.ownerType);
          rt.mem.write(c + 4, 4, p.ownerId);
          return 0;
        }
        if (b == 10) { // F_SETSIG
          if ((int) c < 0 || (int) c > 64) return error(tls, 22);
          p.signal = (int) c;
          return 0;
        }
        if (b == 11) return p.signal; // F_GETSIG
        if (b == 3) return (p.nonblocking ? 0x800 : 0) | (p.asyncFd >= 0 ? 0x2000 : 0) | p.mode;
        if (b == 4) {
          p.nonblocking = (c & 0x800) != 0;
          p.asyncFd = (c & 0x2000) != 0 ? (int) a : -1;
          return 0;
        }
        return error(tls, 22);
      }
      case "epoll_create": case "epoll_create1": {
        if (name.equals("epoll_create1") && (a & ~0x80000L) != 0) return error(tls, 22);
        if (name.equals("epoll_create") && (int) a <= 0) return error(tls, 22);
        if (polls.size() >= 128) return error(tls, 24);
        int fd = newFd();
        polls.put(fd, new HashMap<>());
        return fd;
      }
      case "epoll_ctl": {
        int fd = (int) c;
        Map<Integer, Watch> watches = polls.get((int) a);
        if (fd == (int) a) return error(tls, 22);
        if (rt.libc.files.regular(fd)) return error(tls, 1); // a file cannot be watched
        if (watches == null || !known(fd)) return error(tls, 9);
        if (b == 1 && watches.containsKey(fd)) return error(tls, 17);
        if (b != 1 && !watches.containsKey(fd)) return error(tls, 2);
        if (b == 2) watches.remove(fd);
        else if (b == 1 || b == 3)
          watches.put(fd, new Watch((int) rt.mem.read(x[3], 4), rt.mem.read(x[3] + 8, 8)));
        else return error(tls, 22);
        notifyAll();
        return 0;
      }
      case "poll": case "__poll_chk": return poll(a, b & 0xffffffffL, (int) c < 0 ? -1 : (int) c * 1_000_000L, tls);
      case "ppoll": {
        // Only a null timeout means wait forever. timespec also returns -1 for invalid input.
        long timeout = c == 0 ? -1 : timespec(c);
        if (c != 0 && timeout < 0) return error(tls, 22);
        return poll(a, b & 0xffffffffL, timeout, tls);
      }
      case "timerfd_gettime": {
        Timer t = timers.get((int) a);
        if (t == null) return error(tls, 9);
        putTime(b, t.period);
        putTime(b + 16, t.due == 0 ? 0 : Math.max(1, t.due - clock(t.clock)));
        return 0;
      }
      case "epoll_wait": case "epoll_pwait": return await((int) a, b, (int) c, (int) x[3], tls);
      case "timerfd_settime": {
        Timer t = timers.get((int) a);
        if (t == null) return error(tls, 9);
        long period = timespec(c), time = timespec(c + 16), now = clock(t.clock);
        if (period < 0 || time < 0 || (b & ~1L) != 0) return error(tls, 22);
        if (x[3] != 0) {
          putTime(x[3], t.period);
          putTime(x[3] + 16, Math.max(0, t.due - now));
        }
        t.period = period;
        t.due = time == 0 || b == 1 ? time : Math.min(time, Long.MAX_VALUE - now) + now;
        changed(t);
        return 0;
      }
      case "ALooper_addFd": case "ALooper_removeFd": {
        if (a == 0 || a != main && !loopers.containsKey(a)) return -1;
        int fd = (int) b;
        if (name.equals("ALooper_removeFd")) return unlisten(a, fd) ? 1 : 0;
        if (!known(fd) || x[4] == 0 && (int) c < 0) return -1;
        if (timers.containsKey(fd) && (x[3] & 1) == 0) return -1;
        if (a == main && (x[4] == 0 || pollOnly(fd))) return -1;
        listen(new Listener(a, fd, (int) c, (int) x[3], x[4], x[5]));
        return 1;
      }
      default: throw new UnsupportedOperationException("ARM64 event " + name);
    }
  }

  /** A caller that holds the monitor leaves what the queues carried to the next flush without it. */
  boolean close(int fd) {
    boolean open = remove(fd);
    net.unix.flush(); // what a queue still carried, without the monitor
    return open;
  }

  private void unwatch(int fd) {
    for (var watches : polls.values()) watches.remove(fd);
    for (var watches : sentPolls.keySet()) watches.remove(fd);
  }

  private synchronized boolean remove(int fd) {
    if (inotify.contains(fd) || signalfds.contains(fd)) {
      unwatch(fd);
      for (long id : listeners.keySet()) unlisten(id, fd);
      if (!inotify.close(fd)) signalfds.close(fd);
      notifyAll();
      rt.libc.files.numbers.free(fd);
      return true;
    }
    ArmSockets.Socket socket = net.sockets.get(fd);
    Pipe end = pipes.get(fd);
    Timer t = timers.get(fd);
    if (socket == null && end == null && t == null && !polls.containsKey(fd) && !counters.containsKey(fd)) return false;
    unwatch(fd);
    for (long id : listeners.keySet()) unlisten(id, fd);
    if (socket != null) {
      Descriptors.Fd owner = adopted.remove(fd);
      if (owner != null) owner.invalidate();
      net.close(fd);
    }
    else if (end != null) { pipes.remove(fd); net.unix.release(end); }
    else if (t != null) timers.remove(fd);
    else { polls.remove(fd); counters.remove(fd); }
    if (end != null || socket != null) changed(null); else notifyAll();
    rt.libc.files.numbers.free(fd);
    return true;
  }

  /** What a Unix domain message carries for one of these numbers. Null if it is none. */
  synchronized ArmUnix.Held hold(int fd) {
    if (!known(fd) && !polls.containsKey(fd)) return null;
    Map<Integer, Watch> poll = polls.get(fd);
    ArmInotify.Instance watcher = inotify.share(fd);
    Object signals = signalfds.shared(fd);
    ArmSockets.Socket socket = net.sockets.get(fd);
    Pipe pipe = pipes.get(fd);
    Counter counter = counters.get(fd);
    Timer timer = timers.get(fd);
    if (socket != null) socket.refs++;
    else if (pipe != null) pipe.refs++;
    else if (poll != null) sentPolls.merge(poll, 1, Integer::sum);
    return new ArmUnix.Held() {
      @Override public int install(boolean cloexec) {
        synchronized (ArmLooper.this) {
          // As many of a kind as the call that makes one allows. An inotify counts once, however many numbers it has.
          Map<Integer, ?> kind = poll != null ? polls : socket != null ? net.sockets : pipe != null ? pipes
              : counter != null ? counters : timer != null ? timers : null;
          if (signals != null && signalfds.full()) return -24;
          if (kind != null && kind.size() >= (poll != null ? 128 : 1024)) return -24;
          int to = rt.libc.files.numbers.open();
          if (to < 0) return to;
          if (signals != null) { signalfds.install(to, signals, cloexec); return to; }
          if (poll != null) polls.put(to, poll);
          else if (watcher != null) inotify.install(to, watcher);
          else if (socket != null) { socket.refs++; net.sockets.put(to, socket); }
          else if (pipe != null) { pipe.refs++; pipes.put(to, pipe); }
          else if (counter != null) counters.put(to, counter);
          else timers.put(to, timer);
          rt.libc.files.numbers.cloexec(to, cloexec);
          return to;
        }
      }
      @Override public void drop() {
        if (socket == null && pipe == null && poll == null && watcher == null) return;
        synchronized (ArmLooper.this) {
          if (poll != null) { if (sentPolls.merge(poll, -1, Integer::sum) == 0) sentPolls.remove(poll); return; }
          if (watcher != null) { inotify.release(watcher); return; }
          if (socket != null) net.release(socket); else net.unix.release(pipe);
          changed(null);
        }
      }
    };
  }

  /** dup, dup2 to a number, and F_DUPFD from a number on. The copies share what is open, including an epoll interest set. */
  long duplicate(int source, int to, int from, long tls) { return duplicate(source, to, from, tls, false); }

  long duplicate(int source, int to, int from, long tls, boolean cloexec) {
    if (to >= FdNumbers.LIMIT) return error(tls, 9);
    // Close any pre-existing target fd before taking the looper monitor to keep lock ordering
    // (GuestFiles -> ArmLooper) consistent with inotify callbacks.
    if (to >= 0 && to != source) {
      boolean valid;
      synchronized (this) { valid = polls.containsKey(source) || known(source); }
      if (!valid) return error(tls, 9);
      rt.libc.closeQuietly(to);
    }
    synchronized (this) {
      ArmSockets.Socket socket = net.sockets.get(source);
      if (!polls.containsKey(source) && !known(source)) return error(tls, 9);
      if (to == source) return to;
      FdNumbers numbers = rt.libc.files.numbers;
      if (to < 0) to = numbers.take(from);
      else numbers.claim(to);
      if (polls.containsKey(source)) polls.put(to, polls.get(source));
      else if (inotify.contains(source)) inotify.duplicate(source, to);
      else if (signalfds.contains(source)) signalfds.duplicate(source, to, cloexec);
      else if (socket != null) { socket.refs++; net.sockets.put(to, socket); }
      else if (pipes.containsKey(source)) { pipes.get(source).refs++; pipes.put(to, pipes.get(source)); }
      else if (counters.containsKey(source)) counters.put(to, counters.get(source));
      else timers.put(to, timers.get(source));
      return to;
    }
  }
}
