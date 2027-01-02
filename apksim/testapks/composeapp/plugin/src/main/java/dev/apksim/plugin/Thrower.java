package dev.apksim.plugin;

/** Throws an exception whose class only the plugin has. */
public final class Thrower {
  private Thrower() {}

  public static void fail() {
    throw new PluginException("from the plugin");
  }

  public static final class PluginException extends RuntimeException {
    PluginException(String message) {
      super(message);
    }
  }
}
