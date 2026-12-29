package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/** One simulated controller per guest. No host radio or identifiers are used. */
final class Bluetooth {
  static final Set<String> FEATURES = Set.of("android.hardware.bluetooth", "android.hardware.bluetooth_le");
  static final String ADAPTER = "Landroid/bluetooth/BluetoothAdapter;", MANAGER = "Landroid/bluetooth/BluetoothManager;";
  static final String DEVICE = "Landroid/bluetooth/BluetoothDevice;", STRING = "Ljava/lang/String;";
  static final String PROFILE = "Landroid/bluetooth/BluetoothProfile;", LISTENER = "Landroid/bluetooth/BluetoothProfile$ServiceListener;";
  static final String AUDIO = "Landroid/bluetooth/BluetoothA2dp;";
  private static final int A2DP = 2;
  private static final Pattern ADDRESS = Pattern.compile("(?:[A-F0-9]{2}:){5}[A-F0-9]{2}");
  private static final String LOCAL = "02:00:00:00:00:00";
  private static final String ACTION = "android.bluetooth.adapter.action.", EXTRA = "android.bluetooth.adapter.extra.";
  private final Vm vm;
  private volatile boolean on = true;
  private volatile String name;
  private volatile boolean discovering;
  private int search;
  private final BleScanner le;
  private final Map<Obj, Object> audio = new LinkedHashMap<>();

  private Bluetooth(Vm vm) {
    this.vm = vm;
    le = new BleScanner(vm);
  }

  private static Bluetooth of(Vm vm) { return vm.state(Bluetooth.class, Bluetooth::new); }
  static void initial(Vm vm, boolean value) { of(vm).on = value; }
  static boolean enabled(Vm vm) { return of(vm).on; }
  static boolean address(String text) { return text != null && ADDRESS.matcher(text).matches(); }
  static String localName(Vm vm) { return of(vm).name(); }
  private String name() { return name != null ? name : (String) vm.callField("Landroid/os/Build;", "MODEL", STRING); }

  private void state(int before, int after) {
    Broadcasts.of(vm).bluetooth(ACTION + "STATE_CHANGED", Map.of(EXTRA + "PREVIOUS_STATE", before, EXTRA + "STATE", after));
  }

  private boolean switchTo(Boolean request) {
    boolean want;
    synchronized (this) {
      want = request == null ? !on : request;
      if (want != on) {
        int intermediate = want ? 11 : 13;
        state(on ? 12 : 10, intermediate);
        on = want;
        if (!on) {
          discovery(false);
          le.stopAll();
        }
        state(intermediate, on ? 12 : 10);
        for (Obj proxy : audio.keySet()) notifyAudio(proxy, on);
      }
    }
    // The setting reads the controller directly. Never hold its lock while notifying observers.
    DeviceSettings.changed(vm, "global", "bluetooth_on");
    return want;
  }

  // The listener connects to the phone's profile service. There is no paired speaker. While the
  // controller is off, requests wait for the next enable and a previously bound service disconnects.
  private synchronized int bind(Object context, Object listener, int profile) {
    if (context == null || listener == null || profile != A2DP) return 0;
    // Older callers need the install-time permission even to bind. On S+ the device queries
    // themselves need BLUETOOTH_CONNECT, independently of the service callback.
    if (vm.framework.targetSdk() < 31) need(vm, false);
    Obj proxy = vm.allocate(AUDIO);
    audio.put(proxy, listener);
    if (on) notifyAudio(proxy, true);
    return 1;
  }

  private void notifyAudio(Obj proxy, boolean connected) {
    vm.framework.loopers.postMain(() -> {
      Object listener;
      synchronized (this) { listener = audio.get(proxy); }
      if (listener == null) return; // closed before the main looper reached this callback
      if (connected) vm.call(listener, "onServiceConnected", "(I" + PROFILE + ")V", A2DP, proxy);
      else vm.call(listener, "onServiceDisconnected", "(I)V", A2DP);
    });
  }

  private synchronized int discovery(boolean start) {
    if (start && (!on || discovering)) return 0;
    if (discovering == start) return 1;
    discovering = start;
    int generation = ++search;
    Broadcasts.of(vm).bluetooth(ACTION + (start ? "DISCOVERY_STARTED" : "DISCOVERY_FINISHED"), Map.of());
    // Classic inquiry has no peers on this device. BLE advertisements are handled separately.
    if (start) vm.framework.loopers.postMain(() -> {
      synchronized (this) { if (search == generation) discovery(false); }
    }, 12_000);
    return 1;
  }

