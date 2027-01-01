package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** Service lookup and failure delivery without auctions, audience data or network access. */
public final class AdServicesTest {
  private static void check(boolean ok) {
    if (!ok) throw new AssertionError();
  }

  private static Object manager(Vm vm, Object context, String name, String type) {
    var cls = new Vm.Type(type);
    check(name.equals(vm.call(context, "getSystemServiceName", "(Ljava/lang/Class;)Ljava/lang/String;", cls)));
    Object service = vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", name);
    check(vm.isInstance(service, type));
    check(service == vm.call(context, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", cls));
    check(service == vm.callStatic(type, "get", "(" + Contexts.TYPE + ")" + type, context));
    return service;
  }

  private static void unavailable(Vm vm, Object service, String operation, String request, String receiverType) {
    var errors = new ArrayList<Object>();
    Obj receiver = new Obj(receiverType);
    receiver.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onError(Ljava/lang/Throwable;)V"); }
      public Object call(Vm guest, String key, Object[] words) { errors.add(words[1]); return null; }
    };
    Object executor = vm.framework.loopers.mainExecutor();
    String descriptor = "(" + request + "Ljava/util/concurrent/Executor;" + receiverType + ")V";
    if (request.isEmpty()) vm.call(service, operation, descriptor, executor, receiver);
    else {
      try {
        vm.call(service, operation, descriptor, null, executor, receiver);
        throw new AssertionError("accepted null request");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof NullPointerException)) throw t;
      }
      vm.call(service, operation, descriptor, vm.allocate(request), executor, receiver);
    }
    check(errors.isEmpty());
    while (vm.framework.loopers.dispatchNanos(vm.framework.nowNanos(), false)) { /* deliver queued work */ }
    check(errors.size() == 1 && errors.get(0) instanceof UnsupportedOperationException);
  }

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    vm.networkAllowed = vm.network = false;
    vm.framework.launch(Framework.ACTIVITY);
    for (Object context : List.of(vm.framework.app, vm.framework.stack.element().activity)) {
      Object selection = manager(vm, context, "ad_selection_service", AdServices.SELECTION);
      Object audience = manager(vm, context, "custom_audience_service", AdServices.AUDIENCE);
      Object ads = vm.call(selection, "getTestAdSelectionManager", "()" + AdServices.TEST_SELECTION);
      Object custom = vm.call(audience, "getTestCustomAudienceManager", "()" + AdServices.TEST_AUDIENCE);
      check(vm.isInstance(ads, AdServices.TEST_SELECTION));
      check(vm.isInstance(custom, AdServices.TEST_AUDIENCE));
      String outcome = "Landroid/os/OutcomeReceiver;";
      unavailable(vm, selection, "selectAds", "Landroid/adservices/adselection/AdSelectionConfig;", outcome);
      unavailable(vm, audience, "joinCustomAudience", "Landroid/adservices/customaudience/JoinCustomAudienceRequest;", outcome);
      unavailable(vm, audience, "scheduleCustomAudienceUpdate",
          "Landroid/adservices/customaudience/ScheduleCustomAudienceUpdateRequest;", "Landroid/adservices/common/AdServicesOutcomeReceiver;");
      unavailable(vm, ads, "resetAllAdSelectionConfigRemoteOverrides", "", outcome);
      unavailable(vm, custom, "resetAllCustomAudienceOverrides", "", outcome);
    }
    System.out.println("Protected Audience manager checks passed");
  }
}
