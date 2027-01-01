package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.art.BlePeripheral.Characteristic;
import dev.apksim.art.BlePeripheral.Descriptor;
import dev.apksim.BleFeed;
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
import java.util.concurrent.RejectedExecutionException;

import static dev.apksim.art.Bluetooth.DEVICE;

/** Central GATT for the scanner's presets. The scanner lock guards links, clients and timers.
 * Guest callbacks run outside it, on the requested Handler or one guest worker without a Looper. */
final class BleGatt {
  private static final String P = "Landroid/bluetooth/BluetoothGatt";
  static final String GATT = P + ";", CALLBACK = P + "Callback;", SERVICE = P + "Service;",
      CHAR = P + "Characteristic;", DESCRIPTOR = P + "Descriptor;";
  private static final String CONNECT = "connectGatt(Landroid/content/Context;Z" + CALLBACK;
  private static final String U = "Ljava/util/UUID;", LIST = "Ljava/util/List;";
  private static final int READ = 2, NO_RESPONSE = 4, WRITE = 8, NOTIFY = 16, INDICATE = 32, SIGNED = 64;
  private static final HexFormat HEX = HexFormat.of().withUpperCase();
  /** How long a request may go unanswered before the link is given up (the specification's ATT transaction timeout). */
  private static final long ATT_TIMEOUT_MS = 30_000;
  private static final int INSUFFICIENT_AUTHENTICATION = 5, INSUFFICIENT_ENCRYPTION = 15;
  private final Vm vm;
  private final BleScanner scanner;
  private final Set<Client> clients = new LinkedHashSet<>();
  private ExecutorService binder;
  BleFeed feed;  // null until a program asks for `blewatch`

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

  // Attribute handles, unlike UUIDs, are unique across a peripheral's services. All
  // clients on that link share the negotiated MTU, PHY, values and CCC settings.
  final Map<String, Preset> devices = new LinkedHashMap<>();
  final class Preset {
    BleScanner.Peripheral packet;
    final BlePeripheral script;
    final Map<Integer, byte[]> ccc = new HashMap<>();
    int mtu = 23, tx = 1, rx = 1;

    final BleFeed.Program owner;  // the program that added it and answers for it (`blewatch`), or null

    Preset(BlePeripheral script, BleFeed.Program owner) {
      this.owner = owner;
      this.script = script;
      packet = script.packet();
      long now = vm.framework.now();
      for (var service : script.services) for (var ch : service.characteristics)
        ch.timelineStart = ch.valueAt = now;
    }

    void tell(String event) {
      if (feed != null) feed.tell(script.address, event);
    }

    boolean bondable() { return script.bondable; }
    boolean connectable() { return script.connectable; }
    int latencyMs() { return script.latencyMs; }
    int intervalMs() { return script.intervalMs; }

    long steps(Characteristic ch) {
      return Math.max(0, vm.framework.now() - ch.timelineStart) / ch.timelineEveryMs;
    }

    byte[] value(Characteristic ch) {
      if (ch.timeline == null) return ch.value;
      long n = steps(ch);
      int size = ch.timeline.size();
      if (!ch.timelineLoop) n = Math.min(n, size);
      if (n == 0 || ch.timelineStart + n * ch.timelineEveryMs <= ch.valueAt) return ch.value;
      return ch.timeline.get((int) ((n - 1) % size));
    }

    boolean enabled(Characteristic ch) {
      byte[] bits = ccc.get(ch.handle);
      return bits != null && (bits[0] & 3) != 0;
    }

    void schedule() {
      for (var service : script.services) for (var ch : service.characteristics) schedule(ch);
    }

    void schedule(Characteristic ch) {
      if (ch.timeline == null || ch.ticking || !enabled(ch)) return;
      if (clients.stream().noneMatch(c -> c.peer == this && c.registered.containsKey(ch.handle))) return;
      long ticks = steps(ch);
      if (!ch.timelineLoop && ticks >= ch.timeline.size()) return;
      ch.ticking = true;
      long next = ch.timelineStart + (ticks + 1) * ch.timelineEveryMs;
      vm.framework.loopers.postMain(() -> {
        synchronized (scanner) {
          ch.ticking = false;
          if (devices.get(script.address) != this) return;
          changed(ch);
          schedule(ch);
        }
      }, Math.max(0, next - vm.framework.now()));
    }

