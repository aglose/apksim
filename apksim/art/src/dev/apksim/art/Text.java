package dev.apksim.art;

import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;
import java.util.ArrayList;
import java.util.List;

/** android.widget.TextView: text buffers, layout, compound drawables, selection and editing. */
class Text extends Widget implements GuestText.Watcher {
  static final String CHARS = "Ljava/lang/CharSequence;", DRAWABLE = "Landroid/graphics/drawable/Drawable;";
  static final String BUFFER = "Landroid/widget/TextView$BufferType;", CUT = "Landroid/text/TextUtils$TruncateAt;";
  private static final int WIDE = 1 << 20;

  Object buf = "", hintValue, shown = "", imeActionLabel, privateIme;
  String bufferType = "NORMAL";
  final Obj paint;
  final Ink ink;
  Obj textColors, hintColors, linkColors, layout, hintLayout;
  int curColor = 0xff000000, curHint = 0xff808080, highlight = 0x6633b5e5;
  // Heights and widths count lines or ems when the mode says so, else pixels.
  int maxHeightV = Integer.MAX_VALUE, minHeightV, maxWidthV = Integer.MAX_VALUE, minWidthV;
  boolean maxByLines = true, minByLines = true, maxByEms, minByEms;
  boolean singleLine, scrollsWide, includePad = true, selectable, cursorVisible = true, fallbackSpacing = true, freezes;
  String cut;
  float spacingMultiply = 1, spacingAdd;
  int marqueeLimit = 3, inputType, imeOptions, actionId, autoLink, breakStrategy, hyphenation, justify;
  final Obj[] sides = new Obj[4]; // left, top, right, bottom
  private Obj startSide, endSide;
  int sidePadding;
  Obj sideTint, sideMode;
  Object transform, movement, keys, editorListener, editableFactory, spannableFactory, selectionMode, insertionMode;
  List<Object> listeners;
  Object[] filters;
  boolean linksClickable = true, selectAllOnFocus, focusByMovement, keyListenerSet, highlightDirty = true;
  int autoMin = 24, autoMax = 224, autoStep = 2, autoMode;
  int[] autoSizes;
  private boolean autoNeeded;
  private Obj cursorDrawable;
  private int anchor = -1;
  Object extras;
  private boolean restoring;

  final boolean edit = role.equals("EditText") || role.equals("AutoCompleteTextView");
  String text = "", hint = "";
  boolean password, allCaps;

  Text(Vm vm, Obj peer) {
    super(vm, peer);
    paint = vm.construct(TextLayouts.PAINT);
    ink = (Ink) paint.data;
    ink.aa = true;
    ink.textSize = 28;
    skipDraw = false;
    gravity = 0x800033;
    SpanTypes.put(paint, "density", Float.floatToIntBits(2));
  }

  @Override int defaultStyle() { return role.equals("Button") ? A.buttonStyle : A.textViewStyle; }
  @Override Object getAccessibilityClassName() { return role.equals("Button") ? "android.widget.Button" : "android.widget.TextView"; }

  // ---------------------------------------------------------------- attributes

  @Override void styled(Attrs a) {
    super.styled(a);
    int appearance = a.res(A.textAppearance, 0);
    Look look = new Look();
    if (appearance != 0) look.read(Attrs.style(vm, (Obj) context, appearance));
    look.read(a);
    apply(look);
    if (textColors == null) setTextColor(Colors.single(0xff000000));
    if (hintColors == null) setHintTextColor(Colors.single(0xff808080));
    sidePadding = a.px(A.drawablePadding, 0);
    sideTint = a.colors(A.drawableTint);
    if (a.has(A.drawableTintMode)) sideMode = tintMode(a.i(A.drawableTintMode, -1));
    Obj left = a.drawable(A.drawableLeft), top = a.drawable(A.drawableTop), right = a.drawable(A.drawableRight), bottom = a.drawable(A.drawableBottom);
    Obj start = a.drawable(A.drawableStart), end = a.drawable(A.drawableEnd);
    if (left != null || top != null || right != null || bottom != null) setCompoundDrawablesWithIntrinsicBounds(left, top, right, bottom);
    if (start != null || end != null) setCompoundDrawablesRelativeWithIntrinsicBounds(start, top, end, bottom);
    int g = a.i(A.gravity, -1);
    if (g != -1) setGravity(g);
    if (a.has(A.maxLines)) setMaxLines(a.i(A.maxLines, -1));
    if (a.has(A.maxHeight)) setMaxHeight(a.px(A.maxHeight, -1));
    if (a.has(A.lines)) setLines(a.i(A.lines, -1));
    if (a.has(A.height)) setHeight(a.px(A.height, -1));
    if (a.has(A.minLines)) setMinLines(a.i(A.minLines, -1));
    if (a.has(A.minHeight)) setMinHeight(a.px(A.minHeight, -1));
    if (a.has(A.maxEms)) setMaxEms(a.i(A.maxEms, -1));
    if (a.has(A.maxWidth)) setMaxWidth(a.px(A.maxWidth, -1));
    if (a.has(A.ems)) setEms(a.i(A.ems, -1));
    if (a.has(A.width)) setWidth(a.px(A.width, -1));
    if (a.has(A.minEms)) setMinEms(a.i(A.minEms, -1));
    if (a.has(A.minWidth)) setMinWidth(a.px(A.minWidth, -1));
    includePad = a.b(A.includeFontPadding, true);
    spacingAdd = a.f(A.lineSpacingExtra, 0);
    spacingMultiply = a.f(A.lineSpacingMultiplier, 1);
    if (a.has(A.lineHeight)) setLineHeight(a.px(A.lineHeight, 0));
    highlight = a.color(A.textColorHighlight, highlight);
    Obj link = a.colors(A.textColorLink);
    if (link != null) setLinkTextColor(link);
    linksClickable = a.b(A.linksClickable, true);
    autoLink = a.i(A.autoLink, 0);
    selectAllOnFocus = a.b(A.selectAllOnFocus, false);
    cursorVisible = a.b(A.cursorVisible, true);
    cursorDrawable = a.drawable(A.textCursorDrawable);
    handleIds = new int[]{a.res(A.textSelectHandle, 0), a.res(A.textSelectHandleLeft, 0), a.res(A.textSelectHandleRight, 0)};
    imeOptions = a.i(A.imeOptions, 0);
    imeActionLabel = a.text(A.imeActionLabel);
    actionId = a.i(A.imeActionId, 0);
    privateIme = a.string(A.privateImeOptions);
    freezes = a.b(A.freezesText, false);
    justify = a.i(A.justificationMode, 0);
    breakStrategy = a.i(A.breakStrategy, 0);
    hyphenation = a.i(A.hyphenationFrequency, 0);
    autoMode = a.i(A.autoSizeTextType, 0);
    autoMin = a.px(A.autoSizeMinTextSize, 24);
    autoMax = a.px(A.autoSizeMaxTextSize, 224);
    autoStep = Math.max(1, a.px(A.autoSizeStepGranularity, 2));
    int presets = a.res(A.autoSizePresetSizes, 0);
    if (presets != 0) {
      var sizes = vm.resources.array(presets);
      autoSizes = java.util.Arrays.stream(sizes).mapToInt(v -> Attrs.round(Resources.pixels(v.data()))).sorted().toArray();
    }
    int type = a.i(A.inputType, 0);
    boolean single = a.b(A.singleLine, false);
    int ellipsis = a.i(A.ellipsize, -1);
    boolean editable = a.b(A.editable, editsByDefault());
    if (type != 0) {
      inputType = type;
      keys = TextMethods.listener(vm, type);
      single |= !multiline(type);
    } else if (a.has(A.digits)) { keys = TextMethods.digits(vm, a.string(A.digits)); inputType = 1; }
    else if (a.b(A.password, false)) { inputType = 0x81; keys = TextMethods.listener(vm, inputType); single = true; }
    else if (a.i(A.numeric, 0) != 0) { inputType = 2 | (a.i(A.numeric, 0) & 6) << 11; keys = TextMethods.listener(vm, inputType); }
    else if (a.b(A.phoneNumber, false)) { inputType = 3; keys = TextMethods.listener(vm, 3); }
    else if (editable) {
      inputType = 1;
      keys = TextMethods.listener(vm, 1);
      if (!single && !a.has(A.singleLine)) inputType |= 0x20000;
    }
    selectable = a.b(A.textIsSelectable, false);
    if (keys != null || selectable) { if (movement == null) movement = editable || keys != null ? TextMethods.arrows(vm) : TextMethods.arrows(vm); }
    if (keys != null) editingFocus(a);
    if (single) applySingle(true, !a.has(A.maxLines), true);
    if (ellipsis < 0 && single && keys == null) ellipsis = 3;
    switch (ellipsis) {
      case 1 -> cut = "START";
      case 2 -> cut = "MIDDLE";
      case 3 -> cut = "END";
      case 4 -> cut = "MARQUEE";
      default -> {}
    }
    if (password(inputType)) setTransformationMethod(TextMethods.password(vm));
    else if (look.caps) setAllCaps(true);
    int max = a.i(A.maxLength, -1);
    if (max >= 0) filters = (Object[]) Interpreter.newArray(vm, "[Landroid/text/InputFilter;", 1);
    if (max >= 0) Interpreter.arrayPut(vm, filters, 0, TextMethods.length(vm, max));
    if (editable) bufferType = "EDITABLE";
    else bufferType = switch (a.i(A.bufferType, 0)) { case 1 -> "SPANNABLE"; case 2 -> "EDITABLE"; default -> "NORMAL"; };
    Object hint = a.text(A.hint);
    if (hint != null) setHint(hint);
    Object value = a.text(A.text);
    initial = true;
    text(value == null ? "" : value, bufferType);
    initial = false;
    if (selectable) setTextIsSelectable(true);
    if (edit) this.edit();
  }
  private boolean initial;
  boolean editsByDefault() { return false; }
  void edit() {}
  private void editingFocus(Attrs a) {
    focusable = a.b(A.focusable, true);
    focusInTouch = focusable;
    focusAuto = false;
    clickable = a.b(A.clickable, true);
    longClickable = a.b(A.longClickable, true);
  }
  static boolean multiline(int type) { return (type & 0x2000f) == 0x20001; }
  static boolean password(int type) {
    int kind = type & 0xfff;
    return kind == 0x81 || kind == 0xe1 || kind == 0x12;
  }

  /** The text attributes that a TextAppearance and the view itself can both give. */
  static final class Look {
    Obj color, hint, link, typeface;
    int size = -1, style = -1, weight = -1, highlight;
    boolean caps, hasCaps;
    Boolean elegant, fallback;
    Float spacing;
    String features, family, variation;
    int font;
    int shadowColor;
    float dx, dy, radius;
    int kind = -1;

    void read(Attrs a) {
      Obj c = a.colors(A.textColor);
      if (c != null) color = c;
      c = a.colors(A.textColorHint);
      if (c != null) hint = c;
      c = a.colors(A.textColorLink);
      if (c != null) link = c;
      size = a.px(A.textSize, size);
      style = a.i(A.textStyle, style);
      weight = a.i(A.textFontWeight, weight);
      kind = a.i(A.typeface, kind);
      if (a.has(A.fontFamily)) {
        var family = a.get(A.fontFamily);
        font = family.id() != 0 && family.id() >>> 24 != 1 && family.text() != null && family.text().startsWith("res/") ? family.id() : 0;
        this.family = font != 0 ? null : family.text();
      }
      if (a.has(A.textAllCaps)) { caps = a.b(A.textAllCaps, false); hasCaps = true; }
      if (a.has(A.letterSpacing)) spacing = a.f(A.letterSpacing, 0);
      if (a.has(A.fontFeatureSettings)) features = a.string(A.fontFeatureSettings);
      if (a.has(A.elegantTextHeight)) elegant = a.b(A.elegantTextHeight, false);
      if (a.has(A.fallbackLineSpacing)) fallback = a.b(A.fallbackLineSpacing, true);
      if (a.has(A.fontVariationSettings)) variation = a.string(A.fontVariationSettings);
      if (a.has(A.shadowColor)) shadowColor = a.color(A.shadowColor, 0);
      dx = a.f(A.shadowDx, dx);
      dy = a.f(A.shadowDy, dy);
      radius = a.f(A.shadowRadius, radius);
    }
  }
  private void apply(Look l) {
    if (l.color != null) setTextColor(l.color);
    if (l.hint != null) setHintTextColor(l.hint);
    if (l.link != null) setLinkTextColor(l.link);
    if (l.size >= 0) ink.textSize = l.size;
    if (l.spacing != null) ink.letterSpacing = l.spacing;
    if (l.features != null) ink.features = l.features;
    if (l.radius > 0 || l.shadowColor != 0) setShadowLayer(l.radius, l.dx, l.dy, l.shadowColor);
    typeface(face(l, ink.typeface));
    if (l.elegant != null) ink.elegant = l.elegant;
    if (l.variation != null) setFontVariationSettings(l.variation);
    if (l.fallback != null) fallbackSpacing = l.fallback;
    if (l.hasCaps && l.caps) allCaps = true;
    relayout();
  }
  /** The typeface a look asks for, or null for the one the view has. */
  final Obj face(Look l, Obj has) {
    if (l.font == 0 && l.family == null && l.style < 0 && l.weight < 0 && l.kind <= 0) return has;
    Obj base = null;
    String named = l.family != null ? l.family : l.kind == 2 ? "serif" : l.kind == 3 ? "monospace" : l.kind > 0 ? "sans-serif" : null;
    if (l.font != 0) base = TextMethods.font(vm, l.font);
    else if (named != null) base = (Obj) vm.callStatic(Typefaces.TYPE, "create", "(Ljava/lang/String;I)" + Typefaces.TYPE, named, 0);
    int style = Math.max(0, l.style);
    if (l.weight >= 0) return (Obj) vm.callStatic(Typefaces.TYPE, "create", "(" + Typefaces.TYPE + "IZ)" + Typefaces.TYPE, base, l.weight, (style & 2) != 0 ? 1 : 0);
    return style > 0 ? (Obj) vm.callStatic(Typefaces.TYPE, "create", "(" + Typefaces.TYPE + "I)" + Typefaces.TYPE, base, style) : base;
  }
  void setTextAppearance(int style) {
    Look look = new Look();
    look.read(Attrs.style(vm, (Obj) context, style));
    apply(look);
    if (look.hasCaps) setAllCaps(look.caps);
  }
  void setTextAppearance(Obj context, int style) { setTextAppearance(style); }

