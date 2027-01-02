package dev.apksim;

import android.view.InputEvent;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewRootImpl;
import android.view.WindowManagerGlobal;
import java.util.ArrayList;
import java.util.List;
import org.robolectric.shadows.ShadowWindowManagerGlobal;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * Touch mode as a device's window manager keeps it (issue 424). A handheld's windows start in touch mode
 * (config_defaultInTouchMode) and stay there while the user touches the screen; a navigation or typing key leaves it,
 * the next touch enters it again. Nothing changed it here:
 * Host hands input straight to the views, past ViewRootImpl's input stages, which is where a device switches. Out of
 * touch mode the framework gives a window an initially focused view. Robolectric's window session already starts in
 * touch mode here (real graphics); what was missing is the leaving and re-entering, a TV's start, and the framework's
 * "always assign focus" compatibility flag following the app rather than the process's first window ({@link #start}).
 *
 * <p>The mode is the display's: the window session's answer for windows added later (ADD_FLAG_IN_TOUCH_MODE), and
 * every window already up is told at once (as an API 36 emulator does; API 31 told the focused window, and the others
 * as they gained focus). That holds whoever switches: input (Host's, or a test's injected through UiAutomation or
 * Espresso, {@link #atWindow}), the app itself (View.requestFocusFromTouch, Compose's requestInputMode: a
 * window's own ViewRootImpl.ensureTouchMode, {@link #windowSwitched}), the `touchmode` command or
 * Instrumentation.setInTouchMode. A device keeps the mode from one test to the next, so a test run's next test starts
 * in the mode the last one left ({@link #start}). A device without a touchscreen (TV) starts out of touch mode, at
 * launch and when the `device` command switches to one. {@code -Dapksim.touchMode=false} leaves Robolectric's state
 * alone.
 */
final class TouchMode {
  private TouchMode() {}

  /** Set once a private ViewRootImpl member this needs is missing (another framework level): off from then on. */
  private static volatile boolean broken;

  /** The display's mode as this process last set it; null before anything set it. A test run's next test starts so. */
  private static volatile Boolean last;

  static boolean on() {
    return !broken && !"false".equals(System.getProperty("apksim.touchMode"));
  }

  private static void gaveUp(Throwable t) {
    broken = true;
    System.err.println("[apksim] touch mode no longer followed: " + t);
  }

  /**
   * Before any window exists (each launch, each test's setup, once the Application is up): the device's starting mode,
   * or in a test run after its first test, the mode the last test left the display in. A device keeps it from test to
   * test (and from one `am instrument` to the next): a test that ends after a key leaves the next one's windows out of
   * touch mode until something touches the screen (checked on API 31 and 36 emulators). Robolectric's reset between
   * tests puts the window session back in touch mode, so the mode is set again here.
   */
  static void start() {
    if (!on()) return;
    try {
      // ViewRootImpl decides once per process, from its first window's app, whether focus is always assigned
      // (targetSdk below 28: sAlwaysAssignFocus). That first window was a standby's warm-up's, or an earlier test's
      // or the runner probe's plain Application, none with this app's target: every warm launch then gave the first
      // focusable view focus at launch, and again whenever a window gained focus with none. Decided again now.
      ReflectionHelpers.setStaticField(ViewRootImpl.class, "sCompatibilityDone", false);
      Boolean carried = TestActivities.testRun() ? last : null;
      force(carried != null ? carried : !focusOnly(Device.peek()));  // a window the Application added itself hears of it too
    } catch (Throwable t) {
      System.err.println("[apksim] touch mode not set: " + t);
    }
  }

  /** A TV or AI glasses: no screen to touch. */
  static boolean focusOnly(Device d) {
    return d.tv() || d.glasses();
  }

  static boolean get() {
    return ShadowWindowManagerGlobal.getInTouchMode();
  }

  /** The `device` command switched kinds: a TV is out of touch mode until touched, any other device in it. */
  static void deviceChanged(Device now) {
    if (!on()) return;
    try {
      force(!focusOnly(now));
    } catch (RuntimeException e) {
      gaveUp(e);
    }
  }

  /**
   * `touchmode [on|off]`: the display's mode, then each window's own view of it, whether it has the window focus and
   * which view has focus there; "focus always assigned" when the framework gives initial focus in touch mode too
   * (ViewRootImpl.sAlwaysAssignFocus: an app targeting below API 28).
   */
  static String command(String[] a) {
    if (a.length > 1) {
      if (!a[1].equals("on") && !a[1].equals("off")) return Answers.failed("error: usage: touchmode [on|off]");
      force(a[1].equals("on"));
    }
    StringBuilder b = new StringBuilder("touch mode " + (get() ? "on" : "off"));
    if ((boolean) ReflectionHelpers.getStaticField(ViewRootImpl.class, "sAlwaysAssignFocus")) b.append(", focus always assigned");
    for (View r : Host.rootViews()) {
      View f = r.findFocus();
      b.append("; ").append(r.getClass().getSimpleName()).append(r.isInTouchMode() ? " touch" : " keys")
          .append(r.hasWindowFocus() ? " window-focus" : "").append(f == null ? "" : " focus=" + f.getClass().getSimpleName());
    }
    return b.toString();
  }

  /** Main thread. The display's touch mode, told to every window; nothing when display and windows are already so. */
  static void set(boolean inTouch) {
    if (!on()) return;
    boolean same = get() == inTouch;
    for (View r : Host.rootViews()) same &= r.getViewRootImpl() == null || r.isInTouchMode() == inTouch;
    if (same) return;
    try {
      force(inTouch);
    } catch (RuntimeException e) {
      gaveUp(e);
    }
  }

  /** As {@link #set}, whatever the switch and the current mode say (the `touchmode` command). */
  static void force(boolean inTouch) {
    global(inTouch);
    List<ViewRootImpl> roots = new ArrayList<>(ReflectionHelpers.<List<ViewRootImpl>>getField(WindowManagerGlobal.getInstance(), "mRoots"));
    for (ViewRootImpl vri : roots) {
      if (Device.glassesConnected && vri.getView() != null && Glasses.owns(vri.getView())) continue;  // another display's, never touched
      // A window added but not laid out yet (its views not attached, so no view finds this ViewRootImpl) takes the
      // mode the window manager answered when it was added, at its first traversal: a popup shown and a key at once
      // left it in touch mode. It takes the display's now instead.
      ReflectionHelpers.setField(vri, "mAddedTouchMode", inTouch);
      if (vri.getView() == null || !vri.getView().isAttachedToWindow()) continue;
      // The window's own switch: AttachInfo, the tree's touch-mode listeners, and focus cleared or given as the
      // mode asks (enterTouchMode/leaveTouchMode).
      ReflectionHelpers.callInstanceMethod(vri, "ensureTouchModeLocally", ClassParameter.from(boolean.class, inTouch));
    }
  }

  /**
   * A key on its way to ROOT's window, as ViewRootImpl's EarlyPostImeInputStage sees it first: a navigation key
   * (D-pad, Tab...) or a typing key leaves touch mode. True when the event is used up by that: leaving touch mode
   * with a navigation key gave a view focus, and the key does not also move it.
   */
  static boolean key(View root, KeyEvent event) {
    ViewRootImpl vri = root.getViewRootImpl();
    if (!on() || vri == null || !root.isInTouchMode()) return false;
    try {
      // Leaving goes through ViewRootImpl.ensureTouchMode, which makes it the display's (windowSwitched).
      return ReflectionHelpers.<Boolean>callInstanceMethod(vri, "checkForLeavingTouchModeAndConsume",
          ClassParameter.from(KeyEvent.class, event));
    } catch (RuntimeException e) {
      gaveUp(e);
      return false;
    }
  }

  /**
   * An event reaching ROOT, a window's root view, from outside the window: as ViewRootImpl's early input stage sees
   * it on a device, a touch going down enters touch mode and a navigation or typing key leaves it. Robolectric hands a
   * test's injected input (UiAutomation.injectInputEvent, which UiDevice uses; Espresso's LocalUiController) straight to
   * the root view, past those stages, so on a device an injected tap returned to touch mode and here nothing did.
   * The root views call this in test runs only: a running instance's input has switched in Host's dispatch. Compose's
   * performTouchInput/performKeyInput hand events to the Compose view, not the root, and switch nothing, on a device
   * too. True when a key is used up by leaving (the caller then drops it). Main thread.
   */
  static boolean atWindow(View root, InputEvent event) {
    if (!on()) return false;
    if (event instanceof MotionEvent m) {
      if (m.getActionMasked() == MotionEvent.ACTION_DOWN) set(true);
      return false;
    }
    return event instanceof KeyEvent k && root != null && key(root, k);
  }

  /**
   * A window switched by itself (ViewRootImpl.ensureTouchMode: a key or touch through its input stages,
   * View.requestFocusFromTouch, Compose's requestInputMode(Keyboard)): on a device ViewRootImpl tells the window
   * manager, whose mode is the display's, so the other windows follow and later ones start so. Robolectric's window
   * manager drops that call (ShadowSimViewRootImpl).
   */
  static void windowSwitched(boolean inTouch) {
    set(inTouch);
  }

  /**
   * The window session's answer for windows added from now on. Not IWindowManager.setInTouchMode, which ViewRootImpl
   * itself calls: Robolectric's stand-in for the window manager does not pass that on to its session.
   */
  private static void global(boolean inTouch) {
    last = inTouch;
    ReflectionHelpers.callStaticMethod(ShadowWindowManagerGlobal.class, "setInTouchMode", ClassParameter.from(boolean.class, inTouch));
  }
}
