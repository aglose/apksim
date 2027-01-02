package dev.apksim.webview;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.text.Editable;
import android.text.InputType;
import android.text.Selection;
import android.text.SpannableStringBuilder;
import android.view.KeyEvent;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.ExtractedText;
import android.view.inputmethod.ExtractedTextRequest;
import android.view.inputmethod.InputConnection;
import android.view.inputmethod.InputMethodManager;
import android.webkit.WebView;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONObject;

/**
 * Keys, and the field of the page that has the focus (internals/webview.md "Input"): Chromium's ImeAdapterImpl and
 * ImeUtils. The page says which field that is, with its text and selection ({@link PageScripts#WATCH}); an input
 * method edits it through an InputConnection, whose text is a copy: its own edits at once, the page's as they are reported.
 */
final class PageField {
  private final SimWebView page;
  private final WebView view;
  private JSONObject field;    // the focused field; null: none that takes text
  private JSONObject reported; // while input is on its way to the page: what counts once it has arrived
  private boolean apart;       // `field` is what a frame of another origin said: the page's other frames cannot see it
  private boolean unknown;     // something has the focus that is not seen: in such a frame, or in a closed shadow root
  private Connection connection;

  PageField(SimWebView page, WebView view) {
    this.page = page;
    this.view = view;
  }

  boolean editable() {
    return field != null;
  }

  /**
   * Whether what is typed goes to a password field of the page's, whatever the input method is told of it (inputmode),
   * also while the page shows it as text.
   * `unsure`: the answer when the page has not said.
   */
  boolean password(boolean unsure) {
    return unknown ? unsure : field != null && (field.optString("t").equals("password") || field.optBoolean("was"));
  }

  void reset() {
    if (field != null && view.hasFocus()) hide();  // else it is another view's keyboard by now
    field = reported = null;
    connection = null;
    apart = unknown = false;
  }

  // ---------------------------------------------------------------- what the page says

  void report(JSONObject m, boolean settled) {
    boolean elsewhere = m.optBoolean("elsewhere");
    if (m.optBoolean("left")) {  // such a frame: the one that has the focus now says so next, if it can
      apart = false;
      unknown = true;
      return;
    }
    if (elsewhere && apart) {  // that frame has said what has the focus in it, but only the top one hears of a tap
      if (m.optBoolean("tap") && field != null && view.hasFocus() && !field.optString("m").equals("none")) manager().showSoftInput(view, 0);
      return;
    }
    apart = m.optBoolean("apart") && !elsewhere;
    unknown = elsewhere || m.optBoolean("unknown");
    JSONObject was = field, now = m.has("t") ? m : null;
    boolean other = was == null || now == null ? was != now : !same(was, now, "i", "t", "m", "a", "c", "was");
    boolean another = was == null || now == null ? was != now : !same(was, now, "i") || m.optBoolean("focus");  // not one that has changed: a password that is shown, another inputmode
    field = now;
    if (!view.hasFocus()) return;
    InputMethodManager imm = manager();
    if (other) {
      connection = null;
      imm.restartInput(view);
      if (now == null) hide();
    }
    if (now == null) return;
    // With any touch or key since the page came, not for a field it focuses by itself (Blink: Element::Focus).
    if ((another || m.optBoolean("tap")) && m.optBoolean("user") && !now.optString("m").equals("none")) imm.showSoftInput(view, 0);
    reported = now;
    if (settled) settled();
  }

  /** Nothing is on its way to the page any more: its text is the field's. */
  void settled() {
    if (reported == null || connection == null) return;
    connection.take(reported);
    reported = null;
  }

  private static boolean same(JSONObject a, JSONObject b, String... keys) {
    for (String k : keys) if (!a.optString(k).equals(b.optString(k))) return false;
    return true;
  }

  private InputMethodManager manager() {
    return view.getContext().getSystemService(InputMethodManager.class);
  }

  private void hide() {
    manager().hideSoftInputFromWindow(view.getWindowToken(), 0);
  }

  // ---------------------------------------------------------------- the input method