  // ---------------------------------------------------------------- text

  Object getText() { return buf; }
  Obj getEditableText() { return buf instanceof Obj o && o.type.equals(GuestText.BUILDER) ? o : null; }
  GuestText chars() { return GuestText.of(buf); }
  int length() { return buf.toString().length(); }

  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setText(Object v) {
    String d = "(" + CHARS + BUFFER + ")V";
    if (has("setText", d)) up("setText", d, v, enumOf(vm, BUFFER, bufferType)); else text(v, bufferType);
  }
  @Hosts.Sig("(Ljava/lang/CharSequence;Landroid/widget/TextView$BufferType;)") void setText(Object v, Obj type) { text(v, (String) type.data); }
  void setText(int id) { if (has("setText", "(" + CHARS + ")V")) up("setText", "(" + CHARS + ")V", string(id)); else setText(string(id)); }
  void setText(int id, Obj type) { setText(string(id), type); }
  @Hosts.Sig("([CII)") void setText(char[] v, int from, int n) { setText(new String(v, from, n)); }
  final Object string(int id) {
    return Contexts.within(vm, (Obj) context, () -> vm.resources.lookup(null, "getText(I)Ljava/lang/CharSequence;", new Object[]{id}));
  }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setTextKeepState(Object v) {
    int from = getSelectionStart(), to = getSelectionEnd();
    setText(v);
    if (from >= 0 && chars() != null) chars().select(Math.min(from, length()), Math.min(to, length()));
  }

  @Hosts.Sig("(Ljava/lang/CharSequence;Landroid/widget/TextView$BufferType;)") void setTextKeepState(Object v, Obj type) {
    int from = getSelectionStart(), to = getSelectionEnd();
    setText(v, type);
    if (from >= 0 && chars() != null) chars().select(Math.min(from, length()), Math.min(to, length()));
  }
  boolean getDefaultEditable() { return false; }
  Object getDefaultMovementMethod() { return null; }
  boolean onPreDraw() {
    if (layout == null) assume(Math.max(0, inner(width)));
    int at = getSelectionEnd();
    if (!reveal) {} // only the layout was wanted
    else if (movement == null) bringTextIntoView();
    else if (at >= 0) bringPointIntoView(at);
    else if ((gravity & 0x70) == 0x50) bringPointIntoView(length());
    reveal = false;
    vm.call(vm.call(peer, "getViewTreeObserver", OBSERVER), "removeOnPreDrawListener", PRE_DRAW, peer);
    awaited = false;
    return true;
  }
  private static final String OBSERVER = "()Landroid/view/ViewTreeObserver;", PRE_DRAW = "(Landroid/view/ViewTreeObserver$OnPreDrawListener;)V";
  private boolean awaited;
  /** The next frame scrolls to the cursor, or to the start of a text without one, focused or not. */
  private boolean reveal;
  private void reveal() { reveal = true; await(); }
  /** A moved cursor gives a text its layout by the next frame, even in a view that is not shown. */
  private void await() {
    if (layout != null && !reveal || awaited) return;
    awaited = true;
    vm.call(vm.call(peer, "getViewTreeObserver", OBSERVER), "addOnPreDrawListener", PRE_DRAW, peer);
  }
  boolean onPrivateIMECommand(String action, Obj data) { return false; }
  int getTotalPaddingStart() { return rtl() ? getTotalPaddingRight() : getTotalPaddingLeft(); }
  int getTotalPaddingEnd() { return rtl() ? getTotalPaddingLeft() : getTotalPaddingRight(); }
  Object getMinimumFontMetrics() { return null; }
  boolean isLocalePreferredLineHeightForMinimumUsed() { return false; }
  boolean getShiftDrawingOffsetForStartOverhang() { return false; }

  final void text(Object v, String type) {
    if (v == null) v = "";
    int before = buf.toString().length();
    if (filters != null) for (Object filter : filters) {
      Object out = vm.call(filter, "filter", "(" + CHARS + "II" + "Landroid/text/Spanned;II)" + CHARS, v, 0, v.toString().length(),
          TextMethods.empty(vm), 0, 0);
      if (out != null) v = out;
    }
    boolean watched = listeners != null && !listeners.isEmpty();
    if (watched) for (Object o : List.copyOf(listeners))
      vm.call(o, "beforeTextChanged", "(" + CHARS + "III)V", buf, 0, before, v.toString().length());
    if (chars() != null && chars().watchers != null) chars().watchers.remove(this);
    if (type.equals("EDITABLE") || keys != null || watched) {
      v = editableFactory != null ? vm.call(editableFactory, "newEditable", "(" + CHARS + ")Landroid/text/Editable;", v)
          : GuestText.spannable(vm, v, GuestText.BUILDER);
    } else if (type.equals("SPANNABLE") || movement != null)
      v = spannableFactory != null ? vm.call(spannableFactory, "newSpannable", "(" + CHARS + ")Landroid/text/Spannable;", v)
          : GuestText.spannable(vm, v, GuestText.SPANNABLE);
    else v = GuestText.spanned(v) ? v instanceof Obj o && o.type.equals(GuestText.SPANNED) ? v : GuestText.spannable(vm, v, GuestText.SPANNED) : v.toString();
    if (autoLink != 0) {
      Object linked = TextMethods.link(vm, v, autoLink);
      if (linked != null) {
        v = linked;
        if (linksClickable && movement == null && !selectable) setMovementMethod(TextMethods.links(vm));
      }
    }
    bufferType = type;
    buf = v;
    text = v.toString();
    GuestText live = chars();
    if (live != null && !(v instanceof Obj o && o.type.equals(GuestText.SPANNED))) {
      if (live.watchers == null) live.watchers = new ArrayList<>();
      live.watchers.add(this);
      live.filters = typing();
      if (movement != null && live.selectionStart() < 0 && edit) live.select(0, 0);
    }
    retransform();
    resized(false);
    told(0, before, text.length());
    if (watched) after();
  }
  private void told(int start, int before, int count) {
    if (listeners != null) for (Object o : List.copyOf(listeners)) vm.call(o, "onTextChanged", "(" + CHARS + "III)V", buf, start, before, count);
    if (has("onTextChanged", "(" + CHARS + "III)V")) up("onTextChanged", "(" + CHARS + "III)V", buf, start, before, count);
  }
  @Hosts.Sig("(Ljava/lang/CharSequence;III)") void onTextChanged(Object v, int start, int before, int count) {}

  // Edits made in place, by the user or the app.
  @Hosts.Internal @Override public void before(int start, int count, int after) {
    if (listeners != null) for (Object o : List.copyOf(listeners)) vm.call(o, "beforeTextChanged", "(" + CHARS + "III)V", buf, start, count, after);
  }
  @Hosts.Internal @Override public void changed(int start, int before, int count) {
    text = buf.toString();
    retransform();
    resized(true);
    if (getSelectionEnd() >= 0 || (gravity & 0x70) == 0x50) reveal();
    told(start, before, count);
  }
  @Hosts.Internal @Override public void after() {
    if (listeners != null) for (Object o : List.copyOf(listeners)) vm.call(o, "afterTextChanged", "(Landroid/text/Editable;)V", buf);
  }
  @Hosts.Internal @Override public void spans() { if (!noInvalidate) resized(true); }
  @Hosts.Internal @Override public void selection(int start, int end) {
    String d = "(II)V";
    if (has("onSelectionChanged", d)) up("onSelectionChanged", d, start, end); else onSelectionChanged(start, end);
    invalidate();
    if (end >= 0) reveal(); else await();
  }
  void onSelectionChanged(int start, int end) { happened(0x2000); }

  void addTextChangedListener(Object o) { if (listeners == null) listeners = new ArrayList<>(); listeners.add(o); }
  void removeTextChangedListener(Object o) { if (listeners != null) listeners.removeIf(x -> x == o); }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void append(Object v) { append(v, 0, v.toString().length()); }
  @Hosts.Sig("(Ljava/lang/CharSequence;II)") void append(Object v, int from, int to) {
    if (getEditableText() == null) text(buf, "EDITABLE");
    vm.call(buf, "append", "(" + CHARS + "II)Landroid/text/Editable;", v, from, to);
  }

  private void retransform() {
    shown = transform == null ? buf : vm.call(transform, "getTransformation", "(" + CHARS + "Landroid/view/View;)" + CHARS, buf, peer);
    if (shown == null) shown = "";
  }
  /**
   * New text, or an edit of it ({@code live}). A view that has been laid out has its new layout at once, as an app that asks
   * for it right after setText expects, and needs a layout pass only if its size may change.
   */
  private void resized(boolean live) {
    highlightDirty = true;
    boolean wide = lp != null && lp.width == Lp.WRAP && !(maxByEms == minByEms && maxWidthV == minWidthV), had = layout != null && madeFor >= 0;
    int before = had ? (int) vm.call(layout, "getHeight", "()I") : 0;
    layout = null;
    if (autoMode != 0) autoNeeded = true;
    boolean kept = had && (live || lp != null && inner(width) > 0 && !wide && (hintValue == null || hintLayout != null || !text.isEmpty()));
    if (kept) assume(madeFor); else if (getEditableText() != null && getSelectionStart() >= 0) await();
    // A view of fixed size needs no layout pass for new text, nor does one whose text is as tall as before.
    boolean same = kept && !wide && autoMode == 0 && !"MARQUEE".equals(cut) && (hintLayout == null || (int) vm.call(hintLayout, "getHeight", "()I") == before)
        && (int) vm.call(layout, "getHeight", "()I") == before && !isLayoutRequested();
    boolean fixed = lp != null && !wide && lp.height != Lp.WRAP && width > 0;
    if (noInvalidate || !fixed && !same) vRequestLayout();
    else if (autoNeeded) { auto(inner(width), height - vPad("Top") - vPad("Bottom")); assume(inner(width)); }
    invalidate();
  }
  private void relayout() { layout = hintLayout = null; if (autoMode != 0) autoNeeded = true; vRequestLayout(); invalidate(); }

  Object getHint() { return hintValue; }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setHint(Object v) {
    hintValue = v;
    hint = v == null ? "" : v.toString();
    hintLayout = null;
    if (text.isEmpty()) vRequestLayout();
    invalidate();
  }
  void setHint(int id) { setHint(string(id)); }

  Object[] getFilters() { return filters != null ? filters : (Object[]) Interpreter.newArray(vm, "[Landroid/text/InputFilter;", 0); }
  void setFilters(Object[] v) {
    if (v == null) throw new Vm.Thrown(new IllegalArgumentException());
    filters = v;
    if (getEditableText() != null) chars().filters = typing();
  }
  /** What edits of the text pass through: the app's filters, then what the key listener takes. */
  private Object[] typing() {
    if (!(keys instanceof Obj) || !vm.isInstance(keys, "Landroid/text/InputFilter;")) return keys == null ? null : filters;
    int n = filters == null ? 0 : filters.length;
    Object[] all = (Object[]) Interpreter.newArray(vm, "[Landroid/text/InputFilter;", n + 1);
    if (n > 0) System.arraycopy(filters, 0, all, 0, n);
    Interpreter.arrayPut(vm, all, n, keys);
    return all;
  }
  void setEditableFactory(Object f) { editableFactory = f; setText(buf); }
  void setSpannableFactory(Object f) { spannableFactory = f; setText(buf); }

  // ---------------------------------------------------------------- appearance

