package dev.apksim.art;

import java.io.IOException;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** Launch seeds, live device state and the Settings view of each guest. */
public final class DeviceSettingsTest {
  private static final String GLOBAL = DeviceSettings.OWNER + "$Global;", SYSTEM = DeviceSettings.OWNER + "$System;";
  private static final String GET = "(Landroid/content/ContentResolver;Ljava/lang/String;)";

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static String read(Vm vm, String table, String name) throws IOException {
    String result = DeviceSettings.shell(vm, List.of("settings", "get", table, name));
    return result.substring(0, result.length() - 1);
  }

  private static void scales(Vm vm, float font, float anim) {
    expect(font, vm.framework.fontScale);
    expect(Float.floatToIntBits(font), Beans.value(Configs.of(vm).shared(), "fontScale", "F"));
    expect(Float.floatToIntBits(font), vm.callStatic(SYSTEM, "getFloat", GET + "F", null, "font_scale"));
    expect(Float.floatToIntBits(anim), vm.callStatic(GLOBAL, "getFloat", GET + "F", null, "animator_duration_scale"));
    expect(Float.floatToIntBits(anim), vm.callStatic("Landroid/animation/ValueAnimator;", "getDurationScale", "()F"));
  }

  private static void launch() throws IOException {
    Vm vm = new Vm(List.of(), "fixture");
    Connectivity.Profile.ONLINE.blockedLaunch().initialize(vm);
    DeviceSettings.restore(vm, Map.of("global.example", "old", "system.persisted", "yes",
        "global.wifi_on", "0", "global.bluetooth_on", "0", "system.font_scale", "2"));
    expect(Map.of("global.example", "old", "system.persisted", "yes"), DeviceSettings.snapshot(vm));
    scales(vm, 1, 1);
    for (String bad : List.of("", "system:", "secure:=value", "system:abc", "system: =3", "other:key=value",
        "global:bluetooth_on=1", "global:animator_duration_scale=-1", "global:animator_duration_scale=NaN",
        "system:font_scale=", "system:font_scale=0", "system:font_scale=Infinity", "system:font_scale=1=2")) {
      try {
        DeviceSettings.applySettings(vm, List.of("global:example=partial", bad), false, false);
        throw new AssertionError("accepted " + bad);
      } catch (IllegalArgumentException expected) { }
      expect("old", read(vm, "global", "example"));
    }
    DeviceSettings.applySettings(vm, List.of("global:example=one", "global:example=two=three: four", "secure:empty=",
        "system:font_scale=1.15", "system:font_scale=1.3", "global:animator_duration_scale=0.5",
        "global:wifi_on=7", "global:mobile_data=8", "global:airplane_mode_on=9", "secure:ui_night_mode=3",
        "global:zen_mode=1", "system:show_touches=1"), false, false);
    scales(vm, 1.3f, 0.5f);
    expect("two=three: four", vm.callStatic(GLOBAL, "getString", GET + "Ljava/lang/String;", null, "example"));
    expect("", read(vm, "secure", "empty"));
    expect(Map.of("global.example", "two=three: four", "secure.empty", "", "system.persisted", "yes"),
        DeviceSettings.persistent(vm));
    expect(true, Connectivity.radios(vm).wifiConnected());
    Connectivity.command(vm, "wifi signal -70");
    expect("7", read(vm, "global", "wifi_on"));
    Connectivity.command(vm, "wifi off");
    expect("0", read(vm, "global", "wifi_on"));
    expect("8", read(vm, "global", "mobile_data"));
    expect("9", read(vm, "global", "airplane_mode_on"));
    Connectivity.command(vm, "offline");
    expect("1", read(vm, "global", "airplane_mode_on"));
    DisplayControls.command(vm.framework, "appearance", "light");
    expect("3", read(vm, "secure", "ui_night_mode"));
    DisplayControls.command(vm.framework, "appearance", "dark");
    expect("2", read(vm, "secure", "ui_night_mode"));
    expect("0", read(vm, "global", "adb_enabled"));
    AdbListeners.enable(vm);
    expect("1", read(vm, "global", "adb_enabled"));

    Vm fresh = new Vm(List.of(), "fixture");
    DeviceSettings.applySettings(fresh, List.of("system:font_scale=2", "global:animator_duration_scale=0"), true, true);
    scales(fresh, 1, 1);
    expect("null", read(fresh, "global", "example"));
    DeviceSettings.restore(fresh, DeviceSettings.persistent(vm));
    expect("two=three: four", read(fresh, "global", "example"));
    expect("0", read(fresh, "global", "mobile_data"));
    expect("0", read(fresh, "global", "adb_enabled"));
  }

