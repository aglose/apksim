package dev.apksim.art;

import dev.apksim.ClassicDevices;
import dev.apksim.ClassicDevices.Remote;
import dev.apksim.RfcommSockets;
import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/** Headphones and serial devices ({@link ClassicDevices}) as a guest sees them: broadcasts, BluetoothDevice's answers and BluetoothSocket. */
final class ClassicPeers implements ClassicDevices.Stack {
  static final String SOCKET = "Landroid/bluetooth/BluetoothSocket;", CLASS = "Landroid/bluetooth/BluetoothClass;";
  private static final String SETTINGS = "Landroid/bluetooth/BluetoothSocketSettings;", JUUID = "Ljava/util/UUID;";
  private static final String NAME = "android.bluetooth.", EXTRA = NAME + "device.extra.";
  private static final int RFCOMM = 1, TRANSPORT_BREDR = 1;

  private final Vm vm;
  final ClassicDevices devices = new ClassicDevices(this);

  ClassicPeers(Vm vm) { this.vm = vm; }

  private record Kind(int bits) implements Vm.Data {
    @Override public String toString() { return Integer.toHexString(bits); }
  }
  private record Link(Obj device, RfcommSockets.Socket socket) {}

  // What the stack tells apps: those that may hear of devices.
  private void send(String action, Remote r, Map<String, Object> extras) {
    if (!Bluetooth.allowed(vm, false)) return;
    Map<String, Object> all = new HashMap<>(extras);
    all.put(EXTRA + "DEVICE", Bluetooth.device(vm, r.address));
    // Android 8 still gives manifest receivers the links' and the profiles' broadcasts.
    boolean manifest = vm.framework.targetSdk() < 26 || action.startsWith("device.action.ACL_") || action.contains(".profile.");
    Broadcasts.of(vm).bluetooth(NAME + action, all, manifest);
  }

  @Override public boolean on() { return Bluetooth.enabled(vm); }

  @Override public void bond(Remote r, int from, int to) {
    send("device.action.BOND_STATE_CHANGED", r, Map.of(EXTRA + "PREVIOUS_BOND_STATE", from, EXTRA + "BOND_STATE", to));
  }

  @Override public void link(Remote r, boolean up) {
    send("device.action.ACL_" + (up ? "CONNECTED" : "DISCONNECTED"), r, Map.of(EXTRA + "TRANSPORT", TRANSPORT_BREDR));
  }

  @Override public void adapter(Remote r, int from, int to) {
    String extra = NAME + "adapter.extra.";
    send("adapter.action.CONNECTION_STATE_CHANGED", r, Map.of(extra + "PREVIOUS_CONNECTION_STATE", from, extra + "CONNECTION_STATE", to));
  }

  @Override public void profile(Remote r, int profile, int from, int to) {
    String extra = NAME + "profile.extra.";
    send((profile == ClassicDevices.A2DP ? "a2dp" : "headset") + ".profile.action.CONNECTION_STATE_CHANGED", r,
        Map.of(extra + "PREVIOUS_STATE", from, extra + "STATE", to));
  }

  @Override public void battery(Remote r) {
    send("device.action.BATTERY_LEVEL_CHANGED", r, Map.of(EXTRA + "BATTERY_LEVEL", r.battery()));
  }

  @Override public void noisy() { Broadcasts.of(vm).registered("android.media.AUDIO_BECOMING_NOISY", Map.of()); }

  @Override public void output(ClassicDevices.Output o, boolean added) { Sound.of(vm).changed(vm, o, added); }

  @Override public void routed() { Sound.of(vm).routed(vm); }

  List<Obj> connected(int profile) {
    List<Obj> found = new ArrayList<>();
    for (Remote r : devices.connected(profile)) found.add(Bluetooth.device(vm, r.address));
    return found;
  }

