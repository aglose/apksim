package dev.apksim.art;

/**
 * Small operations that translated ARM64 code calls. C2 inlines them, so each stays short. Condition flags
 * travel as a kind and its two operands (NZCV itself for {@link #RAW}) and are worked out only when used.
 */
final class ArmOps {
  static final int RAW = 0, SUB32 = 1, SUB64 = 2, ADD32 = 3, ADD64 = 4, LOGIC32 = 5, LOGIC64 = 6, FCMP32 = 7, FCMP64 = 8,
      ADC32 = 9, ADC64 = 10; // the result, and carry | overflow << 1

  private ArmOps() {}

  static int nz(long result, int bits) { return result == 0 ? 4 : (int) (result >>> bits - 1) << 3; }

  static int sub(long a, long b, int bits) {
    long mask = -1L >>> 64 - bits, r = a - b & mask;
    return nz(r, bits) | (Long.compareUnsigned(a, b) >= 0 ? 2 : 0) | (int) (((a ^ b) & (a ^ r)) >>> bits - 1 & 1);
  }

  static int add(long a, long b, int bits) {
    long mask = -1L >>> 64 - bits, r = a + b & mask;
    return nz(r, bits) | (Long.compareUnsigned(r, a) < 0 ? 2 : 0) | (int) (((a ^ r) & (b ^ r)) >>> bits - 1 & 1);
  }

  /** Carry and overflow of r = a + b + carry, all zero extended: what ADC32 and ADC64 keep. */
  static long carry(long a, long b, long r, int bits) {
    return (a & b | (a | b) & ~r) >>> bits - 1 & 1 | ((a ^ r) & (b ^ r)) >>> bits - 1 << 1;
  }

  static int compare(double a, double b) { return a == b ? 6 : a < b ? 8 : a > b ? 2 : 3; }

  static int nzcv(int kind, long a, long b) {
    return switch (kind) {
      case RAW -> (int) a;
      case SUB32 -> sub(a, b, 32);
      case SUB64 -> sub(a, b, 64);
      case ADD32 -> add(a, b, 32);
      case ADD64 -> add(a, b, 64);
      case LOGIC32 -> nz(a, 32);
      case LOGIC64 -> nz(a, 64);
      case FCMP32 -> compare(Float.intBitsToFloat((int) a), Float.intBitsToFloat((int) b));
      case ADC32 -> nz(a, 32) | (int) b << 1 & 2 | (int) b >> 1;
      case ADC64 -> nz(a, 64) | (int) b << 1 & 2 | (int) b >> 1;
      default -> compare(Double.longBitsToDouble(a), Double.longBitsToDouble(b));
    };
  }

  static boolean raw(int c, int flags) {
    boolean yes = switch (c >>> 1) {
      case 0 -> (flags & 4) != 0;
      case 1 -> (flags & 2) != 0;
      case 2 -> (flags & 8) != 0;
      case 3 -> (flags & 1) != 0;
      case 4 -> (flags & 6) == 2;
      case 5 -> ((flags ^ flags >>> 3) & 1) == 0;
      case 6 -> (flags & 4) == 0 && ((flags ^ flags >>> 3) & 1) == 0;
      default -> true;
    };
    return c == 15 || (c & 1) == 0 == yes;
  }

  static boolean cond(int c, int kind, long a, long b) { return raw(c, nzcv(kind, a, b)); }

  /** For each condition, one bit for each of the 16 states of the flags in which it holds. */
  private static final int[] HOLDS = new int[16];
  static {
    for (int c = 0; c < 16; c++) for (int flags = 0; flags < 16; flags++) if (raw(c, flags)) HOLDS[c] |= 1 << flags;
  }
  static boolean holds(int c, int flags) { return (HOLDS[c & 15] >>> flags & 1) != 0; }