    void changed(Characteristic ch) {
      if (!enabled(ch)) return;
      for (Client c : clients) {
        Obj obj = c.registered.get(ch.handle);
        if (c.peer == this && obj != null) c.deliver(obj, value(ch).clone(), true, 0);
      }
    }

    String set(String key, String hex, boolean notify) {
      try {
        Characteristic ch = script.characteristic(BlePeripheral.uuid(key));
        if (ch == null) return "error: no such characteristic";
        if (hex.length() > 1024) return "error: value too long";
        ch.value = hex.equals("-") ? new byte[0] : HEX.parseHex(hex);
        ch.valueAt = vm.framework.now();
        if (notify) changed(ch);
        return "ok";
      } catch (IllegalArgumentException e) { return "error: invalid characteristic UUID or hex value"; }
    }

    void describe(StringBuilder out) {
      long n = clients.stream().filter(c -> c.peer == this).count();
      out.append(", ").append(n).append(n == 1 ? " connection" : " connections");
      if (n > 0) out.append(" (mtu ").append(mtu).append(')');
      for (var service : script.services) for (var ch : service.characteristics) {
        if (enabled(ch)) out.append(", notifying ").append(BlePeripheral.shortName(ch.uuid));
        if (ch.lastWritten != null) out.append(", written ").append(BlePeripheral.shortName(ch.uuid))
            .append('=').append(HEX.formatHex(ch.lastWritten));
      }
    }

    void drop(int status) { drop(status, status == 19); }

    /** [back]: it advertises on, so a background connection is up again one interval later. */
    void drop(int status, boolean back) {
      for (Client c : clients) if (c.peer == this) c.end(status, back);
    }
  }

  void unbond(String address) {
    Preset old = devices.get(address);
    if (old != null && clients.stream().noneMatch(c -> c.peer == old)) old.ccc.clear();
  }

  void add(BleScanner.Peripheral packet, boolean heart, BleFeed.Program owner) {
    add(BlePeripheral.preset(packet, heart), owner);
  }

  void add(BlePeripheral script, BleFeed.Program owner) {
    Preset p = new Preset(script, owner);
    devices.put(script.address, p);
    p.tell("added");
    if (Bluetooth.enabled(vm) && p.connectable()) for (Client c : clients) if (c.waiting && c.address.equals(script.address)) c.join(p);
  }

  void on() {
    for (Client c : clients) if (c.waiting) c.connect();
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
    final UUID id;
    final int handle, properties;
    final Obj parent;
    final List<Obj> children = new ArrayList<>();
    volatile byte[] value;
    int writeType = 2;

    Attribute(Obj parent, UUID id, int handle, int properties) {
      this.parent = parent;
      this.id = id;
      this.handle = handle;
      this.properties = properties;
    }

    Object call(String method, Object[] a) {
      return switch (method) {
        case "getUuid()" + U -> id;
        case "getInstanceId()I" -> handle;
        case "getType()I" -> properties; // service type
        case "getProperties()I" -> properties;
        case "getPermissions()I" -> ((properties & READ) != 0 ? 1 : 0) | ((properties & WRITE) != 0 ? 16 : 0);
        case "getService()" + SERVICE, "getCharacteristic()" + CHAR -> parent;
        case "getCharacteristics()" + LIST, "getDescriptors()" + LIST -> new ArrayList<>(children);
        case "getIncludedServices()" + LIST -> new ArrayList<>();
        case "getCharacteristic(" + U + ")" + CHAR, "getDescriptor(" + U + ")" + DESCRIPTOR -> find(children, a[0]);
        case "getWriteType()I" -> writeType;
        case "setWriteType(I)V" -> { writeType = (int) a[0]; yield null; }
        case "setValue([B)Z" -> { value = (byte[]) a[0]; yield 1; }
        case "getValue()[B" -> value;
        default -> Platform.MISSING;
      };
    }
  }

