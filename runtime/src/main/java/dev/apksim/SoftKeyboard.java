package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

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

  /** Follows what the app asked for: InputMethodManager.showSoftInput, or WindowInsetsController.show(ime()). */
  void tick(List<View> roots, int w, int h) {
    InsetsController c = controller(imeTarget(roots));
    boolean requested = shadowOf(app.getSystemService(InputMethodManager.class)).isSoftInputVisible()
        || (c != null && (c.getRequestedVisibleTypes() & WindowInsets.Type.ime()) != 0);
    boolean wanted = enabled && c != null && requested;
    // A new editor can open over a window while the keyboard stays up. Move its insets
    // with it, and clear the original window even when Back hides it in the new one.
    if (imeWindow != null && (!wanted || imeWindow != c)) {
      apply(imeWindow, false, w, h);
      imeWindow = null;
    }
    if (wanted && (imeWindow != c || screenWidth != w || screenHeight != h)) {
      screenWidth = w;
      screenHeight = h;
      height = Math.round(h * (w > h ? 0.5f : 0.36f));
      apply(c, true, w, h);
      imeWindow = c;
      SimWindow.showKeyboard(height);
    }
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
    View top = imeTarget(roots);
    if (top == null) return;
    InsetsController c = controller(top);
    if (c != null) c.hide(WindowInsets.Type.ime());
    app.getSystemService(InputMethodManager.class).hideSoftInputFromWindow(top.getWindowToken(), 0);
  }

  /** Forces the keyboard up for the focused view (`keyboard show`). */
  void request(List<View> roots) {
    View top = imeTarget(roots);
    if (top == null) return;
    View focus = top.findFocus();
    InsetsController c = controller(top);
    if (c != null) c.show(WindowInsets.Type.ime());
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
