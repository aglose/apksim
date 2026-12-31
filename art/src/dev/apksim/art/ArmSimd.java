package dev.apksim.art;

import static dev.apksim.art.ArmCpu.mask;
import static dev.apksim.art.ArmCpu.signed;

/**
 * Scalar floating point and Advanced SIMD of ARMv8.0, with its AES, SHA and PMULL extensions. Each Q register is two
 * low-first longs. This is the reference: lane by lane, and compared with a real CPU by ArmDiffTest. ArmEmitter
 * has faster forms of what apps use most. The cumulative saturation flag (FPSR.QC) is not kept.
 */
final class ArmSimd {
  private ArmSimd() {}

  static double fp(long bits, boolean wide) {
    return wide ? Double.longBitsToDouble(bits) : Float.intBitsToFloat((int)bits);
  }

  static long raw(double value, boolean wide) {
    return wide ? Double.doubleToRawLongBits(value) : Integer.toUnsignedLong(Float.floatToRawIntBits((float)value));
  }

  private static long fma(double a, double b, double acc, boolean wide) {
    return raw(wide ? Math.fma(a, b, acc) : Math.fma((float)a, (float)b, (float)acc), wide);
  }

  private static double immediate(int byteValue) {
    int exp = ((byteValue >>> 4) & 7) ^ 4;
    double fraction = (16 + (byteValue & 15)) / 16.0;
    return Math.scalb((byteValue & 128) == 0 ? fraction : -fraction, exp - 3);
  }

  static long immediateBits(int byteValue, boolean wide) { return raw(immediate(byteValue), wide); }

  private static void set(ArmCpu c, int d, long value) {
    c.v[d] = value;
    c.hi[d] = 0;
  }

  private static long toInteger(double value, int bits, boolean unsigned) {
    if (!unsigned) return bits == 64 ? (long)value : (int)value;
    return bits == 32 ? ArmOps.d2uw(value) : ArmOps.d2ul(value);
  }

  private static long fromInteger(long value, int bits, boolean unsigned, boolean wide) {
    if (!unsigned) value = signed(value, bits);
    if (unsigned && value < 0) return raw(wide ? ArmOps.ul2d(value) : ArmOps.ul2f(value), wide);
    return raw(wide ? (double)value : (float)value, wide);
  }

  // Half precision, which JDK 17 has no conversion for.
  static float half(long bits) {
    int h = (int) bits & 0xffff, sign = h >>> 15 << 31, exp = h >>> 10 & 31, frac = h & 1023;
    if (exp == 31) return Float.intBitsToFloat(sign | 0x7f800000 | frac << 13);
    if (exp == 0) return Math.copySign(frac * 0x1p-24f, Float.intBitsToFloat(sign | 1));
    return Float.intBitsToFloat(sign | exp + 112 << 23 | frac << 13);
  }

  static long toHalf(double value) {
    long sign = Double.doubleToRawLongBits(value) >>> 48 & 0x8000;
    double a = Math.abs(value);
    if (Double.isNaN(value)) return sign | 0x7e00 | Double.doubleToRawLongBits(value) >>> 42 & 0x3ff;
    if (a >= 65520) return sign | 0x7c00;
    if (a < 0x1p-14) return sign | (long) Math.rint(a * 0x1p24);
    int exp = Math.getExponent(a);
    return sign | ((long) (exp + 14) << 10) + (long) Math.rint(Math.scalb(a, 10 - exp)); // a carry moves the exponent up
  }

  static void execute(ArmCpu c, int i) {
    if ((i & 0x5e000000) == 0x1e000000) { scalar(c, i); return; }
    if ((i & 0x9ff80400) == 0x0f000400) { modifiedImmediate(c, i); return; }
    if ((i & 0xff3e0c00) == 0x4e280800) { aes(c, i); return; }
    if ((i & 0xffe08c00) == 0x5e000000 || (i & 0xfffe0c00) == 0x5e280800) { sha(c, i); return; }
    boolean one = (i & 0x10000000) != 0;
    if (i < 0 || one && (i & 0x40000000) == 0) throw c.unsupported(i);
    if ((i & 0x0f000400) == 0x0f000400 && (i & 0x00800000) == 0) { shiftImmediate(c, i, one); return; }
    if ((i & 0x0f000400) == 0x0f000000) { indexed(c, i, one); return; }
    if ((i & 0x0f200400) == 0x0e200400) { same(c, i, one); return; }
    if ((i & 0x0fe08400) == 0x0e000400) { copy(c, i); return; }
    if ((i & 0x0f200c00) == 0x0e200000) { different(c, i, one); return; }
    if ((i & 0x0f3e0c00) == 0x0e200800) { misc(c, i, one); return; }
    if ((i & 0x0f3e0c00) == 0x0e300800) { across(c, i, one); return; }
    if (!one && (i & 0xbfe08400) == 0x2e000000) { extract(c, i); return; }
    if (!one && (i & 0xbfe08c00) == 0x0e000000) { lookup(c, i); return; }
    if (!one && (i & 0xbf208c00) == 0x0e000800) { permute(c, i); return; }
    throw c.unsupported(i);
  }