  /** What BluetoothDevice says of one of these, MISSING where it is none or the same as for a peripheral. */
  Object device(Obj self, String address, String method, Object[] a) {
    switch (method) {
      case "createRfcommSocketToServiceRecord(" + JUUID + ")" + SOCKET, "createInsecureRfcommSocketToServiceRecord(" + JUUID + ")" + SOCKET -> {
        return socket(self, address, a[0]);
      }
      // Hidden, and what serial apps fall back to by reflection, with channel 1.
      case "createRfcommSocket(I)" + SOCKET, "createInsecureRfcommSocket(I)" + SOCKET -> { return socket(self, address, ClassicDevices.SERIAL_PORT); }
      case "createUsingSocketSettings(" + SETTINGS + ")" + SOCKET -> {
        Object uuid = a[0] == null ? null : vm.call(a[0], "getRfcommUuid", "()" + JUUID);
        return uuid == null || (int) vm.call(a[0], "getSocketType", "()I") != RFCOMM ? Platform.MISSING : socket(self, address, uuid);
      }
    }
    Remote r = devices.remote(address);
    if (r == null) return Platform.MISSING;
    switch (method) {
      case "getName()Ljava/lang/String;", "getAlias()Ljava/lang/String;" -> { Bluetooth.need(vm, false); return r.name(); }
      case "getType()I" -> { Bluetooth.need(vm, false); return 1; } // DEVICE_TYPE_CLASSIC
      case "getBondState()I" -> { Bluetooth.need(vm, false); return Bluetooth.BONDED; }
      case "createBond()Z", "createBond(I)Z", "cancelBondProcess()Z" -> { Bluetooth.need(vm, false); return 0; } // it is paired
      case "removeBond()Z" -> { Bluetooth.need(vm, false); return devices.forget(address) ? 1 : 0; }
      case "getBatteryLevel()I" -> { Bluetooth.need(vm, false); return r.battery(); }
      case "isConnected()Z" -> { Bluetooth.need(vm, false); return r.connected() ? 1 : 0; }
      case "getBluetoothClass()" + CLASS -> {
        Bluetooth.need(vm, false);
        Obj kind = vm.allocate(CLASS);
        kind.data = new Kind(r.deviceClass());
        return kind;
      }
      case "getUuids()[" + Binders.UUID -> {
        Bluetooth.need(vm, false);
        List<UUID> uuids = devices.uuids(r);
        Object array = Interpreter.newArray(vm, "[" + Binders.UUID, uuids.size());
        for (int i = 0; i < uuids.size(); i++) {
          Obj one = vm.allocate(Binders.UUID);
          one.data = uuids.get(i);
          Interpreter.arrayPut(vm, array, i, one);
        }
        return array;
      }
    }
    return Platform.MISSING;
  }

  private Obj socket(Obj device, String address, Object uuid) {
    Obj socket = vm.allocate(SOCKET);
    // The end of the link is -1 for an app that targets Android 17 (MAKE_SOCKET_READ_BEHAVIOR_CONSISTENT).
    socket.data = new Link(device, devices.sockets.socket(address, (UUID) Interpreter.identity(uuid), vm.framework.targetSdk() >= 37));
    return socket;
  }

  /** BluetoothClass and BluetoothSocket. */
  Object call(String owner, String method, Obj self, Object[] a) {
    if (owner.equals(CLASS) && self != null && self.data instanceof Kind k) {
      return switch (method) {
        case "getDeviceClass()I" -> k.bits & 0x1ffc;
        case "getMajorDeviceClass()I" -> k.bits & 0x1f00;
        case "hasService(I)Z" -> (k.bits & 0xffe000 & (int) a[0]) != 0 ? 1 : 0;
        case "hashCode()I" -> k.bits;
        case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && k.equals(o.data) ? 1 : 0;
        case "toString()Ljava/lang/String;" -> k.toString();
        default -> Platform.MISSING;
      };
    }
    if (!owner.equals(SOCKET) || self == null || !(self.data instanceof Link l)) return Platform.MISSING;
    switch (method) {
      case "connect()V" -> {
        Bluetooth.need(vm, false);
        try { l.socket.connect(); } catch (IOException e) { throw new Vm.Thrown(e); }
        return null;
      }
      case "isConnected()Z" -> { return l.socket.isConnected() ? 1 : 0; }
      case "close()V" -> { l.socket.close(); return null; }
      case "getRemoteDevice()" + Bluetooth.DEVICE -> { return l.device; }
      case "getConnectionType()I" -> { return RFCOMM; }
      case "getInputStream()Ljava/io/InputStream;" -> { return l.socket.input(); }
      case "getOutputStream()Ljava/io/OutputStream;" -> { return l.socket.output(); }
    }
    return Platform.MISSING;
  }
}
