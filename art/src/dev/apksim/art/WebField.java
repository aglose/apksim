package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.webview.BrowserProvider;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** Keys, IME EditorInfo/InputConnection, and <select> dialog for an ART WebView, mirroring PageField & SelectDialog. */
final class WebField {
  private static final int SHIFT = 1 << 17, CONTROL = 1 << 18, OPTION = 1 << 19, COMMAND = 1 << 20, CAPS = 1 << 16;
  private static final Set<Integer> THE_SYSTEMS = Set.of(3, 4, 5, 6, 26, 79, 27, 80, 82, 25, 164, 24, 120);

  private final Web web;
  private final Vm vm;
  private Map<String, Object> field, reported;
  private boolean apart, unknown, hadUserInput;
  private long awaitingFrameUntil;
  private Connection connection;

  WebField(Web web) {
    this.web = web;
    this.vm = web.vm;
  }

  boolean editable() { return field != null; }
  long awaitingFrameUntil() { return awaitingFrameUntil; }

  void reset() {
    if (field != null && web.focused) hide();
    field = reported = null;
    connection = null;
    apart = unknown = hadUserInput = false;
    awaitingFrameUntil = 0;
  }

  void report(Map<String, Object> m, boolean settled) {
    if (bool(m, "user") || bool(m, "tap")) hadUserInput = true;
    boolean elsewhere = bool(m, "elsewhere");
    if (bool(m, "left")) {
      apart = false;
      unknown = true;
      awaitingFrameUntil = 0;
      web.updateBusy();
      return;
    }
    if (elsewhere && apart) {
      awaitingFrameUntil = 0;
      if (bool(m, "tap") && field != null && web.focused && !str(field, "m").equals("none")) show();
      return;
    }
    apart = bool(m, "apart") && !elsewhere;
    unknown = elsewhere || bool(m, "unknown");
    // When focus moves into a cross-origin iframe, the main frame reports `elsewhere` slightly
    // before the iframe's own `focusin` message arrives under load; keep settle waiting briefly.
    awaitingFrameUntil = elsewhere ? System.nanoTime() + 250_000_000L : 0L;
    web.updateBusy();
    Map<String, Object> was = field, now = m.containsKey("t") ? m : null;
    boolean other = was == null || now == null ? was != now : !same(was, now, "i", "t", "m", "a", "c", "was");
    boolean another = was == null || now == null ? was != now : !same(was, now, "i") || bool(m, "focus");
    field = now;
    if (!web.focused) return;
    if (other) {
      connection = null;
      vm.framework.input.call("restartInput(Landroid/view/View;)V", new Object[]{web.peer});
      if (now == null && !elsewhere) hide();
    }
    if (now == null) return;
    if ((another || bool(m, "tap")) && (bool(m, "user") || (apart && hadUserInput)) && !str(now, "m").equals("none")) show();
    reported = now;
    if (settled) settled();
  }

  void settled() {
    if (reported == null || connection == null) return;
    connection.take(reported);
    reported = null;
  }

  private void show() { vm.framework.input.call("showSoftInput(Landroid/view/View;I)Z", new Object[]{web.peer, 0}); }
  private void hide() { vm.framework.input.call("hideSoftInputFromWindow(Landroid/os/IBinder;I)Z", new Object[]{web.getWindowToken(), 0}); }

  private static boolean same(Map<String, Object> a, Map<String, Object> b, String... keys) {
    for (String k : keys) if (!str(a, k).equals(str(b, k))) return false;
    return true;
  }

  private static String str(Map<String, Object> m, String k) {
    Object v = m.get(k);
    return v == null ? "" : v.toString();
  }

  private static boolean bool(Map<String, Object> m, String k) { return Boolean.TRUE.equals(m.get(k)); }

