package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Activity;
import android.app.Application;
import android.view.InsetsController;
import android.view.InsetsSource;
import android.view.InsetsState;
import android.view.View;
import android.view.ViewRootImpl;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.inputmethod.InputMethodManager;
import java.util.List;
import java.util.Map;
import java.util.WeakHashMap;

/**
 * The on-screen keyboard. As in the iOS Simulator, a hardware keyboard counts as connected by default, so focusing a
 * text field shows none; with the software keyboard on (Cmd+K, `keyboard soft on`, `--soft-keyboard`) a focused field
 * raises one: the app gets IME insets as on a device (imePadding, adjustResize), the window draws a keyboard over the
 * bottom of the screen, and clicks on it type. Back hides it first, as on a device.
 */
final class SoftKeyboard {
  static volatile boolean enabled = Boolean.getBoolean("apksim.softKeyboard");
  private final Application app;
  private boolean shown;
  private InsetsController imeWindow;
  private View imeRoot;  // imeWindow's root view: gone from the roots when its window closed
  /** Windows that still had the keyboard when another window took it over (weak: a closed dialog's entry goes). */
  private final Map<InsetsController, Boolean> hadKeyboard = new WeakHashMap<>();
  /** The window an explicit `keyboard show` (showSoftInput) asked for the keyboard: it asks until dismissed. */
  private InsetsController shownBy;
  private int screenWidth, screenHeight, height;

  SoftKeyboard(Application app) {
    this.app = app;
  }

  boolean shown() {
    return shown;
  }

  // A confirmation dialog can take keys while the editor underneath still owns the IME.
  private static View imeTarget(List<View> roots) {
    return Host.focusableWindow(roots, WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM);
  }

  /**
   * The owner's activity was recreated by a configuration change: its old instance is gone, flagged as changing
   * configurations (set by Robolectric's configurationChange before the relaunch), and the window now in front is
   * another instance of its class. imeRoot still holds the old instance through its context, so nothing else is kept.
   */
  private boolean recreatedOwner(View target, boolean ownerGone) {
    if (!ownerGone || imeRoot == null || target == null) return false;
    Activity owner = TestActivities.activityOf(imeRoot);
    Activity now = TestActivities.activityOf(target);
    return owner != null && now != null && now != owner && now.getClass() == owner.getClass()
        && owner.isChangingConfigurations();
  }

  private static boolean editorFocused(View root) {
    View focus = root == null ? null : root.findFocus();
    return focus != null && focus.onCheckIsTextEditor();
  }

  /**
   * With no window to give the keyboard to, its owner keeps it for as long as it asks. Between two activities a turn can
   * find no window laid out yet: with the owner forgotten, a new activity without an editor would take over the request
   * the manager still has. And an owner that sets FLAG_ALT_FOCUSABLE_IM keeps it on Android 17, until Back or a hide.
   * Not under another window that takes keys and refuses the keyboard.
   */
  private boolean holds(List<View> roots) {
    if (imeWindow == null) return false;
    View keys = Host.focusableWindow(roots, 0);
    return (keys == null || keys == imeRoot)
        && shadowOf(app.getSystemService(InputMethodManager.class)).isSoftInputVisible()
        && (imeWindow.getRequestedVisibleTypes() & WindowInsets.Type.ime()) != 0;
  }

