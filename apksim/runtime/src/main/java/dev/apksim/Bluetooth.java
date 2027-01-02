package dev.apksim;

import android.app.Application;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothProfile;
import android.content.AttributionSource;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.provider.Settings;
import java.time.Duration;
import java.util.Set;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowBluetoothAdapter;

/**
 * The Bluetooth adapter, on as an emulator boots (Robolectric's adapter has state 0, neither on nor off, so
 * isEnabled() was false and nothing could turn it on). Off at launch with {@code --bluetooth off}; switched with the
 * `bluetooth on|off|toggle` command, `adb shell svc bluetooth enable|disable`, `cmd bluetooth_manager
 * enable|disable`, `settings put global bluetooth_on 1|0` and the app's own BluetoothAdapter.enable()/disable()
 * (ShadowSimBluetoothAdapter), each going TURNING_ON then ON (TURNING_OFF then OFF) with an ACTION_STATE_CHANGED
 * broadcast for each step, as a device sends them, and Settings.Global.BLUETOOTH_ON following. The adapter's state is
 * the only record of whether it is on: nothing here keeps a copy that could go stale. A device without
 * android.hardware.bluetooth (`--feature android.hardware.bluetooth=false`) has no adapter: getDefaultAdapter() and
 * BluetoothManager.getAdapter() are null. The adapter's name is Build.MODEL (--build MODEL=...) and its address
 * 02:00:00:00:00:00, what a device tells an app without LOCAL_MAC_ADDRESS. Its LE scanner is the framework's (non-null:
 * BLE scanning stays available while Bluetooth is off, as Robolectric's adapter says), and scans and GATT connections
 * reach apksim's scripted peripherals (dev.apksim.ble.Ble, `--ble`, docs/ble.md). Headphones and other classic devices
 * are ClassicBluetooth's. Set
 * before Application.onCreate, so per test in a test run, where Robolectric's reset brings a new adapter: each test
 * starts with the launch's state.
 */
public final class Bluetooth {
  private Bluetooth() {}

  private static boolean launchState() {
    String v = System.getProperty("apksim.bluetooth", "on").trim().toLowerCase(java.util.Locale.ROOT);
    return !(v.equals("off") || v.equals("false") || v.equals("0") || v.equals("disabled"));
  }

  private static volatile Application pendingApp;

  /** At the application's (a test's) start: the launch's state (lazy unless --bluetooth/--ble is set). */
  static void beforeApplicationOnCreate(Application app) {
    ClassicBluetooth.reset(app);
    SystemBroadcasts.AudioListeners.forget();
    boolean explicit = System.getProperty("apksim.bluetooth") != null || System.getProperty("apksim.ble") != null;
    if (explicit || TestActivities.testRun()) {
      pendingApp = null;
      apply(app, launchState());
      dev.apksim.ble.Ble.reset(app);  // the launch's BLE peripherals (--ble), nothing connected or scanning
    } else {
      pendingApp = app;
      boolean hasBt = app.getPackageManager().hasSystemFeature(PackageManager.FEATURE_BLUETOOTH);
      Settings.Global.putInt(app.getContentResolver(), Settings.Global.BLUETOOTH_ON, hasBt ? 1 : 0);
    }
  }

  /** Completes deferred Bluetooth/BLE initialization on first BluetoothManager / BluetoothAdapter / command use. */
  static void ensureInitialized() {
    Application app = pendingApp;
    if (app == null) return;
    synchronized (Bluetooth.class) {
      app = pendingApp;
      if (app == null) return;
      pendingApp = null;
      apply(app, launchState());
      dev.apksim.ble.Ble.reset(app);
    }
  }

  /** The device's features changed (`device` switched kinds): Bluetooth or none, an adapter keeping its state. */
  static void featuresChanged(Application app) {
    if (pendingApp != null) {
      boolean hasBt = app.getPackageManager().hasSystemFeature(PackageManager.FEATURE_BLUETOOTH);
      Settings.Global.putInt(app.getContentResolver(), Settings.Global.BLUETOOTH_ON, hasBt ? 1 : 0);
      return;
    }
    apply(app, null);
  }

