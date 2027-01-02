package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/**
 * BaseInputConnection, which edits an Editable, InputConnectionWrapper, which passes every call on, and the calls of
 * the InputConnection interface that have a default.
 */
final class InputConnections {
  static final String TYPE = "Landroid/view/inputmethod/InputConnection;";
  static final String BASE = "Landroid/view/inputmethod/BaseInputConnection;";
  static final String WRAPPER = "Landroid/view/inputmethod/InputConnectionWrapper;";
  static final String INFO = "Landroid/view/inputmethod/EditorInfo;";
  private static final String SURROUNDING = "Landroid/view/inputmethod/SurroundingText;", ATTRIBUTE = "Landroid/view/inputmethod/TextAttribute;";
  private static final String SEQUENCE = "Ljava/lang/CharSequence;", EDITABLE = "Landroid/text/Editable;", KEY = "Landroid/view/KeyEvent;";
  private static final String SELECTION = "Landroid/text/Selection;", SPANNABLE = "Landroid/text/Spannable;", BUNDLE = "Landroid/os/Bundle;";

  private static final class Base {
    final Obj view;
    final boolean full; // edits an Editable. Without it the text goes to the view as key events.
    Object editable;
    Text field;
    Base(Obj view, boolean full) { this.view = view; this.full = full; }
  }

  private InputConnections() {}

  /** The connection of a platform text field: it edits the field's own buffer. */
  static Obj over(Vm vm, Text field) {
    Obj self = vm.allocate(BASE);
    Base base = new Base(field.peer, true);
    base.field = field;
    self.data = base;
    return self;
  }

  /** The simulated keyboard's DEL on a platform field. Keep explicit requests from an IME
   * in code points, and leave a custom editor in charge of its own buffer. */
  static int backspaceCount(Obj connection) {
    if (!(connection.data instanceof Base base) || base.field == null) return 1;
    Text field = base.field;
    Obj editable = field.getEditableText();
    if (editable == null) return 1;
    int end = field.getSelectionStart();
    int[] composing = composing(field.vm, editable);
    if (composing != null) end = Math.min(end, composing[0]);
    if (end <= 0) return 1;
    String text = editable.toString();
    return text.codePointCount(Text.backspace(text, end), end);
  }

