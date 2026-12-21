package dev.apksim.wear;

import android.app.Application;
import dev.apksim.wear.health.WhsService;
import dev.apksim.wear.launcher.WearLauncherHost;
import dev.apksim.wear.tiles.TileHost;
import dev.apksim.wear.watchface.WatchFaceHost;

/**
 * Watch-gated entry point for Wear OS platform services and headless hosts.
 *
 * <p>Loaded strictly on demand when running on a watch device or when a Wear control command /
 * launch flag ({@code --tile}, {@code --watchface}, {@code --dwf-runtime}, {@code --launcher}) is
 * used, ensuring zero classloading or memory overhead on ordinary phone launches and standby JVMs.
 */
public final class WearServices {
  private static volatile boolean registered;

  private WearServices() {}

  /** Registers lazy Wear platform Binders (WHS, Weather) and configures DWF runtime if requested. */
  public static synchronized void install(Application app) {
    if (!registered) {
      registered = true;
      WhsService.register();
      WeatherProviderBinder.register();
    }
    WatchFaceHost.configureDwfRuntime(app);
  }

  /** Starts opt-in headless Wear hosts requested at launch ({@code --tile}, {@code --watchface}, {@code --launcher}). */
  public static void startLaunchHosts(Application app) {
    String tile = System.getProperty("apksim.tile");
    if (tile != null && !tile.isEmpty()) {
      String out = TileHost.show(app, tile);
      System.err.println("[apksim] --tile: " + out);
    }
    String wf = System.getProperty("apksim.watchface");
    if (wf != null && !wf.isEmpty()) {
      String out = WatchFaceHost.showWatchFace(app, wf);
      System.err.println("[apksim] --watchface: " + out);
    }
    WearLauncherHost.startIfRequested(app);
  }

  /** Dispatches Wear OS control commands; returns {@code null} if {@code a[0]} is not a Wear command. */
  public static String command(Application app, String[] a) {
    if (a == null || a.length == 0) return null;
    return switch (a[0]) {
      case "watch" -> WatchState.command(a);
      case "whs" -> WhsService.command(a);
      case "tile" -> TileHost.command(app, a);
      case "complication" -> WatchFaceHost.complicationCommand(app, a);
      case "watchface" -> WatchFaceHost.watchfaceCommand(app, a);
      case "launcher" -> WearLauncherHost.command(app, a);
      default -> null;
    };
  }

  /** Resets all Wear OS runtime state between {@code --instrument} tests. */
  public static void reset() {
    registered = false;
    WatchState.reset();
    WhsService.reset();
    TileHost.reset();
    WatchFaceHost.reset();
    WearLauncherHost.reset();
    com.google.wear.services.remoteinteractions.RemoteInteractionsManager.reset();
    com.google.wear.services.watchfaces.watchfacepush.WatchFacePushManager.reset();
  }
}
