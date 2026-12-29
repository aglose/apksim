package dev.apksim.art;

import java.util.List;

/** Sensor readings and registrations live in the guest, one set for each VM. */
final class SensorControls {
  static final String MANAGER = "Landroid/hardware/SensorManager;";
  private volatile boolean used;
  // Replace the slot itself on a profile change or toggle. A concurrent query may still
  // finish for the old device, but can only publish its result to the discarded slot.
  private static final class Catalog { volatile List<String> features; }
  private volatile Catalog catalog = new Catalog();

  private static SensorControls of(Vm vm) { return vm.state(SensorControls.class, v -> new SensorControls()); }

  static Object call(Vm vm, String key, Object[] a) {
    return switch (key) {
      case "kind()Ljava/lang/String;" -> {
        of(vm).used = true;
        yield vm.framework.tv ? "tv" : vm.framework.profile.kind();
      }
      case "rotation()I" -> vm.framework.rotation;
      case "targetSdk()I" -> vm.framework.targetSdk();
      case "hasPermission(Ljava/lang/String;)Z" -> vm.framework.context.permission((String) a[0]) == 0 ? 1 : 0;
      case "catalogChanged()V" -> { of(vm).catalog = new Catalog(); yield null; }
      case "hasHinge()Z" -> vm.framework.profile.kind().equals("foldable") || ArtFold.spec(vm.framework.profile) != null ? 1 : 0;
      case "hingeAngle()F" -> Float.floatToRawIntBits(ArtFold.of(vm).angle());
      default -> throw new AssertionError(key);
    };
  }

  static List<String> features(Vm vm) {
    Catalog state = of(vm).catalog;
    List<String> names = state.features;
    if (names == null) {
      Object catalog = vm.callStatic(MANAGER, "features", "()Ljava/util/List;");
      names = vm.bridge.elements(catalog, String.class).stream().map(String.class::cast).toList();
      state.features = names;
    }
    return names;
  }

  static String command(Vm vm, String arg) {
    return (String) vm.callStatic(MANAGER, "command", "(Ljava/lang/String;)Ljava/lang/String;", arg);
  }

  static void deviceChanged(Vm vm) {
    SensorControls state = of(vm);
    state.catalog = new Catalog();
    if (state.used) vm.callStatic(MANAGER, "syncRegs", "()V");
  }

  static void hingeChanged(Vm vm) {
    if (of(vm).used) vm.callStatic(MANAGER, "hingeChanged", "()V");
  }
}
