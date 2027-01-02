package dev.apksim;

import android.os.Build;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.robolectric.shadows.ShadowSystemProperties;

/**
 * The Android system properties somebody set: {@code --prop NAME=VALUE} at the launch, {@code adb shell setprop} since.
 * They are read by {@code android.os.SystemProperties} (from before the first code of the app's), {@code getprop}, the
 * app's native code ({@code __system_property_get}, native/bionic_common.c), {@code Log.isLoggable} ({@link LogTags}) and,
 * for those Android makes a Build field of, {@link DeviceIdentity}. As on a device they outlive the app's process: over
 * {@code adb install} and {@code am force-stop} ({@link Updates}), and over the processes of an {@code apksim maestro}
 * run, which share a file (-Dapksim.propsFile). docs/internals/adb.md "System properties".
 */
final class SysProps {
  private SysProps() {}

  /** No entry has an empty value: Android reads an empty property as an unset one. Changed under its own lock. */
  private static final Map<String, String> SET = new ConcurrentHashMap<>();
  /** Whether SET is what the instance before this one had: the launch's own options are in it, or were cleared since. */
  private static boolean kept;
  private static Path file;
  private static boolean nativeAttached;
  /** What {@link #buildToNative} gave last. */
  private static final Map<String, String> NATIVE_BUILD = new HashMap<>();

  /** The value set for NAME, or null. */
  static String get(String name) {
    return SET.get(name);
  }

  static Map<String, String> all() {
    synchronized (SET) {
      return new LinkedHashMap<>(SET);
    }
  }

  /**
   * Takes the launch's options (-Dapksim.prop.0, .1, ...; the last one of a name wins, and an empty value takes a saved
   * option's away), or in their place what the last process of a maestro run left. After the hand-off of a warm launch.
   * Returns false, having said why, for an option that Android would refuse.
   */
  static boolean launch() {
    synchronized (SET) {
      String f = System.getProperty("apksim.propsFile");
      if (f != null) {
        file = Path.of(f);
        if (Files.exists(file)) load();
      }
      if (kept) return true;
      for (int i = 0; ; i++) {
        String s = System.getProperty("apksim.prop." + i);
        if (s == null) break;
        PropSpec p;
        try {
          p = PropSpec.parse(s);
        } catch (IllegalArgumentException e) {
          System.err.println("[apksim] --prop: " + e.getMessage());
          return false;
        }
        put(p.name(), p.value());
        String option = p.name().equals("persist.sys.timezone") ? "--timezone" : p.name().equals("persist.sys.locale") ? "--locale" : null;
        if (option != null) System.err.println("[apksim] --prop " + p.name() + " is the property alone: " + option + " sets the device's");
      }
      save();
      return true;
    }
  }

  /** What the instance before this one had (Updates.takeOver, before the framework is there: {@link #publish}). */
  static void keep(Map<String, String> props) {
    synchronized (SET) {
      SET.clear();
      props.forEach(SysProps::put);
      kept = true;
    }
  }

  /** `setprop NAME VALUE`; throws IllegalArgumentException with the reason when Android would refuse it. */
  static void set(String name, String value) {
    PropSpec.check(name, value);
    synchronized (SET) {
      // Write-once: init refuses a second value, whoever set the first. --prop comes before the boot, so to say.
      if (name.startsWith("ro.") && (AdbShell.props().containsKey(name) || !android.os.SystemProperties.get(name).isEmpty())) {
        throw new IllegalArgumentException("a ro. property is set once, and " + name + " has a value (at a launch: --prop)");
      }
      ShadowSystemProperties.override(name, value.isEmpty() ? null : value);
      put(name, value);
      if (nativeAttached) toNative(name, value);
      save();
    }
  }

  private static void put(String name, String value) {
    if (value.isEmpty()) SET.remove(name);
    else SET.put(name, value);
  }

  /** Before each Application's class is loaded (no lambda: it runs in every launch): Robolectric's shadow, which android.os.SystemProperties reads, starts afresh in each test. */
  static void publish() {
    synchronized (SET) {
      for (Map.Entry<String, String> e : SET.entrySet()) ShadowSystemProperties.override(e.getKey(), e.getValue());
    }
  }

  /** libelfloader is loaded: its native code gets what is set, and each change from here on. */
  static void attachNative() {
    synchronized (SET) {
      nativeAttached = true;
      for (Map.Entry<String, String> e : SET.entrySet()) toNative(e.getKey(), e.getValue());
      buildToNative();
    }
  }

  /**
   * Gives native code the properties of the Build fields, as Java has the fields now, --build's too: Dart takes no
   * ro.build.display.id for an error (issue 1672). One that is set here stays as it was set, and a field that is empty or
   * "unknown" has no property, as on a device. The ABI ones are what DeviceIdentity makes of the fields, also before it
   * has (they are Robolectric's armeabi-v7a until then).
   */
  static void buildToNative() {
    synchronized (SET) {
      if (!nativeAttached) return;
      Map<String, String> options = DeviceIdentity.buildOptions();
      for (String[] b : BUILD) {
        if (b[1].startsWith("SUPPORTED_")) {
          String abis = options.getOrDefault(b[1], b[1].equals("SUPPORTED_32_BIT_ABIS") ? "" : HostOs.apkAbi());
          buildToNative(b[0], String.join(",", DeviceIdentity.list(abis)));
          continue;
        }
        try {
          buildToNative(b[0], (String) (b[1].startsWith("VERSION.") ? Build.VERSION.class.getField(b[1].substring("VERSION.".length()))
              : Build.class.getField(b[1])).get(null));
        } catch (ReflectiveOperationException e) {
          throw new IllegalStateException(e);
        }
      }
      buildToNative("ro.product.cpu.abi", options.getOrDefault("CPU_ABI", HostOs.apkAbi()));  // no property sets this field
    }
  }

