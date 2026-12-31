package dev.apksim.art;

import java.math.BigInteger;
import java.util.function.DoubleBinaryOperator;
import java.util.function.DoubleUnaryOperator;

/** libm. A float function computes in double and rounds once. */
final class ArmMath {
  private ArmMath() {}

  private static double arg(ArmCpu cpu, int n, boolean single) {
    return single ? Float.intBitsToFloat((int) cpu.v[n]) : Double.longBitsToDouble(cpu.v[n]);
  }

  static long result(ArmCpu cpu, double value, boolean single) {
    cpu.v[0] = single ? Integer.toUnsignedLong(Float.floatToRawIntBits((float) value)) : Double.doubleToRawLongBits(value);
    cpu.hi[0] = 0;
    return cpu.x[0];
  }

  private static ArmImport one(boolean single, DoubleUnaryOperator f) {
    return (cpu, s) -> result(cpu, f.applyAsDouble(arg(cpu, 0, single)), single);
  }
  private static ArmImport two(boolean single, DoubleBinaryOperator f) {
    return (cpu, s) -> result(cpu, f.applyAsDouble(arg(cpu, 0, single), arg(cpu, 1, single)), single);
  }

  private static double asinh(double a) {
    double x = Math.abs(a);
    // Avoid x*x overflow for large inputs and cancellation near zero.
    return Math.copySign(x > 0x1p28 ? Math.log(x) + Math.log(2) : Math.log1p(x + x * x / (1 + Math.hypot(x, 1))), a);
  }
  private static double acosh(double a) {
    return a > 0x1p28 ? Math.log(a) + Math.log(2) : Math.log1p(a - 1 + Math.sqrt((a - 1) * (a + 1)));
  }
  private static double log2(double a) {
    if (!(a > 0) || Double.isInfinite(a)) return Math.log(a);
    int exp = Math.getExponent(a);
    if (exp < -1022) { exp = Math.getExponent(a * 0x1p60) - 60; }
    double m = Math.scalb(a, -exp); // exact powers of two stay exact
    if (m > 1.5) { m /= 2; exp++; }
    return exp + Math.log(m) / Math.log(2);
  }
  private static double exp2(double a) {
    return a == Math.rint(a) && Math.abs(a) < 2000 ? Math.scalb(1.0, (int) a) : Math.pow(2, a);
  }

  // The error function by its series, and by a continued fraction in the tail.
  private static double erfc(double x) {
    if (Double.isNaN(x)) return x;
    if (x < 0.5) return 1 - erf(x);
    if (x > 27.5) return 0;
    if (x < 2) return 1 - erf(x);
    double f = 0;
    for (int k = 200; k > 0; k--) f = k / 2.0 / (x + f);
    return Math.exp(-x * x) / Math.sqrt(Math.PI) / (x + f);
  }
  private static double erf(double x) {
    if (Double.isNaN(x)) return x;
    if (Math.abs(x) >= 2) return x < 0 ? erfc(-x) - 1 : 1 - erfc(x);
    double sum = x, term = x;
    for (int n = 1; n < 100; n++) {
      term *= -x * x / n;
      double next = sum + term / (2 * n + 1);
      if (next == sum) break;
      sum = next;
    }
    return 2 / Math.sqrt(Math.PI) * sum;
  }

  /** Bessel function of the first kind, order one. */
  private static double j1(double x) {
    double a = Math.abs(x);
    if (a < 12) {
      double term = x / 2, sum = term;
      for (int k = 1; k < 100; k++) {
        term *= -x * x / 4 / (k * (k + 1.0));
        sum += term;
      }
      return sum;
    }
    // Hankel's asymptotic expansion
    double p = 0, q = 0, t = 1;
    for (int k = 0; k < 12; k++) {
      switch (k & 3) {
        case 0 -> p += t;
        case 1 -> q += t;
        case 2 -> p -= t;
        default -> q -= t;
      }
      t *= (4 - (2 * k + 1.0) * (2 * k + 1)) / ((k + 1) * 8 * a);
    }
    double chi = a - 0.75 * Math.PI, r = Math.sqrt(2 / (Math.PI * a)) * (p * Math.cos(chi) - q * Math.sin(chi));
    return x < 0 ? -r : r;
  }

