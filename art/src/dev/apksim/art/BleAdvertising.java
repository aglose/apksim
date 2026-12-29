package dev.apksim.art;

import dev.apksim.art.BleScanner.Peripheral;
import dev.apksim.art.Vm.Obj;
import java.util.IdentityHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.function.Consumer;

/** Guest advertisements loop back to scanners in this VM only. Sessions, peripheral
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

  static final int MAX_DATA = 1650;
  static final String SET = P + "AdvertisingSet;", SET_CALLBACK = P + "AdvertisingSetCallback;",
      PERIODIC = P + "PeriodicAdvertisingParameters;", HANDLER = "Landroid/os/Handler;";
  private static final String START = "startAdvertisingSet(" + BleParameters.TYPE + DATA + DATA + PERIODIC + DATA;
  private final Map<Object, Session> active = new IdentityHashMap<>();
  private final Vm vm;
  private final BleScanner scanner;
  private int sequence;

  BleAdvertising(Vm vm, BleScanner scanner) {
    this.vm = vm;
    this.scanner = scanner;
  }

  static Peripheral preset(String address, boolean hr) {
    String name = hr ? "apksim HR" : "apksim Battery";
    BleAdvertisingData data = new BleAdvertisingData();
    data.services.add(BleGatt.uuid(hr ? 0x180D : 0x180F));
    data.name = true;
    BleParameters params = new BleParameters();
    params.connectable = params.legacy = params.scannable = true;
    return new Peripheral(address, name, hr ? -58 : -70, data, params, 255, data.encode(true, name, 0, 31));
  }

  void clear() {
    for (Session s : active.values()) s.disable();
    active.clear();
  }
  int size() { return active.size(); }
  void current(Consumer<Peripheral> send) {
    if (!allowed()) return;
    for (Session s : active.values()) if (s.enabled && vm.framework.now() < s.until) send.accept(s.packet);
  }
  String name(String address) {
    for (Session s : active.values()) if (s.enabled && s.address.equals(address)) return s.packet.name();
    return null;
  }

  private boolean allowed() {
    String permission = vm.framework.targetSdk() >= 31 ? "android.permission.BLUETOOTH_ADVERTISE" : "android.permission.BLUETOOTH_ADMIN";
    return vm.framework.context.permission(permission) == 0;
  }

  private void check() {
    if (!allowed()) throw new Vm.Thrown(new SecurityException("Bluetooth advertising permission required"));
  }

  private void fail(Object callback, int reason) {
    Tasks.post(vm, null, () -> vm.call(callback, "onStartFailure", "(I)V", reason));
  }

  private void stop(Object callback) {
    Session s = active.remove(callback);
    if (s == null) return;
    s.disable();
    if (s.set != null) Tasks.post(vm, s.handler, () -> vm.call(callback, "onAdvertisingSetStopped", "(" + SET + ")V", s.set));
  }

  private static void limits(int duration, int events) {
    if (duration < 0 || duration > 65535 || events < 0 || events > 255) throw invalid("invalid advertising limits");
  }

  // A disabled set retains its handle, data and SID. Stop disposes of it. A new enable invalidates
  // timers from the previous generation, including a previous duration on the very same handle.
  private final class Session {
    final Object callback, handler;
    final Obj set;
    final String address;
    final int sid;
    BleAdvertisingData data, response;
    Peripheral packet;
    boolean enabled;
    int generation;
    long until;
    Obj timer;

    Session(Object callback, Object handler, boolean legacyApi) {
      this.callback = callback;
      this.handler = handler;
      set = legacyApi ? null : wrap(SET, this);
      int id = ++sequence;
      address = String.format(Locale.ROOT, "C1:00:%02X:%02X:%02X:%02X", id >>> 24, id >>> 16 & 255, id >>> 8 & 255, id & 255);
      int used = 0;
      for (Session s : active.values()) used |= 1 << s.sid;
      sid = Integer.numberOfTrailingZeros(~used);
    }

    int configure(BleParameters p, BleAdvertisingData next, BleAdvertisingData extra, boolean updatingResponse) {
      int limit = p.legacy ? 31 : MAX_DATA;
      boolean flags = p.connectable && p.discoverable;
      String name = next.name || extra.name ? Bluetooth.localName(vm) : null;
      byte[] first = next.encode(flags, name, p.dbm, limit);
      byte[] second = extra.encode(false, name, p.dbm, limit);
      if (first == null || second == null || enabled && (updatingResponse ? second : first).length > 251) return 1;
      if (!p.scannable && second.length != 0 || !p.legacy && p.scannable && first.length != 0) return 5;
      byte[] bytes = java.util.Arrays.copyOf(first, first.length + second.length);
      System.arraycopy(second, 0, bytes, first.length, second.length);
      Peripheral before = packet;
      data = next;
      response = extra;
      packet = new Peripheral(address, name, Math.max(-127, p.dbm - 50), BleAdvertisingData.combine(data, response),
          p, p.legacy ? 255 : sid, bytes);
      if (enabled) scanner.update(before, packet);
      return 0;
    }

    void post(String method, String signature, Object... args) {
      Tasks.post(vm, handler, () -> {
        synchronized (scanner) { if (active.get(callback) != this) return; }
        vm.call(callback, method, signature, args);
      });
    }

    private void cancelTimer() {
      if (timer != null) vm.framework.loopers.remove(vm.framework.loopers.mainExecutor(), timer);
      timer = null;
      generation++;
    }

    void enable(int millis, int events) {
      cancelTimer();
      enabled = true;
      until = millis == 0 ? Long.MAX_VALUE : vm.framework.now() + millis;
      pulse(generation, events);
    }

    void disable() {
      if (enabled) scanner.advertise(packet, true);
      enabled = false;
      cancelTimer();
    }

    void pulse(int token, int events) {
      scanner.advertise(packet, false);
      long delay = Math.min((packet.params().interval * 5L + 7) / 8, until - vm.framework.now());
      timer = Tasks.of(() -> {
        synchronized (scanner) {
          if (active.get(callback) != this || token != generation) return;
          timer = null;
          if (!allowed()) { stop(callback); return; }
          if (events == 1 || vm.framework.now() >= until) {
            if (set == null) stop(callback);
            else {
              disable();
              post("onAdvertisingEnabled", "(" + SET + "ZI)V", set, 0, 0);
            }
          } else pulse(token, Math.max(0, events - 1));
        }
      });
      vm.framework.loopers.post(vm.framework.loopers.mainExecutor(), timer, Math.max(1, delay));
    }

    Object change(String method, Object[] a) {
      check();
      if (active.get(callback) != this) return null;
      switch (method) {
        case "enableAdvertising(ZII)V" -> {
          limits((int) a[1], (int) a[2]);
          post("onAdvertisingEnabled", "(" + SET + "ZI)V", set, a[0], 0);
          if ((int) a[0] != 0) enable((int) a[1] * 10, (int) a[2]);
          else disable();
        }
        case "setAdvertisingData(" + DATA + ")V", "setScanResponseData(" + DATA + ")V" -> {
          boolean scan = method.startsWith("setScan");
          BleAdvertisingData value = BleAdvertisingData.of(a[0]);
          int status = configure(packet.params(), scan ? data : value, scan ? value : response, scan);
          post(scan ? "onScanResponseDataSet" : "onAdvertisingDataSet", "(" + SET + "I)V", set, status);
        }
        case "setAdvertisingParameters(" + BleParameters.TYPE + ")V" -> {
          if (a[0] == null) throw invalid("missing parameters");
          int status = enabled ? 4 : configure((BleParameters) ((Obj) a[0]).data, data, response, false);
          post("onAdvertisingParametersUpdated", "(" + SET + "II)V", set, packet.params().dbm, status);
        }
        case "setPeriodicAdvertisingData(" + DATA + ")V" -> post("onPeriodicAdvertisingDataSet", "(" + SET + "I)V", set, 5);
        case "setPeriodicAdvertisingParameters(" + PERIODIC + ")V" ->
            post("onPeriodicAdvertisingParametersUpdated", "(" + SET + "I)V", set, 5);
        case "setPeriodicAdvertisingEnabled(Z)V" -> post("onPeriodicAdvertisingEnabled", "(" + SET + "ZI)V", set, 0, 5);
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }

  private void start(Obj options, Obj body, Obj response, Object callback) {
    if (options == null || callback == null) throw invalid("settings and callback required");
    if (!Bluetooth.enabled(vm)) { fail(callback, 4); return; }
    if (active.containsKey(callback)) { fail(callback, 3); return; }
    if (active.size() >= 5) { fail(callback, 2); return; }
    Settings settings = (Settings) options.data;
    BleParameters params = new BleParameters();
    params.legacy = params.scannable = true;
    params.connectable = settings.connectable;
    params.interval = settings.interval() * 8 / 5;
    params.dbm = settings.dbm();
    Session s = new Session(callback, null, true);
    int status = s.configure(params, BleAdvertisingData.of(body), BleAdvertisingData.of(response), false);
    if (status != 0) { fail(callback, status); return; }
    active.put(callback, s);
    s.post("onStartSuccess", "(" + SETTINGS + ")V", options);
    s.enable(settings.timeout, 0);
  }

  private void startSet(Object[] args) {
    check();
    boolean timed = args.length >= 8;
    int index = timed ? 7 : 5;
    Object callback = args[index], handler = args.length > index + 1 ? args[index + 1] : null;
    if (args[0] == null || callback == null) throw invalid("parameters and callback required");
    if (args[3] != null || args[4] != null) throw invalid("periodic advertising unavailable");
    int duration = timed ? (int) args[5] : 0, events = timed ? (int) args[6] : 0;
    limits(duration, events);
    if (active.containsKey(callback)) throw invalid("callback already registered");
    Session s = new Session(callback, handler, false);
    BleParameters params = (BleParameters) ((Obj) args[0]).data;
    int status = !Bluetooth.enabled(vm) ? 4 : active.size() >= 5 ? 2 :
        s.configure(params, BleAdvertisingData.of(args[1]), BleAdvertisingData.of(args[2]), false);
    if (status == 1) throw invalid("advertising data too large");
    String signature = "(" + SET + "II)V";
    if (status != 0) {
      Tasks.post(vm, handler, () -> vm.call(callback, "onAdvertisingSetStarted", signature, null, 0, status));
      return;
    }
    active.put(callback, s);
    s.post("onAdvertisingSetStarted", signature, s.set, params.dbm, 0);
    s.enable(duration * 10, events);
  }

  static Vm.Thrown invalid(String what) { return new Vm.Thrown(new IllegalArgumentException(what)); }
  private Obj wrap(String type, Object data) {
    Obj out = vm.allocate(type);
    out.data = data;
    return out;
  }

  Object call(String owner, String method, Obj self, Object[] a) {
    if (self == null) return Platform.MISSING;
    switch (owner) {
      case BleParameters.TYPE, BleParameters.BUILDER -> { return BleParameters.call(vm, self, method, a); }
      case SET -> {
        synchronized (scanner) { return ((Session) self.data).change(method, a); }
      }
      case ADVERTISER -> {
        synchronized (scanner) {
          switch (method) {
            case START + SET_CALLBACK + ")V", START + SET_CALLBACK + HANDLER + ")V",
                 START + "II" + SET_CALLBACK + ")V", START + "II" + SET_CALLBACK + HANDLER + ")V" -> startSet(a);
            case "stopAdvertisingSet(" + SET_CALLBACK + ")V" -> {
              check();
              if (a[0] == null) throw invalid("callback required");
              stop(a[0]);
            }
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
      case DATA_BUILDER, DATA -> { return BleAdvertisingData.call(vm, self, method, a); }
      default -> { return Platform.MISSING; }
    }
  }
}
