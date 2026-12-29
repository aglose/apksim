package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import static dev.apksim.art.Bluetooth.DEVICE;

/** Central GATT for the scanner's presets. The scanner lock guards links, clients and timers.
 * Guest callbacks run outside it, on the requested Handler or one guest worker without a Looper. */
final class BleGatt {
  private static final String P = "Landroid/bluetooth/BluetoothGatt";
  static final String GATT = P + ";", CALLBACK = P + "Callback;", SERVICE = P + "Service;",
      CHAR = P + "Characteristic;", DESCRIPTOR = P + "Descriptor;";
  private static final String CONNECT = "connectGatt(Landroid/content/Context;Z" + CALLBACK;
  private static final String U = "Ljava/util/UUID;", LIST = "Ljava/util/List;";
  private static final int READ = 2, WRITE = 8, NOTIFY = 16;
  private static final int HEART = 0x2A37, SENSOR = 0x2A38, CONTROL = 0x2A39, LEVEL = 0x2A19, CCC = 0x2902;
  private static final HexFormat HEX = HexFormat.of().withUpperCase();
  private final Vm vm;
  private final BleScanner scanner;
  private final Set<Client> clients = new LinkedHashSet<>();
  private ExecutorService binder;

  BleGatt(Vm vm, BleScanner scanner) {
    this.vm = vm;
    this.scanner = scanner;
  }

  private static final class Constants {
    final byte[] enable = {1, 0}, indicate = {2, 0}, disable = {0, 0};
    Constants(Vm vm) {}
  }

  static Object field(Vm vm, String name) {
    Constants c = vm.state(Constants.class, Constants::new);
    return switch (name) {
      case "ENABLE_NOTIFICATION_VALUE" -> c.enable;
      case "ENABLE_INDICATION_VALUE" -> c.indicate;
      case "DISABLE_NOTIFICATION_VALUE" -> c.disable;
      default -> Platform.MISSING;
    };
  }

  static UUID uuid(int id) { return new UUID(((long) id << 32) | 0x1000L, 0x800000805f9b34fbL); }

  // The presets have one characteristic per UUID. An advertisement is immutable, the peripheral
  // survives RSSI changes and keeps its values across disconnects. CCC and MTU last for one link.
  final Map<String, Preset> devices = new LinkedHashMap<>();
  final class Preset {
    BleScanner.Peripheral packet;
    final Map<Integer, byte[]> values = new LinkedHashMap<>();
    final Map<Integer, byte[]> ccc = new HashMap<>();
    final long start = vm.framework.now();
    final int timed, period;
    long changedAt = start;
    boolean ticking;
    byte[] lastWritten;
    int mtu = 23, tx = 1, rx = 1;

    Preset(BleScanner.Peripheral packet, boolean heart) {
      this.packet = packet;
      if (heart) {
        values.put(HEART, new byte[]{0, 72});
        values.put(SENSOR, new byte[]{1});
        values.put(CONTROL, new byte[0]);
      }
      values.put(LEVEL, new byte[]{100});
      timed = heart ? HEART : LEVEL;
      period = heart ? 1000 : 60_000;
    }

    long steps() { return Math.max(0, vm.framework.now() - start) / period; }

    byte[] value(int id) {
      if (id == timed) {
        long n = timed == HEART ? steps() : Math.min(4, steps());
        if (start + n * period > changedAt) {
          if (id == LEVEL) return new byte[]{(byte) (100 - n)};
          int phase = (int) ((n - 1) % 8);
          return new byte[]{0, (byte) (80 - 2 * Math.abs(4 - phase))};
        }
      }
      return values.get(id);
    }

    boolean enabled(int id) { return ccc.containsKey(id) && (ccc.get(id)[0] & 1) != 0; }

    void schedule() {
      if (ticking || !enabled(timed) || timed == LEVEL && steps() >= 4) return;
      if (clients.stream().noneMatch(c -> c.peer == this && c.registered.containsKey(timed))) return;
      ticking = true;
      long next = start + (steps() + 1) * period;
      vm.framework.loopers.postMain(() -> {
        synchronized (scanner) {
          ticking = false;
          changed(timed);
          schedule();
        }
      }, Math.max(0, next - vm.framework.now()));
    }

