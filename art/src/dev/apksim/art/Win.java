package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** One window: a root view with a place on the screen, its layout passes, focus and observers. */
final class Win {
  final Vm vm;
  final Framework fw;
  final Widget root;
  private final Obj looper;
  private boolean hiddenRoot;
  final Lp.Window params;
  /** The activity this window belongs to. */
  final Screen owner;
  /** Null for a window added through WindowManager, a popup or a toast. */
  PhoneWindow phone;
  boolean visible = true, focused, inLayout, scrolled, insetsDirty = true, layoutRequested = true, first = true, removed;
  int x, y, width, height;
  View focus;
  ActionModes mode;
  final List<Surfaces.Sized> sized = new ArrayList<>();
  int hidden; // inset types hidden through the insets controller
  private Obj observer, token, insets, controller;
  private long flashed;
  private int lastIme, cachedIme = -1;
  /** Called for a touch outside, for popups and dialogs. */
  Runnable outside;

  Win(Framework fw, Widget root, Lp.Window params, Screen owner) {
    this.fw = fw;
    vm = fw.vm;
    this.root = root;
    looper = fw.loopers.looper();
    this.params = params;
    this.owner = owner;
    if (root.parent != null || root.attachedTo != null)
      throw new Vm.Thrown(new IllegalStateException("View " + root.peer + " has already been added to the window manager."));
    focus = root.loose;
    root.loose = null;
    root.setLayoutParams(params);
    root.attachedTo = this;
  }

  Obj rootPeer() {
    if (rootImpl == null) rootImpl = new WinRoot(this);
    return rootImpl.peer();
  }
  private WinRoot rootImpl;
  int transformHint;
  java.awt.geom.Area touchable;
  int[] childInsets;
  Obj observer() {
    if (observer == null) observer = Observers.make(vm);
    return observer;
  }
  Observers observers() { return (Observers) observer().data; }
  void observe(Obj detached) { observers().merge((Observers) detached.data); }
  Obj token() {
    if (token == null) { token = vm.allocate("Landroid/os/Binder;"); token.data = this; }
    return token;
  }
  /** Application window token: the parent window's token for sub-windows (popups/panels), else this window's token. */
  Obj applicationToken() {
    if (params.type >= 1000 && params.type < 2000) {
      if (params.token instanceof Obj t && t.data instanceof Win parent && parent != this) return parent.applicationToken();
      if (owner != null && owner.window != null && owner.window.win != null && owner.window.win != this) return owner.window.win.token();
    }
    return token();
  }
  Obj controller() {
    if (controller == null) { controller = vm.allocate(Framework.CONTROLLER); controller.data = this; }
    return controller;
  }
  Obj backDispatcher() {
    return (Obj) (phone != null && phone.dialog != null ? vm.call(phone.dialog.peer, "getOnBackInvokedDispatcher", "()Landroid/window/OnBackInvokedDispatcher;")
        : vm.call(owner.activity, "getOnBackInvokedDispatcher", "()Landroid/window/OnBackInvokedDispatcher;"));
  }
  Obj actionMode(Obj callback, int type) { return phone == null ? null : phone.actionMode(callback, type); }
  private KeyTracking keys;
  KeyTracking keys() { return keys == null ? keys = KeyTracking.make(vm) : keys; }
  boolean focusable() { return visible && (params.flags & 8) == 0; }
  void show(boolean on) {
    if (visible == on) return;
    if (!on) fw.windows.flushMovie();
    visible = on;
    onOwner(() -> {
      if (owner != null && params.type < 2000) {
        if (!on && root.visibility == 0) { hiddenRoot = true; root.applyVisibility(4); }
        else if (on && hiddenRoot) {
          hiddenRoot = false;
          if (root.visibility == 4) root.setVisibility(0);
        }
      }
      if (attached()) root.dispatchWindowVisibilityChanged(on ? 0 : 8);
    });
    if (on) layoutRequested = true;
    fw.windows.refocus();
    fw.invalidate();
  }
  // An explicit visibility request transfers ownership back to the app even if it
  // requests the same INVISIBLE state we applied while hiding the window.
  void rootVisibilitySet() { hiddenRoot = false; }
  boolean hiddenByWindow() { return hiddenRoot && root.visibility == 4 && attached(); }
  boolean attached() { return !first && !removed; }
  boolean windowless;
  private boolean queued;
  void requestLayout() {
    layoutRequested = true;
    if (!windowless) { fw.invalidate(); return; }
    queueTraversal(false);
  }
  void requestDraw() {
    if (windowless && !first) queueTraversal(true);
  }
  // A surface package has no display window to drive traversal. Defer redraws by a
  // frame so an invalidating onDraw or a held pre-draw cannot spin its looper.
  private void queueTraversal(boolean nextFrame) {
    if (queued || removed) return;
    queued = true;
    Obj task = Loopers.task(() -> {
      queued = false;
      if (!removed && (nextFrame || first || layoutRequested || insetsDirty || root.drawDirty || root.childDirty)) traverse(null);
    });
    if (nextFrame) fw.loopers.postAtNanos(looper, task, fw.nowNanos() + fw.frameNanos(), true);
    else fw.loopers.post(looper, task, 0);
  }
  /** The layout parameters are new. */
  void changed() { insets = null; insetsDirty = true; fw.windows.refocus(); requestLayout(); }
  void systemUi() { insetsDirty = true; if (windowless) requestLayout(); else fw.invalidate(); }
  void hide(int types, boolean hide) {
    int next = hide ? hidden | types : hidden & ~types;
    if (next == hidden) return;
    hidden = next;
    insetsDirty = true;
    fw.invalidate();
  }

