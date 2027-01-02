package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/** The framework's enum-like constants and work due on the main thread later. */
final class GuestGraphics {
  private final Vm vm;
  final SoftwareEgl egl = new SoftwareEgl("Landroid/opengl/");
  final SoftwareEgl legacyEgl = new SoftwareEgl(NoGpu.KHRONOS + "egl/", egl);
  /** False with --gles off: a device with no EGL display, for an app's own path without OpenGL. */
  volatile boolean gles = true;
  private final Map<String, Obj> constants = new ConcurrentHashMap<>();

  GuestGraphics(Vm vm) { this.vm = vm; }

  Object constant(String type, String name) {
    // Asked for on any thread, and from class initializers that the allocation itself can run.
    String key = type + "." + name;
    Obj known = constants.get(key);
    if (known != null) return known;
    Obj made = vm.allocate(type);
    made.data = name;
    known = constants.putIfAbsent(key, made);
    return known != null ? known : made;
  }

  /** Run on the main thread after a delay in milliseconds. */
  void later(long delay, Runnable action) {
    Obj task = Loopers.task(action);
    vm.framework.loopers.post(task, task, Math.max(0, delay));
  }
}
