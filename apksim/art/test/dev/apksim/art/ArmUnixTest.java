package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.List;

/** Unix domain socket pairs of ARM64 code: packets, descriptors in flight, several messages a call, and netlink's answers. */
public final class ArmUnixTest {
  private static final int STREAM = 1, DGRAM = 2, SEQPACKET = 5, NONBLOCK = 0x800, CLOEXEC = 0x80000;
  private static final int PEEK = 2, CTRUNC = 8, TRUNC = 0x20, DONTWAIT = 0x40, WAITALL = 0x100, WAITFORONE = 0x10000, CMSG_CLOEXEC = 0x40000000;
  private static final int EPERM = 1, EBADF = 9, EAGAIN = 11, EFAULT = 14, EINVAL = 22, EPIPE = 32, ENOTSOCK = 88, EMSGSIZE = 90,
      ECONNRESET = 104, ENOTCONN = 107, ECONNREFUSED = 111;

  /** One thread of guest calls. */
  private static final class Calls {
    final ArmRuntime rt;
    final ArmRuntime.State state;
    final ArmCpu cpu;
    Calls(ArmRuntime rt) {
      this.rt = rt;
      state = rt.new State();
      rt.attach(state);
      cpu = new ArmCpu(rt.mem);
      cpu.tls = state.tls;
    }
    long call(String name, long... args) {
      java.util.Arrays.fill(cpu.x, 0, 8, 0);
      System.arraycopy(args, 0, cpu.x, 0, args.length);
      return rt.libc.call(name, cpu, state);
    }
    int errno() { return (int) rt.mem.read(cpu.tls + 96, 4); }
  }

  private final Calls main;
  private final ArmMemory mem;
  private final long out, data, control;

  private ArmUnixTest(ArmRuntime rt) {
    main = new Calls(rt);
    mem = rt.mem;
    out = mem.allocate(256);
    data = mem.allocate(300_000);
    control = mem.allocate(4096);
  }

  private long call(String name, long... args) { return main.call(name, args); }

  private static void check(long expected, long value) {
    if (expected != value) throw new AssertionError("expected " + expected + ", got " + value);
  }

  private void fails(int errno, long result) {
    check(-1, (int) result);
    check(errno, main.errno());
  }

  private long text(String value) {
    byte[] bytes = (value + "\0").getBytes(StandardCharsets.UTF_8);
    long at = mem.allocate(bytes.length);
    mem.put(at, bytes);
    return at;
  }

  private long[] two(String name, long... before) {
    long[] args = java.util.Arrays.copyOf(before, before.length + 1);
    args[before.length] = out;
    check(0, call(name, args));
    return new long[]{mem.read(out, 4), mem.read(out + 4, 4)};
  }

  private long[] pair(int type) { return two("socketpair", 1, type, 0); }
  private long[] pipe() { return two("pipe"); }
  private void close(long... fds) { for (long fd : fds) check(0, call("close", fd)); }
  private void write(long fd, String value) { check(value.length(), call("write", fd, text(value), value.length())); }

  private void read(long fd, String expected) {
    check(expected.length(), call("read", fd, data, 64));
    same(expected);
  }

  private void same(String expected) {
    String got = new String(mem.get(data, expected.length()), StandardCharsets.UTF_8);
    if (!expected.equals(got)) throw new AssertionError("expected " + expected + ", got " + got);
  }

  /** A msghdr over one buffer. */
  private long message(long buffer, long length, long control, long room) {
    long at = mem.allocate(64), vector = mem.allocate(16);
    mem.fill(at, 64, 0);
    mem.write(vector, 8, buffer);
    mem.write(vector + 8, 8, length);
    mem.write(at + 16, 8, vector);
    mem.write(at + 24, 8, 1);
    mem.write(at + 32, 8, control);
    mem.write(at + 40, 8, room);
    return at;
  }

  private long rights(String value, long... fds) {
    mem.write(control, 8, 16 + 4L * fds.length);
    mem.write(control + 8, 4, 1);
    mem.write(control + 12, 4, 1);
    for (int i = 0; i < fds.length; i++) mem.write(control + 16 + 4L * i, 4, fds[i]);
    return message(text(value), value.length(), control, 16 + 4L * fds.length + 7 & ~7);
  }

