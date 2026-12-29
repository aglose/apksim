package dev.apksim.art;

import dev.apksim.art.BleScanner.Peripheral;
import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.function.Consumer;

/** Legacy guest advertisements loop back to scanners in this VM only. Sessions, peripheral
 * snapshots and scanner registrations change under the same lock. Callbacks run outside it. */
final class BleAdvertising {
  private static final String P = "Landroid/bluetooth/le/";
  static final String ADVERTISER = P + "BluetoothLeAdvertiser;", CALLBACK = P + "AdvertiseCallback;",
      SETTINGS = P + "AdvertiseSettings;", BUILDER = P + "AdvertiseSettings$Builder;",
      DATA = P + "AdvertiseData;", DATA_BUILDER = P + "AdvertiseData$Builder;";
  private record Settings(int mode, int power, boolean connectable, int timeout) {
    int interval() { return switch (mode) { case 2 -> 100; case 1 -> 250; default -> 1000; }; }
    int dbm() { return switch (power) { case 0 -> -21; case 1 -> -15; case 2 -> -7; default -> 1; }; }
  }

  private record Data(List<UUID> services, boolean name, boolean power) {
    byte[] encode(boolean flags, String model, int dbm) {
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      if (flags) out.writeBytes(new byte[]{2, 1, 6}); // general discoverable, no classic radio
      // Bluetooth uses little endian for UUIDs, including the 128-bit form.
      for (int width : new int[]{2, 4, 16}) {
        ByteArrayOutputStream group = new ByteArrayOutputStream();
        for (UUID uuid : services) {
          long high = uuid.getMostSignificantBits(), low = uuid.getLeastSignificantBits();
          boolean base = low == 0x800000805f9b34fbL && (high & 0xffffffffL) == 0x1000;
          if (width != (!base ? 16 : high >>> 48 == 0 ? 2 : 4)) continue;
          if (width == 16) for (int i = 0; i < 8; i++) group.write((byte) (low >>> (i * 8)));
          else high >>>= 32;
          for (int i = 0; i < Math.min(8, width); i++) group.write((byte) (high >>> (i * 8)));
        }
        if (group.size() > 0) {
          out.write(group.size() + 1);
          out.write(width == 2 ? 3 : width == 4 ? 5 : 7);
          out.writeBytes(group.toByteArray());
        }
      }
      if (power) out.writeBytes(new byte[]{2, 10, (byte) dbm});
      if (name) {
        byte[] text = model.getBytes(StandardCharsets.UTF_8);
        out.write(text.length + 1);
        out.write(9);
        out.writeBytes(text);
      }
      return out.toByteArray();
    }
  }
  private static final Data EMPTY = new Data(List.of(), false, false);
  private final Map<Object, Peripheral> active = new IdentityHashMap<>();
  private final Vm vm;
  private final BleScanner scanner;
  private int sequence;

  BleAdvertising(Vm vm, BleScanner scanner) {
    this.vm = vm;
    this.scanner = scanner;
  }

  static Peripheral preset(String address, boolean hr) {
    int uuid = hr ? 0x180D : 0x180F;
    String name = hr ? "apksim HR" : "apksim Battery";
    Data data = new Data(List.of(BleGatt.uuid(uuid)), true, false);
    return new Peripheral(address, name, hr ? -58 : -70, data.services, true, Integer.MIN_VALUE, data.encode(true, name, 0));
  }

  void clear() { active.clear(); }
  int size() { return active.size(); }
  void current(Consumer<Peripheral> send) { active.values().forEach(send); }
  String name(String address) {
    for (Peripheral p : active.values()) if (p.address().equals(address)) return p.name();
    return null;
  }

  private void check() {
    String permission = vm.framework.targetSdk() >= 31 ? "android.permission.BLUETOOTH_ADVERTISE" : "android.permission.BLUETOOTH_ADMIN";
    if (vm.framework.context.permission(permission) != 0) throw new Vm.Thrown(new SecurityException("requires " + permission));
  }

  private void fail(Object callback, int reason) {
    Tasks.post(vm, null, () -> vm.call(callback, "onStartFailure", "(I)V", reason));
  }

  private void stop(Object callback) {
    Peripheral p = active.remove(callback);
    if (p != null) scanner.advertise(p, true);
  }

  private void pulse(Object callback, Peripheral p, int interval) {
    vm.framework.loopers.postMain(() -> {
      synchronized (scanner) {
        if (active.get(callback) != p) return;
        scanner.advertise(p, false);
        pulse(callback, p, interval);
      }
    }, interval);
  }