  // ---- layout and drawing passes ----

  boolean statusHidden() {
    int ui = root.systemUi();
    return (hidden & 1) != 0 || (params.flags & 0x400) != 0 || (ui & 4) != 0;
  }

  boolean navHidden() {
    int ui = root.systemUi();
    return (hidden & 2) != 0 || (ui & 2) != 0;
  }

  private int bars(boolean top) {
    ArtSystemBars sys = ArtSystemBars.of(vm);
    return top ? (statusHidden() ? 0 : sys.statusPx(fw)) : (navHidden() ? 0 : sys.navPx(fw));
  }

  Obj insets() {
    if (windowless) return Insets.window(0, 0, 0, 3, 0, new int[]{width, height});
    int curIme = focused || lastIme > 0 ? fw.imeInset() : 0;
    if (insets == null || curIme != cachedIme) {
      cachedIme = curIme;
      ArtSystemBars sys = ArtSystemBars.of(vm);
      ArtSkin skin = ArtSkin.of(vm);
      int top = sys.statusPx(fw), bottom = sys.navPx(fw);
      int ime = curIme;
      top = Math.max(0, top - y);
      bottom = height == 0 ? bottom : Math.max(0, y + height - (fw.height - bottom));
      ime = ime == 0 ? 0 : height == 0 ? ime : Math.max(0, y + height - (fw.height - ime));
      int hiddenMask = (bars(true) == 0 ? 1 : 0) | (bars(false) == 0 ? 2 : 0);
      Obj[] corners = {skin.roundedCornerObj(fw, 0), skin.roundedCornerObj(fw, 1),
          skin.roundedCornerObj(fw, 2), skin.roundedCornerObj(fw, 3)};
      insets = Insets.window(top, bottom, ime, hiddenMask, top == 0 && bottom == 0 ? 0 : fw.width, new int[]{width, height},
          ArtCutout.within(skin.cutoutObj(fw), x, y, x + width, y + height, fw.width, fw.height), corners);
    }
    return insets;
  }

  /** The size of the display that place() last had. */
  private final int[] placedOn = new int[2];

