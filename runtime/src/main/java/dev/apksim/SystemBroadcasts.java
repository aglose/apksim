package dev.apksim;

import android.app.Application;
import android.content.Context;
import android.content.Intent;
import android.media.AudioAttributes;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.net.ConnectivityManager;
import android.net.NetworkInfo;
import android.net.wifi.WifiManager;
import android.os.BatteryManager;
import android.os.Handler;
import android.os.Looper;
import dev.apksim.video.StreamGains;
import java.lang.reflect.Field;
import java.util.Map;
import org.robolectric.Shadows;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowApplication;
import org.robolectric.shadows.ShadowAudioManager;
import org.robolectric.shadows.ShadowInstrumentation;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;
import org.robolectric.util.reflector.Reflector;

/**
 * The broadcasts a device's system server has sent before an app starts, and the ones it sends when the app changes
 * system state. Robolectric has no sticky broadcast but those a test sends itself, so a receiver registered for
 * Wi-Fi's state, the network's or the battery's never heard a thing: an app that awaits the first one (a callbackFlow
 * and first(), as code showing Wi-Fi's state does) waited for ever (issue 96), and `registerReceiver(null,
 * ACTION_BATTERY_CHANGED)` returned null. On a device the system keeps the last of each and delivers it to every
 * receiver as it registers (Robolectric does that for the ones it has, synchronously).
 * Set before Application.onCreate (each test's too: Robolectric keeps stickies per Instrumentation), and again
 * whenever the networks change (HostNetworks, `network offline|online`).
 */
final class SystemBroadcasts {
  private SystemBroadcasts() {}

  /** Constant copies so posting default startup stickies does not load WifiManager (~68 android.net.wifi classes) or ConnectivityManager. */
  private static final int WIFI_STATE_UNKNOWN = 4;
  private static final int WIFI_STATE_ENABLED = 3;
  private static final int TYPE_WIFI = 1;
  private static final String ACTION_WIFI_STATE_CHANGED = "android.net.wifi.WIFI_STATE_CHANGED";
  private static final String ACTION_NETWORK_STATE_CHANGED = "android.net.wifi.STATE_CHANGE";
  private static final String ACTION_CONNECTIVITY_CHANGE = "android.net.conn.CONNECTIVITY_CHANGE";
  private static final String EXTRA_WIFI_STATE = "wifi_state";
  private static final String EXTRA_PREVIOUS_WIFI_STATE = "previous_wifi_state";
  private static final String EXTRA_NETWORK_INFO = "networkInfo";
  private static final String EXTRA_NETWORK_TYPE = "networkType";

  /** com.android.internal.R.drawable.stat_sys_battery: its class has thousands of fields to load before onCreate (DeviceStateTest checks it). */
  private static final int STAT_SYS_BATTERY = 17304025;

  /** The last Wi-Fi state broadcast, for the next one's EXTRA_PREVIOUS_WIFI_STATE. */
  private static int lastWifiState = WIFI_STATE_UNKNOWN;

  /** The battery as the `battery` command ({@link Battery}) left it; a BATTERY_PLUGGED_* value, 0 for none. Main thread. */
  static int batteryLevel = 100;
  static int batteryPlugged;
  static boolean batteryLow;
  static boolean batteryLowSent;  // and no ACTION_BATTERY_OKAY since
  static boolean batterySaver;

  /** Between tests (SimRunner's resetState): full and unplugged again. */
  static void resetBattery() {
    batteryLevel = 100;
    batteryPlugged = 0;
    batteryLow = batteryLowSent = batterySaver = false;
  }

  static boolean batteryChanged() {
    return batteryLevel != 100 || batteryPlugged != 0 || batterySaver;
  }

  static void beforeApplicationOnCreate(Context app) {
    lastWifiState = WIFI_STATE_UNKNOWN;
    battery(app);
    sound(app);
    simAbsent(app);
    if (dev.apksim.net.Net.offline() || Radios.custom()) {
      network(app);
    } else {
      networkOnlineDefault(app);
    }
  }