  private static void scalar(ArmCpu c, int i) {
    int d = i & 31, n = i >>> 5 & 31, m = i >>> 16 & 31;
    if ((i & 0xffff7c00) == 0x1ee24000) { // FCVT from half to single or double
      set(c, d, raw(half(c.v[n]), (i & 0x8000) != 0));
      return;
    }
    if ((i & 0x20800000) != 0) {
      if ((i & 0xff80fc00) == 0x9e800000 && (m == 14 || m == 15)) { // FMOV between X and the upper half
        if (m == 14) c.put(d, c.hi[n]); else c.hi[d] = c.reg(n);
        return;
      }
      throw c.unsupported(i);
    }
    boolean wide = (i & 0x400000) != 0;
    double a = fp(c.v[n], wide), b = fp(c.v[m], wide);
    if ((i & 0x1000000) != 0) {
      double acc = fp(c.v[i >>> 10 & 31], wide);
      if ((i & 0x8000) != 0) a = -a;
      if ((i & 0x200000) != 0) { a = -a; acc = -acc; }
      set(c, d, fma(a, b, acc, wide));
    } else if ((i & 0x200000) == 0) {
      // Fixed-point SCVTF/UCVTF and FCVTZS/FCVTZU encode 64 minus the fractional width.
      int bits = i < 0 ? 64 : 32;
      int fraction = 64 - (i >>> 10 & 63);
      if (fraction > bits) throw c.unsupported(i);
      boolean unsigned = (m & 1) != 0;
      if (m == 2 || m == 3) {
        long value = fromInteger(c.reg(n) & mask(bits), bits, unsigned, wide);
        set(c, d, raw(Math.scalb(fp(value, wide), -fraction), wide));
      } else if (m == 24 || m == 25) {
        c.put(d, toInteger(Math.scalb(a, fraction), bits, unsigned) & mask(bits));
      } else throw c.unsupported(i);
    } else if ((i & 0x201fe0) == 0x201000) {
      set(c, d, raw(immediate(i >>> 13 & 255), wide));
    } else if ((i & 0x20fc07) == 0x202000) {
      c.flags = ArmOps.compare(a, (i & 8) == 0 ? b : 0);
    } else if ((i & 0x200c00) == 0x200400) {
      c.flags = c.cond(i >>> 12 & 15) ? ArmOps.compare(a, b) : i & 15;
    } else if ((i & 0x200c00) == 0x200c00) {
      set(c, d, c.v[c.cond(i >>> 12 & 15) ? n : m] & mask(wide ? 64 : 32));
    } else if ((i & 0x200c00) == 0x200800) {
      double result = switch (i >>> 12 & 15) {
        case 0 -> a * b;
        case 1 -> a / b;
        case 2 -> a + b;
        case 3 -> a - b;
        case 4 -> Math.max(a, b);
        case 5 -> Math.min(a, b);
        case 6 -> ArmOps.maxnm(a, b);
        case 7 -> ArmOps.minnm(a, b);
        case 8 -> -(a * b);
        default -> throw c.unsupported(i);
      };
      set(c, d, raw(result, wide));
    } else if ((i & 0x207c00) == 0x204000) {
      int op = i >>> 15 & 63;
      if (op == 0 || op == 1 || op == 2) {
        long sign = wide ? Long.MIN_VALUE : 1L << 31;
        long bits = c.v[n] & mask(wide ? 64 : 32);
        set(c, d, op == 0 ? bits : op == 1 ? bits & ~sign : bits ^ sign);
        return;
      }
      if (op == 7) { set(c, d, toHalf(a)); return; }
      double result = switch (op) {
        case 3 -> Math.sqrt(a);
        case 4, 5 -> a; // FCVT
        case 14, 15 -> c.round(a, op == 14); // FRINTX, FRINTI
        case 8, 9, 10, 11, 12 -> ArmOps.round(a, op - 8);
        default -> throw c.unsupported(i);
      };
      set(c, d, raw(result, op == 5 || op != 4 && wide));
    } else if ((i & 0x20fc00) == 0x200000) {
      int bits = i < 0 ? 64 : 32;
      boolean unsigned = (m & 1) != 0;
      switch (m) {
        case 2, 3 -> set(c, d, fromInteger(c.reg(n) & mask(bits), bits, unsigned, wide));
        case 6 -> { if (wide != i < 0) throw c.unsupported(i); c.put(d, c.v[n] & mask(bits)); }
        case 7 -> { if (wide != i < 0) throw c.unsupported(i); set(c, d, c.reg(n) & mask(bits)); }
        case 0, 1, 4, 5, 8, 9, 16, 17, 24, 25 -> {
          double value = switch (m >>> 1) {
            case 0 -> Math.rint(a);
            case 2 -> ArmOps.away(a);
            case 4 -> Math.ceil(a);
            case 8 -> Math.floor(a);
            default -> a;
          };
          c.put(d, toInteger(value, bits, unsigned) & mask(bits));
        }
        default -> throw c.unsupported(i);
      }
    } else throw c.unsupported(i);
  }

  // -- Lanes

  private static long lane(ArmCpu c, int r, int index, int bits) {
    int pos = index * bits;
    return ((pos < 64 ? c.v[r] : c.hi[r]) >>> (pos & 63)) & mask(bits);
  }

  private static long lane(ArmCpu c, int r, int index, int bits, boolean unsigned) {
    long value = lane(c, r, index, bits);
    return unsigned ? value : signed(value, bits);
  }

  static long replicate(long lane, int bits) {
    lane &= mask(bits);
    for (int n = bits; n < 64; n *= 2) lane |= lane << n;
    return lane;
  }

  /** Collects a result so that the destination can also be a source. */
  private static final class Out {
    long low, high;
    void put(int index, int bits, long value) {
      int pos = index * bits;
      if (pos < 64) low |= (value & mask(bits)) << pos; else high |= (value & mask(bits)) << (pos & 63);
    }
    void store(ArmCpu c, int d) { c.v[d] = low; c.hi[d] = high; }
    /** A narrowing instruction fills one half. Its "2" form keeps the other. */
    void narrow(ArmCpu c, int d, boolean upper) {
      if (upper) c.hi[d] = low; else set(c, d, low);
    }
  }

  private static long clamp(long v, int bits, boolean unsigned) { // of an exact value
    if (bits == 64) return v;
    return unsigned ? Math.max(0, Math.min(mask(bits), v)) : Math.max(-1L << bits - 1, Math.min(mask(bits - 1), v));
  }

  private static long saturatingAdd(long a, long b, int bits, boolean unsigned, boolean subtract) {
    long r = subtract ? a - b : a + b;
    if (bits < 64) return clamp(r, bits, unsigned);
    if (unsigned) {
      if (subtract) return Long.compareUnsigned(a, b) < 0 ? 0 : r;
      return Long.compareUnsigned(r, a) < 0 ? -1 : r;
    }
    boolean overflow = ((subtract ? a ^ b : ~(a ^ b)) & (a ^ r)) < 0;
    return overflow ? a < 0 ? Long.MIN_VALUE : Long.MAX_VALUE : r;
  }

  /** SSHL and its relatives. A negative amount shifts right. */
  private static long shift(long a, int n, int bits, boolean unsigned, boolean rounding, boolean saturating) {
    if (n < 0) {
      n = -n;
      if (rounding) return roundingRight(a, n, unsigned);
      return n >= 64 ? unsigned ? 0 : a >> 63 : unsigned ? a >>> n : a >> n;
    }
    if (a == 0) return 0;
    if (!saturating) return n >= 64 ? 0 : a << n;
    long most = unsigned ? mask(bits) : a < 0 ? -1L << bits - 1 : mask(bits - 1);
    if (n >= bits) return most;
    long r = a << n;
    if (unsigned ? r >>> n != a || (r & ~mask(bits)) != 0 : r >> n != a || signed(r, bits) != r) return most;
    return r;
  }

  static long roundingRight(long a, int n, boolean unsigned) {
    if (n > 64) return 0;
    if (n == 64) return unsigned ? a >>> 63 : 0; // half of the range rounds up, a negative half rounds to 0
    long bit = a >>> n - 1 & 1;
    return (unsigned ? a >>> n : a >> n) + bit;
  }

  private static long doubling(long a, long b, int bits, boolean rounding) { // SQDMULH
    long p = a * b;
    if (bits == 16) return clamp(2 * p + (rounding ? 1L << 15 : 0) >> 16, 16, false);
    if (a == Integer.MIN_VALUE && b == Integer.MIN_VALUE) return Integer.MAX_VALUE;
    return clamp((p + (rounding ? 1L << 30 : 0)) >> 31, 32, false);
  }

  private static long polynomial(long a, long b, int bits) { // the low half
    long r = 0;
    for (int k = 0; k < bits; k++) if ((b >>> k & 1) != 0) r ^= a << k;
    return r;
  }

