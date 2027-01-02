package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** ViewGroup.LayoutParams and its platform subclasses. Public fields carry their Android names. */
class Lp implements Hosts.Attached {
  static final int MATCH = -1, WRAP = -2;
  final Vm vm;
  final Obj peer;
  public int width, height;
  public Object layoutAnimationParameters;

  Lp(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  static <T extends Lp> T make(Vm vm, String type, Class<T> as) {
    Obj peer = vm.allocate(type);
    T lp;
    try { lp = as.getDeclaredConstructor(Vm.class, Obj.class).newInstance(vm, peer); }
    catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    peer.data = lp;
    return lp;
  }

  void init(int w, int h) { width = w; height = h; }
  void init(Obj context, Obj set) { read(new Attrs(vm, context, set, 0, 0), true); }
  void init(Lp src) { width = src.width; height = src.height; }
  void init() {}

  void read(Attrs a, boolean required) {
    if (required && (!a.has(A.layout_width) || !a.has(A.layout_height)) && !(this instanceof Row) && !(this instanceof Table) && !(this instanceof Radio)
        && !(this instanceof GridBox.Params))
      throw new Vm.Thrown(new UnsupportedOperationException("Binary XML: You must supply a layout_width and layout_height attribute."));
    width = a.size(A.layout_width, width);
    height = a.size(A.layout_height, height);
  }

  void resolveLayoutDirection(int direction) {}
  /** As a view does it, reaching an app's own parameters: ConstraintLayout turns start and end into left and right there. */
  final void resolve(int direction) {
    if (Hosts.Overrides.of(vm, peer).has(vm, peer, "resolveLayoutDirection", "(I)V")) vm.call(peer, "resolveLayoutDirection", "(I)V", direction);
    else resolveLayoutDirection(direction);
  }

  static class Margin extends Lp {
    static final int NONE = Integer.MIN_VALUE;
    public int leftMargin, topMargin, rightMargin, bottomMargin;
    private int start = NONE, end = NONE, left, right, direction;
    private boolean wrote;
    Margin(Vm vm, Obj peer) { super(vm, peer); }
    /** Which constructor an app calls is settled when it is compiled: the one for plain parameters, init(Lp), takes no margins. */
    void init(Margin m) {
      super.init(m);
      leftMargin = m.leftMargin;
      topMargin = m.topMargin;
      rightMargin = m.rightMargin;
      bottomMargin = m.bottomMargin;
      start = m.start;
      end = m.end;
      left = m.left;
      right = m.right;
      wrote = m.wrote;
      direction = m.direction;
    }
    /** As a group turns another group's parameters into its own: the margins stay, for apps since Android 7. */
    final void convert(Lp src) {
      if (src instanceof Margin m && vm.framework.targetSdk() >= 24) init(m); else init(src);
    }
    @Override void read(Attrs a, boolean required) {
      super.read(a, required);
      int all = a.px(A.layout_margin, -1);
      if (all >= 0) { leftMargin = topMargin = rightMargin = bottomMargin = all; return; }
      int x = a.px(A.layout_marginHorizontal, -1), y = a.px(A.layout_marginVertical, -1);
      leftMargin = x >= 0 ? x : a.px(A.layout_marginLeft, 0);
      rightMargin = x >= 0 ? x : a.px(A.layout_marginRight, 0);
      topMargin = y >= 0 ? y : a.px(A.layout_marginTop, 0);
      bottomMargin = y >= 0 ? y : a.px(A.layout_marginBottom, 0);
      start = a.px(A.layout_marginStart, NONE);
      end = a.px(A.layout_marginEnd, NONE);
      if (!vm.framework.relative()) {
        if (x < 0 && start != NONE && !a.has(A.layout_marginLeft)) leftMargin = start;
        if (x < 0 && end != NONE && !a.has(A.layout_marginRight)) rightMargin = end;
        start = end = NONE;
      }
      resolveLayoutDirection(0);
    }
    void setMargins(int l, int t, int r, int b) {
      leftMargin = l;
      topMargin = t;
      rightMargin = r;
      bottomMargin = b;
      start = end = NONE;
      wrote = false;
    }
    void setMarginsRelative(int s, int t, int e, int b) {
      topMargin = t;
      bottomMargin = b;
      setMarginStart(s);
      setMarginEnd(e);
    }
    private void remember() {
      if (!wrote) { left = leftMargin; right = rightMargin; wrote = true; }
    }
    void setMarginStart(int v) { remember(); start = v; resolveLayoutDirection(direction); }
    void setMarginEnd(int v) { remember(); end = v; resolveLayoutDirection(direction); }
    int getMarginStart() { return start != NONE ? start : direction == 1 ? rightMargin : leftMargin; }
    int getMarginEnd() { return end != NONE ? end : direction == 1 ? leftMargin : rightMargin; }
    boolean isMarginRelative() { return start != NONE || end != NONE; }
    int getLayoutDirection() { return direction; }
    void setLayoutDirection(int d) { direction = d; }
    @Override void resolveLayoutDirection(int d) {
      direction = d;
      if (start == NONE && end == NONE) return;
      remember();
      int first = start != NONE ? start : d == 1 ? right : left, last = end != NONE ? end : d == 1 ? left : right;
      leftMargin = d == 1 ? last : first;
      rightMargin = d == 1 ? first : last;
    }
  }

  static class Frame extends Margin {
    public int gravity = -1;
    Frame(Vm vm, Obj peer) { super(vm, peer); }
    void init(int w, int h, int gravity) { init(w, h); this.gravity = gravity; }
    void init(Frame src) { init((Margin) src); gravity = src.gravity; }
    @Override void read(Attrs a, boolean required) { super.read(a, required); gravity = a.i(A.layout_gravity, -1); }
  }

  static class Linear extends Margin {
    public int gravity = -1;
    public float weight;
    Linear(Vm vm, Obj peer) { super(vm, peer); }
    void init(int w, int h, float weight) { init(w, h); this.weight = weight; }
    void init(Linear src) { init((Margin) src); gravity = src.gravity; weight = src.weight; }
    @Override void read(Attrs a, boolean required) {
      super.read(a, required);
      gravity = a.i(A.layout_gravity, -1);
      weight = a.f(A.layout_weight, 0);
    }
  }

  /** Of a RadioGroup: a size nobody gives is the content's. */
  static class Radio extends Linear {
    Radio(Vm vm, Obj peer) { super(vm, peer); }
    @Override void read(Attrs a, boolean required) {
      super.read(a, false);
      width = a.size(A.layout_width, WRAP);
      height = a.size(A.layout_height, WRAP);
    }
  }

  static class Table extends Linear {
    Table(Vm vm, Obj peer) { super(vm, peer); width = MATCH; height = WRAP; }
    @Override void init(int w, int h) { super.init(MATCH, h); }
    @Override void init(int w, int h, float weight) { init(MATCH, h); this.weight = weight; }
    @Override void init() { width = MATCH; height = WRAP; }
    @Override void init(Lp src) { super.init(src); width = MATCH; }
    @Override void init(Margin src) { super.init(src); width = MATCH; if (src instanceof Table t) weight = t.weight; }
    @Override void read(Attrs a, boolean required) { super.read(a, false); width = MATCH; height = a.size(A.layout_height, WRAP); }
  }

  static class Row extends Linear {
    public int column = -1, span = 1;
    int before, after; // the room a cell with its own gravity leaves in its columns
    Row(Vm vm, Obj peer) { super(vm, peer); width = MATCH; height = WRAP; }
    @Override void init() { width = MATCH; height = WRAP; }
    void init(int column) { init(); this.column = column; }
    @Override void read(Attrs a, boolean required) {
      super.read(a, false);
      width = a.size(A.layout_width, MATCH);
      height = a.size(A.layout_height, WRAP);
      column = a.i(A.layout_column, -1);
      span = Math.max(1, a.i(A.layout_span, 1));
    }
  }

  static final class Relative extends Margin {
    static final int TRUE = -1;
    // Rule numbers are RelativeLayout's public constants. The attribute for each is in the same place.
    static final int[] ATTRS = {A.layout_toLeftOf, A.layout_toRightOf, A.layout_above, A.layout_below, A.layout_alignBaseline,
        A.layout_alignLeft, A.layout_alignTop, A.layout_alignRight, A.layout_alignBottom, A.layout_alignParentLeft,
        A.layout_alignParentTop, A.layout_alignParentRight, A.layout_alignParentBottom, A.layout_centerInParent,
        A.layout_centerHorizontal, A.layout_centerVertical, A.layout_toStartOf, A.layout_toEndOf, A.layout_alignStart,
        A.layout_alignEnd, A.layout_alignParentStart, A.layout_alignParentEnd};
    final int[] rules = new int[22];
    public boolean alignWithParent;
    int l, t, r, b;
    Relative(Vm vm, Obj peer) { super(vm, peer); }
    void init(Relative src) {
      init((Margin) src);
      System.arraycopy(src.rules, 0, rules, 0, 22);
      alignWithParent = src.alignWithParent;
    }
    @Override void read(Attrs a, boolean required) {
      super.read(a, required);
      for (int i = 0; i < 22; i++) {
        Themes.Resolved v = a.get(ATTRS[i]);
        if (v != null) rules[i] = v.id() != 0 ? v.id() : v.value().type() == 18 ? v.value().data() != 0 ? TRUE : 0 : v.value().data();
      }
      alignWithParent = a.b(A.layout_alignWithParentIfMissing, false);
    }
    void addRule(int verb) { rules[verb] = TRUE; }
    void addRule(int verb, int subject) { rules[verb] = subject; }
    void removeRule(int verb) { rules[verb] = 0; }
    int getRule(int verb) { return rules[verb]; }
    int[] getRules() { return rules; }
    /** Rules with start and end turned into sides. */
    int[] sides(boolean rtl) {
      int[] out = rules.clone();
      int[][] pairs = {{16, 17, 0, 1}, {18, 19, 5, 7}, {20, 21, 9, 11}};
      for (int[] p : pairs) {
        int start = out[p[0]], end = out[p[1]];
        if (start != 0 || end != 0) {
          if (start != 0) out[rtl ? p[3] : p[2]] = start;
          if (end != 0) out[rtl ? p[2] : p[3]] = end;
        }
        out[p[0]] = out[p[1]] = 0;
      }
      return out;
    }
  }

  static class ListItem extends Lp {
    public int viewType;
    ListItem(Vm vm, Obj peer) { super(vm, peer); }
    void init(int w, int h, int type) { init(w, h); viewType = type; }
  }

  static class Bar extends Margin {
    public int gravity = 0x800013;
    Bar(Vm vm, Obj peer) { super(vm, peer); }
    void init(int gravity) { init(WRAP, MATCH); this.gravity = gravity; }
    void init(int w, int h, int gravity) { init(w, h); this.gravity = gravity; }
    void init(Bar src) { init((Margin) src); gravity = src.gravity; }
    @Override void read(Attrs a, boolean required) { super.read(a, required); gravity = a.i(A.layout_gravity, 0); }
  }

  static final class ToolbarParams extends Bar {
    boolean system;
    ToolbarParams(Vm vm, Obj peer) { super(vm, peer); }
  }

  /** WindowManager.LayoutParams. */
  static final class Window extends Lp {
    public int x, y, type = 2, flags, privateFlags, softInputMode, gravity, format = -1, windowAnimations, rotationAnimation;
    public boolean preferMinimalPostProcessing;
    public int screenOrientation = -1, preferredDisplayModeId, systemUiVisibility, subtreeSystemUiVisibility, memoryType;
    public int layoutInDisplayCutoutMode, setFitInsetsTypes = 7;
    public float horizontalMargin, verticalMargin, horizontalWeight, verticalWeight;
    public float alpha = 1, dimAmount = 1, screenBrightness = -1, buttonBrightness = -1, preferredRefreshRate;
    public Object token, packageName;
    Object title = "", accessibilityTitle;
    int fitTypes = 7, fitSides = 15, blurBehind, colorMode;
    boolean fitIgnoringVisibility;
    Window(Vm vm, Obj peer) { super(vm, peer); width = height = MATCH; }
    void init(int type) { this.type = type; }
    void init(int type, int flags) { this.type = type; this.flags = flags; }
    void init(int type, int flags, int format) { init(type, flags); this.format = format; }
    void init(int w, int h, int type, int flags, int format) { width = w; height = h; init(type, flags, format); } // (int, int) is type and flags here
    void init(int w, int h, int x, int y, int type, int flags, int format) { init(w, h, type, flags, format); this.x = x; this.y = y; }
    void setTitle(Object v) { title = v == null ? "" : v; }
    Object getTitle() { return title; }
    int getFitInsetsTypes() { return fitTypes; }
    void setFitInsetsTypes(int v) { fitTypes = v; }
    int getFitInsetsSides() { return fitSides; }
    void setFitInsetsSides(int v) { fitSides = v; }
    boolean isFitInsetsIgnoringVisibility() { return fitIgnoringVisibility; }
    void setFitInsetsIgnoringVisibility(boolean v) { fitIgnoringVisibility = v; }
    int getBlurBehindRadius() { return blurBehind; }
    void setBlurBehindRadius(int v) { blurBehind = v; }
    void setColorMode(int v) { colorMode = v; }
    int getColorMode() { return colorMode; }
    // Wishes of the app about the panel and the compositor, which a headless screen has none of.
    private boolean touchWallpaper = true, keyboardCapture, hdr = true, boost = true, balanced = true;
    private float headroom;
    boolean areWallpaperTouchEventsEnabled() { return touchWallpaper; }
    void setWallpaperTouchEventsEnabled(boolean v) { touchWallpaper = v; }
    boolean canPlayMoveAnimation() { return (privateFlags & 0x40) == 0; }
    void setCanPlayMoveAnimation(boolean v) { if (v) privateFlags &= ~0x40; else privateFlags |= 0x40; }
    boolean hasKeyboardCapture() { return keyboardCapture; }
    void setKeyboardCaptureEnabled(boolean v) { keyboardCapture = v; }
    boolean isHdrConversionEnabled() { return hdr; }
    void setHdrConversionEnabled(boolean v) { hdr = v; }
    boolean getFrameRateBoostOnTouchEnabled() { return boost; }
    void setFrameRateBoostOnTouchEnabled(boolean v) { boost = v; }
    boolean isFrameRatePowerSavingsBalanced() { return balanced; }
    void setFrameRatePowerSavingsBalanced(boolean v) { balanced = v; }
    float getDesiredHdrHeadroom() { return headroom; }
    void setDesiredHdrHeadroom(float v) { headroom = v; }
    int describeContents() { return 0; }
    static boolean mayUseInputMethod(int flags) { return (flags & 0x20008) == 0 || (flags & 0x20008) == 0x20008; }
    @Override public String toString() {
      return "{(" + x + "," + y + ")(" + size(width) + "x" + size(height) + ")" + (gravity == 0 ? "" : " gr=" + Integer.toHexString(gravity)) + " ty=" + type + " fl=" + Integer.toHexString(flags) + "}";
    }
    private static String size(int v) { return v == MATCH ? "fill" : v == WRAP ? "wrap" : Integer.toString(v); }
    int copyFrom(Window o) {
      int changed = 0;
      if (width != o.width || height != o.height || x != o.x || y != o.y || gravity != o.gravity) changed |= 1;
      if (flags != o.flags) changed |= 4;
      if (softInputMode != o.softInputMode) changed |= 512;
      if (alpha != o.alpha) changed |= 128;
      if (dimAmount != o.dimAmount) changed |= 32;
      copy(o);
      return changed;
    }
    @Hosts.Internal void copy(Window o) {
      Object mine = token;
      for (var f : Window.class.getFields()) try {
        if (!java.lang.reflect.Modifier.isStatic(f.getModifiers())) f.set(this, f.get(o));
      } catch (IllegalAccessException e) { throw new AssertionError(e); }
      if (mine != null) token = mine; // a window stays with its activity
      title = o.title;
      fitTypes = o.fitTypes;
      fitSides = o.fitSides;
      blurBehind = o.blurBehind;
      fitIgnoringVisibility = o.fitIgnoringVisibility;
    }
  }
}