  Obj connection(Obj info) {
    if (info != null) Beans.set(info, "imeOptions", 0x12000000);
    if (field == null) { connection = null; return null; }
    if (info != null) {
      describe(field, info);
      Beans.set(info, "initialSelStart", Web.intVal(field, "s", 0));
      Beans.set(info, "initialSelEnd", Web.intVal(field, "e", 0));
      vm.call(info, "setInitialSurroundingText", "(Ljava/lang/CharSequence;)V", str(field, "text"));
    }
    connection = new Connection(web.pageHandle());
    connection.take(field);
    return connection.peer;
  }

  /** ImeUtils.computeEditorInfo, matching PageField.describe. */
  private static void describe(Map<String, Object> f, Obj out) {
    String type = str(f, "t"), mode = str(f, "m");
    boolean correct = !bool(f, "raw"), was = bool(f, "was");
    int edit = 0x1 | 0xa0 | (bool(f, "off") ? 0x80000 : 0);
    int fix = correct ? 0x8000 : 0;
    int email = 0x1 | 0xd0, uri = 0x1 | 0x10;
    int password = 0x1 | 0xe0, decimal = 0x2 | 0x2000;
    int input = switch (mode) {
      case "tel" -> 0x3;
      case "url" -> uri;
      case "email" -> email;
      case "numeric" -> 0x2 | (was ? 0x10 : 0);
      case "decimal" -> decimal;
      case "text", "search", "none" -> edit | 0x20000 | fix;
      default -> switch (type) {
        case "textarea", "editable" -> edit | 0x20000 | fix;
        case "password" -> password;
        case "url" -> uri;
        case "email" -> email;
        case "tel" -> 0x3;
        case "number" -> decimal;
        case "search" -> edit;
        default -> edit | fix;
      };
    };
    boolean lines = (input & 0x20000) != 0 && (input & 0xf) == 0x1;
    int ime = 0x12000000 | switch (str(f, "a")) {
      case "enter" -> 1;
      case "go" -> 2;
      case "done" -> 6;
      case "next" -> 5;
      case "previous" -> 7;
      case "search" -> 3;
      case "send" -> 4;
      default -> mode.isEmpty() && type.equals("search") ? 3 : lines ? 1 : bool(f, "next") ? 5 : 2;
    };
    input |= switch (str(f, "c")) {
      case "characters" -> 0x1000;
      case "words" -> 0x2000;
      case "sentences" -> 0x4000;
      default -> 0;
    };
    if (was && (input & 0x10) == 0) {
      if (type.equals("text")) input = 0x1 | 0x90;
      else if (type.equals("password")) input = password;
    }
    Beans.set(out, "inputType", input);
    Beans.set(out, "imeOptions", ime);
  }

  private final class Connection implements Dynamic.Target {
    private static final String BASE = InputConnections.BASE;
    private static final String SELECTION = "Landroid/text/Selection;";
    private static final String SPANNABLE = "Landroid/text/Spannable;", SEQUENCE = "Ljava/lang/CharSequence;";
    final BrowserProvider.Page owner;
    final Obj base, editable, peer;

    Connection(BrowserProvider.Page owner) {
      this.owner = owner;
      base = vm.construct(BASE, "(Landroid/view/View;Z)V", web.peer, 1);
      editable = (Obj) vm.call(base, "getEditable", "()Landroid/text/Editable;");
      peer = vm.valueObject(InputConnections.TYPE);
      peer.data = this;
    }

    void take(Map<String, Object> f) {
      String now = str(f, "text");
      int start = clamp(Web.intVal(f, "s", 0), now.length()), end = clamp(Web.intVal(f, "e", start), now.length());
      if (!editable.toString().equals(now)) {
        vm.call(editable, "replace", "(II" + SEQUENCE + ")Landroid/text/Editable;", 0, editable.toString().length(), now);
        vm.callStatic(BASE, "removeComposingSpans", "(" + SPANNABLE + ")V", editable);
      }
      int curS = (int) vm.callStatic(SELECTION, "getSelectionStart", "(" + SEQUENCE + ")I", editable);
      int curE = (int) vm.callStatic(SELECTION, "getSelectionEnd", "(" + SEQUENCE + ")I", editable);
      if (curS != start || curE != end) vm.callStatic(SELECTION, "setSelection", "(" + SPANNABLE + "II)V", editable, start, end);
      int cs = (int) vm.callStatic(BASE, "getComposingSpanStart", "(" + SPANNABLE + ")I", editable);
      int ce = (int) vm.callStatic(BASE, "getComposingSpanEnd", "(" + SPANNABLE + ")I", editable);
      vm.framework.input.call("updateSelection(Landroid/view/View;IIII)V", new Object[]{web.peer, start, end, cs, ce});
    }