  /** Follows what the app asked for: InputMethodManager.showSoftInput, or WindowInsetsController.show(ime()). */
  void tick(List<View> roots, int w, int h) {
    View target = imeTarget(roots);
    InsetsController c = controller(target);
    if (enabled && c == null && holds(roots)) return;
    // showSoftInput sets no requested insets type, so the window it was called for counts as asking too.
    boolean asks = c != null && ((c.getRequestedVisibleTypes() & WindowInsets.Type.ime()) != 0 || c == shownBy);
    // A device shows the keyboard for the focused window only while that window asks for it. When another window took
    // the keyboard, one that still had it then (hadKeyboard) gets it back on return, whatever its editors; one that did
    // not (its user hid it) gets it back only if it asks. A new window over the owner keeps the keyboard when it has an
    // editor, and gives it up otherwise. InputMethodManager still reports it visible: dismiss() clears that too.
    boolean ownerGone = imeWindow != null
        && (imeRoot == null || !imeRoot.isAttachedToWindow() || !roots.contains(imeRoot));
    boolean had = (c != null && hadKeyboard.containsKey(c)) || recreatedOwner(target, ownerGone);
    boolean takenOver = imeWindow != null && c != null && c != imeWindow;
    boolean handedOff = !had && takenOver && !asks && (ownerGone || !editorFocused(target));
    InputMethodManager manager = app.getSystemService(InputMethodManager.class);
    // Not one that hid it through either API and opened the other window at once, before a tick could see the hide.
    if (takenOver && !ownerGone && shadowOf(manager).isSoftInputVisible()
        && (imeWindow.getRequestedVisibleTypes() & WindowInsets.Type.ime()) != 0) hadKeyboard.put(imeWindow, true);
    if (handedOff) dismiss(roots);
    boolean input = shadowOf(manager).isSoftInputVisible();
    boolean requested = had || (!handedOff && (input || asks));
    if (had) hadKeyboard.remove(c);  // the return is decided
    boolean wanted = enabled && c != null && requested;
    // Either API can raise the keyboard, and both say visible while it is up (apply sets the window's type, the show
    // below the manager's flag), so in the window that has it one of them saying hidden is the app's hide (issue 1269).
    // A window it returns to is not judged yet: `keyboard show` and the return may leave one of the two behind.
    // The editor losing the focus is no hide: Android 17 keeps the keyboard up with nothing or a label focused.
    boolean insets = c != null && (c.getRequestedVisibleTypes() & WindowInsets.Type.ime()) != 0;
    if (wanted && c == imeWindow && c != shownBy && (!input || !insets)) {
      dismiss(roots);
      wanted = false;
    }
    if (wanted && !input) {
      View focus = target.findFocus();
      manager.showSoftInput(focus != null ? focus : target, 0);
    }
    // A new editor can open over a window while the keyboard stays up. Move its insets
    // with it, and clear the original window even when Back hides it in the new one.
    if (imeWindow != null && (!wanted || imeWindow != c)) {
      apply(imeWindow, false, w, h);
      imeWindow = null;
      imeRoot = null;
    }
    if (wanted && (imeWindow != c || screenWidth != w || screenHeight != h)) {
      screenWidth = w;
      screenHeight = h;
      height = Math.round(h * (w > h ? 0.5f : 0.36f));
      apply(c, true, w, h);
      imeWindow = c;
      imeRoot = target;
      SimWindow.showKeyboard(height);
    } else if (wanted && (!insets || c.getState().peekSource(InsetsSource.ID_IME) == null)) {
      // A change of system bars replaces the insets state with the window session's, which has no IME.
      apply(c, true, w, h);
    }
    // The explicit show holds until the keyboard is up: from then on the window's own requested insets say whether it
    // asks, so an app that hides the keyboard through either API is obeyed (shownBy would keep it up otherwise).
    if (wanted && c == shownBy) shownBy = null;
    if (wanted && !shown) {
      shown = true;
      AgentEvents.note("ime", "shown");
    } else if (!wanted && shown) {
      SimWindow.hideKeyboard();
      shown = false;
      AgentEvents.note("ime", "hidden");
    }
  }

  /** Not drawn over the home or lock screen, where a click on it could not bring the app back; the app keeps its insets. */
  void covered(boolean covered) {
    if (!shown) return;
    if (covered) SimWindow.hideKeyboard();
    else SimWindow.showKeyboard(height);
  }

  /** Back, or `keyboard hide`: what tapping away the keyboard does. */
  void dismiss(List<View> roots) {
    View target = imeTarget(roots);
    View top = target != null ? target : imeRoot;  // no window takes it now: its owner's (holds)
    if (top == null) return;
    InsetsController c = target != null ? controller(top) : imeWindow;
    shownBy = null;
    if (c != null) {
      hadKeyboard.remove(c);
      c.hide(WindowInsets.Type.ime());
    }
    app.getSystemService(InputMethodManager.class).hideSoftInputFromWindow(top.getWindowToken(), 0);
  }

  /** Forces the keyboard up for the focused view (`keyboard show`). */
  void request(List<View> roots) {
    View top = imeTarget(roots);
    if (top == null) return;
    View focus = top.findFocus();
    InsetsController c = controller(top);
    if (c != null) c.show(WindowInsets.Type.ime());
    shownBy = c;
    if (focus != null) app.getSystemService(InputMethodManager.class).showSoftInput(focus, 0);
  }

  /** The IME's frame in the window's insets state: views see WindowInsets.Type.ime() of the keyboard's height. */
  private void apply(InsetsController c, boolean visible, int w, int h) {
    if (c == null) return;
    InsetsState state = new InsetsState(c.getState(), true);
    if (visible) {
      InsetsSource ime = state.getOrCreateSource(InsetsSource.ID_IME, WindowInsets.Type.ime());
      ime.setFrame(0, h - height, w, h);
      ime.setVisible(true);
      c.setRequestedVisibleTypes(WindowInsets.Type.ime(), WindowInsets.Type.ime());
    } else {
      state.removeSource(InsetsSource.ID_IME);
      c.setRequestedVisibleTypes(0, WindowInsets.Type.ime());
    }
    c.onStateChanged(state);
  }

  private static InsetsController controller(View root) {
    ViewRootImpl vri = root == null ? null : root.getViewRootImpl();
    return vri == null ? null : vri.getInsetsController();
  }

  private static final String USAGE = "usage: keyboard [status | soft [on|off] | show | hide]";

  /** keyboard soft on|off | show | hide */
  String run(String[] a, List<View> roots) {
    String op = a.length > 1 ? a[1] : "";
    switch (op) {
      case "soft" -> {
        if (a.length > 2 && !a[2].matches("on|off")) return Answers.failed(USAGE);
        enabled = a.length > 2 ? a[2].equals("on") : !enabled;
        return "software keyboard " + (enabled ? "on" : "off (hardware keyboard connected)");
      }
      case "show" -> {
        request(roots);
        return "ok";
      }
      case "hide" -> {
        dismiss(roots);
        return "ok";
      }
      case "", "status" -> {
        return "software keyboard " + (enabled ? "on" : "off") + ", " + (shown ? "showing (" + height + " px)" : "hidden");
      }
      default -> {
        return Answers.failed(USAGE);
      }
    }
  }
}
