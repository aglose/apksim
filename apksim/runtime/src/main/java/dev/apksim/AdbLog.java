package dev.apksim;

import java.io.ByteArrayOutputStream;
import java.io.OutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import org.robolectric.shadows.ShadowLog;

/**
 * The log `adb logcat` reads: a ring of the app's android.util.Log lines, timestamped as they arrive. Robolectric
 * writes them to ShadowLog.stream, so that stream is replaced with a tee that keeps each line and still passes it
 * on to whatever was there (stderr after `logcat on`). The `logcat` control command sets the stream again; a
 * watcher puts the tee back in front of whatever it set.
 *
 * <p>Lines native code logs (liblog's __android_log_print and its kin) go to stderr and into a queue of the native
 * loader's (native/bionic_common.c, bionic_log), from the first library on. They are taken into the ring before it is
 * read and before one of Java's is added, so both kinds stand in the order they were written.
 */
final class AdbLog {
  /**
   * One log line: level V D I W E F, its tag, the line in logcat's threadtime format, when (epoch ms), and for the
   * other formats (`logcat -v`, `-B`) its message alone, the thread and when to the nanosecond (epoch).
   */
  record Line(char level, String tag, String text, long wallMs, String msg, long tid, long epochNanos) {}

  /** The process id logcat shows (this JVM's). */
  static long pid() {
    return PID;
  }

  private static final int CAPACITY = 20_000;
  private static final ArrayDeque<Line> ring = new ArrayDeque<>();
  private static volatile long seq;  // lines ever added; the ring holds the last ring.size() of them
  private static long cleared;  // seq when `logcat -c` last emptied it
  private static volatile PrintStream delegate;
  private static PrintStream tee;
  private static final long PID = ProcessHandle.current().pid();

  private AdbLog() {}

  /**
   * Starts keeping the log (once; later calls only put the tee back in front at once). The adb device does it at
   * start, a test run too (a test's `logcat -c`/`-d` through UiAutomation), and a running instance on the first
   * `logcat` a shell command asks for.
   */
  static synchronized void install() {
    if (tee != null) {
      intercept();
      return;
    }
    tee = new PrintStream(new TeeOut(), true, StandardCharsets.UTF_8);
    intercept();
    awaitNative();
    Thread t = new Thread(() -> {
      while (true) {
        intercept();
        try {
          Thread.sleep(250);
        } catch (InterruptedException e) {
          return;
        }
      }
    }, "apksim-adb-log");
    t.setDaemon(true);
    t.start();
  }

  private static synchronized void intercept() {
    PrintStream current = ShadowLog.stream;
    if (current != tee) {
      delegate = current;
      ShadowLog.stream = tee;
    }
  }

  /** Puts the tee back in front of ShadowLog.stream at once, if the log is kept (a crash about to be logged). */
  static synchronized void reattach() {
    if (tee != null) intercept();
  }

  /** The app's log goes to STREAM too, or with null nowhere else. A log being kept misses nothing. */
  static synchronized void showOn(PrintStream stream) {
    if (tee == null) {
      ShadowLog.stream = stream;
      return;
    }
    delegate = stream;  // the tee stays in front: a line logged meanwhile goes through it
    ShadowLog.stream = tee;
  }

  /** Whether the log is kept (install has run). */
  static synchronized boolean installed() {
    return tee != null;
  }

  /** Whether what the app logs reaches this process's stderr (`logcat on`, APKSIM_LOGCAT), directly or past the tee. */
  static synchronized boolean reachesStderr() {
    PrintStream s = ShadowLog.stream;
    return s == System.err || (s != null && s == tee && delegate == System.err);
  }

  static synchronized void clear() {
    takeNative();
    ring.clear();
    cleared = seq;
  }

  /** Failure bundles: the first lines from a mark on, kept whatever the ring drops (keepHead, head). */
  private static long headFrom = Long.MAX_VALUE;
  private static int headCap;
  private static final List<Line> head = new ArrayList<>();

  /** Keeps the first [cap] lines from sequence number [from] on (one mark at a time: a new one replaces it). */
  static synchronized void keepHead(long from, int cap) {
    takeNative();
    headFrom = from;
    headCap = cap;
    head.clear();
  }

  static synchronized List<Line> head() {
    takeNative();
    return new ArrayList<>(head);
  }

  private static synchronized void add(Line line) {
    takeNative();
    put(line);
  }

  private static void put(Line line) {
    if (seq >= headFrom && head.size() < headCap) head.add(line);
    ring.addLast(line);
    seq++;
    if (ring.size() > CAPACITY) ring.removeFirst();
    AdbLog.class.notifyAll();
  }

  private static volatile boolean nativeLog;  // the native loader is in the process
  private static boolean awaiting;

  /** The native loader has been loaded: its libraries' lines belong here (ElfLoader). */
  static void nativeLog() {
    nativeLog = true;
    awaitNative();
  }

  /** Starts the thread that takes native lines as they come, once there is a log and a loader. */
  private static synchronized void awaitNative() {
    if (tee == null || !nativeLog || awaiting) return;
    awaiting = true;
    Thread t = new Thread(() -> {
      while (true) {
        ElfLoader.nativeAwaitLog();
        synchronized (AdbLog.class) {
          takeNative();
        }
      }
    }, "apksim-native-log");
    t.setDaemon(true);
    t.start();
  }