    private int clamp(int v, int max) { return Math.max(0, Math.min(max, v)); }

    @Override public boolean matches(String key) { return !key.startsWith("getClass(") && !Monitors.handles(key); }

    @Override public Object call(Vm vm, String key, Object[] words) {
      if (connection != this || web.pageHandle() != owner) return key.endsWith(")V") ? null : key.endsWith(")Z") ? 0 : null;
      return switch (key) {
        case "beginBatchEdit()Z", "endBatchEdit()Z" -> 1;
        case "closeConnection()V" -> { vm.call(base, "finishComposingText", "()Z"); yield null; }
        case "commitText(Ljava/lang/CharSequence;I)Z" -> {
          if (words[1] == null) yield 0;
          String s = Framework.text(words[1]);
          if (s.equals("\n")) {
            if ((int) vm.callStatic(BASE, "getComposingSpanStart", "(" + SPANNABLE + ")I", editable) >= 0)
              call(vm, "finishComposingText()Z", new Object[]{peer});
            enter();
            yield 1;
          }
          vm.call(base, "commitText", "(" + SEQUENCE + "I)Z", words[1], words[2]);
          web.sendText(BrowserProvider.TEXT_INSERT, s, 0, 0);
          yield 1;
        }
        case "setComposingText(Ljava/lang/CharSequence;I)Z" -> {
          if (words[1] == null) yield 0;
          vm.call(base, "setComposingText", "(" + SEQUENCE + "I)Z", words[1], words[2]);
          web.sendText(BrowserProvider.TEXT_COMPOSE, Framework.text(words[1]), -1, 0);
          yield 1;
        }
        case "setComposingRegion(II)Z" -> {
          vm.call(base, "setComposingRegion", "(II)Z", words[1], words[2]);
          int from = (int) vm.callStatic(BASE, "getComposingSpanStart", "(" + SPANNABLE + ")I", editable);
          int to = (int) vm.callStatic(BASE, "getComposingSpanEnd", "(" + SPANNABLE + ")I", editable);
          if (from >= 0 && to > from)
            web.sendText(BrowserProvider.TEXT_COMPOSE, editable.toString().substring(from, to), from, to - from);
          yield 1;
        }
        case "finishComposingText()Z" -> {
          boolean composing = (int) vm.callStatic(BASE, "getComposingSpanStart", "(" + SPANNABLE + ")I", editable) >= 0;
          vm.call(base, "finishComposingText", "()Z");
          if (composing) web.sendText(BrowserProvider.TEXT_KEEP, "", 0, 0);
          yield 1;
        }
        case "deleteSurroundingText(II)Z" -> {
          int before = Math.max(0, (int) words[1]), after = Math.max(0, (int) words[2]);
          web.callPage("window.apksimDelete?apksimDelete(" + before + "," + after + "):''", true, false, null);
          int len = editable.toString().length();
          yield vm.call(base, "deleteSurroundingText", "(II)Z", Math.min(before, len), Math.min(after, len));
        }
        case "deleteSurroundingTextInCodePoints(II)Z" -> {
          String all = editable.toString();
          int start = Math.max(0, (int) vm.callStatic(SELECTION, "getSelectionStart", "(" + SEQUENCE + ")I", editable));
          int end = Math.max(0, (int) vm.callStatic(SELECTION, "getSelectionEnd", "(" + SEQUENCE + ")I", editable));
          int from = start, to = end, before = Math.max(0, (int) words[1]), after = Math.max(0, (int) words[2]);
          for (int i = 0; i < before && from > 0; i++) from -= Character.charCount(Character.codePointBefore(all, from));
          for (int i = 0; i < after && to < all.length(); i++) to += Character.charCount(Character.codePointAt(all, to));
          yield call(vm, "deleteSurroundingText(II)Z", new Object[]{peer, start - from, to - end});
        }
        case "setSelection(II)Z" -> {
          int start = (int) words[1], end = (int) words[2];
          web.callPage("window.apksimEdit?apksimEdit('select'," + start + "," + end + "):''", true, false, null);
          yield vm.call(base, "setSelection", "(II)Z", start, end);
        }
        case "performEditorAction(I)Z" -> {
          int action = (int) words[1];
          if (field != null && str(field, "a").isEmpty() && (action == 5 || action == 7)) {
            web.callPage("window.apksimEdit?apksimEdit('beside'," + (action == 5 ? 1 : -1) + ",0):''", true, false, null);
          } else {
            enter();
          }
          yield 1;
        }
        case "performContextMenuAction(I)Z" -> {
          int id = (int) words[1];
          if (id == 0x0102001f) web.sendCommand("SelectAll", null);
          else if (id == 0x01020021) web.sendCommand("Copy", null);
          else if (id == 0x01020020) web.sendCommand("Cut", null);
          else if (id == 0x01020022 || id == 0x01020031) web.sendCommand("Paste", clip());
          else yield 0;
          yield 1;
        }
        case "sendKeyEvent(Landroid/view/KeyEvent;)Z" -> key((Keys) ((Obj) words[1]).data) ? 1 : 0;
        case "getExtractedText(Landroid/view/inputmethod/ExtractedTextRequest;I)Landroid/view/inputmethod/ExtractedText;" -> {
          String all = editable.toString();
          int s = (int) vm.callStatic(SELECTION, "getSelectionStart", "(" + SEQUENCE + ")I", editable);
          int e = (int) vm.callStatic(SELECTION, "getSelectionEnd", "(" + SEQUENCE + ")I", editable);
          int flags = field != null && !str(field, "t").equals("textarea") && !str(field, "t").equals("editable") ? 1 : 0;
          yield Beans.make(vm, "Landroid/view/inputmethod/ExtractedText;", "text", all,
              "partialStartOffset", -1, "partialEndOffset", all.length(), "selectionStart", s, "selectionEnd", e, "flags", flags);
        }
        default -> {
          int open = key.indexOf('(');
          Object[] pass = new Object[words.length - 1];
          System.arraycopy(words, 1, pass, 0, pass.length);
          yield vm.call(base, key.substring(0, open), key.substring(open), pass);
        }
      };
    }
  }

