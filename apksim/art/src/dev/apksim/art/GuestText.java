package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** Editable text, selections and composing spans used by view input connections. */
final class GuestText implements CharSequence {
  static final String BUILDER = "Landroid/text/SpannableStringBuilder;";
  static final String INPUT = "Landroid/view/inputmethod/BaseInputConnection;";
  static final String SELECTION = "Landroid/text/Selection;";
  static final String SPANNABLE = "Landroid/text/SpannableString;";
  static final String SPANNED = "Landroid/text/SpannedString;";

  static boolean handles(String owner) {
    return owner.equals(BUILDER) || owner.equals(INPUT) || owner.equals(SELECTION) || owner.equals(SPANNABLE) || owner.equals(SPANNED);
  }

  /** The spans behind a guest text, or null for plain text. */
  static GuestText of(Object text) { return text instanceof Obj o && o.data instanceof GuestText t ? t : null; }

  private static final Object COMPOSING = new Object();
  private final StringBuilder text = new StringBuilder();
  private final List<Span> spans = new ArrayList<>(); // in the order they were set
  private int start = -1, end = -1;

  /** A text view showing this text. */
  interface Watcher {
    void before(int start, int count, int after);
    void changed(int start, int before, int count);
    void after();
    void spans();
    void selection(int start, int end);
  }
  List<Watcher> watchers;
  Object[] filters;
  int selectionStart() { return start; }
  int selectionEnd() { return end; }
  void select(int from, int to) {
    from = Math.max(-1, Math.min(from, length()));
    to = Math.max(-1, Math.min(to, length()));
    if (from == start && to == end) return;
    start = from;
    end = to;
    if (watchers != null) for (Watcher w : List.copyOf(watchers)) w.selection(start, end);
  }
  private void spansChanged() { if (watchers != null) for (Watcher w : List.copyOf(watchers)) w.spans(); }
  int composingStart() { Span s = span(COMPOSING); return s == null ? -1 : s.start; }
  int composingEnd() { Span s = span(COMPOSING); return s == null ? -1 : s.end; }
  void compose(int from, int to) { if (from < 0 || from == to) removeSpan(COMPOSING); else set(COMPOSING, from, to, 0x121); spansChanged(); }
  private void removeSpan(Object what) { spans.removeIf(span -> span.what == what); }

  /** Replace a range as Editable.replace does, telling filters, watcher spans and the view. */
  /** Every edit is one call of the replace a subclass may override, as on a phone. */
  void change(Vm vm, Obj self, int from, int to, Object source, int first, int last) {
    if (self.type.equals(BUILDER)) edit(vm, self, from, to, source, first, last);
    else vm.call(self, "replace", "(IILjava/lang/CharSequence;II)" + BUILDER, from, to, source, first, last);
  }

  void edit(Vm vm, Obj self, int from, int to, Object source, int first, int last) {
    if (from < 0 || to < from || to > length()) throw new Vm.Thrown(new IndexOutOfBoundsException("replace (" + from + " ... " + to + ") for length " + length()));
    if (filters != null) for (Object filter : filters) {
      Object out = vm.call(filter, "filter", "(Ljava/lang/CharSequence;IILandroid/text/Spanned;II)Ljava/lang/CharSequence;", source, first, last, self, from, to);
      if (out != null) { source = out; first = 0; last = out.toString().length(); }
    }
    int before = to - from, count = last - first;
    if (before == 0 && count == 0) return;
    List<Span> texts = watching(vm, "Landroid/text/TextWatcher;");
    if (watchers != null) for (Watcher w : List.copyOf(watchers)) w.before(from, before, count);
    for (Span s : texts) vm.call(s.what, "beforeTextChanged", "(Ljava/lang/CharSequence;III)V", self, from, before, count);
    int oldStart = start, oldEnd = end;
    replace(from, to, source, first, last);
    for (Span s : texts) vm.call(s.what, "onTextChanged", "(Ljava/lang/CharSequence;III)V", self, from, before, count);
    if (watchers != null) for (Watcher w : List.copyOf(watchers)) w.changed(from, before, count);
    for (Span s : texts) vm.call(s.what, "afterTextChanged", "(Landroid/text/Editable;)V", self);
    if (watchers != null) for (Watcher w : List.copyOf(watchers)) {
      w.after();
      if (start != oldStart || end != oldEnd) w.selection(start, end);
    }
  }
  private List<Span> watching(Vm vm, String type) {
    List<Span> out = new ArrayList<>();
    for (Span s : spans) if (s.what instanceof Obj && vm.isInstance(s.what, type)) out.add(s);
    return out;
  }
  private void tell(Vm vm, Obj self, Object what, String event, Object... at) {
    if (what instanceof Obj) for (Span s : watching(vm, "Landroid/text/SpanWatcher;")) if (s.what != what) {
      Object[] args = new Object[at.length + 2];
      args[0] = self;
      args[1] = what;
      System.arraycopy(at, 0, args, 2, at.length);
      vm.call(s.what, event, "(Landroid/text/Spannable;Ljava/lang/Object;" + "I".repeat(at.length) + ")V", args);
    }
    spansChanged();
  }

