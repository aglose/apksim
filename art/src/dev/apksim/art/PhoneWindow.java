package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.List;

/** android.view.Window for activities and dialogs, with its decor view. */
final class PhoneWindow implements Hosts.Attached {
  static final String TYPE = "Landroid/view/Window;";
  static final int CONTENT = 0x01020002;
  final Vm vm;
  final Framework fw;
  final Obj peer;
  Obj context;
  Screen screen;
  Dialogs dialog;
  Object callback;
  Lp.Window params;
  Win win;
  Decor decor;
  Box.Linear frame;
  Group content;
  Bars.Platform bar;
  int features = 1 << 6 | 1 << 1; // options panel and context menu
  boolean floating, noTitle, actionBar, overlayBar, translucentBars, decorFits, shown, contrastStatus, contrastNavigation = true;
  int statusColor, navigationColor, dividerColor, volume = Integer.MIN_VALUE, uiOptions;
  Object title = "";
  Obj background;
  Object insetsAnimation;
  private Attrs theme;
  private Obj manager;

  PhoneWindow(Vm vm, Obj peer) { this.vm = vm; fw = vm.framework; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  static PhoneWindow make(Vm vm, Obj context, Screen screen, Dialogs dialog) {
    Obj peer = vm.allocate(TYPE);
    PhoneWindow w = new PhoneWindow(vm, peer);
    peer.data = w;
    w.context = context;
    w.screen = screen;
    w.dialog = dialog;
    w.params = Lp.make(vm, "Landroid/view/WindowManager$LayoutParams;", Lp.Window.class);
    w.params.flags = 0x01010100; // in the screen, insets for the decor, hardware accelerated
    // The window is named after its activity, whatever title it shows.
    if (screen != null) w.params.title = vm.framework.context.pkg + "/" + screen.name();
    if (screen != null) {
      w.params.packageName = vm.framework.context.pkg;
      w.params.fitTypes = w.params.fitSides = 0; // the decor deals with the bars itself
    }
    w.params.windowAnimations = w.theme().res(0x010100ae, 0); // windowAnimationStyle
    w.decorFits = true;
    return w;
  }

  /** The decor, laid out in its own coordinates and drawing the colors behind the system bars. */
  static final class Decor extends Box.Frame {
    PhoneWindow window;
    private int top, bottom;
    Decor(Vm vm, Obj peer) { super(vm, peer); }
    @Override Obj getWindowInsetsController() { return attachedWin() == null ? window.getInsetsController() : super.getWindowInsetsController(); }

    private boolean nativeInput(Object e) {
      Screen screen = window.screen;
      return screen != null && screen.nativeActivity != null && screen.nativeActivity.input(e);
    }

    @Override boolean dispatchTouchEvent(Motion e) {
      if (nativeInput(e)) return true;
      Object cb = window.callback;
      return cb != null ? (int) vm.call(cb, "dispatchTouchEvent", MOTION, e.peer) != 0 : super.dispatchTouchEvent(e);
    }
    boolean superTouch(Motion e) { return super.dispatchTouchEvent(e); }
    @Override boolean dispatchGenericMotionEvent(Motion e) {
      if (nativeInput(e)) return true;
      Object cb = window.callback;
      return cb != null ? (int) vm.call(cb, "dispatchGenericMotionEvent", MOTION, e.peer) != 0 : super.dispatchGenericMotionEvent(e);
    }
    boolean superGeneric(Motion e) { return super.dispatchGenericMotionEvent(e); }
    @Override boolean dispatchKeyEvent(Keys e) {
      if (nativeInput(e)) return true;
      Object cb = window.callback;
      return cb != null ? (int) vm.call(cb, "dispatchKeyEvent", "(" + KEY + ")Z", e.peer) != 0 : super.dispatchKeyEvent(e);
    }
    /** The window's own content first, then the items of its options menu. */
    @Override boolean dispatchKeyShortcutEvent(Keys e) {
      Object cb = window.callback;
      return (cb != null ? (int) vm.call(cb, "dispatchKeyShortcutEvent", "(" + KEY + ")Z", e.peer) != 0 : super.dispatchKeyShortcutEvent(e))
          || window.performPanelShortcut(0, e.code, e, 1);
    }
    boolean superShortcut(Keys e) { return super.dispatchKeyShortcutEvent(e); }
    boolean superKey(Keys e) { return super.dispatchKeyEvent(e); }

    private boolean under(boolean status) {
      int ui = systemUi();
      if (!window.decorFits) return true;
      if ((window.params.flags & 0x200) != 0) return true;
      return status ? (ui & 0x400) != 0 || (window.params.flags & 0x04000000) != 0 : (ui & 0x200) != 0 || (window.params.flags & 0x08000000) != 0;
    }

    @Override Obj dispatchApplyWindowInsets(Obj insets) {
      int[] bars = Insets.type(insets, 1 | 2 | 4), ime = Insets.type(insets, 8);
      top = bars[1];
      bottom = bars[3];
      if (window.floating) { super.dispatchApplyWindowInsets(insets); return insets; }
      boolean status = under(true), nav = under(false);
      int padTop = status ? 0 : top;
      boolean resize = (window.params.softInputMode & 0xf0) == 0x10 || (window.params.softInputMode & 0xf0) == 0;
      int padBottom = window.decorFits && resize && ime[3] > 0 && !nav ? ime[3] : nav ? 0 : bottom;
      if (window.bar != null && window.bar.container != null && !window.decorFits) { // the bar grows into the status bar, and the content lies behind it
        Box.Frame bar = window.bar.container;
        bar.setPadding(0, top, 0, 0);
        Obj inner = new Obj(WindowEdges.WINDOW);
        inner.fields = new java.util.HashMap<>(insets.fields == null ? java.util.Map.of() : insets.fields);
        if (!window.overlayBar && bar.visibility != GONE) inner.fields.put("1", WindowEdges.edges(0, top + window.bar.size, 0, 0));
        bar.dispatchApplyWindowInsets(new Obj(WindowEdges.WINDOW));
        window.content.vInsets(inner);
        return insets;
      }
      // The content is kept clear of the cutout with the bars, and hears of neither (PhoneWindow.sDefaultContentInsetsApplier).
      // A window that lies behind one of the bars is padded by the other alone, and hears of what is left of the cutout.
      int[] cutout = Insets.type(insets, 128), pad = {0, padTop, 0, padBottom};
      boolean cut = false;
      for (int i = 0; i < 4; i++) {
        if (window.decorFits && !status && !nav) pad[i] = Math.max(pad[i], cutout[i]);
        cut |= cutout[i] > 0 && pad[i] > 0;
      }
      padTop = pad[1];
      padBottom = pad[3];
      window.frame.setPadding(pad[0], padTop, pad[2], padBottom);
      if (padTop != 0 || padBottom != 0 || cut) {
        Obj left = new Obj(WindowEdges.WINDOW);
        left.fields = new java.util.HashMap<>(insets.fields);
        if (padTop != 0) left.fields.remove("1");
        if (padBottom != 0) { left.fields.remove("2"); left.fields.remove("8"); }
        if (cut) ArtCutout.inset(left, pad);
        insets = left;
      }
      super.dispatchApplyWindowInsets(insets);
      return insets;
    }

    /** The theme's fixed size and least width of a window that sizes itself to its content. */
    @Override void onMeasure(int ws, int hs) {
      boolean tall = window.fw.width < window.fw.height;
      int w = window.floating && (ws & MODE) == AT_MOST ? window.size(tall ? "windowFixedWidthMinor" : "windowFixedWidthMajor", window.fw.width) : 0;
      int h = window.floating && (hs & MODE) == AT_MOST ? window.size(tall ? "windowFixedHeightMajor" : "windowFixedHeightMinor", window.fw.height) : 0;
      if (w > 0) ws = Math.min(w, ws & ~MODE) | EXACTLY;
      if (h > 0) hs = Math.min(h, hs & ~MODE) | EXACTLY;
      super.onMeasure(ws, hs);
      if ((ws & MODE) != AT_MOST) return;
      int least = window.size(tall ? "windowMinWidthMinor" : "windowMinWidthMajor", window.fw.width);
      if (measuredWidth < least) super.onMeasure(least | EXACTLY, hs);
    }

    @Override void onDrawForeground(Obj canvas) {
      super.onDrawForeground(canvas);
      GuestCanvas c = (GuestCanvas) canvas.data;
      if (window.floating || c.dry) return;
      if (top > 0 && window.statusColor >>> 24 != 0) c.draw(new java.awt.Rectangle(0, 0, width, top), new GuestCanvas.Ink(window.statusColor));
      if (bottom > 0 && window.navigationColor >>> 24 != 0)
        c.draw(new java.awt.Rectangle(0, height - bottom, width, bottom), new GuestCanvas.Ink(window.navigationColor));
    }
  }

  private Attrs theme() {
    if (theme == null) theme = new Attrs(vm, context, null, 0, 0);
    return theme;
  }

  /** A size in the window's theme, in pixels or as a share of a whole; 0 for none. */
  private int size(String name, int whole) {
    int id = vm.resources.identifier(name, "attr", "android");
    Themes.Resolved r = id == 0 ? null : theme().get(id);
    return r == null ? 0 : r.value().type() == 6 ? (int) (whole * theme().fraction(id, 0)) : theme().px(id, 0);
  }

  void install() {
    if (decor != null) return;
    Attrs a = theme();
    floating = a.b(A.windowIsFloating, false);
    noTitle |= a.b(A.windowNoTitle, false) || (features & 1 << 1) != 0 && explicitNoTitle;
    actionBar = !noTitle && a.b(A.windowActionBar, false);
    if (hasFeature(7) && actionBar)
      throw Platform.error(vm, "Landroid/util/AndroidRuntimeException;", "You cannot combine custom titles with other title features");
    overlayBar = a.b(A.windowActionBarOverlay, false);
    boolean edge = enforced();
    if (edge) decorFits = false;
    if (!statusSet) statusColor = edge ? 0 : a.color(A.statusBarColor, 0xff000000);
    if (!navigationSet) {
      navigationColor = edge ? 0 : a.color(A.navigationBarColor, 0xff000000);
      if (navigationColor == 0x00808080) navigationColor = 0xff000000; // the platform themes' "no colour chosen" (navigation_bar_default)
    }
    if (a.b(A.windowLightStatusBar, false)) light(0x2000, 8);
    if (a.b(A.windowLightNavigationBar, false)) light(0x10, 16);
    if (a.b(A.windowFullscreen, false)) params.flags |= 0x400;
    if (a.b(A.windowTranslucentStatus, false)) params.flags |= 0x04000000;
    if (a.b(A.windowTranslucentNavigation, false)) params.flags |= 0x08000000;
    if (params.softInputMode == 0) params.softInputMode = a.i(A.windowSoftInputMode, 0);
    if (a.b(A.windowEnableSplitTouch, true)) params.flags |= 0x00800000;
    if (floating) params.flags &= ~0x10100;
    else params.setCanPlayMoveAnimation(false);
    if (!floating && a.b(A.windowDrawsSystemBarBackgrounds, false)) params.flags |= 0x80000000;
    if (floating) {
      if (!sized) { params.width = params.height = Lp.WRAP; }
      if (a.b(A.backgroundDimEnabled, floating)) { params.flags |= 2; if (!dimmed) params.dimAmount = a.f(A.backgroundDimAmount, .5f); }
    } else if (a.b(A.backgroundDimEnabled, false)) { params.flags |= 2; if (!dimmed) params.dimAmount = a.f(A.backgroundDimAmount, .5f); }
    Obj peer = vm.allocate(Framework.FRAME);
    decor = new Decor(vm, peer);
    decor.window = this;
    decor.init(context, null, 0, 0);
    decor.setLayoutParams(Lp.make(vm, "Landroid/widget/FrameLayout$LayoutParams;", Lp.Frame.class));
    frame = Views.make(vm, "Landroid/widget/LinearLayout;", context, Box.Linear.class);
    frame.setOrientation(1);
    // A wrapping decor measures MATCH_PARENT children with a limit. An exact height (also
    // after setLayout or setAttributes) gives the content all the space below the title.
    decor.addView(frame, -1, Views.frame(vm, Lp.MATCH, Lp.MATCH));
    content = Views.make(vm, Framework.FRAME, context, Box.Frame.class);
    content.id = CONTENT;
    if (actionBar) {
      bar = Bars.Platform.make(this);
      if (decorFits && !overlayBar) frame.addView(bar.container, -1, Views.linear(vm, Lp.MATCH, Lp.WRAP, 0));
      else decor.addView(bar.container, -1, Views.frame(vm, Lp.MATCH, Lp.WRAP));
    } else if (hasFeature(7)) customTitle(a);
    else if (!noTitle && dialog != null && (title.toString().length() > 0 || (features & 0b11000) != 0)) titleView();
    frame.addView(content, -1, Views.linear(vm, Lp.MATCH, floating ? Lp.MATCH : 0, floating ? 0 : 1));
    if (background == null) {
      Obj bg = a.drawable(A.windowBackground);
      background = bg != null ? bg : Drawables.vmColor(vm, floating ? 0 : 0xffffffff);
    }
    decor.setBackground(background);
    barsOver(background);
    int elevation = a.px(A.windowElevation, 0);
    if (floating && elevation > 0) decor.setElevation(elevation);
    if (a.b(A.windowClipToOutline, false)) decor.setClipToOutline(true);
  }
  private Text heading;
  private void titleView() {
    heading = Views.make(vm, "Landroid/widget/TextView;", context, Text.class);
    heading.id = 0x01020016;
    int style = theme().res(A.windowTitleStyle, 0);
    heading.setTextAppearance(Attrs.style(vm, context, style).res(A.textAppearance, 0));
    heading.setSingleLine();
    if (titleColor != null) heading.setTextColor(titleColor);
    heading.setText(title);
    if ((features & 0b11000) == 0) {
      heading.setPadding(48, 36, 48, 0);
      frame.addView(heading, 0, Views.linear(vm, Lp.MATCH, Lp.WRAP, 0));
    } else { // the icons an app asked room for, on either side of the title
      Box.Linear row = Views.make(vm, "Landroid/widget/LinearLayout;", context, Box.Linear.class);
      row.setGravity(16);
      row.setPadding(48, 48, 48, 0);
      row.addView(icon(3), -1, beside(16));
      row.addView(heading, -1, Views.linear(vm, Lp.WRAP, Lp.WRAP, 0));
      row.addView(icon(4), -1, beside(-16));
      frame.addView(row, 0, Views.linear(vm, Lp.MATCH, Lp.WRAP, 0));
    }
    // Makes a dialog with a title as wide as its window may be.
    frame.addView(Views.make(vm, "Landroid/view/View;", context, Widget.class), 1, Views.linear(vm, Lp.MATCH, 0, 0));
  }
  private Integer titleColor;
  /** Pictures beside the title by feature: 3 is the left and 4 the right one. */
  private final java.util.Map<Integer, Image> icons = new java.util.HashMap<>();
  private final java.util.Map<Integer, Obj> pictures = new java.util.HashMap<>();
  private final java.util.Map<Integer, Integer> alphas = new java.util.HashMap<>();
  private Image icon(int feature) {
    Image i = Views.make(vm, "Landroid/widget/ImageView;", context, Image.class);
    i.setScaleType((Obj) vm.framework.graphics.constant("Landroid/widget/ImageView$ScaleType;", "FIT_CENTER"));
    icons.put(feature, i);
    picture(feature);
    return i;
  }
  private Lp beside(int gap) {
    Lp.Linear p = Views.linear(vm, 64, 64, 0);
    if (gap > 0) p.setMarginEnd(gap); else p.setMarginStart(-gap);
    return p;
  }
  private void picture(int feature) {
    Image i = icons.get(feature);
    if (i == null) return;
    Obj d = pictures.get(feature);
    i.setImageDrawable(d);
    i.setImageAlpha(alphas.getOrDefault(feature, 255));
    i.setVisibility(d == null ? 8 : 0);
  }
  private void requested(int feature) {
    if ((features & 1 << feature) == 0) throw Platform.error(vm, "Ljava/lang/RuntimeException;", "The feature has not been requested");
  }
  /** Room for a title bar of the app's own, which it names with setFeatureInt. */
  private Box.Frame ownTitle;
  private int ownTitleLayout;
  private void customTitle(Attrs a) {
    ownTitle = Views.make(vm, Framework.FRAME, context, Box.Frame.class);
    frame.addView(ownTitle, 0, Views.linear(vm, Lp.MATCH, a.px(A.windowTitleSize, 50), 0));
    if (ownTitleLayout != 0) setFeatureInt(7, ownTitleLayout);
  }
  private boolean explicitNoTitle, statusSet, navigationSet, sized, dimmed;
  private void light(int flag, int appearance) {
    uiOptions |= flag;
    if (win != null) win.appearance |= appearance; else pendingAppearance |= appearance;
  }
  private int pendingAppearance, pendingBehavior = 1;

  /** Behind see-through bars, a light background asks for dark buttons, unless the app chose a color for the bar. */
  private void barsOver(Obj background) {
    if (enforced() && !navigationSet && theme().color(A.navigationBarColor, 0x00808080) == 0x00808080 && background.data instanceof ImageDrawables.Plain plain)
      forceLight(Tones.luminance(plain.color()) > 0.5f);
  }
  private void forceLight(boolean on) { // APPEARANCE_FORCE_LIGHT_NAVIGATION_BARS
    if (win != null) win.appearance = win.appearance & ~512 | (on ? 512 : 0);
    else pendingAppearance = pendingAppearance & ~512 | (on ? 512 : 0);
  }

  /** Show the decor on the screen. */
  void show() {
    install();
    if (win != null) { win.show(true); return; }
    params.token = screen == null ? null : screen.token(); // a dialog has its activity's
    win = fw.windows.add(decor, params, screen);
    win.phone = this;
    win.appearance |= pendingAppearance;
    win.behavior = pendingBehavior;
    win.hidden = pendingHidden;
    if (dialog != null) win.outside = null; // dialogs receive outside touches via dispatchTouchEvent -> onTouchEvent
    else if (floating && screen != null) win.outside = () -> {
      if (screen.outsideFinishes == null ? theme().b(A.windowCloseOnTouchOutside, false) : screen.outsideFinishes) vm.call(screen.activity, "finish", "()V");
    };
  }
  int pendingHidden;
  private boolean pendingKeyboard; // asked for before the window was there, and shown with it
  void close() {
    if (win == null) return;
    Win old = win;
    win = null;
    fw.windows.remove(old);
  }
  void focusChanged(boolean on) {
    if (callback != null) vm.call(callback, "onWindowFocusChanged", "(Z)V", on ? 1 : 0);
    if (on && pendingKeyboard && win != null && win.focused) { pendingKeyboard = false; fw.keyboard(true); }
  }
  void drawn() { if (bar != null) bar.firstMenu(); }
  Obj actionMode(Obj callback, int type) { return ActionModes.start(decor, callback, type); }

  // ---- content ----

  void setContentView(int layout) {
    install();
    content.removeAllViews();
    ((Layouts) Layouts.from(vm, context).data).inflate(layout, content.peer, true);
    changed();
  }
  @Hosts.Sig("(Landroid/view/View;)") void setContentView(View v) { setContentView(v, null); }
  void setContentView(View v, Lp lp) {
    install();
    content.removeAllViews();
    if (lp == null) content.addView(v, Lp.MATCH, Lp.MATCH); else content.addView(v, -1, lp);
    changed();
  }
  void addContentView(View v, Lp lp) { install(); content.addView(v, -1, lp); changed(); }
  private void changed() {
    decor.requestApplyInsets();
    if (callback != null) vm.call(callback, "onContentChanged", "()V");
  }
  View findViewById(int id) { install(); return decor.find(id); }
  View requireViewById(int id) { install(); return decor.requireViewById(id); }
  View getDecorView() { install(); return decor; }
  View peekDecorView() { return decor; }
  View getCurrentFocus() { return decor == null ? null : decor.findFocus(); }
  Obj getLayoutInflater() { return Layouts.from(vm, context); }
  Obj getContext() { return context; }
  Object getCallback() { return callback; }
  void setCallback(Object v) { callback = v; }
  Lp getAttributes() { return params; }
  void setAttributes(Lp.Window v) { if (v != params) params.copy(v); updated(); }
  private void updated() {
    if (callback != null) vm.call(callback, "onWindowAttributesChanged", "(Landroid/view/WindowManager$LayoutParams;)V", params.peer);
    if (win != null) { win.insetsDirty = true; win.requestLayout(); fw.windows.refocus(); }
  }
  void addFlags(int v) { setFlags(v, v); }
  void clearFlags(int v) { setFlags(0, v); }
  void setFlags(int v, int mask) { params.flags = params.flags & ~mask | v & mask; updated(); }
  void setLayout(int w, int h) { sized = true; params.width = w; params.height = h; updated(); }
  void setGravity(int v) { params.gravity = v; updated(); }
  void setType(int v) { params.type = v; updated(); }
  void setFormat(int v) { params.format = v; }
  void setWindowAnimations(int v) { params.windowAnimations = v; }
  void setSoftInputMode(int v) { params.softInputMode = v; updated(); }
  void setDimAmount(float v) { dimmed = true; params.dimAmount = v; updated(); }
  void setColorMode(int v) { params.colorMode = v; }
  int getColorMode() { return params.colorMode; }
  boolean isWideColorGamut() { return false; }
  void setElevation(float v) { install(); decor.setElevation(v); }
  void setClipToOutline(boolean v) { install(); decor.setClipToOutline(v); }
  void setBackgroundDrawable(Obj d) {
    background = d == null ? Drawables.vmColor(vm, 0) : d;
    if (decor == null) return;
    // Decor padding belongs to the window background. A plain drawable supplies none,
    // so setting it like an ordinary View background would leave the old dialog inset.
    if (decor.getBackground() != d) {
      decor.setPadding(0, 0, 0, 0);
      decor.setBackground(d);
    }
    barsOver(background);
  }
  void setBackgroundDrawableResource(int id) { setBackgroundDrawable(id == 0 ? null : Attrs.drawable(vm, Themes.of(vm, context), id)); }
  void setBackgroundBlurRadius(int v) {} // blur behind is off, as isCrossWindowBlurEnabled reports
  boolean requestFeature(int id) {
    if (decor != null && content.getChildCount() > 0) throw new Vm.Thrown(new IllegalStateException("requestFeature() must be called before adding content"));
    if (id == 1) { explicitNoTitle = noTitle = true; }
    features |= 1 << id;
    return true;
  }
  boolean hasFeature(int id) { return id == 8 && decor != null ? actionBar : (features & 1 << id) != 0; }
  int getFeatures() { return features; }
  int getForcedWindowFlags() { return 0; }
  boolean hasSoftInputMode() { return params.softInputMode != 0; }
  void setTitle(Object v) {
    title = v == null ? "" : v;
    if (bar != null) bar.title(title);
    else if (heading != null) heading.setText(title);
    else if (decor != null && dialog != null && !noTitle && title.toString().length() > 0) titleView();
  }
  void setTitleColor(int v) { titleColor = v; if (heading != null) heading.setTextColor(v); }
  Obj getInsetsController() { install(); return win == null ? controller() : win.controller(); }
  // Before the window is shown its controller only records what to hide.
  private Obj early;
  private Obj controller() {
    if (early == null) {
      early = vm.allocate(Framework.CONTROLLER);
      early.data = this;
    }
    return early;
  }
  Object early(String method, Object[] a) {
    if (win != null) return Win.control(vm, win, method, a);
    switch (method.substring(0, method.indexOf('('))) {
      case "hide" -> { pendingHidden |= (int) a[0] & ~8; if (((int) a[0] & 8) != 0) pendingKeyboard = false; }
      case "show" -> { pendingHidden &= ~(int) a[0]; if (((int) a[0] & 8) != 0) pendingKeyboard = true; }
      case "setSystemBarsAppearance" -> pendingAppearance = pendingAppearance & ~(int) a[1] | (int) a[0] & (int) a[1];
      case "getSystemBarsAppearance" -> { return pendingAppearance; }
      case "setSystemBarsBehavior" -> pendingBehavior = (int) a[0];
      case "addOnControllableInsetsChangedListener", "removeOnControllableInsetsChangedListener" -> {}
      case "getSystemBarsBehavior" -> { return pendingBehavior; }
      default -> throw new UnsupportedOperationException(Framework.CONTROLLER + "." + method);
    }
    return null;
  }
  boolean lightStatus() {
    int ui = decor == null ? 0 : decor.systemUi() | uiOptions;
    return (ui & 0x2000) != 0 || ((win == null ? pendingAppearance : win.appearance) & 8) != 0;
  }
  void setDecorFitsSystemWindows(boolean v) {
    if (enforced()) return; // nor can they keep their content out from behind the bars
    decorFits = v; if (win != null) win.insetsDirty = true;
    fw.invalidate();
  }
  boolean decorFitsSystemWindows() { return decorFits; }
  int getStatusBarColor() { install(); return statusColor; }
  int getNavigationBarColor() { install(); return navigationColor; }
  void setStatusBarColor(int v) { statusSet = true; if (!enforced() && statusColor != v) { statusColor = v; fw.invalidate(); } }
  void setNavigationBarColor(int v) { navigationSet = true; forceLight(false); if (!enforced() && navigationColor != v) { navigationColor = v; fw.invalidate(); } }
  // Android 15 ignores bar colors in apps that target it, and Android 16 the theme's way out of that.
  private boolean enforced() { int target = fw.targetSdk(); return target >= 36 || target == 35 && !theme().b(A.windowOptOutEdgeToEdgeEnforcement, false); }
  int getNavigationBarDividerColor() { return dividerColor; }
  void setNavigationBarDividerColor(int v) { dividerColor = v; }
  boolean isStatusBarContrastEnforced() { return contrastStatus; }
  void setStatusBarContrastEnforced(boolean v) { contrastStatus = v; }
  boolean isNavigationBarContrastEnforced() { return contrastNavigation; }
  void setNavigationBarContrastEnforced(boolean v) { contrastNavigation = v; }
  void setDecorCaptionShade(int v) {}
  void setHideOverlayWindows(boolean v) {}
  void setPreferMinimalPostProcessing(boolean v) {}
  void setSustainedPerformanceMode(boolean v) {}
  void setFrameRateBoostOnTouchEnabled(boolean v) {}
  boolean getFrameRateBoostOnTouchEnabled() { return true; }
  void setFrameRatePowerSavingsBalanced(boolean v) {}
  boolean isFrameRatePowerSavingsBalanced() { return true; }
  void setSystemGestureExclusionRects(Object v) { if (decor != null) decor.setSystemGestureExclusionRects(v); }
  Object getSystemGestureExclusionRects() { return decor == null ? List.of() : decor.getSystemGestureExclusionRects(); }
  Obj getRootSurfaceControl() { return decor == null ? null : decor.getRootSurfaceControl(); }
  void setVolumeControlStream(int v) { volume = v; }
  int getVolumeControlStream() { return volume; }
  void setUiOptions(int v) {} // only "split the action bar when it is narrow", which a phone's own action bar no longer does
  void setUiOptions(int v, int mask) {}
  private boolean iconSet, logoSet;
  void setIcon(int v) { install(); iconSet = true; if (bar != null) bar.setIcon(v); }
  void setLogo(int v) { install(); logoSet = true; if (bar != null) bar.setLogo(v); }
  void setDefaultIcon(int v) { install(); if (!iconSet && bar != null) bar.setIcon(v); }
  void setDefaultLogo(int v) { install(); if (!logoSet && bar != null) bar.setLogo(v); }
  boolean isFloating() { install(); return floating; }
  boolean isActive() { return win != null && win.focused; }
  boolean hasChildren() { return false; }
  void makeActive() {}
  void setChildDrawable(int feature, Obj d) {} // for the windows of activities inside a LocalActivityManager, which has none here
  void setChildInt(int feature, int v) {}
  /** The progress features have been gone since Android 5; the custom title is a layout. */
  void setFeatureInt(int feature, int v) {
    if (feature != 7) return;
    ownTitleLayout = v;
    if (ownTitle == null) return;
    ownTitle.removeAllViews();
    ((Layouts) Layouts.from(vm, context).data).inflate(v, ownTitle);
  }
  void setFeatureDrawable(int feature, Obj d) { requested(feature); pictures.put(feature, d); picture(feature); }
  void setFeatureDrawableResource(int feature, int id) { setFeatureDrawable(feature, id == 0 ? null : Attrs.drawable(vm, Themes.of(vm, context), id)); }
  void setFeatureDrawableUri(int feature, Obj uri) {
    if (uri == null) { setFeatureDrawable(feature, null); return; }
    Image i = Views.make(vm, "Landroid/widget/ImageView;", context, Image.class);
    i.setImageURI(uri);
    setFeatureDrawable(feature, i.getDrawable());
  }
  void setFeatureDrawableAlpha(int feature, int v) { requested(feature); alphas.put(feature, v); picture(feature); }
  synchronized Obj localWindowManager() {
    if (manager == null) {
      manager = vm.allocate(SystemManagers.implementation(Configs.WINDOW));
      manager.data = new AddedWindows.LocalManager(this);
    }
    return manager;
  }

  Obj getWindowManager() { return (Obj) vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "window"); }
  Obj getOnBackInvokedDispatcher() {
    return (Obj) vm.call(dialog != null ? dialog.peer : screen.activity, "getOnBackInvokedDispatcher", "()Landroid/window/OnBackInvokedDispatcher;");
  }
  void addOnFrameMetricsAvailableListener(Object o, Obj handler) {} // no display hardware reports frame metrics
  void removeOnFrameMetricsAvailableListener(Object o) {}
  void setRestrictedCaptionAreaListener(Object o) {}
  void registerScrollCaptureCallback(Object o) {}
  void unregisterScrollCaptureCallback(Object o) {}

