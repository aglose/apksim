package dev.apksim.art;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Set;

/**
 * OpenGL ES on the GPU, for the contexts of {@link SoftwareEgl}, which keeps EGL itself: handles, windows, pacing and what a
 * swap presents. The implementation is ANGLE on Metal (art/ffm/Angle.java, which needs the foreign function API).
 * Without the library, or with {@code --renderer software}, a context is {@link SoftwareTriangles}.
 */
abstract class Gles {
  /** What a SurfaceTexture or an EGLImage needs of a context, on the GPU or not. */
  interface Target {
    /** Binds an external texture, with these pixels when there are any. */
    boolean external(int id, Textures.Frame frame);
    void deleteTexture(int id);
    /** Gives the texture that is bound to a target an EGLImage's pixels. */
    boolean image(int target, Textures.Frame frame);
  }

  abstract static class Context implements Target {
    /** Makes it the calling thread's context. False if the library refuses. */
    abstract boolean bind(SoftwareEgl.Surface draw, SoftwareEgl.Surface read);
    abstract void unbind();
    /** A call with Java's arguments. {@link Platform#MISSING} for a name it does not have. */
    abstract Object gl(String name, Object[] a);
    /** A call with the arguments in an ARM64 processor's registers and on its stack. */
    abstract long gl(String name, ArmCpu cpu, ArmMemory mem, ArmLibc libc);
    /** An error for glGetError that was found outside the library. */
    abstract void error(int code);
    /** Copies the surface into its pixels, top row first. False when the device is lost. */
    abstract boolean read(SoftwareEgl.Surface s);
    abstract void release();
  }

  // The first probe also makes a context current. Check before initializing ANGLE.
  // The core still builds on Java 17, which has no virtual threads.
  private static final java.lang.reflect.Method IS_VIRTUAL = virtualMethod();
  private static java.lang.reflect.Method virtualMethod() {
    try { return Thread.class.getMethod("isVirtual"); }
    catch (NoSuchMethodException older) { return null; }
  }

  static boolean canBind() {
    try { return IS_VIRTUAL == null || !(boolean) IS_VIRTUAL.invoke(Thread.currentThread()); }
    catch (ReflectiveOperationException unavailable) { return false; }
  }

  abstract Context context(Context share);
  /** Frees a surface's buffers on the GPU. A context that has them current keeps them until it is unbound. */
  abstract void release(SoftwareEgl.Surface s);
  abstract String name();

  // Read without the lock: the first context may hold it for as long as Metal's compiler takes.
  private static volatile Gles found;
  private static volatile boolean looked;
  private static volatile String report;

  /** The GPU's OpenGL ES, or null. The first context looks for it. */
  static Gles get() {
    if (Gpu.chosen() == Gpu.Renderer.SOFTWARE || !canBind()) return null;
    if (looked) return found;
    synchronized (Gles.class) {
      if (looked) return found;
      long start = System.nanoTime();
      report = "gles=initializing";
      try {
        found = opened = (Gles) Class.forName("dev.apksim.art.Angle").getDeclaredConstructor().newInstance();
        report = "gles=metal glesDevice=" + found.name().replace(' ', '_');
        System.err.println("[apksim] art: OpenGL ES on " + found.name() + ", ready in " + (System.nanoTime() - start) / 1_000_000 + " ms");
      } catch (ReflectiveOperationException | LinkageError e) {
        Throwable cause = e instanceof java.lang.reflect.InvocationTargetException && e.getCause() != null ? e.getCause() : e;
        String why = cause instanceof ClassNotFoundException ? "built without a JDK 22 or newer" : String.valueOf(cause.getMessage());
        report = "gles=software glesReason=" + why.replace(' ', '_');
        System.err.println("[apksim] art: OpenGL ES in software: " + why);
      }
      looked = true;
      return found;
    }
  }

  private static volatile Gles opened; // also after a failure: what it made still has to be freed
  static Gles opened() { return opened; }

  /** New contexts use software. Existing contexts keep their backend until their own swap fails. */
  static synchronized void failed(String reason) {
    if (found == null) return;
    System.err.println("[apksim] art: OpenGL ES on the GPU failed, new contexts are in software: " + reason);
    found = null;
    report = "gles=software glesReason=" + reason.replace(' ', '_');
  }

  private static final class Table {
    static final Set<String> NAMES = new java.util.HashSet<>();
    static { for (String line : table()) NAMES.add(line.substring(0, line.indexOf(' '))); }
  }

  /** Whether an address can be given out for a function that software contexts lack. Does not open the library. */
  static boolean offers(String name) {
    return Gpu.chosen() != Gpu.Renderer.SOFTWARE && Table.NAMES.contains(name) && (looked ? found != null : library() != null);
  }

  /** gles.txt without its comments. */
  static java.util.List<String> table() {
    try (var in = Gles.class.getResourceAsStream("gles.txt")) {
      return new String(in.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8).lines().filter(l -> !l.startsWith("#")).toList();
    } catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
  }

  static String status() {
    String status = report;
    if (status != null) return status;
    return Gpu.chosen() == Gpu.Renderer.SOFTWARE ? "gles=software" : "gles=auto";
  }

  /** The folder with ANGLE's two libraries, or null: the places that scripts/gles.sh and dev.apksim.gl.Gl look in. */
  static Path library() {
    String explicit = System.getProperty("apksim.gles.dir"), runtime = System.getProperty("apksim.runtime"),
        installed = System.getProperty("apksim.gles.installed"), sdk = System.getProperty("apksim.gles.sdk");
    for (String d : new String[]{explicit, runtime == null ? null : runtime + "/gles", installed,
        sdk == null || sdk.isEmpty() ? null : sdk + "/emulator/lib64/gles_angle",
        System.getProperty("user.home") + "/Library/Android/sdk/emulator/lib64/gles_angle"}) {
      if (d == null || d.isEmpty()) continue;
      Path p = Path.of(d);
      if (Files.isReadable(p.resolve("libEGL.dylib")) && Files.isReadable(p.resolve("libGLESv2.dylib"))) return p;
    }
    return null;
  }
}