  private void place() {
    boolean inScreen = (params.flags & 0x100) != 0, noLimits = (params.flags & 0x200) != 0;
    // A sub-window's position counts from its parent window, and the bars only bound it.
    Win above = phone == null && params.type >= 1000 && params.type < 2000 && !inScreen && params.token instanceof Obj t && t.data instanceof Win p ? p : null;
    boolean fits = phone == null ? params.fitTypes != 0 : phone.floating;
    int top = fits && !(phone == null && inScreen) ? bars(true) : 0, bottom = fits ? fw.height - bars(false) : fw.height;
    if (fits && focused && fw.imeInset() > 0 && (params.softInputMode & 0xf0) != 0x30) bottom = Math.min(bottom, fw.height - fw.imeInset());
    if (noLimits) { top = 0; bottom = fw.height; }
    int roomW = fw.width, roomH = bottom - top;
    int w = params.width, h = params.height;
    int ws = w >= 0 ? w | Widget.EXACTLY : w == Lp.MATCH ? roomW | Widget.EXACTLY : roomW | Widget.AT_MOST;
    int hs = h >= 0 ? h | Widget.EXACTLY : h == Lp.MATCH ? roomH | Widget.EXACTLY : roomH | Widget.AT_MOST;
    if (layoutRequested || first) {
      // A window that wraps its content is as wide as a dialog likes to be, or wider only for content that asks for it.
      int liked = w == Lp.WRAP ? Math.round((fw.width < fw.height ? fw.width : fw.height) >= 1200 ? 580 * 2 : 320 * 2) : 0;
      boolean fit = false;
      if (liked > 0 && roomW > liked) for (int room : new int[] {liked, (liked + roomW) / 2}) {
        vm.call(root.peer, "measure", "(II)V", room | Widget.AT_MOST, hs);
        if (fit = (root.measuredState & 0x01000000) == 0) break;
      }
      if (!fit) vm.call(root.peer, "measure", "(II)V", ws, hs);
    }
    int nw = w >= 0 ? w : w == Lp.MATCH ? roomW : root.measuredWidth, nh = h >= 0 ? h : h == Lp.MATCH ? roomH : root.measuredHeight;
    int gravity = Gravity.absolute(params.gravity == 0 ? phone != null ? 17 : 51 : params.gravity, fw.rtl());
    int gx = gravity & 7, gy = gravity >> 4 & 7;
    int mx = Math.round(params.horizontalMargin * roomW), my = Math.round(params.verticalMargin * roomH);
    int ox = above == null ? 0 : above.x, oy = above == null ? top : above.y, ow = above == null ? roomW : above.width, oh = above == null ? roomH : above.height;
    int nx = ox + ((gx & 6) == 4 ? ow - nw - params.x - mx : (gx & 6) == 2 ? params.x + mx : (ow - nw) / 2 + params.x);
    int ny = oy + ((gy & 6) == 4 ? oh - nh - params.y - my : (gy & 6) == 2 ? params.y + my : (oh - nh) / 2 + params.y);
    if (phone == null && !noLimits) { // stays between the bars
      nx = Math.max(0, Math.min(nx, fw.width - nw));
      ny = Math.max(fits ? bars(true) : 0, Math.min(ny, bottom - nh));
    }
    if (nx != x || ny != y || nw != width || nh != height) insets = null;
    x = nx;
    y = ny;
    width = nw;
    height = nh;
    placedOn[0] = fw.width;
    placedOn[1] = fw.height;
  }

