package dev.apksim.art;

import java.util.HashMap;
import java.util.Map;

/** The read-only properties of explicit Build overrides. Unconfigured keys retain each reader's defaults. */
final class BuildProperties {
  static Map<String, String> snapshot(Map<String, Object> fields, String serial) {
    if (fields.isEmpty() && serial == null) return Map.of();
    Map<String, String> props = new HashMap<>();
    if (serial != null) {
      props.put("ro.serialno", serial);
      props.put("ro.boot.serialno", serial);
    }
    fields.forEach((field, value) -> {
      String key = switch (field) {
        case "ID" -> "ro.build.id";
        case "DISPLAY" -> "ro.build.display.id";
        case "PRODUCT" -> "ro.product.name";
        case "DEVICE" -> "ro.product.device";
        case "BOARD" -> "ro.product.board";
        case "MANUFACTURER" -> "ro.product.manufacturer";
        case "BRAND" -> "ro.product.brand";
        case "MODEL" -> "ro.product.model";
        case "SOC_MANUFACTURER" -> "ro.soc.manufacturer";
        case "SOC_MODEL" -> "ro.soc.model";
        case "STRONGBOX_MANUFACTURER" -> "ro.strongbox.manufacturer";
        case "STRONGBOX_MODEL" -> "ro.strongbox.model";
        case "BOOTLOADER" -> "ro.bootloader";
        case "RADIO" -> "gsm.version.baseband";
        case "HARDWARE" -> "ro.hardware";
        case "SKU" -> "ro.boot.hardware.sku";
        case "ODM_SKU" -> "ro.boot.product.hardware.sku";
        case "CPU_ABI" -> "ro.product.cpu.abi";
        case "CPU_ABI2" -> "ro.product.cpu.abi2";
        case "SUPPORTED_ABIS" -> "ro.product.cpu.abilist";
        case "SUPPORTED_32_BIT_ABIS" -> "ro.product.cpu.abilist32";
        case "SUPPORTED_64_BIT_ABIS" -> "ro.product.cpu.abilist64";
        case "TYPE" -> "ro.build.type";
        case "TAGS" -> "ro.build.tags";
        case "FINGERPRINT" -> "ro.build.fingerprint";
        case "USER" -> "ro.build.user";
        case "HOST" -> "ro.build.host";
        case "TIME" -> "ro.build.date.utc";
        case "VERSION.INCREMENTAL" -> "ro.build.version.incremental";
        case "VERSION.RELEASE" -> "ro.build.version.release";
        case "VERSION.RELEASE_OR_CODENAME" -> "ro.build.version.release_or_codename";
        case "VERSION.RELEASE_OR_PREVIEW_DISPLAY" -> "ro.build.version.release_or_preview_display";
        case "VERSION.BASE_OS" -> "ro.build.version.base_os";
        case "VERSION.SECURITY_PATCH" -> "ro.build.version.security_patch";
        case "VERSION.CODENAME" -> "ro.build.version.codename";
        case "VERSION.MEDIA_PERFORMANCE_CLASS" -> "ro.odm.build.media_performance_class";
        case "VERSION.PREVIEW_SDK_INT" -> "ro.build.version.preview_sdk";
        default -> null;
      };
      if (key == null) return;
      if (value instanceof String[] list) {
        // Copy before guest code can mutate Build.SUPPORTED_ABIS. Explicit CPU_ABI always wins.
        props.put(key, String.join(",", list));
        if (field.equals("SUPPORTED_ABIS")) props.putIfAbsent("ro.product.cpu.abi", list.length == 0 ? "" : list[0]);
      } else if (field.equals("TIME")) {
        props.put(key, Long.toString((long) value / 1000));
      } else props.put(key, value.toString());
    });
    return Map.copyOf(props);
  }
}
