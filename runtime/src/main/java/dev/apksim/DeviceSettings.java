package dev.apksim;

import android.app.Application;
import android.content.ContentResolver;
import android.content.Intent;
import android.os.Build;
import android.provider.Settings;
import java.util.Locale;
import java.util.Optional;
import java.util.Set;

/**
 * The Settings.Global, Secure and System values every device has from its first boot (the settings provider's defaults).
 * Robolectric has only the animator's scale and the location ones, so {@code Settings.X.getInt(resolver, KEY)} without
 * a default threw SettingNotFoundException for the brightness, the rotation lock, accessibility and 34 more, and
 * {@code getString} of the keyboard or the device's name was null. Put straight into the shadows' maps, where a value
 * already there stays, before the Application is made (its attachBaseContext reads the defaults), then the slot's stored values and {@code --setting} from just before its onCreate (SlotDevice, InstallState): a running
 * instance counts them as defaults and does not write them to the slot.
 *
 * <p>Keys that mirror state apksim simulates start at the launch's and follow it ({@link #LIVE}, {@link #radios},
 * {@link #nightMode}, {@link #zenMode}); the rest are a phone's own defaults.
 */
final class DeviceSettings {
  private DeviceSettings() {}

  /**
   * Keys that follow apksim's own state, set again from it at every launch: never kept in a data slot, where last
   * launch's airplane mode would outlive the network that had it. {@code --setting} of one is still applied.
   */
  static final Set<String> LIVE = Set.of("global/airplane_mode_on", "global/wifi_on", "global/mobile_data",
      "global/zen_mode", "global/adb_enabled", "secure/ui_night_mode");

  /** AOSP's keyboard: the one keyboard of this device, as Settings names it. */
  static final String INPUT_METHOD = "com.android.inputmethod.latin/.LatinIME";

  // The names of constants of deprecated or hidden keys are spelled out; all are the settings provider's.
  private static final String[] GLOBAL = {
      "auto_time", "1",
      "auto_time_zone", "1",
      "boot_count", "1",
      "device_provisioned", "1",
      "install_non_market_apps", "1",
      "low_power", "0",
      "stay_on_while_plugged_in", "0",
      "transition_animation_scale", "1.0",
      "usb_mass_storage_enabled", "1",
      "window_animation_scale", "1.0",
      "zen_mode", "0",
  };
  private static final String[] SECURE = {
      "accessibility_enabled", "0",
      "default_input_method", INPUT_METHOD,
      "immersive_mode_confirmations", "",
      "install_non_market_apps", "1",
      "long_press_timeout", "400",
      "show_ime_with_hard_keyboard", "0",
      "user_setup_complete", "1",
  };
  private static final String[] SYSTEM = {
      "accelerometer_rotation", "1",
      // The emulator's sounds. MediaStoreProvider has no such files: RingtoneManager.getRingtone and
      // MediaPlayer.create of one stay null, as they were, and opening one is a FileNotFoundException.
      "alarm_alert", "content://media/internal/audio/media/22?title=Cesium&canonical=1",
      "notification_sound", "content://media/internal/audio/media/127?title=Pixie%20Dust&canonical=1",
      "ringtone", "content://media/internal/audio/media/86?title=Flutey%20Phone&canonical=1",
      "font_scale", "1.0",
      "haptic_feedback_enabled", "1",
      "screen_brightness", "102",
      "screen_brightness_mode", "0",
      "screen_off_timeout", "60000",
      "sound_effects_enabled", "1",
      "user_rotation", "0",
      "vibrate_when_ringing", "0",
      "volume_music", "5",
  };

  /** The state {@link #radios} last wrote: a setting changes when its state does, not whenever networks are published. */
  private static boolean wifi, cellular, airplane;

