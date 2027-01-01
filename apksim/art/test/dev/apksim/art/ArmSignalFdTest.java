package dev.apksim.art;

import java.nio.file.Path;
import java.util.List;

/** signalfd over the queues that sigwait and handlers use. The sample's signalfixture.c has the same from C, burst reads included. */
public final class ArmSignalFdTest {
  private static final int USR1 = 10, ALRM = 14, TERM = 15, RT = ArmSignals.RT_MIN, NONBLOCK = 0x800, CLOEXEC = 0x80000;
  private static final int EBADF = 9, EAGAIN = 11, EFAULT = 14, EINVAL = 22;

  /** A thread's own calls: its registers and its state. */
  private final class Caller {
    final ArmRuntime.State state;
    final ArmCpu cpu = new ArmCpu(rt.mem);
    Caller() {
      state = rt.state();
      cpu.tls = state.tls;
      cpu.state = state;
    }
    long call(String name, long... args) {
      System.arraycopy(args, 0, cpu.x, 0, args.length);
      return rt.libc.call(name, cpu, state);
    }
    void fails(int errno, String name, long... args) {
      check(-1, call(name, args));
      check(errno, mem.read(call("__errno"), 4));
    }
    /** poll(2) of one descriptor, without waiting unless told to. */
    long poll(long fd, int timeout) {
      long at = mem.allocate(8);
      try {
        mem.write(at, 4, fd);
        mem.write(at + 4, 4, 0x145); // POLLIN, POLLOUT, POLLRDNORM and POLLWRNORM
        long n = call("poll", at, 1, timeout);
        check(n == 0 ? 0 : 1, mem.read(at + 6, 2)); // Linux gives POLLIN alone
        return n;
      } finally { mem.free(at); }
    }
    int send(int signal, long value) { return rt.signals.send(state.threadId, signal, new ArmSignals.ThreadEvent(-1, value)); }
  }

  private final ArmRuntime rt;
  private final ArmMemory mem;
  private final Caller me;
  private final long buffer, sets;

  public static void main(String[] args) throws Exception {
    run(Path.of("testapks/arm64-fixture/arm64-fixture.apk"));
    System.out.println("ARM64 signalfd checks passed");
  }

  static void run(Path apk) throws Exception {
    Vm vm = new Vm(List.of(), "test.signalfd");
    try (var threads = vm.threads) {
      vm.natives.enable(apk, GuestNatives.Mode.INTERPRET);
      new ArmSignalFdTest(vm.natives.armRuntime()).run();
      threads.checkFailure();
    }
  }

  private ArmSignalFdTest(ArmRuntime runtime) {
    rt = runtime;
    mem = rt.mem;
    me = new Caller();
    buffer = mem.allocate(16 * 128);
    sets = mem.allocate(16);
  }

  private static void check(long expected, long value) {
    if (expected != value) throw new AssertionError("expected " + expected + ", got " + value);
  }
  private static long bits(int... signals) {
    long set = 0;
    for (int signal : signals) set |= 1L << signal - 1;
    return set;
  }
  private long set(int... signals) { mem.write(sets, 8, bits(signals)); return sets; }
  private int open(int flags, int... signals) {
    long fd = me.call("signalfd64", -1, set(signals), flags);
    if (fd < 0) throw new AssertionError("signalfd64: errno " + mem.read(me.call("__errno"), 4));
    return (int) fd;
  }
  private void block(int... signals) { check(0, me.call("pthread_sigmask", 2, set(signals), 0)); }
  private int field(int record, int offset) { return (int) mem.read(buffer + 128L * record + offset, 4); }
  private void nothingPending() { check(0, me.state.inbox.pending); }

