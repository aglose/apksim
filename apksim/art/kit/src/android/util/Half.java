package android.util;

/** 16-bit floats. */
public final class Half extends Number implements Comparable<Half> {
  private final short value;
  public Half(short value) { this.value = value; }
  public Half(float value) { this.value = toHalf(value); }
  public Half(double value) { this.value = toHalf((float) value); }
  public Half(String value) { this.value = toHalf(Float.parseFloat(value)); }

  public static float toFloat(short h) {
    int bits = h & 0xffff, exponent = bits >> 10 & 31, mantissa = bits & 1023;
    float size = exponent == 31 ? mantissa == 0 ? Float.POSITIVE_INFINITY : Float.NaN
        : exponent == 0 ? mantissa * 0x1p-24f : (mantissa | 1024) * (float) Math.scalb(1.0, exponent - 25);
    return bits >> 15 != 0 ? -size : size;
  }

  /** To the nearest half, ties to even. */
  public static short toHalf(float f) {
    int sign = Float.floatToRawIntBits(f) >>> 16 & 0x8000;
    if (Float.isNaN(f)) return (short) (sign | 0x7e00);
    float size = Math.abs(f);
    if (size >= 65520f) return (short) (sign | 0x7c00);
    if (size < 0x1p-14f) return (short) (sign | (int) Math.rint(size * 0x1p24));
    int exponent = Math.getExponent(size);
    int mantissa = (int) Math.rint(Math.scalb((double) size, 10 - exponent));
    return (short) (sign | (exponent + 15 << 10) + (mantissa - 1024));
  }

  public short halfValue() { return value; }
  @Override public int intValue() { return (int) toFloat(value); }
  @Override public long longValue() { return (long) toFloat(value); }
  @Override public float floatValue() { return toFloat(value); }
  @Override public double doubleValue() { return toFloat(value); }
  @Override public byte byteValue() { return (byte) toFloat(value); }
  @Override public short shortValue() { return (short) toFloat(value); }
  public boolean isNaN() { return isNaN(value); }
  @Override public int compareTo(Half o) { return compare(value, o.value); }
  @Override public boolean equals(Object o) { return o instanceof Half h && halfToIntBits(h.value) == halfToIntBits(value); }
  @Override public int hashCode() { return hashCode(value); }
  @Override public String toString() { return toString(value); }

  public static Half valueOf(short h) { return new Half(h); }
  public static Half valueOf(float f) { return new Half(f); }
  public static Half valueOf(String s) { return new Half(s); }
  public static short parseHalf(String s) { return toHalf(Float.parseFloat(s)); }
  public static int hashCode(short h) { return halfToIntBits(h); }
  public static String toString(short h) { return Float.toString(toFloat(h)); }
  public static int compare(short x, short y) { return Float.compare(toFloat(x), toFloat(y)); }
  public static boolean isNaN(short h) { return (h & 0x7fff) > 0x7c00; }
  public static boolean isInfinite(short h) { return (h & 0x7fff) == 0x7c00; }
  public static boolean isNormalized(short h) { return (h & 0x7c00) != 0 && (h & 0x7c00) != 0x7c00; }
  public static int halfToIntBits(short h) { return isNaN(h) ? 0x7e00 : h & 0xffff; }
  public static int halfToRawIntBits(short h) { return h & 0xffff; }
  public static short halfToShortBits(short h) { return isNaN(h) ? 0x7e00 : h; }
  public static short intBitsToHalf(int bits) { return (short) bits; }
  public static int getSign(short h) { return (h & 0x8000) == 0 ? 1 : -1; }
  public static int getExponent(short h) { return (h >> 10 & 31) - 15; }
  public static int getSignificand(short h) { return h & 1023; }
  public static short abs(short h) { return (short) (h & 0x7fff); }
  public static short copySign(short h, short sign) { return (short) (h & 0x7fff | sign & 0x8000); }
  public static short ceil(short h) { return toHalf((float) Math.ceil(toFloat(h))); }
  public static short floor(short h) { return toHalf((float) Math.floor(toFloat(h))); }
  public static short round(short h) { return isNaN(h) || isInfinite(h) ? h : copySign(toHalf((float) Math.floor(toFloat(abs(h)) + .5f)), h); }
  public static short trunc(short h) { return copySign(toHalf((float) Math.floor(toFloat(abs(h)))), h); }
  public static short min(short x, short y) { return isNaN(x) || isNaN(y) ? 0x7e00 : compare(x, y) <= 0 ? x : y; }
  public static short max(short x, short y) { return isNaN(x) || isNaN(y) ? 0x7e00 : compare(x, y) >= 0 ? x : y; }
  public static boolean less(short x, short y) { return toFloat(x) < toFloat(y); }
  public static boolean lessEquals(short x, short y) { return toFloat(x) <= toFloat(y); }
  public static boolean greater(short x, short y) { return toFloat(x) > toFloat(y); }
  public static boolean greaterEquals(short x, short y) { return toFloat(x) >= toFloat(y); }
  public static boolean equals(short x, short y) { return toFloat(x) == toFloat(y); }
}