  private String clip() {
    Object cb = vm.call(web.context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "clipboard");
    if (cb == null) return "";
    Object primary = vm.call(cb, "getPrimaryClip", "()Landroid/content/ClipData;");
    if (primary == null || (int) vm.call(primary, "getItemCount", "()I") == 0) return "";
    Object item = vm.call(primary, "getItemAt", "(I)Landroid/content/ClipData$Item;", 0);
    Object text = vm.call(item, "coerceToText", "(Landroid/content/Context;)Ljava/lang/CharSequence;", web.context);
    return text == null ? "" : Framework.text(text);
  }

  // ---- keys ----

  private void enter() {
    key(Keys.make(vm, 0, 66, 0));
    key(Keys.make(vm, 1, 66, 0));
  }

  private record MacKey(int code, String types) {}

  private static MacKey macKey(int k) {
    int[] letters = {0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6};
    int[] digits = {29, 18, 19, 20, 21, 23, 22, 26, 28, 25};
    int[] pad = {82, 83, 84, 85, 86, 87, 88, 89, 91, 92};
    int[] fns = {122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111};
    if (k >= 29 && k <= 54) return new MacKey(letters[k - 29], null);
    if (k >= 7 && k <= 16) return new MacKey(digits[k - 7], null);
    if (k >= 144 && k <= 153) return new MacKey(pad[k - 144], null);
    if (k >= 131 && k <= 142) return new MacKey(fns[k - 131], String.valueOf((char) (0xf704 + k - 131)));
    return switch (k) {
      case 66, 23 -> new MacKey(36, "\r");
      case 160 -> new MacKey(76, "\u0003");
      case 61 -> new MacKey(48, "\t");
      case 62 -> new MacKey(49, " ");
      case 67 -> new MacKey(51, "\u007f");
      case 112 -> new MacKey(117, "\uf728");
      case 111 -> new MacKey(53, "\u001b");
      case 21 -> new MacKey(123, "\uf702");
      case 22 -> new MacKey(124, "\uf703");
      case 20 -> new MacKey(125, "\uf701");
      case 19 -> new MacKey(126, "\uf700");
      case 122 -> new MacKey(115, "\uf729");
      case 123 -> new MacKey(119, "\uf72b");
      case 92 -> new MacKey(116, "\uf72c");
      case 93 -> new MacKey(121, "\uf72d");
      case 124 -> new MacKey(114, "\uf727");
      case 59 -> new MacKey(56, "");
      case 60 -> new MacKey(60, "");
      case 113 -> new MacKey(59, "");
      case 114 -> new MacKey(62, "");
      case 57 -> new MacKey(58, "");
      case 58 -> new MacKey(61, "");
      case 117 -> new MacKey(55, "");
      case 118 -> new MacKey(54, "");
      case 115 -> new MacKey(57, "");
      case 69 -> new MacKey(27, null);
      case 70 -> new MacKey(24, null);
      case 71 -> new MacKey(33, null);
      case 72 -> new MacKey(30, null);
      case 73 -> new MacKey(42, null);
      case 74 -> new MacKey(41, null);
      case 75 -> new MacKey(39, null);
      case 55 -> new MacKey(43, null);
      case 56 -> new MacKey(47, null);
      case 76 -> new MacKey(44, null);
      case 68 -> new MacKey(50, null);
      case 158 -> new MacKey(65, null);
      case 157 -> new MacKey(69, null);
      case 156 -> new MacKey(78, null);
      case 155 -> new MacKey(67, null);
      case 154 -> new MacKey(75, null);
      default -> null;
    };
  }

