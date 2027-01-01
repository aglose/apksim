package dev.apksim.art;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * What only Unix domain sockets carry: descriptors in flight (SCM_RIGHTS) and the control messages around them. A
 * message holds the open files themselves, so the sender may close its numbers. Queues are guarded by the looper's
 * monitor. Tables of descriptors are asked without it, as closing a guest file takes the storage lock first.
 */
final class ArmUnix {
  private static final int SOL_SOCKET = 1, RIGHTS = 1, CREDENTIALS = 2, HEADER = 16, MAX_FILES = 253;
  static final int CTRUNC = 8, CMSG_CLOEXEC = 0x40000000;

  /** One reference to an open file that has no number of its own. */
  interface Held {
    /** Another reference under the lowest free number, or a negative error. */
    int install(boolean cloexec);
    void drop();
  }

  /** Some of the guest's descriptors. Null if the number is not among them. */
  interface Table { Held hold(int fd); }

  /** The descriptors of one message. A look with MSG_PEEK shares them with the queue. */
  static final class Rights {
    final List<Held> files = new ArrayList<>();
    int uses = 1;
  }

  /** The bytes of a stream that came with descriptors, counted from the next byte to read. */
  private static final class Mark {
    int from, to;
    final Rights rights;
    Mark(int from, int to, Rights rights) { this.from = from; this.to = to; this.rights = rights; }
  }

  /** One end of a stream between two Unix sockets. */
  final class Stream extends ArmLooper.Pipe {
    private final ArrayDeque<Mark> marks = new ArrayDeque<>();
    ArmSockets.Socket socket; // options and shutdown of an end that socketpair() made

    private Stream(boolean nonblocking, boolean cloexec) { super(2, nonblocking, cloexec); }

    /** One read does not go on past the bytes that came with descriptors. */
    int reach(int limit) {
      Mark next = marks.peek();
      return next == null || next.from >= limit ? limit : Math.min(limit, next.to);
    }

    /** A share of the descriptors that a read of this many bytes meets. The caller releases it. */
    Rights rights(int bytes) {
      Mark next = marks.peek();
      return next == null || next.from >= bytes ? null : share(next.rights);
    }

    /** Descriptors that nobody asked for are closed with the first byte they came with, as by read(2). */
    @Override int take(byte[] to, int at, int limit, boolean peek) {
      int n = super.take(to, at, reach(limit), peek);
      if (peek || n == 0 || marks.isEmpty()) return n;
      if (marks.peek().from < n) release(marks.poll().rights);
      for (Mark mark : marks) { mark.from -= n; mark.to -= n; }
      return n;
    }

    int put(byte[] bytes, int at, int length, Rights rights) {
      int from = count, n = put(bytes, at, length);
      if (n != 0 && rights != null) marks.add(new Mark(from, from + n, share(rights)));
      return n;
    }
  }

  private final ArmMemory mem;
  private final ArmLooper looper;
  private Table[] tables = {};
  private final ConcurrentLinkedQueue<Held> dropped = new ConcurrentLinkedQueue<>();
  private final AtomicInteger inFlight = new AtomicInteger();

  ArmUnix(ArmRuntime rt, ArmLooper looper) {
    mem = rt.mem;
    this.looper = looper;
  }

  void tables(Table... all) { tables = all; }

  Stream[] pair(boolean nonblocking, boolean cloexec) {
    Stream a = new Stream(nonblocking, cloexec), b = new Stream(nonblocking, cloexec);
    a.peer = b;
    b.peer = a;
    return new Stream[]{a, b};
  }

  // -- References

  static Rights share(Rights rights) {
    if (rights != null) rights.uses++;
    return rights;
  }

  void release(Rights rights) {
    if (rights == null) return;
    synchronized (looper) { if (--rights.uses == 0) dropped.addAll(rights.files); }
  }