  static boolean eq(int v) { return v == 0; }
  static boolean ne(int v) { return v != 0; }
  static boolean lt(int v) { return v < 0; }
  static boolean ge(int v) { return v >= 0; }
  static boolean gt(int v) { return v > 0; }
  static boolean le(int v) { return v <= 0; }
  static boolean feq(long a, long b) { return Float.intBitsToFloat((int) a) == Float.intBitsToFloat((int) b); }
  static boolean flt(long a, long b) { return Float.intBitsToFloat((int) a) < Float.intBitsToFloat((int) b); }
  static boolean fle(long a, long b) { return Float.intBitsToFloat((int) a) <= Float.intBitsToFloat((int) b); }
  static boolean deq(long a, long b) { return Double.longBitsToDouble(a) == Double.longBitsToDouble(b); }
  static boolean dlt(long a, long b) { return Double.longBitsToDouble(a) < Double.longBitsToDouble(b); }
  static boolean dle(long a, long b) { return Double.longBitsToDouble(a) <= Double.longBitsToDouble(b); }

  static long sel(boolean c, long a, long b) { return c ? a : b; }
  static long pick(boolean c, int a, int b) { return c ? a : b; }

  static long sdiv(long a, long b) { return b == 0 ? 0 : a / b; }
  static long sdivw(long a, long b) { return (int) b == 0 ? 0 : (int) a / (int) b & 0xffffffffL; }
  static long udiv(long a, long b) { return b == 0 ? 0 : Long.divideUnsigned(a, b); }
  static long smulh(long a, long b) { return Math.multiplyHigh(a, b); }
  static long umulh(long a, long b) { return Math.multiplyHigh(a, b) + (a >> 63 & b) + (b >> 63 & a); }
  static long rorw(long a, long n) { return Integer.rotateRight((int) a, (int) n) & 0xffffffffL; }
  static long rev16(long a) { return (a & 0x00ff00ff00ff00ffL) << 8 | a >>> 8 & 0x00ff00ff00ff00ffL; }
  static long cls(long a, int bits) {
    long v = a << 64 - bits >> 64 - bits;
    return Long.numberOfLeadingZeros(v < 0 ? ~v : v) - (65 - bits);
  }

  private static final int[] CRC = table(0xedb88320), CRC_C = table(0x82f63b78);
  private static int[] table(int polynomial) {
    int[] t = new int[256];
    for (int i = 0; i < 256; i++) {
      int c = i;
      for (int k = 0; k < 8; k++) c = c >>> 1 ^ ((c & 1) != 0 ? polynomial : 0);
      t[i] = c;
    }
    return t;
  }
  static long crc(long acc, long value, int bytes, boolean castagnoli) {
    int[] t = castagnoli ? CRC_C : CRC;
    int c = (int) acc;
    for (int i = 0; i < bytes; i++, value >>>= 8) c = c >>> 8 ^ t[(c ^ (int) value) & 255];
    return c & 0xffffffffL;
  }

  // FCVT* to integers saturate and turn NaN into zero. So do Java's signed casts.
  static long d2ul(double v) {
    if (!(v > 0)) return 0;
    if (v >= 0x1p64) return -1;
    return v >= 0x1p63 ? (long) (v - 0x1p63) | Long.MIN_VALUE : (long) v;
  }
  static long d2uw(double v) { return v > 0 ? Math.min((long) v, 0xffffffffL) : 0; }
  static double ul2d(long v) { return v >= 0 ? (double) v : 2.0 * (double) (v >>> 1 | v & 1); }
  static float ul2f(long v) { return v >= 0 ? (float) v : 2.0f * (float) (v >>> 1 | v & 1); }
  /** Nearest, ties away from zero. */
  static double away(double v) {
    double t = v < 0 ? Math.ceil(v) : Math.floor(v);
    return Math.abs(v - t) >= 0.5 ? t + Math.copySign(1, v) : Math.copySign(t, v);
  }
  static double toward(double v) { return v < 0 ? Math.ceil(v) : Math.floor(v); }
  static double maxnm(double a, double b) { return a != a ? b : b != b ? a : Math.max(a, b); }
  static double minnm(double a, double b) { return a != a ? b : b != b ? a : Math.min(a, b); }

