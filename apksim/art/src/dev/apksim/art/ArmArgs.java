package dev.apksim.art;

/** The variable arguments of a call: AAPCS64 registers and stack, or a guest va_list. */
final class ArmArgs {
  private final ArmMemory mem;
  private final ArmCpu cpu; // null for a va_list
  private int gp, fp;
  private long stack, general, vector;

  /** The unnamed arguments of the running call, after {@code first} integer and no vector parameters. */
  ArmArgs(ArmCpu cpu, int first) {
    mem = cpu.mem;
    this.cpu = cpu;
    gp = first;
    stack = cpu.x[31];
  }

  ArmArgs(ArmMemory mem, long list) {
    this.mem = mem;
    cpu = null;
    stack = mem.read(list, 8);
    general = mem.read(list + 8, 8);
    vector = mem.read(list + 16, 8);
    gp = (int) mem.read(list + 24, 4);
    fp = (int) mem.read(list + 28, 4);
  }

  long next() {
    if (cpu != null && gp < 8) return cpu.x[gp++];
    if (cpu == null && gp < 0) {
      gp += 8;
      return mem.read(general + gp - 8, 8);
    }
    stack += 8;
    return mem.read(stack - 8, 8);
  }

  double real() {
    if (cpu != null && fp < 8) return Double.longBitsToDouble(cpu.v[fp++]);
    if (cpu == null && fp < 0) {
      fp += 16;
      return Double.longBitsToDouble(mem.read(vector + fp - 16, 8));
    }
    stack += 8;
    return Double.longBitsToDouble(mem.read(stack - 8, 8));
  }

  /** A long double, which is a quadruple on Android. */
  double quad() {
    if (cpu != null && fp < 8) return fromQuad(cpu.v[fp], cpu.hi[fp++]);
    long at;
    if (cpu == null && fp < 0) {
      at = vector + fp;
      fp += 16;
    } else {
      at = stack + 15 & -16;
      stack = at + 16;
    }
    return fromQuad(mem.read(at, 8), mem.read(at + 8, 8));
  }

  static double fromQuad(long low, long high) {
    int exp = (int) (high >>> 48) & 0x7fff;
    long fraction = high << 4 & (1L << 52) - 1 | low >>> 60;
    if (exp == 0x7fff) return Double.longBitsToDouble(high & Long.MIN_VALUE | 0x7ffL << 52 | (fraction != 0 || low != 0 ? 1L << 51 : 0));
    if (exp == 0) return Math.copySign(0, Double.longBitsToDouble(high));
    double value = Double.longBitsToDouble(1023L << 52 | fraction);
    if ((low & (1L << 60) - 1) > 1L << 59 || (low & (1L << 60) - 1) == 1L << 59 && (fraction & 1) != 0) value += 0x1p-52;
    return Math.copySign(Math.scalb(value, exp - 16383), Double.longBitsToDouble(high));
  }

  /** The upper half of a double widened to a quadruple. The lower half is toQuadLow. */
  static long toQuadHigh(double value) {
    long bits = Double.doubleToRawLongBits(value), sign = bits & Long.MIN_VALUE;
    if (value == 0) return sign;
    if (Double.isInfinite(value) || Double.isNaN(value)) return sign | 0x7fffL << 48 | (bits & (1L << 52) - 1) >>> 4;
    int exp = Math.getExponent(value);
    if (exp < -1022) { // subnormal
      exp = Math.getExponent(value * 0x1p60) - 60;
      bits = Double.doubleToRawLongBits(value * 0x1p60);
    }
    return sign | (long) (exp + 16383) << 48 | (bits & (1L << 52) - 1) >>> 4;
  }

  static long toQuadLow(double value) {
    if (value == 0 || Double.isInfinite(value)) return 0;
    if (Math.getExponent(value) < -1022) value *= 0x1p60;
    return Double.doubleToRawLongBits(value) << 60;
  }
}