  /** Posts the default online Wi-Fi sticky broadcasts without touching WifiManager or ConnectivityManager. */
  @SuppressWarnings("deprecation")
  private static void networkOnlineDefault(Context context) {
    Context app = context.getApplicationContext() != null ? context.getApplicationContext() : context;
    wifiState(app, WIFI_STATE_ENABLED);
    NetworkInfo wifi = NetInfos.connected(TYPE_WIFI);
    sticky(app, new Intent(ACTION_NETWORK_STATE_CHANGED)
        .addFlags(Intent.FLAG_RECEIVER_REGISTERED_ONLY | Intent.FLAG_RECEIVER_REPLACE_PENDING)
        .putExtra(EXTRA_NETWORK_INFO, wifi));
    sticky(app, new Intent(ACTION_CONNECTIVITY_CHANGE)
        .addFlags(Intent.FLAG_RECEIVER_REPLACE_PENDING)
        .putExtra(EXTRA_NETWORK_INFO, wifi)
        .putExtra(EXTRA_NETWORK_TYPE, TYPE_WIFI));
  }

  /**
   * At launch a full battery, not charging: what the iOS Simulator shows, and what Robolectric's BatteryManager says
   * (isCharging false).
   */
  static void battery(Context app) {
    int status = batteryPlugged == 0 ? BatteryManager.BATTERY_STATUS_DISCHARGING
        : batteryLevel == 100 ? BatteryManager.BATTERY_STATUS_FULL : BatteryManager.BATTERY_STATUS_CHARGING;
    Intent i = new Intent(Intent.ACTION_BATTERY_CHANGED)
        .addFlags(Intent.FLAG_RECEIVER_REGISTERED_ONLY | Intent.FLAG_RECEIVER_REPLACE_PENDING)
        .putExtra(BatteryManager.EXTRA_STATUS, status)
        .putExtra(BatteryManager.EXTRA_HEALTH, BatteryManager.BATTERY_HEALTH_GOOD)
        .putExtra(BatteryManager.EXTRA_PRESENT, true)
        .putExtra(BatteryManager.EXTRA_LEVEL, batteryLevel)
        .putExtra(BatteryManager.EXTRA_SCALE, 100)
        .putExtra(BatteryManager.EXTRA_PLUGGED, batteryPlugged)
        .putExtra(BatteryManager.EXTRA_VOLTAGE, 4300)
        .putExtra(BatteryManager.EXTRA_TEMPERATURE, 250)
        .putExtra(BatteryManager.EXTRA_TECHNOLOGY, "Li-ion")
        .putExtra(BatteryManager.EXTRA_BATTERY_LOW, batteryLow)
        .putExtra(BatteryManager.EXTRA_ICON_SMALL, STAT_SYS_BATTERY)
        .putExtra(BatteryManager.EXTRA_CYCLE_COUNT, 10)
        .putExtra(BatteryManager.EXTRA_CHARGING_STATUS, 0);
    sticky(app, i);
  }

  /** No SIM inserted: matches a phone without a SIM so sticky SIM_STATE_CHANGED queries see ABSENT. */
  private static void simAbsent(Context app) {
    Intent i = new Intent("android.intent.action.SIM_STATE_CHANGED")
        .addFlags(Intent.FLAG_RECEIVER_REPLACE_PENDING)
        .putExtra("phoneName", "Phone")
        .putExtra("ss", "ABSENT")
        .putExtra("phone", 0)
        .putExtra("slot", 0)
        .putExtra("android.telephony.extra.SLOT_INDEX", 0)
        .putExtra("android.telephony.extra.SUBSCRIPTION_INDEX", -1);
    sticky(app, i);
  }