  static double steps(double a, double b, boolean root, boolean wide) { // FRECPS, FRSQRTS
    if (Double.isInfinite(a) && b == 0 || a == 0 && Double.isInfinite(b)) return root ? 1.5 : 2;
    double start = root ? 3 : 2;
    if (!wide) {
      // A float product is exact in double and so is halving. The sum is rounded once more than it should be only
      // if it needs over 53 bits.
      float r = root ? (float) (Math.fma(-a, b, 3.0) / 2) : Math.fma((float) -a, (float) b, 2f);
      return r;
    }
    return root ? Math.fma(-a, b, start) / 2 : Math.fma(-a, b, start);
  }

  /** FMULX: as FMUL, but zero times infinity is two. */
  private static double extended(double a, double b) {
    if (a == 0 && Double.isInfinite(b) || Double.isInfinite(a) && b == 0)
      return Math.copySign(1, a) * Math.copySign(2, b);
    return a * b;
  }

  // The architecture's own estimates, exact to the bit.
  private static int reciprocal(int a) { // of 256 ... 511
    a = a * 2 + 1;
    return ((1 << 19) / a + 1) / 2;
  }
  private static int root(int a) { // of 128 ... 511
    a = a < 256 ? a * 2 + 1 : (a >>> 1 << 1) + 1 << 1;
    int b = 512;
    while ((long) a * (b + 1) * (b + 1) < 1L << 28) b++;
    return (b + 1) / 2;
  }
  static long estimate(long bits, boolean root, boolean wide) {
    double v = fp(bits, wide);
    int width = wide ? 64 : 32, fractionBits = wide ? 52 : 23, bias = wide ? 1023 : 127;
    long sign = bits & 1L << width - 1, infinity = raw(Double.POSITIVE_INFINITY, wide);
    if (Double.isNaN(v)) return bits | 1L << fractionBits - 1;
    if (v == 0) return sign | infinity;
    if (root && v < 0) return raw(Double.NaN, wide);
    if (Double.isInfinite(v)) return sign;
    if (!root && Math.abs(v) < (wide ? 0x1p-1024 : 0x1p-128)) return sign | infinity;
    int exp = (int) (bits >>> fractionBits) & (wide ? 2047 : 255);
    long fraction = bits & mask(fractionBits);
    if (exp == 0) {
      while (fraction >>> fractionBits == 0) { fraction <<= 1; exp--; }
      exp++;
      fraction &= mask(fractionBits);
    }
    if (root) {
      int scaled = (exp & 1) == 0 ? 256 | (int) (fraction >>> fractionBits - 8) : 128 | (int) (fraction >>> fractionBits - 7);
      int e = (3 * bias - 1 - exp) / 2;
      return (long) e << fractionBits | (long) (root(scaled) & 255) << fractionBits - 8;
    }
    int scaled = 256 | (int) (fraction >>> fractionBits - 8), e = 2 * bias - 1 - exp;
    long result = (long) (reciprocal(scaled) & 255) << fractionBits - 8;
    if (e == 0) result = result >>> 1 | 1L << fractionBits - 1;
    else if (e == -1) { result = result >>> 2 | 1L << fractionBits - 2; e = 0; }
    return sign | (long) e << fractionBits | result;
  }

  // -- Three registers of the same shape

  private static void same(ArmCpu c, int i, boolean one) {
    int d = i & 31, n = i >>> 5 & 31, m = i >>> 16 & 31, size = i >>> 22 & 3, op = i >>> 11 & 31;
    boolean full = (i & 1 << 30) != 0, u = (i & 1 << 29) != 0;
    Out out = new Out();
    if (op == 3) {
      if (one) throw c.unsupported(i);
      int kind = size + (u ? 4 : 0);
      out.low = bitwise(kind, c.v[n], c.v[m], c.v[d]);
      if (full) out.high = bitwise(kind, c.hi[n], c.hi[m], c.hi[d]);
      out.store(c, d);
      return;
    }
    boolean fp = op >= 24, second = size >= 2, wide = (size & 1) != 0;
    int bits = fp ? wide ? 64 : 32 : 8 << size, count = one ? 1 : (full ? 128 : 64) / bits;
    if (!one && !full && bits == 64) throw c.unsupported(i);
    boolean pairs = op == 20 || op == 21 || op == 23 && !u || u && (op == 24 || op == 30 || op == 26 && !second);
    if (one && (pairs || fp && !(op == 27 && !u || op == 28 || op == 29 && u || op == 31 && !u || op == 26 && u && second)
        || !fp && size != 3 && op != 1 && op != 5 && op != 9 && op != 11 && op != 22)) throw c.unsupported(i);
    if (!fp && size == 3 && (op == 0 || op == 2 || op == 4 || op >= 12 && op <= 15 || op >= 18 && op <= 22)
        || op == 23 && u || op == 25 && u || op == 29 && !u || op == 22 && size == 0 || op == 19 && u && size != 0)
      throw c.unsupported(i);
    for (int k = 0; k < count; k++) {
      long a, b;
      if (pairs) {
        int r = k < count / 2 ? n : m, at = k % (count / 2) * 2;
        a = lane(c, r, at, bits);
        b = lane(c, r, at + 1, bits);
      } else {
        a = lane(c, n, k, bits);
        b = lane(c, m, k, bits);
      }
      if (fp) {
        out.put(k, bits, floating(c, i, op, u, second, wide, a, b, lane(c, d, k, bits)));
        continue;
      }
      if (!u) { a = signed(a, bits); b = signed(b, bits); }
      int amount = (byte) b;
      out.put(k, bits, switch (op) {
        case 0 -> a + b >> 1;
        case 1 -> saturatingAdd(a, b, bits, u, false);
        case 2 -> a + b + 1 >> 1;
        case 4 -> a - b >> 1;
        case 5 -> saturatingAdd(a, b, bits, u, true);
        case 6 -> (u ? Long.compareUnsigned(a, b) > 0 : a > b) ? -1 : 0;
        case 7 -> (u ? Long.compareUnsigned(a, b) >= 0 : a >= b) ? -1 : 0;
        case 8 -> shift(a, amount, bits, u, false, false);
        case 9 -> shift(a, amount, bits, u, false, true);
        case 10 -> shift(a, amount, bits, u, true, false);
        case 11 -> shift(a, amount, bits, u, true, true);
        case 12, 20 -> Math.max(a, b);
        case 13, 21 -> Math.min(a, b);
        case 14 -> Math.abs(a - b);
        case 15 -> lane(c, d, k, bits) + Math.abs(a - b);
        case 16 -> u ? a - b : a + b;
        case 17 -> (u ? a == b : (a & b) != 0) ? -1 : 0;
        case 18 -> u ? lane(c, d, k, bits) - a * b : lane(c, d, k, bits) + a * b;
        case 19 -> u ? polynomial(a, b, 8) : a * b;
        case 22 -> doubling(signed(a, bits), signed(b, bits), bits, u);
        case 23 -> a + b;
        default -> throw c.unsupported(i);
      });
    }
    out.store(c, d);
  }

