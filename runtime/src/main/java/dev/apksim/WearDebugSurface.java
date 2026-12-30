package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.os.Looper;
import java.util.List;

/**
 * The broadcasts by which a watch's system UI is told to show a tile, a watch face or a complication that is being
 * developed: {@code am broadcast -a ...DEBUG_SURFACE|DEBUG_SYSUI --es operation NAME}, as Google's tile documentation has
 * them and Android Studio's Wear run configurations send them. Here that system UI is the watch's own screens
 * ({@link WearHome}), so without --launcher nobody answers, and `am` prints {@code result=0}.
 *
 * <p>Each does what a control command does. Loaded by the first such broadcast. docs/internals/wear-home.md.
 */
final class WearDebugSurface {
  /** What the actions start with. */
  static final String PREFIX = "com.google.android.wearable.app.DEBUG_S";
  private static final String SURFACE = PREFIX + "URFACE";
  private static final String SYSUI = PREFIX + "YSUI";

  /**
   * What Android Studio asks for before it starts a tile, a watch face or a complication is 2. From 4 on it sends faces in
   * the Watch Face Format by the name of their package, which is no app's here.
   */
  private static final int VERSION = 2;

  /** Longer than a face's own time to load (WearWatchFaces.LOADING_MS). */
  private static final long LOADED_MS = 25_000;
  private static final long STARTED_MS = 3_000;

  private WearDebugSurface() {}

  /** Something that could not be done, and why. */
  private static final class Refused extends Exception {
    Refused(String why) {
      super(why);
    }
  }

  /** An extra that is missing, or an operation there is not. */
  private static final class Misused extends Exception {
    Misused(String why) {
      super(why);
    }
  }

  /**
   * What `am` prints of it, as a watch does (Wear OS 37): 1 is success, 2 is an operation that failed, 3 is one that was
   * not asked for properly. Null for another action.
   */
  static String answer(Application app, Intent in) throws Exception {
    if (!SURFACE.equals(in.getAction()) && !SYSUI.equals(in.getAction())) return null;
    try {
      String data = run(app, in, in.getAction().equals(SYSUI));
      return "result=1" + (data == null ? "" : ", data=\"" + data + "\"");
    } catch (Refused e) {
      return "result=2, data=\"" + in.getStringExtra("operation") + " failed. " + e.getMessage() + "\"";
    } catch (Misused e) {
      return "result=3, data=\"" + e.getMessage() + "\"";
    }
  }

  private static String run(Application app, Intent in, boolean show) throws Exception {
    String operation = String.valueOf(in.getStringExtra("operation"));
    switch (show ? "show " + operation : operation) {
      case "version" -> {
        String missing = WearTiles.missing();
        if (missing != null) throw new Refused(missing);
        return String.valueOf(VERSION);
      }
      case "add-tile" -> {
        ComponentName asked = component(in, "component");
        String missing = WearTiles.missing();
        if (missing != null) throw new Refused(missing);
        // Its answer has the tile's whole name, also for one that was asked for by a short one.
        ComponentName tile = ComponentName.unflattenFromString(control("tile", "add", asked.flattenToString()));
        return "Index=[" + AdbShell.onMain(() -> WearTiles.carousel(app).indexOf(tile)) + "]";
      }
      case "remove-tile" -> {
        control("tile", "remove", component(in, "component").flattenToString());
        return "Tile(s) removed.";
      }
      case "show show-tile" -> {
        if (!in.hasExtra("index")) throw new Misused("An index is required.");
        int index = in.getIntExtra("index", -1);
        List<ComponentName> tiles = AdbShell.onMain(() -> WearTiles.carousel(app));
        if (index < 0 || index >= tiles.size()) throw new Refused("no tile at " + index + ": there are " + tiles.size());
        control("tile", "show", tiles.get(index).flattenToString());
        return null;
      }
      case "set-watchface" -> {
        if (in.hasExtra("watchFaceId")) {
          throw new Refused("a face in the Watch Face Format is shown by its APK here: apksim watchface show FACE.apk");
        }
        ComponentName face = component(in, "component");
        loaded(control("watchface", "show", face.flattenToString()));
        return null;
      }
      case "unset-watchface" -> {
        if (AdbShell.control("watchface").equals("no watch face")) throw new Refused("no watch face is set");
        control("watchface", "remove");
        return null;
      }
      case "show show-watchface" -> {
        control("launcher", WearHome.FACE);
        return null;
      }
      case "set-complication" -> {
        ComponentName source = component(in, "component"), face = component(in, "watchface");
        int slot = in.getIntExtra("slot", -1);
        String type = WearComplications.typeNames(new int[] {in.getIntExtra("type", -1)});
        if (slot < 0) throw new Misused("A slot is required.");
        if (type.isEmpty()) throw new Misused("A type is required, and one that is known.");
        String name = control("watchface", "show", face.flattenToString());
        loaded(name);
        AdbShell.onMain(() -> {  // in one go: another face has other slots by the same numbers
          if (!name.equals(WearWatchFaces.loaded())) throw new Refused(name + " is no longer the watch face");
          return control("watchface", "set", "" + slot, source.flattenToString(), type);
        });
        return null;
      }
      case "unset-complication" -> {
        ComponentName asked = component(in, "component"), source;
        try {
          source = AdbShell.onMain(() -> WearComplications.named(app, asked.flattenToString()));
        } catch (IllegalArgumentException e) {
          throw new Refused(e.getMessage());
        }
        String now = AdbShell.control("watchface");
        if (now.equals("no watch face")) return null;
        if (now.contains(" not loaded ")) control("launcher", WearHome.FACE);  // after `restart`: it would have the source again
        loaded(now.substring(0, now.indexOf(' ')));
        AdbShell.onMain(() -> {
          for (int slot : WearWatchFaces.slotsOf(source)) control("watchface", "set", "" + slot);
          return null;
        });
        return null;
      }
      default -> throw new Misused("Unrecognized operation " + operation);
    }
  }

  private static ComponentName component(Intent in, String extra) throws Misused {
    ComponentName name = in.getParcelableExtra(extra, ComponentName.class);
    if (name == null) throw new Misused(extra.equals("component") ? "A component name is required." : "A " + extra + " is required.");
    return name;
  }

  /** Runs a control command that answers ok, or says why not. What it answers after that. */
  private static String control(String... command) throws Exception {
    String answer = AdbShell.control(command);
    if (!answer.equals("ok") && !answer.startsWith("ok ")) throw new Refused(answer.startsWith("error: ") ? answer.substring(7) : answer);
    return answer.substring(2).strip();
  }

  /**
   * Waits for that watch face to be there, and not for what is in its slots. Another command can take it away meanwhile, or
   * show another. On the main thread, where it loads, it cannot be waited for.
   */
  private static void loaded(String face) throws Exception {
    if (Looper.getMainLooper().isCurrentThread()) return;
    long start = System.nanoTime();
    boolean seen = false;
    while (true) {
      String status = AdbShell.control("watchface");
      if (status.startsWith(face + " shown")) return;
      if (status.startsWith(face + " error: ")) throw new Refused(status);
      boolean loading = status.equals(face + " loading");
      seen |= loading;
      // Behind the lock screen an activity shows it, which takes a moment to start.
      long waited = (System.nanoTime() - start) / 1_000_000;
      if (!loading && (seen || waited > STARTED_MS)) throw new Refused(face + " did not stay the watch face while it was loading: " + status);
      if (waited > LOADED_MS) throw new Refused(status);
      Thread.sleep(50);
    }
  }
}
