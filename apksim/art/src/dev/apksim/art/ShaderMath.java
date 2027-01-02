package dev.apksim.art;

import java.util.HashMap;
import java.util.Map;

/**
 * AGSL's arithmetic on one channel. Compiled programs call these methods by name, or use the JVM instruction where one
 * does the same. Booleans are 1 and 0.
 */
final class ShaderMath {
  interface Two { float of(float a, float b); }
  interface One { float of(float a); }

  /** An operation: its method here, or an instruction, and how to work it out while compiling. */
  record Kernel(String name, int instruction, One one, Two two) {}

  private ShaderMath() {}

  private static Kernel two(String name, int instruction, Two f) { return new Kernel(name, instruction, null, f); }
  private static final Map<String, Kernel> ONES = new HashMap<>();
  private static Kernel one(String name, One f) {
    Kernel k = new Kernel(name, 0, f, null);
    ONES.put(name, k);
    return k;
  }

  static final Kernel ADD = two("add", 0x62, (a, b) -> a + b), SUB = two("sub", 0x66, (a, b) -> a - b),
      MUL = two("mul", 0x6a, (a, b) -> a * b), DIV = two("div", 0x6e, (a, b) -> a / b),
      AND = two("and", 0x6a, (a, b) -> a * b),
      IDIV = two("idiv", 0, ShaderMath::idiv), IMOD = two("imod", 0, ShaderMath::imod),
      MIN = two("min", 0, ShaderMath::min), MAX = two("max", 0, ShaderMath::max), POW = two("pow", 0, ShaderMath::pow),
      ATAN2 = two("atan2", 0, ShaderMath::atan2), LT = two("lt", 0, ShaderMath::lt), LE = two("le", 0, ShaderMath::le),
      EQ = two("eq", 0, ShaderMath::eq), NE = two("ne", 0, ShaderMath::ne), STEP = two("step", 0, ShaderMath::step),
      BITS_AND = two("bitsAnd", 0, ShaderMath::bitsAnd), BITS_OR = two("bitsOr", 0, ShaderMath::bitsOr),
      BITS_XOR = two("bitsXor", 0, ShaderMath::bitsXor), LEFT = two("left", 0, ShaderMath::left),
      RIGHT = two("right", 0, ShaderMath::right);

  static final Kernel NOT = one("not", ShaderMath::not), TRUE = one("truth", ShaderMath::truth),
      LINEAR = one("linear", ShaderMath::linear), ENCODED = one("encoded", ShaderMath::encoded),
      FLOOR = one("floor", ShaderMath::floor), TRUNC = one("trunc", ShaderMath::trunc),
      SQRT = one("sqrt", ShaderMath::sqrt), ABS = one("abs", ShaderMath::abs);
  static {
    one("ceil", ShaderMath::ceil);
    one("round", ShaderMath::round);
    one("sin", ShaderMath::sin);
    one("cos", ShaderMath::cos);
    one("tan", ShaderMath::tan);
    one("asin", ShaderMath::asin);
    one("acos", ShaderMath::acos);
    one("atan", ShaderMath::atan);
    one("exp", ShaderMath::exp);
    one("exp2", ShaderMath::exp2);
    one("log", ShaderMath::log);
    one("log2", ShaderMath::log2);
    one("inversesqrt", ShaderMath::inversesqrt);
    one("sign", ShaderMath::sign);
  }

  /** The built-in function of one argument with this name, or null. */
  static Kernel named(String function) {
    switch (function) {
      case "roundEven": return ONES.get("round");
      case "not", "truth", "linear", "encoded": return null; // ours, not the language's
      default: return ONES.get(function);
    }
  }