  static boolean handles(String owner) { return owner.equals(INFO) || owner.equals(TYPE) || owner.equals(BASE) || owner.equals(WRAPPER); }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(INFO)) return info(vm, method, self, a);
    // A platform class that overrides nothing of a call reaches the interface's default with itself as receiver.
    if (owner.equals(TYPE)) return defaults(vm, method, self, a);
    if (owner.equals(WRAPPER)) {
      if (method.equals("<init>(" + TYPE + "Z)V") || method.equals("setTarget(" + TYPE + ")V")) { self.data = a[0]; return null; }
      if (self.data == null) throw new Vm.Thrown(new NullPointerException("InputConnectionWrapper has no target"));
      int open = method.indexOf('(');
      return vm.call(self.data, method.substring(0, open), method.substring(open), a);
    }
    return self == null || !(self.data instanceof Base) && !method.startsWith("<init>") ? Platform.MISSING : base(vm, method, self, a);
  }

  private static Object base(Vm vm, String method, Obj self, Object[] a) {
    Base base = self.data instanceof Base b ? b : null;
    switch (method) {
      case "<init>(Landroid/view/View;Z)V" -> { self.data = new Base((Obj) a[0], (int) a[1] != 0); return null; }
      case "getEditable()" + EDITABLE -> {
        if (base.field != null) return base.field.getEditableText();
        if (base.editable == null) {
          Obj made = vm.allocate("Landroid/text/SpannableStringBuilder;");
          vm.call(made, "<init>", "(" + SEQUENCE + ")V", "");
          select(vm, made, 0, 0);
          base.editable = made;
        }
        return base.editable;
      }
      case "commitText(" + SEQUENCE + "I)Z" -> { return replace(vm, self, a[0], (int) a[1], false); }
      case "setComposingText(" + SEQUENCE + "I)Z" -> { return replace(vm, self, a[0], (int) a[1], true); }
      case "finishComposingText()Z" -> {
        Object text = editable(vm, self);
        if (text != null) vm.callStatic(BASE, "removeComposingSpans", "(" + SPANNABLE + ")V", text);
        return 1;
      }
      case "closeConnection()V" -> { vm.call(self, "finishComposingText", "()Z"); return null; }
      case "setComposingRegion(II)Z" -> {
        Object text = editable(vm, self);
        if (text == null) return 1;
        vm.callStatic(BASE, "removeComposingSpans", "(" + SPANNABLE + ")V", text);
        int length = text.toString().length();
        int from = clamp(Math.min((int) a[0], (int) a[1]), length), to = clamp(Math.max((int) a[0], (int) a[1]), length);
        if (from != to) vm.callStatic(BASE, "setComposingSpans", "(" + SPANNABLE + "II)V", text, from, to);
        return 1;
      }
      case "setSelection(II)Z" -> {
        Object text = editable(vm, self);
        if (text == null) return 0;
        int length = text.toString().length(), from = (int) a[0], to = (int) a[1];
        if (from >= 0 && to >= 0 && from <= length && to <= length) select(vm, text, from, to);
        return 1;
      }
      case "deleteSurroundingText(II)Z", "deleteSurroundingTextInCodePoints(II)Z" -> {
        Object text = editable(vm, self);
        if (text == null) return 0;
        int[] at = selection(vm, text), composing = composing(vm, text);
        if (at == null) return 1;
        String all = text.toString();
        int from = composing == null ? at[0] : Math.min(at[0], composing[0]), to = composing == null ? at[1] : Math.max(at[1], composing[1]);
        boolean points = method.contains("CodePoints");
        int before = Math.max(0, (int) a[0]), after = Math.max(0, (int) a[1]);
        int start = points ? all.offsetByCodePoints(from, -Math.min(before, all.codePointCount(0, from))) : Math.max(0, from - before);
        int end = points ? all.offsetByCodePoints(to, Math.min(after, all.codePointCount(to, all.length()))) : Math.min(all.length(), to + after);
        if (end > to) delete(vm, text, to, end);
        if (from > start) delete(vm, text, start, from);
        return 1;
      }
      case "getTextBeforeCursor(II)" + SEQUENCE -> {
        int[] at = selection(vm, editable(vm, self));
        return at == null ? null : editable(vm, self).toString().substring(Math.max(0, at[0] - (int) a[0]), at[0]);
      }
      case "getTextAfterCursor(II)" + SEQUENCE -> {
        int[] at = selection(vm, editable(vm, self));
        if (at == null) return null;
        String all = editable(vm, self).toString();
        return all.substring(at[1], (int) Math.min(all.length(), (long) at[1] + (int) a[0]));
      }
      case "getSelectedText(I)" + SEQUENCE -> {
        int[] at = selection(vm, editable(vm, self));
        return at == null || at[0] == at[1] ? null : editable(vm, self).toString().substring(at[0], at[1]);
      }
      case "getCursorCapsMode(I)I" -> {
        int[] at = base.full ? selection(vm, editable(vm, self)) : null;
        return at == null ? 0 : vm.callStatic("Landroid/text/TextUtils;", "getCapsMode", "(" + SEQUENCE + "II)I", editable(vm, self), at[0], a[0]);
      }
      case "sendKeyEvent(" + KEY + ")Z" -> { return base.view == null ? 0 : vm.call(base.view, "dispatchKeyEvent", "(" + KEY + ")Z", a); }
      case "performEditorAction(I)Z" -> {
        if (base.field != null) { vm.call(base.field.peer, "onEditorAction", "(I)V", a[0]); return 1; }
        for (int action = 0; action < 2; action++) vm.call(self, "sendKeyEvent", "(" + KEY + ")Z", vm.framework.event(66, action));
        return 1;
      }
      case "performContextMenuAction(I)Z" -> { return base.field == null ? 0 : vm.call(base.field.peer, "onTextContextMenuItem", "(I)Z", a[0]); }
      case "getExtractedText(Landroid/view/inputmethod/ExtractedTextRequest;I)Landroid/view/inputmethod/ExtractedText;" -> {
        if (base.field == null) return null; // only a text field can tell
        Obj request = (Obj) a[0], out = vm.construct("Landroid/view/inputmethod/ExtractedText;");
        return base.field.extractText(request, out) ? out : null;
      }
      case "clearMetaKeyStates(I)Z", "reportFullscreenMode(Z)Z" -> { return 1; }
      case "beginBatchEdit()Z", "endBatchEdit()Z" -> {
        if (base.field == null) return 0;
        vm.call(base.field.peer, method.substring(0, method.indexOf('(')), "()V");
        return base.field.batching() ? 1 : 0;
      }
      case "commitCompletion(Landroid/view/inputmethod/CompletionInfo;)Z" -> { if (base.field == null) return 0; vm.call(base.field.peer, "onCommitCompletion", "(Landroid/view/inputmethod/CompletionInfo;)V", a); return 1; }
      case "commitCorrection(Landroid/view/inputmethod/CorrectionInfo;)Z" -> { if (base.field == null) return 0; vm.call(base.field.peer, "onCommitCorrection", "(Landroid/view/inputmethod/CorrectionInfo;)V", a); return 1; }
      // What an editor without support for a feature answers.
      case "requestCursorUpdates(I)Z",
           "performPrivateCommand(Ljava/lang/String;" + BUNDLE + ")Z",
           "commitContent(Landroid/view/inputmethod/InputContentInfo;I" + BUNDLE + ")Z" -> { return 0; }
      case "getHandler()Landroid/os/Handler;", "takeSnapshot()Landroid/view/inputmethod/TextSnapshot;" -> { return null; }
      default -> { return Platform.MISSING; }
    }
  }

  private static Object editable(Vm vm, Obj self) { return vm.call(self, "getEditable", "()" + EDITABLE); }
  private static int clamp(int at, int length) { return Math.max(0, Math.min(length, at)); }

  private static void select(Vm vm, Object text, int from, int to) { vm.callStatic(SELECTION, "setSelection", "(" + SPANNABLE + "II)V", text, from, to); }

  private static void delete(Vm vm, Object text, int from, int to) { vm.call(text, "delete", "(II)" + EDITABLE, from, to); }

  private static int[] range(Object from, Object to) {
    int a = (int) from, b = (int) to;
    return a < 0 || b < 0 ? null : new int[]{Math.min(a, b), Math.max(a, b)};
  }

  private static int[] selection(Vm vm, Object text) {
    return text == null ? null : range(vm.callStatic(SELECTION, "getSelectionStart", "(" + SEQUENCE + ")I", text),
        vm.callStatic(SELECTION, "getSelectionEnd", "(" + SEQUENCE + ")I", text));
  }

  private static int[] composing(Vm vm, Object text) {
    return range(vm.callStatic(BASE, "getComposingSpanStart", "(" + SPANNABLE + ")I", text),
        vm.callStatic(BASE, "getComposingSpanEnd", "(" + SPANNABLE + ")I", text));
  }

  /** Puts text where the composing text is, else over the selection. A position above 0 counts from its end. */
  private static int replace(Vm vm, Obj self, Object what, int position, boolean compose) {
    if (!((Base) self.data).full) throw new UnsupportedOperationException(BASE + ".commitText as key events");
    Object text = editable(vm, self);
    if (text == null) return 0;
    int[] over = composing(vm, text);
    if (over == null) over = selection(vm, text);
    if (over == null) over = new int[]{0, 0};
    vm.callStatic(BASE, "removeComposingSpans", "(" + SPANNABLE + ")V", text);
    int added = what.toString().length();
    vm.call(text, "replace", "(II" + SEQUENCE + ")" + EDITABLE, over[0], over[1], what);
    if (compose && added > 0) vm.callStatic(BASE, "setComposingSpans", "(" + SPANNABLE + "II)V", text, over[0], over[0] + added);
    int at = clamp(position > 0 ? over[0] + added + position - 1 : over[0] + position, text.toString().length());
    select(vm, text, at, at);
    return 1;
  }

  // Keep the snapshot out of the public fields printed by EditorInfo.toString().
  private record Initial(String text, int offset, int from, int to) {}

  /** Snapshot the text around the selection, never a password or a live Editable. */
  static void initialText(Obj info, Object source, int offset) {
    int start = (int) Beans.value(info, "initialSelStart", "I"), end = (int) Beans.value(info, "initialSelEnd", "I");
    info.data = null;
    if (Text.password((int) Beans.value(info, "inputType", "I")) || offset < 0 || start < offset || end < offset) return;
    int from = Math.min(start, end) - offset, to = Math.max(start, end) - offset;
    String text = source.toString();
    if (to > text.length()) return;
    if (text.length() > 2048) {
      // EditorInfo keeps up to 2K UTF-16 units, preferring the text before the cursor.
      int selection = to - from > 1024 ? 0 : to - from, room = 2048 - selection;
      int after = Math.min(text.length() - to, room - Math.min(from, room * 4 / 5));
      int first = Math.max(0, from - (room - after)), last = to + after;
      if (first < from && Character.isLowSurrogate(text.charAt(first))) first++;
      if (last > to && Character.isHighSurrogate(text.charAt(last - 1))) last--;
      text = selection == to - from ? text.substring(first, last) : text.substring(first, from) + text.substring(to, last);
      offset += first;
      from -= first;
      to = from + selection;
    }
    info.data = new Initial(text, offset, from, to);
  }

  private static Object info(Vm vm, String method, Obj self, Object[] a) {
    if (method.equals("dump(Landroid/util/Printer;Ljava/lang/String;)V")) {
      // Diagnostic metadata only. Never include the initial surrounding text.
      String prefix = (String) a[1];
      for (String line : new String[]{
          "inputType=0x" + Integer.toHexString((int) Beans.value(self, "inputType", "I"))
              + " imeOptions=0x" + Integer.toHexString((int) Beans.value(self, "imeOptions", "I"))
              + " privateImeOptions=" + Beans.value(self, "privateImeOptions", SEQUENCE),
          "actionLabel=" + Beans.value(self, "actionLabel", SEQUENCE) + " actionId=" + Beans.value(self, "actionId", "I"),
          "initialSelStart=" + Beans.value(self, "initialSelStart", "I") + " initialSelEnd=" + Beans.value(self, "initialSelEnd", "I")
              + " initialCapsMode=0x" + Integer.toHexString((int) Beans.value(self, "initialCapsMode", "I")),
          "hintText=" + Beans.value(self, "hintText", SEQUENCE) + " label=" + Beans.value(self, "label", SEQUENCE),
          "packageName=" + Beans.value(self, "packageName", SEQUENCE) + " fieldId=" + Beans.value(self, "fieldId", "I")
              + " fieldName=" + Beans.value(self, "fieldName", SEQUENCE)})
        vm.call(a[0], "println", "(Ljava/lang/String;)V", prefix + line);
      return null;
    }
    if (method.equals("setInitialSurroundingText(" + SEQUENCE + ")V") || method.equals("setInitialSurroundingSubText(" + SEQUENCE + "I)V")) {
      initialText(self, java.util.Objects.requireNonNull(a[0]), a.length > 1 ? (int) a[1] : 0);
      return null;
    }
    if (!method.startsWith("getInitialText") && !method.startsWith("getInitialSelectedText") && !method.startsWith("getInitialSurroundingText"))
      return Beans.call(vm, INFO, method, self, a);
    if (!(self.data instanceof Initial initial)) return null;
    String text = initial.text;
    int offset = initial.offset, from = initial.from, to = initial.to;
    if (method.startsWith("getInitialTextBefore")) return text.substring(Math.max(0, from - (int) a[0]), from);
    if (method.startsWith("getInitialTextAfter")) return text.substring(to, (int) Math.min(text.length(), (long) to + (int) a[0]));
    if (method.startsWith("getInitialSelected")) {
      int start = (int) Beans.value(self, "initialSelStart", "I"), end = (int) Beans.value(self, "initialSelEnd", "I");
      return start < 0 || end < 0 || Math.abs(end - start) != to - from ? null : text.substring(from, to);
    }
    int first = Math.max(0, from - (int) a[0]), last = (int) Math.min(text.length(), (long) to + (int) a[1]);
    return Beans.make(vm, SURROUNDING, "text", text.substring(first, last), "selectionStart", from - first, "selectionEnd", to - first, "offset", first + offset);
  }

  private static Object defaults(Vm vm, String method, Obj self, Object[] a) {
    return switch (method) {
      case "commitText(" + SEQUENCE + "I" + ATTRIBUTE + ")Z" -> vm.call(self, "commitText", "(" + SEQUENCE + "I)Z", a[0], a[1]);
      case "setComposingText(" + SEQUENCE + "I" + ATTRIBUTE + ")Z" -> vm.call(self, "setComposingText", "(" + SEQUENCE + "I)Z", a[0], a[1]);
      case "setComposingRegion(II" + ATTRIBUTE + ")Z" -> vm.call(self, "setComposingRegion", "(II)Z", a[0], a[1]);
      case "replaceText(II" + SEQUENCE + "I" + ATTRIBUTE + ")Z" -> {
        vm.call(self, "beginBatchEdit", "()Z");
        vm.call(self, "finishComposingText", "()Z");
        vm.call(self, "setSelection", "(II)Z", a[0], a[1]);
        vm.call(self, "commitText", "(" + SEQUENCE + "I)Z", a[2], a[3]);
        vm.call(self, "endBatchEdit", "()Z");
        yield 1;
      }
      case "requestCursorUpdates(II)Z" -> (int) a[1] == 0 ? vm.call(self, "requestCursorUpdates", "(I)Z", a[0]) : (Object) 0;
      case "performSpellCheck()Z", "setImeConsumesInput(Z)Z" -> 0;
      case "getSurroundingText(III)" + SURROUNDING -> {
        Object before = vm.call(self, "getTextBeforeCursor", "(II)" + SEQUENCE, a[0], a[2]);
        if (before == null) yield null;
        Object after = vm.call(self, "getTextAfterCursor", "(II)" + SEQUENCE, a[1], a[2]);
        if (after == null) yield null;
        String selected = Framework.text(vm.call(self, "getSelectedText", "(I)" + SEQUENCE, a[2]));
        yield Beans.make(vm, SURROUNDING, "text", before + selected + after, "selectionStart", before.toString().length(),
            "selectionEnd", before.toString().length() + selected.length());
      }
      case "takeSnapshot()Landroid/view/inputmethod/TextSnapshot;" -> null;
      default -> Platform.MISSING;
    };
  }
}
