package dev.apksim;

import android.app.Application;
import android.os.Build;
import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TreeMap;
import org.robolectric.shadows.ShadowBuild;
import org.robolectric.shadows.ShadowSystemProperties;
import org.robolectric.shadows.ShadowVMRuntime;
import org.robolectric.util.ReflectionHelpers;

/**
 * Who the device says it is, set just before Application.onCreate in running instances and test runs alike
 * (ShadowSimInstrumentation.callApplicationOnCreate), so an app reads it from its first line of startup:
 * <ul>
 *   <li>its serial number, Build.getSerial() and Build.SERIAL ({@code --serial VALUE}, -Dapksim.serial). Robolectric
 *       answers "unknown", which a backend that checks a serial's format rejects, so by default it is 16 letters and
 *       digits derived from the data slot: the same each launch of one slot (one device), another for another slot
 *       (instance-1, serve-0), and the default slot's in test runs.</li>
 *   <li>system features (SystemFeatures: a device's defaults for its kind, then {@code --feature NAME}, repeatable,
 *       -Dapksim.features=a,b; {@code NAME=false} takes one away): Robolectric's package manager has only a few, so
 *       an app that tells device variants apart by FEATURE_CAMERA_ANY always saw the camera-less one. Then the
 *       Bluetooth adapter, which follows android.hardware.bluetooth (Bluetooth).</li>
 *   <li>any Build or Build.VERSION field ({@code --build FIELD=VALUE}, repeatable, -Dapksim.build.FIELD=VALUE):
 *       MODEL, MANUFACTURER, BRAND, DEVICE, PRODUCT, VERSION.RELEASE, VERSION.SECURITY_PATCH..., typed by the field
 *       (String, int, long, boolean, String[] from a comma list). A {@code --prop} of the property Android reads a field
 *       from sets the field too, unless --build names it.</li>
 * </ul>
 * Robolectric's ShadowBuild and package manager reset all of it between tests (Build's static initializer runs again),
 * and this runs again before the next test's Application.onCreate.
 */
final class DeviceIdentity {
  private DeviceIdentity() {}

  /** Build.TIME, Android 17's (the API 37 emulator's image, 2026-10-12). Robolectric leaves it at the one of a device without the property, -1 s. */
  private static final long BUILD_TIME = 1_791_779_392_000L;

  private static String fingerprint;

  /** `device`: to a headset or from one, whose Build.FINGERPRINT Jetpack XR knows it by. */
  static void deviceChanged(Device was, Device now) {
    if (was.xr() == now.xr() || TestActivities.testRun()) return;
    if (was.xr() && !TestActivities.HEADSET.equals(Build.FINGERPRINT)) return;  // --build's
    if (now.xr()) fingerprint = Build.FINGERPRINT;
    String to = now.xr() ? TestActivities.HEADSET : fingerprint == null ? "robolectric" : fingerprint;
    ReflectionHelpers.setStaticField(Build.class, "FINGERPRINT", to);
  }

  /**
   * Sets host-matching ABI fields/properties/VMRuntime ISA, Build.TIME, --build fields and
   * Build.SERIAL/Build.getSerial() (idempotent, safe before attachBaseContext).
   */
  static void seedBuildAndSerial() {
    // Robolectric's build.prop ships ro.product.cpu.abilist=armeabi-v7a and leaves
    // VMRuntime.getCurrentInstructionSet() null, so native loaders checking ABIs in
    // attachBaseContext reject arm64-v8a/x86_64 APKs before Application.onCreate (issue 1400).
    String abi = HostOs.apkAbi();
    ReflectionHelpers.setStaticField(Build.class, "SUPPORTED_ABIS", new String[] {abi});
    ReflectionHelpers.setStaticField(Build.class, "SUPPORTED_64_BIT_ABIS", new String[] {abi});
    ReflectionHelpers.setStaticField(Build.class, "SUPPORTED_32_BIT_ABIS", new String[0]);
    ReflectionHelpers.setStaticField(Build.class, "CPU_ABI", abi);
    ReflectionHelpers.setStaticField(Build.class, "CPU_ABI2", "");
    ShadowSystemProperties.override("ro.product.cpu.abi", abi);
    ShadowSystemProperties.override("ro.product.cpu.abi2", "");
    ShadowSystemProperties.override("ro.product.cpu.abilist", abi);
    ShadowSystemProperties.override("ro.product.cpu.abilist64", abi);
    ShadowSystemProperties.override("ro.product.cpu.abilist32", "");
    SysProps.publish();  // --prop and setprop win over the ABI properties above
    ShadowVMRuntime.setCurrentInstructionSet(HostOs.instructionSet());
    ReflectionHelpers.setStaticField(Build.class, "TIME", BUILD_TIME);  // before --build TIME=...
    // Before --build FINGERPRINT=...; a test run's stays Robolectric's (TestActivities.xrFingerprint).
    if (Device.headset() && !TestActivities.testRun()) ReflectionHelpers.setStaticField(Build.class, "FINGERPRINT", TestActivities.HEADSET);
    buildFields();
    SysProps.buildToNative();
    String serial = serial();
    ShadowBuild.setSerial(serial);
    ReflectionHelpers.setStaticField(Build.class, "SERIAL", serial);
  }