  /** At the start of each launch and each test's setup (SimRunner), after the reset before it and the radios' own. */
  static void seed() {
    wifi = Radios.wifi;
    cellular = Radios.cellular;
    airplane = dev.apksim.net.Net.airplane();
    for (int i = 0; i < GLOBAL.length; i += 2) global(GLOBAL[i], GLOBAL[i + 1]);
    for (int i = 0; i < SECURE.length; i += 2) secure(SECURE[i], SECURE[i + 1]);
    var system = SlotDevice.system();
    for (int i = 0; i < SYSTEM.length; i += 2) {
      if (!system.contains(0, SYSTEM[i])) system.put(0, SYSTEM[i], Optional.of(SYSTEM[i + 1]));
    }
    global("airplane_mode_on", bit(airplane));
    global("wifi_on", bit(wifi));
    global("mobile_data", bit(cellular));
    global("adb_enabled", bit(System.getProperty("apksim.adb") != null));
    global("device_name", DeviceIdentity.model());
    secure("ui_night_mode", night(launchesDark()));
    if (Device.peek().watch()) {
      global("ambient_enabled", "1");
      global("ambient_tilt_to_wake", "1");
      global("ambient_touch_to_wake", "1");
      global("burn_in_protection", "0");
      global("obtain_paired_device_location", "1");
      global("wear_os_version_string", "5.0");
      global("wet_mode_on", "0");
      global("bedtime_mode", "0");
      global("theater_mode_on", "0");
      secure("clockwork_sysui_package", "com.google.android.wearable.app");
    }
  }

  private static void global(String key, String value) {
    SlotDevice.global().putIfAbsent(key, Optional.of(value));
  }

  private static void secure(String key, String value) {
    SlotDevice.secure().putIfAbsent(key, Optional.of(value));
  }

  private static String bit(boolean on) {
    return on ? "1" : "0";
  }

  /** UiModeManager.MODE_NIGHT_YES or MODE_NIGHT_NO. */
  private static String night(boolean dark) {
    return dark ? "2" : "1";
  }

  /** --appearance (a running instance's option: Host.run), else a night qualifier of the launch's. */
  static boolean launchesDark() {
    String a = TestActivities.testRun() ? null : System.getProperty("apksim.appearance");
    if (a != null) return a.equals("dark") || a.equals("night");
    String q = System.getProperty("apksim.qualifiers");
    return q != null && ("-" + q.toLowerCase(Locale.ROOT) + "-").contains("-night-");
  }

  /**
   * The networks were published (NetConnectivity.publish): the settings of what changed since the last time, whose
   * observers hear of it, and ACTION_AIRPLANE_MODE_CHANGED. What did not change keeps the value the app, a test,
   * {@code settings put} or {@code --setting} gave its setting.
   */
  static void radios(Application app) {
    if (!SlotDevice.global().containsKey("wifi_on")) return;  // before this launch's seed, which reads the state itself
    ContentResolver cr = app.getContentResolver();
    if (wifi != Radios.wifi) {
      wifi = Radios.wifi;
      Settings.Global.putString(cr, "wifi_on", bit(wifi));
    }
    if (cellular != Radios.cellular) {
      cellular = Radios.cellular;
      Settings.Global.putString(cr, "mobile_data", bit(cellular));
    }
    if (airplane == dev.apksim.net.Net.airplane()) return;
    airplane = !airplane;
    Settings.Global.putString(cr, Settings.Global.AIRPLANE_MODE_ON, bit(airplane));
    app.sendBroadcast(new Intent(Intent.ACTION_AIRPLANE_MODE_CHANGED)
        .addFlags(Intent.FLAG_RECEIVER_REPLACE_PENDING)
        .putExtra("state", airplane));
  }

  /** The `appearance` command. */
  static void nightMode(Application app, boolean dark) {
    ShadowSimUiModeManager.appearanceChanged();
    Settings.Secure.putString(app.getContentResolver(), "ui_night_mode", night(dark));
  }

  /** NotificationManager.setInterruptionFilter: Settings.Global's ZEN_MODE_* for an INTERRUPTION_FILTER_*. */
  static void zenMode(Application app, int interruptionFilter) {
    String zen = switch (interruptionFilter) {
      case 2 -> "1";  // PRIORITY: important interruptions
      case 3 -> "2";  // NONE
      case 4 -> "3";  // ALARMS
      default -> "0";
    };
    Settings.Global.putString(app.getContentResolver(), "zen_mode", zen);
  }
}