  /**
   * Held for each whole switch: the adapter's state and, queued in order, what it broadcasts and the bluetooth_on it
   * writes, so a switch on one thread (the app's enable()/disable(), on whatever thread it calls them) and one on
   * another (the shell and control commands, on the main thread) never leave the adapter on with the setting 0 once
   * the queue is sent. Never held while broadcasting or writing the setting, whose receivers and observers may call
   * back into the adapter from another thread.
   */
  private static final Object LOCK = new Object();

  /** Broadcasts and setting writes the switches decided on, oldest first. Guarded by LOCK. */
  private static final java.util.ArrayDeque<Runnable> pending = new java.util.ArrayDeque<>();

  /** Whether a thread is sending what is pending (flush): the only one, so they go out in order. Guarded by LOCK. */
  private static boolean draining;

  /** The adapter there or not (its feature), in state [on], or (null) in the state it has. */
  private static void apply(Application app, Boolean on) {
    synchronized (LOCK) {
      boolean supported = supported(app);
      ShadowBluetoothAdapter.setIsBluetoothSupported(supported);
      if (!supported) {
        writeSetting(app, false);
      } else {
        BluetoothAdapter a = BluetoothAdapter.getDefaultAdapter();
        ShadowBluetoothAdapter s = Shadow.extract(a);
        int state = a.getState();
        // An adapter never set up (the device had no Bluetooth until now) starts as the launch asked.
        boolean want = on != null ? on : state == 0 ? launchState() : isOn(state);
        if (state == 0 || want != isOn(state)) s.setState(want ? BluetoothAdapter.STATE_ON : BluetoothAdapter.STATE_OFF);
        s.setAddress("02:00:00:00:00:00");
        PermissionGuards.withoutBluetoothCheck(() -> a.setName(Build.MODEL));
        writeSetting(app, want);
      }
    }
    flush();
  }

  private static boolean isOn(int state) {
    return state == BluetoothAdapter.STATE_ON || state == BluetoothAdapter.STATE_TURNING_ON;
  }

  private static boolean supported(Application app) {
    return app.getPackageManager().hasSystemFeature(PackageManager.FEATURE_BLUETOOTH);
  }

  private static final String USAGE = "usage: bluetooth [on|off|toggle | devices | connect|pair ADDR ... | disconnect ADDR | forget ADDR | battery ADDR N | rfcomm ...]";

  /**
   * bluetooth [on|off|toggle]: the state, or a switch to another; or what ClassicBluetooth's paired devices do. Main thread
   * (or a test run's test thread).
   */
  static String command(String[] a) {
    ensureInitialized();
    Application app = RuntimeEnvironment.getApplication();
    String op = a.length > 1 ? a[1] : "";
    if (op.isEmpty()) return status(app);
    boolean devices = op.matches("devices|connect|pair|disconnect|forget|battery|rfcomm");
    if (!devices && !op.matches("on|enable|1|off|disable|0|toggle")) return Answers.failed(USAGE);
    if (!supported(app)) return Answers.failed("error: the device has no Bluetooth (android.hardware.bluetooth is off)");
    if (devices) return ClassicBluetooth.DEVICES.command(a);
    boolean want;
    synchronized (LOCK) {
      // The adapter's own state, which the app may have changed (enable()/disable()), read and switched in one go.
      want = op.equals("toggle") ? !BluetoothAdapter.getDefaultAdapter().isEnabled() : op.matches("on|enable|1");
      switchTo(app, want);
    }
    flush();
    return "ok (" + (want ? "on" : "off") + ")";
  }

  static String status(Application app) {
    if (!supported(app)) return "none (no android.hardware.bluetooth)";
    BluetoothAdapter a = BluetoothAdapter.getDefaultAdapter();
    return PermissionGuards.withoutBluetoothCheck(() ->
        (a.isEnabled() ? "on" : "off") + " (" + stateName(a.getState()) + ", name " + a.getName() + ", address "
            + a.getAddress() + ")");
  }

  /** Switches the adapter (see switchTo), from any thread. */
  static void set(Application app, boolean want) {
    synchronized (LOCK) {
      switchTo(app, want);
    }
    flush();
  }