  InputConnection connection(EditorInfo out) {
    out.imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN | EditorInfo.IME_FLAG_NO_EXTRACT_UI;
    if (field == null) return connection = null;
    describe(field, out);
    connection = new Connection();
    connection.take(field);
    out.initialSelStart = field.optInt("s");
    out.initialSelEnd = field.optInt("e");
    out.setInitialSurroundingText(field.optString("text"));
    return connection;
  }

  /** ImeUtils.computeEditorInfo. */
  private static void describe(JSONObject f, EditorInfo out) {
    String type = f.optString("t"), mode = f.optString("m");
    boolean correct = !f.optBoolean("raw"), was = f.optBoolean("was");
    int edit = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_WEB_EDIT_TEXT | (f.optBoolean("off") ? InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS : 0);
    int fix = correct ? InputType.TYPE_TEXT_FLAG_AUTO_CORRECT : 0;
    int email = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS, uri = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI;
    int password = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD, decimal = InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_FLAG_DECIMAL;
    int input = switch (mode) {
      case "tel" -> InputType.TYPE_CLASS_PHONE;
      case "url" -> uri;
      case "email" -> email;
      case "numeric" -> InputType.TYPE_CLASS_NUMBER | (was ? InputType.TYPE_NUMBER_VARIATION_PASSWORD : 0);
      case "decimal" -> decimal;
      case "text", "search", "none" -> edit | InputType.TYPE_TEXT_FLAG_MULTI_LINE | fix;
      default -> switch (type) {
        case "textarea", "editable" -> edit | InputType.TYPE_TEXT_FLAG_MULTI_LINE | fix;
        case "password" -> password;
        case "url" -> uri;
        case "email" -> email;
        case "tel" -> InputType.TYPE_CLASS_PHONE;
        case "number" -> decimal;
        case "search" -> edit;
        default -> edit | fix;
      };
    };
    boolean lines = (input & InputType.TYPE_TEXT_FLAG_MULTI_LINE) != 0 && (input & InputType.TYPE_MASK_CLASS) == InputType.TYPE_CLASS_TEXT;
    out.imeOptions |= switch (f.optString("a")) {
      case "enter" -> EditorInfo.IME_ACTION_NONE;
      case "go" -> EditorInfo.IME_ACTION_GO;
      case "done" -> EditorInfo.IME_ACTION_DONE;
      case "next" -> EditorInfo.IME_ACTION_NEXT;
      case "previous" -> EditorInfo.IME_ACTION_PREVIOUS;
      case "search" -> EditorInfo.IME_ACTION_SEARCH;
      case "send" -> EditorInfo.IME_ACTION_SEND;
      default -> mode.isEmpty() && type.equals("search") ? EditorInfo.IME_ACTION_SEARCH
          : lines ? EditorInfo.IME_ACTION_NONE : f.optBoolean("next") ? EditorInfo.IME_ACTION_NEXT : EditorInfo.IME_ACTION_GO;
    };
    input |= switch (f.optString("c")) {
      case "characters" -> InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS;
      case "words" -> InputType.TYPE_TEXT_FLAG_CAP_WORDS;
      case "sentences" -> InputType.TYPE_TEXT_FLAG_CAP_SENTENCES;
      default -> 0;
    };
    // Chromium's test, whose bit an e-mail address and a URL have too: with an inputmode of those a password is no password to an input method.
    if (was && (input & InputType.TYPE_NUMBER_VARIATION_PASSWORD) == 0) {
      if (type.equals("text")) input = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD;
      else if (type.equals("password")) input = password;
    }
    out.inputType = input;
  }

  /** An input method's hold of the field. BaseInputConnection keeps the copy; each edit goes to the page as well. */
  private final class Connection extends BaseInputConnection {
    private final Editable text = new SpannableStringBuilder();

    Connection() {
      super(view, true);
    }

    @Override public Editable getEditable() {
      return text;
    }

    void take(JSONObject f) {
      String now = f.optString("text");
      int start = Math.clamp(f.optInt("s"), 0, now.length()), end = Math.clamp(f.optInt("e"), 0, now.length());
      if (!text.toString().equals(now)) {
        text.replace(0, text.length(), now);
        removeComposingSpans(text);
      }
      if (Selection.getSelectionStart(text) != start || Selection.getSelectionEnd(text) != end) Selection.setSelection(text, start, end);
      told();
    }