  private void send(long socket, String value, long... fds) { check(value.length(), call("sendmsg", socket, rights(value, fds), 0)); }

  /** Receive one message with room for some descriptors, and return them. */
  private long[] receive(long socket, String expected, int room, int flags, int wanted) {
    mem.fill(control, 4096, 0x55);
    long message = message(data, 64, room == 0 ? 0 : control, room == 0 ? 0 : 16 + 4L * room);
    check(expected.length(), call("recvmsg", socket, message, flags));
    same(expected);
    check(wanted, mem.read(message + 48, 4));
    long used = mem.read(message + 40, 8);
    if (used == 0) return new long[0];
    check(1, mem.read(control + 8, 4));
    check(1, mem.read(control + 12, 4));
    long[] fds = new long[(int) (mem.read(control, 8) - 16) / 4];
    check(Math.min(16 + 4L * room, 16 + 4L * fds.length + 7 & ~7), used);
    for (int i = 0; i < fds.length; i++) fds[i] = mem.read(control + 16 + 4L * i, 4);
    return fds;
  }

  private void pairs() {
    fails(95, call("socketpair", 2, STREAM, 0, out)); // no network sockets
    fails(97, call("socketpair", 99, STREAM, 0, out));
    fails(94, call("socketpair", 1, 9, 0, out));
    fails(93, call("socketpair", 1, STREAM, 6, out));
    fails(EINVAL, call("socketpair", 1, STREAM | 0x100, 0, out));
    for (int type : new int[]{STREAM, DGRAM, SEQPACKET}) {
      long[] s = pair(type | NONBLOCK), kept = pair(type | CLOEXEC);
      check(0, call("fcntl", s[0], 1));
      check(1, call("fcntl", kept[0], 1));
      check(0, call("fcntl", kept[0], 2, 0));
      check(0, call("fcntl", kept[0], 1));
      check(0x802, call("fcntl", s[1], 3));
      mem.write(out + 8, 4, 4);
      check(0, call("getsockopt", s[0], 1, 3, out, out + 8));
      check(type, mem.read(out, 4));
      check(0, call("fstat", s[0], out));
      check(0140000, mem.read(out + 16, 4) & 0170000);
      mem.write(out + 8, 4, 16);
      check(0, call("getpeername", s[0], out, out + 8));
      check(2, mem.read(out + 8, 4));
      check(1, mem.read(out, 2));
      write(s[0], "one");
      write(s[0], "two");
      write(s[1], "back"); // duplex
      read(s[0], "back");
      if (type == STREAM) read(s[1], "onetwo"); else { read(s[1], "one"); read(s[1], "two"); }
      fails(EAGAIN, call("read", s[1], data, 64));
      close(s);
      close(kept);
      fails(EBADF, call("sendmsg", s[0], rights("x"), 0));
    }

    // Packets keep their bounds, also empty ones, and a sender without a name has none.
    long[] s = pair(DGRAM | NONBLOCK);
    write(s[0], "");
    write(s[0], "longer");
    mem.write(out + 64, 4, 16);
    check(0, call("recvfrom", s[1], data, 64, 0, out, out + 64));
    check(0, mem.read(out + 64, 4));
    check(6, call("recv", s[1], data, 2, PEEK | TRUNC));
    long cut = message(data, 4, 0, 0);
    check(4, call("recvmsg", s[1], cut, 0));
    check(TRUNC, mem.read(cut + 48, 4));
    fails(EAGAIN, call("recv", s[1], data, 64, 0));
    fails(EMSGSIZE, call("send", s[0], data, 212_961, 0));
    check(212_960, call("send", s[0], data, 212_960, 0));
    fails(EAGAIN, call("send", s[0], data, 1, 0)); // never lost, unlike UDP
    close(s[1]);
    fails(ECONNREFUSED, call("send", s[0], data, 1, 0));
    fails(ENOTCONN, call("send", s[0], data, 1, 0));
    close(s[0]);

    s = pair(SEQPACKET | NONBLOCK);
    write(s[0], "last");
    check(0, call("shutdown", s[0], 1));
    fails(EPIPE, call("send", s[0], data, 1, 0));
    read(s[1], "last");
    check(0, call("read", s[1], data, 64));
    close(s[0]);
    fails(EPIPE, call("send", s[1], data, 1, 0));
    mem.write(out, 4, s[1]);
    mem.write(out + 4, 4, 1);
    check(1, call("poll", out, 1, 0));
    check(0x11, mem.read(out + 6, 2)); // readable, hung up
    close(s[1]);
    s = pair(SEQPACKET | NONBLOCK);
    write(s[0], "unread");
    close(s[1]);
    fails(ECONNRESET, call("read", s[0], data, 64));
    close(s[0]);
  }

