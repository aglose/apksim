package dev.apksim;

/** Which failures name the other engine (EngineHint); run by scripts/droidsim-engine-check.py --offline. Exits 1 if one is wrong. */
final class EngineHintCheck {
  private EngineHintCheck() {}

  private static boolean failed;

  private static void check(String what, boolean ok) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    failed |= !ok;
  }

  public static void main(String[] args) {
    Throwable[] ours = {new NoClassDefFoundError("a/B"), new ClassNotFoundException("a.B"), new NoSuchMethodError("m"),
        new NoSuchFieldError("f"), new AbstractMethodError("m"), new VerifyError("v"), new UnsatisfiedLinkError("libx.so: no f"),
        new RuntimeException("Unable to start activity", new NoSuchMethodError("m")),
        new ExceptionInInitializerError(new NoClassDefFoundError("a/B"))};
    for (Throwable t : ours) check("named after " + t, EngineHint.enginesOwn(t));
    NoClassDefFoundError again = new NoClassDefFoundError("Could not initialize class a.B");
    again.initCause(new ExceptionInInitializerError(new IllegalStateException("the app's")));
    Throwable loop = new RuntimeException("a");
    loop.initCause(new RuntimeException("b", loop));
    Throwable[] apps = {new IllegalStateException("x"), new NullPointerException(), new OutOfMemoryError(), again, loop,
        new ExceptionInInitializerError(new IllegalStateException("the app's")), new NoSuchMethodException("reflection"),
        new RuntimeException("x", new UnsatisfiedLinkError("lib/x86_64/liba.so is not in the APK, which has it for arm64-v8a"
            + ElfLoader.OTHER_ABI + "x86_64 native code"))};
    for (Throwable t : apps) check("not named after " + t.getClass().getName() + ": " + t.getMessage(), !EngineHint.enginesOwn(t));
    check("nothing without a failure", EngineHint.of(null) == null);
    System.setProperty("os.name", "Mac OS X");
    check("the line", EngineHint.LINE.equals(EngineHint.of(ours[0])) && EngineHint.LINE.contains("--engine droidsim"));
    System.setProperty("os.name", "Linux");
    System.setProperty("os.arch", "aarch64");
    check("not on Linux arm64, where droidsim does not run", EngineHint.of(ours[0]) == null);
    System.setProperty("os.arch", "amd64");
    check("on Linux x86_64", EngineHint.of(ours[0]) != null);
    EngineHint.firstFrame();
    check("not once the app has drawn", EngineHint.of(ours[0]) == null);
    System.exit(failed ? 1 : 0);
  }
}