  // Two single precision lanes in one long.
  private static float lo(long v) { return Float.intBitsToFloat((int) v); }
  private static float hi(long v) { return Float.intBitsToFloat((int) (v >>> 32)); }
  private static long two(float a, float b) {
    return Float.floatToRawIntBits(a) & 0xffffffffL | (long) Float.floatToRawIntBits(b) << 32;
  }
  static long fadd2(long a, long b) { return two(lo(a) + lo(b), hi(a) + hi(b)); }
  static long fsub2(long a, long b) { return two(lo(a) - lo(b), hi(a) - hi(b)); }
  static long fmul2(long a, long b) { return two(lo(a) * lo(b), hi(a) * hi(b)); }
  static long fdiv2(long a, long b) { return two(lo(a) / lo(b), hi(a) / hi(b)); }
  static long fmla2(long d, long a, long b) { return two(Math.fma(lo(a), lo(b), lo(d)), Math.fma(hi(a), hi(b), hi(d))); }
  static long fmls2(long d, long a, long b) { return two(Math.fma(-lo(a), lo(b), lo(d)), Math.fma(-hi(a), hi(b), hi(d))); }
  static long fmax2(long a, long b) { return two(Math.max(lo(a), lo(b)), Math.max(hi(a), hi(b))); }
  static long fmin2(long a, long b) { return two(Math.min(lo(a), lo(b)), Math.min(hi(a), hi(b))); }
  static long fcvtzs2(long a) { return (int) lo(a) & 0xffffffffL | (long) (int) hi(a) << 32; }
  static long scvtf2(long a) { return two((float) (int) a, (float) (int) (a >>> 32)); }
  static long ucvtf2(long a) { return two((float) (a & 0xffffffffL), (float) (a >>> 32)); }
  static long fcmgt2(long a, long b) { return (lo(a) > lo(b) ? 0xffffffffL : 0) | (hi(a) > hi(b) ? 0xffffffff00000000L : 0); }
  static long fcmge2(long a, long b) { return (lo(a) >= lo(b) ? 0xffffffffL : 0) | (hi(a) >= hi(b) ? 0xffffffff00000000L : 0); }
  static long fcmeq2(long a, long b) { return (lo(a) == lo(b) ? 0xffffffffL : 0) | (hi(a) == hi(b) ? 0xffffffff00000000L : 0); }
  static long fabd2(long a, long b) { return two(Math.abs(lo(a) - lo(b)), Math.abs(hi(a) - hi(b))); }
  static long fmaxnm2(long a, long b) { return two((float) maxnm(lo(a), lo(b)), (float) maxnm(hi(a), hi(b))); }
  static long fminnm2(long a, long b) { return two((float) minnm(lo(a), lo(b)), (float) minnm(hi(a), hi(b))); }
  static long fsqrt2(long a) { return two((float) Math.sqrt(lo(a)), (float) Math.sqrt(hi(a))); }
  static long frecps2(long a, long b) { return two((float) ArmSimd.steps(lo(a), lo(b), false, false), (float) ArmSimd.steps(hi(a), hi(b), false, false)); }
  static long frsqrts2(long a, long b) { return two((float) ArmSimd.steps(lo(a), lo(b), true, false), (float) ArmSimd.steps(hi(a), hi(b), true, false)); }
  static long estimate2(long a, boolean root) { return ArmSimd.estimate(a & 0xffffffffL, root, false) & 0xffffffffL | ArmSimd.estimate(a >>> 32, root, false) << 32; }
  /** To an integer: 0 nearest, ties to even, 1 up, 2 down, 3 toward zero, 4 nearest, ties away from zero. */
  static double round(double a, int mode) {
    return switch (mode) {
      case 0 -> Math.rint(a);
      case 1 -> Math.ceil(a);
      case 2 -> Math.floor(a);
      case 3 -> toward(a);
      default -> away(a);
    };
  }
  static long frint2(long a, int mode) { return two((float) round(lo(a), mode), (float) round(hi(a), mode)); }
  static long fcvts2(long a, int mode) { return (int) round(lo(a), mode) & 0xffffffffL | (long) (int) round(hi(a), mode) << 32; }
  static long fcvtu2(long a, int mode) { return d2uw(round(lo(a), mode)) | d2uw(round(hi(a), mode)) << 32; }
  /** Shift left by the lowest byte of b, or right if that is negative. */
  static long ushl64(long a, long b) {
    int n = (byte) b;
    return n >= 64 || n <= -64 ? 0 : n >= 0 ? a << n : a >>> -n;
  }
  static long sshl64(long a, long b) {
    int n = (byte) b;
    return n >= 64 ? 0 : n >= 0 ? a << n : a >> Math.min(63, -n);
  }
  static long ushl32(long a, long b) { return ushl64(a & 0xffffffffL, b) & 0xffffffffL | ushl64(a >>> 32, b >>> 32) << 32; }
  static long sshl32(long a, long b) { return sshl64((int) a, b) & 0xffffffffL | sshl64(a >> 32, b >>> 32) << 32; }
  static long dup32(long a) { return a << 32 | a & 0xffffffffL; }

