package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Protected Audience managers on a phone without an ad auction or audience store. */
final class AdServices {
  private static final String ADS = "Landroid/adservices/adselection/", CUSTOM = "Landroid/adservices/customaudience/";
  static final String SELECTION = ADS + "AdSelectionManager;", TEST_SELECTION = ADS + "TestAdSelectionManager;",
      AUDIENCE = CUSTOM + "CustomAudienceManager;", TEST_AUDIENCE = CUSTOM + "TestCustomAudienceManager;";
  private static final String EXECUTOR = "Ljava/util/concurrent/Executor;";

  private AdServices() {}

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(SELECTION) || owner.equals(AUDIENCE)) {
      if (method.equals("get(" + Contexts.TYPE + ")" + owner)) {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("context"));
        return vm.call(a[0], "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", new Vm.Type(owner));
      }
      if (owner.equals(SELECTION) && method.equals("getTestAdSelectionManager()" + TEST_SELECTION))
        return vm.allocate(TEST_SELECTION);
      if (owner.equals(AUDIENCE) && method.equals("getTestCustomAudienceManager()" + TEST_AUDIENCE))
        return vm.allocate(TEST_AUDIENCE);
    }
    // Both managers and their test helpers take an optional request followed by an executor
    // and receiver. Even reset operations have no service to acknowledge them.
    if (self == null || !(method.endsWith(EXECUTOR + "Landroid/os/OutcomeReceiver;)V")
        || method.endsWith(EXECUTOR + "Landroid/adservices/common/AdServicesOutcomeReceiver;)V"))) return Platform.MISSING;
    for (Object arg : a) if (arg == null) throw new Vm.Thrown(new NullPointerException());
    Object receiver = a[a.length - 1];
    var error = new UnsupportedOperationException("Protected Audience is unavailable on this device");
    Tasks.execute(vm, a[a.length - 2], () -> vm.call(receiver, "onError", "(Ljava/lang/Throwable;)V", error));
    return null;
  }
}
