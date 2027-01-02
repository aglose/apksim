package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

/** android.provider.Settings: the values of a phone as it comes out of the box. An app may read them and not change them. */
final class DeviceSettings {
  static final String OWNER = "Landroid/provider/Settings", MISSING = OWNER + "$SettingNotFoundException;";
  private static final String S = "Ljava/lang/String;", CR = "Landroid/content/ContentResolver;", URI = Extras.URI_TYPE;

  private String androidId;
  private final Map<String, String> overrides = new HashMap<>();
  private final Set<String> deleted = new java.util.HashSet<>(); // of the rows that text() has a value for
  private int storedCount, storedBytes;
  private static final int MAX_KEY_BYTES = 65535; // DataOutput.writeUTF includes a two-byte length.
  private static final String ANIM = "global.animator_duration_scale", FONT = "system.font_scale";
  private static final Set<String> LIVE = Set.of(ANIM, FONT, "global.bluetooth_on", "global.airplane_mode_on",
      "global.wifi_on", "global.mobile_data", "global.zen_mode", "global.adb_enabled", "global.low_power", "secure.ui_night_mode",
      "system.show_touches");
  /** Further rows that text() reads from the device's state. */
  private static final Set<String> FOLLOWS = Set.of("secure.location_mode", "secure.location_providers_allowed",
      "secure.navigation_mode", "system.volume_music", "global.transition_animation_scale", "global.window_animation_scale");

  private static DeviceSettings of(Vm vm) { return vm.state(DeviceSettings.class, ignored -> new DeviceSettings()); }

  private static float scale(String key, String value) {
    try {
      if (key.equals(FONT)) return DisplayControls.scale(value);
      float f = Float.parseFloat(value);
      if (Float.isFinite(f) && f >= 0) return f;
    } catch (NumberFormatException ignored) { }
    throw new IllegalArgumentException("invalid scale for " + key);
  }

  private static int rowBytes(String key, String value) {
    // The key alphabet is ASCII, so its characters each cost one byte even in modified UTF-8.
    if (key == null || key.length() > MAX_KEY_BYTES || !key.matches("(global|secure|system)\\.[A-Za-z0-9_.-]+"))
      throw new IllegalArgumentException("invalid ART setting key");
    if (value == null || value.length() > DataSlot.MAX_SETTING_BYTES - key.length())
      throw new IllegalArgumentException("ART setting too large");
    int bytes = key.length() + value.getBytes(StandardCharsets.UTF_8).length;
    if (bytes > DataSlot.MAX_SETTING_BYTES) throw new IllegalArgumentException("ART setting too large");
    return bytes;
  }

  private static String settingKey(String setting) {
    int eq = setting == null ? -1 : setting.indexOf('=');
    if (eq < 0 || eq > MAX_KEY_BYTES || !setting.substring(0, eq).matches("(global|secure|system):[A-Za-z0-9_.-]+"))
      throw new IllegalArgumentException("--setting takes global|secure|system:KEY=VALUE");
    String key = setting.substring(0, eq).replace(':', '.');
    if (key.equals("global.bluetooth_on")) throw new IllegalArgumentException("use --bluetooth on|off instead of --setting global:bluetooth_on");
    String value = setting.substring(eq + 1);
    rowBytes(key, value);
    if (key.equals(ANIM) || key.equals(FONT)) scale(key, value);
    return key;
  }

  static void validateSetting(String setting) { settingKey(setting); }

  /** A restart restores ordinary rows from the previous VM, even ones changed since launch. */
  static List<String> liveSeeds(List<String> settings) {
    return settings.stream().filter(seed -> LIVE.contains(settingKey(seed))).toList();
  }

  /** A launch applies all seeds after slot restore. Explicit scale flags win, regardless of argument order. */
  static void applySettings(Vm vm, List<String> settings, boolean explicitFontScale, boolean explicitAnimScale) {
    if (settings.isEmpty()) return;
    Map<String, String> values = new HashMap<>();
    for (String setting : settings) {
      String key = settingKey(setting);
      values.put(key, setting.substring(key.length() + 1));
    }
    String font = values.remove(FONT), anim = values.remove(ANIM);
    putAll(vm, values); // Check the whole batch against the restored slot before touching the controls.
    if (font != null) {
      if (!explicitFontScale) vm.framework.fontScale = scale(FONT, font);
      Configs.of(vm).refresh();
    }
    if (anim != null && !explicitAnimScale) vm.framework.animScale = scale(ANIM, anim);
  }

