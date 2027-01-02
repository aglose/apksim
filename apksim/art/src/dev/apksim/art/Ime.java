package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/**
 * The input method's side of InputMethodManager. The type and key commands edit the focused view through the
 * InputConnection it offers, as a keyboard app does, so an editor of the app's own gets its text the same way.
 */
final class Ime {
  static final String MANAGER = "Landroid/view/inputmethod/InputMethodManager;";
  private static final String VIEW = "Landroid/view/View;", INFO = "Landroid/view/inputmethod/EditorInfo;";
  private static final String TOKEN = "Landroid/os/IBinder;", RESULT = "Landroid/os/ResultReceiver;";

  private final Framework fw;
  private final Vm vm;
  private Obj view, connection, info;

  Ime(Framework fw, Vm vm) {
    this.fw = fw;
    this.vm = vm;
  }

  private Obj focused() {
    Win win = fw.windows.active;
    if (win == null) win = fw.windows.top();
    return win == null || win.focus == null ? null : win.focus.peer;
  }

  /** Whether the view edits text by a connection it offers. */
  private boolean editor(Obj target) {
    if (target != null && target.data instanceof Widget w && !vm.hasMethod(target, "onCreateInputConnection", "(" + INFO + ")" + InputConnections.TYPE))
      return (int) vm.call(target, "onCheckIsTextEditor", "()Z") != 0 && w.enabled;
    return target != null && vm.hasMethod(target, "onCreateInputConnection", "(" + INFO + ")" + InputConnections.TYPE)
        && (!vm.hasMethod(target, "onCheckIsTextEditor", "()Z") || (int) vm.call(target, "onCheckIsTextEditor", "()Z") != 0);
  }

  /** Whether a field an on-screen keyboard could type into has focus. */
  boolean wanted() {
    if (fw.stack.isEmpty()) return false;
    return editor(focused());
  }

  private void start(Obj target) {
    finish();
    if (!editor(target)) return;
    view = target;
    info = vm.allocate(INFO);
    vm.call(info, "<init>", "()V");
    Beans.set(info, "packageName", fw.context.pkg);
    connection = (Obj) vm.call(target, "onCreateInputConnection", "(" + INFO + ")" + InputConnections.TYPE, info);
  }

  private void finish() {
    Obj old = connection;
    view = connection = info = null;
    if (old != null) vm.call(old, "closeConnection", "()V");
  }

  /** Update the active InputConnection when window or view focus changes. */
  void focusChanged() {
    Obj target = focused();
    if (target != view) start(target);
    if (fw.ime && connection == null) fw.keyboard(false);
  }

  private boolean ready() {
    Obj target = focused();
    if (target != view) start(target);
    return connection != null;
  }

  /** Whether the currently focused editor asks for password input (via EditorInfo.inputType or Text.password). */
  boolean isPasswordInput() {
    Obj target = focused();
    if (target == null) return false;
    if (target != view && editor(target)) start(target);
    if (info != null) {
      int t = (int) Beans.value(info, "inputType", "I");
      int cls = t & 0x0f;
      int var = t & 0xff0;
      if (cls == 1 && (var == 0x80 || var == 0x90 || var == 0xe0)) return true;
      if (cls == 2 && var == 0x10) return true;
    }
    return target.data instanceof Text tv && tv.password;
  }

  /** Types into the focused view. False when it takes no text from a connection. */
  boolean type(String text) {
    if (!ready()) return false;
    vm.call(connection, "beginBatchEdit", "()Z");
    vm.call(connection, "finishComposingText", "()Z");
    vm.call(connection, "commitText", "(Ljava/lang/CharSequence;I)Z", text, 1);
    vm.call(connection, "endBatchEdit", "()Z");
    return true;
  }

  boolean backspace() {
    if (!ready()) return false;
    Object selected = vm.call(connection, "getSelectedText", "(I)Ljava/lang/CharSequence;", 0);
    if (selected != null && !selected.toString().isEmpty()) vm.call(connection, "commitText", "(Ljava/lang/CharSequence;I)Z", "", 1);
    else vm.call(connection, "deleteSurroundingTextInCodePoints", "(II)Z", InputConnections.backspaceCount(connection), 0);
    return true;
  }

  /** The enter key of a keyboard: the editor's action, or a new line in a field with several. */
  boolean enter() {
    if (!ready()) return false;
    int options = (int) Beans.value(info, "imeOptions", "I"), action = options & 255;
    boolean plain = action <= 1 || (options & 0x40000000) != 0;
    if (plain) return type("\n");
    vm.call(connection, "performEditorAction", "(I)Z", action);
    return true;
  }