  /** On another guest thread. What it throws is the test's failure. */
  private Thread elsewhere(java.util.function.Consumer<Caller> work) {
    Thread thread = rt.vm.threads.serviceWorker("apksim-signalfd-test", () -> {
      try { work.accept(new Caller()); }
      finally { rt.detach(); }
    });
    thread.start();
    return thread;
  }
  private void join(Thread thread) throws InterruptedException {
    thread.join(10_000);
    if (thread.isAlive()) throw new AssertionError("the other thread hangs");
    rt.vm.threads.checkFailure();
  }

  private void arguments() {
    me.fails(EFAULT, "signalfd", -1, 0, 0);
    me.fails(EINVAL, "signalfd", -1, set(ALRM), 1);
    me.fails(EBADF, "signalfd", 999, sets, 0);
    me.fails(EBADF, "signalfd", -2, sets, 0);
    long epoll = me.call("epoll_create1", 0), event = me.call("eventfd", 0, 0);
    me.fails(EINVAL, "signalfd", epoll, sets, 0);
    me.fails(EINVAL, "signalfd", event, sets, 0);
    me.fails(EINVAL, "signalfd", 1, sets, 0);
    check(0, me.call("close", epoll));
    check(0, me.call("close", event));

    int fd = open(CLOEXEC | NONBLOCK, ALRM);
    check(1, me.call("fcntl", fd, 1, 0));
    check(NONBLOCK | 2, me.call("fcntl", fd, 3, 0));
    me.fails(EAGAIN, "read", fd, buffer, 128);
    me.fails(EINVAL, "read", fd, buffer, 127);
    me.fails(EINVAL, "write", fd, buffer, 128);
    check(0, me.call("close", fd));
    me.fails(EBADF, "read", fd, buffer, 128);
    me.fails(EBADF, "signalfd64", fd, sets, 0);

    // The kernel's own call: the size of the mask comes third.
    me.fails(EINVAL, "syscall", 74, -1, sets, 4, 0);
    me.fails(EFAULT, "syscall", 74, -1, 0, 8, 0);
    long raw = me.call("syscall", 74, -1, sets, 8, NONBLOCK);
    check(NONBLOCK | 2, me.call("fcntl", raw, 3, 0));
    check(0, me.call("fcntl", raw, 1, 0));
    check(0, me.call("close", raw));
  }

  /** Every field, against struct signalfd_siginfo. */
  private void records() {
    block(USR1, ALRM, TERM, RT);
    check(0, me.call("raise", ALRM)); // before there is a descriptor
    check(0, me.call("raise", ALRM)); // once, however often it is sent
    int fd = open(NONBLOCK, USR1, ALRM, TERM, RT);
    check(1, me.poll(fd, 0));
    check(0, me.send(RT, 0x1_0000_0008L));
    check(0, me.send(RT, 9));
    check(0, rt.signals.send(me.state.threadId, USR1, new ArmSignals.TimerEvent(5, 3, 0x2_0000_0007L)));
    check(0, rt.signals.send(me.state.threadId, TERM, new ArmSignals.PipeEvent(77, true)));
    mem.fill(buffer, 16 * 128, 0xa5);
    check(3 * 128, me.call("read", fd, buffer, 3 * 128 + 100)); // whole records only, the lowest number first
    int pid = (int) me.call("getpid");
    int[][] expected = { // offset and value of what is not zero
        {0, USR1, 8, -2, 24, 5, 32, 3, 44, 7, 48, 7, 52, 2},
        {0, ALRM, 8, -6, 12, pid, 16, 10000},
        {0, TERM, 8, 1, 20, 77, 28, 0x41}};
    for (int r = 0; r < 3; r++) for (int at = 0; at < 128; at += 4) {
      int want = 0;
      for (int i = 0; i < expected[r].length; i += 2) if (expected[r][i] == at) want = expected[r][i + 1];
      if (field(r, at) != want) throw new AssertionError("record " + r + " at " + at + ": " + field(r, at) + ", not " + want);
    }
    check(0xa5a5a5a5, field(3, 0));
    check(2 * 128, me.call("read", fd, buffer, 16 * 128));
    check(RT, field(0, 0));
    check(-1, field(0, 8));
    check(8, field(0, 44));
    check(0x1_0000_0008L, mem.read(buffer + 48, 8));
    check(9, field(1, 44));
    check(0, me.poll(fd, 0));
    nothingPending();
    check(0, me.call("close", fd));
  }

