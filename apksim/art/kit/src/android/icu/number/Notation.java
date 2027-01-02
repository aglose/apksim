package android.icu.number;

/** Plain, compact (1.2K) or scientific numbers. */
public class Notation {
  final int kind; // 0 plain, 1 compact short, 2 compact long, 3 scientific, 4 engineering
  Notation(int kind) { this.kind = kind; }
  public static SimpleNotation simple() { return new SimpleNotation(); }
  public static CompactNotation compactShort() { return new CompactNotation(1); }
  public static CompactNotation compactLong() { return new CompactNotation(2); }
  public static ScientificNotation scientific() { return new ScientificNotation(3); }
  public static ScientificNotation engineering() { return new ScientificNotation(4); }
}
