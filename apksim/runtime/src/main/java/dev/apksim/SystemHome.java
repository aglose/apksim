package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ResolveInfo;
import android.graphics.drawable.GradientDrawable;
import android.util.TypedValue;
import android.view.ContextThemeWrapper;
import android.view.Gravity;
import android.widget.TextView;
import java.util.List;

/**
 * What the device shows when no app is in front ({@code --launcher}): a watch's own screens ({@link WearHome}) or a
 * phone's home screen ({@link PhoneHome}). Nothing of either is loaded without the option, or before the app is left.
 *
 * <p>It is a window, not an activity: the app's activities are stopped below it, as they are for `home` without the
 * option, and the app's lifecycle callbacks see nothing of it. Host draws it and sends it input as it does any window, so
 * `tap`, `nodes`, `shot` and `settle` work on it.
 */
abstract class SystemHome {
  final Application app;
  final Context context;

  SystemHome(Application app) {
    this.app = app;
    // Not the app's theme. The package is what the home screen's window has without the option (ShadowSimUiAutomation).
    context = new ContextThemeWrapper(app, android.R.style.Theme_DeviceDefault) {
      @Override
      public String getPackageName() {
        return "com.android.launcher3";
      }

      @Override
      public String getOpPackageName() {
        return getPackageName();
      }
    };
  }

  /** The screen shown. */
  abstract String screen();

  /** Where Home leads. */
  abstract String first();

  /** Shows one of its screens, drawn anew also when it is there already. */
  abstract void show(String which);

  /** The app is in front again. */
  abstract void leave();

  /** A few times a second. */
  void tick() {}

  /** Home, on one of its screens. */
  void home() {
    if (!screen().equals(first())) show(first());
  }

  // The app's entries in a launcher

  /** The app's launcher activities. */
  static List<ResolveInfo> launchable(Application app) {
    return app.getPackageManager().queryIntentActivities(
        new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(app.getPackageName()), 0);
  }

  static ComponentName name(ResolveInfo r) {
    return new ComponentName(r.activityInfo.packageName, r.activityInfo.name);
  }

  /** What a tap on an entry starts. */
  static Intent intent(ComponentName name) {
    return new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        .setComponent(name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
  }

  /** {@code launcher list}: the entries, numbered as {@link #find} takes them. */
  static String listed(Application app) {
    StringBuilder out = new StringBuilder();
    int i = 0;
    for (ResolveInfo r : launchable(app)) {
      out.append(out.isEmpty() ? "" : " ; ").append(++i).append(": ").append(name(r).flattenToShortString())
          .append(" \"").append(r.loadLabel(app.getPackageManager())).append('"');
    }
    return out.isEmpty() ? "none" : out.toString();
  }

  /** What a tap on an entry starts, by its number, its component as {@code --activity} takes one, or its label; null: there is no such entry. */
  static Intent find(Application app, String which) {
    String pkg = app.getPackageName();
    String cls = which.startsWith(pkg + "/") ? which.substring(pkg.length() + 1) : which;
    if (cls.startsWith(".")) cls = pkg + cls;
    int i = 0, simple = 0;
    ComponentName named = null, labelled = null;
    for (ResolveInfo r : launchable(app)) {
      if (which.equals(String.valueOf(++i)) || r.activityInfo.name.equals(cls)) return intent(name(r));
      if (r.activityInfo.name.endsWith("." + cls) && simple++ == 0) named = name(r);
      if (labelled == null && which.equalsIgnoreCase(r.loadLabel(app.getPackageManager()).toString())) labelled = name(r);
    }
    if (simple == 1) return intent(named);
    return labelled == null ? null : intent(labelled);
  }

  // Drawing

  static GradientDrawable round(int color, float radius) {
    GradientDrawable d = new GradientDrawable();
    d.setColor(color);
    d.setCornerRadius(radius);
    return d;
  }

  static void text(TextView v, int sp, int color) {
    v.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
    v.setTextColor(color);
    v.setGravity(Gravity.CENTER);
  }

  int dp(int n) {
    return Math.round(n * app.getResources().getDisplayMetrics().density);
  }
}