  static String command(Vm vm, String arg) {
    Bluetooth radio = of(vm);
    Boolean requested;
    switch (arg.trim()) {
      case "", "status" -> {
        return (radio.on ? "on (STATE_ON" : "off (STATE_OFF") + ", name " + radio.name() + ", address " + LOCAL + ")";
      }
      case "toggle" -> requested = null;
      case "on", "enable", "1" -> requested = true;
      case "off", "disable", "0" -> requested = false;
      default -> { return "error: usage: bluetooth [on|off|toggle]"; }
    }
    return radio.switchTo(requested) ? "ok (on)" : "ok (off)";
  }

  static String ble(Vm vm, String arg) { return of(vm).le.command(arg); }

  static boolean allowed(Vm vm, boolean scan) {
    return vm.framework.context.permission(permission(vm, scan)) == 0;
  }

  private static String permission(Vm vm, boolean scan) {
    String suffix = vm.framework.targetSdk() >= 31 ? (scan ? "_SCAN" : "_CONNECT") : (scan ? "_ADMIN" : "");
    return "android.permission.BLUETOOTH" + suffix;
  }

  static void need(Vm vm, boolean scan) {
    if (!allowed(vm, scan)) throw new Vm.Thrown(new SecurityException("requires " + permission(vm, scan)));
  }

  record Remote(String address) implements Vm.Data {
    @Override public String toString() { return address; }
  }

