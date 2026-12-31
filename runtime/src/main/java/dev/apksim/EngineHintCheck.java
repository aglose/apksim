package dev.apksim;

/** Which failures name the other engine (EngineHint); run by scripts/droidsim-engine-check.py --offline. Exits 1 if one is wrong. */
final class EngineHintCheck {
  private EngineHintCheck() {}

  private static boolean failed;

  private static void check(String what, boolean ok) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    failed |= !ok;
  }

  private static NullPointerException thrownBy(String... classes) {
    NullPointerException e = new NullPointerException();
    e.setStackTrace(java.util.Arrays.stream(classes).map(c -> new StackTraceElement(c, "m", null, 1)).toArray(StackTraceElement[]::new));
    return e;
  }

  private static Throwable refused() {
    SecurityException e = new SecurityException("no permission");
    e.setStackTrace(thrownBy("org.robolectric.shadows.ShadowView").getStackTrace());
    return e;
  }

  public static void main(String[] args) throws java.io.IOException {
    Throwable[] ours = {new NoClassDefFoundError("a/B"), new ClassNotFoundException("a.B"), new NoSuchMethodError("m"),
        new NoSuchFieldError("f"), new AbstractMethodError("m"), new VerifyError("v"), new UnsatisfiedLinkError("libx.so: no f"),
        new RuntimeException("Unable to start activity", new NoSuchMethodError("m")),
        new ExceptionInInitializerError(new NoClassDefFoundError("a/B"))};
    for (Throwable t : ours) check("named after " + t, EngineHint.enginesOwn(t));
    NoClassDefFoundError again = new NoClassDefFoundError("Could not initialize class a.B");
    again.initCause(new ExceptionInInitializerError(new IllegalStateException("the app's")));
    Throwable loop = new RuntimeException("a");
    loop.initCause(new RuntimeException("b", loop));
    // What apksim's own code did wrong, at any depth of an app's wrapping, and the same out of the app.
    NullPointerException shadow = thrownBy("java.util.Objects", "org.robolectric.shadows.ShadowView"), app = thrownBy("java.util.Objects", "dev.apksim.composeapp.Main");
    check("named after a shadow's own mistake", EngineHint.enginesOwn(new RuntimeException("x", shadow)) && EngineHint.enginesOwn(thrownBy("dev.apksim.Host")));
    check("not after an app's, nor what a shadow throws as a device does", !EngineHint.enginesOwn(app) && !EngineHint.enginesOwn(refused()));
    Throwable[] apps = {new IllegalStateException("x"), thrownBy(), new OutOfMemoryError(), again, loop,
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
    java.nio.file.Path root = java.nio.file.Files.createTempDirectory("engine-hint");
    for (String name : new String[] {"work/art.jar", "art/jvm.options"}) {
      java.nio.file.Files.createDirectories(root.resolve(name).getParent());
      java.nio.file.Files.createFile(root.resolve(name));
    }
    System.setProperty("apksim.root", root.toString());
    check("ART where there is one, drawn or not", EngineHint.ART.equals(EngineHint.of(ours[0])));
    check("but not for a library that does not load", EngineHint.of(new UnsatisfiedLinkError("libx.so: no f")) == null);
    EngineHint.silence();
    check("nothing once silenced", EngineHint.of(ours[0]) == null);
    for (String name : new String[] {"work/art.jar", "art/jvm.options", "work", "art", ""}) java.nio.file.Files.delete(root.resolve(name));
    System.exit(failed ? 1 : 0);
  }
}