  /**
   * What AudioService and UsbDeviceManager sent at boot (copied from an API 37 emulator's): the ringer on, no Bluetooth
   * headset's SCO link, nothing on the USB port (the battery is not charging). Constant copies, as above: neither
   * AudioManager nor UsbManager is loaded for it.
   */
  private static void sound(Context app) {
    ringer(app, 2 /* RINGER_MODE_NORMAL */);
    sticky(app, new Intent("android.media.ACTION_SCO_AUDIO_STATE_UPDATED")
        .putExtra("android.media.extra.SCO_AUDIO_STATE", 0)
        .putExtra("android.media.extra.SCO_AUDIO_PREVIOUS_STATE", -1));
    sticky(app, new Intent("android.hardware.usb.action.USB_STATE")
        .addFlags(Intent.FLAG_RECEIVER_REPLACE_PENDING | Intent.FLAG_RECEIVER_FOREGROUND)
        .putExtra("connected", false)
        .putExtra("host_connected", false)
        .putExtra("configured", false)
        .putExtra("unlocked", false));
  }

  private static void ringer(Context app, int mode) {
    sticky(app, new Intent("android.media.RINGER_MODE_CHANGED")
        .addFlags(Intent.FLAG_RECEIVER_REGISTERED_ONLY | Intent.FLAG_RECEIVER_REPLACE_PENDING)
        .putExtra("android.media.EXTRA_RINGER_MODE", mode));
  }

  /**
   * Wi-Fi's state (WIFI_STATE_CHANGED: WifiManager's), its connection (NETWORK_STATE_CHANGED) and CONNECTIVITY_ACTION,
   * from ConnectivityManager as it is now. HostNetworks shows the host's default interface as Wi-Fi; offline, Wi-Fi
   * stays on with no connection and CONNECTIVITY_ACTION says there is no connectivity, as ConnectivityService sends it.
   */
  @SuppressWarnings("deprecation")
  static void network(Context context) {
    Context app = context.getApplicationContext() != null ? context.getApplicationContext() : context;
    WifiManager wm = app.getSystemService(WifiManager.class);
    ConnectivityManager cm = app.getSystemService(ConnectivityManager.class);
    NetworkInfo active = cm == null ? null : cm.getActiveNetworkInfo();
    boolean connected = active != null && active.isConnected();
    if (wm != null) wifiState(app, Radios.wifiState());
    NetworkInfo wifi = connected && active.getType() == ConnectivityManager.TYPE_WIFI ? active
        : NetInfos.disconnected(TYPE_WIFI, false);
    sticky(app, new Intent(WifiManager.NETWORK_STATE_CHANGED_ACTION)
        .addFlags(Intent.FLAG_RECEIVER_REGISTERED_ONLY | Intent.FLAG_RECEIVER_REPLACE_PENDING)
        .putExtra(WifiManager.EXTRA_NETWORK_INFO, wifi));
    Intent conn = new Intent(ConnectivityManager.CONNECTIVITY_ACTION)
        .addFlags(Intent.FLAG_RECEIVER_REPLACE_PENDING);
    if (connected) {
      conn.putExtra(ConnectivityManager.EXTRA_NETWORK_INFO, active)
          .putExtra(ConnectivityManager.EXTRA_NETWORK_TYPE, active.getType());
    } else {
      conn.putExtra(ConnectivityManager.EXTRA_NETWORK_INFO, wifi)
          .putExtra(ConnectivityManager.EXTRA_NETWORK_TYPE, ConnectivityManager.TYPE_WIFI)
          .putExtra(ConnectivityManager.EXTRA_NO_CONNECTIVITY, true);
    }
    sticky(app, conn);
  }

  /**
   * WIFI_STATE_CHANGED with the state before it (Radios sends ENABLING or DISABLING before the switch, then the
   * network change sends the end state); a state sent again says UNKNOWN before it, as before.
   */
  static void wifiState(Context context, int state) {
    Context app = context.getApplicationContext() != null ? context.getApplicationContext() : context;
    int previous = lastWifiState != state ? lastWifiState : WIFI_STATE_UNKNOWN;
    lastWifiState = state;
    sticky(app, new Intent(ACTION_WIFI_STATE_CHANGED)
        .addFlags(Intent.FLAG_RECEIVER_REGISTERED_ONLY)
        .putExtra(EXTRA_WIFI_STATE, state)
        .putExtra(EXTRA_PREVIOUS_WIFI_STATE, previous));
  }

