package dev.apksim.plugin;

/**
 * The test APK has a class of this name too, answering "host": which answer a loader gives says whether it asked its
 * parent first (DexClassLoader, PathClassLoader) or its own files (DelegateLastClassLoader, a loader with no parent).
 */
public final class Which {
  private Which() {}

  public static String who() {
    return "plugin";
  }
}
