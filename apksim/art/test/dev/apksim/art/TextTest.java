package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.List;
import java.util.Locale;
import java.util.Objects;

/** Text layout and the locale and break-iterator calls it depends on. */
public final class TextTest {
  private static final String PAINT = "Landroid/text/TextPaint;", LAYOUT = "Landroid/text/StaticLayout;", BUILDER = "Landroid/text/StaticLayout$Builder;";

  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void expect(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

  private static float real(Object bits) { return Float.intBitsToFloat((int) bits); }

  /** Alignment of a horizontally scrolling field belongs to its visible width, even without singleLine. */
  private static void scrolling(Vm vm) {
    Obj field = vm.construct("Landroid/widget/EditText;", "(Landroid/content/Context;)V", vm.framework.stack.element().activity);
    Text view = (Text) field.data;
    vm.call(field, "setBackgroundColor", "(I)V", 0xff000000);
    vm.call(field, "setTextColor", "(I)V", 0xffffffff);
    vm.call(field, "setPadding", "(IIII)V", 8, 0, 8, 0);
    vm.call(field, "setHorizontallyScrolling", "(Z)V", 1);
    String params = "Landroid/view/ViewGroup$LayoutParams;";
    vm.call(field, "setLayoutParams", "(" + params + ")V", vm.construct(params, "(II)V", 320, 80));
    vm.call(field, "setText", "(Ljava/lang/CharSequence;)V", "333");
    for (int gravity : new int[]{17, 21, 19}) { // center, right, left
      vm.call(field, "setGravity", "(I)V", gravity);
      vm.call(field, "measure", "(II)V", 1 << 30 | 320, 1 << 30 | 80);
      vm.call(field, "layout", "(IIII)V", 0, 0, 320, 80);
      view.onPreDraw(); // what the window calls before a frame: a phone scrolls the text there too
      var image = Bitmaps.image(view.snapshot());
      int left = 320, right = -1;
      for (int y = 0; y < 80; y++) for (int x = 0; x < 320; x++)
        if ((image.getRGB(x, y) & 255) > 128) {
          left = Math.min(left, x);
          right = Math.max(right, x);
        }
      image.flush();
      expect(left < right, "a scrolling field with gravity " + gravity + " showed no text");
      expect(gravity == 17 ? Math.abs(left + right - 320) < 8 : gravity == 21 ? right > 302 : left < 18,
          "text at " + left + ".." + right + " for gravity " + gravity);
      expect(view.getOffsetForPosition(left, 40) == 0 && view.getOffsetForPosition(right, 40) == 3,
          "hit testing does not match the scrolling text");
      if (gravity == 17) {
        // Changing a fixed-size field can update its text layout without another measure or layout pass.
        vm.call(field, "setText", "(Ljava/lang/CharSequence;)V", "abc".repeat(30));
        view.onPreDraw();
        expect(view.lines() == 1 && view.getOffsetForPosition(8, 40) == 0, "long text did not start at its reading edge");
        int scrolled = view.scrollX + 48;
        view.scrollTo(scrolled, 0);
        Bitmaps.image(view.snapshot()).flush();
        expect(scrolled, view.scrollX);
        vm.call(field, "setText", "(Ljava/lang/CharSequence;)V", "333");
        view.onPreDraw();
        expect(Math.abs(view.spot(0)[0] + view.spot(3)[0] - 320) < 3, "new text was not centered after scrolling");
      }
    }
  }

  private static Obj layout(Vm vm, Obj paint, Object text, int width, int maxLines, String cut) {
    Obj builder = (Obj) vm.callStatic(BUILDER, "obtain", "(Ljava/lang/CharSequence;II" + PAINT + "I)" + BUILDER, text, 0, text.toString().length(), paint, width);
    vm.call(builder, "setMaxLines", "(I)" + BUILDER, maxLines);
    if (cut != null) vm.call(builder, "setEllipsize", "(Landroid/text/TextUtils$TruncateAt;)" + BUILDER, vm.framework.graphics.constant("Landroid/text/TextUtils$TruncateAt;", cut));
    return (Obj) vm.call(builder, "build", "()" + LAYOUT);
  }

  private static void layouts(Vm vm) {
    Obj paint = vm.allocate(PAINT);
    vm.call(paint, "<init>", "(I)V", 1);
    vm.call(paint, "setTextSize", "(F)V", Float.floatToIntBits(20));
    String words = "one two three four five six seven";
    float whole = real(vm.call(paint, "measureText", "(Ljava/lang/String;)F", words));
    int width = Math.round(whole / 2.5f);
    Obj wrapped = layout(vm, paint, words, width, Integer.MAX_VALUE, null);
    int lines = (int) vm.call(wrapped, "getLineCount", "()I");
    expect(lines >= 3, "text wider than its layout stays on " + lines + " lines");
    for (int i = 0, at = 0; i < lines; i++) {
      expect(at, vm.call(wrapped, "getLineStart", "(I)I", i));
      at = (int) vm.call(wrapped, "getLineEnd", "(I)I", i);
      expect(at == words.length() || words.charAt(at - 1) == ' ', "line " + i + " breaks inside a word");
      expect(real(vm.call(wrapped, "getLineMax", "(I)F", i)) <= width, "line " + i + " is wider than its layout");
    }
    Obj cut = layout(vm, paint, words, width, 1, "END");
    expect(1, vm.call(cut, "getLineCount", "()I"));
    expect((int) vm.call(cut, "getEllipsisCount", "(I)I", 0) > 0, "an overflowing line has no ellipsis");
    Obj broken = layout(vm, paint, "a\nb\n", 500, Integer.MAX_VALUE, null);
    expect(3, vm.call(broken, "getLineCount", "()I"));
    // A caret between two characters maps back to the same offset.
    float x = real(vm.call(wrapped, "getPrimaryHorizontal", "(I)F", 2));
    expect(2, vm.call(wrapped, "getOffsetForHorizontal", "(IF)I", 0, Float.floatToIntBits(x)));
    // Hebrew runs right to left in its own paragraph.
    Obj hebrew = layout(vm, paint, "\u05e9\u05dc\u05d5\u05dd", 500, 1, null);
    expect(-1, vm.call(hebrew, "getParagraphDirection", "(I)I", 0));
  }

  private static void spans(Vm vm) {
    Obj paint = vm.allocate(PAINT);
    vm.call(paint, "<init>", "()V");
    vm.call(paint, "setTextSize", "(F)V", Float.floatToIntBits(20));
    Obj text = vm.allocate("Landroid/text/SpannableString;");
    vm.call(text, "<init>", "(Ljava/lang/CharSequence;)V", "small BIG");
    int plain = (int) vm.call(layout(vm, paint, text, 1000, 1, null), "getHeight", "()I");
    Obj size = vm.allocate("Landroid/text/style/AbsoluteSizeSpan;");
    vm.call(size, "<init>", "(I)V", 60);
    vm.call(text, "setSpan", "(Ljava/lang/Object;III)V", size, 6, 9, 33);
    expect((int) vm.call(layout(vm, paint, text, 1000, 1, null), "getHeight", "()I") > plain * 2, "a size span does not grow its line");
  }

  private static void spanFields(Vm vm) {
    String url = "Landroid/text/style/URLSpan;", clickable = "Landroid/text/style/ClickableSpan;";
    String field = "(Ljava/lang/String;)Ljava/lang/reflect/Field;";
    Object id = vm.call(vm.classObject(clickable), "getDeclaredField", field, "mId");
    Object counter = vm.call(vm.classObject(clickable), "getDeclaredField", field, "sIdCounter");
    Object address = vm.call(vm.classObject(url), "getDeclaredField", field, "mURL");
    for (Object f : List.of(id, counter, address)) vm.call(f, "setAccessible", "(Z)V", 1);
    String getInt = "(Ljava/lang/Object;)I";
    int next = (int) vm.call(counter, "getInt", getInt, (Object) null);
    Obj span = vm.construct(url, "(Ljava/lang/String;)V", "before");
    expect(next, vm.call(id, "getInt", getInt, span));
    expect(next + 1, vm.call(counter, "getInt", getInt, (Object) null));
    expect("before", vm.call(address, "get", "(Ljava/lang/Object;)Ljava/lang/Object;", span));
    vm.call(address, "set", "(Ljava/lang/Object;Ljava/lang/Object;)V", span, "after");
    expect("after", vm.call(span, "getURL", "()Ljava/lang/String;"));
    Object parcel = vm.callStatic(Parcels.TYPE, "obtain", "()" + Parcels.TYPE);
    vm.call(parcel, "writeString", "(Ljava/lang/String;)V", "parcelled");
    vm.call(parcel, "setDataPosition", "(I)V", 0);
    Obj copy = vm.construct(url, "(" + Parcels.TYPE + ")V", parcel);
    vm.call(parcel, "setDataPosition", "(I)V", 0);
    vm.call(span, "writeToParcel", "(" + Parcels.TYPE + "I)V", parcel, 0);
    vm.call(parcel, "setDataPosition", "(I)V", 0);
    expect("after", vm.call(parcel, "readString", "()Ljava/lang/String;"));
    vm.call(parcel, "recycle", "()V");
    expect("parcelled", vm.call(address, "get", "(Ljava/lang/Object;)Ljava/lang/Object;", copy));
    expect(next + 1, vm.call(copy, "getId", "()I"));
    for (Object f : (Object[]) vm.call(vm.classObject(url), "getFields", "()[Ljava/lang/reflect/Field;"))
      expect(!List.of(id, counter, address).contains(f), "a private span field in getFields()");
  }

  private static void locales(Vm vm) {
    String type = "Landroid/os/LocaleList;";
    Obj list = (Obj) vm.callStatic(type, "forLanguageTags", "(Ljava/lang/String;)" + type, "pl-PL,en-GB");
    expect(2, vm.call(list, "size", "()I"));
    expect(Locale.UK, vm.call(list, "get", "(I)Ljava/util/Locale;", 1));
    expect("pl-PL,en-GB", vm.call(list, "toLanguageTags", "()Ljava/lang/String;"));
    expect(1, vm.call(list, "equals", "(Ljava/lang/Object;)Z", vm.callStatic(type, "forLanguageTags", "(Ljava/lang/String;)" + type, "pl-PL,en-GB")));
  }

  private static void press(Text.Edit field, int code, int meta, int start, int end) {
    expect(field.onKeyDown(code, Keys.make(field.vm, 0, code, meta)), "unhandled key " + code);
    expect(start, field.getSelectionStart());
    expect(end, field.getSelectionEnd());
    expect(start != end, field.hasSelection());
  }

  private static void keyboard(Vm vm) {
    Obj peer = vm.construct("Landroid/widget/EditText;", "(Landroid/content/Context;)V", vm.framework.stack.element().activity);
    Text.Edit field = (Text.Edit) peer.data;
    int ctrl = 0x1000, shift = 1, left = 21, right = 22;
    field.setText("one,  two 42");
    field.setSelection(12);
    press(field, left, 0x2000, 10, 10); // left Ctrl bit alone
    press(field, left, ctrl | shift, 10, 6);
    press(field, left, ctrl | shift, 10, 0);
    press(field, left, ctrl | shift, 10, 0); // no earlier word
    press(field, right, ctrl | shift, 10, 3);
    press(field, right, ctrl, 9, 9);
    press(field, right, ctrl, 12, 12);
    press(field, right, ctrl, 12, 12);
    field.setSelection(6, 9);
    expect(!field.onKeyDown(277, Keys.make(vm, 0, 277, shift)), "modified CUT");
    press(field, 278, 0, 9, 9); // copy
    field.setSelection(3, 0);
    press(field, 279, 0, 3, 3); // replace a reversed selection
    expect("two,  two 42", field.getText().toString());
    field.setSelection(6, 10);
    press(field, 277, 0, 6, 6);
    expect("two,  42", field.getText().toString());
    press(field, 279, 0, 10, 10);
    expect("two,  two 42", field.getText().toString());

    field.setText("");
    press(field, 29, 0x100000, 1, 1); // Caps Lock
    press(field, 29, 0x100040, 2, 2); // Caps Lock and left Shift
    press(field, 157, 0, 3, 3);
    expect(!field.onKeyDown(151, Keys.make(vm, 0, 151, 0)), "numpad digit without Num Lock");
    press(field, 151, 0x200000, 4, 4);
    expect("Aa+7", field.getText().toString());
    field.setText("a\ud83c\udde6\ud83c\udde7\ud83c\udde8b"); // pair, then an unpaired regional indicator
    field.setSelection(7);
    press(field, 67, 0, 5, 5);
    press(field, 67, 0, 1, 1);
    expect("ab", field.getText().toString());

    field.setText("a\ud83d\udc4d\ud83c\udffd");
    field.setSelection(5);
    Obj connection = (Obj) field.onCreateInputConnection(vm.construct(InputConnections.INFO));
    expect(2, InputConnections.backspaceCount(connection));
    vm.call(connection, "deleteSurroundingTextInCodePoints", "(II)Z", 1, 0);
    expect("a\ud83d\udc4d", field.getText().toString());
  }

  private static void editorInfo(Vm vm) {
    Obj peer = vm.construct("Landroid/widget/EditText;", "(Landroid/content/Context;)V", vm.framework.stack.element().activity);
    Text.Edit field = (Text.Edit) peer.data;
    Obj info = vm.construct(InputConnections.INFO);
    String selected = "(I)Ljava/lang/CharSequence;", adjacent = "(II)Ljava/lang/CharSequence;";
    field.setText("before sample after");
    field.setSelection(13, 7);
    field.onCreateInputConnection(info);
    field.setText("replacement");
    expect("sample", vm.call(info, "getInitialSelectedText", selected, 0));
    expect(!info.toString().contains("sample"), "surrounding text in diagnostics");
    field.setInputType(0x81);
    field.setSelection(0, 3);
    field.onCreateInputConnection(info);
    expect(null, vm.call(info, "getInitialSelectedText", selected, 0));
    expect(null, vm.call(info, "getInitialTextAfterCursor", adjacent, 5, 0));
    field.setInputType(1);
    field.setText("a".repeat(2000) + "b".repeat(1100) + "c".repeat(500));
    field.setSelection(2000, 3100);
    field.onCreateInputConnection(info);
    expect(null, vm.call(info, "getInitialSelectedText", selected, 0));
    expect("a".repeat(1638), vm.call(info, "getInitialTextBeforeCursor", adjacent, 3000, 0));
    expect("c".repeat(410), vm.call(info, "getInitialTextAfterCursor", adjacent, 3000, 0));
  }

  /** What a keyboard does to the text behind a BaseInputConnection. */
  private static void editing(Vm vm) {
    Obj connection = vm.allocate(InputConnections.BASE);
    vm.call(connection, "<init>", "(Landroid/view/View;Z)V", null, 1);
    Object text = vm.call(connection, "getEditable", "()Landroid/text/Editable;");
    String commit = "(Ljava/lang/CharSequence;I)Z";
    vm.call(connection, "commitText", commit, "ab", 1);
    vm.call(connection, "setComposingText", commit, "cde", 1);
    vm.call(connection, "setComposingText", commit, "xy", 1); // replaces what was being composed
    expect("abxy", text.toString());
    vm.call(connection, "finishComposingText", "()Z");
    vm.call(connection, "commitText", commit, "!", 1);
    expect("abxy!", text.toString());
    vm.call(connection, "setSelection", "(II)Z", 1, 3);
    expect("bx", vm.call(connection, "getSelectedText", "(I)Ljava/lang/CharSequence;", 0));
    vm.call(connection, "commitText", commit, "-", 1);
    expect("a-y!", text.toString());
    expect("a-", vm.call(connection, "getTextBeforeCursor", "(II)Ljava/lang/CharSequence;", 10, 0));
    vm.call(connection, "deleteSurroundingText", "(II)Z", 1, 1);
    expect("a!", text.toString());
    Obj wrapper = vm.allocate(InputConnections.WRAPPER);
    vm.call(wrapper, "<init>", "(" + InputConnections.TYPE + "Z)V", connection, 0);
    vm.call(wrapper, "commitText", "(Ljava/lang/CharSequence;ILandroid/view/inputmethod/TextAttribute;)Z", "b", 1, null);
    expect("ab!", text.toString());
  }

  /** The host's BreakIterator reads its text from an app object. */
  private static void iterator(Vm vm) {
    var source = new java.text.StringCharacterIterator("ab cd");
    Obj guest = new Obj("Ljava/text/CharacterIterator;");
    guest.data = new Dynamic.Target() {
      public boolean matches(String key) { return true; }
      public Object call(Vm vm, String key, Object[] words) {
        return switch (key) {
          case "first()C" -> (int) source.first();
          case "last()C" -> (int) source.last();
          case "current()C" -> (int) source.current();
          case "next()C" -> (int) source.next();
          case "previous()C" -> (int) source.previous();
          case "setIndex(I)C" -> (int) source.setIndex((int) words[1]);
          case "getBeginIndex()I" -> source.getBeginIndex();
          case "getEndIndex()I" -> source.getEndIndex();
          case "getIndex()I" -> source.getIndex();
          case "clone()Ljava/lang/Object;" -> words[0];
          default -> throw new AssertionError(key);
        };
      }
    };
    Object breaks = vm.callStatic("Ljava/text/BreakIterator;", "getWordInstance", "(Ljava/util/Locale;)Ljava/text/BreakIterator;", Locale.US);
    vm.callback("Ljava/text/BreakIterator;", breaks, "setText", "(Ljava/text/CharacterIterator;)V", new Object[]{guest});
    expect(2, vm.callback("Ljava/text/BreakIterator;", breaks, "following", "(I)I", new Object[]{0}));
  }

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    scrolling(vm);
    layouts(vm);
    spans(vm);
    spanFields(vm);
    locales(vm);
    iterator(vm);
    editing(vm);
    keyboard(vm);
    editorInfo(vm);
    String utils = "Landroid/text/TextUtils;", cs = "Ljava/lang/CharSequence;", text = "Ljava/lang/String;";
    Object[] checks = {
        "a, b", vm.callStatic(utils, "join", "(" + cs + "Ljava/lang/Iterable;)" + text, ", ", new java.util.ArrayList<>(java.util.List.of("a", "b"))),
        1, vm.callStatic(utils, "getLayoutDirectionFromLocale", "(Ljava/util/Locale;)I", java.util.Locale.forLanguageTag("ar")),
        0x4000 | 0x2000, vm.callStatic(utils, "getCapsMode", "(" + cs + "II)I", "Done. ", 6, 0x7000 & ~0x1000),
        0x2000, vm.callStatic(utils, "getCapsMode", "(" + cs + "II)I", "e.g. ", 5, 0x6000),
        0, vm.callStatic(utils, "getCapsMode", "(" + cs + "II)I", "word", 4, 0x6000),
        1, vm.callStatic(utils, "isDigitsOnly", "(" + cs + ")Z", "0123"),
        "&lt;b&gt;", vm.callStatic(utils, "htmlEncode", "(" + text + ")" + text, "<b>")};
    for (int i = 0; i < checks.length; i += 2) if (!checks[i].equals(checks[i + 1])) throw new AssertionError(checks[i] + " is " + checks[i + 1]);
    Obj pen = vm.construct("Landroid/text/TextPaint;");
    vm.call(pen, "setTextSize", "(F)V", Float.floatToRawIntBits(20));
    Obj locales = (Obj) vm.call(pen, "getTextLocales", "()Landroid/os/LocaleList;");
    if (!Locales.list(locales).equals(java.util.List.of(java.util.Locale.getDefault()))) throw new AssertionError("paint locales");
    String cut = "Landroid/text/TextUtils$TruncateAt;";
    for (String[] want : new String[][]{{"END", "Hell\u2026"}, {"START", "\u2026orld"}, {"MIDDLE", "H\u2026ld"}}) {
      Object got = vm.callStatic(utils, "ellipsize", "(" + cs + "Landroid/text/TextPaint;F" + cut + ")" + cs, "Hello world", pen, Float.floatToRawIntBits(50),
          vm.framework.graphics.constant(cut, want[0]));
      if (!want[1].equals(got.toString())) throw new AssertionError(want[0] + " " + got);
    }
    System.out.println("text checks passed");
  }
}