  private static Attribute attr(Obj o) { return (Attribute) o.data; }

  private static Obj find(List<Obj> attributes, Object of) {
    Object uuid = Interpreter.identity(of);  // one that the app made with `new` comes in a wrapper
    for (Obj o : attributes) if (attr(o).id.equals(uuid)) return o;
    return null;
  }

  private final class Client {
    final Obj gatt = vm.allocate(GATT);
    final Obj device;
    final String address;
    final Object callback, handler;
    final List<Obj> services = new ArrayList<>();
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
      if (peer != null && peer.latencyMs() > 0) {
        vm.framework.loopers.postMain(() -> {
          synchronized (scanner) { if (!closed && token == generation) dispatch(task); }
        }, peer.latencyMs());
      } else dispatch(task);
    }

    void dispatch(Runnable task) {
      if (handler != null) Tasks.post(vm, handler, task);
      else {
        if (binder == null) {
          binder = Executors.newSingleThreadExecutor(r -> vm.threads.serviceWorker("Binder:Gatt", r));
          vm.threads.track(binder);
        }
        try { binder.execute(task); }
        catch (RejectedExecutionException e) { /* the app has ended, before the program whose peripheral it was */ }
      }
    }

    void connect() {
      Preset found = devices.get(address);
      if (found != null && found.connectable()) { join(found); return; }
      waiting = true;
      int token = generation;
      if (!auto) vm.framework.loopers.postMain(() -> {
        synchronized (scanner) { if (waiting && generation == token) end(133); }
      }, 30_000);
    }

    void join(Preset p) {
      waiting = false;
      if (clients.stream().noneMatch(c -> c.peer == p)) p.tell("connected");
      peer = p;
      post(false, () -> vm.call(callback, "onConnectionStateChange", "(" + GATT + "II)V", gatt, 0, 2));
    }

    void end(int status) { end(status, status == 19); }

    void end(int status, boolean back) {
      Preset old = peer;
      peer = null;
      busy = false;
      waiting = !closed && auto && (status == 8 || status == 19 || status == 22);
      int token = ++generation;
      services.clear();
      registered.clear();
      if (old != null && clients.stream().noneMatch(c -> c.peer == old)) {
        old.tell("disconnected");
        if (!Bluetooth.bonded(vm, address)) old.ccc.clear();
        old.mtu = 23;
        old.tx = old.rx = 1;
      }
      if (closed) return;
      post(false, () -> vm.call(callback, "onConnectionStateChange", "(" + GATT + "II)V", gatt, status, 0));
      if (waiting && back) vm.framework.loopers.postMain(() -> {
        synchronized (scanner) { if (generation == token && waiting && devices.get(address) == old) join(old); }
      }, old.intervalMs());
    }

    Obj attribute(String type, Obj parent, UUID id, int handle, int properties) {
      Obj o = vm.allocate(type);
      o.data = new Attribute(parent, id, handle, properties);
      if (type.equals(CHAR) && (properties & NO_RESPONSE) != 0) attr(o).writeType = 1;
      (parent == null ? services : attr(parent).children).add(o);
      return o;
    }

    void discover() {
      for (var service : peer.script.services) {
        Obj s = attribute(SERVICE, null, service.uuid, service.handle, service.primary ? 0 : 1);
        for (var ch : service.characteristics) {
          Obj c = attribute(CHAR, s, ch.uuid, ch.handle, ch.properties);
          for (var d : ch.descriptors) attribute(DESCRIPTOR, c, d.uuid, d.handle, READ | WRITE);
        }
      }
    }

    boolean owns(Obj obj) {
      if (peer == null || obj == null || !(obj.data instanceof Attribute a)) return false;
      return a.parent == null ? services.contains(obj) : attr(a.parent).children.contains(obj) && owns(a.parent);
    }

