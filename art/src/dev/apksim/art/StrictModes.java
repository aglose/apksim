package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** StrictMode's incorrect-context check. Host file and network operations do not trigger penalties. */
final class StrictModes {
  private static final String OWNER = "Landroid/os/StrictMode$";

  private StrictModes() {}

  // A builder can change again without affecting the policy already in force.
  private record Policy(boolean check, boolean death, Object executor, Object listener) {}
  private static final Policy LAX = new Policy(false, false, null, null);

  static void context(Vm vm, Obj context, boolean requireUi, String api) {
    Obj installed = vm.framework.context.vmPolicy;
    if (installed == null || !(installed.data instanceof Policy p) || !p.check) return;
    if (requireUi ? Contexts.ui(context) : Contexts.configured(context)) return;
    Vm.Thrown violation = Platform.error(vm, "Landroid/os/strictmode/IncorrectContextUseViolation;",
        api + " requires " + (requireUi ? "a UI" : "a configuration") + " context");
    if (p.death) throw violation;
    if (p.listener != null) Tasks.execute(vm, p.executor,
        () -> vm.call(p.listener, "onVmViolation", "(Landroid/os/strictmode/Violation;)V", violation.value));
    else System.err.println("[apksim] StrictMode: " + violation.getMessage());
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] args) {
    if (!owner.startsWith(OWNER) || !owner.endsWith("Policy$Builder;")) return Platform.MISSING;
    String policy = owner.substring(0, owner.indexOf("$Builder")) + ";", name = method.substring(0, method.indexOf('('));
    if (name.equals("<init>")) {
      self.data = args.length == 1 && args[0] instanceof Obj base && base.data instanceof Policy p ? p : LAX;
      return null;
    }
    if (method.equals("build()" + policy)) {
      Obj made = vm.allocate(policy);
      made.data = self.data;
      return made;
    }
    if (policy.equals(OWNER + "VmPolicy;") && self.data instanceof Policy p) {
      self.data = switch (name) {
        case "detectIncorrectContextUse" -> new Policy(true, p.death, p.executor, p.listener);
        case "detectAll" -> new Policy(p.check || vm.framework.targetSdk() >= 30, p.death, p.executor, p.listener);
        case "penaltyDeath" -> new Policy(p.check, true, p.executor, p.listener);
        case "penaltyListener" -> new Policy(p.check, p.death, args[0], args[1]);
        default -> p;
      };
    }
    boolean option = name.startsWith("detect") || name.startsWith("permit") || name.startsWith("penalty") || name.equals("setClassInstanceLimit");
    return option && method.endsWith(")" + owner) ? self : Platform.MISSING;
  }
}
