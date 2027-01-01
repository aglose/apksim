package dev.apksim;

import android.view.View;
import android.view.ViewGroup;
import android.view.ViewRootImpl;
import android.view.WindowManager;
import android.view.WindowManagerImpl;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowViewRootImpl;
import org.robolectric.shadows.ShadowWindowManagerImpl;
import org.robolectric.util.ReflectionHelpers;

/**
 * Window focus moves as a device's window manager moves it, in test runs and running instances alike: a focusable
 * window added on top (a dialog, a focusable popup) takes it from the window that had it, and when the focused window
 * goes, the topmost focusable window left gets it back. Robolectric gives focus only to an activity's window, when the
 * activity becomes visible, so a dialog never had it, and Espresso, which looks in the focused window, found the
 * activity's views under the dialog instead of the dialog's. Running instances gave no window the focus at all, so a
 * tool that skips views of unfocused windows (as one checking for an occluding dialog does) found nothing to act on.
 */
@Implements(value = WindowManagerImpl.class, isInAndroidSdk = false)
public class ShadowSimWindowManagerImpl extends ShadowWindowManagerImpl {
  @Implementation
  @Override
  public void addView(View view, ViewGroup.LayoutParams params) {
    super.addView(view, params);
    if (params instanceof WindowManager.LayoutParams lp && focusable(lp) && !underItsDialog(view) && !AwayActivities.behind(view)) focus(view);
    Host.windowAdded(view);
  }

  /**
   * Whether an activity's window has a focusable dialog of the activity above it already: one shown in onCreate or
   * onResume, before the window was added (Host.stackSubWindows). The dialog keeps the focus then.
   */
  public static boolean underItsDialog(View view) {
    if (!(view.getLayoutParams() instanceof WindowManager.LayoutParams base)
        || base.type != WindowManager.LayoutParams.TYPE_BASE_APPLICATION || base.token == null) return false;
    for (View other : roots()) {
      if (other != view && other.getLayoutParams() instanceof WindowManager.LayoutParams lp
          && lp.type == WindowManager.LayoutParams.TYPE_APPLICATION && lp.token == base.token && canFocus(other)) return true;
    }
    return false;
  }

  @Implementation
  @Override
  public void removeView(View view) {
    remove(view, () -> super.removeView(view));
  }

  @Implementation
  @Override
  protected void removeViewImmediate(View view) {
    remove(view, () -> super.removeViewImmediate(view));
  }

  /** Windows whose removal is under way: the app can remove another window from inside it (a detach callback). */
  private static final java.util.Set<View> going = new java.util.HashSet<>();

  private static void remove(View view, Runnable removal) {
    boolean had = hasFocus(view);
    going.add(view);
    try {
      removal.run();
    } finally {
      going.remove(view);
    }
    if (had) refocus(view);
  }

  private static boolean focusable(WindowManager.LayoutParams lp) {
    return (lp.flags & WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE) == 0;
  }

  /**
   * A shown focusable window that is not on its way out (issue 1090): one being removed, or dying (a window removed in
   * its own traversal stays in WindowManagerGlobal's views until its ViewRootImpl's die message runs). A focus given
   * to either went with it, to no window.
   */
  private static boolean canFocus(View v) {
    Object global = android.view.WindowManagerGlobal.getInstance();
    return v.getVisibility() == View.VISIBLE && v.getLayoutParams() instanceof WindowManager.LayoutParams lp && focusable(lp)
        && !going.contains(v) && !ReflectionHelpers.<java.util.Collection<View>>getField(global, "mDyingViews").contains(v)
        && !dev.apksim.AwayActivities.behind(v);
  }

  /** Gives {@code view}'s window the focus, taking it from every other window. */
  private static void focus(View view) {
    // A headset's panels are not among the window manager's own, and one of them may have it.
    boolean glasses = Device.glassesConnected, there = glasses && Glasses.owns(view);
    for (View other : Device.headset() ? Host.rootViews() : roots()) {
      if (glasses && Glasses.owns(other) != there) continue;  // each display has a focus of its own
      if (other != view && hasFocus(other)) changed(other, false);
    }
    changed(view, true);
  }