  static Obj device(Vm vm, String address) {
    if (!address(address)) throw new Vm.Thrown(new IllegalArgumentException("Invalid Bluetooth address"));
    Obj device = vm.allocate(DEVICE);
    device.data = new Remote(address);
    return device;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] args) {
    if (owner.equals(MANAGER)) {
      switch (method) {
        case "getAdapter()" + ADAPTER -> { return vm.framework.context.instance(ADAPTER); }
        case "getConnectedDevices(I)Ljava/util/List;", "getDevicesMatchingConnectionStates(I[I)Ljava/util/List;",
             "getConnectionState(" + DEVICE + "I)I" -> {
          need(vm, false);
          int profile = (int) args[method.startsWith("getConnectionState") ? 1 : 0];
          if (profile != 7 && profile != 8) throw new Vm.Thrown(new IllegalArgumentException("Unsupported profile " + profile));
          int[] states = method.startsWith("getDevicesMatching") ? (int[]) args[1] : new int[]{2};
          var devices = profile == 7 ? of(vm).le.gatt.matching(states) : new ArrayList<>();
          return method.startsWith("getConnectionState") ? (devices.contains(args[0]) ? 2 : 0) : devices;
        }
      }
    }
    if (owner.equals(ADAPTER)) return of(vm).adapter(method, args);
    if (owner.equals(AUDIO) || owner.equals(PROFILE) && self != null && self.type.equals(AUDIO)) {
      switch (method) {
        case "getConnectedDevices()Ljava/util/List;", "getDevicesMatchingConnectionStates([I)Ljava/util/List;" -> {
          need(vm, false);
          return new ArrayList<>();
        }
        case "getConnectionState(" + DEVICE + ")I", "isA2dpPlaying(" + DEVICE + ")Z" -> { need(vm, false); return 0; }
      }
    }
    if (owner.equals(DEVICE) && self != null && self.data instanceof Remote r) {
      if (method.startsWith("connectGatt(")) return of(vm).le.gatt.call(owner, method, self, args);
      switch (method) {
        case "getAddress()" + STRING, "toString()" + STRING -> { return r.address; }
        case "hashCode()I" -> { return r.hashCode(); }
        case "equals(Ljava/lang/Object;)Z" -> { return self.equals(args[0]) ? 1 : 0; }
        case "getName()" + STRING, "getAlias()" + STRING -> { need(vm, false); return of(vm).le.name(r.address); }
        case "getType()I" -> { need(vm, false); return of(vm).le.name(r.address) == null ? 0 : 2; }
        case "getBondState()I" -> { need(vm, false); return 10; } // BOND_NONE
      }
    }
    if (owner.startsWith("Landroid/bluetooth/BluetoothGatt")) return of(vm).le.gatt.call(owner, method, self, args);
    if (owner.startsWith("Landroid/bluetooth/le/")) return of(vm).le.call(owner, method, self, args);
    return Platform.MISSING;
  }

  private Object adapter(String method, Object[] args) {
    switch (method) {
      case "getDefaultAdapter()" + ADAPTER -> { return vm.framework.context.instance(ADAPTER); }
      case "isEnabled()Z" -> { return on ? 1 : 0; }
      case "getState()I" -> { return on ? 12 : 10; }
      case "enable()Z", "disable()Z", "disable(Z)Z" -> {
        need(vm, false);
        switchTo(method.equals("enable()Z"));
        return 1;
      }
      case "getAddress()" + STRING -> { need(vm, false); return LOCAL; }
      case "getName()" + STRING -> { need(vm, false); return name(); }
      case "setName(" + STRING + ")Z" -> {
        need(vm, false);
        if (!on || args[0] == null) return 0;
        String value = (String) args[0];
        name = value;
        Broadcasts.of(vm).bluetooth(ACTION + "LOCAL_NAME_CHANGED", Map.of(EXTRA + "LOCAL_NAME", value));
        return 1;
      }
      case "getBondedDevices()Ljava/util/Set;" -> { need(vm, false); return Set.of(); }
      case "getScanMode()I" -> { need(vm, true); return on ? 21 : 20; }
      case "isDiscovering()Z" -> { need(vm, true); return discovering ? 1 : 0; }
      case "startDiscovery()Z", "cancelDiscovery()Z" -> { need(vm, true); return discovery(method.startsWith("start")); }
      case "getDiscoverableTimeout()Ljava/time/Duration;" -> { need(vm, true); return null; } // not discoverable
      case "getMaxConnectedAudioDevices()I" -> { need(vm, false); return -1; } // no audio controller
      case "getProfileProxy(Landroid/content/Context;" + LISTENER + "I)Z" -> {
        return bind(args[0], args[1], (int) args[2]);
      }
      case "closeProfileProxy(I" + PROFILE + ")V", "closeProfileProxy(" + PROFILE + ")V" -> {
        synchronized (this) { audio.remove(args[args.length - 1]); }
        return null;
      }
      case "getProfileConnectionState(I)I" -> {
        need(vm, false);
        return (int) args[0] == 7 && !le.gatt.matching(new int[]{2}).isEmpty() ? 2 : 0;
      }
      case "checkBluetoothAddress(" + STRING + ")Z" -> { return address((String) args[0]) ? 1 : 0; }
      case "getRemoteDevice(" + STRING + ")" + DEVICE -> { return device(vm, (String) args[0]); }
      case "getRemoteDevice([B)" + DEVICE -> {
        if (!(args[0] instanceof byte[] raw) || raw.length != 6) throw new Vm.Thrown(new IllegalArgumentException("expected six address bytes"));
        return device(vm, java.util.HexFormat.ofDelimiter(":").withUpperCase().formatHex(raw));
      }
      case "getBluetoothLeScanner()" + BleScanner.SCANNER -> { return vm.framework.context.instance(BleScanner.SCANNER); }
      // Legacy advertisements on the LE 1M PHY. The scanner handles filters and batches.
      case "getBluetoothLeAdvertiser()" + BleAdvertising.ADVERTISER -> {
        return on ? vm.framework.context.instance(BleAdvertising.ADVERTISER) : null;
      }
      case "isMultipleAdvertisementSupported()Z", "isOffloadedFilteringSupported()Z", "isOffloadedScanBatchingSupported()Z" -> { return 1; }
      case "isLe2MPhySupported()Z", "isLeCodedPhySupported()Z" -> { return 1; }
      case "isLeExtendedAdvertisingSupported()Z",
          "isLePeriodicAdvertisingSupported()Z", "getLeMaximumAdvertisingDataLength()I" -> { return 0; }
      case "isLeAudioBroadcastAssistantSupported()I", "isLeAudioBroadcastSourceSupported()I", "isLeAudioSupported()I",
          "isLeHighDataThroughputPhySupported()I" -> { return 11; } // BluetoothStatusCodes.FEATURE_NOT_SUPPORTED
      default -> { return Platform.MISSING; }
    }
  }
}
