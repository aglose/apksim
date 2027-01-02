package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

import static dev.apksim.art.BleGatt.*;
import static dev.apksim.art.Bluetooth.*;

/** Driven by BluetoothTest. Use a Handler for deterministic queue ordering, then exercise the
 * default guest worker with a callback that starts discovery from the connection event. */
final class BleGattTest {
  private static final String ADDRESS = "C0:FF:EE:00:18:0D", CONNECT = "android.permission.BLUETOOTH_CONNECT";
  private static final String U = "Ljava/util/UUID;", CTX = "Landroid/content/Context;";
  private static final String READ = "(" + CHAR + ")Z", WRITE = "(" + CHAR + "[BI)I";
  private static final String REGISTER = "(" + CHAR + "Z)Z", CONFIGURE = "(" + DESCRIPTOR + "[B)I";
  private final Vm vm;
  private final Obj device, context, listener, handler;
  private final List<String> events = new ArrayList<>();
  private long now = 1000;

  static void run(Apk apk) throws Exception {
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.networkAllowed = vm.network = false;
    vm.framework.manifest = apk.manifest();
    try (var threads = vm.threads) {
      BleGattTest test = new BleGattTest(vm);
      test.requests();
      test.priorities();
      test.lifecycle();
      test.worker();
      test.program();
    }
  }

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private BleGattTest(Vm vm) {
    this.vm = vm;
    vm.framework.clock = () -> now;
    device = Bluetooth.device(vm, ADDRESS);
    context = vm.allocate(CTX);
    handler = vm.construct(Loopers.HANDLER, "(" + Loopers.LOOPER + ")V", vm.framework.loopers.mainLooper());
    listener = vm.allocate(CALLBACK);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("on"); }
      public Object call(Vm guest, String key, Object[] w) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        String action = key.substring(0, key.indexOf('('));
        events.add(action + " " + switch (action) {
          case "onConnectionStateChange", "onMtuChanged", "onReadRemoteRssi" -> w[2] + " " + w[3];
          case "onConnectionUpdated" -> {
            expect("onConnectionUpdated(" + GATT + "IIII)V", key);
            yield w[2] + " " + w[3] + " " + w[4] + " " + w[5];
          }
          case "onServicesDiscovered" -> w[2].toString();
          case "onDescriptorWrite", "onCharacteristicWrite" -> w[3].toString();
          case "onDescriptorRead" -> w[3] + " " + hex(w[4]);
          case "onCharacteristicRead" -> w[4] + " " + hex(w[3]);
          case "onCharacteristicChanged" -> hex(w[3]);
          case "onPhyUpdate", "onPhyRead" -> w[2] + " " + w[3] + " " + w[4];
          default -> throw new AssertionError(key);
        });
        return null;
      }
    };
  }

  private String hex(Object bytes) { return HexFormat.of().formatHex((byte[]) bytes); }

  private void drain(String... expected) {
    for (int i = 0; vm.framework.loopers.dispatch(now); i++) if (i >= 100) throw new AssertionError("did not yield");
    expect(List.of(expected), events);
    events.clear();
  }

  private Object connect(int auto) {
    return vm.call(device, "connectGatt", "(" + CTX + "Z" + CALLBACK + "II" + Loopers.HANDLER + ")" + GATT,
        context, auto, listener, 2, 1, handler);
  }

  private Object characteristic(Object gatt, int service, int id) {
    Object parent = vm.call(gatt, "getService", "(" + U + ")" + SERVICE, uuid(service));
    Object ch = vm.call(parent, "getCharacteristic", "(" + U + ")" + CHAR, uuid(id));
    expect(parent, vm.call(ch, "getService", "()" + SERVICE));
    expect(uuid(id), vm.call(ch, "getUuid", "()" + U));
    return ch;
  }

  private void requests() {
    expect("ok", ble(vm, "add heart-rate"));
    try { connect(0); throw new AssertionError("missing connect permission"); }
    catch (Vm.Thrown t) { if (!vm.isInstance(t.value, "Ljava/lang/SecurityException;")) throw t; }
    vm.framework.context.permissions.answer(List.of(CONNECT), true);
    Object g = connect(0);
    expect(0, events.size());
    drain("onConnectionStateChange 0 2");
    Object manager = vm.framework.context.instance(MANAGER);
    expect(List.of(device), vm.call(manager, "getConnectedDevices", "(I)Ljava/util/List;", 7));
    expect(List.of(), vm.call(g, "getServices", "()Ljava/util/List;"));
    expect(1, vm.call(g, "discoverServices", "()Z"));
    expect(List.of(), vm.call(g, "getServices", "()Ljava/util/List;"));
    drain("onServicesDiscovered 0");
    expect(2, ((List<?>) vm.call(g, "getServices", "()Ljava/util/List;")).size());
    Object sensor = characteristic(g, 0x180D, 0x2A38);
    Object ctrl = characteristic(g, 0x180D, 0x2A39);
    Object hr = characteristic(g, 0x180D, 0x2A37);
    expect(0, vm.call(g, "readCharacteristic", READ, hr));
    expect(200, vm.call(g, "writeCharacteristic", WRITE, sensor, new byte[]{2}, 2));
    expect(1, vm.call(g, "readCharacteristic", READ, sensor));
    expect(0, vm.call(g, "readCharacteristic", READ, sensor));
    expect(201, vm.call(g, "writeCharacteristic", WRITE, ctrl, new byte[]{2}, 2));
    expect("ok", ble(vm, "set " + ADDRESS + " 2A38 07"));
    drain("onCharacteristicRead 0 01");
    expect("01", hex(vm.call(sensor, "getValue", "()[B")));
    expect(1, vm.call(g, "readCharacteristic", READ, sensor));
    drain("onCharacteristicRead 0 07");
    byte[] data = {1};
    expect(0, vm.call(g, "writeCharacteristic", WRITE, ctrl, data, 2));
    data[0] = 3;
    drain("onCharacteristicWrite 0");
    expect("ok", ble(vm, "set " + ADDRESS + " 2A39 03"));
    expect(true, ble(vm, "").contains("written 2A39=01"));
    expect(1, vm.call(g, "requestMtu", "(I)Z", 247));
    expect("ok", ble(vm, "rssi " + ADDRESS + " -80"));
    expect(1, vm.call(g, "readRemoteRssi", "()Z"));
    vm.call(g, "setPreferredPhy", "(III)V", 2, 2, 0);
    vm.call(g, "readPhy", "()V");
    drain("onMtuChanged 247 0", "onReadRemoteRssi -80 0", "onPhyUpdate 2 2 0", "onPhyRead 2 2 0");
    Object ccc = vm.call(hr, "getDescriptor", "(" + U + ")" + DESCRIPTOR, uuid(0x2902));
    expect(1, vm.call(g, "setCharacteristicNotification", REGISTER, hr, 1));
    expect("ok", ble(vm, "notify " + ADDRESS + " 2A37 00C8"));
    drain(); // local registration alone is insufficient
    expect(0, vm.call(g, "writeDescriptor", CONFIGURE, ccc, new byte[]{1}));
    drain("onDescriptorWrite 13");
    Object enable = vm.callField(DESCRIPTOR, "ENABLE_NOTIFICATION_VALUE", "[B");
    expect(0, vm.call(g, "writeDescriptor", CONFIGURE, ccc, enable));
    drain("onDescriptorWrite 0");
    expect(1, vm.call(g, "readDescriptor", "(" + DESCRIPTOR + ")Z", ccc));
    drain("onDescriptorRead 0 0100");
    now += 1000;
    drain("onCharacteristicChanged 0048");
    now += 1000;
    drain("onCharacteristicChanged 004a");
    expect("ok", ble(vm, "notify " + ADDRESS + " 2A37 00C8"));
    drain("onCharacteristicChanged 00c8");
    Object second = connect(0);
    drain("onConnectionStateChange 0 2");
    expect(1, vm.call(second, "discoverServices", "()Z"));
    drain("onServicesDiscovered 0");
    Object other = characteristic(second, 0x180D, 0x2A37);
    expect(0, vm.call(second, "setCharacteristicNotification", REGISTER, hr, 1)); // another client's handle
    expect(1, vm.call(second, "setCharacteristicNotification", REGISTER, other, 1));
    expect("ok", ble(vm, "notify " + ADDRESS + " 2A37 00C9"));
    drain("onCharacteristicChanged 00c9", "onCharacteristicChanged 00c9");
    ((byte[]) vm.call(other, "getValue", "()[B"))[1] = 1;
    expect("00c9", hex(vm.call(hr, "getValue", "()[B")));
    expect("ok", ble(vm, "notify " + ADDRESS + " 2A37 00CA"));
    vm.call(second, "close", "()V");
    drain("onCharacteristicChanged 00ca"); // one closed client, CCC still active on the link
    expect(1, vm.call(g, "setCharacteristicNotification", REGISTER, hr, 0));
    expect("ok", ble(vm, "notify " + ADDRESS + " 2A37 00C9"));
    drain();
    expect(1, vm.call(g, "readCharacteristic", READ, sensor));
    expect("ok", ble(vm, "disconnect " + ADDRESS));
    drain("onConnectionStateChange 19 0"); // stale read cancelled
    expect(4, vm.call(g, "writeCharacteristic", WRITE, ctrl, data, 2));
    expect(List.of(), vm.call(manager, "getConnectedDevices", "(I)Ljava/util/List;", 7));
    vm.call(g, "close", "()V");
    expect(0, vm.call(g, "connect", "()Z"));
  }

  private int priority(Object gatt, int value) {
    return (int) vm.call(gatt, "requestConnectionPriority", "(I)Z", value);
  }

  private void priorities() {
    expect("ok", ble(vm, "add {\"address\":\"" + ADDRESS + "\",\"latencyMs\":25}"));
    Object g = connect(0);
    now += 25;
    drain("onConnectionStateChange 0 2");
    expect(1, vm.call(g, "discoverServices", "()Z"));
    for (int value = 0; value <= 3; value++) expect(1, priority(g, value));
    now += 24;
    drain();
    now++;
    drain("onServicesDiscovered 0", "onConnectionUpdated 36 0 500 0", "onConnectionUpdated 6 0 500 0",
        "onConnectionUpdated 80 2 500 0", "onConnectionUpdated 36 0 500 0");

    expect(1, priority(g, 1));
    vm.framework.context.permissions.special(CONNECT, false);
    for (int bad : new int[]{-1, 4}) {
      try { priority(g, bad); throw new AssertionError("accepted priority " + bad); }
      catch (Vm.Thrown e) { if (!(e.value instanceof IllegalArgumentException)) throw e; }
    }
    try { priority(g, 0); throw new AssertionError("missing connect permission"); }
    catch (Vm.Thrown e) { if (!(e.value instanceof SecurityException)) throw e; }
    now += 25;
    drain(); // Permission lost between request and reply.
    vm.framework.context.permissions.special(CONNECT, true);
    expect(1, priority(g, 1));
    vm.call(g, "disconnect", "()V");
    drain("onConnectionStateChange 0 0");
    expect(0, priority(g, 1));
    expect(1, vm.call(g, "connect", "()Z"));
    now += 25;
    drain("onConnectionStateChange 0 2"); // The old link's delayed response must not reach this one.
    expect(1, priority(g, 1));
    vm.call(g, "close", "()V");
    expect(0, priority(g, 1));
    now += 25;
    drain();
    expect("ok", ble(vm, "add heart-rate"));
  }

  private void lifecycle() {
    Object g = connect(0);
    vm.call(g, "close", "()V");
    drain();
    expect("ok", ble(vm, "remove all"));
    g = connect(0);
    expect(1, priority(g, 0)); // Registered, but no peer to send the update.
    now += 29_999;
    drain();
    now++;
    drain("onConnectionStateChange 133 0");
    expect(0, priority(g, 0));
    vm.call(g, "close", "()V");
    g = connect(1);
    expect(1, priority(g, 0));
    now += 40_000;
    drain();
    expect("ok", ble(vm, "add battery:" + ADDRESS));
    drain("onConnectionStateChange 0 2");
    expect(1, vm.call(g, "discoverServices", "()Z"));
    expect(List.of(), vm.call(g, "getServices", "()Ljava/util/List;"));
    drain("onServicesDiscovered 0");
    Object level = characteristic(g, 0x180F, 0x2A19);
    now += 60_000;
    expect(1, vm.call(g, "readCharacteristic", READ, level));
    drain("onCharacteristicRead 0 63");
    expect("ok", ble(vm, "remove " + ADDRESS));
    drain("onConnectionStateChange 8 0");
    expect("ok", ble(vm, "add heart-rate"));
    drain("onConnectionStateChange 0 2");
    expect(0, vm.call(g, "readCharacteristic", READ, level)); // stale service on a new link
    expect("ok", ble(vm, "remove " + ADDRESS));
    drain("onConnectionStateChange 8 0");
    expect("ok", ble(vm, "add {\"address\":\"" + ADDRESS + "\",\"intervalMs\":5000}"));
    drain("onConnectionStateChange 0 2");
    expect("ok", ble(vm, "disconnect " + ADDRESS));
    drain("onConnectionStateChange 19 0");
    now += 4999;
    drain();
    now++;
    drain("onConnectionStateChange 0 2");
    command(vm, "off");
    drain("onConnectionStateChange 22 0");
    expect(null, connect(0));
    command(vm, "on");
    vm.call(g, "close", "()V");
  }

  private void worker() throws Exception {
    LinkedBlockingQueue<String> calls = new LinkedBlockingQueue<>();
    Obj cb = vm.allocate(CALLBACK);
    cb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("on"); }
      public Object call(Vm guest, String key, Object[] w) {
        expect(null, guest.framework.loopers.looper());
        calls.add(key);
        if (key.startsWith("onConnectionStateChange") && w[3].equals(2))
          expect(1, guest.call(w[1], "discoverServices", "()Z"));
        return null;
      }
    };
    Object g = vm.call(device, "connectGatt", "(" + CTX + "Z" + CALLBACK + ")" + GATT, context, 0, cb);
    expect("onConnectionStateChange(" + GATT + "II)V", calls.poll(3, TimeUnit.SECONDS));
    expect("onServicesDiscovered(" + GATT + "I)V", calls.poll(3, TimeUnit.SECONDS));
    expect(1, priority(g, 1));
    expect("onConnectionUpdated(" + GATT + "IIII)V", calls.poll(3, TimeUnit.SECONDS));
    vm.call(g, "disconnect", "()V");
    expect("onConnectionStateChange(" + GATT + "II)V", calls.poll(3, TimeUnit.SECONDS));
    vm.call(g, "close", "()V");
    vm.threads.checkFailure();
  }

  /** A program on `blewatch` answers for its own peripheral (BleFeed). */
  private void program() throws Exception {
    try (var server = new java.net.ServerSocket(0, 1, java.net.InetAddress.getLoopbackAddress());
         var client = new java.net.Socket(server.getInetAddress(), server.getLocalPort());
         var socket = server.accept()) {
      client.setSoTimeout(5000);
      BleScanner le = Bluetooth.le(vm);
      Thread served = new Thread(() -> {
        try {
          le.serve(socket, new java.io.InputStreamReader(socket.getInputStream()), new java.io.PrintWriter(socket.getOutputStream(), true));
        } catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
      }, "apksim-test-blewatch");
      served.start();
      var told = new java.io.BufferedReader(new java.io.InputStreamReader(client.getInputStream()));
      var say = new java.io.PrintWriter(client.getOutputStream(), true);
      expect("ok blewatch", told.readLine());
      ble(vm, "remove all");
      expect("ble " + ADDRESS + " removed", told.readLine());
      say.println("add {\"address\":\"" + ADDRESS + "\",\"services\":[{\"uuid\":\"FFF0\",\"characteristics\":[{\"uuid\":\"FFF1\",\"properties\":[\"read\",\"write\",\"notify\"]}]}]}");
      expect("ble " + ADDRESS + " added", told.readLine());
      events.clear();
      Object g = connect(0);
      expect("ble " + ADDRESS + " connected", told.readLine());
      drain("onConnectionStateChange 0 2");
      vm.call(g, "discoverServices", "()Z");
      drain("onServicesDiscovered 0");
      Obj made = new Obj(U);  // as an app's own `new UUID(...)` comes
      made.data = uuid(0xFFF0);
      Object ch = vm.call(vm.call(g, "getService", "(" + U + ")" + SERVICE, made), "getCharacteristic", "(" + U + ")" + CHAR, uuid(0xFFF1));
      for (String[] answer : new String[][] {{"answer 1 CAFE", "0 cafe", " CAFE"}, {"refuse 2 129", "129 ", " refused 129"}}) {
        expect(1, vm.call(g, "readCharacteristic", READ, ch));
        expect("ask " + answer[0].charAt(7) + " " + ADDRESS + " read FFF1", told.readLine());
        drain();
        expect(0, vm.call(g, "readCharacteristic", READ, ch));  // one at a time
        say.println(answer[0]);
        expect("ble " + ADDRESS + " read FFF1" + answer[2], told.readLine());
        drain("onCharacteristicRead " + answer[1]);
      }
      expect(0, vm.call(g, "writeCharacteristic", WRITE, ch, new byte[]{1}, 2));
      expect("ask 3 " + ADDRESS + " write FFF1 01", told.readLine());
      say.println("answer 3 -");
      expect("ble " + ADDRESS + " write FFF1 01", told.readLine());
      drain("onCharacteristicWrite 0");
      Object ccc = vm.call(ch, "getDescriptor", "(" + U + ")" + DESCRIPTOR, uuid(0x2902));
      expect(1, vm.call(g, "setCharacteristicNotification", REGISTER, ch, 1));
      expect(0, vm.call(g, "writeDescriptor", CONFIGURE, ccc, new byte[]{1, 0}));
      expect("ask 4 " + ADDRESS + " subscribe FFF1 notify", told.readLine());
      say.println("answer 4 -");
      expect("ble " + ADDRESS + " subscribe FFF1 notify", told.readLine());
      drain("onDescriptorWrite 0");
      say.println("notify " + ADDRESS + " FFF1 -");
      say.println("nonsense");  // its answer: the line before is done
      expect(true, told.readLine().startsWith("error: blewatch: it takes"));
      drain("onCharacteristicChanged ");
      // BluetoothGatt asks twice more after 5 and 15, a write with the characteristic's own type, and then tells the app.
      vm.call(ch, "setWriteType", "(I)V", 1);
      expect(0, vm.call(g, "writeCharacteristic", WRITE, ch, new byte[]{2}, 2));
      vm.call(ch, "setWriteType", "(I)V", 2);
      for (int id = 5; id <= 7; id++) {
        String write = id == 5 ? " write FFF1 02" : " write-no-response FFF1 02";
        expect("ask " + id + " " + ADDRESS + write, told.readLine());
        drain();
        say.println("refuse " + id + " " + (id == 6 ? 5 : 15));
        expect("ble " + ADDRESS + write + " refused " + (id == 6 ? 5 : 15), told.readLine());
      }
      drain("onCharacteristicWrite 15");
      expect(1, vm.call(g, "readCharacteristic", READ, ch));
      expect("ask 8 " + ADDRESS + " read FFF1", told.readLine());
      now += 30_000;
      drain("onConnectionStateChange 8 0");
      expect("ble " + ADDRESS + " disconnected", told.readLine());
      // One in the background is back when the peripheral advertises next.
      expect(1, vm.call(g, "connect", "()Z"));
      expect("ble " + ADDRESS + " connected", told.readLine());
      drain("onConnectionStateChange 0 2");
      vm.call(g, "discoverServices", "()Z");
      drain("onServicesDiscovered 0");
      ch = characteristic(g, 0xFFF0, 0xFFF1);
      expect(1, vm.call(g, "readCharacteristic", READ, ch));
      expect("ask 9 " + ADDRESS + " read FFF1", told.readLine());
      now += 30_000;
      drain("onConnectionStateChange 8 0");
      now += 1000;
      drain("onConnectionStateChange 0 2");
      le.hangUp();
      served.join(3000);
      expect(false, served.isAlive());
      expect(true, ble(vm, "").startsWith("no peripherals"));
      vm.call(g, "close", "()V");
    }
  }
}