  private static long floating(ArmCpu c, int i, int op, boolean u, boolean second, boolean wide, long x, long y, long z) {
    double a = fp(x, wide), b = fp(y, wide);
    return switch (op) {
      case 24 -> raw(second ? ArmOps.minnm(a, b) : ArmOps.maxnm(a, b), wide);
      case 25 -> fma(second ? -a : a, b, fp(z, wide), wide);
      case 26 -> raw(!u ? second ? a - b : a + b : second ? Math.abs(wide ? a - b : (float) a - (float) b) : a + b, wide);
      case 27 -> raw(u ? a * b : extended(a, b), wide);
      case 28 -> (!u ? a == b : second ? a > b : a >= b) ? -1 : 0;
      case 29 -> (second ? Math.abs(a) > Math.abs(b) : Math.abs(a) >= Math.abs(b)) ? -1 : 0;
      case 30 -> raw(second ? Math.min(a, b) : Math.max(a, b), wide);
      default -> raw(u ? a / b : steps(a, b, second, wide), wide);
    };
  }

  private static long bitwise(int op, long a, long b, long d) {
    return switch (op) {
      case 0 -> a & b;
      case 1 -> a & ~b;
      case 2 -> a | b;
      case 3 -> a | ~b;
      case 4 -> a ^ b;
      case 5 -> (a & d) | (b & ~d);
      case 6 -> (a & b) | (d & ~b);
      default -> (a & ~b) | (d & b);
    };
  }

  // -- Three registers of different shapes

  private static long doubled(long p, int bits) { // 2p in twice the width, saturated
    return bits == 32 && p == 1L << 62 ? Long.MAX_VALUE : clamp(2 * p, bits == 32 ? 64 : 32, false);
  }

  private static long accumulate(long acc, long p, int bits, boolean subtract) { // SQDMLAL, SQDMLSL
    return saturatingAdd(acc, doubled(p, bits), 2 * bits, false, subtract);
  }

  private static void different(ArmCpu c, int i, boolean one) {
    int d = i & 31, n = i >>> 5 & 31, m = i >>> 16 & 31, size = i >>> 22 & 3, op = i >>> 12 & 15, bits = 8 << size;
    boolean upper = !one && (i & 1 << 30) != 0, u = (i & 1 << 29) != 0;
    if (one && (u || op != 9 && op != 11 && op != 13)) throw c.unsupported(i);
    if (op == 14 && !u && size == 3) { // PMULL of 64 bits
      long a = upper ? c.hi[n] : c.v[n], b = upper ? c.hi[m] : c.v[m], low = 0, high = 0;
      for (int k = 0; k < 64; k++) if ((b >>> k & 1) != 0) { low ^= a << k; if (k != 0) high ^= a >>> 64 - k; }
      c.v[d] = low;
      c.hi[d] = high;
      return;
    }
    if (size == 3 || op == 15 || op == 14 && (u || size != 0) || (op == 9 || op == 11 || op == 13) && (u || size == 0))
      throw c.unsupported(i);
    int count = one ? 1 : 64 / bits, from = upper ? count : 0;
    Out out = new Out();
    if (op == 4 || op == 6) { // ADDHN, SUBHN and their rounding forms
      for (int k = 0; k < count; k++) {
        long a = lane(c, n, k, 2 * bits), b = lane(c, m, k, 2 * bits);
        out.put(k, bits, (op == 4 ? a + b : a - b) + (u ? 1L << bits - 1 : 0) >>> bits);
      }
      out.narrow(c, d, upper);
      return;
    }
    for (int k = 0; k < count; k++) {
      long a = op == 1 || op == 3 ? lane(c, n, k, 2 * bits) : lane(c, n, from + k, bits, u);
      long b = lane(c, m, from + k, bits, u), acc = lane(c, d, k, 2 * bits, false);
      out.put(k, 2 * bits, switch (op) {
        case 0, 1 -> a + b;
        case 2, 3 -> a - b;
        case 5 -> acc + Math.abs(a - b);
        case 7 -> Math.abs(a - b);
        case 8 -> acc + a * b;
        case 9 -> accumulate(acc, a * b, bits, false);
        case 10 -> acc - a * b;
        case 11 -> accumulate(acc, a * b, bits, true);
        case 12 -> a * b;
        case 13 -> doubled(a * b, bits);
        default -> polynomial(a & 255, b & 255, 8);
      });
    }
    out.store(c, d);
  }

  // -- By an element

  private static void indexed(ArmCpu c, int i, boolean one) {
    int d = i & 31, n = i >>> 5 & 31, size = i >>> 22 & 3, op = i >>> 12 & 15;
    boolean full = (i & 1 << 30) != 0, u = (i & 1 << 29) != 0;
    int l = i >>> 21 & 1, h = i >>> 11 & 1, m = i >>> 16 & 31;
    if (op == 1 || op == 5 || op == 9) {
      boolean wide = size == 3;
      if (size < 2 || wide && l != 0 || u && op != 9 || wide && !full && !one) throw c.unsupported(i);
      int bits = wide ? 64 : 32, count = one ? 1 : (full ? 128 : 64) / bits;
      double b = fp(lane(c, m, wide ? h : h * 2 + l, bits), wide);
      Out out = new Out();
      for (int k = 0; k < count; k++) {
        double a = fp(lane(c, n, k, bits), wide);
        out.put(k, bits, op == 9 ? raw(u ? extended(a, b) : a * b, wide)
            : fma(a, op == 5 ? -b : b, fp(lane(c, d, k, bits), wide), wide));
      }
      out.store(c, d);
      return;
    }
    if (size != 1 && size != 2) throw c.unsupported(i);
    int bits = 8 << size, index = size == 1 ? h * 4 + l * 2 + (m >>> 4) : h * 2 + l;
    if (size == 1) m &= 15;
    boolean same = op == 0 || op == 4 || op == 8 || op == 12 || op == 13;
    boolean allowed = same ? u == (op == 0 || op == 4) : op == 2 || op == 6 || op == 10 || !u && (op == 3 || op == 7 || op == 11);
    if (!allowed || one && op != 3 && op != 7 && op != 11 && op != 12 && op != 13) throw c.unsupported(i);
    long b = lane(c, m, index, bits, u && !same);
    int count = one ? 1 : same ? (full ? 128 : 64) / bits : 64 / bits, from = !same && full && !one ? count : 0;
    Out out = new Out();
    for (int k = 0; k < count; k++) {
      long a = lane(c, n, from + k, bits, u && !same), acc = lane(c, d, k, same ? bits : 2 * bits, false);
      out.put(k, same ? bits : 2 * bits, switch (op) {
        case 0, 2 -> acc + a * b;
        case 4, 6 -> acc - a * b;
        case 8, 10 -> a * b;
        case 3 -> accumulate(acc, a * b, bits, false);
        case 7 -> accumulate(acc, a * b, bits, true);
        case 11 -> doubled(a * b, bits);
        default -> doubling(a, b, bits, op == 13);
      });
    }
    out.store(c, d);
  }

