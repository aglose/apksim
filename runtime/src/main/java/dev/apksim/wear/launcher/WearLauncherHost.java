package dev.apksim.wear.launcher;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ResolveInfo;
import dev.apksim.wear.tiles.TileHost;
import dev.apksim.wear.watchface.WatchFaceHost;
import java.util.ArrayList;
import java.util.List;

/**
 * Opt-in Wear System UI / launcher / watch-face picker / Tile carousel host ({@code --launcher}).
 *
 * <p>Composes the active watch face, tile carousel (swipe left/right between tiles and watch face),
 * watch-face picker, and app launcher for end-to-end interactive and visual testing. Strictly opt-in
 * so headless CI runs stay fast and lightweight.
 */
public final class WearLauncherHost {
  public enum Surface {
    WATCHFACE,
    TILE,
    PICKER,
    APPS
  }

  private static boolean enabled;
  private static Surface surface = Surface.WATCHFACE;
  private static int tileIndex = -1; // -1 = watch face, 0..N-1 = tile carousel index
  private static List<ComponentName> carouselTiles = List.of();
  private static List<ComponentName> watchFaces = List.of();

  private WearLauncherHost() {}

  public static boolean isEnabled() {
    return enabled || Boolean.getBoolean("apksim.wearLauncher");
  }

  public static void startIfRequested(Application app) {
    if (!Boolean.getBoolean("apksim.wearLauncher")) return;
    enable(app);
  }

  public static String enable(Application app) {
    enabled = true;
    carouselTiles = TileHost.discover(app);
    watchFaces = WatchFaceHost.discoverWatchFaces(app);
    surface = Surface.WATCHFACE;
    tileIndex = -1;
    if (!watchFaces.isEmpty() && WatchFaceHost.activeFace() == null) {
      WatchFaceHost.showWatchFace(app, watchFaces.get(0).flattenToShortString());
    }
    return status();
  }

  /** Control command: {@code launcher status|enable|home|swipe left|right|tile N|picker|pick N|apps}. */
  public static String command(Application app, String[] a) {
    if (a.length < 2 || "status".equals(a[1])) {
      return status();
    }
    if ("enable".equals(a[1])) {
      return enable(app);
    }
    if (!enabled) enable(app);
    return switch (a[1]) {
      case "home" -> {
        surface = Surface.WATCHFACE;
        tileIndex = -1;
        yield status();
      }
      case "swipe" -> {
        if (a.length < 3) yield "error: usage: launcher swipe left|right";
        if ("left".equalsIgnoreCase(a[2])) {
          if (carouselTiles.isEmpty()) yield status();
          tileIndex = Math.min(carouselTiles.size() - 1, tileIndex + 1);
          surface = Surface.TILE;
          TileHost.show(app, carouselTiles.get(tileIndex).flattenToShortString());
        } else if ("right".equalsIgnoreCase(a[2])) {
          if (tileIndex <= 0) {
            tileIndex = -1;
            surface = Surface.WATCHFACE;
          } else {
            tileIndex--;
            surface = Surface.TILE;
            TileHost.show(app, carouselTiles.get(tileIndex).flattenToShortString());
          }
        } else {
          yield "error: usage: launcher swipe left|right";
        }
        yield status();
      }
      case "tile" -> {
        if (a.length < 3) yield "error: usage: launcher tile INDEX";
        int idx = Integer.parseInt(a[2]);
        if (idx < 0 || idx >= carouselTiles.size()) {
          yield "error: tile index out of range (0.." + (carouselTiles.size() - 1) + ")";
        }
        tileIndex = idx;
        surface = Surface.TILE;
        TileHost.show(app, carouselTiles.get(idx).flattenToShortString());
        yield status();
      }
      case "picker" -> {
        surface = Surface.PICKER;
        yield status();
      }
      case "pick" -> {
        if (a.length < 3) yield "error: usage: launcher pick INDEX";
        int idx = Integer.parseInt(a[2]);
        if (idx < 0 || idx >= watchFaces.size()) {
          yield "error: watchface index out of range (0.." + (watchFaces.size() - 1) + ")";
        }
        WatchFaceHost.showWatchFace(app, watchFaces.get(idx).flattenToShortString());
        surface = Surface.WATCHFACE;
        tileIndex = -1;
        yield status();
      }
      case "apps" -> {
        surface = Surface.APPS;
        Intent main = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
        List<ResolveInfo> acts = app.getPackageManager().queryIntentActivities(main, 0);
        List<String> names = new ArrayList<>();
        if (acts != null) {
          for (ResolveInfo ri : acts) {
            if (ri.activityInfo != null) names.add(ri.activityInfo.packageName + "/" + ri.activityInfo.name);
          }
        }
        yield "launcher surface=APPS count=" + names.size() + (names.isEmpty() ? "" : " " + String.join(" ", names));
      }
      default -> "error: usage: launcher status|enable|home|swipe left|right|tile N|picker|pick N|apps";
    };
  }

  public static String status() {
    return "launcher enabled=" + enabled + " surface=" + surface
        + " tileIndex=" + tileIndex + " tiles=" + carouselTiles.size()
        + " watchfaces=" + watchFaces.size();
  }

  public static void reset() {
    enabled = false;
    surface = Surface.WATCHFACE;
    tileIndex = -1;
    carouselTiles = List.of();
    watchFaces = List.of();
  }
}