  /** One frame: attach, insets, measure, layout, listeners and draw callbacks. */
  void traverse(MovieFrames movie) {
    if (first) {
      root.attach(true);
      if (removed) return;
      observers().attached(true);
      root.resolveRtl();
      insetsDirty = true;
    }
    // The display's installation orientation is natural. Hints are buffer transform
    // bits, not Surface.ROTATION_* ordinals, and must be current before onSizeChanged and onLayout.
    int hint = switch (fw.rotation) { case 1 -> 4; case 2 -> 3; case 3 -> 7; default -> 0; };
    if (hint != transformHint) {
      transformHint = hint;
      if (rootImpl != null) rootImpl.transformChanged();
      if (removed) return;
    }
    int ime = focused ? fw.imeInset() : 0;
    if (ime != lastIme) { lastIme = ime; insetsDirty = true; layoutRequested = true; }
    boolean laid = false;
    boolean trace = ArtTracer.enabled;
    if (trace) ArtTracer.beginSection("view", "traversal");
    try {
      for (int pass = 0; pass < 4 && (first || layoutRequested || insetsDirty || root.width != width || root.height != height); pass++) {
        if (insetsDirty) {
          if (first || placedOn[0] != fw.width || placedOn[1] != fw.height) place(); // what it is told depends on where it is
          insetsDirty = false;
          insets = null;
          root.vInsets(insets());
          if (root.forceLayout) layoutRequested = true;
        }
        place();
        layoutRequested = false;
        inLayout = true;
        try { vm.call(root.peer, "layout", "(IIII)V", 0, 0, width, height); }
        finally { inLayout = false; }
        laid = true;
        first = false;
        if (root.forceLayout) layoutRequested = true;
      }
    } finally {
      if (trace) ArtTracer.endSection("view");
    }
    root.locate(x, y);
    if (laid) {
      observers().dispatchOnGlobalLayout();
      if (!assigned) {
        assigned = true;
        if (focus == null && params.type < 1000 && (!fw.windows.touchMode || fw.targetSdk() < 28)) root.restoreDefaultFocus();
      }
    }
    if (owner != null && phone == owner.window && owner.nativeActivity != null)
      owner.nativeActivity.layout(width, height);
    for (Surfaces.Sized s : List.copyOf(sized)) s.sized();
    if (scrolled) { scrolled = false; observers().scrolled(); }
    boolean skip = observers().dispatchOnPreDraw();
    if (layoutRequested) { fw.invalidate(); return; }
    if (skip) {
      if (windowless) requestDraw();
      else fw.held = true;
      return;
    }
    if (!fw.drawingEnabled) return;
    observers().dispatchOnDraw();
    Drawing.refresh(root, movie);
    if (phone != null) phone.drawn();
    observers().committed();
    root.locate(x, y);
  }
  private boolean assigned;

  void draw(GuestCanvas c) { draw(c, null); }

  void draw(GuestCanvas c, MovieFrames movie) {
    if (!visible || root.visibility != 0 || width == 0) return;
    if ((params.flags & 2) != 0 && params.dimAmount > 0)
      c.draw(new java.awt.Rectangle(0, 0, fw.width, fw.height), new GuestCanvas.Ink(Math.round(255 * Math.min(1, params.dimAmount)) << 24));
    int count = c.save();
    try {
      if (params.alpha < 1) {
        GuestCanvas.Ink ink = new GuestCanvas.Ink();
        ink.color = Math.round(255 * Math.max(0, params.alpha)) << 24;
        c.saveLayer(null, ink, null);
      }
      c.concat(java.awt.geom.AffineTransform.getTranslateInstance(x, y));
      if (owner != null && phone == owner.window && owner.nativeActivity != null)
        owner.nativeActivity.draw(c, width, height);
      else if (movie != null) Drawing.replay(root, c, movie);
      else Drawing.child(root, c);
    } finally { while (c.saveCount() > count) c.restore(); }
  }

  // Secondary windows can be owned by a HandlerThread waiting on the main thread.
  private void onOwner(Runnable task) {
    if (looper == null || looper == fw.loopers.looper()) task.run();
    else fw.loopers.post(looper, Loopers.task(task), 0);
  }

  void close() {
    if (removed) return;
    removed = true;
    if (focused) focused(false);
    onOwner(() -> {
      root.attach(false);
      if (observer != null) observers().attached(false);
      root.attachedTo = null;
      if (rootImpl != null) rootImpl.detached();
    });
  }

