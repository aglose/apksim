package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/** The keys of camera2, which apps name in their configurations before they ask for a camera. */
final class CameraKeys {
  private static final String PACKAGE = "Landroid/hardware/camera2/";
  private static final String[] SECTIONS = {"SENSOR_INFO", "LENS_INFO", "FLASH_INFO", "STATISTICS_INFO", "LOGICAL_MULTI_CAMERA", "COLOR_CORRECTION", "DISTORTION_CORRECTION",
      "NOISE_REDUCTION", "HOT_PIXEL", "BLACK_LEVEL", "AUTOMOTIVE_LENS"};
  private final Map<String, Obj> made = new ConcurrentHashMap<>();
  private CameraKeys() {}

  static boolean handles(String type) { return type.startsWith(PACKAGE) && type.endsWith("$Key;"); }

  /** android.sensor.info.exposureTimeRange for SENSOR_INFO_EXPOSURE_TIME_RANGE. */
  static String name(String constant) {
    int end = constant.indexOf('_');
    for (String section : SECTIONS) if (constant.startsWith(section + "_")) end = section.length();
    String section = constant.substring(0, end);
    return "android." + (section.endsWith("_INFO") || section.equals("AUTOMOTIVE_LENS") ? camel(section.substring(0, section.indexOf('_'))) + "." + camel(section.substring(section.indexOf('_') + 1))
        : camel(section)) + "." + camel(constant.substring(end + 1));
  }
  private static String camel(String words) {
    StringBuilder out = new StringBuilder();
    for (String word : words.toLowerCase(java.util.Locale.ROOT).split("_"))
      out.append(out.length() == 0 ? word : Character.toUpperCase(word.charAt(0)) + word.substring(1));
    return out.toString();
  }

  static Object field(Vm vm, FieldRef f) {
    if (!handles(f.type()) || !f.type().equals(f.owner().substring(0, f.owner().length() - 1) + "$Key;")) return Platform.MISSING;
    return key(vm, f.owner(), name(f.name()));
  }

  static Obj key(Vm vm, String owner, String name) {
    return vm.state(CameraKeys.class, v -> new CameraKeys()).made.computeIfAbsent(owner + name, key -> {
      Obj peer = vm.allocate(owner.substring(0, owner.length() - 1) + "$Key;");
      peer.data = name;
      return peer;
    });
  }

  static Object call(String owner, String method, Obj self, Object[] a) {
    return switch (method) {
      case "<init>(Ljava/lang/String;Ljava/lang/Class;)V" -> { self.data = java.util.Objects.requireNonNull(a[0], "Key needs a valid name"); yield null; }
      case "getName()Ljava/lang/String;" -> self.data;
      case "toString()Ljava/lang/String;" -> owner.substring(PACKAGE.length(), owner.length() - 1).replace('$', '.') + "(" + self.data + ")";
      case "hashCode()I" -> self.data.hashCode();
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && o.type.equals(owner) && self.data.equals(o.data) ? 1 : 0;
      default -> Platform.MISSING;
    };
  }
}
