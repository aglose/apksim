package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Supplier;

/** android.os.CancellationSignal. Work of the engine that can stop early registers itself with {@link #during}. */
final class Cancellation {
  static final String TYPE = "Landroid/os/CancellationSignal;";
  private static final String LISTENER = "Landroid/os/CancellationSignal$OnCancelListener;";
  private boolean canceled;
  private Object listener;
  private final List<Runnable> running = new ArrayList<>();

  private Cancellation() {}

  static void check(Vm vm, Obj signal) {
    Cancellation state = (Cancellation) signal.data;
    synchronized (state) { if (!state.canceled) return; }
    throw Platform.error(vm, "Landroid/os/OperationCanceledException;", null);
  }

  static <T> T during(Vm vm, Obj signal, Runnable stop, Supplier<T> work) {
    if (signal == null) return work.get();
    Cancellation state = (Cancellation) signal.data;
    synchronized (state) { check(vm, signal); state.running.add(stop); }
    try { return work.get(); }
    finally { synchronized (state) { state.running.remove(stop); } }
  }

  static Object call(Vm vm, String method, Obj self, Object[] a) {
    if (method.equals("<init>()V")) { self.data = new Cancellation(); return null; }
    Cancellation state = (Cancellation) self.data;
    switch (method) {
      case "isCanceled()Z" -> { synchronized (state) { return state.canceled ? 1 : 0; } }
      case "throwIfCanceled()V" -> check(vm, self);
      case "cancel()V" -> {
        Object listener;
        synchronized (state) {
          if (state.canceled) return null;
          state.canceled = true;
          listener = state.listener;
          state.running.forEach(Runnable::run);
        }
        if (listener != null) vm.call(listener, "onCancel", "()V");
      }
      case "setOnCancelListener(" + LISTENER + ")V" -> {
        boolean now;
        synchronized (state) { state.listener = a[0]; now = state.canceled && a[0] != null; }
        if (now) vm.call(a[0], "onCancel", "()V");
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