    /** The app's request [what]: [then] with its answer, and everybody hears of it. A scripted one's is [own], at once. A
     * program's own answers when it likes: the request is under way until then, on a link that has to last as long. */
    void request(String what, byte[] own, BleFeed.Answer then) { request(what, what, own, then, 0); }

    /** [retries] so far: BluetoothGatt asks again twice after a refusal that pairing or encryption could lift, first
     * for a link without MITM protection, then for one with it, and only then tells the app. [next] is what it asks then. */
    void request(String what, String next, byte[] own, BleFeed.Answer then, int retries) {
      Preset asked = peer;
      if (asked.owner == null) {
        then.is(0, own);
        if (feed != null) asked.tell(what + (what.startsWith("read ") ? " " + BleFeed.hex(own) : ""));
        return;
      }
      int token = generation;
      busy = true;
      Obj[] timeout = {null};
      int id = asked.owner.ask(address, what, (status, value) -> {
        synchronized (scanner) {
          vm.framework.loopers.remove(vm.framework.loopers.mainExecutor(), timeout[0]);
          if (closed || token != generation) return;
          boolean again = (status == INSUFFICIENT_AUTHENTICATION || status == INSUFFICIENT_ENCRYPTION) && retries < 2;
          if (!again) then.is(status, value);
          asked.tell(what + (status != 0 ? " refused " + status : what.startsWith("read ") ? " " + BleFeed.hex(value) : ""));
          if (again) request(next, next, own, then, retries + 1);
        }
      });
      timeout[0] = Tasks.of(() -> {
        synchronized (scanner) {
          if (asked.owner.forget(id) && !closed && token == generation) asked.drop(8, true);
        }
      });
      vm.framework.loopers.post(vm.framework.loopers.mainExecutor(), timeout[0], ATT_TIMEOUT_MS);
    }

    void deliver(Obj obj, byte[] value, boolean notification, int status) {
      post(!notification, () -> { if (status == 0) attr(obj).value = value; }, () -> {
        if (notification) vm.call(callback, "onCharacteristicChanged", "(" + GATT + CHAR + "[B)V", gatt, obj, value);
        else if (obj.type.equals(DESCRIPTOR)) vm.call(callback, "onDescriptorRead", "(" + GATT + DESCRIPTOR + "I[B)V", gatt, obj, status, value);
        else vm.call(callback, "onCharacteristicRead", "(" + GATT + CHAR + "[BI)V", gatt, obj, value, status);
      });
    }

    int write(Obj obj, byte[] data, int type) {
      if (!owns(obj)) return 4; // ERROR_DEVICE_NOT_CONNECTED
      Attribute a = attr(obj);
      if ((a.properties & (WRITE | NO_RESPONSE | SIGNED)) == 0) return 200;
      if (busy) return 201;
      boolean descriptor = obj.type.equals(DESCRIPTOR);
      byte[] value = data.clone();
      int status = 0;
      if (descriptor) {
        if (a.id.equals(BlePeripheral.CCC)) {
          Attribute parent = attr(a.parent);
          status = cccStatus(value, parent.properties);
          if (status == 0) {
            request(feed == null ? "" : "subscribe " + BlePeripheral.shortName(parent.id) + " " + BleFeed.wanted(value), null, (st, none) -> {
              if (st == 0) {
                peer.ccc.put(parent.handle, value);
                peer.schedule();
              }
              wrote(obj, value, st);
            });
            return 0;
          }
        } else {
          ((Descriptor) peer.script.descriptor(a.handle)[1]).value = value.clone();
        }
      } else if ((a.properties & (type == 1 ? NO_RESPONSE : WRITE | SIGNED)) == 0) status = 3;
      else if (type == 1 && value.length > peer.mtu - 3) status = 13;
      else {
        String rest = feed == null ? "" : BlePeripheral.shortName(a.id) + " " + BleFeed.hex(value);
        // The framework writes again with the characteristic's own type, not the one this write was given.
        request((type == 1 ? "write-no-response " : "write ") + rest, (a.writeType == 1 ? "write-no-response " : "write ") + rest, null, (st, none) -> {
          if (st == 0) {
            Characteristic ch = peer.script.characteristic(a.handle);
            ch.lastWritten = ch.value = value.clone();
            ch.writes++;
            ch.valueAt = vm.framework.now();
          }
          wrote(obj, value, st);
        }, 0);
        return 0;
      }
      wrote(obj, value, status);
      return 0;
    }