  // -- Two registers

  private static void misc(ArmCpu c, int i, boolean one) {
    int d = i & 31, n = i >>> 5 & 31, size = i >>> 22 & 3, op = i >>> 12 & 31, bits = 8 << size;
    boolean full = (i & 1 << 30) != 0, u = (i & 1 << 29) != 0, second = size >= 2, wide = (size & 1) != 0;
    Out out = new Out();
    if (op == 2 || op == 6) { // pairs, added into twice the width
      if (one || size == 3) throw c.unsupported(i);
      for (int k = 0; k < (full ? 64 : 32) / bits; k++)
        out.put(k, 2 * bits, lane(c, n, 2 * k, bits, u) + lane(c, n, 2 * k + 1, bits, u) + (op == 6 ? lane(c, d, k, 2 * bits) : 0));
      out.store(c, d);
      return;
    }
    if (op == 18 || op == 20) { // XTN, SQXTUN, SQXTN, UQXTN
      if (size == 3 || one && op == 18 && !u) throw c.unsupported(i);
      for (int k = 0; k < (one ? 1 : 64 / bits); k++) {
        long a = lane(c, n, k, 2 * bits, u && op == 20);
        if (op == 20 && u && a < 0) a = Long.MAX_VALUE;
        out.put(k, bits, op == 18 && !u ? a : clamp(a, bits, u));
      }
      out.narrow(c, d, full && !one);
      return;
    }
    if (op == 19) { // SHLL
      if (!u || size == 3 || one) throw c.unsupported(i);
      for (int k = 0; k < 64 / bits; k++) out.put(k, 2 * bits, lane(c, n, (full ? 64 / bits : 0) + k, bits) << bits);
      out.store(c, d);
      return;
    }
    if (op == 22) { // FCVTN, FCVTXN
      if (size > 1 || u && size == 0 || one && !u) throw c.unsupported(i);
      for (int k = 0; k < (one ? 1 : size == 0 ? 4 : 2); k++) {
        double a = fp(lane(c, n, k, size == 0 ? 32 : 64), size == 1);
        if (size == 0) out.put(k, 16, toHalf(a));
        else if (!u) out.put(k, 32, raw(a, false));
        else { // round to odd
          float f = (float) a;
          if (f != a && !Double.isNaN(a)) {
            if (Math.abs(f) > Math.abs(a)) f = Float.intBitsToFloat(Float.floatToRawIntBits(f) - 1);
            f = Float.intBitsToFloat(Float.floatToRawIntBits(f) | 1);
          }
          out.put(k, 32, raw(f, false));
        }
      }
      out.narrow(c, d, full && !one);
      return;
    }
    if (op == 23) { // FCVTL
      if (u || one || size > 1) throw c.unsupported(i);
      long from = full ? c.hi[n] : c.v[n];
      for (int k = 0; k < (size == 0 ? 4 : 2); k++)
        out.put(k, size == 0 ? 32 : 64, size == 0 ? raw(half(from >>> 16 * k), false) : raw(fp(from >>> 32 * k, false), true));
      out.store(c, d);
      return;
    }
    boolean fp = op >= 12 && op <= 15 || op >= 24;
    if (fp) bits = wide ? 64 : 32;
    if (!one && !full && bits == 64) throw c.unsupported(i);
    int count = one ? 1 : (full ? 128 : 64) / bits;
    if (one && (fp ? op == 15 || op == 24 || op == 25 || op == 31 || op == 28 && second
        : op < 3 || op == 4 || op == 5 || size != 3 && op != 3 && op != 7)) throw c.unsupported(i);
    for (int k = 0; k < count; k++) {
      long a = lane(c, n, k, bits), s = signed(a, bits);
      if (fp) { out.put(k, bits, unary(c, i, op, u, second, wide, a, bits)); continue; }
      long value;
      switch (op) {
        case 0, 1 -> {
          int group = op == 1 ? 16 : u ? 32 : 64;
          if (bits >= group || op == 1 && u) throw c.unsupported(i);
          value = lane(c, n, k ^ group / bits - 1, bits);
        }
        case 3 -> { // SUQADD, USQADD
          long acc = lane(c, d, k, bits, u);
          if (bits < 64) value = clamp(acc + (u ? s : a), bits, u);
          else if (u) value = s >= 0 ? saturatingAdd(acc, s, 64, true, false) : saturatingAdd(acc, -s, 64, true, true);
          else {
            value = acc + a;
            if (a < 0 ? acc >= 0 || value >= 0 : acc >= 0 && value < 0) value = Long.MAX_VALUE;
          }
        }
        case 4 -> {
          if (size == 3) throw c.unsupported(i);
          value = u ? Long.numberOfLeadingZeros(a) - (64 - bits) : ArmOps.cls(a, bits);
        }
        case 5 -> {
          if (size > (u ? 1 : 0)) throw c.unsupported(i);
          if (size == 1) { // RBIT works on bytes
            Out r = new Out();
            for (int b = 0; b < (full ? 16 : 8); b++) r.put(b, 8, Long.reverse(lane(c, n, b, 8)) >>> 56);
            r.store(c, d);
            return;
          }
          value = u ? ~a : Long.bitCount(a);
        }
        case 7 -> value = s == -1L << bits - 1 ? mask(bits - 1) : u ? -s : Math.abs(s);
        case 8 -> value = (u ? s >= 0 : s > 0) ? -1 : 0;
        case 9 -> value = (u ? s <= 0 : s == 0) ? -1 : 0;
        case 10 -> { if (u) throw c.unsupported(i); value = s < 0 ? -1 : 0; }
        case 11 -> value = u ? -s : Math.abs(s);
        default -> throw c.unsupported(i);
      }
      out.put(k, bits, value);
    }
    out.store(c, d);
  }

  private static long unary(ArmCpu c, int i, int op, boolean u, boolean second, boolean wide, long x, int bits) {
    double a = fp(x, wide);
    if (op < 16) {
      if (!second) throw c.unsupported(i);
      return switch (op) {
        case 12 -> (u ? a >= 0 : a > 0) ? -1 : 0;
        case 13 -> (u ? a <= 0 : a == 0) ? -1 : 0;
        case 14 -> { if (u) throw c.unsupported(i); yield a < 0 ? -1 : 0; }
        default -> u ? x ^ 1L << bits - 1 : x & mask(bits - 1);
      };
    }
    return switch (op) {
      case 24 -> { if (u && second) throw c.unsupported(i); yield raw(ArmOps.round(a, u ? 4 : second ? 1 : 0), wide); }
      case 25 -> raw(u ? c.round(a, !second) : ArmOps.round(a, second ? 3 : 2), wide);
      case 26 -> toInteger(ArmOps.round(a, second ? 1 : 0), bits, u);
      case 27 -> toInteger(second ? a : Math.floor(a), bits, u);
      case 28 -> {
        if (!second) yield toInteger(ArmOps.away(a), bits, u);
        if (wide) throw c.unsupported(i);
        if (!u) yield x >>> 31 == 0 ? 0xffffffffL : (long) reciprocal((int) (x >>> 23)) << 23; // URECPE
        yield x >>> 30 == 0 ? 0xffffffffL : (long) root((int) (x >>> 23)) << 23; // URSQRTE
      }
      case 29 -> second ? estimate(x, u, wide) : fromInteger(x, bits, u, wide);
      case 31 -> {
        if (!second) throw c.unsupported(i);
        if (u) yield raw(Math.sqrt(a), wide);
        long exp = x & (wide ? 0x7ffL << 52 : 0xffL << 23), sign = x & 1L << bits - 1; // FRECPX
        long most = wide ? 0x7feL << 52 : 0xfeL << 23;
        yield Double.isNaN(a) ? x : sign | (exp == 0 ? most : ~exp & (wide ? 0x7ffL << 52 : 0xffL << 23));
      }
      default -> throw c.unsupported(i);
    };
  }

