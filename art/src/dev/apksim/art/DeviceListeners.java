package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.IdentityHashMap;
import java.util.Objects;

/** Registrations on managers whose device state never changes. Each manager belongs to one guest. */
final class DeviceListeners {
  static final String SERIAL = "Landroid/hardware/serial/SerialManager;";
  static final String VCN = "Landroid/net/vcn/VcnManager;";
  private static final String PORT = "Landroid/hardware/serial/SerialPortListener;";
  private static final String STATUS = "Landroid/net/vcn/VcnManager$VcnStatusCallback;";
  private static final String EXECUTOR = "Ljava/util/concurrent/Executor;";

  private final IdentityHashMap<Object, Object> listeners = new IdentityHashMap<>();

  static Object call(Vm vm, String owner, String method, Obj manager, Object[] args) {
    boolean status = owner.equals(VCN);
    boolean register;
    switch (owner + "." + method) {
      case SERIAL + ".registerSerialPortListener(" + EXECUTOR + PORT + ")V",
           VCN + ".registerVcnStatusCallback(Landroid/os/ParcelUuid;" + EXECUTOR + STATUS + ")V" -> register = true;
      case SERIAL + ".unregisterSerialPortListener(" + PORT + ")V",
           VCN + ".unregisterVcnStatusCallback(" + STATUS + ")V" -> register = false;
      default -> { return Platform.MISSING; }
    }
    if (status) for (Object arg : args) Objects.requireNonNull(arg);
    Object listener = args[args.length - 1];
    synchronized (manager) {
      if (manager.data == null) manager.data = new DeviceListeners();
      var listeners = ((DeviceListeners) manager.data).listeners;
      if (!register) {
        listeners.remove(listener);
        return null;
      }
      if (listeners.containsKey(listener)) throw new Vm.Thrown(new IllegalStateException("Listener already registered"));
      listeners.put(listener, args[args.length - 2]);
    }
    // Registration itself reports VCN_STATUS_CODE_NOT_CONFIGURED even for a non-carrier app.
    // The executor can call back into the manager immediately, so release the lock first.
    if (status) Tasks.execute(vm, args[1], () -> vm.call(listener, "onStatusChanged", "(I)V", 0));
    return null;
  }
}