    void wrote(Obj obj, byte[] value, int status) {
      post(true, () -> { if (status == 0) attr(obj).value = value; }, () -> {
        if (obj.type.equals(DESCRIPTOR)) vm.call(callback, "onDescriptorWrite", "(" + GATT + DESCRIPTOR + "I)V", gatt, obj, status);
        else vm.call(callback, "onCharacteristicWrite", "(" + GATT + CHAR + "I)V", gatt, obj, status);
      });
    }

    Object call(String method, Object[] a) {
      switch (method) {
        case "getDevice()" + DEVICE -> { return device; }
        case "getServices()" + LIST -> { return new ArrayList<>(services); }
        case "getService(" + U + ")" + SERVICE -> { return find(services, a[0]); }
        case "requestConnectionPriority(I)Z" -> {
          int priority = (int) a[0];
          if (priority < 0 || priority > 3)
            throw new Vm.Thrown(new IllegalArgumentException("connectionPriority not within valid range"));
          // Android checks registration before calling the service. A pending or auto-connect
          // client is still registered, but only a live link can send a parameter update.
          if (closed || peer == null && !waiting && !auto) return 0;
          Bluetooth.need(vm, false);
          if (peer != null) {
            // Intervals in 1.25 ms units. DCK uses the same interval as balanced on this device.
            int interval = priority == 1 ? 6 : priority == 2 ? 80 : 36;
            int latency = priority == 2 ? 2 : 0;
            post(false, () -> vm.call(callback, "onConnectionUpdated", "(" + GATT + "IIII)V",
                gatt, interval, latency, 500, 0));
          }
          return 1;
        }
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
          byte[] value;
          if (obj.type.equals(CHAR)) {
            Characteristic ch = peer.script.characteristic(item.handle);
            request(feed == null ? "" : "read " + BlePeripheral.shortName(item.id), peer.value(ch).clone(), (status, read) -> {
              if (peer.owner != null && status == 0) {
                ch.value = read.clone();
                ch.valueAt = vm.framework.now();
              }
              deliver(obj, read, false, status);
            });
            return 1;
          }
          if (item.id.equals(BlePeripheral.CCC)) value = peer.ccc.getOrDefault(attr(item.parent).handle, new byte[2]);
          else value = ((Descriptor) peer.script.descriptor(item.handle)[1]).value;
          deliver(obj, value.clone(), false, 0);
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
          if (!owns(obj) || (attr(obj).properties & (NOTIFY | INDICATE)) == 0) return 0;
          if ((int) a[1] == 0) registered.remove(attr(obj).handle);
          else registered.put(attr(obj).handle, obj);
          peer.schedule();
          return 1;
        }
        case "readRemoteRssi()Z", "requestMtu(I)Z" -> {
          if (peer == null) return 0;
          boolean rssi = a.length == 0;
          int value = rssi ? peer.packet.rssi() : Math.max(23, Math.min(peer.script.mtu, Math.min(517, (int) a[0])));
          if (!rssi) {
            peer.mtu = value;
            peer.tell("mtu " + value);
          }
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

  private static int cccStatus(byte[] data, int properties) {
    if (data.length != 2) return 13; // invalid attribute length
    int allowed = ((properties & NOTIFY) != 0 ? 1 : 0) | ((properties & INDICATE) != 0 ? 2 : 0);
    return (data[0] & ~allowed) == 0 && data[1] == 0 ? 0 : 0xfd; // CCC improperly configured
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
