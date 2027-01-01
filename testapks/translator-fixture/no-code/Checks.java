package fixture;

/**
 * Methods without code, which Patch.java makes of these as the build's command says: HotSpot, which loads translated
 * classes unverified, ran what lies in memory for them and ended the process.
 */
public final class Checks {
  static final class NativeInit { static Object held = new Object(); }
  interface NativeFace { Object HELD = new Object(); }
  static final class NativeNew { final int made; NativeNew(int n) { made = n; } }
  static final class AbstractInit { static Object held = new Object(); }
  static final class Unmarked { static int odd() { return 1; } }
  static final class FallsOff { static void odd() {} }
  static final class JumpsOff { static void odd() {} }

  interface Case { Object run(); }

  private static String check(String name, Class<?> error, boolean named, Case c) {
    try {
      return name + ": " + c.run() + "\n";
    } catch (Throwable e) {
      boolean right = e.getClass() == error && (!named || String.valueOf(e.getMessage()).contains(name + ";"));
      return right ? "" : name + ": " + e + ", not " + error.getName() + "\n";
    }
  }

  public static String run() {
    StringBuilder out = new StringBuilder();
    // No library has the native ones.
    out.append(check("NativeInit", UnsatisfiedLinkError.class, false, () -> NativeInit.held));
    out.append(check("NativeInit", NoClassDefFoundError.class, false, () -> NativeInit.held));
    out.append(check("NativeFace", UnsatisfiedLinkError.class, false, () -> NativeFace.HELD));
    out.append(check("NativeNew", UnsatisfiedLinkError.class, false, () -> new NativeNew(3)));
    out.append(check("AbstractInit", AbstractMethodError.class, true, () -> AbstractInit.held));
    // Often enough to be compiled.
    for (int i = 0; i < 20000 && out.length() == 0; i++) {
      out.append(check("Unmarked", AbstractMethodError.class, true, () -> Unmarked.odd()));
      out.append(check("FallsOff", VerifyError.class, true, () -> { FallsOff.odd(); return "returned"; }));
      out.append(check("JumpsOff", VerifyError.class, true, () -> { JumpsOff.odd(); return "returned"; }));
    }
    // Over the JVM's size limit, so split: the build writes these two. Each has to run once, not again from its start.
    int[] calls = new int[1];
    out.append(check("LongFallsOff", VerifyError.class, true, () -> { LongFallsOff.odd(calls); return "returned"; }));
    out.append(check("LongJumpsOff", VerifyError.class, true, () -> { LongJumpsOff.odd(calls); return "returned"; }));
    if (calls[0] != 2 * LongFallsOff.CALLS) out.append("split methods: " + calls[0] + " calls\n");
    return out.toString();
  }
}
