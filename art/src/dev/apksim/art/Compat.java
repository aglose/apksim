package dev.apksim.art;

import dev.apksim.CompatTable;

/**
 * android.app.compat.CompatChanges and android.compat.Compatibility: answers target-gated platform
 * compat changes from the shared CompatTable without relying on host Android classes.
 */
final class Compat {
  static final String CHANGES = "Landroid/app/compat/CompatChanges;";
  static final String COMPAT = "Landroid/compat/Compatibility;";
  private static final String USER = "Landroid/os/UserHandle;";

  private Compat() {}

  static Object call(Vm vm, String method, Object[] a) {
    int target = vm.framework.targetSdk();
    String pkg = vm.framework.context.pkg;
    if (!pkg.equals(CompatTable.packageName()) || target != CompatTable.targetSdk()) {
      CompatTable.configure(pkg, target);
    }
    return switch (method) {
      case "isChangeEnabled(J)Z" -> decide((long) a[0], target);
      case "isChangeEnabled(JLjava/lang/String;" + USER + ")Z" -> {
        long id = (long) a[0];
        String name = (String) a[1];
        if (pkg.equals(name)) yield decide(id, target);
        yield CompatTable.answerNotInstalled(id) != CompatTable.OFF ? 1 : 0;
      }
      case "isChangeEnabled(JI)Z" -> {
        long id = (long) a[0];
        int uid = (int) a[1];
        if (uid == Processes.uid(vm)) yield decide(id, target);
        yield CompatTable.answerNotInstalled(id) != CompatTable.OFF ? 1 : 0;
      }
      default -> Platform.MISSING;
    };
  }

  private static int decide(long id, int target) {
    int answer = CompatTable.answer(id, target, true);
    return answer == CompatTable.OFF ? 0 : 1;
  }
}
