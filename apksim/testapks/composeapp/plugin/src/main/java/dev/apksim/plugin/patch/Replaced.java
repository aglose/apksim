package dev.apksim.plugin.patch;

/** A hot fix: the test APK has this class too, answering "host", and a file put first on the path replaces it. */
public final class Replaced {
  private Replaced() {}

  public static String who() {
    return "plugin";
  }
}