    private void told() {
      manager().updateSelection(view, Selection.getSelectionStart(text), Selection.getSelectionEnd(text), getComposingSpanStart(text), getComposingSpanEnd(text));
    }

    @Override public boolean commitText(CharSequence s, int cursor) {
      if (s == null) return false;
      if (s.toString().equals("\n")) {  // some pages wait for Enter's key event (ThreadedInputConnection)
        if (getComposingSpanStart(text) >= 0) finishComposingText();
        enter();
        return true;
      }
      super.commitText(s, cursor);
      page.text(SimWebView.INSERT, s.toString(), 0, 0);
      return true;
    }

    @Override public boolean setComposingText(CharSequence s, int cursor) {
      if (s == null) return false;
      super.setComposingText(s, cursor);
      page.text(SimWebView.COMPOSE, s.toString(), -1, 0);
      return true;
    }

    /** Text there already is becomes the one composed: what an input method does to correct a word. */
    @Override public boolean setComposingRegion(int start, int end) {
      super.setComposingRegion(start, end);
      int from = getComposingSpanStart(text), to = getComposingSpanEnd(text);
      if (from >= 0 && to > from) page.text(SimWebView.COMPOSE, text.subSequence(from, to).toString(), from, to - from);
      return true;
    }

    @Override public boolean finishComposingText() {
      boolean composing = getComposingSpanStart(text) >= 0;
      super.finishComposingText();
      if (composing) page.text(SimWebView.KEEP, "", 0, 0);
      return true;
    }

    @Override public boolean deleteSurroundingText(int before, int after) {
      page.watch("window.apksimDelete?apksimDelete(" + Math.max(0, before) + "," + Math.max(0, after) + "):''", r -> {});
      return super.deleteSurroundingText(Math.min(before, text.length()), Math.min(after, text.length()));  // it adds them to places in the text
    }

    @Override public boolean deleteSurroundingTextInCodePoints(int before, int after) {
      int start = Math.max(0, Selection.getSelectionStart(text)), end = Math.max(0, Selection.getSelectionEnd(text)), from = start, to = end;
      for (int i = 0; i < before && from > 0; i++) from -= Character.charCount(Character.codePointBefore(text, from));
      for (int i = 0; i < after && to < text.length(); i++) to += Character.charCount(Character.codePointAt(text, to));
      return deleteSurroundingText(start - from, to - end);
    }

    @Override public boolean setSelection(int start, int end) {
      page.watch("window.apksimEdit?apksimEdit('select'," + start + "," + end + "):''", r -> {});
      return super.setSelection(start, end);
    }

    @Override public boolean performEditorAction(int action) {
      if (field != null && field.optString("a").isEmpty() && (action == EditorInfo.IME_ACTION_NEXT || action == EditorInfo.IME_ACTION_PREVIOUS)) {
        page.watch("window.apksimEdit?apksimEdit('beside'," + (action == EditorInfo.IME_ACTION_NEXT ? 1 : -1) + ",0):''", r -> {});
      } else {
        enter();
      }
      return true;
    }

    @Override public boolean performContextMenuAction(int id) {
      if (id == android.R.id.selectAll) page.command("SelectAll", null);
      else if (id == android.R.id.copy) page.command("Copy", null);
      else if (id == android.R.id.cut) page.command("Cut", null);
      else if (id == android.R.id.paste || id == android.R.id.pasteAsPlainText) page.command("Paste", clip());
      else return false;
      return true;
    }

    @Override public boolean sendKeyEvent(KeyEvent e) {
      return key(e);
    }

    @Override public ExtractedText getExtractedText(ExtractedTextRequest request, int flags) {
      ExtractedText x = new ExtractedText();
      x.text = text.toString();
      x.partialStartOffset = -1;
      x.partialEndOffset = text.length();
      x.selectionStart = Selection.getSelectionStart(text);
      x.selectionEnd = Selection.getSelectionEnd(text);
      if (field != null && !field.optString("t").equals("textarea") && !field.optString("t").equals("editable")) x.flags = ExtractedText.FLAG_SINGLE_LINE;
      return x;
    }
  }