  private int show(Object target) {
    if (target == null || target != focused()) return 0;
    if (target != view) start((Obj) target);
    fw.keyboard(true);
    return 1;
  }

  Object call(String method, Object[] a) {
    switch (method) {
      case "isActive(" + VIEW + ")Z" -> {
        Win w = fw.windows.active;
        return w != null && a[0] == (w.focus == null ? w.root : w.focus).peer ? 1 : 0;
      }
      case "isActive()Z" -> { return fw.windows.active != null ? 1 : 0; } // the window itself is served while no field has the focus
      case "isAcceptingText()Z" -> {
        Obj target = focused();
        if (target != view) start(target);
        return connection != null ? 1 : 0;
      }
      case "restartInput(" + VIEW + ")V", "invalidateInput(" + VIEW + ")V" -> {
        if (a[0] != null && a[0] == focused()) start((Obj) a[0]);
        fw.invalidate();
      }
      case "showSoftInput(" + VIEW + "I)Z", "showSoftInput(" + VIEW + "I" + RESULT + ")Z" -> {
        boolean was = fw.ime;
        int shown = show(a[0]);
        if (shown != 0 && a.length > 2 && a[2] != null)
          vm.call(a[2], "send", "(ILandroid/os/Bundle;)V", was ? 0 : 2, null);
        return shown;
      }
      case "hideSoftInputFromWindow(" + TOKEN + "I)Z", "hideSoftInputFromWindow(" + TOKEN + "I" + RESULT + ")Z" -> {
        boolean was = fw.ime;
        fw.keyboard(false);
        if (a.length > 2 && a[2] != null)
          vm.call(a[2], "send", "(ILandroid/os/Bundle;)V", was ? 3 : 1, null);
        return 1;
      }
      case "toggleSoftInput(II)V", "toggleSoftInputFromWindow(" + TOKEN + "II)V" -> {
        fw.keyboard(!fw.ime);
      }
      // What the app tells its keyboard. The commands above read the editor afresh for each edit.
      case "updateSelection(" + VIEW + "IIII)V", "updateCursor(" + VIEW + "IIII)V", "viewClicked(" + VIEW + ")V",
           "updateCursorAnchorInfo(" + VIEW + "Landroid/view/inputmethod/CursorAnchorInfo;)V",
           "updateExtractedText(" + VIEW + "ILandroid/view/inputmethod/ExtractedText;)V",
           "displayCompletions(" + VIEW + "[Landroid/view/inputmethod/CompletionInfo;)V",
           "sendAppPrivateCommand(" + VIEW + "Ljava/lang/String;Landroid/os/Bundle;)V" -> {}
      case "dispatchKeyEventFromInputMethod(" + VIEW + "Landroid/view/KeyEvent;)V" -> {
        Object target = a[0] != null ? a[0] : focused();
        if (target != null) vm.call(target, "dispatchKeyEvent", "(Landroid/view/KeyEvent;)Z", a[1]);
      }
      case "getEnabledInputMethodList()Ljava/util/List;" -> { return Keyboards.enabled(vm); }
      case "getInputMethodList()Ljava/util/List;" -> { return Keyboards.all(vm); }
      case "getCurrentInputMethodInfo()" + Keyboards.INFO -> { return Keyboards.current(vm); }
      case "getEnabledInputMethodSubtypeList(" + Keyboards.INFO + "Z)Ljava/util/List;" -> {
        var list = new java.util.ArrayList<Object>();
        if ((int) a[1] != 0 && (a[0] == null || Keyboards.isBuiltIn(a[0]))) list.add(Keyboards.defaultSubtype(vm)); // implicit from the locale
        return list;
      }
      case "getShortcutInputMethodsAndSubtypes()Ljava/util/Map;" -> {
        // As in ShadowSimInputMethodManager, the shortcut names the active keyboard and layout.
        return java.util.Map.of(Keyboards.current(vm), java.util.List.of(Keyboards.defaultSubtype(vm)));
      }
      case "getCurrentInputMethodSubtype()Landroid/view/inputmethod/InputMethodSubtype;" -> { return Keyboards.defaultSubtype(vm); }
      case "getLastInputMethodSubtype()Landroid/view/inputmethod/InputMethodSubtype;" -> { return null; }
      case "isFullscreenMode()Z", "isStylusHandwritingAvailable()Z", "isConnectionlessStylusHandwritingAvailable()Z",
           "isInputMethodSuppressingSpellChecker()Z", "isWatchingCursor(" + VIEW + ")Z" -> { return 0; }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
