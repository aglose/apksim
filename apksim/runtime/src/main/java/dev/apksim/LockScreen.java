package dev.apksim;

import android.app.Activity;
import android.app.KeyguardManager.KeyguardDismissCallback;
import android.content.pm.ActivityInfo;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.WindowManager;
import java.util.ArrayList;
import java.util.List;
import org.robolectric.android.controller.ActivityController;

/** Which activities a locked phone shows over its lock screen, as AOSP 16's KeyguardController and ActivityRecord have it. {@link DeviceControls} has its state. */
final class LockScreen {
  private LockScreen() {}

  /**
   * Those of STACK (top first) that are over the lock screen, none when it is in front. The top activity decides (KeyguardController.updateVisibility);
   * each below that the ones above let through is there only if it may be itself (checkKeyguardVisibility).
   */
  static List<Activity> over(Iterable<? extends ActivityController<?>> stack) {
    List<Activity> all = new ArrayList<>(), over = new ArrayList<>();
    for (ActivityController<?> c : stack) all.add(c.get());
    for (int i = 0; i < all.size(); i++) {
      Activity a = all.get(i);
      if (a.isFinishing() || a.isDestroyed()) continue;
      boolean may = shows(a) || asks(a, WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD) && !Biometrics.enrolled  // canShowWhileOccluded
          || shadow(a).inherits(info(a)) && i + 1 < all.size() && shows(all.get(i + 1));
      if (may) over.add(a);
      if (over.isEmpty() || !Host.seeThrough(a)) break;
    }
    return over;
  }

  private static boolean shows(Activity a) {
    return shadow(a).shows(info(a)) || asks(a, WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED);
  }

  /** Whether one of its windows, its dialogs' too, has this flag. */
  private static boolean asks(Activity a, int flag) {
    if (a.getWindow() != null && (a.getWindow().getAttributes().flags & flag) != 0) return true;
    for (View r : Host.rootViews()) {
      if (r.getLayoutParams() instanceof WindowManager.LayoutParams lp && lp.type < WindowManager.LayoutParams.FIRST_SUB_WINDOW
          && (lp.flags & flag) != 0 && TestActivities.activityOf(r) == a) return true;
    }
    return false;
  }

  private static TestActivities.ShadowSimActivity shadow(Activity a) {
    return org.robolectric.shadow.api.Shadow.extract(a);
  }

  private static ActivityInfo info(Activity a) {
    if (a instanceof AwayActivity) {  // it stands for the one its intent names
      try {
        return a.getPackageManager().getActivityInfo(a.getIntent().getComponent(), 0);
      } catch (android.content.pm.PackageManager.NameNotFoundException | NullPointerException e) {
        // Its own, which asks for nothing.
      }
    }
    return a.getActivityInfo();
  }

  /** KeyguardManager.requestDismissKeyguard. Any thread. */
  static void dismiss(Activity a, KeyguardDismissCallback callback) {
    new Handler(Looper.getMainLooper()).post(() -> {
      if (!Host.dismissLock(a, callback)) answer(a, callback, KeyguardDismissCallback::onDismissError);
    });
  }

  static void answer(Activity a, KeyguardDismissCallback callback, java.util.function.Consumer<KeyguardDismissCallback> how) {
    if (callback != null && !a.isDestroyed()) new Handler(Looper.getMainLooper()).post(() -> how.accept(callback));
  }
}