  private void start(Obj options, Obj body, Obj response, Object callback) {
    if (options == null || callback == null) throw invalid("settings and callback required");
    if (!Bluetooth.enabled(vm)) { fail(callback, 4); return; }
    if (active.containsKey(callback)) { fail(callback, 3); return; }
    if (active.size() >= 5) { fail(callback, 2); return; }
    Settings settings = (Settings) options.data;
    Data data = body == null ? EMPTY : (Data) body.data;
    Data extra = response == null ? EMPTY : (Data) response.data;
    String name = data.name || extra.name ? Bluetooth.localName(vm) : null;
    byte[] first = data.encode(settings.connectable, name, settings.dbm());
    byte[] second = extra.encode(false, name, settings.dbm());
    if (first.length > 31 || second.length > 31) { fail(callback, 1); return; }
    byte[] bytes = java.util.Arrays.copyOf(first, first.length + second.length);
    System.arraycopy(second, 0, bytes, first.length, second.length);
    List<UUID> services = new ArrayList<>(data.services);
    services.addAll(extra.services);
    int id = ++sequence;
    String address = String.format(Locale.ROOT, "C1:00:%02X:%02X:%02X:%02X", id >>> 24, id >>> 16 & 255, id >>> 8 & 255, id & 255);
    Peripheral p = new Peripheral(address, name, settings.dbm() - 50, List.copyOf(services), settings.connectable,
        data.power || extra.power ? settings.dbm() : Integer.MIN_VALUE, bytes);
    active.put(callback, p);
    Tasks.post(vm, null, () -> {
      synchronized (scanner) { if (active.get(callback) != p) return; }
      vm.call(callback, "onStartSuccess", "(" + SETTINGS + ")V", options);
    });
    scanner.advertise(p, false);
    if (settings.timeout > 0) vm.framework.loopers.postMain(() -> {
      synchronized (scanner) { if (active.get(callback) == p) stop(callback); }
    }, settings.timeout);
    pulse(callback, p, settings.interval());
  }

  private static Vm.Thrown invalid(String what) { return new Vm.Thrown(new IllegalArgumentException(what)); }
  private Obj wrap(String type, Object data) {
    Obj out = vm.allocate(type);
    out.data = data;
    return out;
  }

  Object call(String owner, String method, Obj self, Object[] a) {
    if (self == null) return Platform.MISSING;
    switch (owner) {
      case ADVERTISER -> {
        synchronized (scanner) {
          switch (method) {
            case "startAdvertising(" + SETTINGS + DATA + CALLBACK + ")V" -> {
              check();
              start((Obj) a[0], (Obj) a[1], null, a[2]);
            }
            case "startAdvertising(" + SETTINGS + DATA + DATA + CALLBACK + ")V" -> {
              check();
              start((Obj) a[0], (Obj) a[1], (Obj) a[2], a[3]);
            }
            case "stopAdvertising(" + CALLBACK + ")V" -> {
              check();
              if (a[0] == null) throw invalid("callback required");
              stop(a[0]);
            }
            default -> { return Platform.MISSING; }
          }
        }
        return null;
      }
      case SETTINGS, BUILDER -> {
        Settings old = (Settings) self.data;
        switch (method) {
          case "<init>()V" -> { self.data = new Settings(0, 2, true, 0); return null; }
          case "setAdvertiseMode(I)" + BUILDER -> {
            int mode = (int) a[0];
            if (mode < 0 || mode > 2) throw invalid("invalid mode");
            self.data = new Settings(mode, old.power, old.connectable, old.timeout);
          }
          case "setTxPowerLevel(I)" + BUILDER -> {
            int power = (int) a[0];
            if (power < 0 || power > 3) throw invalid("invalid TX power");
            self.data = new Settings(old.mode, power, old.connectable, old.timeout);
          }
          case "setTimeout(I)" + BUILDER -> {
            int duration = (int) a[0];
            if (duration < 0 || duration > 180000) throw invalid("invalid advertising timeout");
            self.data = new Settings(old.mode, old.power, old.connectable, duration);
          }
          case "setConnectable(Z)" + BUILDER -> self.data = new Settings(old.mode, old.power, (int) a[0] != 0, old.timeout);
          case "build()" + SETTINGS -> { return wrap(SETTINGS, old); }
          case "getMode()I" -> { return old.mode; }
          case "getTxPowerLevel()I" -> { return old.power; }
          case "getTimeout()I" -> { return old.timeout; }
          case "isConnectable()Z" -> { return old.connectable ? 1 : 0; }
          default -> { return Platform.MISSING; }
        }
        return self;
      }
      case DATA_BUILDER, DATA -> {
        Data old = (Data) self.data;
        switch (method) {
          case "<init>()V" -> { self.data = EMPTY; return null; }
          case "addServiceUuid(" + Binders.UUID + ")" + DATA_BUILDER -> {
            if (a[0] == null) throw invalid("null UUID");
            List<UUID> list = new ArrayList<>(old.services);
            list.add((UUID) ((Obj) a[0]).data);
            self.data = new Data(List.copyOf(list), old.name, old.power);
          }
          case "setIncludeDeviceName(Z)" + DATA_BUILDER -> self.data = new Data(old.services, (int) a[0] != 0, old.power);
          case "setIncludeTxPowerLevel(Z)" + DATA_BUILDER -> self.data = new Data(old.services, old.name, (int) a[0] != 0);
          case "build()" + DATA -> { return wrap(DATA, old); }
          case "getIncludeDeviceName()Z" -> { return old.name ? 1 : 0; }
          case "getIncludeTxPowerLevel()Z" -> { return old.power ? 1 : 0; }
          case "getServiceUuids()Ljava/util/List;" -> { return old.services.stream().map(uuid -> wrap(Binders.UUID, uuid)).toList(); }
          default -> { return Platform.MISSING; }
        }
        return self;
      }
      default -> { return Platform.MISSING; }
    }
  }
}
