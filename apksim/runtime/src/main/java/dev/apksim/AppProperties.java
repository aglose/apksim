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
 *
 * <p>Code outside those libraries' packages gets {@link #getHostProperty}: the host's values but for
 * {@code java.runtime.name}. libGDX looks for {@code "Android Runtime"} there before it picks libgdx.so over the
 * desktop's libgdxarm64.dylib, and an app's R8 build leaves no package name to know it by.
 */
public final class AppProperties {
  private static final String RUNTIME_NAME = "java.runtime.name";

  private AppProperties() {}

  public static String getProperty(String key) {
    String v = androidProperty(key);
    return v != null ? v : System.getProperty(key);
  }

  public static String getProperty(String key, String def) {
    String v = androidProperty(key);
    return v != null ? v : System.getProperty(key, def);
  }

  public static String getHostProperty(String key) {
    return RUNTIME_NAME.equals(key) ? androidProperty(key) : System.getProperty(key);
  }

  public static String getHostProperty(String key, String def) {
    return RUNTIME_NAME.equals(key) ? androidProperty(key) : System.getProperty(key, def);
  }

  private static String androidProperty(String key) {
    if (key == null) return null;
    return switch (key) {
      case "os.name" -> "Linux";
      case "os.arch" -> "x86_64".equals(HostOs.apkAbi()) ? "x86_64" : "aarch64";
      case "java.vm.name" -> "Dalvik";
      case "java.vm.version" -> "2.1.0";
      case "java.vm.vendor" -> "The Android Project";
      case RUNTIME_NAME -> "Android Runtime";
      case "java.specification.name" -> "Dalvik Core Library";
      default -> null;
    };
  }
}