  private void descriptors() {
    for (int type : new int[]{STREAM, DGRAM, SEQPACKET}) {
      long[] s = pair(type | NONBLOCK), a = pipe(), b = pipe();
      write(a[1], "one");
      write(b[1], "two");
      send(s[0], "hi", a[0], b[0]);
      close(a[0], b[0]); // the message has them now
      write(a[1], "+");
      long[] peeked = receive(s[1], "hi", 1, PEEK, CTRUNC);
      check(1, peeked.length);
      check(0, call("fcntl", peeked[0], 1));
      close(peeked);
      long[] got = receive(s[1], "hi", 2, CMSG_CLOEXEC, CMSG_CLOEXEC);
      check(2, got.length);
      check(1, call("fcntl", got[0], 1));
      check(1, call("fcntl", got[1], 1));
      read(got[0], "one+");
      read(got[1], "two");
      close(got);
      fails(EPIPE, call("write", a[1], data, 1)); // the last reference is gone
      close(a[1], b[1]);

      // Descriptors without room, without a control buffer or read by the other calls are closed at once.
      for (int way = 0; way < 4; way++) {
        long[] p = pipe();
        send(s[0], "z", p[1], p[1]);
        close(p[1]);
        long[] kept = new long[0];
        if (way == 0) kept = receive(s[1], "z", 1, 0, CTRUNC);
        else if (way == 1) receive(s[1], "z", 0, 0, CTRUNC);
        else if (way == 2) read(s[1], "z");
        else check(1, call("recv", s[1], data, 64, 0));
        check(way == 0 ? 1 : 0, kept.length);
        close(kept);
        check(0, call("read", p[0], data, 1)); // end of file
        close(p[0]);
      }

      // Unread ones go with the socket, also through a socket in flight itself.
      long[] inner = pair(type | NONBLOCK), p = pipe();
      send(inner[0], "in", p[1]);
      send(s[0], "out", inner[1]);
      close(p[1], inner[1], inner[0], s[0], s[1]);
      check(0, call("read", p[0], data, 1));
      close(p[0]);
    }
  }

  /** A read ends with the bytes that came with descriptors. Those before them join it. */
  private void bounds() {
    long[] s = pair(STREAM | NONBLOCK), p = pipe();
    write(s[0], "ab");
    send(s[0], "cd", p[0]);
    write(s[0], "ef");
    send(s[0], "gh", p[0]);
    long[] first = receive(s[1], "abcd", 4, WAITALL, 0);
    check(1, first.length);
    check(1, call("read", s[1], data, 1));
    long[] second = receive(s[1], "fgh", 4, 0, 0);
    check(1, second.length);
    write(p[1], "same");
    read(second[0], "same");
    close(first);
    close(second);
    check(0, call("sendmsg", s[0], rights("", p[0]), 0)); // a stream needs a byte to carry them
    fails(EAGAIN, call("read", s[1], data, 1));
    close(s);
    close(p);

    // A connection through a name carries them too.
    long listener = call("socket", 1, STREAM, 0), client = call("socket", 1, STREAM | NONBLOCK, 0), name = mem.allocate(16);
    mem.put(name, "\1\0\0rights".getBytes(StandardCharsets.UTF_8));
    check(0, call("bind", listener, name, 9));
    check(0, call("listen", listener, 1));
    check(0, call("connect", client, name, 9));
    p = pipe();
    send(client, "q", p[1]);
    close(p[1]);
    close(listener); // not accepted
    check(0, call("read", p[0], data, 1));
    close(p[0], client);
  }