    void changed(int id) {
      if (!enabled(id)) return;
      for (Client c : clients) {
        Obj ch = c.registered.get(id);
        if (c.peer == this && ch != null) c.deliver(ch, value(id).clone(), true);
      }
    }

    String set(String key, String hex, boolean notify) {
      int id;
      byte[] value;
      try {
        id = key.length() == 36 ? (int) (UUID.fromString(key).getMostSignificantBits() >>> 32) : Integer.parseUnsignedInt(key, 16);
        if (!values.containsKey(id) || key.length() == 36 && !uuid(id).toString().equalsIgnoreCase(key))
          return "error: no such characteristic";
        if (hex.length() > 1024) return "error: value too long";
        value = HEX.parseHex(hex);
      } catch (IllegalArgumentException e) { return "error: invalid characteristic UUID or hex value"; }
      values.put(id, value);
      if (id == timed) changedAt = vm.framework.now();
      if (notify) changed(id);
      return "ok";
    }

    void describe(StringBuilder out) {
      long n = clients.stream().filter(c -> c.peer == this).count();
      out.append(", ").append(n).append(n == 1 ? " connection" : " connections");
      if (n > 0) out.append(" (mtu ").append(mtu).append(')');
      for (int id : values.keySet()) if (enabled(id)) out.append(", notifying ").append(HEX.toHexDigits((short) id));
      if (lastWritten != null) out.append(", written 2A39=").append(HEX.formatHex(lastWritten));
    }

    void drop(int status) {
      for (Client c : clients) if (c.peer == this) c.end(status);
    }
  }

  void add(BleScanner.Peripheral packet, boolean heart) {
    Preset p = new Preset(packet, heart);
    devices.put(packet.address(), p);
    for (Client c : clients) if (c.waiting && c.address.equals(packet.address())) c.join(p);
  }

  void off() {
    for (Client c : clients) if (c.peer != null || c.waiting) c.end(22);
  }

  List<Obj> matching(int[] states) {
    synchronized (scanner) {
      List<Obj> out = new ArrayList<>();
      for (Preset p : devices.values()) {
        int state = clients.stream().anyMatch(c -> c.peer == p) ? 2 : 0;
        if (Arrays.stream(states).anyMatch(s -> s == state)) out.add(Bluetooth.device(vm, p.packet.address()));
      }
      return out;
    }
  }

  // Discovery returns new objects with a local value cache. Attribute handles follow the server's
  // order: service, then declaration and value for each characteristic, then its descriptors.
  private static final class Attribute {
    final int id, handle, properties;
    final Obj parent;
    final Map<UUID, Obj> children = new LinkedHashMap<>();
    volatile byte[] value;
    int writeType = 2;

    Attribute(Obj parent, int id, int handle, int properties) {
      this.parent = parent;
      this.id = id;
      this.handle = handle;
      this.properties = properties;
    }

    Object call(String method, Object[] a) {
      return switch (method) {
        case "getUuid()" + U -> uuid(id);
        case "getInstanceId()I" -> handle;
        case "getType()I" -> 0; // primary
        case "getProperties()I" -> properties;
        case "getPermissions()I" -> ((properties & READ) != 0 ? 1 : 0) | ((properties & WRITE) != 0 ? 16 : 0);
        case "getService()" + SERVICE, "getCharacteristic()" + CHAR -> parent;
        case "getCharacteristics()" + LIST, "getDescriptors()" + LIST -> new ArrayList<>(children.values());
        case "getIncludedServices()" + LIST -> new ArrayList<>();
        case "getCharacteristic(" + U + ")" + CHAR, "getDescriptor(" + U + ")" + DESCRIPTOR -> children.get(a[0]);
        case "getWriteType()I" -> writeType;
        case "setWriteType(I)V" -> { writeType = (int) a[0]; yield null; }
        case "setValue([B)Z" -> { value = (byte[]) a[0]; yield 1; }
        case "getValue()[B" -> value;
        default -> Platform.MISSING;
      };
    }
  }