  /** Across the lanes of a vector, and the scalar pair instructions, which share the encoding. */
  private static void across(ArmCpu c, int i, boolean one) {
    int d = i & 31, n = i >>> 5 & 31, size = i >>> 22 & 3, op = i >>> 12 & 31, bits = 8 << size;
    boolean full = (i & 1 << 30) != 0, u = (i & 1 << 29) != 0, second = size >= 2;
    if (u && (op == 12 || op == 13 && one || op == 15)) { // FMAXNMV, FMAXV, FADDP, FMAXP and the minima
      boolean wide = one && (size & 1) != 0;
      if (!one && (!full || (size & 1) != 0) || op == 13 && second) throw c.unsupported(i);
      bits = wide ? 64 : 32;
      int count = one ? 2 : 4;
      long[] v = new long[count];
      for (int k = 0; k < count; k++) v[k] = lane(c, n, k, bits);
      for (int left = count; left > 1; left /= 2) // the hardware reduces neighbours
        for (int k = 0; k < left / 2; k++) {
          double a = fp(v[2 * k], wide), b = fp(v[2 * k + 1], wide);
          v[k] = raw(op == 13 ? a + b : op == 12 ? second ? ArmOps.minnm(a, b) : ArmOps.maxnm(a, b)
              : second ? Math.min(a, b) : Math.max(a, b), wide);
        }
      set(c, d, v[0] & mask(bits));
      return;
    }
    if (one) {
      if (u || op != 27 || size != 3) throw c.unsupported(i);
      set(c, d, c.v[n] + c.hi[n]);
      return;
    }
    if (size == 3 || size == 2 && !full || op != 3 && op != 10 && op != 26 && (op != 27 || u)) throw c.unsupported(i);
    long result = lane(c, n, 0, bits, u);
    for (int k = 1; k < (full ? 128 : 64) / bits; k++) {
      long a = lane(c, n, k, bits, u);
      result = op == 10 ? Math.max(result, a) : op == 26 ? Math.min(result, a) : result + a;
    }
    set(c, d, result & mask(op == 3 ? 2 * bits : bits));
  }

  // -- Shifts by an immediate

  private static void shiftImmediate(ArmCpu c, int i, boolean one) {
    int amount = i >>> 16 & 127, bits = Integer.highestOneBit(amount), op = i >>> 11 & 31;
    boolean full = (i & (1 << 30)) != 0, u = (i & (1 << 29)) != 0;
    int n = i >>> 5 & 31, d = i & 31;
    if (bits < 8) throw c.unsupported(i);
    int left = amount - bits, right = 2 * bits - amount;
    Out out = new Out();
    if (op >= 16 && op <= 19) { // narrowing
      if (bits == 64 || one && op < 18 && !u) throw c.unsupported(i);
      for (int k = 0; k < (one ? 1 : 64 / bits); k++) {
        boolean unsigned = op >= 18 && u;
        long a = lane(c, n, k, 2 * bits, unsigned);
        long r = (op & 1) != 0 ? roundingRight(a, right, unsigned) : unsigned ? a >>> right : a >> right;
        out.put(k, bits, op < 18 && !u ? r : clamp(r, bits, u));
      }
      out.narrow(c, d, full && !one);
      return;
    }
    if (op == 20) { // widening
      if (bits == 64 || one) throw c.unsupported(i);
      int count = 64 / bits;
      for (int k = 0; k < count; k++) out.put(k, 2 * bits, lane(c, n, (full ? count : 0) + k, bits, u) << left);
      out.store(c, d);
      return;
    }
    if (!one && !full && bits == 64) throw c.unsupported(i);
    if (op == 28 || op == 31) { // fixed point
      if (bits < 32) throw c.unsupported(i);
      boolean wide = bits == 64;
      for (int k = 0; k < (one ? 1 : (full ? 128 : 64) / bits); k++) {
        long a = lane(c, n, k, bits);
        out.put(k, bits, op == 28 ? raw(Math.scalb(fp(fromInteger(a, bits, u, wide), wide), -right), wide)
            : toInteger(Math.scalb(fp(a, wide), right), bits, u));
      }
      out.store(c, d);
      return;
    }
    if (one && bits != 64 && op != 12 && op != 14) throw c.unsupported(i);
    for (int k = 0; k < (one ? 1 : (full ? 128 : 64) / bits); k++) {
      long a = lane(c, n, k, bits, u), acc = lane(c, d, k, bits);
      out.put(k, bits, switch (op) {
        case 0, 2 -> (right == 64 ? u ? 0 : a >> 63 : u ? a >>> right : a >> right) + (op == 2 ? acc : 0);
        case 4, 6 -> roundingRight(a, right, u) + (op == 6 ? acc : 0);
        case 8 -> {
          if (!u) throw c.unsupported(i);
          long m = right == 64 ? 0 : mask(bits) >>> right;
          yield right == bits ? acc : acc & ~m | a >>> right & m;
        }
        case 10 -> u ? a << left | acc & (left == 0 ? 0 : mask(left)) : a << left;
        case 12 -> { // SQSHLU
          if (!u) throw c.unsupported(i);
          long s = signed(a, bits);
          yield s < 0 ? 0 : shift(s, left, bits, true, false, true);
        }
        case 14 -> shift(a, left, bits, u, false, true);
        default -> throw c.unsupported(i);
      });
    }
    out.store(c, d);
  }

  /** The operand of MOVI, MVNI, FMOV, ORR and BIC (vector, immediate), the last inverted already. */
  static long modified(int i) {
    int mode = i >>> 12 & 15;
    boolean inv = (i & 0x20000000) != 0;
    int imm = i >>> 5 & 31 | (i >>> 16 & 7) << 5;
    long value;
    if (mode == 15) value = replicate(raw(immediate(imm), inv), inv ? 64 : 32);
    else if (mode == 14 && inv) {
      value = 0;
      for (int k = 0; k < 8; k++) if ((imm & (1 << k)) != 0) value |= 255L << (k * 8);
    } else if (mode == 14) value = replicate(imm, 8);
    else {
      int bits = mode >= 8 && mode <= 11 ? 16 : 32;
      int shift = mode >= 12 ? 8 << (mode & 1) : (mode >>> 1 & 3) * 8;
      value = replicate((long)imm << shift | (mode >= 12 ? mask(shift) : 0), bits);
      if (inv) value = ~value;
    }
    return value;
  }

