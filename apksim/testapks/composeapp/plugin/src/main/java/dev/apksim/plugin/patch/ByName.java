package dev.apksim.plugin.patch;

/** Found with Class.forName(String), which asks the caller's own loader. */
public final class ByName {
  private ByName() {}

  public static String who() {
    return "plugin";
  }
}