  /**
   * Switches the adapter, queueing a broadcast for each step: TURNING_ON then ON, or TURNING_OFF then OFF.
   * bluetooth_on is set to [want] even when the adapter is in that state already (it may have been written behind the
   * adapter's back). Under LOCK; the caller flushes after releasing it.
   */
  private static void switchTo(Application app, boolean want) {
    BluetoothAdapter a = BluetoothAdapter.getDefaultAdapter();
    ShadowBluetoothAdapter s = Shadow.extract(a);
    int now = a.getState();
    int target = want ? BluetoothAdapter.STATE_ON : BluetoothAdapter.STATE_OFF;
    if (now != target) {
      for (int step : new int[] {want ? BluetoothAdapter.STATE_TURNING_ON : BluetoothAdapter.STATE_TURNING_OFF, target}) {
        s.setState(step);
        Intent intent = new Intent(BluetoothAdapter.ACTION_STATE_CHANGED)
            .putExtra(BluetoothAdapter.EXTRA_STATE, step)
            .putExtra(BluetoothAdapter.EXTRA_PREVIOUS_STATE, now);
        // The BLE stack is up (or down: scans stop, connections drop) before STATE_ON (STATE_OFF) is broadcast, so a
        // receiver that scans or connects at once finds it in the state the broadcast says.
        if (step == target) {
          pending.add(() -> dev.apksim.ble.Ble.adapterSwitched(want));
          if (!want) pending.add(() -> ClassicBluetooth.DEVICES.adapterOff());
        }
        pending.add(() -> app.sendBroadcast(intent));
        if (step == target) pending.add(() -> ClassicBluetooth.switched(want));
        now = step;
      }
    }
    writeSetting(app, want);
  }

  /**
   * bluetooth_on decided now (under LOCK), written on the flush, in the switches' order, so the last switch's value is
   * the one left. Not under LOCK: Robolectric's Settings.Global.putInt calls the setting's observers on the writing
   * thread (a handler-less ContentObserver at once), and one that waits for a thread switching the adapter deadlocked.
   */
  private static void writeSetting(Application app, boolean value) {
    pending.add(() -> Settings.Global.putInt(app.getContentResolver(), Settings.Global.BLUETOOTH_ON, value ? 1 : 0));
  }

  /**
   * Sends what the switches queued, oldest first, holding no lock while a receiver or observer runs. One thread drains
   * at a time; a switch made while another thread drains (or from inside a callback of this one) leaves its items to
   * that drainer and returns at once, so a callback that waits for a thread switching the adapter cannot deadlock.
   */
  private static void flush() {
    synchronized (LOCK) {
      if (draining) return;
      draining = true;
    }
    boolean done = false;
    try {
      while (true) {
        Runnable r;
        synchronized (LOCK) {
          r = pending.poll();
          if (r == null) {
            draining = false;
            done = true;
            return;
          }
        }
        r.run();
      }
    } finally {
      // A callback that threw: the next switch drains what is left.
      if (!done) {
        synchronized (LOCK) {
          draining = false;
        }
      }
    }
  }


  static String stateName(int state) {
    return switch (state) {  // BluetoothAdapter's (the framework jar's fields are not compile-time constants)
      case 10 -> "STATE_OFF";
      case 11 -> "STATE_TURNING_ON";
      case 12 -> "STATE_ON";
      case 13 -> "STATE_TURNING_OFF";
      default -> "state " + state;
    };
  }

  /**
   * The app's own BluetoothAdapter.enable()/disable() (and Robolectric's setEnabled, which calls them) go through the
   * same switch, with its broadcasts and setting: Robolectric's shadow only set the state. Allowed whatever the app
   * targets (a device returns false to apps targeting 33+), as Robolectric allowed it. Robolectric's own resetter
   * (ShadowBluetoothAdapter.reset, which its generated Shadows.reset calls) still runs between tests.
   */
  @Implements(BluetoothAdapter.class)
  public static class ShadowSimBluetoothAdapter extends ShadowBluetoothAdapter {
    static {
      ensureInitialized();
    }

    private static AttributionSource source() {
      return RuntimeEnvironment.getApplication().getAttributionSource();
    }

    private static void connect(String op) {
      dev.apksim.ble.Ble.enforceConnect(op, source());
    }