  private void kinds() {
    long[] s = pair(DGRAM | NONBLOCK);
    long path = text("/data/data/test.unix/files/sent");
    call("mkdir", text("/data/data/test.unix/files"), 0700);
    long file = call("open", path, 0x242, 0600), folder = call("open", text("/proc/self"), 0x4000), zero = call("open", text("/dev/zero"), 0);
    if (file < 0) throw new AssertionError("open: " + main.errno());
    write(file, "position");
    check(3, call("lseek", file, 3, 0));
    long event = call("eventfd", 5, NONBLOCK), poll = call("epoll_create1", 0), timer = call("timerfd_create", 1, NONBLOCK), watch = call("inotify_init1", NONBLOCK);
    long[] sent = folder < 0 ? new long[]{file, zero, event, poll, timer, watch, s[0]} : new long[]{file, zero, event, poll, timer, watch, s[0], folder};
    send(s[0], "all", sent);
    close(file, zero, event, poll, timer, watch);
    long low = call("eventfd", 0, 0); // numbers are free while the files are in flight
    check(Math.min(file, zero), low);
    close(low);
    long[] got = receive(s[1], "all", 8, 0, 0);
    check(sent.length, got.length);
    check(3, call("lseek", got[0], 0, 1)); // the same open file
    read(got[0], "ition");
    check(1, call("read", got[1], data, 1));
    check(8, call("read", got[2], data, 8));
    check(5, mem.read(data, 8));
    fails(EAGAIN, call("epoll_wait", got[3], out, 1, 0) == 0 ? call("read", got[4], data, 8) : 0);
    fails(EAGAIN, call("read", got[5], data, 64));
    write(got[6], "through the copy");
    read(s[1], "through the copy");
    close(got);
    close(s);
    if (folder >= 0) close(folder);
  }

  private void errors() {
    long[] s = pair(DGRAM | NONBLOCK), p = pipe();
    long file = call("open", text("/dev/null"), 2);
    fails(EBADF, call("sendmsg", s[0], rights("x", p[1], 999), 0)); // and the first is let go
    long many = control;
    mem.write(many, 8, 16 + 4 * 254);
    fails(EINVAL, call("sendmsg", s[0], message(data, 1, many, 16 + 4 * 254), 0));
    long message = rights("x", p[1]);
    mem.write(control, 8, 15);
    fails(EINVAL, call("sendmsg", s[0], message, 0));
    mem.write(control, 8, 200);
    fails(EINVAL, call("sendmsg", s[0], message, 0));
    message = rights("x", p[1]);
    mem.write(control + 12, 4, 77);
    fails(EINVAL, call("sendmsg", s[0], message, 0));
    mem.write(message + 40, 8, 1 << 20);
    fails(105, call("sendmsg", s[0], message, 0));
    message = rights("x", p[1]);
    mem.write(message + 24, 8, 1025);
    fails(EMSGSIZE, call("sendmsg", s[0], message, 0));
    fails(ENOTSOCK, call("sendmsg", file, rights("x"), 0));
    fails(ENOTSOCK, call("sendmsg", p[1], rights("x"), 0));
    if (main.rt.host == null) {
      fails(EFAULT, call("sendmsg", s[0], message(16, 4, 0, 0), 0));
      fails(EFAULT, call("sendmsg", s[0], 16, 0));
    }
    close(p[1]);
    check(0, call("read", p[0], data, 1)); // none of these kept a reference
    fails(EAGAIN, call("recv", s[1], data, 1, 0));

    // Credentials: only one's own, and only for a receiver that asked.
    mem.write(control, 8, 28);
    mem.write(control + 8, 4, 1);
    mem.write(control + 12, 4, 2);
    mem.write(control + 16, 4, 1);
    mem.write(control + 20, 4, Processes.UID);
    mem.write(control + 24, 4, Processes.UID);
    message = message(text("me"), 2, control, 32);
    fails(EPERM, call("sendmsg", s[0], message, 0));
    mem.write(control + 16, 4, Processes.pid());
    check(2, call("sendmsg", s[0], message, 0));
    check(0, receive(s[1], "me", 4, 0, 0).length);
    mem.write(out, 4, 1);
    check(0, call("setsockopt", s[1], 1, 16, out, 4));
    write(s[0], "me");
    message = message(data, 64, control, 64);
    check(2, call("recvmsg", s[1], message, 0));
    check(32, mem.read(message + 40, 8));
    check(2, mem.read(control + 12, 4));
    check(Processes.pid(), mem.read(control + 16, 4));
    close(p[0], file, s[0], s[1]);
  }

