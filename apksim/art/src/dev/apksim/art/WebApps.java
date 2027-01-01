package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** The web app setting can be queried, but no web app installer is bound on the guest. */
final class WebApps {
  private static final String BASE = "Landroid/content/pm/webapp/WebApp";
  static final String TYPE = BASE + "Manager;", INSTALL = BASE + "InstallRequest;",
      BUILDER = BASE + "InstallRequest$Builder;", QUERY = BASE + "QueryRequest;";
  private static final String S = "Ljava/lang/String;", TITLE = "Ljava/lang/CharSequence;",
      EXECUTOR = "Ljava/util/concurrent/Executor;";
  private static final int INTERNAL_ERROR = 2; // both request types use this on bind failure

  private WebApps() {}

  private static Object required(Object value) {
    if (value == null) throw new Vm.Thrown(new NullPointerException());
    return value;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] args) {
    return switch (owner + "." + method) {
      case TYPE + ".isAvailable()Z" -> {
        Object enabled = DeviceSettings.call(vm, DeviceSettings.OWNER + "$Global;",
            "getInt(Landroid/content/ContentResolver;" + S + "I)I", new Object[]{null, "enable_webapp_minter", 0});
        yield (int) enabled == 1 ? 1 : 0;
      }
      case BUILDER + ".<init>(" + TITLE + S + ")V" -> {
        Beans.set(self, "title", required(args[0]));
        Beans.set(self, "manifestUrl", required(args[1]));
        yield null;
      }
      case BUILDER + ".build()" + INSTALL -> Beans.copy(vm, self, INSTALL);
      case INSTALL + ".getTitle()" + TITLE -> Beans.value(self, "title", TITLE);
      case INSTALL + ".getManifestUrl()" + S -> Beans.value(self, "manifestUrl", S);
      case QUERY + ".<init>(" + S + ")V" -> {
        Beans.set(self, "packageName", required(args[0]));
        yield null;
      }
      case QUERY + ".getPackageName()" + S -> Beans.value(self, "packageName", S);
      case TYPE + ".install(" + INSTALL + EXECUTOR + "Ljava/util/function/ObjIntConsumer;)V",
           TYPE + ".query(" + QUERY + EXECUTOR + "Ljava/util/function/IntConsumer;)V" -> {
        required(args[0]);
        Object executor = required(args[1]), callback = required(args[2]);
        // Like a failed bind, report asynchronously through the caller's executor. Never
        // fetch a manifest or claim to have queried or installed a host package.
        vm.framework.loopers.postMain(() -> Tasks.execute(vm, executor, () -> {
          if (method.startsWith("install(")) vm.call(callback, "accept", "(Ljava/lang/Object;I)V", null, INTERNAL_ERROR);
          else vm.call(callback, "accept", "(I)V", INTERNAL_ERROR);
        }));
        yield null;
      }
      default -> Platform.MISSING;
    };
  }
}
