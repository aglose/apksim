package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import static dev.apksim.art.Bluetooth.STRING;

/** BLE advertisements from the built-in presets and guest advertising sessions. All time is guest uptime.
 * An advertisement and its ScanResult are snapshots, even if the peripheral later moves. */
final class BleScanner {
  private static final String P = "Landroid/bluetooth/le/";
  static final String SCANNER = P + "BluetoothLeScanner;", CALLBACK = P + "ScanCallback;",
      RESULT = P + "ScanResult;", RECORD = P + "ScanRecord;", SETTINGS = P + "ScanSettings;",
      BUILDER = P + "ScanSettings$Builder;", FILTER = P + "ScanFilter;", FILTER_BUILDER = P + "ScanFilter$Builder;";
  private static final String LIST = "Ljava/util/List;";
  private final Vm vm;
  final BleGatt gatt;
  private final Map<Object, Scan> scans = new IdentityHashMap<>();
  private final ArrayDeque<Long> starts = new ArrayDeque<>();

  private final BleAdvertising advertising;
  BleScanner(Vm vm) {
    this.vm = vm;
    advertising = new BleAdvertising(vm, this);
    gatt = new BleGatt(vm, this);
  }

  record Peripheral(String address, String name, int rssi, BleAdvertisingData data, BleParameters params,
                    int sid, byte[] bytes) {}

  // Only called with this scanner locked. Local advertisements have a synthetic private address per set.
  void advertise(Peripheral p, boolean lost) {
    for (Scan scan : scans.values()) scan.report(p, lost);
  }

  // Preserve first-match state across updates unless the set leaves a scan's filter.
  void update(Peripheral before, Peripheral packet) {
    for (Scan scan : scans.values()) {
      if (!scan.accepts(packet)) scan.report(before, true);
      else scan.report(packet, false);
    }
  }

  private record Result(Peripheral peripheral, long nanos) {}
  private record Filter(String address, String name, UUID uuid) {
    boolean accepts(Peripheral p) {
      return (address == null || address.equals(p.address)) && (name == null || name.equals(p.name))
          && (uuid == null || p.data.services.contains(uuid));
    }
  }
  private record Options(int type, int mode, long delay, boolean legacy, int phy) {}
  private static final Options DEFAULT = new Options(1, 0, 0, true, 1);

  private Obj wrap(String type, Object data) {
    Obj out = vm.allocate(type);
    out.data = data;
    return out;
  }

  private Object parcel(UUID uuid) { return uuid == null ? null : wrap(Binders.UUID, uuid); }

  synchronized String name(String address) {
    BleGatt.Preset p = gatt.devices.get(address);
    return p == null ? advertising.name(address) : p.packet.name;
  }

  private boolean location() {
    if (vm.framework.targetSdk() >= 31 && vm.framework.manifest != null &&
        (vm.framework.manifest.permissionFlags("android.permission.BLUETOOTH_SCAN") & 0x10000) != 0) return true;
    return Locations.enabled(vm) && (vm.framework.context.permission("android.permission.ACCESS_FINE_LOCATION") == 0 ||
        vm.framework.targetSdk() < 29 && vm.framework.context.permission("android.permission.ACCESS_COARSE_LOCATION") == 0);
  }

  private final class Scan {
    final Object callback;
    final List<Filter> filters;
    final Options settings;
    final Set<String> seen = new HashSet<>();
    final List<Obj> pending = new ArrayList<>();
    final boolean eligible = location();
    volatile boolean stopped;
    long batch;

    Scan(Object callback, List<Filter> filters, Options settings) {
      this.callback = callback;
      this.filters = filters;
      this.settings = settings;
    }

    boolean visible() { return !stopped && eligible && Bluetooth.allowed(vm, true) && location(); }

    boolean accepts(Peripheral p) {
      if (settings.legacy ? !p.params.legacy : settings.phy != 255 && settings.phy != (p.params.legacy ? 1 : p.params.primary))
        return false;
      return filters.isEmpty() || filters.stream().anyMatch(f -> f.accepts(p));
    }