  boolean superDispatchTouchEvent(Motion e) { install(); return decor.superTouch(e); }
  boolean superDispatchKeyEvent(Keys e) { install(); return decor.superKey(e); }
  boolean superDispatchGenericMotionEvent(Motion e) { install(); return decor.superGeneric(e); }
  boolean superDispatchKeyShortcutEvent(Keys e) { install(); return decor.superShortcut(e); }
  boolean superDispatchTrackballEvent(Motion e) { return false; }

  // ---- options panel ----

  void invalidatePanelMenu(int feature) { if (feature == 0 && bar != null) bar.invalidate(); }
  void openPanel(int feature, Keys e) { if (feature == 0 && bar != null) bar.showOverflow(); }
  void closePanel(int feature) { if (feature == 0 && bar != null) bar.hideOverflow(); }
  void togglePanel(int feature, Keys e) { if (feature == 0 && bar != null) bar.toggleOverflow(); }
  void closeAllPanels() { if (bar != null) bar.hideOverflow(); }
  boolean performPanelShortcut(int feature, int code, Keys e, int flags) { return feature == 0 && bar != null && bar.shortcut(code, e, flags); }
  boolean performPanelIdentifierAction(int feature, int id, int flags) { return bar != null && bar.perform(id); }
  boolean isShortcutKey(int code, Keys e) { return bar != null && bar.shortcuts().isShortcutKey(code, e); }
  Obj saveHierarchyState() {
    Obj out = vm.construct("Landroid/os/Bundle;");
    if (content == null) return out;
    Obj views = vm.construct("Landroid/util/SparseArray;");
    content.saveHierarchyState(views);
    vm.call(out, "putSparseParcelableArray", "(Ljava/lang/String;Landroid/util/SparseArray;)V", "android:views", views);
    if (decor.findFocus() instanceof Widget f && f.id != -1) vm.call(out, "putInt", "(Ljava/lang/String;I)V", "android:focusedViewId", f.id);
    return out;
  }
  void restoreHierarchyState(Obj state) {
    if (state == null || content == null) return;
    Obj views = (Obj) vm.call(state, "getSparseParcelableArray", "(Ljava/lang/String;)Landroid/util/SparseArray;", "android:views");
    if (views != null) content.restoreHierarchyState(views);
    int id = (int) vm.call(state, "getInt", "(Ljava/lang/String;I)I", "android:focusedViewId", -1);
    if (id != -1 && content.find(id) instanceof Widget w) w.requestFocus();
  }
  void onConfigurationChanged(Obj c) {}
  void takeSurface(Object v) { throw new UnsupportedOperationException(TYPE + ".takeSurface"); }
  void takeInputQueue(Object v) { throw new UnsupportedOperationException(TYPE + ".takeInputQueue"); }
  void takeKeyEvents(boolean v) {}
  void setContainer(Obj v) {}
  void setWindowManager(Obj m, Obj token, String name) {}
  void setWindowManager(Obj m, Obj token, String name, boolean hw) {}
  private Obj scenes;
  Obj getTransitionManager() { return scenes == null ? scenes = vm.construct("Landroid/transition/TransitionManager;") : scenes; }
  void setTransitionManager(Obj v) { scenes = v; }
  Obj getContainer() { return null; }
  /** The theme's attributes for a window. Which index means what is not public, so an app can do no more than close it. */
  Obj getWindowStyle() {
    return (Obj) vm.call(context, "obtainStyledAttributes", "([I)Landroid/content/res/TypedArray;", new int[]{A.windowBackground, A.windowNoTitle, A.windowIsFloating, A.windowIsTranslucent});
  }
  Obj getMediaController() { return screen == null ? media : screen.mediaController; }
  void setMediaController(Obj v) { if (screen == null) media = v; else screen.mediaController = v; }
  private Obj media;
  float getDesiredHdrHeadroom() { return headroom; }
  void setDesiredHdrHeadroom(float v) { headroom = v; }
  private float headroom;

