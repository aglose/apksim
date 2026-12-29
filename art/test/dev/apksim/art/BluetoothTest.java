package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;

import static dev.apksim.art.Bluetooth.*;

/** The simulated controller and scanner driven through the same guest calls an APK makes. */
public final class BluetoothTest {
  private static final String CONNECT = "android.permission.BLUETOOTH_CONNECT", SCAN = "android.permission.BLUETOOTH_SCAN";
  private static final String ADVERTISE = "android.permission.BLUETOOTH_ADVERTISE";
  private static final String FINE = "android.permission.ACCESS_FINE_LOCATION";
  private static final String ADDRESS = "C0:FF:EE:00:18:0D";
  private static final String FILTERED = "(Ljava/util/List;" + BleScanner.SETTINGS + BleScanner.CALLBACK + ")V";
  private static final String SINGLE = "(" + BleScanner.CALLBACK + ")V";
  private static long now = 1000;

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static void denied(Vm vm, Runnable action) {
    try { action.run(); throw new AssertionError("expected SecurityException"); }
    catch (Vm.Thrown t) { if (!vm.isInstance(t.value, "Ljava/lang/SecurityException;")) throw t; }
  }

  private static void drain(Vm vm) {
    for (int i = 0; i < 100; i++) if (!vm.framework.loopers.dispatch(now)) return;
    throw new AssertionError("BLE scanner did not yield");
  }

  private static final class Callback implements Dynamic.Target {
    final Obj peer = new Obj(BleScanner.CALLBACK);
    final List<Integer> events = new ArrayList<>();
    final List<Object> results = new ArrayList<>();
    Callback() { peer.data = this; }

    public boolean matches(String key) { return key.startsWith("on"); }
    public Object call(Vm vm, String key, Object[] words) {
      expect(vm.framework.loopers.mainLooper(), vm.framework.loopers.looper());
      if (key.startsWith("onScanResult")) {
        events.add((int) words[1]);
        results.add(words[2]);
      } else if (key.startsWith("onScanFailed")) events.add(-(int) words[1]);
      else if (key.startsWith("onBatchScanResults")) results.addAll((List<?>) words[1]);
      else throw new AssertionError(key);
      return null;
    }
  }

  private static Object settings(Vm vm, int type, long delay) {
    Object builder = vm.construct(BleScanner.BUILDER);
    vm.call(builder, "setCallbackType", "(I)" + BleScanner.BUILDER, type);
    vm.call(builder, "setReportDelay", "(J)" + BleScanner.BUILDER, delay);
    return vm.call(builder, "build", "()" + BleScanner.SETTINGS);
  }

