package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.Map;

/** The app side of a disabled SDK sandbox. No SDK runs or receives preference values. */
final class SdkSandbox {
  private static final String PREFIX = "Landroid/app/sdksandbox/";
  static final String MANAGER = PREFIX + "SdkSandboxManager;", OWNED = PREFIX + "AppOwnedSdkSandboxInterface;",
      LOAD_ERROR = PREFIX + "LoadSdkException;", SURFACE_ERROR = PREFIX + "RequestSurfacePackageException;";
  private static final String DEATH = PREFIX + "SdkSandboxManager$SdkSandboxProcessDeathCallback;";
  private static final String REQUEST = "(Ljava/lang/String;Landroid/os/Bundle;Ljava/util/concurrent/Executor;Landroid/os/OutcomeReceiver;)V";
  private static final String EXTRA = "android.app.sdksandbox.extra.";
  private final Map<String, Obj> interfaces = new LinkedHashMap<>();
  private final LinkedHashSet<String> keys = new LinkedHashSet<>();

  private record Owned(String name, long version, Object binder) {}

  private static Object required(Object value) {
    if (value == null) throw new Vm.Thrown(new NullPointerException());
    return value;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(OWNED)) return switch (method) {
      case "<init>(Ljava/lang/String;JLandroid/os/IBinder;)V" -> {
        self.data = new Owned((String) required(a[0]), (long) a[1], required(a[2]));
        yield null;
      }
      case "getName()Ljava/lang/String;" -> ((Owned) self.data).name;
      case "getVersion()J" -> ((Owned) self.data).version;
      case "getInterface()Landroid/os/IBinder;" -> ((Owned) self.data).binder;
      case "describeContents()I" -> 0;
      default -> Platform.MISSING;
    };
    if (!owner.equals(MANAGER)) return failure(vm, owner, method, self, a);
    SdkSandbox state = vm.state(SdkSandbox.class, ignored -> new SdkSandbox());
    switch (method) {
      case "getSdkSandboxState()I" -> { return 0; } // SDK_SANDBOX_STATE_DISABLED
      case "getSandboxedSdks()Ljava/util/List;" -> { return new ArrayList<>(); }
      case "getAppOwnedSdkSandboxInterfaces()Ljava/util/List;" -> {
        synchronized (state) { return new ArrayList<>(state.interfaces.values()); }
      }
      case "registerAppOwnedSdkSandboxInterface(" + OWNED + ")V" -> {
        Obj entry = (Obj) required(a[0]);
        synchronized (state) { state.interfaces.put(((Owned) entry.data).name, entry); }
      }
      case "unregisterAppOwnedSdkSandboxInterface(Ljava/lang/String;)V" -> {
        synchronized (state) { state.interfaces.remove(required(a[0])); }
      }
      case "getSyncedSharedPreferencesKeys()Ljava/util/Set;" -> {
        synchronized (state) { return new LinkedHashSet<>(state.keys); }
      }
      case "addSyncedSharedPreferencesKeys(Ljava/util/Set;)V", "removeSyncedSharedPreferencesKeys(Ljava/util/Set;)V" -> {
        var keys = new LinkedHashSet<String>();
        for (Object key : Beans.list(vm, required(a[0]))) {
          if (key == null) throw new Vm.Thrown(new IllegalArgumentException("keys cannot contain null"));
          keys.add((String) key);
        }
        synchronized (state) {
          if (method.startsWith("add")) state.keys.addAll(keys);
          else state.keys.removeAll(keys);
        }
      }
      case "loadSdk" + REQUEST, "requestSurfacePackage" + REQUEST -> {
        for (Object arg : a) required(arg);
        boolean load = method.startsWith("load");
        if (!load) validateSurface(vm, (Obj) a[1]);
        Obj error = vm.allocate(load ? LOAD_ERROR : SURFACE_ERROR);
        // LOAD_SDK_SDK_SANDBOX_DISABLED or REQUEST_SURFACE_PACKAGE_SDK_NOT_LOADED.
        initError(vm, error, load ? 103 : 701, load ? "SDK sandbox is disabled" : "SDK is not loaded", null, vm.construct(Extras.BUNDLE));
        Tasks.execute(vm, a[2], () -> vm.call(a[3], "onError", "(Ljava/lang/Throwable;)V", error));
      }
      // No SDK or sandbox process can exist, so there is nothing to unload or observe.
      case "unloadSdk(Ljava/lang/String;)V", "addSdkSandboxProcessDeathCallback(Ljava/util/concurrent/Executor;" + DEATH + ")V",
           "removeSdkSandboxProcessDeathCallback(" + DEATH + ")V" -> { for (Object arg : a) required(arg); }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static void validateSurface(Vm vm, Obj params) {
    Map<String, Object> values = Extras.values(params);
    for (String key : new String[]{"WIDTH_IN_PIXELS", "HEIGHT_IN_PIXELS", "DISPLAY_ID"}) {
      if (!(values.get(EXTRA + key) instanceof Integer n) || n < (key.equals("DISPLAY_ID") ? 0 : 1))
        throw new Vm.Thrown(new IllegalArgumentException("Invalid " + EXTRA + key));
    }
    if (!vm.isInstance(values.get(EXTRA + "HOST_TOKEN"), "Landroid/os/IBinder;"))
      throw new Vm.Thrown(new IllegalArgumentException("Missing host token"));
  }

  private static void initError(Vm vm, Obj error, int code, Object message, Object cause, Object extras) {
    Errors.call(vm, error.type, "<init>(Ljava/lang/String;Ljava/lang/Throwable;)V", error, new Object[]{message, cause});
    Beans.set(error, "code", code);
    Beans.set(error, "extras", extras);
  }

  private static Object failure(Vm vm, String owner, String method, Obj self, Object[] a) {
    return switch (method) {
      case "<init>(Ljava/lang/Throwable;Landroid/os/Bundle;)V" -> {
        Object message = vm.call(required(a[0]), "getMessage", "()Ljava/lang/String;");
        initError(vm, self, 102, message, a[0], a[1]); // LOAD_SDK_SDK_DEFINED_ERROR
        yield null;
      }
      case "<init>(ILjava/lang/String;)V", "<init>(ILjava/lang/String;Ljava/lang/Throwable;)V",
           "<init>(ILjava/lang/String;Ljava/lang/Throwable;Landroid/os/Bundle;)V" -> {
        initError(vm, self, (int) a[0], a[1], a.length > 2 ? a[2] : null, a.length > 3 ? a[3] : vm.construct(Extras.BUNDLE));
        yield null;
      }
      case "getLoadSdkErrorCode()I", "getRequestSurfacePackageErrorCode()I" -> Beans.value(self, "code", "I");
      case "getExtraInformation()Landroid/os/Bundle;", "getExtraErrorInformation()Landroid/os/Bundle;" -> Beans.value(self, "extras", Extras.BUNDLE);
      case "describeContents()I" -> owner.equals(LOAD_ERROR) ? 0 : Platform.MISSING;
      default -> Platform.MISSING;
    };
  }
}