  /** The simulated device's clipboard, as text: the page never sees the Mac's. */
  private String clip() {
    ClipData c = view.getContext().getSystemService(ClipboardManager.class).getPrimaryClip();
    return c == null || c.getItemCount() == 0 ? "" : c.getItemAt(0).coerceToText(view.getContext()).toString();
  }

  // ---------------------------------------------------------------- keys

  private void enter() {
    for (int action : new int[] {KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP}) key(new KeyEvent(action, KeyEvent.KEYCODE_ENTER));
  }

  private static final int SHIFT = 1 << 17, CONTROL = 1 << 18, OPTION = 1 << 19, COMMAND = 1 << 20, CAPS = 1 << 16;

  /** A key of the Mac's keyboard, whose number gives the page's KeyboardEvent.code, and what AppKit says it types. */
  private record MacKey(int code, String types) {}

  // KeyEvent's constants are no constants to javac in the instrumented framework: no switch over them.
  private static MacKey macKey(int k) {
    if (k == KeyEvent.KEYCODE_ENTER) return new MacKey(36, "\r");
    if (k == KeyEvent.KEYCODE_NUMPAD_ENTER) return new MacKey(76, "\u0003");
    if (k == KeyEvent.KEYCODE_TAB) return new MacKey(48, "\t");
    if (k == KeyEvent.KEYCODE_SPACE) return new MacKey(49, " ");
    if (k == KeyEvent.KEYCODE_DEL) return new MacKey(51, "\u007f");
    if (k == KeyEvent.KEYCODE_FORWARD_DEL) return new MacKey(117, "\uf728");
    if (k == KeyEvent.KEYCODE_ESCAPE) return new MacKey(53, "\u001b");
    if (k == KeyEvent.KEYCODE_DPAD_LEFT) return new MacKey(123, "\uf702");
    if (k == KeyEvent.KEYCODE_DPAD_RIGHT) return new MacKey(124, "\uf703");
    if (k == KeyEvent.KEYCODE_DPAD_DOWN) return new MacKey(125, "\uf701");
    if (k == KeyEvent.KEYCODE_DPAD_UP) return new MacKey(126, "\uf700");
    if (k == KeyEvent.KEYCODE_DPAD_CENTER) return new MacKey(36, "\r");
    if (k == KeyEvent.KEYCODE_MOVE_HOME) return new MacKey(115, "\uf729");
    if (k == KeyEvent.KEYCODE_MOVE_END) return new MacKey(119, "\uf72b");
    if (k == KeyEvent.KEYCODE_PAGE_UP) return new MacKey(116, "\uf72c");
    if (k == KeyEvent.KEYCODE_PAGE_DOWN) return new MacKey(121, "\uf72d");
    if (k == KeyEvent.KEYCODE_INSERT) return new MacKey(114, "\uf727");
    if (k == KeyEvent.KEYCODE_SHIFT_LEFT) return new MacKey(56, "");
    if (k == KeyEvent.KEYCODE_SHIFT_RIGHT) return new MacKey(60, "");
    if (k == KeyEvent.KEYCODE_CTRL_LEFT) return new MacKey(59, "");
    if (k == KeyEvent.KEYCODE_CTRL_RIGHT) return new MacKey(62, "");
    if (k == KeyEvent.KEYCODE_ALT_LEFT) return new MacKey(58, "");
    if (k == KeyEvent.KEYCODE_ALT_RIGHT) return new MacKey(61, "");
    if (k == KeyEvent.KEYCODE_META_LEFT) return new MacKey(55, "");
    if (k == KeyEvent.KEYCODE_META_RIGHT) return new MacKey(54, "");
    if (k == KeyEvent.KEYCODE_CAPS_LOCK) return new MacKey(57, "");
    int[] letters = {0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6}, digits = {29, 18, 19, 20, 21, 23, 22, 26, 28, 25};
    int[] pad = {82, 83, 84, 85, 86, 87, 88, 89, 91, 92}, functions = {122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111};
    if (k >= KeyEvent.KEYCODE_A && k <= KeyEvent.KEYCODE_Z) return new MacKey(letters[k - KeyEvent.KEYCODE_A], null);
    if (k >= KeyEvent.KEYCODE_0 && k <= KeyEvent.KEYCODE_9) return new MacKey(digits[k - KeyEvent.KEYCODE_0], null);
    if (k >= KeyEvent.KEYCODE_NUMPAD_0 && k <= KeyEvent.KEYCODE_NUMPAD_9) return new MacKey(pad[k - KeyEvent.KEYCODE_NUMPAD_0], null);
    if (k >= KeyEvent.KEYCODE_F1 && k <= KeyEvent.KEYCODE_F12) return new MacKey(functions[k - KeyEvent.KEYCODE_F1], String.valueOf((char) (0xf704 + k - KeyEvent.KEYCODE_F1)));
    if (k == KeyEvent.KEYCODE_MINUS) return new MacKey(27, null);
    if (k == KeyEvent.KEYCODE_EQUALS) return new MacKey(24, null);
    if (k == KeyEvent.KEYCODE_LEFT_BRACKET) return new MacKey(33, null);
    if (k == KeyEvent.KEYCODE_RIGHT_BRACKET) return new MacKey(30, null);
    if (k == KeyEvent.KEYCODE_BACKSLASH) return new MacKey(42, null);
    if (k == KeyEvent.KEYCODE_SEMICOLON) return new MacKey(41, null);
    if (k == KeyEvent.KEYCODE_APOSTROPHE) return new MacKey(39, null);
    if (k == KeyEvent.KEYCODE_COMMA) return new MacKey(43, null);
    if (k == KeyEvent.KEYCODE_PERIOD) return new MacKey(47, null);
    if (k == KeyEvent.KEYCODE_SLASH) return new MacKey(44, null);
    if (k == KeyEvent.KEYCODE_GRAVE) return new MacKey(50, null);
    if (k == KeyEvent.KEYCODE_NUMPAD_DOT) return new MacKey(65, null);
    if (k == KeyEvent.KEYCODE_NUMPAD_ADD) return new MacKey(69, null);
    if (k == KeyEvent.KEYCODE_NUMPAD_SUBTRACT) return new MacKey(78, null);
    if (k == KeyEvent.KEYCODE_NUMPAD_MULTIPLY) return new MacKey(67, null);
    if (k == KeyEvent.KEYCODE_NUMPAD_DIVIDE) return new MacKey(75, null);
    return null;
  }