  /**
   * Kept as the action's sticky broadcast, and sent to the receivers registered for it now. With none (before
   * onCreate) it is only kept: Robolectric prints every broadcast it sends to stderr, and each test would print four.
   */
  @SuppressWarnings("deprecation")
  private static void sticky(Context app, Intent intent) {
    boolean listened = false;
    if (app instanceof Application a) {
      for (ShadowApplication.Wrapper w : Shadows.shadowOf(a).getRegisteredReceivers()) {
        if (w.intentFilter != null && w.intentFilter.matchAction(intent.getAction())) listened = true;
      }
    }
    if (!listened) {
      try {
        stickies().put(intent.getAction(), intent);
        return;
      } catch (ReflectiveOperationException | RuntimeException e) {
        // Robolectric's field moved: send it, as below
      }
    }
    app.sendStickyBroadcast(intent);  // Robolectric keeps it, then delivers it to the receivers registered now
  }

  @SuppressWarnings("unchecked")
  private static Map<String, Intent> stickies() throws ReflectiveOperationException {
    Object shadow = Shadow.extract(ShadowInstrumentation.getInstrumentation());
    Field f = ShadowInstrumentation.class.getDeclaredField("stickyIntents");
    f.setAccessible(true);
    return (Map<String, Intent>) f.get(shadow);
  }

  /** The action's sticky broadcast as it is now (apksim's, or one the app or a test sent since), or null. */
  static Intent lastSticky(String action) {
    try {
      return stickies().get(action);
    } catch (ReflectiveOperationException | RuntimeException e) {
      return null;
    }
  }

  /** The AudioManagers, one for each context, that hear of Bluetooth outputs: those with callbacks, or that sent a call to a headset. */
  static final class AudioListeners {
    private static final java.util.Set<ShadowSimAudioManager> ALL = java.util.Collections.newSetFromMap(new java.util.WeakHashMap<>());

    static synchronized void add(ShadowSimAudioManager m) {
      ALL.add(m);
    }

    static synchronized java.util.List<ShadowSimAudioManager> all() {
      return new java.util.ArrayList<>(ALL);
    }

    /** At a test's start: the last one's callbacks are over. */
    static synchronized void forget() {
      ALL.clear();
    }
  }

  /**
   * AudioService's side of volume: VOLUME_CHANGED_ACTION (and STREAM_MUTE_CHANGED_ACTION) when a stream's volume (or
   * mute) changes, as a volume control waits for after setStreamVolume (sent after the call returns, as the system
   * server's broadcast arrives), and the change applied to what is heard (issue 755, {@link StreamGains}).
   * In running instances only (test runs keep Robolectric's volumes): Robolectric kept them per AudioManager, so per
   * context, and its adjustStreamVolume set every stream to the new index, never lowered one below 1 and ignored
   * ADJUST_TOGGLE_MUTE; here every instance shares one state, each adjustment touches its stream alone and
   * adjustVolume / adjustSuggestedStreamVolume (volume keys, {@link VolumeKeys}) adjust it too.
   */
  @Implements(AudioManager.class)
  public static class ShadowSimAudioManager extends ShadowAudioManager {
    static final String VOLUME_CHANGED = "android.media.VOLUME_CHANGED_ACTION";
    static final String MUTE_CHANGED = "android.media.STREAM_MUTE_CHANGED_ACTION";
    // The first AudioManager's tables, which every later one takes (running instances).
    private static Object sharedVolumes;
    private static Map<Integer, Boolean> sharedMutes;

    @RealObject private AudioManager real;

    /** A running instance, where volume is shared and heard; test runs keep Robolectric's (read late: standbys). */
    static boolean running() {
      return System.getProperty("apksim.instrument") == null;
    }