  /** One queue: a descriptor holds nothing, so what it is not asked for stays for others, and closing it loses none. */
  private void oneQueue() {
    block(ALRM, TERM);
    int fd = open(NONBLOCK, ALRM);
    long now = mem.allocate(16);
    mem.fill(now, 16, 0);
    check(0, me.call("raise", ALRM));
    check(1, me.poll(fd, 0));
    check(ALRM, me.call("sigtimedwait", set(ALRM), 0, now)); // under the descriptor's eyes
    check(0, me.poll(fd, 0));
    me.fails(EAGAIN, "read", fd, buffer, 128);

    check(0, me.call("raise", ALRM));
    check(fd, me.call("signalfd", fd, set(TERM), 0)); // another set, and still O_NONBLOCK
    check(0, me.poll(fd, 0));
    check(NONBLOCK | 2, me.call("fcntl", fd, 3, 0));
    check(0, me.call("raise", TERM));
    check(128, me.call("read", fd, buffer, 1024));
    check(TERM, field(0, 0));
    check(0, me.call("raise", TERM));
    check(0, me.call("close", fd));
    check(ALRM, me.call("sigtimedwait", set(ALRM, TERM), 0, now));
    check(TERM, me.call("sigtimedwait", set(ALRM, TERM), 0, now));
    nothingPending();

    // SIGKILL and SIGSTOP are left out, and no other number is.
    fd = open(NONBLOCK, 9, 19, 64);
    block(64);
    check(0, me.send(64, 1));
    check(128, me.call("read", fd, buffer, 128));
    check(0, me.call("close", fd));

    // What the thread does not block belongs to its handler.
    fd = open(NONBLOCK, ALRM);
    check(0, me.call("signal", ALRM, 1)); // SIG_IGN
    block();
    rt.signals.enter(me.state); // nobody takes it for this thread meanwhile
    try {
      check(0, me.send(ALRM, 0));
      check(0, me.poll(fd, 0));
      me.fails(EAGAIN, "read", fd, buffer, 128);
      block(ALRM);
      check(128, me.call("read", fd, buffer, 128));
    } finally { rt.signals.leave(me.state); }
    check(1, me.call("signal", ALRM, 0));
    check(0, me.call("close", fd));
    mem.free(now);
  }

  private void duplicates() {
    block(ALRM, TERM);
    int fd = open(CLOEXEC, ALRM);
    long second = me.call("dup", fd), third = me.call("fcntl", fd, 1030, 100), fourth = me.call("dup2", fd, 200);
    if (third < 100) throw new AssertionError("F_DUPFD_CLOEXEC gives " + third);
    check(200, fourth);
    check(0, me.call("fcntl", fourth, 1, 0));
    check(fourth, me.call("dup3", second, fourth, CLOEXEC));
    check(1, me.call("fcntl", fourth, 1, 0));
    check(fourth, me.call("dup3", second, fourth, 0));
    check(0, me.call("fcntl", fourth, 1, 0));
    check(1, me.call("fcntl", fd, 1, 0));
    check(0, me.call("fcntl", second, 1, 0)); // close-on-exec is each number's own
    check(1, me.call("fcntl", third, 1, 0));
    check(0, me.call("fcntl", second, 4, NONBLOCK)); // the rest is not
    check(NONBLOCK | 2, me.call("fcntl", fd, 3, 0));
    check(second, me.call("signalfd", second, set(TERM), 0));
    check(0, me.call("close", fd));
    check(0, me.call("raise", ALRM));
    check(0, me.poll(third, 0));
    check(0, me.call("raise", TERM));
    check(1, me.poll(third, 0));
    check(1, me.poll(fourth, 0));
    check(128, me.call("read", third, buffer, 128));
    check(0, me.poll(second, 0));
    for (long number : new long[]{second, third, fourth}) check(0, me.call("close", number));
    fd = open(NONBLOCK, ALRM);
    check(128, me.call("read", fd, buffer, 128));
    check(0, me.call("close", fd));
    nothingPending();
  }

