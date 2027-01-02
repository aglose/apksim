package dev.apksim.art;

import dev.apksim.ClassicDevices;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/** One simulated controller per guest. No host radio or identifiers are used. */
final class Bluetooth {
  static final Set<String> FEATURES = Set.of("android.hardware.bluetooth", "android.hardware.bluetooth_le");
  static final String ADAPTER = "Landroid/bluetooth/BluetoothAdapter;", MANAGER = "Landroid/bluetooth/BluetoothManager;";
  static final String DEVICE = "Landroid/bluetooth/BluetoothDevice;", STRING = "Ljava/lang/String;";
  static final String PROFILE = "Landroid/bluetooth/BluetoothProfile;", LISTENER = "Landroid/bluetooth/BluetoothProfile$ServiceListener;";
  static final String AUDIO = "Landroid/bluetooth/BluetoothA2dp;", HEADSET = "Landroid/bluetooth/BluetoothHeadset;";
  private static final int A2DP = 2, HFP = 1;
  private static final Pattern ADDRESS = Pattern.compile("(?:[A-F0-9]{2}:){5}[A-F0-9]{2}");
  private static final String LOCAL = "02:00:00:00:00:00";
  private static final String ACTION = "android.bluetooth.adapter.action.", EXTRA = "android.bluetooth.adapter.extra.";
  private final Vm vm;
  private volatile boolean on = true;
  private volatile String name;
  private volatile boolean discovering;
  private int search;
  private final BleScanner le;
  // Guarded by le, the same lock as the list of peripherals and each GATT link. A bond,
  // including the device's last name, outlives a disconnection or an adapter power cycle.
  static final int NONE = 10, BONDING = 11, BONDED = 12;
  private final Map<String, String> bonds = new LinkedHashMap<>();
  private final Map<String, Object> pairing = new LinkedHashMap<>();
  private record Bound(Object listener, int profile) {}
  private final Map<Obj, Bound> audio = new LinkedHashMap<>();
  private final ClassicPeers classic;

  private Bluetooth(Vm vm) {
    this.vm = vm;
    le = new BleScanner(vm);
    classic = new ClassicPeers(vm);
  }

