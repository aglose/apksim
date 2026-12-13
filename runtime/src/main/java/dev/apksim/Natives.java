package dev.apksim;

import java.nio.file.Path;

/** Target of rewritten System/Runtime library-loading calls from app code. */
public final class Natives {
  private Natives() {}

  /**
   * The app loaded a SQLite library of its own (androidx.sqlite's bundled driver, SQLCipher...). The flight recorder's
   * checkpoints then do not open the app's databases with the framework's SQLite: POSIX locks are per process, and a
   * second library closing a file would drop the app's library's locks on it.
   */
  public static volatile boolean ownSqlite;

  /** Android's System.mapLibraryName: libNAME.so. The JDK's answers libNAME.dylib on a Mac, which SoLoader then looks for. */
  public static String mapLibraryName(String name) {
    if (name == null) throw new NullPointerException();
    return "lib" + name + ".so";
  }

  /**
   * Paths under /proc that Android has and a Mac does not. /proc/self/stat (an app's process start time: Expo's insights
   * module reads it at Application.onCreate) is a file with this JVM's start time in clock ticks since boot.
   */
  public static String procPath(String path) {
    if (!"/proc/self/stat".equals(path)) return path;
    try {
      java.nio.file.Path f = java.nio.file.Path.of(System.getProperty("apksim.cache", System.getProperty("java.io.tmpdir")), "proc-self-stat");
      long upMs = android.os.SystemClock.elapsedRealtime();
      long startTicks = Math.max(0, (upMs - java.lang.management.ManagementFactory.getRuntimeMXBean().getUptime()) / 10);
      // Written to a temporary file and renamed, as ElfLoader does: another process of this cache may read it meanwhile.
      java.nio.file.Path tmp = f.resolveSibling("proc-self-stat" + Storage.tmpTag());
      java.nio.file.Files.writeString(tmp, ProcStat.line(startTicks));
      java.nio.file.Files.move(tmp, f, java.nio.file.StandardCopyOption.REPLACE_EXISTING, java.nio.file.StandardCopyOption.ATOMIC_MOVE);
      return f.toString();
    } catch (Exception e) {
      return path;
    }
  }

  /** Stands in for ART's java.lang.reflect.Field.accessFlags, which the JDK's Field does not have (see getDeclaredField). */
  public static final class AccessFlagsStub {
    public int accessFlags;
  }

  /**
   * Class.getDeclaredField, except Field.class's "accessFlags": Expo's ReactActivityDelegateWrapper reads it on ART to clear
   * FINAL from ReactActivity.mDelegate before setting it. The JDK sets a final instance field once it is accessible, so the
   * stub lets that code run and fieldSetInt ignores the write.
   */
  public static java.lang.reflect.Field getDeclaredField(Class<?> c, String name) throws NoSuchFieldException {
    if (c == java.lang.reflect.Field.class && "accessFlags".equals(name)) return AccessFlagsStub.class.getDeclaredField("accessFlags");
    return c.getDeclaredField(name);
  }

  /** Field.setInt, except on the accessFlags stub with a Field as target (see getDeclaredField). */
  public static void fieldSetInt(java.lang.reflect.Field f, Object obj, int v) throws IllegalAccessException {
    if (f.getDeclaringClass() == AccessFlagsStub.class && obj instanceof java.lang.reflect.Field) return;
    f.setInt(obj, v);
  }

  public static void loadLibrary(String name) {
    if (name.toLowerCase(java.util.Locale.ROOT).contains("sqlite")) ownSqlite = true;
    ElfLoader.load("lib" + name + ".so");
    Timing.mark("loaded lib" + name + ".so");
  }

  public static void load(String path) {
    if (path.toLowerCase(java.util.Locale.ROOT).contains("sqlite")) ownSqlite = true;
    ElfLoader.load(Path.of(path).getFileName().toString());
  }

  public static void runtimeLoadLibrary(Runtime rt, String name) {
    loadLibrary(name);
  }

  public static void runtimeLoad(Runtime rt, String path) {
    load(path);
  }
}