  /** A child process inherits even temporary settings. A future launch must use its own device state. */
  static Map<String, String> persistent(Vm vm) {
    Map<String, String> values = snapshot(vm);
    values.keySet().removeAll(LIVE);
    return values;
  }

  static void restore(Vm vm, Map<String, String> values) throws IOException {
    try { of(vm).merge(values, true); }
    catch (IllegalArgumentException bad) { throw new IOException(bad.getMessage(), bad); }
  }

  // Validate the final batch, not intermediate sizes: one replacement can make room for another.
  // A single shell put only examines its own row. Live settings never occupy slot space.
  private synchronized void merge(Map<String, String> values, boolean restore) {
    Map<String, String> pending = new HashMap<>();
    int count = storedCount, added = 0, replaced = 0;
    for (var row : values.entrySet()) {
      String key = row.getKey(), value = row.getValue();
      int bytes = rowBytes(key, value);
      if (LIVE.contains(key)) {
        if (restore) continue;
      } else {
        String old = overrides.get(key);
        if (old == null) count++;
        else replaced += rowBytes(key, old);
        added += bytes;
        if (count > DataSlot.MAX_SETTINGS) throw new IllegalArgumentException("too many ART slot settings");
        if (added > DataSlot.MAX_SETTING_BYTES) throw new IllegalArgumentException("ART slot settings too large");
      }
      pending.put(key, value);
    }
    int total = storedBytes - replaced + added;
    if (total > DataSlot.MAX_SETTING_BYTES) throw new IllegalArgumentException("ART slot settings too large");
    overrides.putAll(pending);
    deleted.removeAll(pending.keySet());
    storedCount = count;
    storedBytes = total;
  }

  private synchronized void remove(String key) {
    String old = overrides.remove(key);
    if (old != null && !LIVE.contains(key)) {
      storedCount--;
      storedBytes -= rowBytes(key, old);
    }
  }

  // The value the row had at the start does not come back. One that follows the device's state is that state again.
  private synchronized void delete(Vm vm, String table, String name) {
    String key = table + "." + name;
    remove(key);
    if (!LIVE.contains(key) && !FOLLOWS.contains(key) && text(vm, table, name) != null) deleted.add(key);
  }

  // Writing a setting does not operate a radio. Only a change to the corresponding control replaces it.
  static void radiosChanged(Vm vm, Connectivity.Radios old, Connectivity.Radios next) {
    if (old.wifi() != next.wifi()) liveChanged(vm, "global", "wifi_on");
    if (old.mobile() != next.mobile()) liveChanged(vm, "global", "mobile_data");
    if (old.airplane() != next.airplane()) liveChanged(vm, "global", "airplane_mode_on");
  }

  static void liveChanged(Vm vm, String table, String name) {
    of(vm).remove(table + "." + name);
    changed(vm, table, name);
  }

  static Map<String, String> snapshot(Vm vm) {
    DeviceSettings state = of(vm);
    synchronized (state) { return new java.util.LinkedHashMap<>(state.overrides); }
  }

  static void putAll(Vm vm, Map<String, String> values) {
    of(vm).merge(values, false);
  }