  private static Attribute attr(Obj o) { return (Attribute) o.data; }

  private final class Client {
    final Obj gatt = vm.allocate(GATT);
    final Obj device;
    final String address;
    final Object callback, handler;
    final Map<UUID, Obj> services = new LinkedHashMap<>();
    final Map<Integer, Obj> registered = new HashMap<>();
    Preset peer;
    boolean auto, waiting, busy, closed;
    int generation;

    Client(Obj device, Object[] a) {
      this.device = device;
      address = ((Bluetooth.Remote) device.data).address();
      auto = (int) a[1] != 0;
      callback = a[2];
      handler = a.length == 6 ? a[5] : null;
      gatt.data = this;
    }

    void post(boolean request, Runnable action) { post(request, null, action); }

    void post(boolean request, Runnable update, Runnable action) {
      int token = generation;
      if (request) busy = true;
      Runnable task = () -> {
        synchronized (scanner) {
          if (closed || token != generation) return;
          if (request) busy = false;
          if (!Bluetooth.allowed(vm, false)) return;
          if (update != null) update.run();
        }
        action.run();
      };
      if (handler != null) Tasks.post(vm, handler, task);
      else {
        if (binder == null) {
          binder = Executors.newSingleThreadExecutor(r -> vm.threads.serviceWorker("Binder:Gatt", r));
          vm.threads.track(binder);
        }
        binder.execute(task);
      }
    }

    void connect() {
      Preset found = devices.get(address);
      if (found != null) { join(found); return; }
      waiting = true;
      int token = generation;
      if (!auto) vm.framework.loopers.postMain(() -> {
        synchronized (scanner) { if (waiting && generation == token) end(133); }
      }, 30_000);
    }

    void join(Preset p) {
      waiting = false;
      peer = p;
      post(false, () -> vm.call(callback, "onConnectionStateChange", "(" + GATT + "II)V", gatt, 0, 2));
    }

    void end(int status) {
      Preset old = peer;
      peer = null;
      busy = false;
      waiting = auto && (status == 8 || status == 19);
      int token = ++generation;
      services.clear();
      registered.clear();
      if (old != null && clients.stream().noneMatch(c -> c.peer == old)) {
        old.ccc.clear();
        old.mtu = 23;
        old.tx = old.rx = 1;
      }
      if (closed) return;
      post(false, () -> vm.call(callback, "onConnectionStateChange", "(" + GATT + "II)V", gatt, status, 0));
      if (waiting && status == 19) vm.framework.loopers.postMain(() -> {
        synchronized (scanner) { if (generation == token && waiting && devices.get(address) == old) join(old); }
      }, 1000);
    }

    Obj attribute(String type, Obj parent, int id, int handle, int properties) {
      Obj o = vm.allocate(type);
      o.data = new Attribute(parent, id, handle, properties);
      (parent == null ? services : attr(parent).children).put(uuid(id), o);
      if ((properties & NOTIFY) != 0) attribute(DESCRIPTOR, o, CCC, handle + 1, READ | WRITE);
      return o;
    }

    void discover() {
      boolean heart = peer.timed == HEART;
      if (heart) {
        Obj hr = attribute(SERVICE, null, 0x180D, 1, 0);
        attribute(CHAR, hr, HEART, 3, NOTIFY);
        attribute(CHAR, hr, SENSOR, 6, READ);
        attribute(CHAR, hr, CONTROL, 8, WRITE);
      }
      Obj battery = attribute(SERVICE, null, 0x180F, heart ? 9 : 1, 0);
      attribute(CHAR, battery, LEVEL, heart ? 11 : 3, READ | NOTIFY);
    }