  private static String command(int k, Keys e, String types) {
    boolean shift = e.isShiftPressed(), word = e.isCtrlPressed();
    String select = shift ? "AndModifySelection:" : ":";
    if (k == 66 || k == 160 || k == 23) return shift ? "@insertLineBreak:" : "@insertNewline:";
    if (k == 61) return shift ? "@insertBacktab:" : "@insertTab:";
    if (k == 67) return word ? "@deleteWordBackward:" : "@deleteBackward:";
    if (k == 112) return word ? "@deleteWordForward:" : "@deleteForward:";
    if (k == 21) return (word ? "@moveWordLeft" : "@moveLeft") + select;
    if (k == 22) return (word ? "@moveWordRight" : "@moveRight") + select;
    if (k == 19) return "@moveUp" + select;
    if (k == 20) return "@moveDown" + select;
    if (k == 122) return (word ? "@moveToBeginningOfDocument" : "@moveToBeginningOfLine") + select;
    if (k == 123) return (word ? "@moveToEndOfDocument" : "@moveToEndOfLine") + select;
    if (k == 92) return shift ? "@pageUpAndModifySelection:" : "@pageUp:";
    if (k == 93) return shift ? "@pageDownAndModifySelection:" : "@pageDown:";
    if (e.isCtrlPressed() && !e.isAltPressed() && !e.isMetaPressed()) {
      if (k == 29) return "!SelectAll";
      if (k == 31) return "!Copy";
      if (k == 52) return "!Cut";
      if (k == 50) return "!Paste";
      if (k == 54) return shift ? "!Redo" : "!Undo";
      if (k == 53) return "!Redo";
    }
    if (e.isCtrlPressed() || e.isAltPressed() && e.getUnicodeChar() == 0 || e.isMetaPressed()
        || types.isEmpty() || types.charAt(0) < ' ' || types.charAt(0) >= '\uf700') return "";
    return types.equals("\u007f") ? "" : types;
  }