  /** Settings changed through the simulated shell, separate from an app's own write permissions. */
  static String shell(Vm vm, List<String> words) throws IOException {
    if (words.size() < 4 || !Set.of("system", "secure", "global").contains(words.get(2))
        || !words.get(3).matches("[A-Za-z0-9_.-]+")) throw new IOException("usage: settings get|put|delete TABLE KEY [VALUE]");
    String table = words.get(2), name = words.get(3), key = table + "." + name, op = words.get(1);
    if (key.length() > MAX_KEY_BYTES) throw new IOException("invalid ART setting key");
    DeviceSettings state = of(vm);
    if (op.equals("get") && words.size() == 4) return state.text(vm, table, name) + "\n";
    if (key.equals("global.bluetooth_on") && !op.equals("get")) {
      if (!op.equals("put") || words.size() != 5 || !words.get(4).matches("[01]"))
        throw new IOException("usage: settings put global bluetooth_on 0|1");
      Commands.device(vm, "bluetooth", words.get(4));
      return "";
    }
    if (op.equals("put") && words.size() == 5 && (key.equals(ANIM) || key.equals(FONT))) {
      float value;
      try { value = scale(key, words.get(4)); }
      catch (IllegalArgumentException bad) { throw new IOException(bad.getMessage(), bad); }
      if (key.equals(ANIM)) vm.framework.animScale = value;
      else if (vm.instrumentation != null) InstrumentationApi.main(vm,
          () -> DisplayControls.command(vm.framework, "fontscale", Float.toString(value)));
      else DisplayControls.command(vm.framework, "fontscale", Float.toString(value));
    } else {
      if (op.equals("put") && words.size() == 5) {
        try { state.merge(Map.of(key, words.get(4)), false); }
        catch (IllegalArgumentException bad) { throw new IOException(bad.getMessage(), bad); }
      } else if (op.equals("delete") && words.size() == 4) state.delete(vm, table, name);
      else throw new IOException("usage: settings get|put|delete TABLE KEY [VALUE]");
    }
    if (vm.processes != null) vm.processes.settingChanged(words);
    changed(vm, table, name);
    return "";
  }

  static void changed(Vm vm, String table, String name) {
    Obj uri = GuestUri.parse("content://settings/" + table + "/" + name);
    vm.framework.context.content.invoke(vm, GuestContent.RESOLVER,
        "notifyChange(" + URI + GuestContent.OBSERVER + ")V", null, new Object[]{uri, null});
  }

  private DeviceSettings() {}

  static boolean handles(String owner) { return owner.startsWith(OWNER + "$") || owner.equals(OWNER + ";"); }

  /** The row's text, or null for a row that this device does not have. */
  private synchronized String text(Vm vm, String table, String name) {
    AndroidContext context = vm.framework.context;
    String override = overrides.get(table + "." + name);
    if (override != null) return override;
    if (deleted.contains(table + "." + name)) return null;
    return switch (table + "." + name) {
      case "secure.android_id" -> {
        if (androidId == null) androidId = UUID.randomUUID().toString().replace("-", "").substring(0, 16);
        yield androidId;
      }
      case "secure.ui_night_mode" -> Integer.toString(context.nightMode);
      case "secure.location_mode" -> Locations.enabled(vm) ? "3" : "0";
      case "secure.location_providers_allowed" -> Locations.provider(vm, "network") ? "gps,network" : Locations.enabled(vm) ? "gps" : "";
      case "secure.accessibility_enabled", "secure.touch_exploration_enabled", "secure.accessibility_display_inversion_enabled",
           "secure.accessibility_display_daltonizer_enabled", "secure.high_text_contrast_enabled", "secure.install_non_market_apps", "secure.speak_password",
           "secure.lock_screen_lock_after_timeout", "secure.default_input_method_subtype", "secure.skip_first_use_hints" -> "0";
      case "secure.long_press_timeout" -> "400";
      case "secure.default_input_method", "secure.enabled_input_methods" -> "com.android.inputmethod.latin/.LatinIME";
      case "secure.immersive_mode_confirmations" -> "confirmed"; // no first-use prompt on this device
      case "secure.show_ime_with_hard_keyboard" -> "1";
      case "system.volume_music" -> String.valueOf(vm.call(context.instance(Sound.MANAGER), "getStreamVolume", "(I)I", 3));
      case "secure.navigation_mode" -> ArtSystemBars.of(vm).navButtons(vm.framework) ? "0" : "2";
      case "secure.user_setup_complete" -> "1";
      case "system.font_scale" -> Float.toString(Float.intBitsToFloat((int) Beans.value(Configs.of(vm).shared(), "fontScale", "F")));
      case "system.screen_brightness" -> "128";
      case "system.screen_off_timeout" -> "60000";
      case "system.screen_brightness_mode", "system.accelerometer_rotation", "system.user_rotation", "system.vibrate_when_ringing", "system.dtmf_tone",
           "system.show_password", "system.haptic_feedback_enabled", "system.sound_effects_enabled" -> name.matches("show_password|haptic_feedback_enabled|sound_effects_enabled|accelerometer_rotation") ? "1" : "0";
      case "system.ringtone", "system.notification_sound", "system.alarm_alert" -> "content://settings/system/" + name;
      case "global.wifi_on" -> Connectivity.radios(vm).wifi() ? "1" : "0";
      case "global.mobile_data" -> Connectivity.radios(vm).mobile() ? "1" : "0";
      case "global.airplane_mode_on" -> Connectivity.radios(vm).airplane() ? "1" : "0";
      case "global.bluetooth_on" -> Bluetooth.enabled(vm) ? "1" : "0";
      case "global.adb_enabled" -> AdbListeners.enabled(vm) ? "1" : "0";
      case "global.data_roaming", "global.mode_ringer_streams_affected",
           "global.stay_on_while_plugged_in", "global.debug_view_attributes", "global.zen_mode", "global.http_proxy_on" -> "0";
      case "global.auto_time", "global.auto_time_zone", "global.device_provisioned", "global.boot_count", "global.usb_mass_storage_enabled", "global.install_non_market_apps" -> "1";
      case "global.low_power" -> ArtBattery.of(vm).saver() ? "1" : "0";
      case "global.mode_ringer" -> "2";
      case "global.animator_duration_scale", "global.transition_animation_scale", "global.window_animation_scale" -> Float.toString(vm.framework.animScale);
      case "global.device_name" -> String.valueOf(vm.callField("Landroid/os/Build;", "MODEL", S));
      default -> null;
    };
  }