    boolean owns(Obj obj) {
      if (peer == null || obj == null || !(obj.data instanceof Attribute a)) return false;
      if (a.parent == null) return services.get(uuid(a.id)) == obj;
      return attr(a.parent).children.get(uuid(a.id)) == obj && owns(a.parent);
    }

    void deliver(Obj obj, byte[] value, boolean notification) {
      post(!notification, () -> attr(obj).value = value, () -> {
        if (notification) vm.call(callback, "onCharacteristicChanged", "(" + GATT + CHAR + "[B)V", gatt, obj, value);
        else if (obj.type.equals(DESCRIPTOR)) vm.call(callback, "onDescriptorRead", "(" + GATT + DESCRIPTOR + "I[B)V", gatt, obj, 0, value);
        else vm.call(callback, "onCharacteristicRead", "(" + GATT + CHAR + "[BI)V", gatt, obj, value, 0);
      });
    }

    int write(Obj obj, byte[] data, int type) {
      if (!owns(obj)) return 4; // ERROR_DEVICE_NOT_CONNECTED
      Attribute a = attr(obj);
      if ((a.properties & WRITE) == 0) return 200;
      if (busy) return 201;
      boolean descriptor = obj.type.equals(DESCRIPTOR);
      // The presets support notifications only and their control point requires a response.
      int status = descriptor ? cccStatus(data) : (type == 2 ? 0 : 3);
      byte[] value = data.clone();
      if (status == 0) {
        if (descriptor) {
          peer.ccc.put(attr(a.parent).id, value.clone());
          peer.schedule();
        } else {
          peer.lastWritten = value.clone();
          peer.values.put(a.id, peer.lastWritten);
        }
      }
      post(true, () -> { if (status == 0) a.value = value; }, () -> {
        if (descriptor) vm.call(callback, "onDescriptorWrite", "(" + GATT + DESCRIPTOR + "I)V", gatt, obj, status);
        else vm.call(callback, "onCharacteristicWrite", "(" + GATT + CHAR + "I)V", gatt, obj, status);
      });
      return 0;
    }

    Object call(String method, Object[] a) {
      switch (method) {
        case "getDevice()" + DEVICE -> { return device; }
        case "getServices()" + LIST -> { return new ArrayList<>(services.values()); }
        case "getService(" + U + ")" + SERVICE -> { return services.get(a[0]); }
        case "close()V" -> {
          closed = true;
          clients.remove(this);
          end(0);
          return null;
        }
      }
      Bluetooth.need(vm, false);
      switch (method) {
        case "connect()Z" -> {
          if (closed || peer != null || waiting || !Bluetooth.enabled(vm)) return 0;
          auto = true;
          connect();
          return 1;
        }
        case "disconnect()V" -> {
          if (peer != null || waiting) end(0);
          return null;
        }
        case "discoverServices()Z" -> {
          if (peer == null || busy) return 0;
          services.clear();
          registered.clear();
          post(true, this::discover, () -> vm.call(callback, "onServicesDiscovered", "(" + GATT + "I)V", gatt, 0));
          return 1;
        }
        case "readCharacteristic(" + CHAR + ")Z", "readDescriptor(" + DESCRIPTOR + ")Z" -> {
          Obj obj = (Obj) a[0];
          if (busy || !owns(obj) || (attr(obj).properties & READ) == 0) return 0;
          Attribute item = attr(obj);
          byte[] value = item.id == CCC ? peer.ccc.getOrDefault(attr(item.parent).id, new byte[2]) : peer.value(item.id);
          deliver(obj, value.clone(), false);
          return 1;
        }
        case "writeCharacteristic(" + CHAR + "[BI)I", "writeDescriptor(" + DESCRIPTOR + "[B)I" -> {
          if (a[0] == null || a[1] == null || ((byte[]) a[1]).length > 512)
            throw new Vm.Thrown(new IllegalArgumentException("invalid GATT write"));
          return write((Obj) a[0], (byte[]) a[1], a.length == 3 ? (int) a[2] : 2);
        }
        case "writeCharacteristic(" + CHAR + ")Z", "writeDescriptor(" + DESCRIPTOR + ")Z" -> {
          Obj obj = (Obj) a[0];
          if (!owns(obj)) return 0;
          byte[] value = attr(obj).value;
          return value != null && value.length <= 512 && write(obj, value, attr(obj).writeType) == 0 ? 1 : 0;
        }
        case "setCharacteristicNotification(" + CHAR + "Z)Z" -> {
          Obj obj = (Obj) a[0];
          if (!owns(obj) || (attr(obj).properties & NOTIFY) == 0) return 0;
          if ((int) a[1] == 0) registered.remove(attr(obj).id);
          else registered.put(attr(obj).id, obj);
          peer.schedule();
          return 1;
        }
        case "readRemoteRssi()Z", "requestMtu(I)Z" -> {
          if (peer == null) return 0;
          boolean rssi = a.length == 0;
          int value = rssi ? peer.packet.rssi() : Math.max(23, Math.min(517, (int) a[0]));
          if (!rssi) peer.mtu = value;
          post(false, () -> vm.call(callback, rssi ? "onReadRemoteRssi" : "onMtuChanged", "(" + GATT + "II)V", gatt, value, 0));
          return 1;
        }
        case "readPhy()V", "setPreferredPhy(III)V" -> {
          if (peer == null) return null;
          if (a.length > 0) {
            peer.tx = phy((int) a[0]);
            peer.rx = phy((int) a[1]);
          }
          int tx = peer.tx, rx = peer.rx;
          post(false, () -> vm.call(callback, a.length == 0 ? "onPhyRead" : "onPhyUpdate", "(" + GATT + "III)V", gatt, tx, rx, 0));
          return null;
        }
        default -> { return Platform.MISSING; }
      }
    }
  }