    void report(Peripheral p, boolean lost) {
      if (!visible() || !accepts(p)) return;
      int type;
      if (lost) {
        if (!seen.remove(p.address) || (settings.type & 4) == 0) return;
        type = 4;
      } else if (settings.type == 1) type = 1;
      else {
        if (!seen.add(p.address) || (settings.type & 2) == 0) return;
        type = 2;
      }
      Obj result = wrap(RESULT, new Result(p, vm.framework.now() * 1_000_000L));
      if (settings.delay == 0) {
        Tasks.post(vm, null, () -> { if (visible()) vm.call(callback, "onScanResult", "(I" + RESULT + ")V", type, result); });
      } else {
        if (pending.isEmpty()) {
          long token = ++batch;
          vm.framework.loopers.postMain(() -> {
            synchronized (BleScanner.this) { if (!stopped && batch == token) flush(); }
          }, settings.delay);
        }
        pending.add(result);
      }
    }

    void flush() {
      if (pending.isEmpty()) return;
      List<Obj> batch = new ArrayList<>(pending);
      pending.clear();
      Tasks.post(vm, null, () -> { if (visible()) vm.call(callback, "onBatchScanResults", "(" + LIST + ")V", batch); });
    }
  }

  // One pulse for all scans. A stop and restart invalidates the earlier scheduled pulse.
  private long epoch;
  private void schedule(long generation) {
    vm.framework.loopers.postMain(() -> {
      synchronized (this) {
        if (generation != epoch || scans.isEmpty()) return;
        for (Scan scan : scans.values()) for (BleGatt.Preset p : gatt.devices.values()) scan.report(p.packet, false);
        schedule(generation);
      }
    }, 1000);
  }

  synchronized void stopAll() {
    for (Scan scan : scans.values()) scan.stopped = true;
    scans.clear();
    advertising.clear();
    gatt.off();
    starts.clear();
    epoch++;
  }

  private void failed(Object callback, int code) {
    Tasks.post(vm, null, () -> vm.call(callback, "onScanFailed", "(I)V", code));
  }

  private synchronized void start(Object callback, List<?> requested, Options options) {
    Bluetooth.need(vm, true);
    if (callback == null || options == null) throw invalid("callback and settings required");
    if (!Bluetooth.enabled(vm)) { failed(callback, 3); return; }
    if (scans.containsKey(callback)) { failed(callback, 1); return; }
    List<Filter> filters = new ArrayList<>();
    if (requested != null) for (Object f : requested) filters.add((Filter) ((Obj) f).data);
    if (!options.legacy && options.phy != 1 && options.phy != 3 && options.phy != 255) {
      failed(callback, 4);
      return;
    }
    if (options.type != 1 && (options.delay != 0 || filters.isEmpty() || filters.contains(new Filter(null, null, null)))) {
      failed(callback, 4);
      return;
    }
    long now = vm.framework.now();
    while (!starts.isEmpty() && now - starts.getFirst() >= 30_000) starts.removeFirst();
    // Android's scanner silently suppresses the sixth scan inside the 30-second window.
    if (starts.size() >= 5) return;
    starts.add(now);
    Scan scan = new Scan(callback, filters, options);
    scans.put(callback, scan);
    for (BleGatt.Preset p : gatt.devices.values()) scan.report(p.packet, false);
    advertising.current(p -> scan.report(p, false));
    if (scans.size() == 1) schedule(++epoch);
  }

  private synchronized void stop(Object callback, boolean flush) {
    Bluetooth.need(vm, true);
    if (callback == null) throw invalid("missing callback");
    Scan scan = scans.get(callback);
    if (scan == null) return;
    if (flush) scan.flush();
    else {
      scans.remove(callback);
      scan.stopped = true;
      if (scans.isEmpty()) epoch++;
    }
  }

  private void remove(String address) {
    BleGatt.Preset old = gatt.devices.remove(address);
    if (old == null) return;
    old.drop(8);
    for (Scan scan : scans.values()) scan.report(old.packet, true);
  }