  // AArch64 long double is binary128 in Q0. Keep all 113 bits, even for inputs near a long boundary.
  private static final long FRACTION = (1L << 48) - 1, QUIET = 1L << 47;

  private static BigInteger significand(long high, long low, boolean normal) {
    long top = high & FRACTION;
    if (normal) top |= 1L << 48;
    return BigInteger.valueOf(top).shiftLeft(64).add(BigInteger.valueOf(low >>> 1).shiftLeft(1))
        .add(BigInteger.valueOf(low & 1));
  }

  private static long roundQuad(long high, long low) {
    int exponent = (int) (high >>> 48 & 0x7fff) - 16383;
    if (exponent < -1) return 0;
    if (exponent > 63) return Long.MAX_VALUE; // bionic's out-of-range result, including NaN
    BigInteger twice = significand(high, low, true).shiftRight(111 - exponent);
    BigInteger rounded = twice.add(BigInteger.ONE).shiftRight(1); // ties away from zero
    if (high < 0) rounded = rounded.negate();
    return rounded.bitLength() <= 63 ? rounded.longValue() : Long.MAX_VALUE;
  }

  private static long sqrtQuad(ArmCpu cpu) {
    long high = cpu.hi[0], low = cpu.v[0];
    int exponent = (int) (high >>> 48 & 0x7fff);
    if (exponent == 0x7fff && ((high & FRACTION) | low) != 0) {
      if ((high & QUIET) == 0) cpu.fpsr |= 1; // invalid for a signaling NaN
      cpu.hi[0] |= QUIET;
    } else if (((high & Long.MAX_VALUE) | low) == 0) {
      return cpu.x[0]; // preserve signed zero
    } else if (high < 0) {
      cpu.fpsr |= 1;
      cpu.hi[0] = 0x7fff800000000000L;
      cpu.v[0] = 0;
    } else if (exponent != 0x7fff) { // +infinity stays unchanged
      BigInteger m = significand(high, low, exponent != 0);
      int shift = 113 - m.bitLength(); // normalize subnormals
      int e = Math.max(1, exponent) - 16383 - shift;
      // Scale the radicand so its root has 113 bits. For integer n = r*r + rem,
      // sqrt(n) exceeds r + 1/2 exactly when rem > r. A tie is impossible.
      BigInteger[] parts = m.shiftLeft(shift + 112 + (e & 1)).sqrtAndRemainder();
      BigInteger root = parts[0];
      if (parts[1].signum() != 0) {
        cpu.fpsr |= 16;
        if (cpu.rounding() == 1 || cpu.rounding() == 0 && parts[1].compareTo(root) > 0)
          root = root.add(BigInteger.ONE);
      }
      int biased = (e >> 1) + 16383;
      if (root.bitLength() > 113) { root = root.shiftRight(1); biased++; }
      cpu.hi[0] = (long) biased << 48 | root.shiftRight(64).longValue() & FRACTION;
      cpu.v[0] = root.longValue();
    }
    return cpu.x[0];
  }

