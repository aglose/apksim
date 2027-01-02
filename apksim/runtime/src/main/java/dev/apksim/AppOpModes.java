package dev.apksim;

import android.app.AppOpsManager;
import android.app.Application;
import java.util.List;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * The mode somebody set for one of the app's own app ops. Robolectric answers MODE_ALLOWED for an op nobody set, where a
 * device says MODE_DEFAULT and the service decides by the permission.
 */
final class AppOpModes {
  private AppOpModes() {}

  /** The mode set for [op] (an OPSTR_* name), or null if none was. */
  static Integer set(Application app, String op) {
    AppOpsManager ops = app.getSystemService(AppOpsManager.class);
    List<AppOpsManager.PackageOps> all = ReflectionHelpers.callInstanceMethod(AppOpsManager.class, ops, "getPackagesForOps",
        ClassParameter.from(String[].class, new String[] {op}));  // those with a mode set only
    if (all == null) return null;
    int uid = app.getApplicationInfo().uid;
    Integer forUid = null;
    for (AppOpsManager.PackageOps p : all) {
      if (p.getUid() != uid || p.getOps().isEmpty()) continue;
      int mode = p.getOps().get(0).getMode();
      if (app.getPackageName().equals(p.getPackageName())) return mode;
      if (p.getPackageName() == null) forUid = mode;
    }
    return forUid;
  }
}
