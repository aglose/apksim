package dev.apksim;

import java.io.ByteArrayOutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.BooleanSupplier;

import static java.nio.charset.StandardCharsets.UTF_8;

/** scripts/check-adb-grep.sh. What ends a grep or logcat -e (TimedPattern), through the shell's own commands. */
public class AdbGrepCheck {
  private static final Path ROOT = Path.of(System.getProperty("java.io.tmpdir"), "data-local-tmp");
  private static final String LATE = "grep: the search takes too long\n";
  private static int failures;

  private static void grep(int status, String out, BooleanSupplier gone, String... args) throws Exception {
    ShellTools.Result[] r = new ShellTools.Result[1];
    Throwable[] thrown = new Throwable[1];
    Thread t = new Thread(() -> {
      try { r[0] = ShellTools.run("grep", List.of(args), "/data/local/tmp", false, gone); }
      catch (Throwable e) { thrown[0] = e; }
    });
    t.setDaemon(true);
    t.start();
    t.join(15_000);
    String got = t.isAlive() ? "still running after 15 s" : thrown[0] != null ? thrown[0].toString()
        : r[0].status() + " " + new String(r[0].out(), UTF_8);
    if (got.equals(status + " " + out)) return;
    System.err.println("FAIL: grep " + String.join(" ", args) + ": " + got);
    failures++;
  }

  /** A line in the log, without android.util.Log, which needs Robolectric. */
  private static void log(String text) throws Exception {
    var put = AdbLog.class.getDeclaredMethod("put", AdbLog.Line.class);
    put.setAccessible(true);
    synchronized (AdbLog.class) { put.invoke(null, new AdbLog.Line('I', "Check", text, 0, text, 1, 0)); }
  }

  /** logcat -d -e PATTERN for a reader that takes nothing for a while, as `adb logcat | less` does. */
  private static void logcat(int status, int lines, String says, String pattern) throws Exception {
    var out = new ByteArrayOutputStream() {
      @Override public void write(byte[] b) {
        if (size() == 0) {
          try { Thread.sleep(600); } catch (InterruptedException e) { throw new AssertionError(e); }
        }
        write(b, 0, b.length);
      }
    };
    int got = new AdbShell(out).run("logcat -d -e '" + pattern + "'");
    List<String> printed = out.toString(UTF_8).lines().toList();
    if (got == status && printed.size() == lines && printed.get(lines - 1).endsWith(says)) return;
    System.err.println("FAIL: logcat -e " + pattern + ": " + got + ", " + printed.size() + " lines, the last " + printed.get(printed.size() - 1));
    failures++;
  }

  public static void main(String[] args) throws Exception {
    Files.createDirectories(ROOT);
    Files.writeString(ROOT.resolve("text"), "one\ntwo (2)\nThree\n");
    Files.writeString(ROOT.resolve("long"), "first x\n" + "a".repeat(40) + "x\n");
    Files.writeString(ROOT.resolve("short"), ("a".repeat(20) + "\n").repeat(1_000_000));
    Files.writeString(ROOT.resolve("deep"), "ab".repeat(100_000) + "\n");
    BooleanSupplier waits = () -> false;
    grep(0, "two (2)\n", waits, "(2)", "text");
    grep(0, "2\n", waits, "-ci", "t", "text");
    grep(1, "", waits, "-E", "^(four|five)", "text");
    grep(2, "grep: the pattern is too deep for a line\n", waits, "-E", "(a|b)*c", "deep");

    // The time is for all lines together: no line of `short` takes long by itself.
    String one = "(.*a){20}$|first", many = ".*.*.*b";
    System.setProperty("apksim.patternMs", "300");
    grep(2, "first x\n" + LATE, waits, "-E", one, "long");
    grep(2, LATE, waits, "-E", many, "short");
    System.clearProperty("apksim.patternMs");
    // Long before the 20 s, when nobody waits any more.
    AtomicInteger asked = new AtomicInteger();
    grep(2, "first x\ngrep: stopped\n", () -> asked.incrementAndGet() > 100, "-E", one, "long");
    asked.set(0);
    grep(2, "grep: stopped\n", () -> asked.incrementAndGet() > 100, "-E", many, "short");

    // logcat -e gives each batch of lines the whole time.
    System.setProperty("apksim.patternMs", "300");
    TimedPattern follows = new TimedPattern("x$", 0, waits);
    Thread.sleep(400);
    follows.restart();
    if (!follows.find("a".repeat(10_000) + "x")) throw new AssertionError("no match");

    // The time that the reader takes is not the pattern's.
    for (int i = 1; i <= 5_000; i++) log("request " + i);
    logcat(0, 5_000, "request 5000", "request");
    log("a".repeat(40) + "x");
    logcat(1, 2, "logcat: the search takes too long", "(.*a){20}$|request 1$");
    if (failures > 0) System.exit(1);
    System.out.println("adb shell grep and logcat -e: end as they should");
    System.exit(0);
  }
}
