package dev.apksim.plugin.patch;

/** The :plugin module has a class of this name, answering "plugin" (DexLoadingTest: files put on the app's own path). */
public final class Replaced {
  private Replaced() {}

  public static String who() {
    return "host";
  }
}