  static boolean theSystems(Keys e) { return THE_SYSTEMS.contains(e.code); }

  boolean key(Keys e) {
    if (e.action != 0 && e.action != 1) {
      String all = e.characters;
      if (all == null || all.isEmpty()) return false;
      web.sendText(BrowserProvider.TEXT_INSERT, all, 0, 0);
      return true;
    }
    int k = e.code;
    boolean down = e.action == 0;
    MacKey mac = macKey(k);
    String types = mac == null ? null : mac.types();
    if (types == null) {
      int c = e.getUnicodeChar();
      if (c == 0) c = e.getUnicodeChar(e.meta & (1 | 0x100000));
      if ((c & 0x80000000) != 0) c = 0;
      types = c == 0 ? "" : new String(Character.toChars(c));
    }
    if (mac == null && types.isEmpty()) {
      web.unhandledKey(e.copy());
      return true;
    }
    int flags = (e.isShiftPressed() ? SHIFT : 0) | (e.isCtrlPressed() ? CONTROL : 0) | (e.isAltPressed() ? OPTION : 0)
        | (e.isMetaPressed() ? COMMAND : 0) | (e.isCapsLockOn() ? CAPS : 0);
    int own = switch (mac == null ? 0 : mac.code()) {
      case 56, 60 -> SHIFT;
      case 59, 62 -> CONTROL;
      case 58, 61 -> OPTION;
      case 54, 55 -> COMMAND;
      default -> 0;
    };
    flags = down ? flags | own : flags & ~own;
    String cmd = command(k, e, types);
    Keys copy = e.copy();
    web.sendKey(down, mac == null ? 127 : mac.code(), types, flags, e.repeat > 0, cmd, cmd.equals("!Paste") ? clip() : null, copy);
    return true;
  }

  // ---- <select> dialog ----

  void showSelect(Map<String, Object> m) {
    List<?> options = m.get("options") instanceof List<?> l ? l : List.of();
    int n = options.size();
    String[] labels = new String[n];
    boolean[] disabled = new boolean[n];
    for (int i = 0; i < n; i++) {
      if (options.get(i) instanceof Map<?, ?> opt) {
        labels[i] = opt.get("l") == null ? "" : opt.get("l").toString();
        disabled[i] = Boolean.TRUE.equals(opt.get("d"));
      } else {
        labels[i] = "";
      }
    }
    int at = Web.intVal(m, "at", -1);
    int[] choice = {-1};
    Obj adapter = vm.allocate("Landroid/widget/BaseAdapter;");
    Layouts inflater = (Layouts) ((Obj) vm.call(web.context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "layout_inflater")).data;
    adapter.data = new Lists.Base(vm, adapter) {
      int getCount() { return n; }
      Object getItem(int i) { return labels[i]; }
      long getItemId(int i) { return i; }
      boolean areAllItemsEnabled() { return false; }
      boolean isEnabled(int i) { return i >= 0 && i < n && !disabled[i]; }
      Object getView(int i, View convert, View parent) {
        Text t = convert != null ? (Text) convert : (Text) inflater.inflate(0x0109000f, parent.peer, false).data;
        t.setText(labels[i]);
        t.setEnabled(!disabled[i]);
        return t.peer;
      }
    };
    Dialogs.Builder b = Dialogs.Builder.make(vm, (Obj) web.context);
    Object onClick = Guest.callback("Landroid/content/DialogInterface$OnClickListener;", (name, a) -> {
      choice[0] = (int) a[1];
      vm.call(a[0], "dismiss", "()V");
      return null;
    });
    b.setSingleChoiceItems(adapter, at, onClick);
    b.setOnDismissListener(Guest.callback("Landroid/content/DialogInterface$OnDismissListener;", (name, a) -> {
      web.callPage("window.apksimChoose?apksimChoose(" + choice[0] + "):''", true, false, null);
      return null;
    }));
    try {
      b.show();
    } catch (RuntimeException ignored) {
      web.callPage("window.apksimChoose?apksimChoose(-1):''", true, false, null);
    }
  }
}
