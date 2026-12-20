package dev.apksim.plugin.patch;

/** The test APK has this class too, answering "host", and a file put last on the path does not replace it. */
public final class Kept {
  private Kept() {}

  public static String who() {
    return "plugin";
  }
}
