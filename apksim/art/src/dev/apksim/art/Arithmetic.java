package dev.apksim.art;

/** DEX 32- and 64-bit register operations. Floating point values travel as raw bits through moves and constants. */
final class Arithmetic {
  private static float f(int bits) { return Float.intBitsToFloat(bits); }
  private static double d(long bits) { return Double.longBitsToDouble(bits); }
  private static int bits(float value) { return Float.floatToRawIntBits(value); }
  private static long bits(double value) { return Double.doubleToRawLongBits(value); }

  /** Conversions and negations with an int-sized operand and result. */
  static int unary32(int op, int v) {
    return switch (op) {
      case 0x7b -> -v;
      case 0x7c -> ~v;
      case 0x7f -> v ^ Integer.MIN_VALUE;
      case 0x82 -> bits((float) v);
      case 0x87 -> (int) f(v);
      case 0x8d -> (byte) v;
      case 0x8e -> (char) v;
      case 0x8f -> (short) v;
      default -> throw new AssertionError(op);
    };
  }

  /** Those with a wide operand or result. An int-sized one is sign-extended. */
  static long convert(int op, long v) {
    return switch (op) {
      case 0x7d -> -v;
      case 0x7e -> ~v;
      case 0x80 -> v ^ Long.MIN_VALUE;
      case 0x81 -> (int) v;
      case 0x83 -> bits((double) (int) v);
      case 0x84 -> (int) v;
      case 0x85 -> bits((float) v);
      case 0x86 -> bits((double) v);
      case 0x88 -> (long) f((int) v);
      case 0x89 -> bits((double) f((int) v));
      case 0x8a -> (int) d(v);
      case 0x8b -> (long) d(v);
      case 0x8c -> bits((float) d(v));
      default -> throw new AssertionError(op);
    };
  }

  static int compare(int op, long a, long b) {
    if (op == 0x31) return Long.compare(a, b);
    double x = op < 0x2f ? f((int) a) : d(a);
    double y = op < 0x2f ? f((int) b) : d(b);
    if (x == y) return 0; // +0 equals -0.
    if (x < y) return -1;
    if (x > y) return 1;
    return (op & 1) != 0 ? -1 : 1; // NaN, cmpl or cmpg.
  }

  // 23x, 12x, 22s and 22b list the same operations in order except for rsub in literal forms.
  static int binary32(int op, int a, int b) {
    return switch (op) {
      case 0x90 -> a + b;
      case 0x91 -> a - b;
      case 0x92 -> a * b;
      case 0x93 -> a / b;
      case 0x94 -> a % b;
      case 0x95 -> a & b;
      case 0x96 -> a | b;
      case 0x97 -> a ^ b;
      case 0x98 -> a << b;
      case 0x99 -> a >> b;
      case 0x9a -> a >>> b;
      case 0xa6 -> bits(f(a) + f(b));
      case 0xa7 -> bits(f(a) - f(b));
      case 0xa8 -> bits(f(a) * f(b));
      case 0xa9 -> bits(f(a) / f(b));
      case 0xaa -> bits(f(a) % f(b));
      default -> throw new AssertionError(op);
    };
  }

  static long binary64(int op, long a, long b) {
    return switch (op) {
      case 0x9b -> a + b;
      case 0x9c -> a - b;
      case 0x9d -> a * b;
      case 0x9e -> a / b;
      case 0x9f -> a % b;
      case 0xa0 -> a & b;
      case 0xa1 -> a | b;
      case 0xa2 -> a ^ b;
      case 0xa3 -> a << (int) b;
      case 0xa4 -> a >> (int) b;
      case 0xa5 -> a >>> (int) b;
      case 0xab -> bits(d(a) + d(b));
      case 0xac -> bits(d(a) - d(b));
      case 0xad -> bits(d(a) * d(b));
      case 0xae -> bits(d(a) / d(b));
      case 0xaf -> bits(d(a) % d(b));
      default -> throw new AssertionError(op);
    };
  }
}