  static ArmImport bind(String name) {
    boolean single = name.endsWith("f") && !name.equals("modf") && !name.equals("erf");
    String base = single ? name.substring(0, name.length() - 1) : name;
    if (base.equals("tgamma") || base.equals("lgamma") || base.equals("lgamma_r"))
      return switch (base) {
        case "tgamma" -> one(single, a -> a <= 0 && a == Math.floor(a) ? Double.NaN : a < 0.5
            ? Math.PI / (Math.sin(Math.PI * a) * Math.exp(lgamma(1 - a))) : a == Math.rint(a) && a < 171 ? factorial(a - 1) : Math.exp(lgamma(a)));
        case "lgamma" -> one(single, ArmMath::lgamma);
        default -> (cpu, s) -> {
          double a = arg(cpu, 0, single);
          cpu.mem.write(cpu.x[0], 4, a < 0 && (Math.floor(a) % 2) != 0 ? -1 : 1);
          return result(cpu, lgamma(a), single);
        };
      };
    return switch (base) {
      case "sqrt" -> one(single, Math::sqrt);
      case "sqrtl" -> (cpu, s) -> sqrtQuad(cpu);
      case "lroundl", "llroundl" -> (cpu, s) -> roundQuad(cpu.hi[0], cpu.v[0]);
      case "cbrt" -> one(single, Math::cbrt);
      case "exp" -> one(single, Math::exp);
      case "exp2" -> one(single, ArmMath::exp2);
      case "expm1" -> one(single, Math::expm1);
      case "log" -> one(single, Math::log);
      case "log2" -> one(single, ArmMath::log2);
      case "log10" -> one(single, Math::log10);
      case "log1p" -> one(single, Math::log1p);
      case "sin" -> one(single, Math::sin);
      case "cos" -> one(single, Math::cos);
      case "tan" -> one(single, Math::tan);
      case "asin" -> one(single, Math::asin);
      case "acos" -> one(single, Math::acos);
      case "atan" -> one(single, Math::atan);
      case "sinh" -> one(single, Math::sinh);
      case "cosh" -> one(single, Math::cosh);
      case "tanh" -> one(single, Math::tanh);
      case "asinh" -> one(single, ArmMath::asinh);
      case "acosh" -> one(single, ArmMath::acosh);
      case "atanh" -> one(single, a -> 0.5 * (Math.log1p(a) - Math.log1p(-a)));
      case "erf" -> one(single, ArmMath::erf);
      case "erfc" -> one(single, ArmMath::erfc);
      case "j1" -> one(single, ArmMath::j1);
      case "fabs" -> one(single, Math::abs);
      case "floor" -> one(single, Math::floor);
      case "ceil" -> one(single, Math::ceil);
      case "trunc" -> one(single, ArmOps::toward);
      case "round" -> one(single, ArmOps::away);
      case "rint", "nearbyint" -> (cpu, s) -> result(cpu, cpu.round(arg(cpu, 0, single), base.equals("rint")), single);
      case "logb" -> one(single, a -> a == 0 ? Double.NEGATIVE_INFINITY : Double.isInfinite(a) ? Double.POSITIVE_INFINITY : (double) exponent(a));
      case "pow" -> two(single, (a, b) -> a == 1 || b == 0 || Math.abs(a) == 1 && Double.isInfinite(b) ? 1 : Math.pow(a, b));
      case "fmod" -> two(single, (a, b) -> a % b);
      case "remainder" -> two(single, Math::IEEEremainder);
      case "atan2" -> two(single, Math::atan2);
      case "hypot" -> two(single, Math::hypot);
      case "fmax" -> two(single, ArmOps::maxnm);
      case "fmin" -> two(single, ArmOps::minnm);
      case "fdim" -> two(single, (a, b) -> a > b ? a - b : a <= b ? 0 : Double.NaN);
      case "copysign" -> two(single, Math::copySign);
      case "nextafter" -> single ? (cpu, s) -> result(cpu, Math.nextAfter((float) arg(cpu, 0, true), arg(cpu, 1, true)), true)
          : two(false, Math::nextAfter);
      case "fma" -> (cpu, s) -> result(cpu, single ? Math.fma((float) arg(cpu, 0, true), (float) arg(cpu, 1, true), (float) arg(cpu, 2, true))
          : Math.fma(arg(cpu, 0, false), arg(cpu, 1, false), arg(cpu, 2, false)), single);
      case "nan" -> (cpu, s) -> result(cpu, Double.NaN, single);
      case "ldexp", "scalbn" -> (cpu, s) -> result(cpu, single ? Math.scalb((float) arg(cpu, 0, true), (int) cpu.x[0])
          : Math.scalb(arg(cpu, 0, false), (int) cpu.x[0]), single);
      case "scalbln" -> (cpu, s) -> result(cpu, Math.scalb(arg(cpu, 0, single), (int) Math.max(-9999, Math.min(9999, cpu.x[0]))), single);
      case "ilogb" -> (cpu, s) -> {
        double a = arg(cpu, 0, single);
        return a == 0 ? -Integer.MAX_VALUE : Double.isNaN(a) || Double.isInfinite(a) ? Integer.MAX_VALUE : exponent(a);
      };
      case "frexp" -> (cpu, s) -> {
        double a = arg(cpu, 0, single);
        boolean plain = a == 0 || Double.isNaN(a) || Double.isInfinite(a);
        int exp = plain ? 0 : exponent(a) + 1;
        cpu.mem.write(cpu.x[0], 4, exp);
        return result(cpu, plain ? a : Math.scalb(a, -exp), single);
      };
      case "modf" -> (cpu, s) -> {
        double a = arg(cpu, 0, single), whole = ArmOps.toward(a);
        cpu.mem.write(cpu.x[0], single ? 4 : 8, single ? Float.floatToRawIntBits((float) whole) : Double.doubleToRawLongBits(whole));
        return result(cpu, Double.isInfinite(a) ? Math.copySign(0, a) : Math.copySign(a - whole, a), single);
      };
      case "sincos" -> (cpu, s) -> {
        double a = arg(cpu, 0, single), sin = Math.sin(a), cos = Math.cos(a);
        cpu.mem.write(cpu.x[0], single ? 4 : 8, single ? Float.floatToRawIntBits((float) sin) : Double.doubleToRawLongBits(sin));
        cpu.mem.write(cpu.x[1], single ? 4 : 8, single ? Float.floatToRawIntBits((float) cos) : Double.doubleToRawLongBits(cos));
        return cpu.x[0];
      };
      case "lrint", "llrint" -> (cpu, s) -> (long) cpu.round(arg(cpu, 0, single), true);
      case "lround", "llround" -> (cpu, s) -> (long) ArmOps.away(arg(cpu, 0, single));
      case "fegetround" -> (cpu, s) -> cpu.rounding();
      case "fesetround" -> (cpu, s) -> {
        int mode = (int) cpu.x[0];
        if ((mode & ~3) != 0) return -1;
        cpu.fpcr = cpu.fpcr & ~(3 << 22) | mode << 22;
        return 0;
      };
      case "feclearexcept" -> (cpu, s) -> { cpu.fpsr &= ~((int) cpu.x[0] & 31); return 0; };
      case "fetestexcept" -> (cpu, s) -> cpu.fpsr & (int) cpu.x[0] & 31;
      case "fegetenv", "feholdexcept" -> (cpu, s) -> {
        cpu.mem.write(cpu.x[0], 4, cpu.fpcr);
        cpu.mem.write(cpu.x[0] + 4, 4, cpu.fpsr);
        if (base.equals("feholdexcept")) { cpu.fpcr &= ~(31 << 8); cpu.fpsr &= ~31; }
        return 0;
      };
      case "fesetenv" -> (cpu, s) -> {
        cpu.fpcr = (int) cpu.mem.read(cpu.x[0], 4);
        cpu.fpsr = (int) cpu.mem.read(cpu.x[0] + 4, 4);
        return 0;
      };
      default -> null;
    };
  }

  private static int exponent(double a) {
    int exp = Math.getExponent(a);
    return exp < -1022 ? Math.getExponent(a * 0x1p60) - 60 : exp;
  }

  private static double factorial(double n) {
    double r = 1;
    for (int k = 2; k <= n; k++) r *= k;
    return r;
  }

  private static double lgamma(double x) { // Lanczos, g = 7
    if (x <= 0 && x == Math.floor(x)) return Double.POSITIVE_INFINITY;
    if (x < 0.5) return Math.log(Math.PI / Math.abs(Math.sin(Math.PI * x))) - lgamma(1 - x);
    double[] c = {0.99999999999980993, 676.5203681218851, -1259.1392167224028, 771.32342877765313, -176.61502916214059,
        12.507343278686905, -0.13857109526572012, 9.9843695780195716e-6, 1.5056327351493116e-7};
    x -= 1;
    double a = c[0], t = x + 7.5;
    for (int i = 1; i < 9; i++) a += c[i] / (x + i);
    return 0.5 * Math.log(2 * Math.PI) + (x + 0.5) * Math.log(t) - t + Math.log(a);
  }
}
