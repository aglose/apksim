package dev.apksim.art;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * The battery, its charger and battery saver, as the sticky ACTION_BATTERY_CHANGED, BatteryManager and PowerManager tell
 * them. Full and on mains until the `battery` command, whose words and answer are the default engine's.
 */
final class ArtBattery {
  /** BatteryService's config_lowBatteryWarningLevel, and that plus config_lowBatteryCloseWarningBump. */
  private static final int LOW = 15, OKAY = 20;
  private static final String USAGE = "error: usage: battery [0-100] [ac|usb|wireless|unplugged] [saver on|off]";
  /** By BATTERY_PLUGGED_*. */
  private static final List<String> PLUGS = List.of("unplugged", "ac", "usb", "", "wireless");

  private final Vm vm;
  private int level = 100, plugged = 1;
  private boolean low, lowSent, saver;

  private ArtBattery(Vm vm) { this.vm = vm; }
  static ArtBattery of(Vm vm) { return vm.state(ArtBattery.class, ArtBattery::new); }

  synchronized boolean saver() { return saver; }
  synchronized boolean charging() { return plugged != 0; }

  /** BatteryManager.BATTERY_STATUS_*. */
  private int status() { return plugged == 0 ? 3 : level == 100 ? 5 : 2; }

  /** BatteryManager's property ID, or null for one it does not have. */
  synchronized Long property(int id) {
    return switch (id) {
      case 1 -> 40_000L * level; // of 4000 mAh
      case 2, 3 -> plugged == 0 ? -300_000L : level == 100 ? 10_000L : 300_000L;
      case 4 -> (long) level;
      case 6 -> (long) status();
      default -> null;
    };
  }

  synchronized Map<String, Object> extras() {
    Map<String, Object> extras = new LinkedHashMap<>(Map.of("status", status(), "health", 2, "present", true, "level", level, "scale", 100,
        "plugged", plugged, "voltage", 4300, "temperature", 250, "technology", "Li-ion", "battery_low", low));
    // BatteryService uses the charging icon while full on mains. The emulator reports an unspecified charging state,
    // independent of the battery's STATUS_FULL and whether current is flowing.
    int icon = vm.resources.identifier(plugged == 0 ? "stat_sys_battery" : "stat_sys_battery_charge", "drawable", "android");
    extras.putAll(Map.of("icon-small", icon, "seq", 1, "invalid_charger", 0, "charge_counter", 40_000 * level,
        "max_charging_current", plugged == 0 ? 0 : 2_000_000, "max_charging_voltage", plugged == 0 ? 0 : 5_000_000,
        "android.os.extra.CYCLE_COUNT", 1, "android.os.extra.CHARGING_STATUS", 0, "android.os.extra.CAPACITY_LEVEL", level == 100 ? 5 : low ? 2 : 3));
    return extras;
  }

  /** battery [LEVEL] [ac|usb|wireless|unplugged] [saver on|off]: sets what is given; alone, says how it is. */
  String command(String arg) {
    List<Runnable> tell = new ArrayList<>(); // without the lock: the settings and the broadcasts ask this class with theirs held
    String reply = command(arg, tell);
    tell.forEach(Runnable::run);
    return reply;
  }

  private synchronized String command(String arg, List<Runnable> tell) {
    String[] words = arg.isBlank() ? new String[0] : arg.trim().toLowerCase(Locale.ROOT).split("\\s+");
    int toLevel = level, toPlugged = plugged;
    boolean toSaver = saver, asked = false;
    for (int i = 0; i < words.length; i++) {
      String w = words[i];
      if (PLUGS.contains(w)) toPlugged = PLUGS.indexOf(w);
      else if (w.matches("\\d{1,3}") && Integer.parseInt(w) <= 100) toLevel = Integer.parseInt(w);
      else if (w.equals("saver") && i + 1 < words.length && words[i + 1].matches("on|off")) asked = toSaver = words[++i].equals("on");
      else return USAGE;
    }
    if (asked && toPlugged != 0) return "error: battery saver does not go on while the battery charges";
    if (toPlugged != 0) toSaver = false; // as BatterySaverStateMachine has it
    change(toLevel, toPlugged, tell);
    if (toSaver != saver) {
      saver = toSaver;
      tell.add(() -> DeviceSettings.liveChanged(vm, "global", "low_power"));
      send(tell, "android.os.action.POWER_SAVE_MODE_CHANGED");
    }
    return "battery: " + level + "%, " + PLUGS.get(plugged) + ", saver " + (saver ? "on" : "off");
  }

  /** The broadcasts are BatteryService's, in its order: low when it gets there unplugged, okay once after that. */
  private void change(int toLevel, int toPlugged, List<Runnable> tell) {
    int was = plugged, before = level;
    if (toLevel == before && toPlugged == was) return;
    level = toLevel;
    plugged = toPlugged;
    low = plugged == 0 && (level <= LOW || low && level < OKAY);
    Map<String, Object> extras = extras();
    tell.add(() -> Broadcasts.of(vm).batteryChanged(extras));
    if (was == 0 && plugged != 0) send(tell, "android.intent.action.ACTION_POWER_CONNECTED");
    if (was != 0 && plugged == 0) send(tell, "android.intent.action.ACTION_POWER_DISCONNECTED");
    if (plugged == 0 && level <= LOW && (was != 0 || before > LOW)) {
      send(tell, "android.intent.action.BATTERY_LOW");
      lowSent = true;
    } else if (lowSent && level >= OKAY) {
      send(tell, "android.intent.action.BATTERY_OKAY");
      lowSent = false;
    }
    if ((was == 0) != (plugged == 0)) send(tell, plugged != 0 ? "android.os.action.CHARGING" : "android.os.action.DISCHARGING");
  }

  private void send(List<Runnable> tell, String action) { tell.add(() -> Broadcasts.of(vm).registered(action, Map.of())); }
}