  private static void modifiedImmediate(ArmCpu c, int i) {
    int d = i & 31, mode = i >>> 12 & 15;
    boolean full = (i & 0x40000000) != 0, inv = (i & 0x20000000) != 0;
    if ((i & 0x800) != 0 || mode == 15 && inv && !full) throw c.unsupported(i);
    long value = modified(i);
    if (mode < 12 && (mode & 1) != 0) {
      c.v[d] = inv ? c.v[d] & value : c.v[d] | value;
      c.hi[d] = !full ? 0 : inv ? c.hi[d] & value : c.hi[d] | value;
    } else {
      c.v[d] = value;
      c.hi[d] = full ? value : 0;
    }
  }

  // -- Moving lanes

  private static void extract(ArmCpu c, int i) { // EXT
    int d = i & 31, n = i >>> 5 & 31, m = i >>> 16 & 31, offset = (i >>> 11 & 15) * 8;
    boolean full = (i & 0x40000000) != 0;
    if (!full && offset >= 64) throw c.unsupported(i);
    long lo = c.v[n], high = full ? c.hi[n] : c.v[m], next = c.v[m];
    if (offset >= 64) { lo = high; high = next; next = c.hi[m]; offset -= 64; }
    c.v[d] = offset == 0 ? lo : lo >>> offset | high << (64 - offset);
    c.hi[d] = !full ? 0 : offset == 0 ? high : high >>> offset | next << (64 - offset);
  }

  private static void lookup(ArmCpu c, int i) { // TBL, TBX
    int d = i & 31, n = i >>> 5 & 31, m = i >>> 16 & 31, bytes = ((i >>> 13 & 3) + 1) * 16;
    if ((i & 0x00c00000) != 0) throw c.unsupported(i);
    Out out = new Out();
    for (int k = 0; k < ((i & 0x40000000) != 0 ? 16 : 8); k++) {
      int at = (int) lane(c, m, k, 8);
      out.put(k, 8, at < bytes ? lane(c, n + at / 16 & 31, at & 15, 8) : (i & 0x1000) != 0 ? lane(c, d, k, 8) : 0);
    }
    out.store(c, d);
  }

  private static void permute(ArmCpu c, int i) { // UZP, TRN, ZIP
    int d = i & 31, n = i >>> 5 & 31, m = i >>> 16 & 31, bits = 8 << (i >>> 22 & 3), op = i >>> 12 & 7, part = op >>> 2;
    boolean full = (i & 0x40000000) != 0;
    if (!full && bits == 64 || (op & 3) == 0) throw c.unsupported(i);
    int count = (full ? 128 : 64) / bits;
    Out out = new Out();
    for (int k = 0; k < count; k++) {
      out.put(k, bits, switch (op & 3) {
        case 1 -> lane(c, k < count / 2 ? n : m, k * 2 % count + part, bits);
        case 2 -> lane(c, k % 2 == 0 ? n : m, (k & ~1) + part, bits);
        default -> lane(c, k % 2 == 0 ? n : m, k / 2 + part * (count / 2), bits);
      });
    }
    out.store(c, d);
  }

  private static void insert(ArmCpu c, int r, int index, int bits, long value) {
    int offset = index * bits;
    long[] dest = offset >= 64 ? c.hi : c.v;
    dest[r] = (dest[r] & ~(mask(bits) << offset)) | ((value & mask(bits)) << offset);
  }

  private static void copy(ArmCpu c, int i) {
    int n = i >>> 5 & 31, d = i & 31, imm = i >>> 16 & 31;
    int shift = Integer.numberOfTrailingZeros(imm);
    if (shift > 3) throw c.unsupported(i);
    int bits = 8 << shift, index = imm >>> (shift + 1);
    boolean full = (i & (1 << 30)) != 0;
    int op = i >>> 11 & 15;
    if (!full && (i & (1 << 28)) == 0 && ((i & (1 << 29)) != 0 || op == 3 || op < 2 && bits == 64 || op == 7 && bits == 64))
      throw c.unsupported(i);
    if ((i & (1 << 29)) != 0) {
      insert(c, d, index, bits, lane(c, n, op >>> shift, bits));
    } else if ((i & (1 << 28)) != 0) {
      if (op != 0) throw c.unsupported(i);
      set(c, d, lane(c, n, index, bits));
    } else switch (op) {
      case 0, 1 -> {
        c.v[d] = replicate(op == 0 ? lane(c, n, index, bits) : c.reg(n), bits);
        c.hi[d] = full ? c.v[d] : 0;
      }
      case 3 -> insert(c, d, index, bits, c.reg(n));
      case 5, 7 -> {
        long result = lane(c, n, index, bits);
        if (op == 5) result = signed(result, bits);
        c.put(d, result & mask(full ? 64 : 32));
      }
      default -> throw c.unsupported(i);
    }
  }

  // -- AES and SHA

  private static final byte[] SBOX = new byte[256], INVERSE = new byte[256];
  static {
    for (int x = 0; x < 256; x++) {
      int inverse = 0;
      for (int y = 1; x != 0 && y < 256; y++) if (multiply(x, y) == 1) { inverse = y; break; }
      int s = inverse;
      for (int k = 1; k < 5; k++) s ^= inverse << k | inverse >>> 8 - k;
      SBOX[x] = (byte) (s ^ 0x63);
      INVERSE[SBOX[x] & 255] = (byte) x;
    }
  }

  private static int multiply(int a, int b) { // in GF(2^8)
    int r = 0;
    for (; b != 0; b >>>= 1, a = a << 1 ^ (a & 128) / 128 * 0x11b) if ((b & 1) != 0) r ^= a;
    return r & 255;
  }

  private static void aes(ArmCpu c, int i) {
    int d = i & 31, n = i >>> 5 & 31, op = i >>> 12 & 31;
    if ((i & 0x00c00000) != 0 || op < 4 || op > 7) throw c.unsupported(i);
    int[] in = new int[16];
    for (int k = 0; k < 16; k++) in[k] = (int) (lane(c, n, k, 8) ^ (op < 6 ? lane(c, d, k, 8) : 0));
    Out out = new Out();
    boolean decrypt = (op & 1) != 0;
    for (int k = 0; k < 16; k++) {
      if (op < 6) { // AESE, AESD: the key, ShiftRows and SubBytes
        int from = in[k + (decrypt ? 12 : 4) * (k & 3) & 15];
        out.put(k, 8, (decrypt ? INVERSE : SBOX)[from]);
      } else { // AESMC, AESIMC
        int column = k & ~3, v = 0;
        int[] factors = decrypt ? new int[]{14, 11, 13, 9} : new int[]{2, 3, 1, 1};
        for (int r = 0; r < 4; r++) v ^= multiply(in[column + (k + r & 3)], factors[r]);
        out.put(k, 8, v);
      }
    }
    out.store(c, d);
  }