  /** One reference to an end of a pipe or a stream is gone. */
  void release(ArmLooper.Pipe end) {
    if (--end.refs > 0 || !(end instanceof Stream stream)) return;
    for (Mark mark; (mark = stream.marks.poll()) != null; ) release(mark.rights);
  }

  /** Close what was dropped. It waits for a caller without the looper's monitor. */
  void flush() {
    if (dropped.isEmpty() || Thread.holdsLock(looper)) return;
    for (Held held; (held = dropped.poll()) != null; ) {
      inFlight.decrementAndGet();
      held.drop(); // a socket can have more in its own queue
    }
  }

  // -- Control messages

  /** Read what sendmsg was given. 0 or an error, and the caller releases what is held by then. */
  int parse(long control, long length, Rights into) {
    for (long at = 0; length - at >= HEADER; ) {
      long header = control + at, size = mem.read(header, 8);
      if (size < HEADER || size > length - at) return 22;
      if ((int) mem.read(header + 8, 4) == SOL_SOCKET) {
        switch ((int) mem.read(header + 12, 4)) {
          case RIGHTS -> {
            long count = (size - HEADER) / 4;
            if (into.files.size() + count > MAX_FILES) return 22;
            for (int i = 0; i < count; i++) {
              if (inFlight.get() >= FdNumbers.LIMIT) return 109; // ETOOMANYREFS
              Held held = hold((int) mem.read(header + HEADER + 4L * i, 4));
              if (held == null) return 9;
              inFlight.incrementAndGet();
              into.files.add(held);
            }
          }
          case CREDENTIALS -> { // an app can only name itself
            if (size != HEADER + 12) return 22;
            if ((int) mem.read(header + HEADER, 4) != Processes.pid()) return 1;
            for (int i = 4; i <= 8; i += 4) if (mem.read(header + HEADER + i, 4) != Processes.UID) return 1;
          }
          default -> { return 22; }
        }
      }
      at += size + 7 & ~7;
    }
    return 0;
  }

  private Held hold(int fd) {
    if (tables.length == 0) throw new UnsupportedOperationException("ARM64 SCM_RIGHTS without descriptor tables");
    for (Table table : tables) {
      Held held = table.hold(fd);
      if (held != null) return held;
    }
    return null;
  }

  /** Write what recvmsg has room for, as the kernel lays it out. The bytes used, and MSG_CTRUNC in flags if not all fit. */
  long deliver(long control, long room, Rights rights, byte[] credentials, boolean cloexec, int[] flags) {
    int count = rights == null ? 0 : rights.files.size();
    if (control == 0) {
      if (count != 0 || credentials != null) flags[0] |= CTRUNC;
      return 0;
    }
    long at = 0;
    if (credentials != null) {
      if (room < HEADER + credentials.length) flags[0] |= CTRUNC;
      if (room >= HEADER) {
        int n = (int) Math.min(room - HEADER, credentials.length);
        header(control, HEADER + n, CREDENTIALS);
        mem.put(control + HEADER, credentials, 0, n);
        at = Math.min(room, HEADER + credentials.length + 7 & ~7);
      }
    }
    long fit = Math.min(count, Math.max(0, (room - at - HEADER) / 4));
    int done = 0;
    for (; done < fit; done++) {
      long to = control + at + HEADER + 4L * done;
      mem.write(to, 4, -1); // a bad address must not leak a number
      int fd = rights.files.get(done).install(cloexec);
      if (fd < 0) break;
      mem.write(to, 4, fd);
    }
    if (done < count) flags[0] |= CTRUNC;
    if (done == 0) return at;
    header(control + at, HEADER + 4 * done, RIGHTS);
    return Math.min(room, at + (HEADER + 4 * done + 7 & ~7));
  }

  private void header(long at, long length, int type) {
    mem.write(at, 8, length);
    mem.write(at + 8, 4, SOL_SOCKET);
    mem.write(at + 12, 4, type);
  }
}