  /** Moves the lines native code has logged into the ring (the caller holds the lock). */
  private static void takeNative() {
    byte[] taken = nativeLog && tee != null ? ElfLoader.nativeTakeLog() : null;
    if (taken == null) return;
    java.nio.ByteBuffer b = java.nio.ByteBuffer.wrap(taken).order(java.nio.ByteOrder.nativeOrder());
    while (b.hasRemaining()) {
      int start = b.position();
      int size = b.getInt();
      int priority = b.getInt();
      long tid = b.getLong();
      long nanos = b.getLong();
      int tagSize = b.getInt();
      int msgSize = b.getInt();
      String tag = new String(taken, b.position(), tagSize, StandardCharsets.UTF_8);
      String msg = new String(taken, b.position() + tagSize, msgSize, StandardCharsets.UTF_8);
      char level = priority >= 2 && priority <= 7 ? "VDIWEF".charAt(priority - 2) : 'I';
      // As logcat prints a message of several lines: each with the prefix, none for a line break at the end.
      if (msg.endsWith("\n")) msg = msg.substring(0, msg.length() - 1);
      for (String part : msg.split("\n", -1)) put(line(level, tag, part, tid, nanos));
      b.position(start + size);
    }
  }

  /** Made for the first line: the native loader loads AdbLog in every launch of an app with libraries, and most keep no log. */
  private static final class Stamp {
    static final SimpleDateFormat TIME = new SimpleDateFormat("MM-dd HH:mm:ss.SSS", java.util.Locale.ROOT);
  }

  private static Line line(char level, String tag, String msg, long tid, long epochNanos) {
    long wall = Math.floorDiv(epochNanos, 1_000_000L);
    String stamp;
    synchronized (Stamp.TIME) {
      Stamp.TIME.setTimeZone(java.util.TimeZone.getDefault());  // the device's zone, as a device's logcat (--timezone)
      stamp = Stamp.TIME.format(new Date(wall));
    }
    return new Line(level, tag, String.format(java.util.Locale.ROOT, "%s %5d %5d %c %-8s: %s", stamp, PID, tid, level, tag, msg), wall, msg, tid,
        epochNanos);
  }

  /** As {@link #next}, without the lock or the native lines still queued: for a process that is ending. */
  static long written() {
    return seq;
  }

  /** The sequence number the next line will get. */
  static synchronized long next() {
    takeNative();
    return seq;
  }

  /**
   * Lines read: what arrived from the asked-for position on (or the oldest kept), where the next read starts, and how many
   * from that position on the ring no longer had, those `logcat -c` threw away left out.
   */
  record Batch(List<Line> lines, long next, long missed) {}

  /** Lines from sequence number `from` on, waiting up to `waitMs` for one to arrive if there are none yet. */
  static synchronized Batch since(long from, long waitMs) throws InterruptedException {
    takeNative();
    if (seq <= from && waitMs > 0) AdbLog.class.wait(waitMs);
    if (from >= seq) return new Batch(new ArrayList<>(), seq, 0);
    long oldest = seq - ring.size();
    if (from <= oldest) return new Batch(new ArrayList<>(ring), seq, Math.max(0, oldest - Math.max(from, cleared)));
    int count = (int) (seq - from);
    List<Line> out = new ArrayList<>(count);
    // A live logcat often wakes for just a few lines. Don't scan the whole ring under the writer's lock.
    if (count <= 128) {
      var it = ring.descendingIterator();
      for (int j = 0; j < count; j++) out.add(it.next());
      java.util.Collections.reverse(out);
      return new Batch(out, seq, 0);
    }
    long i = oldest;
    for (Line l : ring) {
      if (i++ >= from) out.add(l);
    }
    return new Batch(out, seq, 0);
  }

  /** Splits what Robolectric writes ("D/Tag: message", then any stack trace) into lines, one buffer per thread. */
  private static final class TeeOut extends OutputStream {
    private final ThreadLocal<ByteArrayOutputStream> pending = ThreadLocal.withInitial(ByteArrayOutputStream::new);
    private final ThreadLocal<Line> last = new ThreadLocal<>();

    @Override
    public void write(int b) {
      write(new byte[] {(byte) b}, 0, 1);
    }

    @Override
    public void write(byte[] b, int off, int len) {
      PrintStream d = delegate;
      if (d != null) d.write(b, off, len);
      ByteArrayOutputStream buf = pending.get();
      for (int i = off; i < off + len; i++) {
        if (b[i] == '\n') {
          line(buf.toString(StandardCharsets.UTF_8));
          buf.reset();
        } else {
          buf.write(b[i]);
        }
      }
    }

    @Override
    public void flush() {
      PrintStream d = delegate;
      if (d != null) d.flush();
    }

    private void line(String s) {
      char level;
      String tag;
      String msg;
      int slash = s.indexOf('/');
      int colon = s.indexOf(": ");
      // ShadowLog writes "[TIME ]L/TAG: MSG"; anything else continues the previous line (a stack trace).
      if (slash >= 1 && colon > slash && "VDIWEAF".indexOf(s.charAt(slash - 1)) >= 0 && (slash == 1 || s.charAt(slash - 2) == ' ')) {
        level = s.charAt(slash - 1) == 'A' ? 'F' : s.charAt(slash - 1);
        tag = s.substring(slash + 1, colon);
        msg = s.substring(colon + 2);
      } else {
        Line prev = last.get();
        level = prev == null ? 'I' : prev.level();
        tag = prev == null ? "System.err" : prev.tag();
        msg = s;
      }
      java.time.Instant now = java.time.Instant.now();
      Line l = AdbLog.line(level, tag, msg, android.os.Process.myTid()  /* as the app and /proc/self/task have it */, now.getEpochSecond() * 1_000_000_000L + now.getNano());
      last.set(l);
      add(l);
    }
  }
}
