package android.system;

/** Seconds and microseconds. */
public final class StructTimeval {
  public final long tv_sec, tv_usec;

  private StructTimeval(long tv_sec, long tv_usec) { this.tv_sec = tv_sec; this.tv_usec = tv_usec; }

  public static StructTimeval fromMillis(long millis) { return new StructTimeval(Math.floorDiv(millis, 1000L), Math.floorMod(millis, 1000L) * 1000); }
  public long toMillis() { return tv_sec * 1000 + tv_usec / 1000; }
  @Override public boolean equals(Object o) {
    return o instanceof StructTimeval && ((StructTimeval) o).tv_sec == tv_sec && ((StructTimeval) o).tv_usec == tv_usec;
  }
  @Override public int hashCode() { return 31 * Long.hashCode(tv_sec) + Long.hashCode(tv_usec); }
  @Override public String toString() { return "StructTimeval[tv_sec=" + tv_sec + ",tv_usec=" + tv_usec + "]"; }
}
