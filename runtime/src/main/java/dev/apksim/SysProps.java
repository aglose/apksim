package dev.apksim;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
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
    }
  }

  private static void toNative(String name, String value) {
    ElfLoader.nativeSetProperty(name.getBytes(StandardCharsets.UTF_8), value.getBytes(StandardCharsets.UTF_8));
  }

  /** The Build field Android reads the property into as the class is initialised, or null. */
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