  private static Bluetooth of(Vm vm) { return vm.state(Bluetooth.class, Bluetooth::new); }
  static void initial(Vm vm, boolean value) { of(vm).on = value; }
  static ClassicPeers classic(Vm vm) { return of(vm).classic; }
  /** At a test's end: the next one starts with nothing paired. */
  static void forget(Vm vm) {
    ClassicDevices devices = of(vm).classic.devices;
    if (devices.all().isEmpty()) return;
    devices.clear();
    Sound.of(vm).forget(vm);
  }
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
        synchronized (le) {
          on = want;
          if (on) le.gatt.on();
          else {
            discovery(false);
            le.stopAll();
            for (String address : pairing.keySet()) bondChanged(device(vm, address), BONDING, NONE);
            pairing.clear();
          }
        }
        if (!want) classic.devices.adapterOff();
        state(intermediate, on ? 12 : 10);
        for (Obj proxy : audio.keySet()) notifyAudio(proxy, on);
      }
    }
    // The setting reads the controller directly. Never hold its lock while notifying observers.
    DeviceSettings.changed(vm, "global", "bluetooth_on");
    return want;
  }

  // The listener connects to the phone's profile service, which lists ClassicDevices' headphones. While the
  // controller is off, requests wait for the next enable and a previously bound service disconnects.
  private synchronized int bind(Object context, Object listener, int profile) {
    if (context == null || listener == null || profile != A2DP && profile != HFP) return 0;
    // Older callers need the install-time permission even to bind. On S+ the device queries
    // themselves need BLUETOOTH_CONNECT, independently of the service callback.
    if (vm.framework.targetSdk() < 31) need(vm, false);
    Obj proxy = vm.allocate(profile == A2DP ? AUDIO : HEADSET);
    audio.put(proxy, new Bound(listener, profile));
    if (on) notifyAudio(proxy, true);
    return 1;
  }

  private void notifyAudio(Obj proxy, boolean connected) {
    vm.framework.loopers.postMain(() -> {
      Bound bound;
      synchronized (this) { bound = audio.get(proxy); }
      if (bound == null) return; // closed before the main looper reached this callback
      if (connected) vm.call(bound.listener, "onServiceConnected", "(I" + PROFILE + ")V", bound.profile, proxy);
      else vm.call(bound.listener, "onServiceDisconnected", "(I)V", bound.profile);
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
    String said = arg.isBlank() ? null : radio.classic.devices.command(("bluetooth " + arg.trim()).split("\\s+"));
    if (said != null) return said;
    switch (arg.trim()) {
      case "", "status" -> {
        return (radio.on ? "on (STATE_ON" : "off (STATE_OFF") + ", name " + radio.name() + ", address " + LOCAL + ")";
      }
      case "toggle" -> requested = null;
      case "on", "enable", "1" -> requested = true;
      case "off", "disable", "0" -> requested = false;
      default -> { return "error: usage: bluetooth [on|off|toggle | devices | connect|pair ADDR ... | disconnect ADDR | forget ADDR | battery ADDR N | rfcomm ...]"; }
    }
    return radio.switchTo(requested) ? "ok (on)" : "ok (off)";
  }

  static String ble(Vm vm, String arg) { return of(vm).le.command(arg); }
  static BleScanner le(Vm vm) { return of(vm).le; }

  static boolean allowed(Vm vm, boolean scan) {
    return vm.framework.context.permission(permission(vm, scan)) == 0;
  }

  private static String permission(Vm vm, boolean scan) {
    String suffix = vm.framework.targetSdk() >= 31 ? (scan ? "_SCAN" : "_CONNECT") : (scan ? "_ADMIN" : "");
    return "android.permission.BLUETOOTH" + suffix;
  }

  static void need(Vm vm, boolean scan) {
    if (!allowed(vm, scan)) {
      String name = permission(vm, scan);
      if (vm.framework.targetSdk() < 31) name = name.substring(name.lastIndexOf('.') + 1);
      throw new Vm.Thrown(new SecurityException("Need " + name + " permission"));
    }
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

  static boolean bonded(Vm vm, String address) {
    Bluetooth radio = of(vm);
    synchronized (radio.le) { return radio.bonds.containsKey(address); }
  }

  private void bondChanged(Obj device, int before, int after) {
    String extra = "android.bluetooth.device.extra.";
    Broadcasts.of(vm).bluetooth("android.bluetooth.device.action.BOND_STATE_CHANGED",
        Map.of(extra + "DEVICE", device, extra + "PREVIOUS_BOND_STATE", before, extra + "BOND_STATE", after));
  }

  // Called with le locked. Only the attempt that started this timer may complete it.
  private int pair(Obj device, String address) {
    if (!on || bonds.containsKey(address) || pairing.containsKey(address)) return 0;
    BleGatt.Preset peer = le.gatt.devices.get(address);
    Object attempt = new Object();
    pairing.put(address, attempt);
    bondChanged(device, NONE, BONDING);
    vm.framework.loopers.postMain(() -> {
      synchronized (le) {
        // A later attempt can reuse both the address and the guest's BluetoothDevice. A
        // peripheral that left and returned is a new one, even if it has the same address.
        if (!pairing.remove(address, attempt)) return;
        boolean success = on && peer != null && le.gatt.devices.get(address) == peer && peer.bondable() && peer.connectable();
        if (success) bonds.put(address, peer.script.name);
        bondChanged(device, BONDING, success ? BONDED : NONE);
      }
    }, peer == null ? 100 : Math.max(100, peer.latencyMs()));
    return 1;
  }

  private Object remote(Obj device, String address, String method, Object[] args) {
    need(vm, false);
    synchronized (le) {
      switch (method) {
        case "getName()" + STRING, "getAlias()" + STRING -> {
          String name = le.name(address);
          return name == null ? bonds.get(address) : name;
        }
        case "getType()I" -> {
          return bonds.containsKey(address) || le.gatt.devices.containsKey(address) || le.name(address) != null ? 2 : 0;
        }
        case "getBatteryLevel()I" -> { return -1; } // BATTERY_LEVEL_UNKNOWN
        case "isConnected()Z" -> { return le.gatt.matching(new int[]{2}).contains(device) ? 1 : 0; }
        case "getBondState()I" -> { return bonds.containsKey(address) ? BONDED : pairing.containsKey(address) ? BONDING : NONE; }
        case "createBond()Z", "createBond(I)Z" -> {
          if (args.length != 0 && ((int) args[0] < 0 || (int) args[0] > 2))
            throw new Vm.Thrown(new IllegalArgumentException("Invalid transport"));
          return pair(device, address);
        }
        case "cancelBondProcess()Z" -> {
          if (pairing.remove(address) == null) return 0;
          bondChanged(device, BONDING, NONE);
          return 1;
        }
        case "removeBond()Z" -> {
          if (!bonds.containsKey(address)) return 0;
          bonds.remove(address);
          le.gatt.unbond(address);
          bondChanged(device, BONDED, NONE);
          return 1;
        }
        default -> { return Platform.MISSING; }
      }
    }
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
    if (owner.equals(AUDIO) || owner.equals(HEADSET) || owner.equals(PROFILE) && self != null && (self.type.equals(AUDIO) || self.type.equals(HEADSET))) {
      int profile = self != null && self.type.equals(HEADSET) ? HFP : A2DP;
      switch (method) {
        case "getConnectedDevices()Ljava/util/List;", "getDevicesMatchingConnectionStates([I)Ljava/util/List;" -> {
          need(vm, false);
          boolean wanted = method.startsWith("getConnectedDevices") || java.util.Arrays.stream((int[]) args[0]).anyMatch(s -> s == 2);
          return wanted ? of(vm).classic.connected(profile) : new ArrayList<>();
        }
        case "getConnectionState(" + DEVICE + ")I" -> { need(vm, false); return of(vm).classic.connected(profile).contains(args[0]) ? 2 : 0; }
        case "isA2dpPlaying(" + DEVICE + ")Z", "isAudioConnected(" + DEVICE + ")Z" -> { need(vm, false); return 0; }
      }
    }
    if (owner.equals(DEVICE) && self != null && self.data instanceof Remote r) {
      if (method.startsWith("connectGatt(")) return of(vm).le.gatt.call(owner, method, self, args);
      Object said = of(vm).classic.device(self, r.address, method, args);
      if (said != Platform.MISSING) return said;
      switch (method) {
        case "getAddress()" + STRING, "toString()" + STRING -> { return r.address; }
        case "hashCode()I" -> { return r.hashCode(); }
        case "equals(Ljava/lang/Object;)Z" -> { return self.equals(args[0]) ? 1 : 0; }
        case "getName()" + STRING, "getAlias()" + STRING, "getType()I", "getBondState()I", "getBatteryLevel()I", "isConnected()Z",
             "createBond()Z", "createBond(I)Z", "cancelBondProcess()Z", "removeBond()Z" -> {
          return of(vm).remote(self, r.address, method, args);
        }
      }
    }
    if (owner.startsWith("Landroid/bluetooth/BluetoothGatt")) return of(vm).le.gatt.call(owner, method, self, args);
    if (owner.equals(ClassicPeers.SOCKET) || owner.equals(ClassicPeers.CLASS)) return of(vm).classic.call(owner, method, self, args);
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
      case "getBondedDevices()Ljava/util/Set;" -> {
        need(vm, false);
        Set<Obj> snapshot = new LinkedHashSet<>();
        synchronized (le) { for (String address : bonds.keySet()) snapshot.add(device(vm, address)); }
        if (on) for (ClassicDevices.Remote r : classic.devices.all()) snapshot.add(device(vm, r.address));
        return Set.copyOf(snapshot);
      }
      case "getScanMode()I" -> { need(vm, true); return on ? 21 : 20; }
      case "isDiscovering()Z" -> { need(vm, true); return discovering ? 1 : 0; }
      case "startDiscovery()Z", "cancelDiscovery()Z" -> { need(vm, true); return discovery(method.startsWith("start")); }
      case "getDiscoverableTimeout()Ljava/time/Duration;" -> { need(vm, true); return java.time.Duration.ofSeconds(120); }
      case "getMaxConnectedAudioDevices()I" -> { need(vm, false); return 5; }
      case "getProfileProxy(Landroid/content/Context;" + LISTENER + "I)Z" -> {
        return bind(args[0], args[1], (int) args[2]);
      }
      case "closeProfileProxy(I" + PROFILE + ")V", "closeProfileProxy(" + PROFILE + ")V" -> {
        synchronized (this) { audio.remove(args[args.length - 1]); }
        return null;
      }
      case "getProfileConnectionState(I)I" -> {
        need(vm, false);
        if (!classic.devices.connected((int) args[0]).isEmpty()) return 2;
        return (int) args[0] == 7 && !le.gatt.matching(new int[]{2}).isEmpty() ? 2 : 0;
      }
      case "checkBluetoothAddress(" + STRING + ")Z" -> { return address((String) args[0]) ? 1 : 0; }
      case "getRemoteDevice(" + STRING + ")" + DEVICE -> { return device(vm, (String) args[0]); }
      case "getRemoteDevice([B)" + DEVICE -> {
        if (!(args[0] instanceof byte[] raw) || raw.length != 6) throw new Vm.Thrown(new IllegalArgumentException("expected six address bytes"));
        return device(vm, java.util.HexFormat.ofDelimiter(":").withUpperCase().formatHex(raw));
      }
      case "getBluetoothLeScanner()" + BleScanner.SCANNER -> { return vm.framework.context.instance(BleScanner.SCANNER); }
      case "getBluetoothLeAdvertiser()" + BleAdvertising.ADVERTISER -> {
        return on ? vm.framework.context.instance(BleAdvertising.ADVERTISER) : null;
      }
      case "isMultipleAdvertisementSupported()Z", "isOffloadedFilteringSupported()Z" -> { return 1; }
      case "isOffloadedScanBatchingSupported()Z" -> { return 0; }
      case "isLe2MPhySupported()Z", "isLeCodedPhySupported()Z" -> { return 1; }
      case "isLeExtendedAdvertisingSupported()Z" -> { return on ? 1 : 0; }
      case "getLeMaximumAdvertisingDataLength()I" -> { return on ? BleAdvertising.MAX_DATA : 0; }
      case "isLePeriodicAdvertisingSupported()Z" -> { return 1; }
      case "isLeAudioBroadcastAssistantSupported()I", "isLeAudioBroadcastSourceSupported()I", "isLeAudioSupported()I",
          "isLeHighDataThroughputPhySupported()I" -> { return 11; } // BluetoothStatusCodes.FEATURE_NOT_SUPPORTED
      default -> { return Platform.MISSING; }
    }
  }
}