  /** The same descriptor shows each thread its own signals. */
  private void threads() throws InterruptedException {
    block(ALRM);
    int fd = open(NONBLOCK, ALRM);
    check(0, me.call("raise", ALRM));
    join(elsewhere(other -> {
      other.state.signalMask = bits(ALRM);
      check(0, other.poll(fd, 0));
      other.fails(EAGAIN, "read", fd, buffer + 1024, 128);
      check(0, other.send(ALRM, 6));
      check(1, other.poll(fd, 0));
      check(128, other.call("read", fd, buffer + 1024, 1024));
      check(6, field(8, 44));
      check(0, other.poll(fd, 0));
    }));
    check(1, me.poll(fd, 0));
    check(128, me.call("read", fd, buffer, 128));
    check(-6, field(0, 8));
    check(0, me.call("close", fd));
  }

  /** A signal ends each kind of wait at once. Without the wake a wait looks again only every 100 ms. */
  private void waits() throws InterruptedException {
    block(ALRM, RT);
    int fd = open(0, RT);
    long epoll = me.call("epoll_create1", 0), event = mem.allocate(32), zone = mem.allocate(128);
    mem.write(event, 4, 1);
    mem.write(event + 8, 8, 0x1234567887654321L);
    check(0, me.call("epoll_ctl", epoll, 1, fd, event));
    int rounds = 48;
    var next = new java.util.concurrent.Semaphore(0);
    Thread sender = elsewhere(other -> {
      for (int n = 0; n < rounds; n++) {
        next.acquireUninterruptibly();
        java.util.concurrent.locks.LockSupport.parkNanos(3_000_000); // until the other waits
        check(0, rt.signals.send(me.state.threadId, RT, new ArmSignals.ThreadEvent(-1, n)));
      }
    });
    long begin = System.nanoTime();
    for (int n = 0; n < rounds; n++) {
      next.release();
      switch (n % 4) {
        case 0 -> {} // the read waits by itself
        case 1 -> check(1, me.poll(fd, 5000));
        case 2 -> {
          check(1, me.call("epoll_wait", epoll, event + 16, 1, 5000));
          check(1, mem.read(event + 16, 4));
          check(0x1234567887654321L, mem.read(event + 24, 8));
        }
        default -> {
          mem.fill(zone, 128, 0);
          mem.write(zone + (fd >> 3), 1, 1L << (fd & 7));
          check(1, me.call("select", fd + 1, zone, 0, 0, 0));
        }
      }
      check(128, me.call("read", fd, buffer, 16 * 128));
      check(n, field(0, 44));
    }
    long ms = (System.nanoTime() - begin) / 1_000_000;
    join(sender);
    if (ms > rounds * 50) throw new AssertionError(rounds + " waits took " + ms + " ms");
    check(0, me.call("epoll_wait", epoll, event + 16, 1, 0));

    // A signal outside the set wakes nobody for good, and one descriptor's end is seen by the thread that reads it.
    check(0, me.poll(fd, 20));
    check(0, me.call("raise", ALRM));
    check(0, me.poll(fd, 20));
    Thread closer = elsewhere(other -> {
      java.util.concurrent.locks.LockSupport.parkNanos(20_000_000);
      check(0, other.call("close", fd));
    });
    me.fails(EBADF, "read", fd, buffer, 128);
    join(closer);
    check(0, me.call("epoll_wait", epoll, event + 16, 1, 0));
    check(0, me.call("close", epoll));
    long now = mem.allocate(16);
    mem.fill(now, 16, 0);
    check(ALRM, me.call("sigtimedwait", set(ALRM), 0, now));
    nothingPending();
  }