  Obj getPaint() { return paint; }
  float getTextSize() { return ink.textSize; }
  void setTextSize(float sp) { setTextSize(2, sp); }
  void setTextSize(int unit, float v) {
    if (autoMode != 0) return;
    if (unit < 0 || unit > 5) throw new Vm.Thrown(new IllegalArgumentException("unit " + unit));
    size(Contexts.within(vm, (Obj) context, () -> Resources.units().pixels(unit, v)));
  }
  private void size(float px) { if (px != ink.textSize) { ink.textSize = px; relayout(); } }
  float getTextScaleX() { return ink.scaleX; }
  void setTextScaleX(float v) { if (ink.scaleX != v) { ink.scaleX = v; relayout(); } }
  int getTextSizeUnit() { return 0; }
  Obj getTypeface() { return ink.typeface; }
  void setTypeface(Obj f) { typeface(f); }
  private void typeface(Obj f) { if (ink.typeface != f) { ink.typeface = f; relayout(); } }
  void setTypeface(Obj f, int style) {
    if (style > 0) f = (Obj) vm.callStatic(Typefaces.TYPE, "create", "(" + Typefaces.TYPE + "I)" + Typefaces.TYPE, f, style);
    typeface(f);
  }
  void setTextColor(int argb) { setTextColor(Colors.single(argb)); }
  void setTextColor(Obj list) {
    if (list == null) throw new Vm.Thrown(new NullPointerException());
    textColors = list;
    recolor();
  }
  Obj getTextColors() { return textColors; }
  int getCurrentTextColor() { return curColor; }
  void setHintTextColor(int argb) { setHintTextColor(Colors.single(argb)); }
  void setHintTextColor(Obj list) { hintColors = list; recolor(); }
  Obj getHintTextColors() { return hintColors; }
  int getCurrentHintTextColor() { return curHint; }
  void setLinkTextColor(int argb) { setLinkTextColor(Colors.single(argb)); }
  void setLinkTextColor(Obj list) { linkColors = list; recolor(); }
  Obj getLinkTextColors() { return linkColors; }
  void setHighlightColor(int v) { if (highlight != v) { highlight = v; invalidate(); } }
  int getHighlightColor() { return highlight; }
  private int color(Obj list, int otherwise) {
    return list == null ? otherwise : (int) vm.call(list, "getColorForState", "([II)I", (Object) getDrawableState(), Colors.defaultColor(list));
  }
  private void recolor() {
    int c = color(textColors, 0xff000000), h = color(hintColors, 0xff808080);
    if (linkColors != null) SpanTypes.put(paint, "linkColor", color(linkColors, 0));
    if (c != curColor || h != curHint) { curColor = c; curHint = h; invalidate(); }
  }
  @Override void drawableStateChanged() {
    super.drawableStateChanged();
    if (textColors != null) recolor();
    int[] state = getDrawableState();
    for (Obj d : sides) if (d != null && Drawing.state(vm, d, state)) invalidate();
  }
  @Override void jumpDrawablesToCurrentState() {
    super.jumpDrawablesToCurrentState();
    for (Obj d : sides) if (d != null) vm.call(d, "jumpToCurrentState", "()V");
  }
  @Override boolean verifyDrawable(Obj d) { return super.verifyDrawable(d) || java.util.Arrays.asList(sides).contains(d); }
  void setShadowLayer(float r, float dx, float dy, int color) {
    ink.shadowRadius = r;
    ink.shadowX = dx;
    ink.shadowY = dy;
    ink.shadowColor = color;
    invalidate();
  }
  float getShadowRadius() { return ink.shadowRadius; }
  float getShadowDx() { return ink.shadowX; }
  float getShadowDy() { return ink.shadowY; }
  int getShadowColor() { return ink.shadowColor; }
  int getPaintFlags() { return (int) vm.call(paint, "getFlags", "()I"); }
  void setPaintFlags(int v) { if (getPaintFlags() != v) { vm.call(paint, "setFlags", "(I)V", v); relayout(); } }
  float getLetterSpacing() { return ink.letterSpacing; }
  void setLetterSpacing(float v) { if (ink.letterSpacing != v) { ink.letterSpacing = v; relayout(); } }
  String getFontFeatureSettings() { return ink.features; }
  void setFontFeatureSettings(String v) { ink.features = v; relayout(); }
  String getFontVariationSettings() { return ink.variations; }
  boolean setFontVariationSettings(String v) { vm.call(paint, "setFontVariationSettings", "(Ljava/lang/String;)Z", v); relayout(); return true; }
  void setElegantTextHeight(boolean v) { ink.elegant = v; relayout(); }
  boolean isElegantTextHeight() { return ink.elegant; }
  boolean isAllCaps() { return allCaps; }
  void setAllCaps(boolean v) {
    allCaps = v;
    setTransformationMethod(v ? TextMethods.caps(vm) : null);
  }
  Object getTextLocale() { return vm.call(paint, "getTextLocale", "()Ljava/util/Locale;"); }
  Object getTextLocales() { return vm.call(paint, "getTextLocales", "()Landroid/os/LocaleList;"); }
  void setTextLocale(Object v) { ink.locale = v; relayout(); }
  void setTextLocales(Object v) { ink.locale = v; relayout(); }
  Object getTextMetricsParams() { return vm.call(vm.construct("Landroid/text/PrecomputedText$Params$Builder;", "(Landroid/text/TextPaint;)V", paint), "build", "()Landroid/text/PrecomputedText$Params;"); }
  void setTextMetricsParams(Obj v) { copyPaint((Obj) vm.call(v, "getTextPaint", "()Landroid/text/TextPaint;")); }
  private void copyPaint(Obj from) { vm.call(paint, "set", "(Landroid/text/TextPaint;)V", from); relayout(); }

  int getGravity() { return gravity; }
  void setGravity(int g) {
    if ((g & 0x800007) == 0) g |= 0x800003;
    if ((g & 0x70) == 0) g |= 0x30;
    if (g == gravity) return;
    boolean across = (g & 0x800007) != (gravity & 0x800007);
    gravity = g;
    if (across) {
      layout = hintLayout = null;
      reveal();
    }
    invalidate();
  }
  boolean getIncludeFontPadding() { return includePad; }
  void setIncludeFontPadding(boolean v) { if (includePad != v) { includePad = v; relayout(); } }
  void setLineSpacing(float add, float multiply) { if (add != spacingAdd || multiply != spacingMultiply) { spacingAdd = add; spacingMultiply = multiply; relayout(); } }
  float getLineSpacingExtra() { return spacingAdd; }
  float getLineSpacingMultiplier() { return spacingMultiply; }
  int getLineHeight() { float[] m = Typefaces.metrics(ink); return Math.round((Math.round(m[1]) - Math.round(m[0]) + Math.round(m[4])) * spacingMultiply + spacingAdd); }
  void setLineHeight(int px) {
    float[] m = Typefaces.metrics(ink);
    setLineSpacing(px - (Math.round(m[1]) - Math.round(m[0]) + Math.round(m[4])), 1);
  }
  void setLineHeight(int unit, float v) { setLineHeight(Math.round(v * (unit == 0 ? 1 : 2))); }
  void setFirstBaselineToTopHeight(int px) {
    float[] m = Typefaces.metrics(ink);
    int above = -Math.round(includePad ? m[2] : m[0]);
    if (px > above) setPadding(padLeft, px - above, padRight, padBottom);
  }
  void setLastBaselineToBottomHeight(int px) {
    float[] m = Typefaces.metrics(ink);
    int below = Math.round(includePad ? m[3] : m[1]);
    if (px > below) setPadding(padLeft, padTop, padRight, px - below);
  }
  int getFirstBaselineToTopHeight() { float[] m = Typefaces.metrics(ink); return padTop - Math.round(includePad ? m[2] : m[0]); }
  int getLastBaselineToBottomHeight() { float[] m = Typefaces.metrics(ink); return padBottom + Math.round(includePad ? m[3] : m[1]); }
  void setFallbackLineSpacing(boolean v) { fallbackSpacing = v; relayout(); }
  boolean isFallbackLineSpacing() { return fallbackSpacing; }
  int getBreakStrategy() { return breakStrategy; }
  void setBreakStrategy(int v) { breakStrategy = v; relayout(); }
  int getHyphenationFrequency() { return hyphenation; }
  void setHyphenationFrequency(int v) { hyphenation = v; relayout(); }
  int getJustificationMode() { return justify; }
  void setJustificationMode(int v) { justify = v; relayout(); }
  int lineBreakStyle, lineBreakWord;
  void setLineBreakStyle(int v) { lineBreakStyle = v; relayout(); }
  void setLineBreakWordStyle(int v) { lineBreakWord = v; relayout(); }
  int getLineBreakStyle() { return lineBreakStyle; }
  int getLineBreakWordStyle() { return lineBreakWord; }
  boolean boundsForWidth;
  void setUseBoundsForWidth(boolean v) { boundsForWidth = v; }
  boolean getUseBoundsForWidth() { return boundsForWidth; }

  void setMaxLines(int v) { maxHeightV = v < 0 ? Integer.MAX_VALUE : v; maxByLines = true; relayout(); }
  int getMaxLines() { return maxByLines ? maxHeightV : -1; }
  void setMinLines(int v) { minHeightV = v; minByLines = true; relayout(); }
  int getMinLines() { return minByLines ? minHeightV : -1; }
  void setLines(int v) { maxHeightV = minHeightV = v; maxByLines = minByLines = true; relayout(); }
  void setMaxHeight(int v) { maxHeightV = v; maxByLines = false; relayout(); }
  int getMaxHeight() { return maxByLines ? -1 : maxHeightV; }
  void setMinHeight(int v) { minHeightV = v; minByLines = false; relayout(); }
  int getMinHeight() { return minByLines ? -1 : minHeightV; }
  void setHeight(int v) { maxHeightV = minHeightV = v; maxByLines = minByLines = false; relayout(); }
  void setMaxEms(int v) { maxWidthV = v; maxByEms = true; relayout(); }
  int getMaxEms() { return maxByEms ? maxWidthV : -1; }
  void setMinEms(int v) { minWidthV = v; minByEms = true; relayout(); }
  int getMinEms() { return minByEms ? minWidthV : -1; }
  void setEms(int v) { maxWidthV = minWidthV = v; maxByEms = minByEms = true; relayout(); }
  void setMaxWidth(int v) { maxWidthV = v; maxByEms = false; relayout(); }
  int getMaxWidth() { return maxByEms ? -1 : maxWidthV; }
  void setMinWidth(int v) { minWidthV = v; minByEms = false; relayout(); }
  int getMinWidth() { return minByEms ? -1 : minWidthV; }
  void setWidth(int v) { maxWidthV = minWidthV = v; maxByEms = minByEms = false; relayout(); }
  void setSingleLine() { setSingleLine(true); }
  void setSingleLine(boolean v) {
    if ((inputType & 15) == 1) inputType = v ? inputType & ~0x20000 : inputType | 0x20000;
    applySingle(v, true, true);
  }
  boolean isSingleLine() { return singleLine; }
  private void applySingle(boolean v, boolean lines, boolean transformed) {
    singleLine = v;
    if (v) {
      if (lines) setLines(1);
      setHorizontallyScrolling(true);
      if (transformed && transform == null) setTransformationMethod(TextMethods.single(vm));
    } else {
      if (lines) setMaxLines(Integer.MAX_VALUE);
      setHorizontallyScrolling(false);
      if (transformed && TextMethods.isSingle(transform)) setTransformationMethod(null);
    }
  }
  void setHorizontallyScrolling(boolean v) { if (scrollsWide != v) { scrollsWide = v; relayout(); } }
  boolean isHorizontallyScrollable() { return scrollsWide; }
  void setEllipsize(Obj v) { String next = v == null ? null : (String) v.data; if (!java.util.Objects.equals(cut, next)) { cut = next; relayout(); } }
  Obj getEllipsize() { return cut == null ? null : enumOf(vm, CUT, cut); }
  void setMarqueeRepeatLimit(int v) { marqueeLimit = v; }
  int getMarqueeRepeatLimit() { return marqueeLimit; }

  void setAutoSizeTextTypeWithDefaults(int v) { autoMode = v; autoMin = 24; autoMax = 224; autoStep = 2; relayout(); }
  void setAutoSizeTextTypeUniformWithConfiguration(int min, int max, int step, int unit) {
    int k = unit == 0 ? 1 : 2;
    autoMode = 1;
    autoMin = min * k;
    autoMax = max * k;
    autoStep = Math.max(1, step * k);
    autoSizes = null;
    relayout();
  }
  void setAutoSizeTextTypeUniformWithPresetSizes(int[] sizes, int unit) {
    autoMode = 1;
    autoSizes = java.util.Arrays.stream(sizes).map(v -> v * (unit == 0 ? 1 : 2)).sorted().toArray();
    relayout();
  }
  int getAutoSizeTextType() { return autoMode; }
  int getAutoSizeMinTextSize() { return autoMode == 0 ? -1 : autoSizes != null ? autoSizes[0] : autoMin; }
  int getAutoSizeMaxTextSize() { return autoMode == 0 ? -1 : autoSizes != null ? autoSizes[autoSizes.length - 1] : autoMax; }
  int getAutoSizeStepGranularity() { return autoMode == 0 ? -1 : autoStep; }
  int[] getAutoSizeTextAvailableSizes() {
    if (autoSizes != null || autoMode == 0) return autoSizes != null ? autoSizes : new int[0];
    return java.util.stream.IntStream.rangeClosed(0, (autoMax - autoMin) / autoStep).map(i -> autoMin + i * autoStep).toArray();
  }

  // ---------------------------------------------------------------- compound drawables

