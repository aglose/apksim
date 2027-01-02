package dev.apksim.plugin;

/**
 * The host's class of the name the plugin has too (testapks/composeapp/plugin): DexLoadingTest asks loaders of the
 * plugin for it, and the answer says whose they found.
 */
public final class Which {
  private Which() {}

  public static String who() {
    return "host";
  }
}