  // ---- focus ----

  void focused(boolean on) {
    if (focused == on) return;
    focused = on;
    root.vWindowFocus(on);
    observers().windowFocus(on);
    if (phone != null) phone.focusChanged(on);
    fw.input.focusChanged();
    insetsDirty = true;
    fw.invalidate();
  }

  void focus(Widget next, int direction, Obj rect) {
    if (focus == next) return;
    View old = focus;
    focus = next;
    if (old instanceof Widget w) { w.focused = false; w.focusChanged(false, 0, null); }
    if (focus != next) return;
    if (next != null) {
      next.focused = true;
      if (next.parent != null) vm.call(next.parent.peer, "requestChildFocus", "(Landroid/view/View;Landroid/view/View;)V", next.peer, next.peer);
      observers().focus(old, next);
      next.focusChanged(true, direction, rect);
      reveal(next);
    } else observers().focus(old, null);
    fw.focusChanged(this);
    fw.invalidate();
  }
  /** Scroll a view that took focus into sight. */
  private void reveal(Widget w) {
    if (w.width == 0) return;
    Obj rect = vm.construct(Rects.TYPE);
    w.getFocusedRect(rect);
    w.requestRectangleOnScreen(rect, false);
  }
  void clearFocus() {
    View old = focus;
    focus(null, 0, null);
    if (old != null && !fw.windows.touchMode) root.restoreDefaultFocus();
  }
  /** A focused view left the window. */
  void unfocus(Widget w) {
    if (focus != w) return;
    focus = null;
    w.focused = false;
    w.focusChanged(false, 0, null);
    observers().focus(w, null);
    fw.focusChanged(this);
  }

  View search(Widget from, int direction) {
    if (from.parent instanceof Widget p) {
      Obj out = (Obj) vm.call(p.peer, "focusSearch", "(Landroid/view/View;I)Landroid/view/View;", from.peer, direction);
      return out == null ? null : (View) out.data;
    }
    return nearest(root, from, direction);
  }

  /** The nearest focusable view in a direction: 1 back, 2 forward, 17 left, 33 up, 66 right, 130 down. */
  View nearest(Widget top, View from, int direction) { return FocusFinders.next(top, (Widget) from, null, direction); }

  boolean contains(double sx, double sy) { return sx >= x && sy >= y && sx < x + width && sy < y + height; }

  // ---- android.view.WindowInsetsController ----

  static Object control(Vm vm, Win win, String method, Object[] a) {
    Framework fw = vm.framework;
    switch (method.substring(0, method.indexOf('('))) {
      case "show", "hide" -> {
        boolean show = method.startsWith("show");
        int types = (int) a[0];
        if ((types & 8) != 0) fw.keyboard(show);
        win.hide(types & ~8, !show);
      }
      case "setSystemBarsAppearance" -> win.appearance = win.appearance & ~(int) a[1] | (int) a[0] & (int) a[1];
      case "getSystemBarsAppearance" -> { return win.appearance; }
      case "setSystemBarsBehavior" -> win.behavior = (int) a[0];
      case "getSystemBarsBehavior" -> { return win.behavior; }
      case "addOnControllableInsetsChangedListener" -> vm.call(a[0], "onControllableInsetsChanged", "(Landroid/view/WindowInsetsController;I)V", win.controller(), 1 | 2 | 8);
      case "removeOnControllableInsetsChangedListener" -> {}
      // The bars and the keyboard change in one step here, so an app is refused control of the way there, as it is on
      // a phone whenever the system does not hand it over.
      case "controlWindowInsetsAnimation" -> vm.call(a[4], "onCancelled", "(Landroid/view/WindowInsetsAnimationController;)V", (Object) null);
      default -> throw new UnsupportedOperationException(Framework.CONTROLLER + "." + method);
    }
    return null;
  }
  int appearance, behavior = 1;
}