  /** What the key does in a field, as AppKit's selectors ("@name:"), as WebKit's commands ("!Name"), or the text it types: WebKit's key events carry it. */
  private static String command(int k, KeyEvent e, String types) {
    boolean shift = e.isShiftPressed(), word = e.isCtrlPressed();
    String select = shift ? "AndModifySelection:" : ":";
    if (k == KeyEvent.KEYCODE_ENTER || k == KeyEvent.KEYCODE_NUMPAD_ENTER || k == KeyEvent.KEYCODE_DPAD_CENTER) return shift ? "@insertLineBreak:" : "@insertNewline:";
    if (k == KeyEvent.KEYCODE_TAB) return shift ? "@insertBacktab:" : "@insertTab:";
    if (k == KeyEvent.KEYCODE_DEL) return word ? "@deleteWordBackward:" : "@deleteBackward:";
    if (k == KeyEvent.KEYCODE_FORWARD_DEL) return word ? "@deleteWordForward:" : "@deleteForward:";
    if (k == KeyEvent.KEYCODE_DPAD_LEFT) return (word ? "@moveWordLeft" : "@moveLeft") + select;
    if (k == KeyEvent.KEYCODE_DPAD_RIGHT) return (word ? "@moveWordRight" : "@moveRight") + select;
    if (k == KeyEvent.KEYCODE_DPAD_UP) return "@moveUp" + select;
    if (k == KeyEvent.KEYCODE_DPAD_DOWN) return "@moveDown" + select;
    if (k == KeyEvent.KEYCODE_MOVE_HOME) return (word ? "@moveToBeginningOfDocument" : "@moveToBeginningOfLine") + select;
    if (k == KeyEvent.KEYCODE_MOVE_END) return (word ? "@moveToEndOfDocument" : "@moveToEndOfLine") + select;
    if (k == KeyEvent.KEYCODE_PAGE_UP) return shift ? "@pageUpAndModifySelection:" : "@pageUp:";
    if (k == KeyEvent.KEYCODE_PAGE_DOWN) return shift ? "@pageDownAndModifySelection:" : "@pageDown:";
    if (e.isCtrlPressed() && !e.isAltPressed() && !e.isMetaPressed()) {
      // On a Mac these come from the menu, once the page has left the key alone: so WebKit's commands, after it.
      if (k == KeyEvent.KEYCODE_A) return "!SelectAll";
      if (k == KeyEvent.KEYCODE_C) return "!Copy";
      if (k == KeyEvent.KEYCODE_X) return "!Cut";
      if (k == KeyEvent.KEYCODE_V) return "!Paste";
      if (k == KeyEvent.KEYCODE_Z) return shift ? "!Redo" : "!Undo";
      if (k == KeyEvent.KEYCODE_Y) return "!Redo";
    }
    if (e.isCtrlPressed() || e.isAltPressed() && e.getUnicodeChar() == 0 || e.isMetaPressed() || types.isEmpty() || types.charAt(0) < ' ' || types.charAt(0) >= '\uf700') return "";
    return types.equals("\u007f") ? "" : types;
  }