  /** What the app set, or the theme's own. */
  private Obj transition(String name, int attr) {
    if (transitions.containsKey(name)) return transitions.get(name);
    int id = theme().res(attr, 0);
    Obj made = id == 0 ? null : (Obj) vm.call(vm.callStatic("Landroid/transition/TransitionInflater;", "from", "(Landroid/content/Context;)Landroid/transition/TransitionInflater;", context),
        "inflateTransition", "(I)Landroid/transition/Transition;", id);
    transitions.put(name, made);
    return made;
  }
  // Transitions between activities are not animated, so these only keep what the app or its theme set.
  private final java.util.Map<String, Obj> transitions = new java.util.HashMap<>();
  Obj getEnterTransition() { return transition("enter", 0x1010437); }
  void setEnterTransition(Obj v) { transitions.put("enter", v); }
  Obj getExitTransition() { return transition("exit", 0x1010438); }
  void setExitTransition(Obj v) { transitions.put("exit", v); }
  Obj getReturnTransition() { Obj own = transition("return", 0x10104ae); return own != null ? own : getEnterTransition(); }
  void setReturnTransition(Obj v) { transitions.put("return", v); }
  Obj getReenterTransition() { Obj own = transition("reenter", 0x10104af); return own != null ? own : getExitTransition(); }
  void setReenterTransition(Obj v) { transitions.put("reenter", v); }
  Obj getSharedElementEnterTransition() { return transition("sharedEnter", 0x1010439); }
  void setSharedElementEnterTransition(Obj v) { transitions.put("sharedEnter", v); }
  Obj getSharedElementExitTransition() { return transition("sharedExit", 0x101043a); }
  void setSharedElementExitTransition(Obj v) { transitions.put("sharedExit", v); }
  Obj getSharedElementReturnTransition() { Obj own = transition("sharedReturn", 0x10104b0); return own != null ? own : getSharedElementEnterTransition(); }
  void setSharedElementReturnTransition(Obj v) { transitions.put("sharedReturn", v); }
  Obj getSharedElementReenterTransition() { Obj own = transition("sharedReenter", 0x10104b1); return own != null ? own : getSharedElementExitTransition(); }
  void setSharedElementReenterTransition(Obj v) { transitions.put("sharedReenter", v); }
  void setTransitionBackgroundFadeDuration(long v) {}
  long getTransitionBackgroundFadeDuration() { return 300; }
  void setAllowEnterTransitionOverlap(boolean v) {}
  boolean getAllowEnterTransitionOverlap() { return true; }
  void setAllowReturnTransitionOverlap(boolean v) {}
  boolean getAllowReturnTransitionOverlap() { return true; }
  void setSharedElementsUseOverlay(boolean v) {}
  boolean getSharedElementsUseOverlay() { return true; }
  Obj getContentScene() { return null; }
}