  void setCompoundDrawables(Obj l, Obj t, Obj r, Obj b) { startSide = endSide = null; relative = false; place(l, t, r, b); }
  private boolean relative;
  private void place(Obj l, Obj t, Obj r, Obj b) {
    Obj[] next = {l, t, r, b};
    for (int i = 0; i < 4; i++) {
      if (sides[i] != null && sides[i] != next[i]) vm.call(sides[i], "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", (Object) null);
      sides[i] = next[i];
      if (next[i] == null) continue;
      vm.call(next[i], "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", peer);
      Drawing.state(vm, next[i], getDrawableState());
      if (sideTint != null || sideMode != null) tint(next[i], sideTint, sideMode);
    }
    layout = null;
    vRequestLayout();
    invalidate();
  }
  void setCompoundDrawablesWithIntrinsicBounds(Obj l, Obj t, Obj r, Obj b) { natural(l, t, r, b); setCompoundDrawables(l, t, r, b); }
  private void natural(Obj... all) {
    for (Obj d : all) if (d != null) Drawing.bounds(vm, d, 0, 0, Drawing.intrinsic(vm, d, true), Drawing.intrinsic(vm, d, false));
  }
  void setCompoundDrawablesWithIntrinsicBounds(int l, int t, int r, int b) {
    setCompoundDrawablesWithIntrinsicBounds(res(l), res(t), res(r), res(b));
  }
  private Obj res(int id) { return id == 0 ? null : drawable(id); }
  void setCompoundDrawablesRelative(Obj s, Obj t, Obj e, Obj b) {
    startSide = s;
    endSide = e;
    relative = true;
    place(rtl() ? e : s, t, rtl() ? s : e, b);
  }
  void setCompoundDrawablesRelativeWithIntrinsicBounds(Obj s, Obj t, Obj e, Obj b) { natural(s, t, e, b); setCompoundDrawablesRelative(s, t, e, b); }
  void setCompoundDrawablesRelativeWithIntrinsicBounds(int s, int t, int e, int b) {
    setCompoundDrawablesRelativeWithIntrinsicBounds(res(s), res(t), res(e), res(b));
  }
  @Override void onRtlPropertiesChanged(int dir) { if (relative) place(dir == 1 ? endSide : startSide, sides[1], dir == 1 ? startSide : endSide, sides[3]); layout = hintLayout = null; }
  private Object[] drawables(Obj... v) {
    Object[] out = (Object[]) Interpreter.newArray(vm, "[" + DRAWABLE, 4);
    for (int i = 0; i < 4; i++) Interpreter.arrayPut(vm, out, i, v[i]);
    return out;
  }
  Object[] getCompoundDrawables() { return drawables(sides); }
  Object[] getCompoundDrawablesRelative() { return drawables(relative ? startSide : null, sides[1], relative ? endSide : null, sides[3]); }
  void setCompoundDrawablePadding(int v) { if (sidePadding != v) { sidePadding = v; vRequestLayout(); invalidate(); } }
  int getCompoundDrawablePadding() { return sidePadding; }
  void setCompoundDrawableTintList(Obj v) { sideTint = v; for (Obj d : sides) if (d != null) vm.call(d, "setTintList", "(" + Colors.LIST + ")V", v); invalidate(); }
  Obj getCompoundDrawableTintList() { return sideTint; }
  void setCompoundDrawableTintMode(Obj v) { sideMode = v; for (Obj d : sides) if (d != null) tint(d, sideTint, v); invalidate(); }
  Obj getCompoundDrawableTintMode() { return sideMode; }
  Obj getCompoundDrawableTintBlendMode() { return blended(sideMode); }
  void setCompoundDrawableTintBlendMode(Obj v) { setCompoundDrawableTintMode(blend(v)); }
  private int side(int i, boolean w) {
    if (sides[i] == null) return 0;
    int[] r = Rects.get((Obj) vm.call(sides[i], "getBounds", "()Landroid/graphics/Rect;"));
    return w ? r[2] - r[0] : r[3] - r[1];
  }
  private int beside(int i, boolean w) { return sides[i] == null ? 0 : side(i, w) + sidePadding; }
  int getCompoundPaddingLeft() { return padLeft + beside(0, true); }
  int getCompoundPaddingRight() { return padRight + beside(2, true); }
  int getCompoundPaddingTop() { return padTop + beside(1, false); }
  int getCompoundPaddingBottom() { return padBottom + beside(3, false); }
  int getCompoundPaddingStart() { return rtl() ? vPad("Right") : vPad("Left"); }
  int getCompoundPaddingEnd() { return rtl() ? vPad("Left") : vPad("Right"); }
  int getTotalPaddingLeft() { return vPad("Left"); }
  int getTotalPaddingRight() { return vPad("Right"); }
  int getTotalPaddingTop() { return top() + offset(); }
  int getTotalPaddingBottom() { return vPad("Bottom") + bottomOffset(); }
  int getExtendedPaddingTop() { return top(); }
  int getExtendedPaddingBottom() { return vPad("Bottom"); }
  final int vPad(String side) {
    String name = "getCompoundPadding" + side;
    if (has(name, "()I")) return (int) up(name, "()I");
    return switch (side) { case "Left" -> getCompoundPaddingLeft(); case "Right" -> getCompoundPaddingRight(); case "Top" -> getCompoundPaddingTop(); default -> getCompoundPaddingBottom(); };
  }
  // With a line limit the text is centered in what the limit leaves, which Android calls extended padding.
  private int top() {
    int pad = vPad("Top");
    if (layout == null || !maxByLines || maxHeightV == Integer.MAX_VALUE) return pad;
    int count = lines();
    if (count <= maxHeightV) return pad;
    int room = height - pad - vPad("Bottom"), used = lineTop(maxHeightV);
    if (used >= room) return pad;
    return switch (gravity & 0x70) { case 0x30 -> pad; case 0x50 -> pad + room - used; default -> pad + (room - used) / 2; };
  }

  // ---------------------------------------------------------------- layout

  private int query(String name, String desc, Object... args) { return (int) vm.call(layout, name, desc, args); }
  int lines() { return layout == null ? 0 : query("getLineCount", "()I"); }
  int lineTop(int line) { return query("getLineTop", "(I)I", line); }
  Obj getLayout() { return layout; }
  int getLineCount() { return lines(); }

  private Obj make(Object source, Obj over, int want, boolean cutting) {
    TextLayouts.Spec s = new TextLayouts.Spec();
    s.text(source, 0, source.toString().length());
    s.paint = over;
    s.pad = includePad;
    s.multiply = spacingMultiply;
    s.add = spacingAdd;
    s.fallback = fallbackSpacing;
    s.justify = justify;
    s.strategy = breakStrategy;
    s.divide = hyphenation != 0;
    s.align = switch (getTextAlignment()) {
      case 2 -> "ALIGN_NORMAL";
      case 3 -> "ALIGN_OPPOSITE";
      case 4 -> "ALIGN_CENTER";
      case 5 -> rtl() ? "ALIGN_RIGHT" : "ALIGN_LEFT";
      case 6 -> rtl() ? "ALIGN_LEFT" : "ALIGN_RIGHT";
      default -> switch (gravity & 0x800007) {
        case 0x800005 -> "ALIGN_OPPOSITE";
        case 3 -> "ALIGN_LEFT";
        case 5 -> "ALIGN_RIGHT";
        case 1 -> "ALIGN_CENTER";
        default -> "ALIGN_NORMAL";
      };
    };
    s.alignment = enumOf(vm, "Landroid/text/Layout$Alignment;", s.align.equals("ALIGN_LEFT") || s.align.equals("ALIGN_RIGHT") ? "ALIGN_NORMAL" : s.align);
    s.direction = heuristic();
    boolean trim = cutting && cut != null && keys == null;
    s.width = Math.max(0, want);
    if (scrollsWide) {
      s.single = singleLine;
      if (!trim) s.width = Math.max(s.width, singleLine ? 0 : WIDE);
      if (!trim && singleLine) s.width = Math.max(s.width, (int) Math.ceil(TextLayouts.desiredWidth(vm, source, 0, s.to, over)));
    }
    if (trim) {
      s.cut = cut.equals("MARQUEE") ? "END" : cut;
      s.ellipsizedWidth = Math.max(0, want);
      if (maxByLines && maxHeightV != Integer.MAX_VALUE) s.maxLines = Math.max(1, maxHeightV);
      else if (!singleLine) s.cut = null;
    }
    return TextLayouts.attach(vm, GuestText.spanned(source) ? TextLayouts.DYNAMIC : TextLayouts.STATIC, s);
  }
  private int inner(int w) { return w - vPad("Left") - vPad("Right"); }
  private int madeFor = -1, hintFor = -1;
  final void assume(int want) {
    if (layout == null || madeFor != want) {
      ink.color = curColor;
      layout = make(shown, paint, want, true);
      madeFor = want;
    }
    if (hintValue != null && text.isEmpty()) {
      if (hintLayout == null || hintFor != want) { hintLayout = make(hintValue, paint, want, true); hintFor = want; }
    } else hintLayout = null;
  }

  private int desired(Object source) {
    String s = source.toString();
    return (int) Math.ceil(TextLayouts.desiredWidth(vm, source, 0, s.length(), paint));
  }

  @Override void onMeasure(int ws, int hs) {
    int w;
    if (mode(ws) == EXACTLY) w = size(ws);
    else {
      w = desired(shown);
      if (hintValue != null) w = Math.max(w, text.isEmpty() || keys != null || true ? desired(hintValue) : 0);
      w += vPad("Left") + vPad("Right");
      w = Math.max(w, Math.max(side(1, true), side(3, true)));
      w = Math.min(w, maxByEms ? maxWidthV * getLineHeight() : maxWidthV);
      w = Math.max(w, minByEms ? minWidthV * getLineHeight() : minWidthV);
      w = Math.max(w, suggestedWidth());
      if (mode(ws) == AT_MOST) w = Math.min(w, size(ws));
    }
    if (autoMode != 0 && autoNeeded && mode(ws) == EXACTLY && mode(hs) == EXACTLY) auto(inner(w), size(hs) - vPad("Top") - vPad("Bottom"));
    assume(inner(w));
    int h;
    if (mode(hs) == EXACTLY) h = size(hs);
    else {
      h = Math.max(tall(layout, true), hintLayout == null ? 0 : tall(hintLayout, true));
      h = Math.max(h, suggestedHeight());
      if (mode(hs) == AT_MOST) h = Math.min(h, size(hs));
    }
    setMeasuredDimension(w, h);
    // Text that fits goes back to its start. Any other is scrolled to what matters before it is drawn.
    if (movement != null || query("getWidth", "()I") > inner(w) || query("getHeight", "()I") > h - vPad("Top") - vPad("Bottom")) reveal();
    else if ((scrollX | scrollY) != 0) vScrollTo(0, 0);
  }
  private int tall(Obj layout, boolean cap) {
    int count = (int) vm.call(layout, "getLineCount", "()I");
    int inside = maxByLines && count > maxHeightV && keys == null | true ? (((TextLayouts) layout.data)).height(maxHeightV) : (int) vm.call(layout, "getHeight", "()I");
    int h = inside;
    h = Math.max(h, Math.max(side(0, false), side(2, false)));
    h += vPad("Top") + vPad("Bottom");
    if (!maxByLines) h = Math.min(h, maxHeightV);
    if (minByLines) { if (count < minHeightV) h += getLineHeight() * (minHeightV - count); }
    else h = Math.max(h, minHeightV);
    return h;
  }
  private void auto(int w, int h) {
    autoNeeded = false;
    if (w <= 0 || h <= 0) { autoNeeded = true; return; }
    int lo = 0, n = autoSizes != null ? autoSizes.length : (autoMax - autoMin) / autoStep + 1, hi = n - 1, best = 0;
    while (lo <= hi) {
      int mid = (lo + hi) / 2;
      ink.textSize = autoSizes != null ? autoSizes[mid] : autoMin + mid * autoStep;
      Obj trial = make(shown, paint, w, false);
      int count = (int) vm.call(trial, "getLineCount", "()I");
      boolean fits = (maxHeightV == Integer.MAX_VALUE || !maxByLines || count <= maxHeightV) && (int) vm.call(trial, "getHeight", "()I") <= h
          && (!scrollsWide || desired(shown) <= w);
      if (fits) { best = mid; lo = mid + 1; } else hi = mid - 1;
    }
    ink.textSize = autoSizes != null ? autoSizes[best] : autoMin + best * autoStep;
    layout = hintLayout = null;
  }

  @Override void onLayout(boolean changed, int l, int t, int r, int b) {
    assume(inner(r - l));
    if (autoMode != 0 && autoNeeded) { auto(inner(r - l), b - t - vPad("Top") - vPad("Bottom")); assume(inner(r - l)); }
  }
  @Override void onSizeChanged(int w, int h, int ow, int oh) { if (autoMode != 0) autoNeeded = true; }

  @Override int getBaseline() {
    if (layout == null) return -1;
    Obj from = text.isEmpty() && hintLayout != null ? hintLayout : layout;
    return top() + offset() + (int) vm.call(from, "getLineBaseline", "(I)I", 0);
  }

  /** How far the text moves down in its box for bottom or center gravity. */
  private int offset() {
    if ((gravity & 0x70) == 0x30) return 0;
    Obj from = text.isEmpty() && hintLayout != null ? hintLayout : layout;
    if (from == null) return 0;
    int box = measuredHeight; // not the height, which a parent asks before it lays out again
    box -= (layout == from && maxByLines && lines() > maxHeightV ? top() * 2 - vPad("Top") * 2 : 0) + vPad("Top") + vPad("Bottom");
    int tall = maxByLines && from == layout && lines() > maxHeightV ? lineTop(maxHeightV) : (int) vm.call(from, "getHeight", "()I");
    if (tall >= box) return 0;
    return (gravity & 0x70) == 0x50 ? box - tall : box - tall >> 1;
  }
  private int bottomOffset() { return 0; }