  /**
   * A hidden window was shown again (TestActivities: a stopped activity back on top, after the focused window above
   * it went while it was still hidden): the topmost visible focusable window gets the focus, if it lacks it.
   */
  static void focusTop() {
    List<View> roots = dev.apksim.Host.rootViews();  // stack order: a popup sits under a dialog added after its parent
    View top = null;
    for (int i = roots.size() - 1; i >= 0 && top == null; i--) {
      View v = roots.get(i);
      if (canFocus(v)) top = v;
    }
    // A hidden window can hold it too: one added (and so focused) before it was hidden.
    for (View v : roots) if (v != top && hasFocus(v)) changed(v, false);
    if (top != null && !hasFocus(top)) changed(top, true);
  }

  /**
   * Puts the windows back in an order (the activity stack's, after windows were added again for recreated
   * activities): a stable sort by {@code rank}, of WindowManagerGlobal's views, roots and params together, which is
   * the order windows are drawn, touched and found in. A window {@code rank} gives -1 keeps its place after the window
   * before it.
   */
  static void reorder(java.util.function.ToIntFunction<View> rank) {
    Object global = android.view.WindowManagerGlobal.getInstance();
    synchronized (ReflectionHelpers.<Object>getField(global, "mLock")) {
      List<View> views = ReflectionHelpers.getField(global, "mViews");
      List<ViewRootImpl> impls = ReflectionHelpers.getField(global, "mRoots");
      List<WindowManager.LayoutParams> params = ReflectionHelpers.getField(global, "mParams");
      int n = views.size();
      if (impls.size() != n || params.size() != n) return;
      Integer[] order = new Integer[n];
      int[] ranks = new int[n];
      int last = -1;
      for (int i = 0; i < n; i++) {
        int r = rank.applyAsInt(views.get(i));
        last = r >= 0 ? r : last;
        ranks[i] = last;
        order[i] = i;
      }
      java.util.Arrays.sort(order, java.util.Comparator.comparingInt(i -> ranks[i]));  // stable
      List<View> v2 = new java.util.ArrayList<>(n);
      List<ViewRootImpl> r2 = new java.util.ArrayList<>(n);
      List<WindowManager.LayoutParams> p2 = new java.util.ArrayList<>(n);
      for (int i : order) {
        v2.add(views.get(i));
        r2.add(impls.get(i));
        p2.add(params.get(i));
      }
      views.clear();
      views.addAll(v2);
      impls.clear();
      impls.addAll(r2);
      params.clear();
      params.addAll(p2);
    }
  }

  /** The focused window {@code gone} went: the topmost focusable window left gets the focus. */
  private static void refocus(View gone) {
    if (Device.glassesConnected && Glasses.owns(gone)) {
      Glasses.focusTop();
      return;
    }
    List<View> roots = dev.apksim.Host.rootViews();  // stack order, as focusTop
    for (int i = roots.size() - 1; i >= 0; i--) {
      View v = roots.get(i);
      if (v != gone && canFocus(v)) {
        if (!hasFocus(v)) changed(v, true);
        return;
      }
    }
  }

  /** Gives {@code to} the window focus and takes it from the others: a touch on a headset's panel, each a window of its own. */
  static void focus(View to, List<View> windows) {
    for (View v : windows) if (v != to && hasFocus(v)) changed(v, false);
    if (!hasFocus(to)) changed(to, true);
  }

  /**
   * The focus a window has or is about to have. A change is a message to its ViewRootImpl, so a window told before
   * the message ran still reads hasWindowFocus false, and a dialog added then left it focused too.
   */
  static boolean hasFocus(View root) {
    ViewRootImpl vri = rootImplOf(root);
    return vri != null ? ReflectionHelpers.<Boolean>getField(vri, "mUpcomingWindowFocus") : root.hasWindowFocus();
  }

  private static void changed(View root, boolean focused) {
    ViewRootImpl vri = rootImplOf(root);
    if (vri != null) ((ShadowViewRootImpl) Shadow.extract(vri)).callWindowFocusChanged(focused);
  }

  /** The window's ViewRootImpl; View.getViewRootImpl is null until the window's first traversal attaches it. */
  private static ViewRootImpl rootImplOf(View root) {
    Object global = android.view.WindowManagerGlobal.getInstance();
    List<View> views = ReflectionHelpers.getField(global, "mViews");
    List<ViewRootImpl> impls = ReflectionHelpers.getField(global, "mRoots");
    int i = views.indexOf(root);
    return i >= 0 && i < impls.size() ? impls.get(i) : root.getViewRootImpl();
  }

  private static List<View> roots() {
    Object global = android.view.WindowManagerGlobal.getInstance();
    return new java.util.ArrayList<>(ReflectionHelpers.<List<View>>getField(global, "mViews"));
  }
}