  static Object call(Vm vm, String owner, String method, Object[] a) {
    if (owner.equals(OWNER + ";") || !owner.contains("$")) return method.equals("canDrawOverlays(Landroid/content/Context;)Z") ? 0 : Platform.MISSING;
    if (method.startsWith("<init>")) return owner.equals(MISSING) ? Platform.MISSING : null;
    String table = owner.substring(owner.indexOf('$') + 1, owner.length() - 1).toLowerCase(Locale.ROOT);
    if (!table.equals("system") && !table.equals("secure") && !table.equals("global")) return Platform.MISSING;
    int open = method.indexOf('(');
    String name = method.substring(0, open), args = method.substring(open);
    if (args.equals("(" + S + ")" + URI) && name.equals("getUriFor"))
      return GuestUri.parse("content://settings/" + table + "/" + java.net.URLEncoder.encode((String) a[0], StandardCharsets.UTF_8).replace("+", "%20"));
    if (args.equals("(Landroid/content/Context;)Z") && name.equals("canWrite") && table.equals("system")) return 0;
    if (!args.startsWith("(" + CR)) return Platform.MISSING;
    if (name.equals("getConfiguration")) { ((Obj) a[1]).fields = new java.util.HashMap<>(Configs.of(vm).shared().fields); return null; }
    if (name.startsWith("put")) throw new Vm.Thrown(new SecurityException(table.equals("system")
        ? vm.framework.context.packageName() + " was not granted this permission: android.permission.WRITE_SETTINGS."
        : "Permission denial: writing to settings requires:android.permission.WRITE_SECURE_SETTINGS"));
    if (name.equals("isLocationProviderEnabled")) return Locations.provider(vm, a[1]) ? 1 : 0;
    if (!name.startsWith("get") || !args.startsWith("(" + CR + S)) return Platform.MISSING;
    String text = of(vm).text(vm, table, (String) a[1]);
    if (table.equals("secure") && String.valueOf(a[1]).startsWith("bluetooth_")
        || table.equals("global") && "data_roaming".equals(a[1]) && vm.framework.targetSdk() >= 31)
      throw new Vm.Thrown(new SecurityException("Settings key: <" + a[1] + "> is not readable. From S+, settings keys annotated with @hide are restricted to system_server and system apps only, unless they are annotated with @Readable."));
    if (name.equals("getString")) return text;
    try {
      if (text != null) switch (name) {
        case "getInt" -> { return Integer.parseInt(text); }
        case "getLong" -> { return Long.parseLong(text); }
        case "getFloat" -> { return Float.floatToRawIntBits(Float.parseFloat(text)); }
        default -> { return Platform.MISSING; }
      }
    } catch (NumberFormatException e) { /* as if it were not there */ }
    if (a.length == 3) return a[2];
    Obj missing = vm.allocate(MISSING);
    Errors.call(vm, MISSING, "<init>(" + S + ")V", missing, new Object[]{a[1]});
    throw new Vm.Thrown(missing);
  }
}
