package dev.apksim.art;

import java.io.IOException;
import java.util.List;
import java.util.Objects;
import static java.nio.charset.StandardCharsets.UTF_8;

/** An explicit device identity is the same from a guest app and adb shell. */
public final class BuildPropertiesTest {
  private static final String PROPERTIES = "Landroid/os/SystemProperties;", TEXT = "Ljava/lang/String;";

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static String shell(Vm vm, String args) throws IOException {
    return new String(new AdbShell(vm, null).run("getprop " + args), UTF_8);
  }

  private static void property(Vm vm, String key, String value) throws IOException {
    expect(value, vm.callStatic(PROPERTIES, "get", "(" + TEXT + ")" + TEXT, key));
    expect(value + "\n", shell(vm, key));
    if (!shell(vm, "").contains("[" + key + "]: [" + value + "]\n")) throw new AssertionError(key);
  }

  private static void fallback(Vm vm, String key) throws IOException {
    expect("missing", vm.callStatic(PROPERTIES, "get", "(" + TEXT + TEXT + ")" + TEXT, key, "missing"));
    expect("missing\n", shell(vm, key + " missing"));
  }

  public static void main(String[] args) throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      new DeviceIdentity(List.of(), List.of("MODEL=first", "MODEL=Fixture = 2", "PRODUCT=test",
          "TIME=4102444800123", "VERSION.SECURITY_PATCH=2024-01-05", "VERSION.PREVIEW_SDK_INT=2",
          "SUPPORTED_ABIS=x86_64, arm64-v8a", "SUPPORTED_32_BIT_ABIS="), "fixture-serial").initialize(vm);
      // A guest can modify its Build array, but the original properties remain read-only.
      ((String[]) vm.callField("Landroid/os/Build;", "SUPPORTED_ABIS", "[" + TEXT))[0] = "changed";
      property(vm, "ro.product.model", "Fixture = 2");
      property(vm, "ro.product.name", "test");
      property(vm, "ro.serialno", "fixture-serial");
      property(vm, "ro.boot.serialno", "fixture-serial");
      property(vm, "ro.build.version.security_patch", "2024-01-05");
      property(vm, "ro.build.version.preview_sdk", "2");
      property(vm, "ro.product.cpu.abi", "x86_64");
      property(vm, "ro.product.cpu.abilist", "x86_64,arm64-v8a");
      property(vm, "ro.product.cpu.abilist32", "");
      fallback(vm, "ro.product.cpu.abilist32");
      property(vm, "ro.build.date.utc", "4102444800");
      expect(4102444800L, vm.callStatic(PROPERTIES, "getLong", "(" + TEXT + "J)J", "ro.build.date.utc", 0L));
      expect(-1, vm.callStatic(PROPERTIES, "getInt", "(" + TEXT + "I)I", "ro.build.date.utc", -1));
      expect(2, vm.callStatic(PROPERTIES, "getInt", "(" + TEXT + "I)I", "ro.build.version.preview_sdk", 0));
    }
    Vm defaults = new Vm(List.of(), "fixture");
    try (Database db = defaults.framework.database; GuestThreads threads = defaults.threads) {
      // Only shell sees the simulated serial without an explicit --serial.
      for (String key : List.of("ro.serialno", "ro.boot.serialno")) {
        expect("missing", defaults.callStatic(PROPERTIES, "get", "(" + TEXT + TEXT + ")" + TEXT, key, "missing"));
        expect("apksim-" + Processes.pid() + "\n", shell(defaults, key + " missing"));
      }
      property(defaults, "ro.build.display.id", (String) defaults.callField("Landroid/os/Build;", "DISPLAY", TEXT));
      AdbShell adb = new AdbShell(defaults, null);
      adb.run("/system/bin/setprop debug.empty ''");
      expect("fallback\n", shell(defaults, "debug.empty fallback"));
      if (!shell(defaults, "").contains("[debug.empty]: []\n")) throw new AssertionError("lost empty property");
      adb.run("setprop persist.log.tag V");
      adb.run("setprop log.tag E");
      adb.run("setprop persist.log.tag.Widget debug");
      adb.run("setprop log.tag.Widget invalid-level");
      ArtProps props = ArtProps.of(defaults);
      expect(false, props.isLoggable("Widget", 3, 4)); // "invalid-level" starts with I.
      adb.run("setprop log.tag.Widget x");
      expect(true, props.isLoggable("Widget", 3, 4));
      expect(false, props.isLoggable("Other", 5, 4));
      adb.run("setprop log.tag ''");
      expect(true, props.isLoggable("Other", 2, 4));
      fallback(defaults, "java.home");
      property(defaults, "ro.product.locale", "en-US");
      defaults.resources.system(java.util.Locale.FRANCE);
      property(defaults, "persist.sys.locale", "fr-FR");
      property(defaults, "ro.product.locale", "en-US");
      expect("apksim_" + defaults.framework.profile.kind() + "\n", shell(defaults, "ro.product.model"));
      expect(defaults.callField("Landroid/os/Build;", "MODEL", TEXT),
          defaults.callStatic(PROPERTIES, "get", "(" + TEXT + ")" + TEXT, "ro.product.model"));
      new DeviceIdentity(List.of(), List.of("CPU_ABI=arm64-v8a", "SUPPORTED_ABIS="), null).initialize(defaults);
      property(defaults, "ro.product.cpu.abi", "arm64-v8a");
      property(defaults, "ro.product.cpu.abilist", "");
    }
    System.out.println("BuildPropertiesTest passed");
  }
}