  private long messages(int count, long[] buffers, int size) {
    long list = mem.allocate(64 * count);
    for (int i = 0; i < count; i++) {
      long one = message(buffers[i], size, 0, 0);
      mem.put(list + 64L * i, mem.get(one, 56));
      mem.write(list + 64L * i + 56, 4, 77);
    }
    return list;
  }

  private void several() throws Exception {
    long[] s = pair(DGRAM), buffers = new long[4];
    for (int i = 0; i < 4; i++) buffers[i] = data + 16L * i;
    long list = messages(4, buffers, 8), time = mem.allocate(16);
    fails(EAGAIN, call("recvmmsg", s[1], list, 4, DONTWAIT, 0));
    check(3, call("sendmmsg", s[0], list, 3, 0));
    check(8, mem.read(list + 56, 4));
    check(3, call("recvmmsg", s[1], list, 4, WAITFORONE, 0));
    check(77, mem.read(list + 3 * 64 + 56, 4));
    check(3, call("sendmmsg", s[0], list, 3, 0));
    mem.write(time, 8, 0);
    mem.write(time + 8, 8, 0);
    check(1, call("recvmmsg", s[1], list, 4, 0, time)); // the limit counts after a message
    mem.write(time, 8, 30);
    check(2, call("recvmmsg", s[1], list, 2, 0, time));
    if (mem.read(time, 8) != 29) throw new AssertionError(mem.read(time, 8) + " s left");
    mem.write(time + 8, 8, 1_000_000_000);
    fails(EINVAL, call("recvmmsg", s[1], list, 1, 0, time));
    check(0, call("recvmmsg", s[1], list, 0, 0, 0));
    fails(EBADF, call("recvmmsg", -1, list, 0, 0, 0));
    fails(EBADF, call("sendmmsg", -1, list, 0, 0));

    // Sending stops at the first failure, which the next call meets itself.
    mem.write(mem.read(list + 64 + 16, 8) + 8, 8, 250_000);
    check(1, call("sendmmsg", s[0], list, 3, 0));
    fails(EMSGSIZE, call("sendmmsg", s[0], list + 64, 1, 0));
    mem.write(mem.read(list + 64 + 16, 8) + 8, 8, 8);
    // An error after the first message is the next call's.
    if (main.rt.host == null) {
      write(s[0], "second");
      mem.write(mem.read(list + 64 + 16, 8), 8, 16);
      check(1, call("recvmmsg", s[1], list, 2, 0, 0));
      fails(EFAULT, call("recvmmsg", s[1], list, 1, 0, 0));
      mem.write(mem.read(list + 64 + 16, 8), 8, buffers[1]);
    } else check(1, call("recvmmsg", s[1], list, 1, 0, 0));
    fails(EAGAIN, call("recvmmsg", s[1], list, 1, DONTWAIT, 0));

    // As system calls.
    check(1, call("syscall", 269, s[0], list, 1, 0));
    check(1, call("syscall", 243, s[1], list, 4, DONTWAIT, 0));
    fails(EAGAIN, call("syscall", 243, s[1], list, 4, DONTWAIT, 0));

    // A full queue makes the sender wait for its reader, and a reader waits for its sender.
    Throwable[] failure = {null};
    Thread worker = new Thread(() -> {
      try {
        Calls other = new Calls(main.rt);
        long to = mem.allocate(4096), total = 0;
        while (total < 500 * 4096L) {
          long n = other.call("recv", s[1], to, 4096, 0);
          if (n != 4096) throw new AssertionError("received " + n + ", errno " + other.errno());
          total += n;
        }
      } catch (Throwable e) { failure[0] = e; }
    }, "apksim-test-unix");
    worker.setDaemon(true);
    worker.start();
    for (int i = 0; i < 500; i++) check(4096, call("send", s[0], data, 4096, 0));
    worker.join(20_000);
    if (failure[0] != null) throw new AssertionError(failure[0]);
    if (worker.isAlive()) throw new AssertionError("the reader is stuck");
    mem.write(time, 8, 0);
    mem.write(time + 8, 8, 30_000);
    check(0, call("setsockopt", s[1], 1, 20, time, 16));
    fails(EAGAIN, call("recv", s[1], data, 8, 0));
    close(s);
  }

