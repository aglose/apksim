package android.os;

/** Not part of the SDK, but on every phone: libraries read the build's properties with it by name. An unknown one is empty. */
public final class SystemProperties {
  private SystemProperties() {}

  // Explicit launch identity, shared with adb shell getprop. null keeps this device's usual defaults.
  private static native String configured(String key);

  private static String known(String key) {
    String value = configured(key);
    if (value != null) return value;
    switch (key) {
      case "ro.build.version.sdk": return String.valueOf(Build.VERSION.SDK_INT);
      case "ro.build.version.release": return Build.VERSION.RELEASE;
      case "ro.build.version.incremental": return Build.VERSION.INCREMENTAL;
      case "ro.build.version.codename": return Build.VERSION.CODENAME;
      case "ro.build.version.security_patch": return Build.VERSION.SECURITY_PATCH;
      case "ro.build.fingerprint": return Build.FINGERPRINT;
      case "ro.build.display.id": return Build.DISPLAY;
      case "ro.build.id": return Build.ID;
      case "ro.build.type": return Build.TYPE;
      case "ro.build.tags": return Build.TAGS;
      case "ro.product.model": return Build.MODEL;
      case "ro.product.manufacturer": return Build.MANUFACTURER;
      case "ro.product.brand": return Build.BRAND;
      case "ro.product.device": return Build.DEVICE;
      case "ro.product.name": return Build.PRODUCT;
      case "ro.product.board": return Build.BOARD;
      case "ro.hardware": return Build.HARDWARE;
      case "ro.product.cpu.abi": return Build.SUPPORTED_ABIS[0];
      case "ro.product.cpu.abilist": return String.join(",", Build.SUPPORTED_ABIS);
      default: return "";
    }
  }

  public static String get(String key) { return known(key); }
  public static String get(String key, String otherwise) { String v = known(key); return v.isEmpty() ? otherwise : v; }
  public static int getInt(String key, int otherwise) {
    try { return Integer.decode(known(key)); } catch (NumberFormatException e) { return otherwise; }
  }
  public static long getLong(String key, long otherwise) {
    try { return Long.decode(known(key)); } catch (NumberFormatException e) { return otherwise; }
  }
  public static boolean getBoolean(String key, boolean otherwise) {
    switch (known(key)) {
      case "1": case "y": case "yes": case "on": case "true": return true;
      case "0": case "n": case "no": case "off": case "false": return false;
      default: return otherwise;
    }
  }
  /** An app may not change them. */
  public static void set(String key, String value) { throw new RuntimeException("failed to set system property (check logcat for reason)"); }
}