  private static int cccStatus(byte[] data) {
    if (data.length != 2) return 13; // invalid attribute length
    return (data[0] & ~1) == 0 && data[1] == 0 ? 0 : 0xfd; // CCC improperly configured
  }

  private static int phy(int mask) {
    if ((mask & 2) != 0) return 2;
    return (mask & 5) == 4 ? 3 : 1;
  }

  Object call(String owner, String method, Obj self, Object[] a) {
    if (self == null) return Platform.MISSING;
    if (owner.equals(CALLBACK)) {
      // API 33's default methods forward to the deprecated callbacks. Guest overrides of the
      // newer overload run directly, and can still call super to reach this implementation.
      switch (method) {
        case "onCharacteristicRead(" + GATT + CHAR + "[BI)V" ->
            vm.call(self, "onCharacteristicRead", "(" + GATT + CHAR + "I)V", a[0], a[1], a[3]);
        case "onCharacteristicChanged(" + GATT + CHAR + "[B)V" ->
            vm.call(self, "onCharacteristicChanged", "(" + GATT + CHAR + ")V", a[0], a[1]);
        case "onDescriptorRead(" + GATT + DESCRIPTOR + "I[B)V" ->
            vm.call(self, "onDescriptorRead", "(" + GATT + DESCRIPTOR + "I)V", a[0], a[1], a[2]);
        default -> { return Platform.MISSING; }
      }
      return null;
    }
    synchronized (scanner) {
      if (owner.equals(DEVICE)) {
        switch (method) {
          case CONNECT + ")" + GATT, CONNECT + "I)" + GATT, CONNECT + "II)" + GATT, CONNECT + "IILandroid/os/Handler;)" + GATT -> {
            Bluetooth.need(vm, false);
            if (a[2] == null) throw new Vm.Thrown(new NullPointerException("callback"));
            if (!Bluetooth.enabled(vm) || a.length >= 4 && (int) a[3] != 0 && (int) a[3] != 2) return null;
            Client c = new Client(self, a);
            clients.add(c);
            c.connect();
            return c.gatt;
          }
        }
      }
      if (self.data instanceof Client client) return client.call(method, a);
      if (self.data instanceof Attribute item) return item.call(method, a);
      return Platform.MISSING;
    }
  }
}
