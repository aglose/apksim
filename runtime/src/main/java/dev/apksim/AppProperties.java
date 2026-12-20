package dev.apksim;

/**
 * Android system properties reported to translated app code via {@link System#getProperty}.
 *
 * <p>On a real Android device, libraries such as JNA, OkHttp, and Conscrypt inspect {@code os.name} and
 * {@code java.vm.name} to detect Android (e.g. JNA's {@code Platform.isAndroid()} requires {@code os.name} starting
 * with {@code "Linux"} and {@code java.vm.name} equal to {@code "Dalvik"}). Returning the host macOS/HotSpot values
 * makes those libraries look for desktop Mach-O libraries or desktop paths instead of the APK's Android {@code .so}
 * files. Only DEX-translated app code calls here; apksim's own runtime and Robolectric still see the host JVM's real
 * properties.
 */
public final class AppProperties {
  private AppProperties() {}

  public static String getProperty(String key) {
    String v = androidProperty(key);
    return v != null ? v : System.getProperty(key);
  }

  public static String getProperty(String key, String def) {
    String v = androidProperty(key);
    return v != null ? v : System.getProperty(key, def);
  }

  private static String androidProperty(String key) {
    if (key == null) return null;
    return switch (key) {
      case "os.name" -> "Linux";
      case "os.arch" -> "x86_64".equals(HostOs.apkAbi()) ? "x86_64" : "aarch64";
      case "java.vm.name" -> "Dalvik";
      case "java.vm.version" -> "2.1.0";
      case "java.vm.vendor" -> "The Android Project";
      case "java.specification.name" -> "Dalvik Core Library";
      default -> null;
    };
  }
}
