package dev.apksim;

/**
 * What {@code ClassLoader.getSystemClassLoader()} answers code of the APK's (the translator sends the call here): on a
 * device a loader of its own, with no path to speak of and the boot class loader above it, which finds the platform's
 * classes and none of the app's. The JVM's holds the app's classes, so an app that took it for a parent that knows
 * nothing of the app (a plugin kept apart from its host) got the opposite. {@link DexLoading} has the platform's classes
 * for a loader that does not lead to the app.
 */
public final class SystemLoader {
  private SystemLoader() {}

  // (A device's path for it is ".", and an app's working folder is "/".)
  private static final ClassLoader LOADER = new dalvik.system.PathClassLoader("/", null);

  public static ClassLoader get() {
    return LOADER;
  }
}