  private static void buildToNative(String name, String value) {
    if (SET.containsKey(name)) return;
    if (value == null || value.equals(Build.UNKNOWN)) value = "";
    if (!value.equals(NATIVE_BUILD.put(name, value))) toNative(name, value);
  }

  private static void toNative(String name, String value) {
    ElfLoader.nativeSetProperty(name.getBytes(StandardCharsets.UTF_8), value.getBytes(StandardCharsets.UTF_8));
  }

  /** Each property Android fills a Build field from as the class is initialised, and that field. */
  private static final String[][] BUILD = {
    {"ro.build.id", "ID"},
    {"ro.build.display.id", "DISPLAY"},
    {"ro.product.name", "PRODUCT"},
    {"ro.product.device", "DEVICE"},
    {"ro.product.board", "BOARD"},
    {"ro.product.manufacturer", "MANUFACTURER"},
    {"ro.product.brand", "BRAND"},
    {"ro.product.model", "MODEL"},
    {"ro.soc.manufacturer", "SOC_MANUFACTURER"},
    {"ro.soc.model", "SOC_MODEL"},
    {"ro.bootloader", "BOOTLOADER"},
    {"gsm.version.baseband", "RADIO"},
    {"ro.hardware", "HARDWARE"},
    {"ro.boot.hardware.sku", "SKU"},
    {"ro.boot.product.hardware.sku", "ODM_SKU"},
    {"ro.product.cpu.abilist", "SUPPORTED_ABIS"},
    {"ro.product.cpu.abilist32", "SUPPORTED_32_BIT_ABIS"},
    {"ro.product.cpu.abilist64", "SUPPORTED_64_BIT_ABIS"},
    {"ro.build.type", "TYPE"},
    {"ro.build.tags", "TAGS"},
    {"ro.build.fingerprint", "FINGERPRINT"},
    {"ro.build.user", "USER"},
    {"ro.build.host", "HOST"},
    {"ro.build.version.incremental", "VERSION.INCREMENTAL"},
    {"ro.build.version.release", "VERSION.RELEASE"},
    {"ro.build.version.release_or_codename", "VERSION.RELEASE_OR_CODENAME"},
    {"ro.build.version.release_or_preview_display", "VERSION.RELEASE_OR_PREVIEW_DISPLAY"},
    {"ro.build.version.base_os", "VERSION.BASE_OS"},
    {"ro.build.version.security_patch", "VERSION.SECURITY_PATCH"},
    {"ro.build.version.codename", "VERSION.CODENAME"},
  };

  /** Adds the properties that a device with these Build fields has ({@code --build}'s names and values). */
  static void ofBuild(Map<String, String> fields, Map<String, String> out) {
    for (String[] b : BUILD) {
      String value = fields.get(b[1]);
      if (value != null) out.put(b[0], b[1].startsWith("SUPPORTED_") ? String.join(",", DeviceIdentity.list(value)) : value);
    }
    String time = fields.get("TIME"), abi = fields.get("CPU_ABI");
    if (time != null && time.matches("[0-9]{1,18}")) out.put("ro.build.date.utc", String.valueOf(Long.parseLong(time) / 1000));
    if (abi != null) out.put("ro.product.cpu.abi", abi);
  }

  /** The Build field Android reads the property into, or null. */
  private static String buildField(String name) {
    for (String[] b : BUILD) {
      if (b[0].equals(name)) return b[1];
    }
    return null;
  }

  /** Adds the Build fields that come from properties set here, as {@code --build} names and writes them. */
  static void buildFields(Map<String, String> out) {
    if (SET.isEmpty()) return;
    SET.forEach((name, value) -> {
      String field = buildField(name);
      if (field != null) out.put(field, value);
    });
    String type = SET.get("ro.build.type"), debuggable = SET.get("ro.debuggable"), qemu = SET.get("ro.boot.qemu");
    if (type != null) {
      out.put("IS_ENG", String.valueOf(type.equals("eng")));
      out.put("IS_USERDEBUG", String.valueOf(type.equals("userdebug")));
      out.put("IS_USER", String.valueOf(type.equals("user")));
    }
    if (debuggable != null) out.put("IS_DEBUGGABLE", String.valueOf(debuggable.equals("1")));
    if (qemu != null) out.put("IS_EMULATOR", String.valueOf(qemu.equals("1")));
    String date = SET.get("ro.build.date.utc");
    if (date != null && date.matches("[0-9]{1,15}")) out.put("TIME", date + "000");
  }

  // ---------------------------------------------------------------- the file of a maestro run (scripts/maestro.py)

  /** NAME=VALUE and a NUL for each. The app can write it, as it can call setprop: nothing in it is taken on trust. */
  private static void load() {
    try {
      Map<String, String> props = new LinkedHashMap<>();
      for (String s : Files.readString(file).split("\0")) {
        if (s.isEmpty()) continue;
        PropSpec p = PropSpec.parse(s);
        props.put(p.name(), p.value());
      }
      keep(props);
    } catch (IOException | IllegalArgumentException e) {
      System.err.println("[apksim] the run's system properties: " + e);
    }
  }

  /** By rename: the next process, or maestro.py, never reads half of it. */
  private static void save() {
    if (file == null) return;
    StringBuilder b = new StringBuilder();
    SET.forEach((name, value) -> b.append(name).append('=').append(value).append('\0'));
    try {
      Path tmp = file.resolveSibling(file.getFileName() + Storage.tmpTag());
      Files.writeString(tmp, b);
      Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    } catch (IOException e) {
      System.err.println("[apksim] the run's system properties: " + e);
    }
  }
}