  static float idiv(float a, float b) { return b == 0 ? 0 : (int) a / (int) b; }
  static float imod(float a, float b) { return b == 0 ? 0 : (int) a % (int) b; }
  static float min(float a, float b) { return b < a ? b : a; }
  static float max(float a, float b) { return a < b ? b : a; }
  static float pow(float a, float b) { return (float) Math.pow(a, b); }
  static float atan2(float a, float b) { return (float) Math.atan2(a, b); }
  static float lt(float a, float b) { return a < b ? 1f : 0f; }
  static float le(float a, float b) { return a <= b ? 1f : 0f; }
  static float eq(float a, float b) { return a == b ? 1f : 0f; }
  static float ne(float a, float b) { return a != b ? 1f : 0f; }
  static float step(float a, float b) { return b < a ? 0f : 1f; }
  static float bitsAnd(float a, float b) { return (int) a & (int) b; }
  static float bitsOr(float a, float b) { return (int) a | (int) b; }
  static float bitsXor(float a, float b) { return (int) a ^ (int) b; }
  static float left(float a, float b) { return (int) a << (int) b; }
  static float right(float a, float b) { return (int) a >> (int) b; }

  static float not(float a) { return a == 0 ? 1f : 0f; }
  static float truth(float a) { return a == 0 ? 0f : 1f; }

  // Floats of 2^23 and more are whole already. The JVM's own floor is many times slower at the engine's compiler tier.
  private static final float WHOLE = 8388608;
  static float trunc(float a) { return a > -WHOLE && a < WHOLE ? (int) a : a; }
  static float floor(float a) {
    if (!(a > -WHOLE && a < WHOLE)) return a;
    float t = (int) a;
    return t > a ? t - 1 : t;
  }
  static float ceil(float a) { return -floor(-a); }
  static float round(float a) { return (float) Math.rint(a); }

  static float sqrt(float a) { return (float) Math.sqrt(a); }
  static float inversesqrt(float a) { return (float) (1 / Math.sqrt(a)); }
  static float abs(float a) { return Math.abs(a); }
  static float sign(float a) { return a > 0 ? 1f : a < 0 ? -1f : a; }
  static float sin(float a) { return wave(a, 0); }
  static float cos(float a) { return wave(a, 1); }

  /** The sine of {@code a} plus quarter turns, to a float's precision: Taylor's series around the nearest quarter. */
  private static float wave(double a, int quarters) {
    if (!(a > -1e8 && a < 1e8)) return (float) (quarters == 0 ? Math.sin(a) : Math.cos(a));
    int k = (int) (a * (2 / Math.PI) + (a < 0 ? -.5 : .5));
    double x = a - k * (Math.PI / 2), s = x * x;
    k += quarters;
    double v = (k & 1) == 0
        ? x + x * s * (-1 / 6. + s * (1 / 120. + s * (-1 / 5040. + s * (1 / 362880. - s * (1 / 39916800.)))))
        : 1 + s * (-1 / 2. + s * (1 / 24. + s * (-1 / 720. + s * (1 / 40320. + s * (-1 / 3628800. + s * (1 / 479001600.))))));
    return (float) ((k & 2) == 0 ? v : -v);
  }
  static float tan(float a) { return (float) Math.tan(a); }
  static float asin(float a) { return (float) Math.asin(a); }
  static float acos(float a) { return (float) Math.acos(a); }
  static float atan(float a) { return (float) Math.atan(a); }
  static float exp(float a) { return (float) Math.exp(a); }
  static float exp2(float a) { return (float) Math.pow(2, a); }
  static float log(float a) { return (float) Math.log(a); }
  static float log2(float a) { return (float) (Math.log(a) / Math.log(2)); }
  static float linear(float a) { return (float) Tones.decode(a); }
  static float encoded(float a) { return (float) Tones.encode(a); }

  // ---- called by compiled programs ----

  /** One channel of a packed color. */
  static float channel(int argb, int shift) { return (argb >>> shift & 255) * (1 / 255f); }

  private static final int MAX_LOOP = 1 << 20;
  static void turn(int count) { if (count > MAX_LOOP) endless(); }
  private static void endless() { throw new UnsupportedOperationException("AGSL loop without end"); }
}