  // Integer lanes in one long. h has each lane's top bit set.
  static long add(long a, long b, long h) { return (a & ~h) + (b & ~h) ^ (a ^ b) & h; }
  static long sub(long a, long b, long h) { return (a | h) - (b & ~h) ^ (a ^ ~b) & h; }
  /** All ones in each lane whose top bit is set in m (which has no other bits). bits is the lane width. */
  private static long spread(long m, int bits) { return (m << 1) - (m >>> bits - 1); }
  static long ltu(long a, long b, long h, int bits) {
    return spread((~a & b | (~a | b) & sub(a, b, h)) & h, bits);
  }
  static long lts(long a, long b, long h, int bits) { return ltu(a ^ h, b ^ h, h, bits); }
  static long eq(long a, long b, long h, int bits) {
    long x = a ^ b;
    return spread(~((x & ~h) + ~h | x) & h, bits);
  }
  static long minu(long a, long b, long h, int bits) { long m = ltu(a, b, h, bits); return a & m | b & ~m; }
  static long maxu(long a, long b, long h, int bits) { long m = ltu(a, b, h, bits); return b & m | a & ~m; }
  static long mins(long a, long b, long h, int bits) { long m = lts(a, b, h, bits); return a & m | b & ~m; }
  static long maxs(long a, long b, long h, int bits) { long m = lts(a, b, h, bits); return b & m | a & ~m; }
  /** Arithmetic shift right: m keeps the bits a logical shift leaves, s is each lane's sign bit after it. */
  static long sshr(long a, int n, long m, long s, long h) { long x = a >>> n & m; return sub(x ^ s, s, h); }
  static long mul32(long a, long b) { return a * b & 0xffffffffL | (a >>> 32) * (b >>> 32) << 32; }
  static long mul16(long a, long b) {
    return (a & 0xffff) * (b & 0xffff) & 0xffff | (a >>> 16 & 0xffff) * (b >>> 16 & 0xffff) << 48 >>> 32
        | ((a >>> 32 & 0xffff) * (b >>> 32 & 0xffff) & 0xffff) << 32 | (a >>> 48) * (b >>> 48) << 48;
  }
  /** Widen the low 32 bits to a long of lanes twice as wide. */
  static long widen8(long a) {
    a &= 0xffffffffL;
    a = (a | a << 16) & 0x0000ffff0000ffffL;
    return (a | a << 8) & 0x00ff00ff00ff00ffL;
  }
  static long widen16(long a) { a &= 0xffffffffL; return (a | a << 16) & 0x0000ffff0000ffffL; }
  /** Keep the low half of every lane, packed into 32 bits. */
  static long narrow16(long a) {
    a &= 0x00ff00ff00ff00ffL;
    a = (a | a >>> 8) & 0x0000ffff0000ffffL;
    return (a | a >>> 16) & 0xffffffffL;
  }
  static long narrow32(long a) { return a & 0xffff | a >>> 16 & 0xffff0000L; }

  static long uqadd(long a, long b, long h, int bits) { long sum = add(a, b, h); return sum | ltu(sum, a, h, bits); }
  static long uqsub(long a, long b, long h, int bits) { return sub(a, b, h) & ~ltu(a, b, h, bits); }
  static long abs(long a, long h, int bits) { long m = lts(a, 0, h, bits); return sub(a ^ m, m, h); }
  /** Unsigned shift right with rounding: m keeps the bits a plain shift leaves, one is 1 in every lane. */
  static long urshr(long a, int n, long m, long one) { return (n == 64 ? 0 : a >>> n & m) + (a >>> n - 1 & one); }