  private static final List<Integer> THE_SYSTEMS = new ArrayList<>(List.of(KeyEvent.KEYCODE_HOME, KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_CALL,
      KeyEvent.KEYCODE_ENDCALL, KeyEvent.KEYCODE_POWER, KeyEvent.KEYCODE_HEADSETHOOK, KeyEvent.KEYCODE_CAMERA, KeyEvent.KEYCODE_FOCUS, KeyEvent.KEYCODE_MENU,
      KeyEvent.KEYCODE_VOLUME_DOWN, KeyEvent.KEYCODE_VOLUME_MUTE, KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_SYSRQ));

  /** ContentUiEventHandler.shouldPropagateKeyEvent: keys no page is given. */
  static boolean theSystems(KeyEvent e) {
    return THE_SYSTEMS.contains(e.getKeyCode());
  }

  /** A key for the page, which is always taken: one the page has no use for comes back later ({@link SimWebView#unhandled}). */
  boolean key(KeyEvent e) {
    if (e.getAction() != KeyEvent.ACTION_DOWN && e.getAction() != KeyEvent.ACTION_UP) {
      @SuppressWarnings("deprecation") String all = e.getCharacters();
      if (all == null || all.isEmpty()) return false;
      page.text(SimWebView.INSERT, all, 0, 0);
      return true;
    }
    int k = e.getKeyCode();
    boolean down = e.getAction() == KeyEvent.ACTION_DOWN;
    MacKey mac = macKey(k);
    String types = mac == null ? null : mac.types();
    if (types == null) {
      int c = e.getUnicodeChar();
      if (c == 0) c = e.getUnicodeChar(e.getMetaState() & (KeyEvent.META_SHIFT_MASK | KeyEvent.META_CAPS_LOCK_ON));  // with Ctrl, Alt or Meta
      if ((c & android.view.KeyCharacterMap.COMBINING_ACCENT) != 0) c = 0;
      types = c == 0 ? "" : new String(Character.toChars(c));
    }
    if (mac == null && types.isEmpty()) {
      page.unhandled(new KeyEvent(e));
      return true;
    }
    int flags = (e.isShiftPressed() ? SHIFT : 0) | (e.isCtrlPressed() ? CONTROL : 0) | (e.isAltPressed() ? OPTION : 0) | (e.isMetaPressed() ? COMMAND : 0)
        | (e.isCapsLockOn() ? CAPS : 0);
    int own = switch (mac == null ? 0 : mac.code()) {
      case 56, 60 -> SHIFT;
      case 59, 62 -> CONTROL;
      case 58, 61 -> OPTION;
      case 54, 55 -> COMMAND;
      default -> 0;
    };
    flags = down ? flags | own : flags & ~own;  // WebKit tells such a key's down from its up by this alone
    String command = command(k, e, types);
    KeyEvent copy = new KeyEvent(e);
    page.key(down, mac == null ? 127 : mac.code(), types, flags, e.getRepeatCount() > 0, command, command.equals("!Paste") ? clip() : null, copy);
    return true;
  }
}