  /** Edge-triggered waits see packets and room, and an ALooper calls back for a pair as for a pipe. */
  private void edges() {
    long[] s = pair(DGRAM | NONBLOCK);
    long poll = call("epoll_create1", 0);
    mem.write(out, 4, 0x80000005L);
    check(0, call("epoll_ctl", poll, 1, s[0], out));
    check(1, call("epoll_wait", poll, out, 1, 0));
    check(4, mem.read(out, 4));
    check(0, call("epoll_wait", poll, out, 1, 0));
    write(s[1], "x");
    check(1, call("epoll_wait", poll, out, 1, 0));
    check(5, mem.read(out, 4) | 4);
    read(s[0], "x");
    while (call("send", s[0], data, 4096, 0) > 0) { }
    check(0, call("epoll_wait", poll, out, 1, 0));
    while (call("recv", s[1], data, 4096, 0) > 0) { }
    check(1, call("epoll_wait", poll, out, 1, 0));
    check(4, mem.read(out, 4));
    close(poll);
    long looper = call("ALooper_forThread");
    if (looper != 0) {
      check(1, call("ALooper_addFd", looper, s[0], -1, 1, 4, 0));
      check(1, call("ALooper_removeFd", looper, s[0]));
    }
    close(s);
  }

  private void nonblocking(long fd) { check(0, call("fcntl", fd, 4, NONBLOCK)); } // an error instead of a test that hangs

  /** Java closes a socket through its own path. What was unread goes with it, without another guest call. */
  private void javaCloses() {
    for (int type : new int[]{DGRAM, SEQPACKET}) for (int way = 0; way < 2; way++) {
      long[] s = pair(type | NONBLOCK), p = pipe();
      nonblocking(p[0]);
      send(s[0], "x", p[1]);
      close(p[1]);
      ArmLooper looper = main.rt.libc.looper;
      if (way == 0) {
        Vm vm = main.rt.vm;
        Object parcel = vm.callStatic(Descriptors.PFD, "adoptFd", "(I)" + Descriptors.PFD, (int) s[1]);
        vm.call(parcel, "close", "()V");
      } else check(0, looper.call("close", new long[]{s[1], 0, 0}, main.cpu.tls));
      synchronized (looper) { check(0x10, looper.ready(looper.pipe((int) p[0]))); } // before a guest call can flush
      check(0, call("read", p[0], data, 1));
      fails(EBADF, call("fcntl", s[1], 1));
      close(p[0], s[0]);
    }
  }

  private void event(int mask, String name) {
    long n = call("read", watcher, data, 4096);
    check(16 + (name.length() + 16 & ~15), n);
    check(mask, mem.read(data + 4, 4));
    String got = mem.string(data + 16, 64);
    if (!name.equals(got)) throw new AssertionError("expected " + name + ", got " + got);
  }

  private long watcher;