    public ShadowSimAudioManager() {
      if (!running()) return;
      synchronized (ShadowSimAudioManager.class) {
        if (sharedVolumes == null) {
          sharedVolumes = ReflectionHelpers.getField(this, "streamStatus");
          Map<Integer, Boolean> mutes = ReflectionHelpers.getField(this, "streamsMuteState");
          sharedMutes = new java.util.concurrent.ConcurrentHashMap<>(mutes);  // the app's audio thread may read it
          // Every stream starts at its max, so sound is as loud as before until something lowers it (Robolectric
          // starts music at 7 of 15, which would now play at 47%).
          for (int stream : ALL_STREAMS) super.setStreamVolume(stream, super.getStreamMaxVolume(stream), 0);
        } else {
          ReflectionHelpers.setField(ShadowAudioManager.class, this, "streamStatus", sharedVolumes);
        }
        ReflectionHelpers.setField(ShadowAudioManager.class, this, "streamsMuteState", sharedMutes);
      }
    }

    /** AudioService broadcasts a ringer mode that changed, and keeps it for the next receiver. */
    @Implementation
    @Override
    protected void setRingerMode(int mode) {
      int before = getRingerMode();
      super.setRingerMode(mode);
      if (getRingerMode() == before) return;
      Context app = org.robolectric.RuntimeEnvironment.getApplication();
      if (app != null) new Handler(Looper.getMainLooper()).post(() -> ringer(app, mode));
    }

    @Implementation
    @Override
    protected void setStreamVolume(int stream, int index, int flags) {
      synchronized (ShadowSimAudioManager.class) {
        setLocked(stream, index, flags);
      }
    }

    private void setLocked(int stream, int index, int flags) {
      int before = super.getStreamVolume(stream);
      boolean muted = isStreamMute(stream);
      int max = getStreamMaxVolume(stream);
      if (running() && max > 0) index = Math.min(max, index);
      index = Math.max(getStreamMinVolume(stream), index);
      super.setStreamVolume(stream, index, flags);
      if (running()) {
        // As AudioService.onSetStreamVolume: a non-zero volume unmutes a muted stream, and 0 mutes it.
        boolean mute = super.getStreamVolume(stream) == 0;
        if (mute != muted) super.adjustStreamVolume(stream, mute ? AudioManager.ADJUST_MUTE : AudioManager.ADJUST_UNMUTE, flags);
      }
      apply(stream);
      changed(stream, before);
      muteChanged(stream, muted);
    }

    @Implementation
    @Override
    protected void adjustStreamVolume(int stream, int direction, int flags) {
      synchronized (ShadowSimAudioManager.class) {
        adjustLocked(stream, direction, flags);
      }
    }

    private void adjustLocked(int stream, int direction, int flags) {
      int before = super.getStreamVolume(stream);
      boolean muted = isStreamMute(stream);
      if (!running()) {
        super.adjustStreamVolume(stream, direction, flags);
      } else if (direction == AudioManager.ADJUST_TOGGLE_MUTE) {
        adjust(stream, muted ? AudioManager.ADJUST_UNMUTE : AudioManager.ADJUST_MUTE, before, muted, flags);
      } else {
        adjust(stream, direction, before, muted, flags);
      }
      changed(stream, before);
      muteChanged(stream, muted);
    }

    private void muteChanged(int stream, boolean before) {
      if (before == isStreamMute(stream)) return;
      send(new Intent(MUTE_CHANGED)
          .putExtra("android.media.EXTRA_VOLUME_STREAM_TYPE", stream)
          .putExtra("android.media.EXTRA_STREAM_VOLUME_MUTED", isStreamMute(stream)));
    }

    /** One adjustment as AudioService makes it (under the class lock, as every change is: the gain stays in step): raise unmutes, an index past the range stays where it is. */
    private void adjust(int stream, int direction, int before, boolean muted, int flags) {
      if (direction == AudioManager.ADJUST_RAISE || direction == AudioManager.ADJUST_LOWER) {
        if (direction == AudioManager.ADJUST_RAISE && muted) super.adjustStreamVolume(stream, AudioManager.ADJUST_UNMUTE, flags);
        int index = before + direction;
        if (index >= getStreamMinVolume(stream) && index <= getStreamMaxVolume(stream)) super.setStreamVolume(stream, index, flags);
      } else {
        super.adjustStreamVolume(stream, direction, flags);
      }
      apply(stream);
    }