  /** The products of the four, two or one lanes in the low 32 bits. */
  static long umull8(long a, long b) { return products(widen8(a), widen8(b)); }
  private static long products(long a, long b) {
    return (a & 0xff) * (b & 0xff) | (a >>> 16 & 0xff) * (b >>> 16 & 0xff) << 16
        | (a >>> 32 & 0xff) * (b >>> 32 & 0xff) << 32 | (a >>> 48) * (b >>> 48) << 48;
  }
  static long umull16(long a, long b) { return (a & 0xffff) * (b & 0xffff) | (a >>> 16 & 0xffff) * (b >>> 16 & 0xffff) << 32; }
  static long umull32(long a, long b) { return (a & 0xffffffffL) * (b & 0xffffffffL); }
  static long smull8(long a, long b) {
    return (byte) a * (byte) b & 0xffffL | ((byte) (a >> 8) * (byte) (b >> 8) & 0xffffL) << 16
        | ((byte) (a >> 16) * (byte) (b >> 16) & 0xffffL) << 32 | (long) ((byte) (a >> 24) * (byte) (b >> 24)) << 48;
  }
  static long smull16(long a, long b) {
    return (short) a * (short) b & 0xffffffffL | (long) ((short) (a >> 16) * (short) (b >> 16)) << 32;
  }
  static long smull32(long a, long b) { return (long) (int) a * (int) b; }

  /** One value from all lanes: 0 adds, 1 and 2 are the signed maximum and minimum, 3 and 4 the unsigned ones. */
  static long across(long lo, long hi, int op, int bits) {
    long h = bits == 8 ? 0x8080808080808080L : bits == 16 ? 0x8000800080008000L : 0x8000000080000000L;
    long all = fold(lo, hi, op, h, bits);
    all = fold(all, all >>> 32, op, h, bits);
    if (bits <= 16) all = fold(all, all >>> 16, op, h, bits);
    if (bits == 8) all = fold(all, all >>> 8, op, h, bits);
    return all & (1L << bits) - 1;
  }
  private static long fold(long a, long b, int op, long h, int bits) {
    return switch (op) {
      case 0 -> add(a, b, h);
      case 1 -> maxs(a, b, h, bits);
      case 2 -> mins(a, b, h, bits);
      case 3 -> maxu(a, b, h, bits);
      default -> minu(a, b, h, bits);
    };
  }

  /** Lanes of a and b in turns, from their low halves or (part 1) their high ones. */
  static long zip(long a, long b, int bits, int part) {
    if (bits == 64) return part == 0 ? a : b;
    if (part == 1) { a >>>= 32; b >>>= 32; }
    if (bits == 8) return widen8(a) | widen8(b) << 8;
    if (bits == 16) return widen16(a) | widen16(b) << 16;
    return a & 0xffffffffL | b << 32;
  }
  /** The even or (part 1) odd lanes of a, then those of b. */
  static long unzip(long a, long b, int bits, int part) {
    if (bits == 64) return part == 0 ? a : b;
    if (part == 1) { a >>>= bits; b >>>= bits; }
    if (bits == 8) return narrow16(a) | narrow16(b) << 32;
    if (bits == 16) return narrow32(a) | narrow32(b) << 32;
    return a & 0xffffffffL | b << 32;
  }
  static long transpose(long a, long b, int bits, int part) {
    long even = bits == 8 ? 0x00ff00ff00ff00ffL : bits == 16 ? 0x0000ffff0000ffffL : 0x00000000ffffffffL;
    return part == 0 ? a & even | (b & even) << bits : a >>> bits & even | b & ~even;
  }
  /** TBL: bytes of a register chosen by index, and 0 for an index past its end. */
  static long table(long index, long lo, long hi) {
    long out = 0;
    for (int at = 0; at < 64; at += 8) {
      int k = (int) (index >>> at) & 255;
      if (k < 16) out |= ((k < 8 ? lo : hi) >>> 8 * (k & 7) & 255) << at;
    }
    return out;
  }
  /** The bytes at one place of every four, for LD4. */
  static long every4th(long a, long b, long c, long d, int shift) {
    return two(a >>> shift) | two(b >>> shift) << 16 | two(c >>> shift) << 32 | two(d >>> shift) << 48;
  }
  private static long two(long x) { return x & 0xff | x >>> 24 & 0xff00; }
  /** Two lanes of each of four registers in turns, for ST4. */
  static long weave4(long a, long b, long c, long d, int shift) {
    return pair(a >>> shift) | pair(b >>> shift) << 8 | pair(c >>> shift) << 16 | pair(d >>> shift) << 24;
  }
  private static long pair(long x) { return x & 0xff | (x & 0xff00) << 24; }
}
