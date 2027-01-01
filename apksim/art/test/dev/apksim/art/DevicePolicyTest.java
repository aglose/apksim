package dev.apksim.art;

import java.nio.file.Path;
import java.util.List;
import java.util.Map;

/** Permissions change independently, including on a cached DevicePolicyManager. */
public final class DevicePolicyTest {
  private static final String PASSWORD = "android.permission.REQUEST_PASSWORD_COMPLEXITY";
  private static final String STREAMING = "android.permission.READ_NEARBY_STREAMING_POLICY";

  private static void denied(Vm vm, Runnable query) {
    try { query.run(); throw new AssertionError("expected SecurityException"); }
    catch (Vm.Thrown t) { if (!vm.isInstance(t.value, "Ljava/lang/SecurityException;")) throw t; }
  }

  private static Object manager(Vm vm) {
    return vm.call(vm.allocate(Contexts.TYPE), "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "device_policy");
  }

  private static void check(Vm vm, Object manager, boolean password, boolean streaming) {
    for (String name : List.of("getPasswordComplexity", "getNearbyAppStreamingPolicy", "getNearbyNotificationStreamingPolicy")) {
      if (name.equals("getPasswordComplexity") ? password : streaming) {
        if (!Integer.valueOf(0).equals(vm.call(manager, name, "()I"))) throw new AssertionError(name);
      } else denied(vm, () -> vm.call(manager, name, "()I"));
    }
    denied(vm, () -> vm.call(manager, "getRequiredPasswordComplexity", "()I"));
    denied(vm, () -> vm.call(manager, "setRequiredPasswordComplexity", "(I)V", 0));
    denied(vm, () -> vm.call(manager, "setNearbyAppStreamingPolicy", "(I)V", 1));
    denied(vm, () -> vm.call(manager, "setNearbyNotificationStreamingPolicy", "(I)V", 1));
    denied(vm, () -> vm.call(manager, "setUsbDataSignalingEnabled", "(Z)V", 0));
    denied(vm, () -> vm.call(manager, "setCameraDisabled", "(" + Component.TYPE + "Z)V", null, 1));
    denied(vm, () -> vm.call(manager, "setScreenCaptureDisabled", "(" + Component.TYPE + "Z)V", null, 1));
    denied(vm, () -> vm.call(manager, "setStatusBarDisabled", "(" + Component.TYPE + "Z)Z", null, 1));
    denied(vm, () -> vm.call(manager, "setMaximumTimeToLock", "(" + Component.TYPE + "J)V", null, 5000L));
    denied(vm, () -> vm.call(manager, "lockNow", "()V"));
    denied(vm, () -> vm.call(manager, "lockNow", "(I)V", 0));
    if (!Integer.valueOf(0).equals(vm.call(manager, "getCameraDisabled", "(" + Component.TYPE + ")Z", (Object) null)))
      throw new AssertionError("a denied camera policy took effect");
    if (vm.call(manager, "getActiveAdmins", "()Ljava/util/List;") != null) throw new AssertionError("unexpected admin");
  }

  public static void main(String[] args) throws Exception {
    var dir = Path.of("testapks/manifest-fixture");
    var target = Apk.read(dir.resolve("manifest-fixture.apk"));
    Vm vm = new Vm(target.files(), target.manifest().packageName());
    vm.networkAllowed = vm.network = false;
    vm.framework.manifest = target.manifest();
    Object manager = manager(vm);
    check(vm, manager, false, false);
    var test = dir.resolve("manifest-fixture-test.apk");
    vm.instrumentation = new InstrumentationApi(vm, test, "en-US", Apk.read(test).manifest(), Map.of());
    Permissions permissions = vm.framework.context.permissions;
    permissions.automate(PASSWORD, true);
    check(vm, manager, true, false);
    permissions.automate(STREAMING, true);
    check(vm, manager, true, true);
    permissions.automate(PASSWORD, false);
    check(vm, manager, false, true);
    permissions.automate(STREAMING, false);
    check(vm, manager, false, false);

    // A regular launch receives these normal permissions at install time.
    for (String name : List.of(PASSWORD, STREAMING)) target.manifest().startTag("uses-permission", Map.of("android:name", name));
    Vm app = new Vm(target.files(), target.manifest().packageName());
    app.networkAllowed = app.network = false;
    app.framework.manifest = target.manifest();
    check(app, manager(app), true, true);
    System.out.println("DevicePolicyTest: passed");
  }
}