  /** EPOLLET: each new signal is news, one that is still unread is not. */
  private void edges() {
    block(RT);
    int fd = open(NONBLOCK, RT);
    long epoll = me.call("epoll_create1", 0), event = mem.allocate(32);
    mem.write(event, 4, 0x80000001);
    check(0, me.call("epoll_ctl", epoll, 1, fd, event));
    check(0, me.call("epoll_wait", epoll, event + 16, 1, 0));
    for (int n = 0; n < 2; n++) {
      check(0, me.send(RT, n));
      check(1, me.call("epoll_wait", epoll, event + 16, 1, 0));
      check(0, me.call("epoll_wait", epoll, event + 16, 1, 0));
    }
    check(2 * 128, me.call("read", fd, buffer, 1024));
    check(0, me.call("epoll_wait", epoll, event + 16, 1, 0));
    check(0, me.call("close", fd));
    check(0, me.call("close", epoll));
  }

  /** A POSIX timer's thread sends with the timers' lock held, a pipe's writer with the looper's. */
  private void senders() {
    block(ALRM, USR1);
    int fd = open(0, ALRM, USR1);
    long event = mem.allocate(64), spec = mem.allocate(32), out = mem.allocate(8);
    mem.fill(event, 64, 0);
    mem.fill(spec, 32, 0);
    mem.write(event, 8, 41);
    mem.write(event + 8, 4, ALRM);
    mem.write(event + 12, 4, 4); // SIGEV_THREAD_ID
    mem.write(event + 16, 4, me.state.tid);
    check(0, me.call("timer_create", 1, event, out));
    long timer = mem.read(out, 8);
    mem.write(spec + 24, 8, 5_000_000);
    check(0, me.call("timer_settime", timer, 0, spec, 0));
    check(128, me.call("read", fd, buffer, 128));
    check(ALRM, field(0, 0));
    check(-2, field(0, 8));
    check(timer, field(0, 24));
    check(41, field(0, 44));
    check(0, me.call("timer_delete", timer));

    check(0, me.call("pipe", out));
    long left = mem.read(out, 4), right = mem.read(out + 4, 4);
    mem.write(out, 4, 0); // F_OWNER_TID
    mem.write(out + 4, 4, me.state.tid);
    check(0, me.call("fcntl", left, 15, out));
    check(0, me.call("fcntl", left, 10, USR1));
    check(0, me.call("fcntl", left, 4, 0x2000));
    check(1, me.call("write", right, out, 1));
    check(128, me.call("read", fd, buffer, 128));
    check(USR1, field(0, 0));
    check(left, field(0, 20));
    for (long number : new long[]{left, right, fd}) check(0, me.call("close", number));
  }

  /** A burst from another thread while this one reads: all of them, once and in order. */
  private void burst() throws InterruptedException {
    block(RT);
    int fd = open(0, RT), count = 5000;
    Thread sender = elsewhere(other -> {
      for (int n = 0; n < count; n++) check(0, rt.signals.send(me.state.threadId, RT, new ArmSignals.ThreadEvent(-1, n)));
    });
    for (int n = 0; n < count; ) {
      long bytes = me.call("read", fd, buffer, 16 * 128);
      if (bytes <= 0 || bytes % 128 != 0) throw new AssertionError("read gives " + bytes);
      for (int i = 0; i < bytes / 128; i++) check(n++, field(i, 44));
    }
    join(sender);
    nothingPending();
    check(0, me.call("close", fd));
  }

  private void run() throws InterruptedException {
    arguments();
    records();
    oneQueue();
    duplicates();
    threads();
    waits();
    edges();
    senders();
    burst();
  }
}
