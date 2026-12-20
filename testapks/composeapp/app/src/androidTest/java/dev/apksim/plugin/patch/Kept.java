package dev.apksim.plugin.patch;

/** The :plugin module has a class of this name, answering "plugin" (DexLoadingTest: files put on the app's own path). */
public final class Kept {
  private Kept() {}

  public static String who() {
    return "host";
  }
}
