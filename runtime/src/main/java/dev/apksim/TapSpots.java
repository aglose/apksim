package dev.apksim;

import android.content.ContentResolver;
import android.provider.Settings;

/**
 * Developer options' "Show taps": a spot under each finger on the screen while it touches. On a device the input system
 * draws these above every app when Settings.System {@code show_touches} is not 0, and so here the setting is the switch:
 * {@code debug taps on|off|toggle}, Debug > Show Taps, {@code adb shell settings put system show_touches 1},
 * {@code --setting system:show_touches=1} and the app itself all go through it. It is never kept in a data slot
 * ({@link DeviceSettings#LIVE}), so a launch starts with it off unless asked.
 *
 * <p>The spots are a layer of the Mac window, above the app's pixels, as the scripted cursor and the status bar are:
 * screenshots ({@code shot}), recordings, the view tree and the events the app receives stay exactly as they are
 * without it. Headless instances draw nothing. Off, all it costs is a read of {@link #on} per input event.
 */
final class TapSpots {
  private TapSpots() {}

  static final String KEY = "show_touches";

  /** Whether spots are drawn: the setting as last read (Host's dispatch reads it for every touch). */
  static volatile boolean on;

  /** As many fingers as get a spot of their own: the primary one is 0, further ones their pointer id. */
  static final int FINGERS = 10;

  /** Which fingers are down, as their spots show them: a release of one that is not lifts nothing. Host's thread only. */
  private static final boolean[] down = new boolean[FINGERS];

  /** About a fingertip: the radius of a spot in dp, scaled with the window like the app's pixels. */
  private static final float RADIUS_DP = 14;

  /** The setting as a device reads it: {@code getInt(SHOW_TOUCHES, 0) != 0}. */
  static boolean setting(ContentResolver cr) {
    return Settings.System.getInt(cr, KEY, 0) != 0;
  }

  static void put(ContentResolver cr, boolean show) {
    Settings.System.putInt(cr, KEY, show ? 1 : 0);
  }

  /** Follows the setting; true when that changed {@link #on}. Turning it off takes away any spot still shown. */
  static boolean follow(boolean show) {
    if (show == on) return false;
    on = show;
    if (!show) {
      java.util.Arrays.fill(down, false);
      SimWindow.hideTapSpots();
    }
    return true;
  }

  /** A one-finger event or a further finger, as Host dispatches it. Two-finger gestures come through {@link #two}. */
  static void event(SimWindow.Event e) {
    switch (e.type()) {
      case SimWindow.DOWN, SimWindow.MOVE -> spot(0, e.x(), e.y(), true);
      case SimWindow.UP, SimWindow.CANCEL -> {
        spot(0, e.x(), e.y(), false);
        for (int i = 1; i < FINGERS; i++) spot(i, Float.NaN, Float.NaN, false);  // the gesture's end lifts every finger
      }
      case SimWindow.SECOND_DOWN, SimWindow.SECOND_MOVE -> spot(further(e), e.x(), e.y(), true);
      case SimWindow.SECOND_UP -> spot(further(e), e.x(), e.y(), false);
      default -> {
      }
    }
  }

  /** An event while the app is hidden, which reaches no app: a finger that was down before still takes its spot along when it lifts. */
  static void lift(SimWindow.Event e) {
    switch (e.type()) {
      case SimWindow.UP, SimWindow.CANCEL, SimWindow.SECOND_UP -> event(e);
      case SimWindow.TOUCH2_UP -> two(e.type(), e.x(), e.y(), Float.NaN, Float.NaN);
      default -> {
      }
    }
  }

  /** Both fingers of a two-finger gesture (TOUCH2_DOWN, MOVE or UP), where Host has worked out the second one. */
  static void two(int type, float x1, float y1, float x2, float y2) {
    boolean down = type != SimWindow.TOUCH2_UP;
    spot(0, x1, y1, down);
    spot(1, x2, y2, down);
  }

  /** A further finger's pointer id, as Host's fingerId reads it (0 means 1). */
  private static int further(SimWindow.Event e) {
    return Math.max(1, (int) e.value());
  }

  private static void spot(int finger, float x, float y, boolean press) {
    if (finger >= FINGERS || !press && !down[finger]) return;
    down[finger] = press;
    SimWindow.tapSpot(finger, x, y, press, RADIUS_DP * Device.current().density());
  }
}
