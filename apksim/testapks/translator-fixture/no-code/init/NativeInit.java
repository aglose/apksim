package fixture;

/**
 * Native static initializers and a native constructor, as MT Manager's protector leaves them (Patch.java makes them so):
 * libinitfixture.so (testapks/loader-fixture/initfixture.c) has their code. DexLoadingTest runs it.
 */
public final class NativeInit {
  /** Its initializer is registered by JNI_OnLoad. */
  static final class Registered {
    static int ran;
    static { ran = Integer.parseInt("-1"); }
  }

  /** Its initializer is exported by the library under its JNI name. */
  static final class Exported {
    static int ran;
    static { ran = Integer.parseInt("-1"); }
  }

  interface Face { Object HELD = new Object(); }

  static final class Made {
    int made;
    Made(int n) { made = Integer.parseInt("-1"); }
  }

  public static String run() {
    System.loadLibrary("initfixture");
    return Registered.ran + " " + Exported.ran + " " + Face.HELD + " " + new Made(7).made;
  }
}
