package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.BleFeed;
import dev.apksim.net.BrowserJson;
import java.io.IOException;
import java.io.PrintWriter;
import java.io.Reader;
import java.net.Socket;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CopyOnWriteArrayList;
import static dev.apksim.art.Bluetooth.STRING;

/** BLE advertisements from scripted peripherals and guest advertising sessions. All time is guest uptime.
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
  private static byte[] copy(byte[] bytes) { return bytes == null ? null : bytes.clone(); }
  private static UUID uuid(Object peer) { return peer == null ? null : (UUID) ((Obj) peer).data; }

  // Both data filters match a prefix, with a one bit selecting a bit to compare. An
  // empty prefix still requires that the advertisement contain the specified field.
  private record Prefix<K>(K key, byte[] data, byte[] mask) {
    Prefix {
      if (mask != null && (data == null || mask.length != data.length)) throw invalid("invalid data mask length");
      data = copy(data);
      mask = copy(mask);
    }

    boolean matches(Map<K, byte[]> fields) {
      byte[] value = fields.get(key);
      if (value == null) return false;
      if (data == null) return true;
      if (data.length > value.length) return false;
      for (int i = 0; i < data.length; i++)
        if (((value[i] ^ data[i]) & (mask == null ? 255 : mask[i])) != 0) return false;
      return true;
    }
  }

  private record Filter(String address, String name, UUID uuid, UUID mask, Prefix<UUID> service, Prefix<Integer> company) {
    boolean accepts(Peripheral p) {
      return (address == null || address.equals(p.address)) && (name == null || name.equals(p.name))
          && (uuid == null || p.data.services.stream().anyMatch(this::matches))
          && (service == null || service.matches(p.data.serviceData))
          && (company == null || company.data == null || company.matches(p.data.companies));
    }

    boolean matches(UUID actual) {
      if (mask == null) return uuid.equals(actual);
      return ((actual.getMostSignificantBits() ^ uuid.getMostSignificantBits()) & mask.getMostSignificantBits()) == 0
          && ((actual.getLeastSignificantBits() ^ uuid.getLeastSignificantBits()) & mask.getLeastSignificantBits()) == 0;
    }
  }
  private static final Filter EMPTY = new Filter(null, null, null, null, null, null);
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
    return p == null ? advertising.name(address) : p.script.name;
  }

  private boolean location() {
    if (vm.framework.targetSdk() >= 31 && vm.framework.manifest != null &&
        (vm.framework.manifest.permissionFlags("android.permission.BLUETOOTH_SCAN") & 0x10000) != 0) return true;
    return Locations.enabled(vm) && (vm.framework.context.permission("android.permission.ACCESS_FINE_LOCATION") == 0 ||
        vm.framework.targetSdk() < 29 && vm.framework.context.permission("android.permission.ACCESS_COARSE_LOCATION") == 0);
  }

  private final class Scan {
    final Object callback;
    final Obj intent;
    final Map<BleGatt.Preset, Obj> pulses = new IdentityHashMap<>();
    final List<Filter> filters;
    final Options settings;
    final Set<String> seen = new HashSet<>();
    final List<Obj> pending = new ArrayList<>();
    final boolean eligible = location();
    volatile boolean stopped, deliverFinalBatch;
    Obj batchTimer;

    Scan(Object callback, Obj intent, List<Filter> filters, Options settings) {
      this.intent = intent;
      this.callback = callback;
      this.filters = filters;
      this.settings = settings;
    }

    boolean visible() { return !stopped && permitted(); }
    boolean permitted() { return Bluetooth.enabled(vm) && eligible && Bluetooth.allowed(vm, true) && location(); }

    // Each scripted peripheral advertises at its own interval. A replacement at the same
    // address starts a fresh timer, never inheriting the old one's queued event.
    void sight(BleGatt.Preset preset) {
      report(preset.packet, false);
      Obj timer = Tasks.of(() -> {
        synchronized (BleScanner.this) {
          if (!stopped && pulses.containsKey(preset)) sight(preset);
        }
      });
      pulses.put(preset, timer);
      vm.framework.loopers.post(vm.framework.loopers.mainExecutor(), timer, preset.intervalMs());
    }

    void cancel(Obj timer) {
      if (timer != null) vm.framework.loopers.remove(vm.framework.loopers.mainExecutor(), timer);
    }

    void close() {
      stopped = true;
      cancel(batchTimer);
      pending.clear();
      pulses.values().forEach(this::cancel);
      pulses.clear();
    }

    void send(int type, List<Obj> results) {
      // Use the same token path as alarms so one-shot, cancellation and immutable
      // PendingIntents have their normal effect. Never run a receiver under the scanner lock.
      Intents fill = new Intents();
      fill.extras().values.put("android.bluetooth.le.extra.CALLBACK_TYPE", type);
      fill.extras().values.put("android.bluetooth.le.extra.LIST_SCAN_RESULT", new ArrayList<>(results));
      PendingIntents all = PendingIntents.of(vm);
      all.send(intent, 0, Intents.peer(fill), null, null, false);
      synchronized (all) { if (!PendingIntents.of(intent).canceled) return; }
      synchronized (BleScanner.this) {
        if (scans.remove(callback, this)) close();
      }
    }

    boolean accepts(Peripheral p) {
      if (settings.legacy ? !p.params.legacy : settings.phy != 255 && settings.phy != (p.params.legacy ? 1 : p.params.primary))
        return false;
      return filters.isEmpty() || filters.stream().anyMatch(f -> f.accepts(p));
    }

    void report(Peripheral p, boolean lost) {
      if (!visible() || !accepts(p)) return;
      if (!lost && settings.mode == -1 && scans.values().stream().noneMatch(s -> s.settings.mode != -1)) return;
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
      if (settings.delay > 0 && type == 1) pending.add(result);
      else Tasks.post(vm, null, () -> {
        if (!visible()) return;
        if (intent != null) send(type, List.of(result));
        else vm.call(callback, "onScanResult", "(I" + RESULT + ")V", type, result);
      });
    }

    void flush() {
      if (pending.isEmpty()) return;
      List<Obj> batch = new ArrayList<>(pending);
      pending.clear();
      Tasks.post(vm, null, () -> {
        if ((stopped && !deliverFinalBatch) || !permitted()) return;
        if (intent != null) send(1, batch);
        else vm.call(callback, "onBatchScanResults", "(" + LIST + ")V", batch);
      });
    }

    void scheduleBatch() {
      batchTimer = Tasks.of(() -> {
        synchronized (BleScanner.this) {
          if (stopped) return;
          flush();
          scheduleBatch();
        }
      });
      vm.framework.loopers.post(vm.framework.loopers.mainExecutor(), batchTimer, settings.delay);
    }
  }

  synchronized void stopAll() {
    scans.values().forEach(Scan::close);
    scans.clear();
    advertising.clear();
    gatt.off();
    starts.clear();
  }

  private int failed(Object callback, Obj intent, int code) {
    if (intent == null) Tasks.post(vm, null, () -> vm.call(callback, "onScanFailed", "(I)V", code));
    return code;
  }

  private synchronized int start(Object callback, Obj intent, List<?> requested, Options options) {
    if (callback == null || options == null) throw invalid("callback and settings required");
    if (!Bluetooth.enabled(vm)) return failed(callback, intent, 3);
    Bluetooth.need(vm, true);
    if (intent == null && scans.containsKey(callback)) return failed(callback, null, 1);
    List<Filter> filters = new ArrayList<>();
    if (requested != null) for (Object f : requested) filters.add((Filter) ((Obj) f).data);
    if (!options.legacy && options.phy != 1 && options.phy != 3 && options.phy != 255)
      return failed(callback, intent, 4);
    if (options.type != 1 && (filters.isEmpty() || filters.contains(EMPTY)))
      return failed(callback, intent, 4);
    if (intent != null) {
      Scan previous = scans.remove(callback);
      if (previous != null) previous.close();
    }
    long now = vm.framework.now();
    while (!starts.isEmpty() && now - starts.getFirst() > 30_000) starts.removeFirst();
    // Android's scanner silently suppresses the sixth scan inside the 30-second window.
    if (starts.size() >= 5) return 0;
    starts.add(now);
    Scan scan = new Scan(callback, intent, filters, options);
    scans.put(callback, scan);
    for (BleGatt.Preset p : gatt.devices.values()) scan.sight(p);
    advertising.current(p -> scan.report(p, false));
    if (options.delay > 0 && options.type == 1) scan.scheduleBatch();
    return 0;
  }

  private synchronized void stop(Object callback, boolean flush) {
    Bluetooth.need(vm, true);
    if (callback == null) throw invalid("missing callback");
    Scan scan = scans.get(callback);
    if (scan == null) return;
    if (flush) scan.flush();
    else {
      scans.remove(callback);
      // A callback scan owns its last partial batch even after the timers stop.
      // PendingIntent cancellation and adapter shutdown discard buffered reports.
      if (scan.intent == null && scan.settings.delay > 0) {
        scan.deliverFinalBatch = true;
        scan.flush();
      }
      scan.close();
    }
  }

  private void added(String address) {
    BleGatt.Preset preset = gatt.devices.get(address);
    for (Scan scan : scans.values()) scan.sight(preset);
  }

  private void remove(String address) {
    BleGatt.Preset old = gatt.devices.remove(address);
    if (old == null) return;
    old.drop(8);
    old.tell("removed");
    for (Scan scan : scans.values()) {
      scan.cancel(scan.pulses.remove(old));
      scan.report(old.packet, true);
    }
  }

  private final CopyOnWriteArrayList<Socket> programs = new CopyOnWriteArrayList<>();  // on `blewatch`
  private volatile boolean closed;

  /** `blewatch`: the connection hears what the app does with the peripherals and answers for those it adds, until it ends. */
  void serve(Socket socket, Reader in, PrintWriter out) {
    BleFeed feed;
    synchronized (this) {
      if (gatt.feed == null) gatt.feed = new BleFeed(new BleFeed.Radio() {
        @Override public String command(String line, BleFeed.Program from) { return BleScanner.this.command(line, from); }
        @Override public void gone(BleFeed.Program who) {
          synchronized (BleScanner.this) {
            for (var p : List.copyOf(gatt.devices.values())) if (p.owner == who) remove(p.script.address);
          }
        }
      });
      feed = gatt.feed;
    }
    programs.add(socket);
    try {
      if (closed) out.println("error: blewatch: the app is restarting");
      else feed.serve(() -> line(in), out);
    } finally {
      programs.remove(socket);
    }
  }

  /** A line that is too long comes cut off, as a wrong one, and not as the connection's end. */
  private static String line(Reader in) throws IOException {
    StringBuilder b = new StringBuilder();
    for (int c; (c = in.read()) != -1; ) {
      if (c == '\n') return b.toString();
      if (b.length() <= BleFeed.LINE_MAX) b.append((char) c);
    }
    return null;
  }

  /** The app ends: the programs' connections with it. */
  void hangUp() {
    closed = true;
    for (Socket program : programs) {
      try { program.close(); } catch (IOException ignored) {}
    }
  }

  String command(String arg) { return command(arg, null); }

  /** [from]: the program whose own the peripherals that it adds are (`blewatch`), or null. */
  private synchronized String command(String arg, BleFeed.Program from) {
    String command = arg.trim();
    if (command.startsWith("add ")) {
      String json = command.substring(4).stripLeading();
      if (json.startsWith("{") || json.startsWith("[")) {
        List<BlePeripheral> scripts;
        try { scripts = BlePeripheral.parse(json); }
        catch (IllegalArgumentException e) { return "error: " + BrowserJson.quote(e.getMessage()); }
        for (BlePeripheral script : scripts) {
          String address = script.address;
          remove(address);
          gatt.add(script, from);
          added(address);
        }
        return "ok";
      }
    }
    String[] words = command.split("\\s+");
    if (arg.isBlank()) {
      StringBuilder out = new StringBuilder();
      if (gatt.devices.isEmpty()) out.append("no peripherals; ");
      for (BleGatt.Preset preset : gatt.devices.values()) {
        Peripheral p = preset.packet;
        out.append(p.address);
        if (preset.script.name != null) out.append(' ').append(BrowserJson.quote(preset.script.name));
        out.append(" rssi=").append(p.rssi);
        if (Bluetooth.bonded(vm, p.address)) out.append(" bonded");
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
      gatt.add(p, hr, from);
      added(address);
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
    return "error: usage: ble [add JSON|PRESET[:ADDRESS]|remove ADDRESS|all|rssi ADDRESS DBM|notify|set ADDRESS CHAR HEX|disconnect ADDRESS]";
  }

  private static Vm.Thrown invalid(String what) { return new Vm.Thrown(new IllegalArgumentException(what)); }

  Object call(String owner, String method, Obj self, Object[] a) {
    switch (owner) {
      case SCANNER -> {
        switch (method) {
          case "startScan(" + CALLBACK + ")V" -> start(a[0], null, null, DEFAULT);
          case "startScan(" + LIST + SETTINGS + CALLBACK + ")V" -> start(a[2], null, (List<?>) a[0], a[1] == null ? null : (Options) ((Obj) a[1]).data);
          case "startScan(" + LIST + SETTINGS + PendingIntents.TYPE + ")I" -> {
            if (a[2] == null) throw invalid("missing pending intent");
            return start(PendingIntents.of(a[2]), (Obj) a[2], (List<?>) a[0],
                a[1] == null ? DEFAULT : (Options) ((Obj) a[1]).data);
          }
          case "stopScan(" + PendingIntents.TYPE + ")V" -> {
            if (a[0] == null) throw invalid("missing pending intent");
            stop(PendingIntents.of(a[0]), false);
          }
          case "stopScan(" + CALLBACK + ")V" -> stop(a[0], false);
          case "flushPendingScanResults(" + CALLBACK + ")V" -> stop(a[0], true);
          default -> { return Platform.MISSING; }
        }
        return null;
      }
      case FILTER_BUILDER, FILTER -> {
        if (self == null) return Platform.MISSING;
        if (owner.equals(FILTER_BUILDER) && method.equals("<init>()V")) { self.data = EMPTY; return null; }
        Filter f = (Filter) self.data;
        switch (method) {
          case "setDeviceName(" + STRING + ")" + FILTER_BUILDER -> self.data = new Filter(f.address, (String) a[0], f.uuid, f.mask, f.service, f.company);
          case "setDeviceAddress(" + STRING + ")" + FILTER_BUILDER -> {
            if (a[0] != null && !Bluetooth.address((String) a[0])) throw invalid("invalid device address");
            self.data = new Filter((String) a[0], f.name, f.uuid, f.mask, f.service, f.company);
          }
          case "setServiceUuid(" + Binders.UUID + ")" + FILTER_BUILDER,
               "setServiceUuid(" + Binders.UUID + Binders.UUID + ")" + FILTER_BUILDER -> {
            UUID mask = a.length == 2 ? uuid(a[1]) : null;
            if (a[0] == null && mask != null) throw invalid("service UUID required with mask");
            self.data = new Filter(f.address, f.name, uuid(a[0]), mask, f.service, f.company);
          }
          case "setServiceData(" + Binders.UUID + "[B)" + FILTER_BUILDER,
               "setServiceData(" + Binders.UUID + "[B[B)" + FILTER_BUILDER -> {
            if (a[0] == null) throw invalid("service data UUID required");
            var service = new Prefix<>(uuid(a[0]), (byte[]) a[1], a.length == 3 ? (byte[]) a[2] : null);
            self.data = new Filter(f.address, f.name, f.uuid, f.mask, service, f.company);
          }
          case "setManufacturerData(I[B)" + FILTER_BUILDER, "setManufacturerData(I[B[B)" + FILTER_BUILDER -> {
            int id = (int) a[0];
            if (id < 0 && a[1] != null) throw invalid("invalid manufacturer ID");
            var company = new Prefix<>(id, (byte[]) a[1], a.length == 3 ? (byte[]) a[2] : null);
            self.data = new Filter(f.address, f.name, f.uuid, f.mask, f.service, id == -1 ? null : company);
          }
          case "build()" + FILTER -> { return wrap(FILTER, f); }
          case "getDeviceName()" + STRING -> { return f.name; }
          case "getDeviceAddress()" + STRING -> { return f.address; }
          case "getServiceUuid()" + Binders.UUID -> { return parcel(f.uuid); }
          case "getServiceUuidMask()" + Binders.UUID -> { return parcel(f.mask); }
          case "getServiceDataUuid()" + Binders.UUID -> { return f.service == null ? null : parcel(f.service.key); }
          case "getServiceData()[B" -> { return f.service == null ? null : copy(f.service.data); }
          case "getServiceDataMask()[B" -> { return f.service == null ? null : copy(f.service.mask); }
          case "getManufacturerId()I" -> { return f.company == null ? -1 : f.company.key; }
          case "getManufacturerData()[B" -> { return f.company == null ? null : copy(f.company.data); }
          case "getManufacturerDataMask()[B" -> { return f.company == null ? null : copy(f.company.mask); }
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
          case "getAdvertiseFlags()I" -> p.bytes.length >= 3 && p.bytes[0] == 2 && p.bytes[1] == 1 ? p.bytes[2] & 255 : -1;
          case "getTxPowerLevel()I" -> p.data.power ? p.params.dbm : Integer.MIN_VALUE;
          case "getServiceUuids()" + LIST -> p.data.services.isEmpty() ? null : p.data.services.stream().map(this::parcel).toList();
          default -> p.data.read(vm, method, a);
        };
      }
      default -> { return advertising.call(owner, method, self, a); }
    }
  }
}