  synchronized String command(String arg) {
    String[] words = arg.trim().split("\\s+");
    if (arg.isBlank()) {
      StringBuilder out = new StringBuilder();
      for (BleGatt.Preset preset : gatt.devices.values()) {
        Peripheral p = preset.packet;
        out.append(p.address).append(' ').append(p.name).append(" rssi=").append(p.rssi);
        preset.describe(out);
        out.append("; ");
      }
      return out + "scans=" + scans.size() + " advertising=" + advertising.size();
    }
    if (words.length == 2 && words[0].equals("add")) {
      String[] parts = words[1].split(":", 2);
      boolean hr = parts[0].equals("heart-rate");
      if (!hr && !parts[0].equals("battery")) return "error: supported BLE presets are heart-rate and battery";
      String address = parts.length == 2 ? parts[1].toUpperCase(Locale.ROOT) : "C0:FF:EE:00:18:" + (hr ? "0D" : "0F");
      if (!Bluetooth.address(address)) return "error: invalid Bluetooth address";
      Peripheral p = BleAdvertising.preset(address, hr);
      remove(address);
      gatt.add(p, hr);
      for (Scan scan : scans.values()) scan.report(p, false);
      return "ok";
    }
    if (words.length == 2 && words[0].equals("remove") && words[1].equals("all")) {
      for (String address : List.copyOf(gatt.devices.keySet())) remove(address);
      return "ok";
    }
    if (words.length == 2 && (words[0].equals("remove") || words[0].equals("disconnect"))
        || words.length == 3 && words[0].equals("rssi")
        || words.length == 4 && (words[0].equals("notify") || words[0].equals("set"))) {
      String address = words[1].toUpperCase(Locale.ROOT);
      BleGatt.Preset preset = gatt.devices.get(address);
      if (preset == null) return "error: no such peripheral";
      if (words.length == 4) return preset.set(words[2], words[3], words[0].equals("notify"));
      if (words[0].equals("disconnect")) preset.drop(19);
      else if (words[0].equals("remove")) remove(address);
      else {
        Peripheral p = preset.packet;
        int rssi;
        try { rssi = Integer.parseInt(words[2]); }
        catch (NumberFormatException e) { return "error: invalid RSSI"; }
        if (rssi < -127 || rssi > 20) return "error: invalid RSSI";
        preset.packet = new Peripheral(address, p.name, rssi, p.data, p.params, p.sid, p.bytes);
      }
      return "ok";
    }
    return "error: usage: ble [add PRESET[:ADDRESS]|remove ADDRESS|all|rssi ADDRESS DBM|notify|set ADDRESS CHAR HEX|disconnect ADDRESS]";
  }

  private static Vm.Thrown invalid(String what) { return new Vm.Thrown(new IllegalArgumentException(what)); }