  private static void profile(Vm vm, Object adapter) {
    Object context = vm.allocate("Landroid/content/Context;");
    String bind = "(Landroid/content/Context;" + LISTENER + "I)Z";
    String close = "(I" + PROFILE + ")V";
    List<Object> calls = new ArrayList<>();
    Obj listener = new Obj(LISTENER);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onService"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        expect(2, words[1]);
        if (key.equals("onServiceConnected(I" + PROFILE + ")V")) {
          expect(true, guest.isInstance(words[2], AUDIO) && guest.isInstance(words[2], PROFILE));
          calls.add(words[2]);
        } else if (key.equals("onServiceDisconnected(I)V")) calls.add("off");
        else throw new AssertionError(key);
        return null;
      }
    };
    expect(0, vm.call(adapter, "getProfileProxy", bind, context, listener, -1));
    expect(0, vm.call(adapter, "getProfileProxy", bind, context, null, 2));
    expect(1, vm.call(adapter, "getProfileProxy", bind, context, listener, 2));
    expect(0, calls.size());
    drain(vm);
    expect(1, calls.size());
    Object proxy = calls.get(0);
    denied(vm, () -> vm.call(proxy, "getConnectedDevices", "()Ljava/util/List;"));
    vm.framework.context.permissions.answer(List.of(CONNECT), true);
    Object peer = vm.call(adapter, "getRemoteDevice", "(" + STRING + ")" + DEVICE, ADDRESS);
    expect(List.of(), vm.call(proxy, "getConnectedDevices", "()Ljava/util/List;"));
    expect(List.of(), vm.call(proxy, "getDevicesMatchingConnectionStates", "([I)Ljava/util/List;", new int[]{2}));
    expect(0, vm.call(proxy, "getConnectionState", "(" + DEVICE + ")I", peer));
    expect(0, vm.call(proxy, "isA2dpPlaying", "(" + DEVICE + ")Z", peer));
    command(vm, "off");
    expect(1, vm.call(adapter, "getProfileProxy", bind, context, listener, 2));
    drain(vm);
    expect(List.of(proxy, "off"), calls);
    command(vm, "on");
    drain(vm);
    expect(4, calls.size());
    expect(proxy, calls.get(2));
    expect(false, proxy == calls.get(3));
    command(vm, "off");
    vm.call(adapter, "closeProfileProxy", close, 2, proxy);
    vm.call(adapter, "closeProfileProxy", close, 2, calls.get(3));
    command(vm, "on");
    drain(vm);
    expect(4, calls.size()); // no stale disconnect or reconnect after close
  }

  private static void advertising(Vm vm, Object adapter, Object scanner, Object uuid, Object filter) {
    Object advertiser = vm.call(adapter, "getBluetoothLeAdvertiser", "()" + BleAdvertising.ADVERTISER);
    String start = "(" + BleAdvertising.SETTINGS + BleAdvertising.DATA + BleAdvertising.CALLBACK + ")V";
    List<Integer> calls = new ArrayList<>();
    Obj listener = new Obj(BleAdvertising.CALLBACK);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onStart"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        calls.add(key.startsWith("onStartSuccess") ? 0 : (int) words[1]);
        return null;
      }
    };
    Object builder = vm.construct(BleAdvertising.BUILDER);
    vm.call(builder, "setTimeout", "(I)" + BleAdvertising.BUILDER, 1500);
    Object settings = vm.call(builder, "build", "()" + BleAdvertising.SETTINGS);
    Object db = vm.construct(BleAdvertising.DATA_BUILDER);
    vm.call(db, "addServiceUuid", "(" + Binders.UUID + ")" + BleAdvertising.DATA_BUILDER, uuid);
    vm.call(db, "setIncludeDeviceName", "(Z)" + BleAdvertising.DATA_BUILDER, 1);
    Object data = vm.call(db, "build", "()" + BleAdvertising.DATA);
    denied(vm, () -> vm.call(advertiser, "startAdvertising", start, settings, data, listener));
    vm.framework.context.permissions.answer(List.of(ADVERTISE), true);
    vm.call(adapter, "setName", "(" + STRING + ")Z", "TestRadio");
    Callback nearby = new Callback();
    vm.call(scanner, "startScan", FILTERED, List.of(filter), settings(vm, 6, 0), nearby.peer);
    vm.call(advertiser, "startAdvertising", start, settings, data, listener);
    expect(0, calls.size());
    drain(vm);
    expect(List.of(0), calls);
    expect(List.of(2), nearby.events);
    Object packet = vm.call(nearby.results.get(0), "getScanRecord", "()" + BleScanner.RECORD);
    expect("TestRadio", vm.call(packet, "getDeviceName", "()" + STRING));
    byte[] bytes = (byte[]) vm.call(packet, "getBytes", "()[B");
    expect("02010603030d180a0954657374526164696f", java.util.HexFormat.of().formatHex(bytes));
    vm.call(advertiser, "startAdvertising", start, settings, data, listener);
    drain(vm);
    expect(List.of(0, 3), calls); // callback already advertising
    now += 1500;
    drain(vm);
    expect(List.of(2, 4), nearby.events); // disappeared at the timeout
    vm.call(advertiser, "startAdvertising", start, settings, data, listener);
    drain(vm);
    vm.call(advertiser, "stopAdvertising", "(" + BleAdvertising.CALLBACK + ")V", listener);
    drain(vm);
    expect(List.of(2, 4, 2, 4), nearby.events);
    vm.call(adapter, "setName", "(" + STRING + ")Z", "x".repeat(40));
    vm.call(advertiser, "startAdvertising", start, settings, data, listener);
    drain(vm);
    expect(List.of(0, 3, 0, 1), calls); // payload exceeds 31 bytes
    vm.call(scanner, "stopScan", SINGLE, nearby.peer);
  }

  public static void main(String[] args) throws Exception {
    Apk apk = Apk.read(Path.of("testapks/platform-fixture/platform-fixture.apk"));
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.framework.manifest = apk.manifest();
    vm.networkAllowed = vm.network = false;
    vm.framework.clock = () -> now;
    for (String permission : List.of(CONNECT, SCAN, ADVERTISE, FINE))
      vm.framework.manifest.startTag("uses-permission", Map.of("android:name", permission));
    Permissions permissions = vm.framework.context.permissions;
    Object manager = vm.framework.context.instance(MANAGER);
    Object adapter = vm.call(manager, "getAdapter", "()" + ADAPTER);
    expect(true, adapter != null && adapter == vm.callStatic(ADAPTER, "getDefaultAdapter", "()" + ADAPTER));
    expect(true, Packages.features(vm).containsAll(FEATURES));
    expect(12, vm.call(adapter, "getState", "()I"));
    denied(vm, () -> vm.call(adapter, "getName", "()" + STRING));
    profile(vm, adapter);
    expect("02:00:00:00:00:00", vm.call(adapter, "getAddress", "()" + STRING));
    expect(1, vm.call(adapter, "disable", "()Z"));
    expect(10, vm.call(adapter, "getState", "()I"));
    expect("0\n", DeviceSettings.shell(vm, List.of("settings", "get", "global", "bluetooth_on")));
    DeviceSettings.shell(vm, List.of("settings", "put", "global", "bluetooth_on", "1"));
    expect(1, vm.call(adapter, "isEnabled", "()Z"));
    denied(vm, () -> vm.call(adapter, "getScanMode", "()I"));
    Callback cb = new Callback();
    Object scanner = vm.call(adapter, "getBluetoothLeScanner", "()" + BleScanner.SCANNER);
    denied(vm, () -> vm.call(scanner, "startScan", SINGLE, cb.peer));
    permissions.answer(List.of(SCAN, FINE), true);
    expect("ok", ble(vm, "add heart-rate"));
    expect("ok", ble(vm, "add battery"));
    Object fb = vm.construct(BleScanner.FILTER_BUILDER);
    Object uuid = vm.callStatic(Binders.UUID, "fromString", "(" + STRING + ")" + Binders.UUID, "0000180d-0000-1000-8000-00805f9b34fb");
    vm.call(fb, "setServiceUuid", "(" + Binders.UUID + ")" + BleScanner.FILTER_BUILDER, uuid);
    Object filter = vm.call(fb, "build", "()" + BleScanner.FILTER);
    vm.call(scanner, "startScan", FILTERED, List.of(filter), settings(vm, 1, 0), cb.peer);
    expect(0, cb.results.size());
    drain(vm);
    expect(List.of(1), cb.events);
    Object result = cb.results.get(0);
    expect(ADDRESS, vm.call(vm.call(result, "getDevice", "()" + DEVICE), "getAddress", "()" + STRING));
    expect("apksim HR", vm.call(vm.call(result, "getScanRecord", "()" + BleScanner.RECORD), "getDeviceName", "()" + STRING));
    expect("ok", ble(vm, "rssi " + ADDRESS + " -78"));
    now += 1000;
    drain(vm);
    expect(-58, vm.call(result, "getRssi", "()I"));
    expect(-78, vm.call(cb.results.get(1), "getRssi", "()I"));
    vm.call(scanner, "startScan", SINGLE, cb.peer);
    drain(vm);
    expect(List.of(1, 1, -1), cb.events);
    vm.call(scanner, "stopScan", SINGLE, cb.peer);
    cb.events.clear();
    vm.call(scanner, "startScan", FILTERED, List.of(filter), settings(vm, 6, 0), cb.peer);
    drain(vm);
    now += 1000;
    drain(vm);
    expect("ok", ble(vm, "remove " + ADDRESS));
    drain(vm);
    expect(List.of(2, 4), cb.events);
    vm.call(scanner, "stopScan", SINGLE, cb.peer);
    cb.results.clear();
    vm.call(scanner, "startScan", FILTERED, null, settings(vm, 1, 2000), cb.peer);
    now += 1000;
    drain(vm);
    expect(0, cb.results.size());
    now += 1000;
    drain(vm);
    expect(2, cb.results.size());
    expect("ok (off)", command(vm, "toggle"));
    now += 2000;
    drain(vm);
    expect(2, cb.results.size());
    vm.call(scanner, "startScan", SINGLE, cb.peer);
    drain(vm);
    expect(List.of(2, 4, -3), cb.events);
    command(vm, "on");
    permissions.special(FINE, false);
    vm.call(scanner, "startScan", SINGLE, cb.peer);
    drain(vm);
    expect(2, cb.results.size());
    permissions.special(FINE, true);
    now += 1000;
    drain(vm);
    expect(2, cb.results.size()); // no retroactive access
    vm.call(scanner, "stopScan", SINGLE, cb.peer);
    advertising(vm, adapter, scanner, uuid, filter);
    permissions.special(CONNECT, false);
    denied(vm, () -> vm.call(adapter, "getAddress", "()" + STRING));
    BleGattTest.run(apk);
    System.out.println("Bluetooth controller, permissions, scripted scans and GATT passed");
  }
}