    private static void scan(String op) {
      dev.apksim.ble.Ble.enforceScan(op, source());
    }

    @Implementation
    @Override
    protected boolean enable() {
      connect("enable");
      set(RuntimeEnvironment.getApplication(), true);
      return true;
    }

    @Implementation
    @Override
    protected boolean disable() {
      connect("disable");
      set(RuntimeEnvironment.getApplication(), false);
      return true;
    }

    @Implementation
    @Override
    protected boolean disable(boolean persist) {
      return disable();
    }

    @Implementation
    @Override
    protected String getName() {
      connect("getName");
      return super.getName();
    }

    @Implementation
    @Override
    protected String getAddress() {
      connect("getAddress");
      return super.getAddress();
    }

    @Implementation
    @Override
    protected Set<BluetoothDevice> getBondedDevices() {
      connect("getBondedDevices");
      Set<BluetoothDevice> bonded = super.getBondedDevices();
      java.util.List<BluetoothDevice> paired = ClassicBluetooth.paired();
      if (paired.isEmpty() || !isEnabled()) return bonded;
      Set<BluetoothDevice> all = bonded == null ? new java.util.HashSet<>() : new java.util.HashSet<>(bonded);
      all.addAll(paired);
      return all;
    }

    @Implementation
    @Override
    protected boolean setName(String name) {
      connect("setName");
      return super.setName(name);
    }

    @Implementation
    @Override
    protected int getScanMode() {
      scan("getScanMode");
      return super.getScanMode();
    }

    @Implementation
    @Override
    protected boolean isDiscovering() {
      scan("isDiscovering");
      return super.isDiscovering();
    }

    @Implementation
    @Override
    protected boolean startDiscovery() {
      scan("startDiscovery");
      return super.startDiscovery();
    }

    @Implementation
    @Override
    protected boolean cancelDiscovery() {
      scan("cancelDiscovery");
      return super.cancelDiscovery();
    }

    /** API 33+: the framework getter returns a Duration; Robolectric shadows it as getDiscoverableTimeoutT. */
    @Implementation
    protected Duration getDiscoverableTimeoutT() {
      scan("getDiscoverableTimeout");
      return super.getDiscoverableTimeoutT();
    }

    @Implementation
    protected int getMaxConnectedAudioDevices() {
      connect("getMaxConnectedAudioDevices");
      return -1;
    }

    @Implementation
    @Override
    protected int getProfileConnectionState(int profile) {
      connect("getProfileConnectionState");
      return !ClassicBluetooth.DEVICES.connected(profile).isEmpty() ? BluetoothProfile.STATE_CONNECTED : super.getProfileConnectionState(profile);
    }

    /** A2DP's and HFP's proxies list ClassicBluetooth's devices; the other profiles stay Robolectric's. */
    @Implementation
    @Override
    protected boolean getProfileProxy(Context context, BluetoothProfile.ServiceListener listener, int profile) {
      boolean audio = profile == BluetoothProfile.A2DP || profile == BluetoothProfile.HEADSET;
      if (!audio || context == null || listener == null) return super.getProfileProxy(context, listener, profile);
      return ClassicBluetooth.proxy(listener, profile);
    }

    @Implementation
    @Override
    protected void closeProfileProxy(int profile, BluetoothProfile proxy) {
      if (profile == BluetoothProfile.A2DP || profile == BluetoothProfile.HEADSET) ClassicBluetooth.close(proxy);
      else super.closeProfileProxy(profile, proxy);
    }

    /** The system side of BluetoothGatt and BluetoothLeScanner: apksim's scripted peripherals (Ble). */
    @Implementation
    @Override
    protected android.bluetooth.IBluetoothGatt getBluetoothGatt() {
      return dev.apksim.ble.Ble.gattService();
    }

    @Implementation
    protected android.bluetooth.IBluetoothScan getBluetoothScan() {
      return dev.apksim.ble.Ble.scanService();
    }

    /** As a phone's controller: filtering and batching in hardware, so every ScanSettings callback type is allowed. */
    @Implementation
    protected boolean isOffloadedFilteringSupported() {
      return isEnabled();
    }

    @Implementation
    protected boolean isOffloadedScanBatchingSupported() {
      return isEnabled();
    }
  }
}
