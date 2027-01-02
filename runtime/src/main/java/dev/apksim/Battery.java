package dev.apksim;

import android.app.Application;
import android.content.Intent;
import android.os.BatteryManager;
import android.os.PowerManager;
import android.provider.Settings;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowPowerManager;

/**
 * The `battery` command: the charge, the charger and battery saver, told to the app as BatteryService and PowerManager
 * tell it. Full and unplugged until then ({@link SystemBroadcasts}, which holds the state, so that a launch that never
 * uses the command does not load this class).
 */
final class Battery {
  /** BatteryService's config_lowBatteryWarningLevel, and that plus config_lowBatteryCloseWarningBump. */
  private static final int LOW = 15;
  private static final int OKAY = 20;
  private static final String[] PLUGS = {"unplugged", "ac", "usb", null, "wireless"};  // by BATTERY_PLUGGED_*

  private static final String USAGE = "error: usage: battery [0-100] [ac|usb|wireless|unplugged] [saver on|off]";

  private Battery() {}

  /** battery [LEVEL] [ac|usb|wireless|unplugged] [saver on|off]: sets what is given; alone, says how it is. Main thread. */
  static String command(Application app, String[] a) {
    int level = SystemBroadcasts.batteryLevel;
    int plugged = SystemBroadcasts.batteryPlugged;
    ShadowPowerManager power = Shadow.extract(app.getSystemService(PowerManager.class));
    boolean saver = app.getSystemService(PowerManager.class).isPowerSaveMode();
    boolean wasSaver = saver;
    boolean asked = false;
    for (int i = 1; i < a.length; i++) {
      String w = a[i].toLowerCase(Locale.ROOT);
      int plug = java.util.Arrays.asList(PLUGS).indexOf(w);
      if (plug >= 0) {
        plugged = plug;
      } else if (w.matches("\\d{1,3}") && Integer.parseInt(w) <= 100) {
        level = Integer.parseInt(w);
      } else if (w.equals("saver") && i + 1 < a.length && a[i + 1].matches("on|off")) {
        saver = a[++i].equals("on");
        asked = saver;
      } else {
        return Answers.failed(USAGE);
      }
    }
    if (asked && plugged != 0) return Answers.failed("error: battery saver does not go on while the battery charges");
    if (plugged != 0) saver = false;  // as BatterySaverStateMachine has it
    change(app, level, plugged);
    if (saver != wasSaver) {
      power.setIsPowerSaveMode(saver);
      SystemBroadcasts.batterySaver = saver;
      Settings.Global.putString(app.getContentResolver(), "low_power", saver ? "1" : "0");
      app.sendBroadcast(new Intent(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED).addFlags(Intent.FLAG_RECEIVER_REGISTERED_ONLY));
    }
    return "battery: " + level + "%, " + PLUGS[plugged] + ", saver " + (saver ? "on" : "off");
  }

  /** For a recording's checkpoint ({@link FlightRecorder}), when it is not as at launch. */
  static Map<String, Object> state() {
    return Map.of("level", SystemBroadcasts.batteryLevel, "plugged", PLUGS[SystemBroadcasts.batteryPlugged],
        "saver", SystemBroadcasts.batterySaver, "low", SystemBroadcasts.batteryLow, "lowSent", SystemBroadcasts.batteryLowSent);
  }

  /** A replay's start: {@link #state} again, which the app hears of as of the command. */
  static void restore(Application app, Map<?, ?> state) {
    SystemBroadcasts.batteryLow = Boolean.TRUE.equals(state.get("low"));
    SystemBroadcasts.batteryLowSent = Boolean.TRUE.equals(state.get("lowSent"));
    command(app, new String[] {"battery", String.valueOf(((Number) state.get("level")).intValue()), String.valueOf(state.get("plugged")),
        "saver", Boolean.TRUE.equals(state.get("saver")) ? "on" : "off"});
  }

  /** The broadcasts are BatteryService's, in its order: low when it gets there unplugged, okay once after that. */
  private static void change(Application app, int level, int plugged) {
    int was = SystemBroadcasts.batteryPlugged;
    int before = SystemBroadcasts.batteryLevel;
    if (level == before && plugged == was) return;
    SystemBroadcasts.batteryLevel = level;
    SystemBroadcasts.batteryPlugged = plugged;
    SystemBroadcasts.batteryLow = plugged == 0 && (level <= LOW || SystemBroadcasts.batteryLow && level < OKAY);
    List<String> also = new ArrayList<>();
    if (was == 0 && plugged != 0) also.add(Intent.ACTION_POWER_CONNECTED);
    if (was != 0 && plugged == 0) also.add(Intent.ACTION_POWER_DISCONNECTED);
    if (plugged == 0 && level <= LOW && (was != 0 || before > LOW)) {
      also.add(Intent.ACTION_BATTERY_LOW);
      SystemBroadcasts.batteryLowSent = true;
    } else if (SystemBroadcasts.batteryLowSent && level >= OKAY) {
      also.add(Intent.ACTION_BATTERY_OKAY);
      SystemBroadcasts.batteryLowSent = false;
    }
    if ((was == 0) != (plugged == 0)) also.add(plugged != 0 ? BatteryManager.ACTION_CHARGING : BatteryManager.ACTION_DISCHARGING);
    SystemBroadcasts.battery(app);
    for (String action : also) app.sendBroadcast(new Intent(action));
  }
}