    @Implementation
    protected void adjustSuggestedStreamVolume(int direction, int suggestedStream, int flags) {
      if (!running()) {
        Reflector.reflector(AudioManagerReflector.class, real).adjustSuggestedStreamVolume(direction, suggestedStream, flags);
        return;
      }
      adjustStreamVolume(suggestedStream == AudioManager.USE_DEFAULT_STREAM_TYPE ? AudioManager.STREAM_MUSIC : suggestedStream, direction, flags);
    }

    @Implementation
    protected void adjustVolume(int direction, int flags) {
      if (!running()) {
        Reflector.reflector(AudioManagerReflector.class, real).adjustVolume(direction, flags);
        return;
      }
      adjustSuggestedStreamVolume(direction, AudioManager.USE_DEFAULT_STREAM_TYPE, flags);
    }

    private void apply(int stream) {
      if (!running()) return;
      int max = getStreamMaxVolume(stream);
      if (max > 0) StreamGains.set(stream, isStreamMute(stream) ? 0f : (float) super.getStreamVolume(stream) / max);
    }

    /** As AudioService: by convention a muted stream's volume reads 0 (its index is kept for unmuting). */
    @Implementation
    @Override
    protected int getStreamVolume(int stream) {
      return running() && isStreamMute(stream) ? 0 : super.getStreamVolume(stream);
    }

    private void changed(int stream, int before) {
      int after = super.getStreamVolume(stream);
      if (after == before) return;  // as AudioService: only a change is broadcast
      send(new Intent(VOLUME_CHANGED)
          .putExtra("android.media.EXTRA_VOLUME_STREAM_TYPE", stream)
          .putExtra("android.media.EXTRA_VOLUME_STREAM_TYPE_ALIAS", stream)
          .putExtra("android.media.EXTRA_VOLUME_STREAM_VALUE", after)
          .putExtra("android.media.EXTRA_PREV_VOLUME_STREAM_VALUE", before));
    }

    // What the device has, where Robolectric has nothing until a test says so: a setter below marks its value as the
    // test's, and then Robolectric's answer stands, an empty list too.
    private boolean minVolumeSet, outputsSet, inputsSet, callDevicesSet;

    /** A call and an alarm cannot be silenced: 1, as AudioService.MIN_STREAM_VOLUME. */
    @Implementation
    @Override
    protected int getStreamMinVolume(int stream) {
      int min = super.getStreamMinVolume(stream);
      boolean one = stream == AudioManager.STREAM_VOICE_CALL || stream == AudioManager.STREAM_ALARM;
      return one && min == 0 && !minVolumeSet ? 1 : min;
    }

    @Override
    public void setStreamMinVolume(int min) {
      minVolumeSet = true;
      super.setStreamMinVolume(min);
    }

    @Implementation
    @Override
    protected boolean isBluetoothA2dpOn() {
      return super.isBluetoothA2dpOn() || ClassicBluetooth.media() != null;
    }

    /** The output's rate and buffer, which audio engines size theirs by: AudioSystem's natives have neither here. */
    @Implementation
    protected String getProperty(String key) {
      if (AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE.equals(key)) return Integer.toString(AudioDevices.SAMPLE_RATE);
      if (AudioManager.PROPERTY_OUTPUT_FRAMES_PER_BUFFER.equals(key)) return Integer.toString(AudioDevices.FRAMES_PER_BUFFER);
      return Reflector.reflector(AudioManagerReflector.class, real).getProperty(key);
    }

