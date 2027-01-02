package dev.apksim;

import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.view.ViewRootImpl;
import android.view.WindowManager;
import android.view.WindowManagerGlobal;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowWindowManagerGlobal;
import org.robolectric.util.ReflectionHelpers;

/** A secondary looper can be paused until the main loop runs again. Never wait on it during restart. */
@Implements(value = WindowManagerGlobal.class, isInAndroidSdk = false)
public class ShadowSimWindowManagerGlobal extends ShadowWindowManagerGlobal {
  @RealObject private WindowManagerGlobal global;

  @Implementation
  protected void setStoppedState(IBinder token, boolean stopped) {
    Object lock = ReflectionHelpers.getField(global, "mLock");
    List<ViewRootImpl> roots = ReflectionHelpers.getField(global, "mRoots");
    List<WindowManager.LayoutParams> params = ReflectionHelpers.getField(global, "mParams");
    List<ViewRootImpl> targets = new ArrayList<>();
    synchronized (lock) {
      // Include subwindows whose parent token is itself a window of the activity.
      var tokens = new HashSet<IBinder>();
      tokens.add(token);
      int before;
      do {
        before = tokens.size();
        for (int i = roots.size() - 1; i >= 0; i--) {
          if (token != null && !tokens.contains(params.get(i).token)) continue;
          ViewRootImpl root = roots.get(i);
          if (targets.contains(root)) continue;
          targets.add(root);
          Object info = ReflectionHelpers.getField(root, "mAttachInfo");
          IBinder child = ReflectionHelpers.getField(info, "mWindowToken");
          if (child != null) tokens.add(child);
        }
      } while (before != tokens.size());
    }
    for (ViewRootImpl root : targets) {
      Handler owner = ReflectionHelpers.getField(root, "mHandler");
      if (owner.getLooper() == Looper.myLooper()) {
        ReflectionHelpers.callInstanceMethod(root, "setWindowStopped", ReflectionHelpers.ClassParameter.from(boolean.class, stopped));
      } else {
        owner.post(() -> {
          synchronized (lock) {
            if (!roots.contains(root)) return;
          }
          ReflectionHelpers.callInstanceMethod(root, "setWindowStopped", ReflectionHelpers.ClassParameter.from(boolean.class, stopped));
        });
      }
    }
  }
}