  static Obj spannable(Vm vm, Object source, String type) { return create(vm, type, source, 0, source.toString().length()); }
  static boolean spanned(Object text) { return of(text) != null; }

  record Span(Object what, int start, int end, int flags) {}

  Span span(Object what) {
    for (Span span : spans) if (span.what == what) return span;
    return null;
  }

  private void set(Object what, int from, int to, int flags) {
    if (from < 0 || to < from || to > text.length())
      throw new Vm.Thrown(new IndexOutOfBoundsException("setSpan (" + from + " ... " + to + ") for length " + text.length()));
    if (from == to && (flags & 0x33) == 0x21) return; // Exclusive spans cannot be empty.
    Span next = new Span(what, from, to, flags);
    for (int i = 0; i < spans.size(); i++) if (spans.get(i).what == what) { spans.set(i, next); return; }
    spans.add(next);
  }

  /** Lay a span over a range, open at neither end. */
  void add(Obj what, int from, int to) { set(what, from, to, 0x21); }

  /** Spans touching a range, those with a higher priority first, else in the order they were set. */
  List<Span> spans(Vm vm, int from, int to, String type) {
    List<Span> found = new ArrayList<>();
    for (Span span : spans) {
      if (span.start > to || span.end < from) continue;
      if (span.start != span.end && from != to && (span.start == to || span.end == from)) continue;
      if (type.equals("Ljava/lang/Object;") || vm.isInstance(span.what, type)) found.add(span);
    }
    found.sort((x, y) -> Integer.compare(y.flags >> 16 & 255, x.flags >> 16 & 255));
    return found;
  }

  int next(Vm vm, int from, int limit, String type) {
    for (Span span : spans) {
      if (span.start > from && span.start < limit && (type == null || vm.isInstance(span.what, type))) limit = span.start;
      if (span.end > from && span.end < limit && (type == null || vm.isInstance(span.what, type))) limit = span.end;
    }
    return limit;
  }

  private void copySpans(Object source, int from, int to, int at) {
    GuestText other = of(source);
    if (other == null) return;
    for (Span span : List.copyOf(other.spans)) {
      if (span.what == COMPOSING || span.start > to || span.end < from) continue;
      set(span.what, Math.max(span.start, from) - from + at, Math.min(span.end, to) - from + at, span.flags);
    }
  }

  static Obj create(Vm vm, String type, Object source, int from, int to) {
    Obj result = vm.allocate(type);
    GuestText value = new GuestText();
    value.text.append(source.toString(), from, to);
    value.copySpans(source, from, to, 0);
    result.data = value;
    return result;
  }

  @Override public String toString() { return text.toString(); }
  public int length() { return text.length(); }
  public char charAt(int i) { return text.charAt(i); }
  public CharSequence subSequence(int i, int j) { return text.substring(i, j); }

  private static int move(int i, int from, int to, int length) {
    return i < from ? i : i <= to ? from + length : i + length - (to - from);
  }

  private void replace(int from, int to, String value) {
    text.replace(from, to, value);
    int n = value.length();
    start = move(start, from, to, n);
    end = move(end, from, to, n);
    if (from != to) spans.removeIf(span -> span.start >= from && span.end <= to && (span.flags & 0x33) == 0x21);
    spans.replaceAll(span -> {
      // A mark stays before text inserted at it, and a point moves after it.
      int first = from == to && span.start == from && (span.flags & 0x30) == 0x10 ? span.start : move(span.start, from, to, n);
      int last = from == to && span.end == from && (span.flags & 3) == 1 ? span.end : move(span.end, from, to, n);
      return new Span(span.what, first, Math.max(first, last), span.flags);
    });
  }

  private void replace(int from, int to, Object source, int first, int last) {
    replace(from, to, source.toString().substring(first, last));
    copySpans(source, first, last, from);
  }