    @Implementation
    @Override
    public AudioDeviceInfo[] getDevices(int flags) {
      AudioDeviceInfo[] set = super.getDevices(flags);
      boolean outputs = !outputsSet && (flags & AudioManager.GET_DEVICES_OUTPUTS) != 0;
      boolean mic = !inputsSet && (flags & AudioManager.GET_DEVICES_INPUTS) != 0 && Microphone.present();
      if (!outputs && !mic) return set;
      java.util.List<AudioDeviceInfo> all = new java.util.ArrayList<>(java.util.Arrays.asList(set));
      if (outputs) {
        all.addAll(AudioDevices.outputs());
        all.addAll(ClassicBluetooth.outputs(true));
      }
      if (mic) all.add(AudioDevices.microphone());
      return all.toArray(new AudioDeviceInfo[0]);
    }

    @Override
    public void setOutputDevices(java.util.List<AudioDeviceInfo> devices) {
      outputsSet = true;
      super.setOutputDevices(devices);
    }

    @Override
    public void addOutputDevice(AudioDeviceInfo device, boolean notify) {
      outputsSet = true;
      super.addOutputDevice(device, notify);
    }

    @Override
    public void removeOutputDevice(AudioDeviceInfo device, boolean notify) {
      outputsSet = true;
      super.removeOutputDevice(device, notify);
    }

    @Override
    public void setInputDevices(java.util.List<AudioDeviceInfo> devices) {
      inputsSet = true;
      super.setInputDevices(devices);
    }

    @Override
    public void addInputDevice(AudioDeviceInfo device, boolean notify) {
      inputsSet = true;
      super.addInputDevice(device, notify);
    }

    @Override
    public void removeInputDevice(AudioDeviceInfo device, boolean notify) {
      inputsSet = true;
      super.removeInputDevice(device, notify);
    }

    /** What plays these attributes: a call the communication device, the rest Bluetooth headphones or the speaker. */
    @Implementation(minSdk = 33)
    @Override
    protected java.util.List<AudioDeviceInfo> getAudioDevicesForAttributes(AudioAttributes attributes) {
      java.util.List<AudioDeviceInfo> set = super.getAudioDevicesForAttributes(attributes);
      if (outputsSet || !set.isEmpty()) return set;
      boolean call = attributes.getUsage() == AudioAttributes.USAGE_VOICE_COMMUNICATION;
      AudioDeviceInfo headphones = call ? null : ClassicBluetooth.media();
      AudioDeviceInfo to = call ? getCommunicationDevice() : headphones != null ? headphones : AudioDevices.speaker();
      return to == null ? set : java.util.List.of(to);
    }

    @Implementation(minSdk = 31)
    @Override
    protected java.util.List<AudioDeviceInfo> getAvailableCommunicationDevices() {
      if (callDevicesSet) return super.getAvailableCommunicationDevices();
      java.util.List<AudioDeviceInfo> all = new java.util.ArrayList<>(AudioDevices.outputs());
      all.addAll(ClassicBluetooth.outputs(false));
      return all;
    }

    @Override
    public void setAvailableCommunicationDevices(java.util.List<AudioDeviceInfo> devices) {
      callDevicesSet = true;
      super.setAvailableCommunicationDevices(devices);
    }

    @Override
    public void addAvailableCommunicationDevice(AudioDeviceInfo device, boolean notify) {
      callDevicesSet = true;
      super.addAvailableCommunicationDevice(device, notify);
    }

    @Override
    public void removeAvailableCommunicationDevice(AudioDeviceInfo device, boolean notify) {
      callDevicesSet = true;
      super.removeAvailableCommunicationDevice(device, notify);
    }

    /** The device the app chose; with none chosen the speaker while speakerphone is on, else the device's own choice. */
    @Implementation(minSdk = 31)
    @Override
    protected AudioDeviceInfo getCommunicationDevice() {
      AudioDeviceInfo chosen = super.getCommunicationDevice();
      if (chosen != null || callDevicesSet) return chosen;
      return isSpeakerphoneOn() ? AudioDevices.speaker() : AudioDevices.forCall();
    }

