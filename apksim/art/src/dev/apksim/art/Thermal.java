package dev.apksim.art;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;

/** Per-guest PowerManager thermal state. As on the default engine, only a control changes it. */
final class Thermal {
  private static final String[] NAMES = {"none", "light", "moderate", "severe", "critical", "emergency", "shutdown"};
  private static final float[] HEADROOM = {0.9f, 28 / 30f, 29 / 30f, 1f, 31 / 30f, 32 / 30f, 1.1f};
  private record Entry(Object executor, Object listener) {}
  private final ArrayList<Entry> listeners = new ArrayList<>();
  private final ArrayDeque<Runnable> pending = new ArrayDeque<>();
  private final Vm vm;
  private boolean draining;
  private volatile int status;

  private Thermal(Vm vm) { this.vm = vm; }
  static Thermal of(Vm vm) { return vm.state(Thermal.class, Thermal::new); }
  int status() { return status; }
  float headroom() { return HEADROOM[status]; }

  static Map<Integer, Float> thresholds() {
    Map<Integer, Float> result = new LinkedHashMap<>();
    for (int i = 1; i < HEADROOM.length; i++) result.put(i, HEADROOM[i]);
    return result;
  }

  void add(Object executor, Object listener) {
    synchronized (this) {
      for (Entry entry : listeners) if (entry.listener == listener) return;
      Entry entry = new Entry(executor, listener);
      listeners.add(entry);
      enqueue(entry, status);
    }
    drain();
  }

  synchronized void remove(Object listener) {
    listeners.removeIf(e -> e.listener == listener);
  }

  String command(String arg) {
    if (arg.isBlank()) return "thermal: " + NAMES[status];
    String value = arg.trim().toLowerCase(Locale.ROOT);
    for (int i = 0; i < NAMES.length; i++) {
      if (!NAMES[i].equals(value) && !Integer.toString(i).equals(value)) continue;
      synchronized (this) {
        if (status == i) return "thermal: " + NAMES[i];
        status = i;
        for (Entry entry : listeners) enqueue(entry, i);
      }
      try {
        drain();
      } catch (Vm.Thrown e) {
        // A guest listener failed. The control still took effect and other processes need the change.
        System.err.println("[apksim] thermal listener failed: " + e.getMessage());
      }
      return "thermal: " + NAMES[i];
    }
    return "error: usage: thermal [" + String.join("|", NAMES) + "]";
  }

  private void enqueue(Entry entry, int next) {
    pending.add(() -> Tasks.execute(vm, entry.executor,
        () -> vm.call(entry.listener, "onThermalStatusChanged", "(I)V", next)));
  }

  // Submit in registration/change order. A guest executor can run inline, register a listener
  // or issue another command. Do not call it under the state lock or let one failure strand the queue.
  private void drain() {
    synchronized (this) {
      if (draining) return;
      draining = true;
    }
    Throwable failure = null;
    while (true) {
      Runnable next;
      synchronized (this) {
        next = pending.poll();
        if (next == null) {
          draining = false;
          break;
        }
      }
      try { next.run(); }
      catch (RuntimeException | Error e) { if (failure == null) failure = e; }
    }
    if (failure instanceof RuntimeException e) throw e;
    if (failure instanceof Error e) throw e;
  }
}