  static void beforeApplicationOnCreate(Application app) {
    try {
      seedBuildAndSerial();
      try {
        Sensors.beforeApplicationOnCreate(app);  // before SystemFeatures, which lists its features; a failure here skips only the sensors
      } catch (RuntimeException e) {
        System.err.println("[apksim] sensors: " + e);
      }
      SystemFeatures.beforeApplicationOnCreate(app);
      Bluetooth.beforeApplicationOnCreate(app);
      Cameras.install(app);
      if (Device.peek().glasses() || Boolean.getBoolean("apksim.glasses")) Glasses.beforeApplicationOnCreate(app);
      Microphone.install();
    } catch (RuntimeException e) {
      System.err.println("[apksim] device identity: " + e);
    }
    // Health Connect's service and its records (the slot's in a running instance, the seeds alone in a test): a step
    // of its own, so a failure above never leaves the last test's records in place. A --health that does not load is
    // a bad launch option: exit 2 for a running instance; in a test run each test's setup fails.
    // When --health is absent and Health has never been used in this process, defer loading all 46 android.health.connect
    // classes until ServiceManager.getService("healthconnect") or the `health` command runs.
    java.nio.file.Path healthDir = TestActivities.testRun() ? null : SlotDevice.currentDir();
    LazyBinderServices.setHealthContext(app, healthDir, Storage::tmpTag);
    if (System.getProperty("apksim.health.0") != null || LazyBinderServices.healthInitialized()) {
      try {
        dev.apksim.health.Health.reset(app, healthDir, Storage::tmpTag);
      } catch (IllegalArgumentException e) {
        System.err.println("[apksim] " + e.getMessage());
        if (!TestActivities.testRun() && System.getProperty("apksim.package") != null) {
          Exits.log(2, "bad --health");
          Standby.halt(2);
        }
        throw e;
      } catch (RuntimeException e) {
        System.err.println("[apksim] health connect: " + e);
      }
    }
  }

  /** The serial: --serial, else --prop ro.serialno, else one derived from the data slot this instance holds. */
  static String serial() {
    String s = System.getProperty("apksim.serial");
    if (s != null && !s.isEmpty()) return s;
    s = SysProps.get("ro.serialno");  // --prop: where Android's comes from
    if (s != null) return s;
    // Storage, not Host: a standby's warm-up comes here too, and Host's statics must wait for the launch's properties.
    return defaultSerial(TestActivities.testRun() ? null : Storage.heldSlot());
  }

  /**
   * 16 upper-case letters and digits from SHA-256 of the slot's name ("default" when there is none), a letter
   * first and a digit second so the string has both, as most devices' serials do.
   */
  static String defaultSerial(String slot) {
    byte[] h;
    try {
      h = MessageDigest.getInstance("SHA-256").digest(("apksim-serial:" + (slot == null ? "default" : slot))
          .getBytes(StandardCharsets.UTF_8));
    } catch (java.security.NoSuchAlgorithmException e) {
      throw new IllegalStateException(e);
    }
    String digits = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ";
    char[] out = new char[16];
    for (int i = 0; i < out.length; i++) out[i] = digits.charAt((h[i] & 0xff) % 36);
    out[0] = (char) ('A' + (h[16] & 0xff) % 26);
    out[1] = (char) ('0' + (h[17] & 0xff) % 10);
    return new String(out);
  }

  /** Build.MODEL as the app will see it: --build MODEL=... or --prop ro.product.model, else the framework's. For what is set before the fields are. */
  static String model() {
    String m = buildOptions().get("MODEL");
    return m != null ? m : Build.MODEL;
  }

  /** The Build fields to set, by name (upper case): those of a --prop (SysProps), then -Dapksim.build.FIELD=VALUE, which wins. */
  static Map<String, String> buildOptions() {
    Map<String, String> out = new TreeMap<>();
    SysProps.buildFields(out);
    for (String k : System.getProperties().stringPropertyNames()) {
      if (k.startsWith("apksim.build.")) out.put(k.substring("apksim.build.".length()).toUpperCase(Locale.ROOT), System.getProperty(k));
    }
    return out;
  }

  private static void buildFields() {
    for (Map.Entry<String, String> e : buildOptions().entrySet()) {
      try {
        setBuildField(e.getKey(), e.getValue());
      } catch (RuntimeException | ReflectiveOperationException x) {
        System.err.println("[apksim] --build " + e.getKey() + "=" + e.getValue() + ": " + x.getMessage());
      }
    }
  }

  /** The parts of a comma list, as a String[] field takes them. */
  static List<String> list(String value) {
    List<String> parts = new ArrayList<>();
    for (String p : value.split(",")) if (!p.isBlank()) parts.add(p.trim());
    return parts;
  }

  /** Sets Build.NAME, or Build.VERSION.NAME for "VERSION.NAME", from [value] in the field's type. */
  static void setBuildField(String name, String value) throws ReflectiveOperationException {
    Class<?> owner = Build.class;
    String field = name;
    if (name.startsWith("VERSION.")) {
      owner = Build.VERSION.class;
      field = name.substring("VERSION.".length());
    }
    if (owner == Build.VERSION.class && (field.equals("SDK_INT") || field.equals("SDK"))) {
      throw new IllegalArgumentException("the API level is the framework's (37): it cannot be changed");
    }
    if (owner == Build.class && field.equals("SERIAL")) {
      throw new IllegalArgumentException("use --serial");
    }
    Field f = owner.getDeclaredField(field);
    if (!Modifier.isStatic(f.getModifiers()) || !Modifier.isPublic(f.getModifiers())) {
      throw new NoSuchFieldException(name + " is not a public static field of " + owner.getName());
    }
    Class<?> t = f.getType();
    Object v;
    if (t == String.class) v = value;
    else if (t == int.class) v = Integer.parseInt(value);
    else if (t == long.class) v = Long.parseLong(value);
    else if (t == boolean.class) v = Boolean.parseBoolean(value);
    else if (t == String[].class) v = list(value).toArray(new String[0]);
    else throw new IllegalArgumentException("field type " + t.getName() + " is not supported");
    ReflectionHelpers.setStaticField(owner, field, v);
  }
}