  static Object invoke(Vm vm, String owner, Obj self, String method, Object[] a) {
    if (method.equals("valueOf(Ljava/lang/CharSequence;)" + owner))
      return a[0] instanceof Obj o && o.type.equals(owner) ? o : create(vm, owner, a[0], 0, a[0].toString().length());
    if (!owner.equals(INPUT) && method.startsWith("<init>(")) {
      GuestText value = new GuestText();
      if (a.length > 0) {
        String source = a[0].toString();
        int from = a.length == 3 ? (int) a[1] : 0, to = a.length == 3 ? (int) a[2] : source.length();
        value.text.append(source, from, to);
        value.copySpans(a[0], from, to, 0);
      }
      self.data = value;
      return null;
    }
    GuestText value = of(self == null && a.length != 0 ? a[0] : self);
    if (method.equals("getSelectionStart(Ljava/lang/CharSequence;)I")) return value == null ? -1 : value.start;
    if (method.equals("getSelectionEnd(Ljava/lang/CharSequence;)I")) return value == null ? -1 : value.end;
    if (value == null) throw new UnsupportedOperationException(owner + "." + method);
    if (owner.equals(SELECTION) && a.length == 2 && a[1] instanceof Obj layout) {
      // extendLeft, extendRight, extendUp, extendDown, moveLeft, moveRight, moveUp and moveDown
      boolean extend = method.startsWith("extend");
      String way = method.substring(extend ? 6 : 4, method.indexOf('('));
      int at = value.end, line = (int) vm.call(layout, "getLineForOffset", "(I)I", Math.max(0, at)), to = at;
      if (!extend && value.start != value.end && (way.equals("Left") || way.equals("Right"))) {
        to = way.equals("Left") ? Math.min(value.start, value.end) : Math.max(value.start, value.end);
        value.select(to, to);
        return 1;
      }
      switch (way) {
        case "Left" -> to = (int) vm.call(layout, "getOffsetToLeftOf", "(I)I", at);
        case "Right" -> to = (int) vm.call(layout, "getOffsetToRightOf", "(I)I", at);
        case "Up", "Down" -> {
          int next = line + (way.equals("Up") ? -1 : 1);
          if (next < 0) to = 0;
          else if (next >= (int) vm.call(layout, "getLineCount", "()I")) to = value.length();
          else to = (int) vm.call(layout, "getOffsetForHorizontal", "(IF)I", next, vm.call(layout, "getPrimaryHorizontal", "(I)F", at));
        }
        default -> throw new UnsupportedOperationException(owner + "." + method);
      }
      boolean moved = to != at;
      value.select(extend ? value.start : to, to);
      return moved ? 1 : 0;
    }
    switch (method) {
      case "selectAll(Landroid/text/Spannable;)V" -> value.select(0, value.length());
      case "extendSelection(Landroid/text/Spannable;I)V" -> value.select(value.start, (int) a[1]);
      case "setFilters([Landroid/text/InputFilter;)V" -> value.filters = (Object[]) a[0];
      case "getFilters()[Landroid/text/InputFilter;" -> {
        return value.filters != null ? value.filters : Interpreter.newArray(vm, "[Landroid/text/InputFilter;", 0);
      }
      case "getTextWatcherDepth()I" -> { return 0; }
      case "getComposingSpanStart(Landroid/text/Spannable;)I", "getComposingSpanEnd(Landroid/text/Spannable;)I" -> {
        Span span = value.span(COMPOSING);
        return span == null ? -1 : method.startsWith("getComposingSpanStart") ? span.start : span.end;
      }
      case "setComposingSpans(Landroid/text/Spannable;)V", "setComposingSpans(Landroid/text/Spannable;II)V" -> {
        int from = a.length == 1 ? 0 : (int) a[1];
        int to = a.length == 1 ? value.length() : (int) a[2];
        java.util.Objects.checkFromToIndex(from, to, value.length());
        value.spans.replaceAll(span -> span.start >= to || span.end <= from ? span :
            new Span(span.what, span.start, span.end, (span.flags & ~0x33) | 0x121));
        value.set(COMPOSING, from, to, 0x121);
      }
      case "removeComposingSpans(Landroid/text/Spannable;)V" -> value.spans.removeIf(span -> (span.flags & 256) != 0);
      case "setSelection(Landroid/text/Spannable;I)V", "setSelection(Landroid/text/Spannable;II)V" -> {
        int from = (int) a[1], to = (int) a[a.length - 1];
        if (from < 0 || to < 0 || from > value.length() || to > value.length())
          throw new Vm.Thrown(new IndexOutOfBoundsException("setSpan (" + from + " ... " + to + ") ends beyond length " + value.length()));
        value.select(from, to);
      }
      case "removeSelection(Landroid/text/Spannable;)V" -> value.select(-1, -1);
      case "length()I" -> { return value.length(); }
      case "charAt(I)C" -> { return (int) value.charAt((int) a[0]); }
      case "subSequence(II)Ljava/lang/CharSequence;" -> {
        java.util.Objects.checkFromToIndex((int) a[0], (int) a[1], value.length());
        return value.spans.isEmpty() ? value.subSequence((int) a[0], (int) a[1]) : create(vm, self.type, self, (int) a[0], (int) a[1]);
      }
      case "getSpans(IILjava/lang/Class;)[Ljava/lang/Object;" -> {
        String type = a[2] == null ? "Ljava/lang/Object;" : ((Vm.Type) a[2]).descriptor();
        var found = value.spans(vm, (int) a[0], (int) a[1], type);
        found.removeIf(span -> span.what == COMPOSING);
        Object[] result = (Object[]) Interpreter.newArray(vm, "[" + type, found.size());
        for (int i = 0; i < result.length; i++) result[i] = found.get(i).what;
        return result;
      }
      case "nextSpanTransition(IILjava/lang/Class;)I" -> {
        return value.next(vm, (int) a[0], (int) a[1], a[2] == null ? null : ((Vm.Type) a[2]).descriptor());
      }
      case "getChars(II[CI)V" -> value.text.getChars((int) a[0], (int) a[1], (char[]) a[2], (int) a[3]);
      case "clearSpans()V" -> value.spans.clear();
      case "toString()Ljava/lang/String;" -> { return value.toString(); }
      case "clear()V" -> value.change(vm, self, 0, value.length(), "", 0, 0);
      case "setSpan(Ljava/lang/Object;III)V" -> {
        Span old = value.span(a[0]);
        value.set(a[0], (int) a[1], (int) a[2], (int) a[3]);
        if (old == null) value.tell(vm, self, a[0], "onSpanAdded", a[1], a[2]);
        else value.tell(vm, self, a[0], "onSpanChanged", old.start, old.end, a[1], a[2]);
      }
      case "removeSpan(Ljava/lang/Object;)V" -> {
        Span old = value.span(a[0]);
        if (old == null) return null;
        value.removeSpan(a[0]);
        value.tell(vm, self, a[0], "onSpanRemoved", old.start, old.end);
      }
      case "getSpanStart(Ljava/lang/Object;)I", "getSpanEnd(Ljava/lang/Object;)I", "getSpanFlags(Ljava/lang/Object;)I" -> {
        Span span = value.span(a[0]);
        if (method.startsWith("getSpanFlags")) return span == null ? 0 : span.flags;
        return span == null ? -1 : method.startsWith("getSpanStart") ? span.start : span.end;
      }
      case "append(C)" + BUILDER, "append(C)Landroid/text/Editable;", "append(C)Ljava/lang/Appendable;" -> {
        value.change(vm, self, value.length(), value.length(), String.valueOf((char) (int) a[0]), 0, 1);
        return self;
      }
      case "append(Ljava/lang/CharSequence;)" + BUILDER, "append(Ljava/lang/CharSequence;)Landroid/text/Editable;",
           "append(Ljava/lang/CharSequence;)Ljava/lang/Appendable;" -> {
        value.change(vm, self, value.length(), value.length(), a[0], 0, a[0].toString().length());
        return self;
      }
      case "append(Ljava/lang/CharSequence;II)" + BUILDER, "append(Ljava/lang/CharSequence;II)Landroid/text/Editable;",
           "append(Ljava/lang/CharSequence;II)Ljava/lang/Appendable;" -> {
        value.change(vm, self, value.length(), value.length(), a[0], (int) a[1], (int) a[2]);
        return self;
      }
      case "append(Ljava/lang/CharSequence;Ljava/lang/Object;I)" + BUILDER -> {
        int from = value.length();
        value.change(vm, self, from, from, a[0], 0, a[0].toString().length());
        value.set(a[1], from, value.length(), (int) a[2]);
        value.spansChanged();
        return self;
      }
      case "replace(IILjava/lang/CharSequence;)" + BUILDER, "replace(IILjava/lang/CharSequence;)Landroid/text/Editable;" -> {
        value.change(vm, self, (int) a[0], (int) a[1], a[2], 0, a[2].toString().length());
        return self;
      }
      case "replace(IILjava/lang/CharSequence;II)" + BUILDER, "replace(IILjava/lang/CharSequence;II)Landroid/text/Editable;" -> {
        value.edit(vm, self, (int) a[0], (int) a[1], a[2], (int) a[3], (int) a[4]);
        return self;
      }
      case "insert(ILjava/lang/CharSequence;)" + BUILDER, "insert(ILjava/lang/CharSequence;)Landroid/text/Editable;" -> {
        value.change(vm, self, (int) a[0], (int) a[0], a[1], 0, a[1].toString().length());
        return self;
      }
      case "insert(ILjava/lang/CharSequence;II)" + BUILDER, "insert(ILjava/lang/CharSequence;II)Landroid/text/Editable;" -> {
        value.change(vm, self, (int) a[0], (int) a[0], a[1], (int) a[2], (int) a[3]);
        return self;
      }
      case "delete(II)" + BUILDER, "delete(II)Landroid/text/Editable;" -> { value.change(vm, self, (int) a[0], (int) a[1], "", 0, 0); return self; }
      default -> throw new UnsupportedOperationException(owner + "." + method);
    }
    return null;
  }
}
