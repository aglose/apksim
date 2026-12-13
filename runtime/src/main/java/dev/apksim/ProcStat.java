package dev.apksim;

/** The one line /proc/self/stat holds: 52 fields, the 22nd (starttime) in clock ticks since boot. */
final class ProcStat {
  private ProcStat() {}

  static String line(long startTicks) {
    StringBuilder b = new StringBuilder("1 (apksim) S 0 1 1 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 ");
    b.append(startTicks);
    for (int i = 23; i <= 52; i++) b.append(" 0");
    return b.append('\n').toString();
  }
}
