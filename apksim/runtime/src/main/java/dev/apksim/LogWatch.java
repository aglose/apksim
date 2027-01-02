package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * `logwatch`: a control connection that gets the app's log as it is written, for a program that would otherwise need the
 * adb port (`adb logcat`) or have to pick the app's lines out of the launcher's output (`logcat on`). A line
 * `LEVEL NANOS TID TAG<tab>MESSAGE` each: V D I W E or F, epoch nanoseconds, and a tag and message with backslash, tab and
 * line breaks escaped. It starts with what is already kept (AdbLog), which begins with the first watcher, or before it with
 * the adb port or `logcat`: one that connects as the control port is announced is normally there before the app starts.
 *
 * <p>The app never waits for a watcher: one that falls more than the log's 20,000 lines behind misses the oldest, and gets a
 * warning tagged `apksim` in their place that says how many.
 */
final class LogWatch {
  private final PrintWriter out;
  private static final List<LogWatch> WATCHES = new CopyOnWriteArrayList<>();
  private static boolean hooked;

  private volatile boolean closed;
  private volatile long sent;

  private LogWatch(PrintWriter out) {
    this.out = out;
  }

  static void serve(BufferedReader in, PrintWriter out) {
    AdbLog.install();
    LogWatch watch = new LogWatch(out);
    out.println("ok logwatch");
    Thread t = new Thread(watch::pump, "apksim-logwatch");
    t.setDaemon(true);
    t.start();
    watching(watch);
    try {
      while (in.readLine() != null) {
        // nothing is read: the watcher only listens
      }
    } catch (IOException e) {
      // the watcher went away
    } finally {
      watch.closed = true;
      WATCHES.remove(watch);
    }
  }

  private static synchronized void watching(LogWatch watch) {
    WATCHES.add(watch);
    if (hooked) return;
    hooked = true;
    Standby.onHalt(() -> WATCHES.forEach(LogWatch::finish));
  }

  private void pump() {
    try {
      StringBuilder b = new StringBuilder();
      while (!closed) {
        AdbLog.Batch batch = AdbLog.since(sent, 500);
        if (batch.lines().isEmpty()) {
          sent = batch.next();  // past lines that `logcat -c` threw away
          continue;
        }
        if (batch.missed() > 0) {
          AdbLog.Line first = batch.lines().getFirst();
          b.append("W ").append(first.epochNanos()).append(" 0 apksim\t").append(batch.missed()).append(" lines of the app's log missed: they were read too late\n");
        }
        for (AdbLog.Line l : batch.lines()) line(b, l);
        out.print(b);
        out.flush();
        b.setLength(0);
        sent = batch.next();
      }
    } catch (InterruptedException e) {
      // Nobody interrupts it; ending is right if someone does.
    }
  }

  /** At the process's end: the last lines are the crash. No lock (Standby.haltNow), and not for long. */
  private void finish() {
    long end = System.nanoTime() + 200_000_000L;
    try {
      while (!closed && sent < AdbLog.written() && System.nanoTime() < end) Thread.sleep(2);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
  }

  static void line(StringBuilder b, AdbLog.Line l) {
    b.append(l.level()).append(' ').append(l.epochNanos()).append(' ').append(l.tid()).append(' ');
    escape(b, l.tag());
    b.append('\t');
    escape(b, l.msg());
    b.append('\n');
  }

  private static void escape(StringBuilder b, String s) {
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      switch (c) {
        case '\\' -> b.append("\\\\");
        case '\t' -> b.append("\\t");
        case '\n' -> b.append("\\n");
        case '\r' -> b.append("\\r");
        default -> b.append(c);
      }
    }
  }
}