  /** An inotify that only a message holds still watches. */
  private void watching() {
    GuestFiles storage = main.rt.vm.storage;
    long[] s = pair(DGRAM | NONBLOCK);
    String folder = "/data/data/test.unix/files/watched";
    check(0, call("mkdir", text(folder), 0700));
    watcher = call("inotify_init1", NONBLOCK);
    check(1, call("inotify_add_watch", watcher, text(folder), 0x100)); // IN_CREATE
    send(s[0], "w", watcher);
    close(watcher);
    check(0, call("mkdir", text(folder + "/during"), 0700));
    watcher = receive(s[1], "w", 1, 0, 0)[0];
    check(0, call("mkdir", text(folder + "/after"), 0700));
    mem.write(out, 4, watcher);
    mem.write(out + 4, 4, 1);
    check(1, call("poll", out, 1, 0));
    check(32, call("read", watcher, data, 40)); // one event fits
    check(0x40000100, mem.read(data + 4, 4));
    if (!mem.string(data + 16, 16).equals("during")) throw new AssertionError(mem.string(data + 16, 16));
    event(0x40000100, "after");
    long copy = call("dup", watcher);
    close(watcher);
    if (storage.inotify == null) throw new AssertionError("a duplicate no longer watches");
    send(s[0], "w", copy);
    close(copy);
    if (storage.inotify == null) throw new AssertionError("the one in flight no longer watches");
    read(s[1], "w"); // nobody takes it
    if (storage.inotify != null) throw new AssertionError("a discarded inotify still watches");
    close(s);
  }

  /** The packets that a closed socket did not read no longer fill the queue of its peer. */
  private void room() {
    for (int way = 0; way < 2; way++) {
      long[] s = pair(DGRAM | NONBLOCK);
      long poll = call("epoll_create1", 0);
      mem.write(out, 4, 0x80000004L);
      check(0, call("epoll_ctl", poll, 1, s[0], out));
      check(1, call("epoll_wait", poll, out, 1, 0));
      while (call("send", s[0], data, 4096, 0) > 0) { }
      mem.write(out, 4, s[0]);
      mem.write(out + 4, 4, 4);
      check(0, call("poll", out, 1, 0));
      if (way == 0) check(0, call("epoll_wait", poll, out, 1, 0)); // way 1: the full queue is never looked at
      close(s[1]);
      mem.write(out, 4, s[0]);
      mem.write(out + 4, 4, 4);
      check(1, call("poll", out, 1, 0));
      check(4, mem.read(out + 6, 2));
      check(1, call("epoll_wait", poll, out, 1, 0));
      check(4, mem.read(out, 4));
      fails(ECONNREFUSED, call("send", s[0], data, 1, 0));
      close(poll, s[0]);
    }
  }

  /** Closing a watched number also ends the watch of an epoll that only messages hold. */
  private void polling() {
    long[] s = pair(DGRAM | NONBLOCK);
    long poll = call("epoll_create1", 0), old = call("eventfd", 1, NONBLOCK), kept = call("eventfd", 1, NONBLOCK);
    mem.write(out, 4, 1);
    mem.write(out + 8, 8, 77);
    check(0, call("epoll_ctl", poll, 1, old, out));
    mem.write(out + 8, 8, 78);
    check(0, call("epoll_ctl", poll, 1, kept, out));
    send(s[0], "one", poll);
    send(s[0], "two", poll);
    close(poll);
    poll = receive(s[1], "one", 1, 0, 0)[0]; // the second message still has it after this one
    close(poll);
    close(old);
    long reused = call("eventfd", 1, NONBLOCK);
    if (reused > old) throw new AssertionError("no reuse: " + reused);
    while (reused != old) reused = call("dup", reused);
    poll = receive(s[1], "two", 1, 0, 0)[0];
    check(1, call("epoll_wait", poll, out, 4, 0));
    check(78, mem.read(out + 8, 8));
    mem.write(out + 8, 8, 79);
    check(0, call("epoll_ctl", poll, 1, reused, out)); // and not EEXIST
    check(2, call("epoll_wait", poll, out, 4, 0));
    for (long fd = 3; fd <= Math.max(Math.max(reused, kept), Math.max(poll, s[1])); fd++) call("close", fd);
  }

