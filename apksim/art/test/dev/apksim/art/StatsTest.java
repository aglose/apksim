package dev.apksim.art;

/** The Windows working set must measure the guest JVM, never the wrapper or the heap. */
public final class StatsTest {
  public static void main(String[] args) {
    String row = "\"java.exe\",\"2040\",\"Console\",\"1\",\"98,304 K\"\r\n";
    check(row, 96);
    check(row.replace("98,304 K", "98\u00a0304 Ko"), 96);
    check(row.replace("98,304 K", "98\u202f304 Ko"), 96);
    check(row.replace("98,304 K", "98\ufffd304 K"), 96);
    check(row.replace("98,304 K", "1.048.576 KB"), 1024);
    check(row.replace("98,304 K", "99327 K"), 96);
    check(row.replace("2040", "2041"), -1);
    check(row.replace("2040", "2041").replace("98,304", "5,120") + row, 96);
    check(row.replace("98,304 K", "98,304 MB"), -1);
    check(row.replace("98,304 K", "98,30 K"), -1);
    check(row.replace("98,304 K", "98x304 K"), -1);
    check(row.replace("98,304 K", "99999999999999999999 K"), -1);
    check(row.replace("K\"", "K"), -1);
    check(row.replace("98,304 K", "N/A"), -1);
    check(row.replace("98,304 K", "0 K"), -1);
    check("INFO: No tasks are running which match the specified criteria.", -1);
    if (System.getProperty("os.name").startsWith("Windows")) liveWorkingSet();
  }

  private static void liveWorkingSet() {
    String stats = Stats.read(1, 2, 3);
    if (!stats.contains(" pid=" + ProcessHandle.current().pid() + " ") || !stats.matches(".* footprintMb=[1-9]\\d* .*"))
      throw new AssertionError(stats);
    // A working tasklist must not hide a broken native binding on a Win64 JDK 22+ build.
    if (Runtime.version().feature() >= 22 && "64".equals(System.getProperty("sun.arch.data.model"))
        && Stats.class.getResource("WindowsStats.class") != null && Stats.Windows.WORKING_SET_MB.getAsLong() <= 0)
      throw new AssertionError("no working set from K32GetProcessMemoryInfo");
  }

  private static void check(String output, long expected) {
    long actual = Stats.tasklistMb(output, 2040);
    if (actual != expected) throw new AssertionError(actual + " != " + expected);
  }
}