  int getLineBounds(int line, Obj out) {
    if (layout == null) return 0;
    int at = query("getLineBounds", "(ILandroid/graphics/Rect;)I", line, out);
    int dy = top() + offset();
    if (out != null) vm.call(out, "offset", "(II)V", vPad("Left"), dy);
    return at + dy;
  }
  int getOffsetForPosition(float x, float y) { return layout == null ? -1 : at(x, y); }
  /** Where an offset is in the view: across, and the bottom of its line. */
  final float[] spot(int offset) {
    int line = query("getLineForOffset", "(I)I", offset);
    return new float[] {Float.intBitsToFloat((int) vm.call(layout, "getPrimaryHorizontal", "(I)F", offset)) + vPad("Left") - scrollX,
        query("getLineBottom", "(I)I", line) + top() + offset() - scrollY};
  }
  /** What a bar of actions must not cover: the lines of the selection, or the cursor, with the drops below. */
  final int[] chosen() {
    int from = Math.min(getSelectionStart(), getSelectionEnd()), to = Math.max(getSelectionStart(), getSelectionEnd());
    if (layout == null || from < 0) return new int[] {0, 0, width, height};
    float[] a = spot(from), b = spot(to);
    boolean one = a[1] == b[1];
    int left = one ? (int) Math.min(a[0], b[0]) : vPad("Left") - scrollX, right = one ? (int) Math.ceil(Math.max(a[0], b[0])) : width - vPad("Right");
    return new int[] {left, (int) a[1] - lineHeightAt(from), right, (int) b[1] + Drawing.intrinsic(vm, getTextSelectHandle(), false)};
  }
  boolean canPaste() {
    Object manager = vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "clipboard");
    return getEditableText() != null && keys != null && getSelectionStart() >= 0 && (int) vm.call(manager, "hasPrimaryClip", "()Z") != 0;
  }
  private void share(String what) {
    Obj send = vm.construct("Landroid/content/Intent;", "(Ljava/lang/String;)V", "android.intent.action.SEND");
    vm.call(send, "setType", "(Ljava/lang/String;)Landroid/content/Intent;", "text/plain");
    vm.call(send, "putExtra", "(Ljava/lang/String;Ljava/lang/String;)Landroid/content/Intent;", "android.intent.extra.TEXT", what);
    vm.call(context, "startActivity", "(Landroid/content/Intent;)V", vm.callStatic("Landroid/content/Intent;", "createChooser", "(Landroid/content/Intent;" + CHARS + ")Landroid/content/Intent;", send, null));
  }
  final int lineHeightAt(int offset) { int line = query("getLineForOffset", "(I)I", offset); return query("getLineBottom", "(I)I", line) - lineTop(line); }
  /** The word around an offset, or the single character that is not part of one. */
  final int[] word(int at) {
    java.text.BreakIterator words = java.text.BreakIterator.getWordInstance(vm.resources.locale());
    String s = buf.toString();
    words.setText(s);
    if (s.isEmpty() || password) return new int[] {0, s.length()};
    int probe = Math.min(at, s.length() - 1);
    if (probe > 0 && !Character.isLetterOrDigit(s.codePointAt(probe)) && at == probe && Character.isLetterOrDigit(s.codePointBefore(probe))) probe--; // the end of a word is still that word
    int end = words.following(probe);
    return new int[] {words.previous(), end};
  }
  final int at(float x, float y) {
    float ly = y - getTotalPaddingTop() + scrollY, lx = x - vPad("Left") + scrollX;
    int line = query("getLineForVertical", "(I)I", (int) Math.max(0, Math.min(ly, height - getTotalPaddingBottom() + scrollY)));
    return query("getOffsetForHorizontal", "(IF)I", line, Float.floatToIntBits(Math.max(0, lx)));
  }

  @Override int computeVerticalScrollRange() { return layout == null ? super.computeVerticalScrollRange() : query("getHeight", "()I"); }
  @Override int computeVerticalScrollExtent() { return height - vPad("Top") - vPad("Bottom"); }
  @Override int computeHorizontalScrollRange() { return layout == null ? width : singleLine ? (int) Math.ceil(Float.intBitsToFloat((int) vm.call(layout, "getLineRight", "(I)F", 0))) : query("getWidth", "()I"); }

  boolean bringPointIntoView(int offset) { return bringPointIntoView(offset, false); }
  boolean bringPointIntoView(int offset, boolean rect) {
    Obj from = visibleLayout();
    if (from == null || width == 0) return false;
    if (from == hintLayout) offset = 0;
    int line = (int) vm.call(from, "getLineForOffset", "(I)I", offset), side = side(from, line);
    int roomW = inner(width), roomH = height - vPad("Top") - vPad("Bottom"), tall = (int) vm.call(from, "getHeight", "()I");
    int left = edge(from, line, false), right = edge(from, line, true);
    int top = (int) vm.call(from, "getLineTop", "(I)I", line), bottom = (int) vm.call(from, "getLineBottom", "(I)I", line);
    int x = (int) Float.intBitsToFloat((int) vm.call(from, "getPrimaryHorizontal", "(I)F", offset));
    if (!scrollsWide) { // the spaces a wrapped line ends in hang past its edge and are not scrolled to
      if (side < 0) x = Math.min(x, (int) vm.call(from, "getWidth", "()I"));
      if (right - left > roomW && right > x) right = Math.max(x, left + roomW);
    }
    // The cursor keeps half a line of its surroundings in view, or a quarter of a small box.
    int slack = (bottom - top) / 2, slackX = Math.min(slack, roomW / 4), slackY = Math.min(slack, roomH / 4);
    int sy = near(top, bottom, scrollY, roomH, slackY);
    sy = Math.max(0, Math.min(sy, tall - roomH));
    int sx;
    if (right - left <= roomW) sx = switch (side) { case 0 -> left - (roomW - (right - left)) / 2; case 1 -> right - roomW; default -> left; };
    else if (side == 0 && x > right - slackX) sx = right - roomW;
    else if (side == 0 && x < left + slackX) sx = left;
    else sx = Math.max(left, Math.min(near(x, x, scrollX, roomW, slackX), right - roomW));
    return scrolled(sx, sy);
  }
  private static int near(int from, int to, int scroll, int room, int slack) {
    if (from - scroll < slack) scroll = from - slack;
    return to - scroll > room - slack ? to - (room - slack) : scroll;
  }
  /** Shows the start of a text that has no cursor, or its last line when it sits at the bottom. */
  private void bringTextIntoView() {
    Obj from = visibleLayout();
    if (from == null || width == 0) return;
    boolean last = (gravity & 0x70) == 0x50;
    int line = last ? (int) vm.call(from, "getLineCount", "()I") - 1 : 0, side = side(from, line);
    int left = edge(from, line, false), right = edge(from, line, true), roomW = inner(width);
    int over = (int) vm.call(from, "getHeight", "()I") - (height - vPad("Top") - vPad("Bottom"));
    int sx = side < 0 ? left : side > 0 ? right - roomW : right - left < roomW ? (right + left) / 2 - roomW / 2
        : (int) vm.call(from, "getParagraphDirection", "(I)I", line) < 0 ? right - roomW : left;
    scrolled(sx, last ? Math.max(0, over) : 0);
  }
  private boolean scrolled(int x, int y) {
    if (x == scrollX && y == scrollY) return false;
    vScrollTo(x, y);
    return true;
  }
  private Obj visibleLayout() { return text.isEmpty() && hintLayout != null ? hintLayout : layout; }
  private int side(Obj from, int line) { return ((TextLayouts) from.data).side(line); }
  private int edge(Obj from, int line, boolean right) {
    float at = Float.intBitsToFloat((int) vm.call(from, right ? "getLineRight" : "getLineLeft", "(I)F", line));
    return (int) (right ? Math.ceil(at) : Math.floor(at));
  }
  /** Where a finger may drag the text to: no further than the ends of the lines in view. */
  private int dragX(int x, int y) {
    if (!scrollsWide || layout == null) return 0;
    int roomW = inner(width), left = Integer.MAX_VALUE, right = 0, first = query("getLineForVertical", "(I)I", y);
    for (int i = first, last = query("getLineForVertical", "(I)I", y + height - vPad("Top") - vPad("Bottom")); i <= last; i++) {
      left = (int) Math.min(left, Float.intBitsToFloat((int) vm.call(layout, "getLineLeft", "(I)F", i)));
      right = (int) Math.max(right, Float.intBitsToFloat((int) vm.call(layout, "getLineRight", "(I)F", i)));
    }
    int spare = roomW - (right - left);
    return spare > 0 ? switch (side(layout, first)) { case 0 -> left - spare / 2; case 1 -> left - spare; default -> left; }
        : Math.max(left, Math.min(x, right - roomW));
  }

  // ---------------------------------------------------------------- drawing

  @Override void onDraw(Obj canvas) {
    GuestCanvas c = (GuestCanvas) canvas.data;
    int l = vPad("Left"), t = vPad("Top"), r = vPad("Right"), b = vPad("Bottom");
    int roomW = width - l - r, roomH = height - t - b;
    for (int i = 0; i < 4; i++) {
      Obj d = sides[i];
      if (d == null) continue;
      int w = side(i, true), h = side(i, false);
      double x = switch (i) { case 0 -> padLeft; case 2 -> width - padRight - w; default -> l + (roomW - w) / 2; };
      double y = switch (i) { case 1 -> padTop; case 3 -> height - padBottom - h; default -> t + (roomH - h) / 2; };
      Drawing.at(c, x + scrollX, y + scrollY, () -> Drawing.draw(vm, d, c));
    }
    if (roomW <= 0) return;
    assume(roomW);
    boolean hinting = text.isEmpty() && hintLayout != null;
    ink.color = hinting ? curHint : curColor;
    SpanTypes.put(paint, "drawableState", getDrawableState());
    int count = c.save();
    try {
      int ext = top(), dy = offset();
      // Text under a line limit may stick out by its extra padding, so clip only what scrolls.
      int clipTop = scrollY == 0 ? 0 : ext + scrollY, clipBottom = height - (scrollY == Math.max(0, query("getHeight", "()I") - roomH) ? 0 : b) + scrollY;
      if (ink.shadowRadius == 0) c.clip(new java.awt.Rectangle(l + scrollX, clipTop, roomW + (scrollsWide ? 0 : r), Math.max(0, clipBottom - clipTop)), "INTERSECT");
      c.concat(AffineTransform.getTranslateInstance(l, ext + dy));
      Obj from = hinting ? hintLayout : layout;
      int line = getSelectionStart(), end = getSelectionEnd();
      if (!hinting && line >= 0 && line != end && (focused || selectable) && !c.dry) selected(canvas, Math.min(line, end), Math.max(line, end));
      vm.call(from, "draw", CANVAS, canvas);
      if (!c.dry && caret() && line == end && line >= 0) cursor(c, line);
    } finally { while (c.saveCount() > count) c.restore(); }
  }
  private void selected(Obj canvas, int from, int to) {
    Obj path = vm.construct("Landroid/graphics/Path;");
    vm.call(layout, "getSelectionPath", "(IILandroid/graphics/Path;)V", from, to, path);
    Obj fill = vm.construct("Landroid/graphics/Paint;");
    ((Ink) fill.data).color = highlight;
    vm.call(canvas, "drawPath", "(Landroid/graphics/Path;Landroid/graphics/Paint;)V", path, fill);
  }
  boolean caret() { return cursorVisible && focused && enabled && keys != null && hasWindowFocus(); }
  private void cursor(GuestCanvas c, int offset) {
    int line = query("getLineForOffset", "(I)I", Math.min(offset, shown.toString().length()));
    float x = Float.intBitsToFloat((int) vm.call(layout, "getPrimaryHorizontal", "(I)F", offset));
    int top = lineTop(line), bottom = query("getLineBottom", "(I)I", line);
    if (cursorDrawable != null) {
      int w = Math.max(1, Drawing.intrinsic(vm, cursorDrawable, true));
      int[] pad = java.util.Objects.requireNonNullElse(Drawing.padding(vm, cursorDrawable), new int[4]); // only what is inside its padding shows
      float from = Math.max(.5f, x - .5f) - scrollX;
      int left = (from >= inner(width) - 1 ? inner(width) - w + pad[2] : Math.abs(from) <= 1 ? -pad[0] : (int) (from + scrollX) - scrollX - pad[0]) + scrollX;
      Drawing.bounds(vm, cursorDrawable, left, top - pad[1], left + w, bottom + pad[3]);
      Drawing.draw(vm, cursorDrawable, c);
    } else c.draw(new java.awt.Rectangle(Math.round(x), top, 4, bottom - top), new Ink(curColor));
  }

  // ---------------------------------------------------------------- transformation, movement and keys

  Object getTransformationMethod() { return transform; }
  void setTransformationMethod(Object v) {
    if (v == transform) return;
    transform = v;
    password = TextMethods.isPassword(v);
    allCaps = TextMethods.isCaps(v);
    retransform();
    relayout();
  }
  Object getMovementMethod() { return movement; }
  void setMovementMethod(Object v) {
    if (movement == v) return;
    movement = v;
    if (v != null && !(buf instanceof Obj o && !o.type.equals(GuestText.SPANNED))) text(buf, "SPANNABLE");
    fixFocus();
  }
  private void fixFocus() {
    if (movement != null || keys != null) {
      focusable = true;
      focusAuto = false;
      if (keys != null || selectable) focusInTouch = true;
      clickable = true;
      longClickable = true;
    } else { focusable = false; clickable = click != null; longClickable = longClick != null; }
  }
  Object getKeyListener() { return keys; }
  void setKeyListener(Object v) {
    keys = v;
    if (v != null) {
      if (getEditableText() == null) text(buf, "EDITABLE");
      if (vm.hasMethod(v, "getInputType", "()I")) inputType = (int) vm.call(v, "getInputType", "()I");
      if (movement == null) movement = TextMethods.arrows(vm);
    } else inputType = 0;
    if (getEditableText() != null) chars().filters = typing();
    fixFocus();
    vm.framework.invalidate();
  }
  int getInputType() { return inputType; }
  void setInputType(int v) {
    boolean was = password(inputType);
    inputType = v;
    keys = v == 0 ? null : TextMethods.listener(vm, v);
    if (keys != null) { if (getEditableText() == null) text(buf, "EDITABLE"); if (movement == null) movement = TextMethods.arrows(vm); }
    if (password(v)) setTransformationMethod(TextMethods.password(vm));
    else if (was) setTransformationMethod(null);
    boolean single = !multiline(v) && v != 0;
    if (singleLine != single && (keys != null)) applySingle(single, true, !password(v));
    fixFocus();
  }
  void setRawInputType(int v) { inputType = v; }
  int getImeOptions() { return imeOptions; }
  void setImeOptions(int v) { imeOptions = v; }
  @Hosts.Sig("(Ljava/lang/CharSequence;I)") void setImeActionLabel(Object v, int id) { imeActionLabel = v; actionId = id; }
  Object getImeActionLabel() { return imeActionLabel; }
  int getImeActionId() { return actionId; }
  void setPrivateImeOptions(String v) { privateIme = v; }
  Object getPrivateImeOptions() { return privateIme; }
  Object getImeHintLocales() { return imeLocales; }
  private Object imeLocales;
  void setImeHintLocales(Object v) { imeLocales = v; }
  void setInputExtras(int id) { extras = vm.construct(Extras.BUNDLE); }
  Object getInputExtras(boolean create) { if (extras == null && create) extras = vm.construct(Extras.BUNDLE); return extras; }
  boolean showSoftInput = true;
  void setShowSoftInputOnFocus(boolean v) { showSoftInput = v; }
  boolean getShowSoftInputOnFocus() { return showSoftInput; }
  private boolean enterDown;
  void setOnEditorActionListener(Object o) { editorListener = o; enterDown = false; }
  private boolean notifyEditor(int action, Obj event) {
    return editorListener != null && (int) vm.call(editorListener, "onEditorAction",
        "(Landroid/widget/TextView;ILandroid/view/KeyEvent;)Z", peer, action, event) != 0;
  }
  void onEditorAction(int action) {
    if (notifyEditor(action, null)) return;
    if (action == 5 || action == 7 || action == 6) finishEditing(action);
    else {
      // Other actions reach the app as the Enter key.
      for (int k = 0; k < 2; k++) vKey(Keys.make(vm, k, 66, 0));
    }
  }
  private void finishEditing(int action) {
    if (action == 5 || action == 7) {
      View next = focusSearch(action == 5 ? 2 : 1);
      if (next instanceof Widget w) w.vRequestFocus(action == 5 ? 2 : 1, null);
    } else if (action == 6) vm.framework.keyboard(false);
  }
  int action() {
    int action = imeOptions & 255;
    if (action != 0) return action;
    if (multiline(inputType)) return 1;
    return focusSearch(130) != null ? 5 : 6;
  }

  void setAutoLinkMask(int v) { autoLink = v; }
  int getAutoLinkMask() { return autoLink; }
  void setLinksClickable(boolean v) { linksClickable = v; }
  boolean getLinksClickable() { return linksClickable; }
  Object[] getUrls() {
    GuestText t = chars();
    var found = t == null ? List.<GuestText.Span>of() : t.spans(vm, 0, t.length(), "Landroid/text/style/URLSpan;");
    Object[] out = (Object[]) Interpreter.newArray(vm, "[Landroid/text/style/URLSpan;", found.size());
    for (int i = 0; i < found.size(); i++) Interpreter.arrayPut(vm, out, i, found.get(i).what());
    return out;
  }

  @Override boolean onKeyDown(int code, Keys e) {
    if (enabled && (code == 66 || code == 160) && e.hasNoModifiers()) {
      enterDown = notifyEditor(singleLine ? imeOptions & 255 : 0, e.peer);
      if (enterDown) return true;
    }
    if (keys != null && enabled && editKey(code, e)) return true;
    if (movement != null && layout != null && keys == null
        && (int) vm.call(movement, "onKeyDown", "(Landroid/widget/TextView;Landroid/text/Spannable;ILandroid/view/KeyEvent;)Z", peer, buf, code, e.peer) != 0) return true;
    return super.onKeyDown(code, e);
  }
  @Override boolean onKeyUp(int code, Keys e) {
    if ((code == 66 || code == 160) && enterDown) {
      enterDown = false;
      if (enabled && notifyEditor(singleLine ? imeOptions & 255 : 0, e.peer)) return true;
    }
    return super.onKeyUp(code, e);
  }
  private boolean editKey(int code, Keys e) {
    GuestText t = chars();
    Obj live = getEditableText();
    if (t == null || live == null) return false;
    if (Kit.code(vm.type(keys))) {
      if ((int) vm.call(keys, "onKeyDown", "(Landroid/view/View;Landroid/text/Editable;ILandroid/view/KeyEvent;)Z", peer, live, code, e.peer) != 0) return true;
    }
    int from = Math.max(0, Math.min(t.selectionStart(), t.selectionEnd())), to = Math.max(0, Math.max(t.selectionStart(), t.selectionEnd()));
    int meta = Keys.normalizeMetaState(e.meta);
    boolean shift = (meta & 1) != 0, control = (meta & 0x1000) != 0;
    String all = t.toString();
    if (control) return switch (code) {
      case 21, 22 -> {
        if ((meta & (2 | 4 | 8 | 0x10000)) != 0) yield false; // Alt, Sym, Fn or Meta
        moveWord(t, all, code == 21, shift);
        yield true;
      }
      case 29 -> onTextContextMenuItem(0x0102001f);
      case 52 -> onTextContextMenuItem(0x01020020);
      case 31 -> onTextContextMenuItem(0x01020021);
      case 50 -> onTextContextMenuItem(0x01020022);
      default -> false;
    };
    switch (code) {
      case 277 -> { return e.hasNoModifiers() && onTextContextMenuItem(0x01020020); } // CUT
      case 278 -> { return e.hasNoModifiers() && onTextContextMenuItem(0x01020021); } // COPY
      case 279 -> { return e.hasNoModifiers() && canPaste() && onTextContextMenuItem(0x01020022); } // PASTE
      case 67, 112 -> {
        if (from == to) {
          if (code == 67) { if (from == 0) return true; from = backspace(all, from); }
          else { if (to == all.length()) return true; to = Shaping.cluster(all, to, all.length()); }
        }
        replace(from, to, "");
        return true;
      }
      case 21, 22 -> {
        int at = t.selectionEnd(), next = code == 21 ? at == 0 ? -1 : all.offsetByCodePoints(at, -1) : at >= all.length() ? -1 : all.offsetByCodePoints(at, 1);
        if (next < 0 && from == to) return false;
        if (!shift && from != to) next = code == 21 ? from : to;
        t.select(shift ? t.selectionStart() : next, next);
        return true;
      }
      case 19, 20 -> {
        if (layout == null) return false;
        int line = query("getLineForOffset", "(I)I", Math.max(0, t.selectionEnd())) + (code == 19 ? -1 : 1);
        if (line < 0 || line >= lines()) return false;
        int next = query("getOffsetForHorizontal", "(IF)I", line, vm.call(layout, "getPrimaryHorizontal", "(I)F", Math.max(0, t.selectionEnd())));
        t.select(shift ? t.selectionStart() : next, next);
        return true;
      }
      case 122 -> { t.select(shift ? t.selectionStart() : 0, 0); return true; }
      case 123 -> { t.select(shift ? t.selectionStart() : all.length(), all.length()); return true; }
      case 66, 160 -> {
        if (!multiline(inputType) || singleLine) {
          finishEditing(action());
          return true;
        }
        replace(from, to, "\n");
        return true;
      }
      case 61, 23 -> { return false; }
      default -> {
        int ch = e.getUnicodeChar();
        if (ch == 0 && (inputType & 15) >= 2 && (inputType & 15) <= 4 && e.hasNoModifiers()) ch = e.getNumber();
        if (ch == 0) return false;
        replace(from, to, String.valueOf((char) ch));
        return true;
      }
    }
  }

  // Android backspaces ordinary text a code point at a time, but keeps emoji sequences
  // together. Match the final grapheme up to the caret, including the parity of flag pairs.
  private static final java.util.regex.Pattern CLUSTER = java.util.regex.Pattern.compile("\\X");
  @Hosts.Internal static int backspace(String text, int end) {
    int cp = text.codePointBefore(end), start = end - Character.charCount(cp);
    if (cp == '\n' && start > 0 && text.charAt(start - 1) == '\r') return start - 1;
    if (cp != 0x20e3 && cp != 0xe007f && !(cp >= 0xfe00 && cp <= 0xfe0f)
        && !(cp >= 0x1f1e6 && cp <= 0x1f1ff) && !(cp >= 0x1f3fb && cp <= 0x1f3ff)
        && (start == 0 || text.charAt(start - 1) != 0x200d)) return start;
    var clusters = CLUSTER.matcher(text).region(text.lastIndexOf('\n', start) + 1, end);
    while (clusters.find()) start = clusters.start();
    return start;
  }

  // Android's WordIterator skips punctuation and spaces. Left stops before a letter
  // or digit, right just after one. Shift keeps the opposite end of the selection.
  private void moveWord(GuestText text, String all, boolean left, boolean shift) {
    int at = text.selectionEnd();
    if (at < 0) return;
    var words = java.text.BreakIterator.getWordInstance((java.util.Locale) getTextLocale());
    words.setText(all);
    int next = left ? words.preceding(at) : words.following(at);
    while (next != java.text.BreakIterator.DONE) {
      if (Character.isLetterOrDigit(left ? all.codePointAt(next) : all.codePointBefore(next))) {
        text.select(shift ? text.selectionStart() : next, next);
        return;
      }
      next = left ? words.previous() : words.next();
    }
  }

  /** Replace a range as typing would, leaving the cursor after it. */
  final void replace(int from, int to, Object with) {
    Obj live = getEditableText();
    if (live == null || !enabled) return;
    if (keys != null && !with.toString().isEmpty()) {
      Object ok = TextMethods.accept(vm, keys, with, live, from, to);
      if (ok != null) with = ok;
    }
    int size = length();
    vm.call(live, "replace", "(II" + CHARS + ")Landroid/text/Editable;", from, to, with);
    int at = Math.max(0, Math.min(length(), to + length() - size));
    chars().select(at, at);
  }

  // ---------------------------------------------------------------- selection and touch

  int getSelectionStart() { GuestText t = chars(); return t == null ? -1 : t.selectionStart(); }
  int getSelectionEnd() { GuestText t = chars(); return t == null ? -1 : t.selectionEnd(); }
  boolean hasSelection() { int a = getSelectionStart(); return a >= 0 && getSelectionEnd() >= 0 && a != getSelectionEnd(); }
  boolean isTextSelectable() { return selectable; }
  void setTextIsSelectable(boolean v) {
    selectable = v;
    focusInTouch = focusable = clickable = longClickable = v;
    focusAuto = false;
    if (keys == null) setMovementMethod(v ? TextMethods.arrows(vm) : null);
    if (v) text(buf, "SPANNABLE");
  }
  boolean isCursorVisible() { return cursorVisible; }
  void setCursorVisible(boolean v) { if (cursorVisible != v) { cursorVisible = v; invalidate(); } }
  void setSelectAllOnFocus(boolean v) { selectAllOnFocus = v; }
  Obj getTextCursorDrawable() { return cursorDrawable; }
  void setTextCursorDrawable(Obj v) { cursorDrawable = v; invalidate(); }
  void setTextCursorDrawable(int id) { setTextCursorDrawable(res(id)); }
  /** The theme names the handles that mark a selection; each is loaded when it is first asked for, as few fields ever are. */
  private final Obj[] handles = new Obj[3];
  private int[] handleIds = new int[3];
  private Obj handle(int which) { return handles[which] == null ? handles[which] = res(handleIds[which]) : handles[which]; }
  private void handle(int which, Obj drawable) {
    java.util.Objects.requireNonNull(drawable, "The text select handle should not be null.");
    handles[which] = drawable;
  }
  private void handle(int which, int id) {
    if (id == 0) throw new Vm.Thrown(new IllegalArgumentException("The text select handle should be a valid drawable resource id."));
    handles[which] = null;
    handleIds[which] = id;
  }
  Obj getTextSelectHandle() { return handle(0); }
  Obj getTextSelectHandleLeft() { return handle(1); }
  Obj getTextSelectHandleRight() { return handle(2); }
  void setTextSelectHandle(Obj v) { handle(0, v); }
  void setTextSelectHandleLeft(Obj v) { handle(1, v); }
  void setTextSelectHandleRight(Obj v) { handle(2, v); }
  void setTextSelectHandle(int id) { handle(0, id); }
  void setTextSelectHandleLeft(int id) { handle(1, id); }
  void setTextSelectHandleRight(int id) { handle(2, id); }
  boolean isInputMethodTarget() { return focused && onCheckIsTextEditor(); }
  boolean moveCursorToVisibleOffset() { return false; }
  boolean isSuggestionsEnabled() { return (inputType & 15) == 1 && (inputType & 0x80000) == 0; }
  void setCustomSelectionActionModeCallback(Object v) { selectionMode = v; }
  Object getCustomSelectionActionModeCallback() { return selectionMode; }
  void setCustomInsertionActionModeCallback(Object v) { insertionMode = v; }
  Object getCustomInsertionActionModeCallback() { return insertionMode; }
  private Obj classifier;
  void setTextClassifier(Obj v) { classifier = v; }
  Obj getTextClassifier() {
    if (classifier != null) return classifier;
    Object manager = vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "textclassification");
    return (Obj) vm.call(manager, "getTextClassifier", "()Landroid/view/textclassifier/TextClassifier;");
  }
  /** Which way a paragraph runs: passwords and phone numbers have an order of their own, other text the view's. */
  private String heuristic() {
    return password || (inputType & 15) == 3 ? "LTR"
        : switch (getTextDirection()) {
            case 2 -> "ANYRTL_LTR";
            case 3 -> "LTR";
            case 4 -> "RTL";
            case 5 -> "LOCALE";
            case 6 -> "FIRSTSTRONG_LTR";
            case 7 -> "FIRSTSTRONG_RTL";
            default -> rtl() ? "FIRSTSTRONG_RTL" : "FIRSTSTRONG_LTR";
          };
  }
  Obj getTextDirectionHeuristic() { return (Obj) vm.framework.graphics.constant(TextLayouts.DIRECTION, heuristic());
  }
  @Override boolean speaks() { return true; }
  private int batches;
  /** Edits that belong together: the first begins and the last ends them. Only a text that can be edited or selected has any. */
  void beginBatchEdit() { if ((keys != null || selectable) && batches++ == 0) vm.call(peer, "onBeginBatchEdit", "()V"); }
  void endBatchEdit() { if (batches > 0 && --batches == 0) vm.call(peer, "onEndBatchEdit", "()V"); }
  boolean batching() { return batches > 0; }
  void onBeginBatchEdit() {}
  void onEndBatchEdit() {}
  void onCommitCompletion(Obj v) {}
  void onCommitCorrection(Obj v) {}
  void onPrivateIMECommand() {}
  void clearComposingText() { GuestText t = chars(); if (t != null) t.compose(-1, -1); }
  void setError(Object v) { setError(v, null); }
  Object error;
  @Hosts.Sig("(Ljava/lang/CharSequence;Landroid/graphics/drawable/Drawable;)") void setError(Object v, Obj icon) {
    error = v;
    // The error icon takes the end drawable's place while the error is set.
    if (v != null && icon == null) icon = drawable(0x01080027);
    if (icon != null && v != null) { natural(icon); if (rtl()) place(icon, sides[1], sides[2], sides[3]); else place(sides[0], sides[1], icon, sides[3]); errorIcon = icon; }
    else if (errorIcon != null) { for (int i = 0; i < 4; i++) if (sides[i] == errorIcon) { sides[i] = null; vRequestLayout(); } errorIcon = null; }
    if (v != null && focused && attached) Popups.error(this, v);
    invalidate();
  }
  private Obj errorIcon;
  Object getError() { return error; }

  @Override boolean onTouchEvent(Motion e) {
    boolean hosted = movement == null || !Kit.code(vm.type(movement));
    boolean handled = false;
    if (movement != null && layout != null && enabled && buf instanceof Obj && !hosted)
      handled = (int) vm.call(movement, "onTouchEvent", "(Landroid/widget/TextView;Landroid/text/Spannable;" + Motion.TYPE + ")Z", peer, buf, e.peer) != 0;
    if (layout != null && enabled && (linksClickable && autoLink != 0 || TextMethods.isLinks(movement)) && e.masked() < 2) {
      Object link = linkAt(e.x(), e.y());
      if (link != null) {
        if (e.masked() == 1) vm.call(link, "onClick", "(Landroid/view/View;)V", peer);
        return true;
      }
    }
    boolean editing = keys != null || selectable;
    if (!editing || layout == null || !enabled) return super.onTouchEvent(e) || handled;
    switch (e.masked()) {
      case 0 -> {
        boolean again = vm.framework.now() - upAt < 300 && Math.hypot(e.x() - downX, e.y() - downY) < 200;
        taps = again && focused ? taps + 1 : 1;
        picked = null;
        downX = e.x(); downY = e.y(); downScroll = scrollY; startScrollX = scrollX; dragged = false;
        if (taps > 1 && chars() != null && length() > 0) {
          int at = at(downX, downY);
          if (taps == 2) selectWord(at); else selectParagraph(at);
          super.onTouchEvent(e);
          cancelLongPress();
          claim(true);
          return true;
        }
      }
      case 2 -> {
        if (picked != null && (longPressed || taps > 1) && Math.hypot(downX - e.x(), downY - e.y()) > 16) { // still down after a word was chosen: the selection follows the finger
          int[] word = word(at(e.x(), e.y()));
          ActionModes.hold(this);
          chars().select(Math.min(picked[0], word[0]), Math.max(picked[1], word[1]));
          claim(true);
          return true;
        }
        float dx = downX - e.x(), dy = downY - e.y();
        int roomY = Math.max(0, query("getHeight", "()I") - (height - vPad("Top") - vPad("Bottom"))), roomX = dragX(Integer.MAX_VALUE, downScroll) - dragX(0, downScroll);
        if (dragged || Math.abs(dy) > 16 && roomY > 0 || Math.abs(dx) > 16 && roomX > 0) {
          if (!dragged) claim(true);
          dragged = true;
          cancelLongPress();
          vPressed(false);
          int next = Math.max(0, Math.min(roomY, downScroll + Math.round(dy)));
          vScrollTo(dragX(startScrollX + Math.round(dx), next), next);
        }
      }
      default -> {}
    }
    boolean had = focused, long_ = longPressed;
    boolean result = super.onTouchEvent(e);
    if (e.masked() == 1) {
      upAt = vm.framework.now();
      if (picked != null) {
        if (taps > 1) ActionModes.text(this); else ActionModes.moved(this);
        picked = null;
        return true;
      }
    }
    if (e.masked() == 1 && !dragged && !long_ && pointIn(e.x(), e.y(), 16)) {
      GuestText t = chars();
      if (t != null && (focused || keys == null)) {
        int at = at(e.x(), e.y());
        if (!(selectAllOnFocus && !had) && (keys != null || hasSelection())) t.select(at, at);
        ActionModes.close(this);
        if (keys != null && !(selectAllOnFocus && !had)) vm.framework.windows.selections.tapped(this);
      }
      if (keys != null && focused && showSoftInput) vm.framework.keyboard(true);
      return true;
    }
    return result;
  }
  private float downX, downY;
  private long upAt = -1000;
  private int taps;
  private int[] picked; // the word chosen by a gesture that is still going on
  private void selectWord(int at) {
    int[] word = word(at);
    // Nothing to choose at a space or past the end of the text: only the cursor goes there.
    if (word[0] == word[1] || buf.toString().substring(word[0], word[1]).isBlank()) word = new int[] {at, at}; else picked = word;
    chars().select(word[0], word[1]);
  }
  private void selectParagraph(int at) {
    String s = buf.toString();
    int from = s.lastIndexOf('\n', at - 1) + 1, to = s.indexOf('\n', at);
    picked = new int[] {from, to < 0 ? s.length() : to};
    chars().select(picked[0], picked[1]);
  }
  private int downScroll, startScrollX;
  private boolean dragged;
  final Object linkAt(float x, float y) {
    GuestText t = chars();
    if (t == null) return null;
    float lx = x - vPad("Left") + scrollX;
    float ly = y - getTotalPaddingTop() + scrollY;
    if (ly < 0 || ly >= query("getHeight", "()I")) return null;
    int line = query("getLineForVertical", "(I)I", (int) ly);
    if (lx < Float.intBitsToFloat((int) vm.call(layout, "getLineLeft", "(I)F", line)) || lx > Float.intBitsToFloat((int) vm.call(layout, "getLineRight", "(I)F", line))) return null;
    int at = query("getOffsetForHorizontal", "(IF)I", line, Float.floatToIntBits(lx));
    var found = t.spans(vm, at, at, "Landroid/text/style/ClickableSpan;");
    return found.isEmpty() ? null : found.get(0).what();
  }

  @Override boolean defaultLongClick() {
    if ((keys != null || selectable) && layout != null && chars() != null) {
      if (!focused) requestFocus(130);
      selectWord(at(downX, downY));
      ActionModes.text(this);
      return true;
    }
    return super.defaultLongClick();
  }
  @Override boolean onDragEvent(Drags.Event e) {
    if (getEditableText() == null || !enabled) return false;
    switch (e.action) {
      case Drags.ENTERED -> vRequestFocus(130, null);
      case Drags.LOCATION -> place(e);
      case Drags.DROP -> { place(e); performReceiveContent(Received.make(vm, e.getClipData(), 3, 0)); }
      default -> {}
    }
    return true;
  }
  private void place(Drags.Event e) { int at = getOffsetForPosition(e.x, e.y); if (at >= 0) { chars().select(at, at); invalidate(); } }
  @Override Obj onReceiveContent(Obj content) { Received.insert(this, (Received) content.data); return null; }
  @Hosts.Internal final void paste(String s) {
    GuestText t = chars();
    int a = t == null ? length() : t.selectionStart(), b = t == null ? length() : t.selectionEnd();
    replace(Math.max(0, Math.min(a, b)), a < 0 ? length() : Math.max(a, b), s);
  }
  boolean onTextContextMenuItem(int item) {
    GuestText t = chars();
    int from = t == null ? 0 : Math.max(0, Math.min(t.selectionStart(), t.selectionEnd())), to = t == null ? length() : Math.max(from, Math.max(t.selectionStart(), t.selectionEnd()));
    switch (item) {
      case 0x0102001f -> { // the actions for all of the text take the place of those before
        if (t == null) return true;
        t.select(0, t.length());
        ActionModes.again(this);
        return true;
      }
      case 0x01020020, 0x01020021 -> {
        if (from == to || password) return false;
        Obj manager = (Obj) vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "clipboard");
        Object clip = vm.callStatic("Landroid/content/ClipData;", "newPlainText", "(" + CHARS + CHARS + ")Landroid/content/ClipData;", null, buf.toString().substring(from, to));
        vm.call(manager, "setPrimaryClip", "(Landroid/content/ClipData;)V", clip);
        vm.framework.windows.selections.copied();
        if (item == 0x01020020) replace(from, to, ""); else if (t != null) t.select(to, to);
        ActionModes.close(this);
        return true;
      }
      case 0x01020035 -> {
        if (from == to || password) return false;
        share(buf.toString().substring(from, to));
        t.select(to, to);
        ActionModes.close(this);
        return true;
      }
      case 0x01020022, 0x01020031 -> {
        Obj manager = (Obj) vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "clipboard");
        Obj clip = (Obj) vm.call(manager, "getPrimaryClip", "()Landroid/content/ClipData;");
        if (clip != null) performReceiveContent(Received.make(vm, clip, 1, item == 0x01020031 ? 1 : 0));
        ActionModes.close(this);
        return true;
      }
      default -> { return false; }
    }
  }

  @Override void onFocusChanged(boolean gain, int direction, Obj rect) {
    GuestText t = chars();
    if (gain && t != null && keys != null) {
      if (selectAllOnFocus) t.select(0, t.length());
      else if (t.selectionStart() < 0) t.select(t.length(), t.length());
      if (!vm.framework.windows.touchMode && t.selectionStart() == t.selectionEnd() && direction != 0 && !selectAllOnFocus) t.select(t.length(), t.length());
    }
    if (!gain) { enterDown = false; clearComposingText(); ActionModes.close(this); }
    super.onFocusChanged(gain, direction, rect);
  }
  @Override boolean takesFocus() { return keys != null || selectable; }
  @Override void getFocusedRect(Obj rect) {
    if (layout == null || getSelectionEnd() < 0) { super.getFocusedRect(rect); return; }
    int line = query("getLineForOffset", "(I)I", getSelectionEnd());
    int x = Math.round(Float.intBitsToFloat((int) vm.call(layout, "getPrimaryHorizontal", "(I)F", getSelectionEnd())));
    int dy = top() + offset();
    Rects.set(rect, x + vPad("Left") - 2, lineTop(line) + dy, x + vPad("Left") + 2, query("getLineBottom", "(I)I", line) + dy);
  }

  // ---------------------------------------------------------------- input connection and state

  @Override boolean onCheckIsTextEditor() { return inputType != 0; }
  @Override Object onCreateInputConnection(Obj info) {
    if (!onCheckIsTextEditor() || !enabled || getEditableText() == null) return null;
    int options = imeOptions;
    if ((options & 255) == 0) options |= action();
    if (multiline(inputType)) options |= 0x40000000;
    Beans.set(info, "inputType", inputType);
    Beans.set(info, "imeOptions", options);
    Beans.set(info, "privateImeOptions", privateIme);
    Beans.set(info, "actionLabel", imeActionLabel);
    Beans.set(info, "actionId", actionId);
    Beans.set(info, "extras", extras);
    Beans.set(info, "hintText", hintValue);
    Beans.set(info, "initialSelStart", getSelectionStart());
    Beans.set(info, "initialSelEnd", getSelectionEnd());
    InputConnections.initialText(info, buf, 0);
    Beans.set(info, "initialCapsMode", vm.callStatic("Landroid/text/TextUtils;", "getCapsMode", "(" + CHARS + "II)I", buf, Math.max(0, getSelectionStart()), inputType));
    return InputConnections.over(vm, this);
  }

  @Override int[] onCreateDrawableState(int extra) {
    return singleLine ? super.onCreateDrawableState(extra) : mergeDrawableStates(super.onCreateDrawableState(extra + 1), new int[] {0x0101034d}); // several lines
  }

  @Override Obj onSaveInstanceState() {
    if (!freezes && !hasSelection() && !(edit && !text.isEmpty()) && getEditableText() == null) return super.onSaveInstanceState();
    Object copy = !freezes ? null : GuestText.spanned(buf) ? GuestText.spannable(vm, buf, GuestText.SPANNED) : buf;
    return saved(copy, getSelectionStart(), getSelectionEnd(), focused, error);
  }
  @Override void onRestoreInstanceState(Obj state) {
    if (state == null || !(state.data instanceof Saved s)) { super.onRestoreInstanceState(state); return; }
    if (s.values()[0] != null) setText(s.values()[0]);
    if (chars() != null && (int) s.values()[1] >= 0 && (int) s.values()[2] <= length()) chars().select((int) s.values()[1], (int) s.values()[2]);
    if (s.values()[4] != null) setError(s.values()[4]);
  }
  boolean getFreezesText() { return freezes; }
  void setFreezesText(boolean v) { freezes = v; }
  boolean didTouchFocusSelect() { return false; }
  boolean extractText(Obj request, Obj out) {
    if (getEditableText() == null) return false;
    Beans.set(out, "text", buf);
    Beans.set(out, "selectionStart", getSelectionStart());
    Beans.set(out, "selectionEnd", getSelectionEnd());
    Beans.set(out, "partialStartOffset", -1);
    Beans.set(out, "partialEndOffset", -1);
    Beans.set(out, "flags", singleLine ? 1 : 0);
    Beans.set(out, "hint", hintValue);
    return true;
  }
  void setExtractedText(Obj v) { setText(Beans.value(v, "text", CHARS)); }
  private boolean fillable() { return getEditableText() != null && inputType != 0; }
  @Override int getAutofillType() { return fillable() ? 1 : 0; }
  @Override Obj getAutofillValue() { return fillable() ? fills(1, chars().toString()) : null; }
  @Override void autofill(Obj value) {
    if (!fillable() || kind(value) != 1) return; // a phone only notes another kind in its log
    setText(Beans.value(value, "textValue", CHARS));
    if (this instanceof Edit e) e.setSelection(chars().toString().length());
  }

  static class Edit extends Text {
    Edit(Vm vm, Obj peer) { super(vm, peer); freezes = true; }
    @Override int defaultStyle() { return A.editTextStyle; }
    @Override boolean editsByDefault() { return true; }
    @Override void styled(Attrs a) { super.styled(a); freezes = true; }
    @Override boolean getFreezesText() { return true; }
    @Override boolean getDefaultEditable() { return true; }
    @Override Object getDefaultMovementMethod() { return vm.callStatic("Landroid/text/method/ArrowKeyMovementMethod;", "getInstance", "()Landroid/text/method/MovementMethod;"); }
    void setSelection(int at) { setSelection(at, at); }
    void setSelection(int from, int to) { vm.callStatic(GuestText.SELECTION, "setSelection", "(Landroid/text/Spannable;II)V", buf, from, to); }
    void selectAll() { chars().select(0, length()); }
    void extendSelection(int to) { chars().select(getSelectionStart(), to); }
    @Override void setEllipsize(Obj v) {
      if (v != null && "MARQUEE".equals(v.data)) throw new Vm.Thrown(new IllegalArgumentException("EditText cannot use the ellipsize mode TextUtils.TruncateAt.MARQUEE"));
      super.setEllipsize(v);
    }
    boolean styleShortcuts;
    void setStyleShortcutsEnabled(boolean v) { styleShortcuts = v; }
    boolean isStyleShortcutEnabled() { return styleShortcuts; }
    @Override Object getAccessibilityClassName() { return "android.widget.EditText"; }
  }

  /** AutoCompleteTextView and its multi-token variant, with suggestions in a popup list. */
  static final class Complete extends Edit {
    private Obj adapter;
    private Object itemClick, itemSelected, dismissed, validator, tokenizer;
    private int threshold = 2, dropWidth = Lp.WRAP, dropHeight = Lp.WRAP, dropAnchor, offsetX, offsetY;
    private Obj dropBackground;
    private boolean quiet;
    private Popups.Rows popup;
    Complete(Vm vm, Obj peer) { super(vm, peer); }
    @Override int defaultStyle() { return A.autoCompleteTextViewStyle; }
    @Override Object getAccessibilityClassName() { return role.equals("MultiAutoCompleteTextView") ? "android.widget.MultiAutoCompleteTextView" : "android.widget.AutoCompleteTextView"; }
    @Override boolean onKeyPreIme(int code, Keys e) {
      if (code != 4 || !isPopupShowing()) return super.onKeyPreIme(code, e);
      if (e.action == 1) dismissDropDown();
      return true;
    }
    @Override void styled(Attrs a) {
      super.styled(a);
      threshold = a.i(A.completionThreshold, 2);
      dropBackground = a.drawable(A.popupBackground);
      dropWidth = a.size(A.dropDownWidth, Lp.WRAP);
      dropHeight = a.size(A.dropDownHeight, Lp.WRAP);
      dropAnchor = a.res(A.dropDownAnchor, 0);
      offsetX = a.px(A.dropDownHorizontalOffset, 0);
      offsetY = a.px(A.dropDownVerticalOffset, 0);
    }
    Obj getAdapter() { return adapter; }
    void setAdapter(Obj v) { adapter = v; if (popup != null) popup.setAdapter(v); }
    int getThreshold() { return threshold; }
    void setThreshold(int v) { threshold = Math.max(1, v); }
    void setOnItemClickListener(Object o) { itemClick = o; }
    Object getOnItemClickListener() { return itemClick; }
    void setOnItemSelectedListener(Object o) { itemSelected = o; }
    void setOnDismissListener(Object o) { dismissed = o; if (popup != null) popup.setOnDismissListener(o); }
    void setValidator(Object v) { validator = v; }
    Object getValidator() { return validator; }
    void performValidation() {
      if (validator == null || (int) vm.call(validator, "isValid", "(" + CHARS + ")Z", buf) != 0) return;
      setText(vm.call(validator, "fixText", "(" + CHARS + ")" + CHARS, buf));
    }
    void setTokenizer(Object v) { tokenizer = v; }
    void setDropDownWidth(int v) { dropWidth = v; }
    int getDropDownWidth() { return dropWidth; }
    void setDropDownHeight(int v) { dropHeight = v; }
    int getDropDownHeight() { return dropHeight; }
    void setDropDownAnchor(int v) { dropAnchor = v; }
    int getDropDownAnchor() { return dropAnchor; }
    void setDropDownBackgroundDrawable(Obj d) { dropBackground = d; if (popup != null) popup.setBackgroundDrawable(d); }
    void setDropDownBackgroundResource(int id) { setDropDownBackgroundDrawable(drawable(id)); }
    Obj getDropDownBackground() { return dropBackground; }
    void setDropDownHorizontalOffset(int v) { offsetX = v; }
    void setDropDownVerticalOffset(int v) { offsetY = v; }
    int getDropDownHorizontalOffset() { return offsetX; }
    int getDropDownVerticalOffset() { return offsetY; }
    private Object completionHint;
    int hintView; // the layout of the line that shows it below the list
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setCompletionHint(Object v) { completionHint = v; }
    Object getCompletionHint() { return completionHint; }
    int inputMethodMode;
    void setInputMethodMode(int v) { inputMethodMode = v; }
    int getInputMethodMode() { return inputMethodMode; }
    void clearListSelection() { if (popup != null) popup.clearListSelection(); }
    void setListSelection(int v) { if (popup != null) popup.setSelection(v); }
    int getListSelection() { return popup == null ? -1 : popup.getSelectedItemPosition(); }
    boolean isPopupShowing() { return popup != null && popup.isShowing(); }
    boolean isPerformingCompletion() { return quiet; }
    @Hosts.Sig("(Ljava/lang/CharSequence;Z)") void setText(Object v, boolean filter) {
      if (filter) { setText(v); return; }
      quiet = true;
      try { setText(v); } finally { quiet = false; }
    }
    @Override public void after() { super.after(); suggest(); }
    private void suggest() {
      if (quiet || adapter == null || !attached || !focused) return;
      String s = text;
      if (tokenizer != null) {
        int end = getSelectionEnd(), start = (int) vm.call(tokenizer, "findTokenStart", "(" + CHARS + "I)I", buf, end);
        s = s.substring(start, Math.max(start, end));
      }
      if (s.length() < threshold) { dismissDropDown(); Lists.filter(vm, adapter, null, null); return; }
      Lists.filter(vm, adapter, s, count -> { if (count > 0 && focused && attached) showDropDown(); else dismissDropDown(); });
    }
    boolean enoughToFilter() { return text.length() >= threshold; }
    void showDropDown() {
      if (popup == null) {
        Obj made = vm.allocate("Landroid/widget/ListPopupWindow;");
        vm.call(made, "<init>", "(Landroid/content/Context;)V", context);
        popup = (Popups.Rows) made.data;
        popup.picked = this::pick;
        if (dismissed != null) popup.setOnDismissListener(dismissed);
        if (dropBackground != null) popup.setBackgroundDrawable(dropBackground);
      }
      popup.setAdapter(adapter);
      View anchor = dropAnchor == 0 ? this : getRootView().find(dropAnchor);
      popup.setAnchorView(anchor == null ? this : anchor);
      popup.setWidth(dropWidth == Lp.WRAP ? (anchor == null ? this : anchor).width : dropWidth);
      popup.setHeight(dropHeight);
      popup.setHorizontalOffset(offsetX);
      popup.setVerticalOffset(offsetY);
      popup.focusable = false;
      popup.setPromptPosition(1);
      popup.setPromptView(completionHint == null || completionHint.toString().isEmpty() ? null : hintLine());
      popup.show();
    }
    private View hintLine() {
      View line = (View) ((Layouts) Layouts.from(vm, (Obj) context).data).inflate(hintView == 0 ? vm.resources.identifier("simple_dropdown_hint", "layout", "android") : hintView, (View) null, false);
      if (line.find(0x01020014) instanceof Text words) words.setText(completionHint);
      return line;
    }
    void dismissDropDown() { if (popup != null) popup.dismiss(); }
    private void pick(Widget row, int position, long id) {
      Object item = vm.call(adapter, "getItem", "(I)Ljava/lang/Object;", position);
      quiet = true;
      try {
        Object value = vm.call(peer, "convertSelectionToString", "(Ljava/lang/Object;)" + CHARS, item);
        if (tokenizer != null) {
          int end = getSelectionEnd(), start = (int) vm.call(tokenizer, "findTokenStart", "(" + CHARS + "I)I", buf, end);
          replace(start, end, vm.call(tokenizer, "terminateToken", "(" + CHARS + ")" + CHARS, value));
        } else vm.call(peer, "replaceText", "(" + CHARS + ")V", value);
      } finally { quiet = false; }
      popup.dismiss();
      if (itemClick != null) vm.call(itemClick, "onItemClick", "(Landroid/widget/AdapterView;Landroid/view/View;IJ)V", popup.list == null ? null : popup.list.peer, row == null ? null : row.peer, position, id);
    }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void replaceText(Object v) { clearComposingText(); setText(v); if (chars() != null) chars().select(length(), length()); }
    Object convertSelectionToString(Object item) { return Lists.label(vm, adapter, item); }
    /** Take what is chosen in the open list, or its first row. */
    void performCompletion() {
      if (!isPopupShowing()) return;
      int at = Math.max(0, popup.getSelectedItemPosition());
      if (at < (int) vm.call(adapter, "getCount", "()I")) pick(popup.getSelectedView() instanceof Widget row ? row : null, at, (long) vm.call(adapter, "getItemId", "(I)J", at));
    }
    void refreshAutoCompleteResults() { suggest(); }
    @Hosts.Sig("(Ljava/lang/CharSequence;I)") void performFiltering(Object v, int code) { suggest(); }
    void onFilterComplete(int n) {}
    Object getFilter() { return adapter == null ? null : vm.call(adapter, "getFilter", "()Landroid/widget/Filter;"); }
    @Override void onFocusChanged(boolean gain, int direction, Obj rect) {
      super.onFocusChanged(gain, direction, rect);
      if (!gain) { performValidation(); dismissDropDown(); }
    }
    @Override void onDetachedFromWindow() { dismissDropDown(); super.onDetachedFromWindow(); }
  }

  static final class Chrono extends Text {
    private long base;
    private boolean running, down;
    private String format;
    private Object tick;
    Chrono(Vm vm, Obj peer) { super(vm, peer); base = vm.framework.now(); }
    @Override void styled(Attrs a) { super.styled(a); format = a.string(A.format); down = a.b(A.countDown, false); show(); }
    void setBase(long v) { base = v; show(); if (tick != null) vm.call(tick, "onChronometerTick", "(Landroid/widget/Chronometer;)V", peer); }
    long getBase() { return base; }
    void setFormat(String v) { format = v; } // shows at the next tick
    String getFormat() { return format; }
    void setCountDown(boolean v) { down = v; show(); }
    boolean isCountDown() { return down; }
    void setOnChronometerTickListener(Object o) { tick = o; }
    Object getOnChronometerTickListener() { return tick; }
    void start() { running = true; next(); }
    void stop() { running = false; generation++; }
    private int generation;
    private void next() {
      int mine = ++generation;
      show();
      long elapsed = Math.floorMod(vm.framework.now() - base, 1000L);
      vm.framework.loopers.postMain(() -> {
        if (!running || mine != generation) return;
        if (attached && tick != null) vm.call(tick, "onChronometerTick", "(Landroid/widget/Chronometer;)V", peer);
        next();
      }, (int) (1000 - elapsed));
    }
    private void show() {
      long s = (down ? base - vm.framework.now() : vm.framework.now() - base) / 1000;
      boolean minus = s < 0;
      s = Math.abs(s);
      String time = s >= 3600 ? String.format("%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String.format("%02d:%02d", s / 60, s % 60);
      if (minus) time = "\u2212" + time;
      setText(format == null ? time : String.format(format, time));
    }
    @Override Object getAccessibilityClassName() { return "android.widget.Chronometer"; }
  }

  static final class Clock extends Text {
    private Object f12 = "h:mm a", f24 = "HH:mm", described;
    private String zone;
    Clock(Vm vm, Obj peer) { super(vm, peer); }
    @Override void styled(Attrs a) {
      super.styled(a);
      if (a.has(A.format12Hour)) f12 = a.text(A.format12Hour);
      if (a.has(A.format24Hour)) f24 = a.text(A.format24Hour);
      zone = a.string(A.timeZone); // the first time shows once it is attached
    }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setFormat12Hour(Object v) { f12 = v; show(); }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setFormat24Hour(Object v) { f24 = v; show(); }
    Object getFormat12Hour() { return f12; }
    Object getFormat24Hour() { return f24; }
    void setTimeZone(String v) { zone = v; show(); }
    String getTimeZone() { return zone; }
    boolean is24HourModeEnabled() { return (int) vm.callStatic("Landroid/text/format/DateFormat;", "is24HourFormat", "(Landroid/content/Context;)Z", context) != 0; }
    void refreshTime() { show(); }
    private int generation;
    private void show() {
      Object pattern = is24HourModeEnabled() ? f24 == null ? f12 : f24 : f12 == null ? f24 : f12;
      if (pattern == null) pattern = "h:mm a";
      Obj calendar = null;
      Object value = vm.callStatic("Landroid/text/format/DateFormat;", "format", "(" + CHARS + "J)" + CHARS, pattern, shifted());
      if (!value.toString().equals(text)) setText(value);
    }
    // DateFormat formats in the device's zone, so shift the instant for another one.
    private long shifted() {
      long now = System.currentTimeMillis();
      if (zone == null) return now;
      return now + java.util.TimeZone.getTimeZone(zone).getOffset(now) - java.util.TimeZone.getDefault().getOffset(now);
    }
    @Override void onAttachedToWindow() { super.onAttachedToWindow(); tick(++generation); }
    @Override void onDetachedFromWindow() { super.onDetachedFromWindow(); generation++; }
    private void tick(int mine) {
      if (mine != generation) return;
      show();
      vm.framework.loopers.postMain(() -> tick(mine), (int) (1000 - System.currentTimeMillis() % 1000));
    }
    @Override Object getAccessibilityClassName() { return "android.widget.TextClock"; }
  }
}
