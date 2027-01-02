package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Objects;
import java.util.Set;

/** Disabled sandbox, app-owned interfaces, preference subscriptions and executor delivery. */
public final class SdkSandboxTest {
  private static final String REQUEST = "(Ljava/lang/String;Landroid/os/Bundle;Ljava/util/concurrent/Executor;Landroid/os/OutcomeReceiver;)V";
  private static final String EXTRA = "android.app.sdksandbox.extra.";

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static Object manager(Vm vm) {
    Obj app = vm.allocate(Contexts.TYPE);
    var type = new Vm.Type(SdkSandbox.MANAGER);
    expect("sdk_sandbox", vm.call(app, "getSystemServiceName", "(Ljava/lang/Class;)Ljava/lang/String;", type));
    Object manager = vm.call(app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "sdk_sandbox");
    expect(manager, vm.call(app, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", type));
    return manager;
  }

  private static void invalid(Runnable action) {
    try { action.run(); throw new AssertionError("expected invalid argument"); }
    catch (Vm.Thrown t) { if (!(t.value instanceof IllegalArgumentException)) throw t; }
  }

  private static void empty(Vm vm) {
    Object manager = manager(vm);
    expect(List.of(), vm.call(manager, "getSandboxedSdks", "()Ljava/util/List;"));
    expect(List.of(), vm.call(manager, "getAppOwnedSdkSandboxInterfaces", "()Ljava/util/List;"));
    expect(Set.of(), vm.call(manager, "getSyncedSharedPreferencesKeys", "()Ljava/util/Set;"));
  }

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    empty(vm);
    Object manager = manager(vm);
    expect(0, vm.callStatic(SdkSandbox.MANAGER, "getSdkSandboxState", "()I"));
    Obj binder = vm.construct("Landroid/os/Binder;");
    Obj owned = vm.construct(SdkSandbox.OWNED, "(Ljava/lang/String;JLandroid/os/IBinder;)V", "app", 1L << 34, binder);
    expect("app", vm.call(owned, "getName", "()Ljava/lang/String;"));
    expect(1L << 34, vm.call(owned, "getVersion", "()J"));
    expect(binder, vm.call(owned, "getInterface", "()Landroid/os/IBinder;"));
    vm.call(manager, "registerAppOwnedSdkSandboxInterface", "(" + SdkSandbox.OWNED + ")V", owned);
    Object interfaces = vm.call(manager, "getAppOwnedSdkSandboxInterfaces", "()Ljava/util/List;");
    vm.call(manager, "addSyncedSharedPreferencesKeys", "(Ljava/util/Set;)V", Set.of("mode"));
    invalid(() -> vm.call(manager, "addSyncedSharedPreferencesKeys", "(Ljava/util/Set;)V",
        new LinkedHashSet<>(Arrays.asList("extra", null))));
    Object keys = vm.call(manager, "getSyncedSharedPreferencesKeys", "()Ljava/util/Set;");
    empty(new Vm(List.of(), "fixture"));
    vm.call(manager, "removeSyncedSharedPreferencesKeys", "(Ljava/util/Set;)V", Set.of("mode"));
    vm.call(manager, "unregisterAppOwnedSdkSandboxInterface", "(Ljava/lang/String;)V", "app");
    empty(vm);
    expect(List.of(owned), interfaces);
    expect(Set.of("mode"), keys);

    var errors = new ArrayList<Object>();
    Obj receiver = new Obj("Landroid/os/OutcomeReceiver;");
    receiver.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onError(Ljava/lang/Throwable;)V"); }
      public Object call(Vm guest, String key, Object[] words) { errors.add(words[1]); return null; }
    };
    Object executor = vm.framework.loopers.mainExecutor();
    Obj params = vm.construct(Extras.BUNDLE);
    vm.call(manager, "loadSdk", REQUEST, "demo", params, executor, receiver);
    invalid(() -> vm.call(manager, "requestSurfacePackage", REQUEST, "demo", params, executor, receiver));
    for (String key : List.of("WIDTH_IN_PIXELS", "HEIGHT_IN_PIXELS", "DISPLAY_ID"))
      vm.call(params, "putInt", "(Ljava/lang/String;I)V", EXTRA + key, key.equals("DISPLAY_ID") ? 0 : 10);
    vm.call(params, "putString", "(Ljava/lang/String;Ljava/lang/String;)V", EXTRA + "HOST_TOKEN", "invalid");
    invalid(() -> vm.call(manager, "requestSurfacePackage", REQUEST, "demo", params, executor, receiver));
    vm.call(params, "putBinder", "(Ljava/lang/String;Landroid/os/IBinder;)V", EXTRA + "HOST_TOKEN", binder);
    vm.call(manager, "requestSurfacePackage", REQUEST, "demo", params, executor, receiver);
    expect(List.of(), errors);
    while (vm.framework.loopers.dispatchNanos(vm.framework.nowNanos(), false)) { /* drain callbacks */ }
    expect(2, errors.size());
    expect(103, vm.call(errors.get(0), "getLoadSdkErrorCode", "()I"));
    expect("SDK sandbox is disabled", vm.call(errors.get(0), "getMessage", "()Ljava/lang/String;"));
    expect(1, vm.call(vm.call(errors.get(0), "getExtraInformation", "()Landroid/os/Bundle;"), "isEmpty", "()Z"));
    expect(701, vm.call(errors.get(1), "getRequestSurfacePackageErrorCode", "()I"));
    expect("SDK is not loaded", vm.call(errors.get(1), "getMessage", "()Ljava/lang/String;"));
    empty(vm);
    var cause = new IllegalStateException("fixture");
    Obj error = vm.construct(SdkSandbox.LOAD_ERROR, "(Ljava/lang/Throwable;Landroid/os/Bundle;)V", cause, params);
    expect(102, vm.call(error, "getLoadSdkErrorCode", "()I"));
    expect("fixture", vm.call(error, "getMessage", "()Ljava/lang/String;"));
    expect(params, vm.call(error, "getExtraInformation", "()Landroid/os/Bundle;"));
    System.out.println("SDK sandbox checks passed");
  }
}