  Object call(String owner, String method, Obj self, Object[] a) {
    switch (owner) {
      case SCANNER -> {
        switch (method) {
          case "startScan(" + CALLBACK + ")V" -> start(a[0], null, DEFAULT);
          case "startScan(" + LIST + SETTINGS + CALLBACK + ")V" -> start(a[2], (List<?>) a[0], a[1] == null ? null : (Options) ((Obj) a[1]).data);
          case "stopScan(" + CALLBACK + ")V" -> stop(a[0], false);
          case "flushPendingScanResults(" + CALLBACK + ")V" -> stop(a[0], true);
          default -> { return Platform.MISSING; }
        }
        return null;
      }
      case FILTER_BUILDER, FILTER -> {
        if (self == null) return Platform.MISSING;
        if (owner.equals(FILTER_BUILDER) && method.equals("<init>()V")) { self.data = new Filter(null, null, null); return null; }
        Filter f = (Filter) self.data;
        switch (method) {
          case "setDeviceName(" + STRING + ")" + FILTER_BUILDER -> self.data = new Filter(f.address, (String) a[0], f.uuid);
          case "setDeviceAddress(" + STRING + ")" + FILTER_BUILDER -> {
            if (a[0] != null && !Bluetooth.address((String) a[0])) throw invalid("invalid device address");
            self.data = new Filter((String) a[0], f.name, f.uuid);
          }
          case "setServiceUuid(" + Binders.UUID + ")" + FILTER_BUILDER ->
              self.data = new Filter(f.address, f.name, a[0] == null ? null : (UUID) ((Obj) a[0]).data);
          case "build()" + FILTER -> { return wrap(FILTER, f); }
          case "getDeviceName()" + STRING -> { return f.name; }
          case "getDeviceAddress()" + STRING -> { return f.address; }
          case "getServiceUuid()" + Binders.UUID -> { return parcel(f.uuid); }
          case "matches(" + RESULT + ")Z" -> { return a[0] != null && f.accepts(((Result) ((Obj) a[0]).data).peripheral) ? 1 : 0; }
          default -> { return Platform.MISSING; }
        }
        return self;
      }
      case BUILDER, SETTINGS -> {
        if (self == null) return Platform.MISSING;
        if (owner.equals(BUILDER) && method.equals("<init>()V")) { self.data = DEFAULT; return null; }
        Options o = (Options) self.data;
        switch (method) {
          case "setCallbackType(I)" + BUILDER -> {
            int type = (int) a[0];
            if (type != 1 && type != 2 && type != 4 && type != 6) throw invalid("unsupported callback type");
            self.data = new Options(type, o.mode, o.delay, o.legacy, o.phy);
          }
          case "setScanMode(I)" + BUILDER -> {
            int mode = (int) a[0];
            if (mode < -1 || mode > 2) throw invalid("invalid scan mode");
            self.data = new Options(o.type, mode, o.delay, o.legacy, o.phy);
          }
          case "setReportDelay(J)" + BUILDER -> {
            long delay = (long) a[0];
            if (delay < 0) throw invalid("negative report delay");
            self.data = new Options(o.type, o.mode, delay, o.legacy, o.phy);
          }
          case "setLegacy(Z)" + BUILDER -> self.data = new Options(o.type, o.mode, o.delay, (int) a[0] != 0, o.phy);
          case "setPhy(I)" + BUILDER -> self.data = new Options(o.type, o.mode, o.delay, o.legacy, (int) a[0]);
          case "getLegacy()Z" -> { return o.legacy ? 1 : 0; }
          case "getPhy()I" -> { return o.phy; }
          case "build()" + SETTINGS -> { return wrap(SETTINGS, o); }
          case "getCallbackType()I" -> { return o.type; }
          case "getScanMode()I" -> { return o.mode; }
          case "getReportDelayMillis()J" -> { return o.delay; }
          default -> { return Platform.MISSING; }
        }
        return self;
      }
      case RESULT -> {
        if (self == null) return Platform.MISSING;
        Result r = (Result) self.data;
        return switch (method) {
          case "getDevice()" + Bluetooth.DEVICE -> Bluetooth.device(vm, r.peripheral.address);
          case "getRssi()I" -> r.peripheral.rssi;
          case "getTimestampNanos()J" -> r.nanos;
          case "getScanRecord()" + RECORD -> wrap(RECORD, r.peripheral);
          case "isConnectable()Z" -> r.peripheral.params.connectable ? 1 : 0;
          case "isLegacy()Z" -> r.peripheral.params.legacy ? 1 : 0;
          case "getPrimaryPhy()I" -> r.peripheral.params.legacy ? 1 : r.peripheral.params.primary;
          case "getSecondaryPhy()I" -> r.peripheral.params.legacy ? 0 : r.peripheral.params.secondary;
          case "getDataStatus()I", "getPeriodicAdvertisingInterval()I" -> 0;
          case "getTxPower()I" -> r.peripheral.params.power ? r.peripheral.params.dbm : 127;
          case "getAdvertisingSid()I" -> r.peripheral.sid;
          default -> Platform.MISSING;
        };
      }
      case RECORD -> {
        if (self == null) return Platform.MISSING;
        Peripheral p = (Peripheral) self.data;
        return switch (method) {
          case "getBytes()[B" -> p.bytes.clone();
          case "getDeviceName()" + STRING -> p.name;
          case "getAdvertiseFlags()I" -> p.params.connectable && p.params.discoverable ? 6 : -1;
          case "getTxPowerLevel()I" -> p.data.power ? p.params.dbm : Integer.MIN_VALUE;
          case "getServiceUuids()" + LIST -> p.data.services.isEmpty() ? null : p.data.services.stream().map(this::parcel).toList();
          default -> p.data.read(vm, method, a);
        };
      }
      default -> { return advertising.call(owner, method, self, a); }
    }
  }
}
