package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;

/** Focused tests for Wave 2 Stream 3 parity: foldables, system bars, --prop/setprop, --sysfs/sysfs, skins, window options, device profiles, pinch, touchmode, and ambient. */
public final class WindowChromeParityTest {
  private static final String TEXT = "Ljava/lang/String;";
  private static final String PROPS = "Landroid/os/SystemProperties;";

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static void check(boolean condition, String detail) {
    if (!condition) throw new AssertionError(detail);
  }

  private static String shell(Vm vm, String cmd) throws IOException {
    return new String(new AdbShell(vm, null).run(cmd), StandardCharsets.UTF_8);
  }

  private static void testFoldables() {
    for (String device : List.of("pixel-10-pro-fold", "galaxy-z-fold7", "galaxy-z-flip7", "galaxy-z-trifold")) {
      Vm vm = new Vm(List.of(), "fixture");
      try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
        ArtFold fold = ArtFold.of(vm);
        DisplayControls.device(vm.framework, device);
        int openW = vm.framework.width, openH = vm.framework.height;
        int[][] openBounds = fold.bounds(vm.framework.profile, openW, openH);
        check(openBounds != null && openBounds.length == (device.equals("galaxy-z-trifold") ? 2 : 1),
            device + " open bounds");
        expect(180f, fold.angle());
        expect("ok", fold.command(vm, "half"));
        expect(90f, fold.angle());
        expect(1, fold.nativeCall(vm, "halfOpened()Z", new Object[0]));
        expect("ok", fold.command(vm, "angle 120"));
        expect(120f, fold.angle());
        expect(ArtFold.State.HALF, fold.state());
        expect("ok", fold.command(vm, "closed"));
        check(fold.closed(), device + " closed");
        check(fold.bounds(vm.framework.profile, vm.framework.width, vm.framework.height) == null,
            device + " closed has no fold");
        check(vm.framework.width != openW || vm.framework.height != openH, device + " cover display resized");
        expect("ok", fold.command(vm, "toggle"));
        expect(openW, vm.framework.width);
        expect(openH, vm.framework.height);
        expect(2, fold.nativeCall(vm, "vendorApiLevel()I", new Object[0]));
        int[] extBounds = (int[]) fold.nativeCall(vm, "bounds(II)[I", new Object[] {openW, openH});
        check(extBounds != null && extBounds.length == openBounds.length * 4, device + " extension bounds");
      }
    }
    Vm phone = new Vm(List.of(), "fixture");
    try (Database db = phone.framework.database; GuestThreads threads = phone.threads) {
      String reply = ArtFold.of(phone).command(phone, "half");
      check(reply.startsWith("error:"), "phone must reject fold: " + reply);
    }
    expect(ArtFold.State.CLOSED, ArtFold.parseLaunch("closed"));
    expect(ArtFold.State.HALF, ArtFold.parseLaunch("half"));
    try {
      ArtFold.parseLaunch("sideways");
      throw new AssertionError("accepted bad --fold");
    } catch (IllegalArgumentException expected) {}
  }

  private static void testSystemBars() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      ArtSystemBars bars = ArtSystemBars.of(vm);
      bars.configure(null, null, false);
      expect(48, bars.statusPx(vm.framework));
      expect(48, bars.navPx(vm.framework));
      expect("2\n", shell(vm, "settings get secure navigation_mode"));

      bars.configure(false, "buttons", false);
      expect(0, bars.statusPx(vm.framework));
      expect(96, bars.navPx(vm.framework));
      expect("0\n", shell(vm, "settings get secure navigation_mode"));

      String reply = bars.command(vm, "status on nav gesture");
      check(reply.contains("status on") && reply.contains("nav gesture"), reply);
      expect(48, bars.statusPx(vm.framework));
      expect(48, bars.navPx(vm.framework));
      expect("2\n", shell(vm, "settings get secure navigation_mode"));

      bars.configure(null, null, true); // test-run default: no preset bars
      expect(0, bars.statusPx(vm.framework));
      expect(0, bars.navPx(vm.framework));
    }
    try {
      ArtSystemBars.parseStatus("maybe");
      throw new AssertionError("accepted bad --status-bar");
    } catch (IllegalArgumentException expected) {}
    try {
      ArtSystemBars.parseNav("maybe");
      throw new AssertionError("accepted bad --nav-bar");
    } catch (IllegalArgumentException expected) {}
  }

  private static void testProps() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      new DeviceIdentity(List.of(), List.of("MODEL=OverrideModel"), null, null, new Camera.Options("off", null),
          List.of("debug.apksim.flag=enabled", "ro.product.model=PropModel", "ro.product.brand=PropBrand")).initialize(vm);
      expect("enabled", vm.callStatic(PROPS, "get", "(" + TEXT + ")" + TEXT, "debug.apksim.flag"));
      expect("enabled\n", shell(vm, "getprop debug.apksim.flag"));
      // --build wins over --prop for mapped Build fields; unoverridden mapped fields come from --prop.
      expect("OverrideModel", vm.callField("Landroid/os/Build;", "MODEL", TEXT));
      expect("PropBrand", vm.callField("Landroid/os/Build;", "BRAND", TEXT));
      // setprop updates mutable properties and refuses overwriting ro. properties.
      shell(vm, "setprop debug.apksim.flag updated");
      expect("updated", vm.callStatic(PROPS, "get", "(" + TEXT + ")" + TEXT, "debug.apksim.flag"));
      try {
        shell(vm, "setprop ro.product.brand Changed");
        throw new AssertionError("setprop overwrote ro. property");
      } catch (IOException expected) {
        check(expected.getMessage().contains("ro."), expected.getMessage());
      }
    }
  }

  private static void testSysfs() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      ArtSysfs sysfs = ArtSysfs.of(vm);
      sysfs.seed(List.of("/sys/class/power_supply/battery/temp=310"));
      expect("310\n", new String(vm.storage.contents("/sys/class/power_supply/battery/temp").readAllBytes(), StandardCharsets.UTF_8));
      expect("310", sysfs.command("/sys/class/power_supply/battery/temp"));
      expect("ok", sysfs.command("/sys/class/power_supply/battery/temp 425"));
      expect("425\n", new String(vm.storage.contents("/sys/class/power_supply/battery/temp").readAllBytes(), StandardCharsets.UTF_8));
      check(ArtProc.isDir(vm, "/sys/class/power_supply/battery"), "sysfs parent dir");
      expect("ok", sysfs.command("clear /sys/class/power_supply/battery/temp"));
      check(sysfs.command("/sys/class/power_supply/battery/temp").startsWith("error:"), "cleared entry");
      check(sysfs.command("/etc/passwd 1").startsWith("error:"), "non-/sys path rejected");
      check(sysfs.command("/sys/../etc/passwd 1").startsWith("error:"), "traversal rejected");
      sysfs.seed(List.of("/sys/class/leds/./red:status/brightness=7"));
      expect("7\n", new String(vm.storage.read("/sys/class/leds/red:status/brightness"), StandardCharsets.UTF_8));
      expect("ok", sysfs.command("/sys/devices/a\\b 1"));
      expect("1\n", new String(vm.storage.read("/sys/devices/a\\b"), StandardCharsets.UTF_8));
      check(sysfs.command("/sys/devices/a/b").startsWith("error:"), "backslash is part of the name");
      check(sysfs.command("/sys/" + "a".repeat(GuestFiles.MAX_PATH) + " 1").startsWith("error:"), "overlong path");
    }
  }

  private static void testSkins() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      ArtSkin skin = ArtSkin.of(vm);
      skin.launch(vm.framework, "pixel-10-pro-fold", false, null);
      expect("pixel-10-pro-fold", skin.name());
      expect("pixel-10-pro-fold", vm.framework.profile.name());
      expect("foldable", vm.framework.profile.kind());
      ArtSkin.Layout openLayout = skin.layout(vm.framework);
      check(openLayout != null && openLayout.outerW() > vm.framework.width && openLayout.outerH() > vm.framework.height, "open skin layout");
      check(openLayout.cornerRadius() > 0 && openLayout.cutout() != null, "open skin cutout and corners");
      check(ArtSkin.cutoutTop(vm.framework) > 0, "open skin cutout top");

      // Display and WindowInsets expose DisplayCutout and RoundedCorner.
      Obj display = vm.framework.context.instance(Configs.DISPLAY);
      Obj cutout = (Obj) Configs.call(vm, Configs.DISPLAY, "getCutout()Landroid/view/DisplayCutout;", display, new Object[0]);
      check(cutout != null, "Display.getCutout()");
      int safeTop = (int) WindowEdges.invoke(vm, WindowEdges.CUTOUT, cutout, "getSafeInsetTop()I", new Object[0], false);
      check(safeTop > 0, "DisplayCutout.getSafeInsetTop()");
      Obj corner = (Obj) Configs.call(vm, Configs.DISPLAY, "getRoundedCorner(I)Landroid/view/RoundedCorner;", display, new Object[] {0});
      check(corner != null && (int) WindowEdges.invoke(vm, WindowEdges.CORNER, corner, "getRadius()I", new Object[0], false) > 0,
          "Display.getRoundedCorner(0)");

      // Composite produces the full outer frame image.
      BufferedImage screen = new BufferedImage(vm.framework.width, vm.framework.height, BufferedImage.TYPE_INT_ARGB);
      BufferedImage framed = skin.composite(vm.framework, screen);
      check(framed != null && framed.getWidth() == openLayout.outerW() && framed.getHeight() == openLayout.outerH(), "composited skin frame");

      // Closing the foldable switches skin to cover frame.
      expect("ok", ArtFold.of(vm).command(vm, "closed"));
      ArtSkin.Layout coverLayout = skin.layout(vm.framework);
      check(coverLayout != null && coverLayout.screenW() == vm.framework.width && coverLayout.outerW() != openLayout.outerW(),
          "cover skin layout");

      // skin off removes cutout and corners.
      expect("ok", skin.command(vm.framework, "off"));
      expect("off", skin.command(vm.framework, ""));
      expect(null, Configs.call(vm, Configs.DISPLAY, "getCutout()Landroid/view/DisplayCutout;", display, new Object[0]));
      check(skin.command(vm.framework, "no-such-skin").startsWith("error:"), "unknown skin error");
    }
  }

  private static void testWindowAndDeviceProfile() throws Exception {
    for (String mode : List.of("canvas", "front", "nofocus", "background", "minimized", "hidden")) {
      expect(mode, Display.Options.validateMode(mode));
    }
    try {
      Display.Options.validateMode("fullscreen");
      throw new AssertionError("accepted bad --window mode");
    } catch (IllegalArgumentException expected) {}

    Path tmp = Files.createTempDirectory("art-profile-test");
    try {
      Path fakeApk = tmp.resolve("dummy.apk");
      Files.write(fakeApk, new byte[] {0});
      Path jsonProfile = tmp.resolve("dev.json");
      Files.writeString(jsonProfile, """
          {
            "size": [1080, 2400],
            "density": 420,
            "kind": "phone",
            "locale": "fr-FR",
            "timezone": "UTC",
            "fontScale": 1.25,
            "night": true,
            "refreshRate": 90,
            "sensors": {"light": 300},
            "location": [37.422, -122.084],
            "build": {"MODEL": "ProfilePhone"},
            "features": {"android.hardware.nfc": true, "android.hardware.wifi": false},
            "settings": {"global:test_k": "v1"},
            "permissions": "grant"
          }
          """);
      List<String> expanded = ArtDeviceProfile.expand(jsonProfile, false);
      check(expanded.contains("--device") && expanded.contains("1080x2400px@420dpi"), "json size+density: " + expanded);
      check(expanded.contains("--device-kind") && expanded.contains("phone"), "json kind");
      check(expanded.contains("--appearance") && expanded.contains("dark"), "json night");
      check(expanded.contains("--max-fps") && expanded.contains("90"), "json refreshRate");
      check(expanded.contains("android.hardware.wifi=false"), "json features");
      List<String> skipped = ArtDeviceProfile.expand(jsonProfile, true);
      check(!skipped.contains("--device") && !skipped.contains("--device-kind"), "skipDevice");

      Path propProfile = tmp.resolve("dev.properties");
      Files.writeString(propProfile, "display.size=800x1280\ndisplay.density=320\nbuild.MODEL=PropTab\nfeature.android.hardware.nfc=true\nsetting.global:k=v\n");
      List<String> propArgs = ArtDeviceProfile.expand(propProfile, false);
      check(propArgs.contains("800x1280px@320dpi") && propArgs.contains("MODEL=PropTab"), "properties profile: " + propArgs);

      // Full Main.parse acceptance of all Stream 3 CLI flags.
      Main m = new Main();
      m.parse(new String[] {
          "--headless", "--device-profile", jsonProfile.toString(),
          "--window", "background", "--window-x", "120", "--float-on-top",
          "--device-kind", "watch", "--fold", "closed",
          "--status-bar", "off", "--nav-bar", "buttons",
          "--prop", "debug.k=v", "--sysfs", "/sys/test/a=1",
          "--skin", "galaxy-s25", fakeApk.toString()
      });

      try {
        new Main().parse(new String[] {"--window-x", "notanumber", fakeApk.toString()});
        throw new AssertionError("accepted non-integer --window-x");
      } catch (IllegalArgumentException expected) {}
      try {
        new Main().parse(new String[] {"--device-kind", "toaster", fakeApk.toString()});
        throw new AssertionError("accepted bad --device-kind");
      } catch (IllegalArgumentException expected) {}
    } finally {
      try (var st = Files.walk(tmp)) {
        for (Path p : st.sorted(Comparator.reverseOrder()).toList()) Files.deleteIfExists(p);
      }
    }
  }

  private static void testPinchTouchModeAndAmbient() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.framework.launch("Landroid/app/Activity;");
      vm.framework.tick();
      // Pinch command validation & execution.
      expect("ok", vm.framework.command("pinch 400 800 100 300 48"));
      check(vm.framework.command("pinch 400 800 0 300").startsWith("error:"), "zero span rejected");
      check(vm.framework.command("pinch 400 800").startsWith("error:"), "short pinch rejected");

      // Touchmode control command.
      check(vm.framework.command("touchmode").startsWith("touch mode on"), "initial touch mode");
      expect("ok", vm.framework.command("touchmode off"));
      check(vm.framework.command("touchmode").startsWith("touch mode off"), "touch mode off");
      expect("ok", vm.framework.command("touchmode on"));
      check(vm.framework.command("touchmode").startsWith("touch mode on"), "touch mode on");

      // Ambient control command.
      expect("ambient off", vm.framework.command("ambient"));
      check(vm.framework.command("ambient on burnin").startsWith("ok"), "ambient on burnin");
      expect("ambient on burnin", vm.framework.command("ambient"));
      check(vm.framework.command("ambient on lowbit").startsWith("error:"), "flag change while ambient rejected");
      check(vm.framework.command("ambient off").startsWith("ok"), "ambient off");
      expect("ambient off", vm.framework.command("ambient"));
    }
  }

  public static void main(String[] args) throws Exception {
    testFoldables();
    testSystemBars();
    testProps();
    testSysfs();
    testSkins();
    testWindowAndDeviceProfile();
    testPinchTouchModeAndAmbient();
    System.out.println("WindowChromeParityTest passed");
  }
}