    /**
     * Speakerphone and the communication device are one choice, as in AudioDeviceBroker: choosing the speaker turns
     * speakerphone on, another device turns it off; setSpeakerphoneOn(true) replaces the device chosen before, and false ends the
     * speaker's choice only, so a headset chosen stays; listeners
     * hear of the device when it changes, on their executors.
     */
    @Implementation(minSdk = 31)
    @Override
    protected boolean setCommunicationDevice(AudioDeviceInfo device) {
      AudioDeviceInfo before = getCommunicationDevice();
      if (!super.setCommunicationDevice(device)) return false;
      if (device != null && device.getType() == AudioDeviceInfo.TYPE_BLUETOOTH_SCO) {
        AudioListeners.add(this);
      }
      super.setSpeakerphoneOn(device != null && device.getType() == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER);
      callDeviceChanged(before);
      return true;
    }

    @Implementation(minSdk = 31)
    @Override
    protected void clearCommunicationDevice() {
      AudioDeviceInfo before = getCommunicationDevice();
      super.clearCommunicationDevice();
      super.setSpeakerphoneOn(false);
      callDeviceChanged(before);
    }

    @Implementation
    @Override
    protected void setSpeakerphoneOn(boolean on) {
      AudioDeviceInfo before = getCommunicationDevice();
      AudioDeviceInfo chosen = super.getCommunicationDevice();
      if (on || chosen != null && chosen.getType() == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) super.clearCommunicationDevice();
      super.setSpeakerphoneOn(on);
      callDeviceChanged(before);
    }

    /** The devices there are, posted to the handler (the main thread's without one) as AudioManager does; Robolectric calls from in here. */
    @Implementation
    @Override
    protected void registerAudioDeviceCallback(AudioDeviceCallback callback, Handler handler) {
      java.util.Set<AudioDeviceCallback> callbacks = ReflectionHelpers.getField(this, "audioDeviceCallbacks");
      if (callback == null || !callbacks.add(callback)) return;
      AudioDeviceInfo[] now = getDevices(AudioManager.GET_DEVICES_ALL);
      Handler h = handler != null ? handler : new Handler(Looper.getMainLooper());
      deviceCallbacks.put(callback, h);
      AudioListeners.add(this);
      h.post(() -> callback.onAudioDevicesAdded(now));
    }

    @Implementation
    @Override
    protected void unregisterAudioDeviceCallback(AudioDeviceCallback callback) {
      super.unregisterAudioDeviceCallback(callback);
      deviceCallbacks.remove(callback);
    }

    /** With the handler each is called on. */
    private final java.util.Map<AudioDeviceCallback, Handler> deviceCallbacks = new java.util.concurrent.ConcurrentHashMap<>();

    /** A Bluetooth output came or went, by now: the callbacks hear of it, and a call no longer goes to one that went. */
    static void outputs(boolean added, AudioDeviceInfo device) {
      AudioDeviceInfo[] one = {device};
      for (ShadowSimAudioManager m : AudioListeners.all()) {
        if (!added && m.chosen() == device) m.clearCommunicationDevice();
        m.deviceCallbacks.forEach((callback, handler) -> handler.post(() -> {
          if (!m.deviceCallbacks.containsKey(callback)) return;  // unregistered meanwhile
          if (added) callback.onAudioDevicesAdded(one);
          else callback.onAudioDevicesRemoved(one);
        }));
      }
    }

    private AudioDeviceInfo chosen() {
      return super.getCommunicationDevice();
    }

    private void callDeviceChanged(AudioDeviceInfo before) {
      AudioDeviceInfo now = getCommunicationDevice();
      if (!java.util.Objects.equals(before, now)) callOnCommunicationDeviceChangedListeners(now);
    }

    @ForType(AudioManager.class)
    interface AudioManagerReflector {
      @Direct
      String getProperty(String key);

      @Direct
      void adjustSuggestedStreamVolume(int direction, int suggestedStream, int flags);

      @Direct
      void adjustVolume(int direction, int flags);
    }

    private static void send(Intent intent) {
      intent.addFlags(Intent.FLAG_RECEIVER_REGISTERED_ONLY);
      Context app = org.robolectric.RuntimeEnvironment.getApplication();
      if (app != null) new Handler(Looper.getMainLooper()).post(() -> app.sendBroadcast(intent));
    }
  }
}
