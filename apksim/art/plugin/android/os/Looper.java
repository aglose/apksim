package android.os;

import dev.apksim.art.ServicePlugins;

/** Per-adapter class loader, so each plugin run posts to its own guest's main loop. */
public final class Looper {
  private static final Looper MAIN = new Looper();
  static ServicePlugins host;
  private Looper() {}
  public static dev.apksim.art.PluginWallpaper.Runtime wallpaperRuntime(String path) throws java.io.IOException {
    return host.wallpaperRuntime(path);
  }
  public static Looper getMainLooper() { return MAIN; }
  public static void invalidateView() { if (host != null) host.invalidateView(); }
  public static void attach(ServicePlugins run) { host = run; }
}