  private static void shell() throws IOException {
    Vm rows = new Vm(List.of(), "fixture");
    // A deleted row is gone, not the device's own value again. One that follows the device's state is that state.
    for (String name : List.of("user_rotation", "screen_brightness")) {
      DeviceSettings.shell(rows, List.of("settings", "delete", "system", name));
      expect("null", read(rows, "system", name));
      DeviceSettings.shell(rows, List.of("settings", "put", "system", name, "2"));
      expect("2", read(rows, "system", name));
    }
    DeviceSettings.shell(rows, List.of("settings", "delete", "secure", "navigation_mode"));
    expect("2", read(rows, "secure", "navigation_mode"));
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    var observer = new Vm.Obj(GuestContent.OBSERVER);
    int[] calls = {0};
    observer.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onChange(Z)V"); }
      public Object call(Vm guest, String key, Object[] words) {
        scales(guest, 1.5f, 1);
        calls[0]++;
        return null;
      }
    };
    Object uri = vm.callStatic(SYSTEM, "getUriFor", "(Ljava/lang/String;)" + Extras.URI_TYPE, "font_scale");
    vm.call(vm.framework.context.instance(GuestContent.RESOLVER), "registerContentObserver",
        "(" + Extras.URI_TYPE + "Z" + GuestContent.OBSERVER + ")V", uri, 0, observer);
    DeviceSettings.shell(vm, List.of("settings", "put", "system", "font_scale", "1.5"));
    expect(1, calls[0]);
    DeviceSettings.shell(vm, List.of("settings", "put", "global", "animator_duration_scale", "0"));
    scales(vm, 1.5f, 0);
    expect(Map.of(), DeviceSettings.snapshot(vm));
    try {
      DeviceSettings.shell(vm, List.of("settings", "put", "system", "font_scale", "-1"));
      throw new AssertionError("invalid font scale");
    } catch (IOException expected) { }
    expect(1, calls[0]);
    scales(vm, 1.5f, 0);
  }

  @FunctionalInterface
  private interface Attempt { void run() throws IOException; }

  private static void rejected(Attempt attempt) {
    try { attempt.run(); throw new AssertionError("accepted an invalid setting"); }
    catch (IOException | IllegalArgumentException expected) { }
  }

  private static void limits() throws IOException {
    Vm vm = new Vm(List.of(), "fixture");
    var rows = new HashMap<String, String>();
    for (int i = 0; i < DataSlot.MAX_SETTINGS; i++) rows.put("global.k" + i, "x");
    DeviceSettings.restore(vm, rows);
    rejected(() -> DeviceSettings.shell(vm, List.of("settings", "put", "secure", "extra", "1")));
    rejected(() -> DeviceSettings.applySettings(vm, List.of("system:font_scale=2", "global:animator_duration_scale=0",
        "global:k0=changed", "secure:extra=1"), false, false));
    rejected(() -> DeviceSettings.putAll(vm, Map.of("secure.extra", "two", "global.k0", "changed")));
    rejected(() -> DeviceSettings.restore(vm, Map.of("secure.extra", "three", "global.k0", "changed")));
    expect(rows, DeviceSettings.snapshot(vm));
    scales(vm, 1, 1);
    DeviceSettings.applySettings(vm, List.of("global:k0=first", "global:k0=last", "global:wifi_on=7"), false, false);
    expect("last", read(vm, "global", "k0"));
    expect(DataSlot.MAX_SETTINGS, DeviceSettings.persistent(vm).size());
    DeviceSettings.shell(vm, List.of("settings", "delete", "global", "k0"));
    DeviceSettings.shell(vm, List.of("settings", "put", "secure", "extra", "ok"));
    expect(DataSlot.MAX_SETTINGS, DeviceSettings.persistent(vm).size());

    Vm bytes = new Vm(List.of(), "fixture");
    // The dotted key costs eight bytes. Each non-ASCII character here needs two UTF-8 bytes.
    String full = "é".repeat((DataSlot.MAX_SETTING_BYTES - "global.a".length()) / 2);
    DeviceSettings.restore(bytes, Map.of("global.a", full));
    rejected(() -> DeviceSettings.validateSetting("global:a=" + full + "x"));
    rejected(() -> DeviceSettings.shell(bytes, List.of("settings", "put", "global", "a", full + "x")));
    rejected(() -> DeviceSettings.shell(bytes, List.of("settings", "put", "global", "b", "")));
    rejected(() -> DeviceSettings.putAll(bytes, Map.of("global.b", "")));
    rejected(() -> DeviceSettings.restore(bytes, Map.of("global.b", "")));
    expect(Map.of("global.a", full), DeviceSettings.snapshot(bytes));
    // Validate both replacements together, whichever key is visited first.
    DeviceSettings.putAll(bytes, Map.of("global.b", full.substring(4), "global.a", ""));
    expect(2, DeviceSettings.persistent(bytes).size());
    DeviceSettings.shell(bytes, List.of("settings", "delete", "global", "b"));
    DeviceSettings.shell(bytes, List.of("settings", "put", "global", "a", full));
    expect(Map.of("global.a", full), DeviceSettings.snapshot(bytes));

    Vm keys = new Vm(List.of(), "fixture");
    String longest = "k".repeat(65535 - "system.".length());
    DeviceSettings.applySettings(keys, List.of("system:" + longest + "=valid"), false, false);
    rejected(() -> DeviceSettings.validateSetting("system:" + longest + "x=1"));
    rejected(() -> DeviceSettings.shell(keys, List.of("settings", "put", "system", longest + "x", "1")));
    rejected(() -> DeviceSettings.putAll(keys, Map.of("system." + longest + "x", "")));
    rejected(() -> DeviceSettings.restore(keys, Map.of("system." + longest + "x", "")));
    expect(Map.of("system." + longest, "valid"), DeviceSettings.persistent(keys));
  }

  private static void restart() throws IOException {
    var seeds = List.of("secure:example=a=b", "global:wifi_on=0", "system:font_scale=1.3",
        "global:animator_duration_scale=0.5", "global:wifi_on=1", "system:show_touches=1");
    Vm first = new Vm(List.of(), "fixture");
    DeviceSettings.applySettings(first, seeds, false, false);
    DeviceSettings.shell(first, List.of("settings", "put", "secure", "example", "changed"));
    Vm next = new Vm(List.of(), "fixture");
    DeviceSettings.restore(next, DeviceSettings.persistent(first));
    expect(seeds.subList(1, seeds.size()), DeviceSettings.liveSeeds(seeds));
    DeviceSettings.applySettings(next, DeviceSettings.liveSeeds(seeds), false, false);
    expect("changed", read(next, "secure", "example"));
    expect("1", read(next, "global", "wifi_on"));
    expect("1", read(next, "system", "show_touches"));
    scales(next, 1.3f, 0.5f);
  }

  public static void main(String[] args) throws IOException {
    launch();
    shell();
    limits();
    restart();
    System.out.println("ART Settings launch, slot, live values, scales and observers passed");
  }
}