  /** A receiver at its limit gets MSG_CTRUNC and no number. */
  private void limits() {
    String[] kinds = {"eventfd", "timerfd_create", "epoll_create1", "pipe", "socket", "signalfd64"};
    for (String kind : kinds) {
      if (kind.equals("signalfd64") && NativeWay.NATIVE) continue; // native bionic has no guest signal descriptor
      long[] s = pair(kind.equals("socket") ? STREAM | NONBLOCK : DGRAM | NONBLOCK), held = kind.equals("pipe") ? pipe() : null;
      long one = held != null ? held[1] : make(kind);
      send(s[0], "f", one);
      send(s[0], "g", one);
      java.util.List<Long> all = new java.util.ArrayList<>();
      for (long fd; (fd = make(kind)) >= 0; ) all.add(fd);
      check(24, main.errno());
      check(0, receive(s[1], "f", 1, 0, CTRUNC).length);
      close(all.remove(all.size() - 1));
      long[] got = receive(s[1], "g", 1, 0, 0);
      check(1, got.length);
      close(got);
      for (long fd : all) close(fd);
      close(one);
      if (held != null) {
        check(0, call("read", held[0], data, 1)); // the refused reference is gone too
        close(held[0]);
      }
      close(s);
    }

    FdNumbers numbers = new FdNumbers();
    for (int i = 3; i < FdNumbers.LIMIT; i++) check(i, numbers.open());
    check(-24, numbers.open());
    numbers.free(9);
    check(9, numbers.open());
  }

  private long make(String kind) {
    return switch (kind) {
      case "pipe" -> { // one more end at a time: the other is closed at once
        long made = call("pipe", out);
        if (made < 0) yield made;
        close(mem.read(out + 4, 4));
        yield mem.read(out, 4);
      }
      case "socket" -> call("socket", 1, DGRAM, 0);
      case "timerfd_create" -> call(kind, 1, 0);
      case "signalfd64" -> call(kind, -1, data, NONBLOCK);
      default -> call(kind, 0, 0);
    };
  }

  private void netlink() {
    long socket = call("socket", 16, 3 | NONBLOCK, 0), ask = mem.allocate(24);
    mem.fill(ask, 24, 0);
    mem.write(ask, 4, 24);
    mem.write(ask + 4, 2, 22); // RTM_GETADDR
    mem.write(ask + 6, 2, 0x301);
    mem.write(ask + 8, 4, 7);
    check(24, call("send", socket, ask, 24, 0));
    mem.write(out + 64, 4, 16);
    long n = call("recvfrom", socket, data, 4096, 0, out, out + 64);
    check(12, mem.read(out + 64, 4));
    check(16, mem.read(out, 2));
    int[] families = new int[2];
    int found = 0;
    for (long at = data; at < data + n; at += mem.read(at, 4)) {
      check(20, mem.read(at + 4, 2)); // RTM_NEWADDR
      check(7, mem.read(at + 8, 4));
      families[found++] = (int) mem.read(at + 16, 1);
      check(1, mem.read(at + 26, 2)); // IFA_ADDRESS
      check(1, mem.read(at + 20, 4));
      if (families[found - 1] == 2) check(0x0100007f, mem.read(at + 28, 4));
    }
    check(2, families[0]);
    check(10, families[1]);
    check(20, call("recv", socket, data, 4096, 0));
    check(3, mem.read(data + 4, 2)); // NLMSG_DONE
    fails(EAGAIN, call("recv", socket, data, 4096, 0));
    mem.write(ask + 4, 2, 18); // RTM_GETLINK
    fails(13, call("send", socket, ask, 24, 0));
    close(socket);
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "test.unix");
    vm.network = false;
    try (var threads = vm.threads) {
      NativeWay.enable(vm, Path.of("testapks/arm64-fixture/arm64-fixture.apk"));
      ArmUnixTest test = new ArmUnixTest(vm.natives.armRuntime());
      int before = Descriptors.of(vm).openNumbers().length;
      test.pairs();
      test.descriptors();
      test.bounds();
      test.kinds();
      test.errors();
      test.several();
      test.edges();
      test.javaCloses();
      test.watching();
      test.room();
      test.polling();
      test.limits();
      test.netlink();
      threads.checkFailure();
      if (Descriptors.of(vm).openNumbers().length != before) throw new AssertionError("a descriptor was left open");
      long next = test.call("eventfd", 0, 0);
      check(3, next); // every number is free again
      vm.threads.checkFailure();
    }
    System.out.println("ArmUnixTest passed (" + (NativeWay.NATIVE ? "native" : "interpreted") + ")");
  }
}
