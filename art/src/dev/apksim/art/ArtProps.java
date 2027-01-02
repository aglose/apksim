package dev.apksim.art;

import dev.apksim.PropSpec;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Android system properties per VM ({@code --prop NAME=VALUE}, {@code adb shell getprop|setprop},
 * {@code android.os.SystemProperties}, and native {@code __system_property_get}).
 */
final class ArtProps {
  private final Map<String, String> values = new ConcurrentHashMap<>();

  private ArtProps() {}

  static ArtProps of(Vm vm) { return vm.state(ArtProps.class, v -> new ArtProps()); }

  static PropSpec parse(String spec) {
    return PropSpec.parse(spec);
  }

  void initialize(List<String> specs) {
    for (String spec : specs) {
      PropSpec p = PropSpec.parse(spec);
      put(p.name(), p.value());
    }
  }

  void restore(Map<String, String> saved) {
    if (saved != null) values.putAll(saved);
  }

  private void put(String name, String value) {
    // Clearing a property leaves a native prop_info with an empty value. Java and getprop apply defaults on read.
    values.put(name, value);
  }

  String get(Vm vm, String key) {
    if (key == null) return null;
    String v = values.get(key);
    if (v != null) return v;
    if (key.equals("ro.product.locale")) return Locale.US.toLanguageTag();
    if (key.equals("persist.sys.locale")) return vm.resources.system().toLanguageTag();
    return vm.framework.context.buildProperties.get(key);
  }

  /** A log.tag level changes isLoggable only. Logcat still records lines below it. */
  boolean isLoggable(String tag, int priority, int fallback) {
    if (values.isEmpty()) return priority >= fallback;
    for (String key : new String[]{"log.tag." + tag, "persist.log.tag." + tag, "log.tag", "persist.log.tag"}) {
      String value = values.get(key);
      if (value == null || value.isEmpty()) continue;
      int level = switch (Character.toUpperCase(value.charAt(0))) {
        case 'V' -> 2;
        case 'D' -> 3;
        case 'I' -> 4;
        case 'W' -> 5;
        case 'E' -> 6;
        case 'F', 'A' -> 7;
        case 'S' -> Integer.MAX_VALUE;
        default -> -1;
      };
      if (level >= 0) return priority >= level;
    }
    return priority >= fallback;
  }

  Map<String, String> all() {
    return new LinkedHashMap<>(values);
  }

  /** {@code setprop NAME VALUE}: enforces Android's property name/value rules and write-once {@code ro.} keys. */
  void set(Vm vm, String name, String value, Map<String, String> defaults) {
    PropSpec.parse(name + "=" + value);
    synchronized (values) {
      if (name.startsWith("ro.")) {
        String existing = values.get(name);
        if (existing == null) existing = vm.framework.context.buildProperties.get(name);
        if (existing == null) existing = defaults.get(name);
        if (existing != null) {
          throw new IllegalArgumentException("a ro. property is set once, and " + name + " has a value (at a launch: --prop)");
        }
      }
      put(name, value);
    }
  }

  /** Adds Build fields derived from {@code --prop} before explicit {@code --build} overrides are applied. */
  void applyBuildFields(Map<String, Object> fields) {
    if (values.isEmpty()) return;
    values.forEach((name, value) -> {
      String field = buildField(name);
      if (field == null) return;
      if (field.equals("SUPPORTED_ABIS") || field.equals("SUPPORTED_32_BIT_ABIS") || field.equals("SUPPORTED_64_BIT_ABIS")) {
        fields.put(field, Arrays.stream(value.split(",")).map(String::trim).filter(s -> !s.isEmpty()).toArray(String[]::new));
      } else {
        fields.put(field, value);
      }
    });
    String date = values.get("ro.build.date.utc");
    if (date != null && date.matches("[0-9]{1,15}")) fields.put("TIME", Long.parseLong(date) * 1000L);
  }

  private static String buildField(String name) {
    return switch (name) {
      case "ro.build.id" -> "ID";
      case "ro.build.display.id" -> "DISPLAY";
      case "ro.product.name" -> "PRODUCT";
      case "ro.product.device" -> "DEVICE";
      case "ro.product.board" -> "BOARD";
      case "ro.product.manufacturer" -> "MANUFACTURER";
      case "ro.product.brand" -> "BRAND";
      case "ro.product.model" -> "MODEL";
      case "ro.soc.manufacturer" -> "SOC_MANUFACTURER";
      case "ro.soc.model" -> "SOC_MODEL";
      case "ro.bootloader" -> "BOOTLOADER";
      case "gsm.version.baseband" -> "RADIO";
      case "ro.hardware" -> "HARDWARE";
      case "ro.boot.hardware.sku" -> "SKU";
      case "ro.boot.product.hardware.sku" -> "ODM_SKU";
      case "ro.product.cpu.abilist" -> "SUPPORTED_ABIS";
      case "ro.product.cpu.abilist32" -> "SUPPORTED_32_BIT_ABIS";
      case "ro.product.cpu.abilist64" -> "SUPPORTED_64_BIT_ABIS";
      case "ro.build.type" -> "TYPE";
      case "ro.build.tags" -> "TAGS";
      case "ro.build.fingerprint" -> "FINGERPRINT";
      case "ro.build.user" -> "USER";
      case "ro.build.host" -> "HOST";
      case "ro.build.version.incremental" -> "VERSION.INCREMENTAL";
      case "ro.build.version.release" -> "VERSION.RELEASE";
      case "ro.build.version.release_or_codename" -> "VERSION.RELEASE_OR_CODENAME";
      case "ro.build.version.release_or_preview_display" -> "VERSION.RELEASE_OR_PREVIEW_DISPLAY";
      case "ro.build.version.base_os" -> "VERSION.BASE_OS";
      case "ro.build.version.security_patch" -> "VERSION.SECURITY_PATCH";
      case "ro.build.version.codename" -> "VERSION.CODENAME";
      default -> null;
    };
  }
}