  private static void sha(ArmCpu c, int i) {
    int d = i & 31, n = i >>> 5 & 31, m = i >>> 16 & 31;
    if ((i & 0x00200000) != 0) {
      switch (i >>> 12 & 31) {
        case 0 -> set(c, d, Integer.rotateLeft((int) c.v[n], 30) & 0xffffffffL); // SHA1H
        case 1 -> { // SHA1SU1
          int[] a = words(c, d), b = words(c, n), r = new int[4];
          for (int k = 0; k < 4; k++) r[k] = Integer.rotateLeft(a[k] ^ (k < 3 ? b[k + 1] : 0), 1);
          r[3] ^= Integer.rotateLeft(r[0], 1);
          store(c, d, r);
        }
        case 2 -> { // SHA256SU0
          int[] a = words(c, d), b = words(c, n), r = new int[4];
          for (int k = 0; k < 4; k++) {
            int w = k < 3 ? a[k + 1] : b[0];
            r[k] = a[k] + (Integer.rotateRight(w, 7) ^ Integer.rotateRight(w, 18) ^ w >>> 3);
          }
          store(c, d, r);
        }
        default -> throw c.unsupported(i);
      }
      return;
    }
    int op = i >>> 12 & 7;
    int[] x = words(c, d), y = words(c, n), w = words(c, m);
    switch (op) {
      case 0, 1, 2 -> { // SHA1C, SHA1P, SHA1M
        int e = y[0];
        for (int k = 0; k < 4; k++) {
          int f = op == 0 ? x[1] & x[2] | ~x[1] & x[3] : op == 1 ? x[1] ^ x[2] ^ x[3] : x[1] & x[2] | x[1] & x[3] | x[2] & x[3];
          int t = e + Integer.rotateLeft(x[0], 5) + f + w[k];
          e = x[3];
          x[3] = x[2];
          x[2] = Integer.rotateLeft(x[1], 30);
          x[1] = x[0];
          x[0] = t;
        }
        store(c, d, x);
      }
      case 3 -> store(c, d, new int[]{x[0] ^ x[2] ^ w[0], x[1] ^ x[3] ^ w[1], x[2] ^ y[0] ^ w[2], x[3] ^ y[1] ^ w[3]}); // SHA1SU0
      case 4, 5 -> { // SHA256H, SHA256H2
        int[] a = op == 4 ? x : y, e = op == 4 ? y : x;
        for (int k = 0; k < 4; k++) {
          int t = e[3] + (Integer.rotateRight(e[0], 6) ^ Integer.rotateRight(e[0], 11) ^ Integer.rotateRight(e[0], 25))
              + (e[0] & e[1] ^ ~e[0] & e[2]) + w[k];
          int s = (Integer.rotateRight(a[0], 2) ^ Integer.rotateRight(a[0], 13) ^ Integer.rotateRight(a[0], 22))
              + (a[0] & a[1] ^ a[0] & a[2] ^ a[1] & a[2]);
          int last = a[3];
          a[3] = a[2]; a[2] = a[1]; a[1] = a[0]; a[0] = t + s;
          e[3] = e[2]; e[2] = e[1]; e[1] = e[0]; e[0] = last + t;
        }
        store(c, d, op == 4 ? a : e);
      }
      case 6 -> { // SHA256SU1
        int[] r = new int[4];
        for (int k = 0; k < 4; k++) {
          int s = k < 2 ? w[k + 2] : r[k - 2];
          r[k] = x[k] + (k < 3 ? y[k + 1] : w[0]) + (Integer.rotateRight(s, 17) ^ Integer.rotateRight(s, 19) ^ s >>> 10);
        }
        store(c, d, r);
      }
      default -> throw c.unsupported(i);
    }
  }

  private static int[] words(ArmCpu c, int r) {
    return new int[]{(int) c.v[r], (int) (c.v[r] >>> 32), (int) c.hi[r], (int) (c.hi[r] >>> 32)};
  }

  private static void store(ArmCpu c, int d, int[] w) {
    c.v[d] = w[0] & 0xffffffffL | (long) w[1] << 32;
    c.hi[d] = w[2] & 0xffffffffL | (long) w[3] << 32;
  }

  static void structure(ArmCpu c, int i) {
    int d = i & 31, n = i >>> 5 & 31, m = i >>> 16 & 31;
    int size = 1 << (i >>> 10 & 3);
    int bytes = (i & 0x40000000) == 0 ? 8 : 16;
    boolean load = (i & 0x400000) != 0;
    long start = c.x[n], at = start;
    if ((i & (1 << 24)) != 0) {
      int scale = i >>> 14 & 3;
      int registers = 1 + (i >>> 12 & 2) + (i >>> 21 & 1);
      if (scale == 3) { // LD1R ... LD4R
        if (!load || (i & 4096) != 0) throw c.unsupported(i);
        for (int k = 0; k < registers; k++, at += size) {
          int r = (d + k) & 31;
          c.v[r] = replicate(c.mem.read(at, size), size * 8);
          c.hi[r] = bytes == 16 ? c.v[r] : 0;
        }
      } else { // Single-lane loads and stores preserve every other lane.
        int index = (bytes == 16 ? 8 : 0) | (i >>> 10 & 7);
        if (scale == 1 && (index & 1) != 0 || scale == 2 && (index & 2) != 0) throw c.unsupported(i);
        if (scale == 2 && (index & 1) != 0) {
          if ((index & 4) != 0) throw c.unsupported(i);
          scale = 3;
        }
        size = 1 << scale;
        index >>>= scale;
        for (int k = 0; k < registers; k++, at += size) {
          int r = (d + k) & 31;
          if (load) insert(c, r, index, size * 8, c.mem.read(at, size));
          else c.mem.write(at, size, lane(c, r, index, size * 8));
        }
      }
    } else {
      int op = i >>> 12 & 15;
      int registers = switch (op) {
        case 0, 2 -> 4;
        case 4, 6 -> 3;
        case 8, 10 -> 2;
        case 7 -> 1;
        default -> throw c.unsupported(i);
      };
      int group = (op & 2) == 0 ? registers : 1;
      for (int j = 0; j < registers; j += group) {
        for (int k = 0; k < bytes / size; k++) {
          for (int l = 0; l < group; l++, at += size) {
            int r = (d + j + l) & 31;
            if (load) {
              insert(c, r, k, size * 8, c.mem.read(at, size));
              if (bytes == 8) c.hi[r] = 0;
            } else c.mem.write(at, size, lane(c, r, k, size * 8));
          }
        }
      }
    }
    if ((i & (1 << 23)) != 0) c.x[n] += m == 31 ? at - start : c.x[m];
  }
}
