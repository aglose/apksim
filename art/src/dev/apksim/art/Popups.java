package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.widget.PopupWindow, with ListPopupWindow, PopupMenu and Toast beside it. */
class Popups implements Hosts.Attached {
  final Vm vm;
  final Obj peer;
  Obj context, background, enter, exit;
  View content, anchor;
  int width = Lp.WRAP, height = Lp.WRAP, animation = -1, inputMode, softInput = 1, layoutType = 1000, anchorX, anchorY, anchorGravity = 0x800033;
  float elevation;
  boolean focusable, touchable = true, outsideTouchable, clipping = true, clipScreen, overlap, attachDecor = true, dismissing;
  Object onDismiss, intercept;
  Win win;
  private Holder holder;
  private boolean above;
  private Integer aboveAnchor;
  private static final String MOVES = "Lcom/android/internal/PopupMoves;", TRANSITION = "Landroid/transition/Transition;";

  Popups(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  static final String DECOR = "Landroid/widget/PopupWindow$PopupDecorView;";

  /** The popup's own root: background, insets of its shadow, Back and outside touches. */
  static final class Holder extends Box.Frame {
    Popups popup;
    Holder(Vm vm, Obj peer) { super(vm, peer); }
    @Override boolean dispatchTouchEvent(Motion e) {
      if (popup.intercept != null && (int) vm.call(popup.intercept, "onTouch", "(Landroid/view/View;Landroid/view/MotionEvent;)Z", peer, e.peer) != 0) return true;
      return super.dispatchTouchEvent(e);
    }
    @Override boolean onTouchEvent(Motion e) {
      if (e.masked() == 4 || e.masked() == 0 && !pointIn(e.x(), e.y(), 0)) { popup.leave(); return true; }
      return super.onTouchEvent(e);
    }
    @Override boolean dispatchKeyEvent(Keys e) {
      if (e.code == 4 || e.code == 111) { if (e.action == 1) popup.leave(); return true; }
      return super.dispatchKeyEvent(e);
    }
  }

  void init() {}
  void init(Obj context) { init(context, null, A.popupWindowStyle, 0); }
  void init(Obj context, Obj set) { init(context, set, A.popupWindowStyle, 0); }
  void init(Obj context, Obj set, int attr) { init(context, set, attr, 0); }
  void init(Obj context, Obj set, int attr, int style) {
    this.context = context;
    Attrs a = new Attrs(vm, context, set, attr, style);
    background = a.drawable(A.popupBackground);
    elevation = a.f(A.popupElevation, 0);
    overlap = a.b(A.overlapAnchor, false);
    int anim = a.res(A.popupAnimationStyle, -1);
    animation = anim;
  }
  void init(int w, int h) { width = w; height = h; }
  @Hosts.Sig("(Landroid/view/View;)") void init(View v) { init(v, 0, 0, false); }
  void init(View v, int w, int h) { init(v, w, h, false); }
  void init(View v, int w, int h, boolean focusable) {
    if (v != null) context = (Obj) ((Widget) v).context;
    content = v;
    width = w;
    height = h;
    this.focusable = focusable;
  }

  View getContentView() { return content; }
  void setContentView(View v) { if (isShowing()) return; content = v; if (context == null && v instanceof Widget w) context = (Obj) w.context; }
  Obj getBackground() { return background; }
  void setBackgroundDrawable(Obj d) { background = d; if (holder != null) holder.setBackground(d); }
  float getElevation() { return elevation; }
  void setElevation(float v) { elevation = v; if (holder != null) holder.setElevation(v); }
  int getAnimationStyle() { return animation; }
  void setAnimationStyle(int v) { animation = v; }
  void setIgnoreCheekPress() {}
  boolean isFocusable() { return focusable; }
  void setFocusable(boolean v) { focusable = v; }
  int getInputMethodMode() { return inputMode; }
  void setInputMethodMode(int v) { inputMode = v; }
  void setSoftInputMode(int v) { softInput = v; }
  int getSoftInputMode() { return softInput; }
  boolean isTouchable() { return touchable; }
  void setTouchable(boolean v) { touchable = v; }
  boolean isOutsideTouchable() { return outsideTouchable; }
  void setOutsideTouchable(boolean v) { outsideTouchable = v; }
  boolean isClippingEnabled() { return clipping; }
  void setClippingEnabled(boolean v) { clipping = v; }
  boolean isClippedToScreen() { return clipScreen; }
  void setIsClippedToScreen(boolean v) { clipScreen = v; }
  void setClipToScreenEnabled(boolean v) { clipScreen = v; }
  boolean isLaidOutInScreen() { return true; }
  void setIsLaidOutInScreen(boolean v) {}
  void setLayoutInScreenEnabled(boolean v) {}
  boolean isAttachedInDecor() { return attachDecor; }
  void setAttachedInDecor(boolean v) { attachDecor = v; }
  boolean isSplitTouchEnabled() { return true; }
  void setSplitTouchEnabled(boolean v) {}
  boolean isTouchModal() { return modal; }
  void setTouchModal(boolean v) { modal = v; }
  private boolean modal = true;
  void setWindowLayoutType(int v) { layoutType = v; }
  int getWindowLayoutType() { return layoutType; }
  void setWindowLayoutMode(int w, int h) { width = w; height = h; }
  int getWidth() { return width; }
  void setWidth(int v) { width = v; }
  int getHeight() { return height; }
  void setHeight(int v) { height = v; }
  void setOverlapAnchor(boolean v) { overlap = v; }
  boolean getOverlapAnchor() { return overlap; }
  void setEnterTransition(Obj v) { enter = v; }
  Obj getEnterTransition() { return enter; }
  void setExitTransition(Obj v) { exit = v; }
  Obj getExitTransition() { return exit; }
  void setEpicenterBounds(Obj r) {}
  Obj getEpicenterBounds() { return null; }
  void setOnDismissListener(Object o) { onDismiss = o; }
  void setTouchInterceptor(Object o) { intercept = o; }
  boolean isShowing() { return win != null; }
  boolean isAboveAnchor() { return above; }

  private void leave() { vm.call(peer, "dismiss", "()V"); }
  private Win parentWin(View v) {
    Win w = v instanceof Widget x ? x.attachedWin() : null;
    if (w == null) throw new Vm.Thrown(badToken(vm));
    return w;
  }
  static Obj badToken(Vm vm) { return badToken(vm, "token null is not valid; is your activity running?"); }
  static Obj badToken(Vm vm, String why) {
    Obj error = vm.allocate("Landroid/view/WindowManager$BadTokenException;");
    error.data = new RuntimeException("Unable to add window -- " + why);
    return error;
  }

  private void open(Win parent, int gravity, int x, int y, int w, int h) {
    if (content == null) throw new Vm.Thrown(new IllegalStateException("You must specify a valid content view by calling setContentView() before attempting to show the popup."));
    if (context == null) context = (Obj) ((Widget) content).context;
    Obj hp = vm.allocate(DECOR);
    holder = new Holder(vm, hp);
    hp.data = holder;
    holder.init(context, null, 0, 0);
    holder.popup = this;
    holder.setBackground(background);
    holder.setElevation(elevation);
    if (content.parent instanceof Group g) g.removeView(content);
    holder.addView(content, -1, Views.frame(vm, w == Lp.WRAP ? Lp.WRAP : Lp.MATCH, h == Lp.WRAP ? Lp.WRAP : Lp.MATCH));
    Lp.Window p = Lp.make(vm, "Landroid/view/WindowManager$LayoutParams;", Lp.Window.class);
    p.type = layoutType;
    p.token = parent.token();
    p.gravity = gravity;
    p.x = x;
    p.y = y;
    p.width = w;
    p.height = h;
    p.softInputMode = softInput;
    p.flags = (focusable ? 0 : 8) | (touchable ? 0 : 16) | (outsideTouchable ? 0x40000 : 0) | 0x100 | (clipping ? 0 : 0x200) | (modal && focusable ? 0 : 32);
    p.fitTypes = clipping ? p.fitTypes : 0;
    win = vm.framework.windows.add(holder, p, parent.owner);
    if (enter != null) vm.callStatic(MOVES, "enter", "(Landroid/view/ViewGroup;" + TRANSITION + ")V", hp, enter);
    if (focusable) win.outside = this::leave;
    if (outsideTouchable && !focusable) win.outside = null;
    vm.framework.windows.refocus();
  }

  void showAtLocation(View parent, int gravity, int x, int y) {
    if (isShowing() || content == null) return;
    open(parentWin(parent), gravity == 0 ? 0x800033 : gravity, x, y, width, height);
  }
  void showAsDropDown(View anchor) { showAsDropDown(anchor, 0, 0); }
  void showAsDropDown(View anchor, int x, int y) { showAsDropDown(anchor, x, y, 0x800033); }
  void showAsDropDown(View anchor, int x, int y, int gravity) {
    if (isShowing() || content == null) return;
    this.anchor = anchor;
    anchorX = x;
    anchorY = y;
    anchorGravity = gravity;
    int[] at = place();
    open(parentWin(anchor), 0x33, at[0], at[1], at[2], at[3]);
  }

  /** Measure the content and find room below or above the anchor. */
  private int[] place() {
    Framework fw = vm.framework;
    Widget a = (Widget) anchor;
    int[] on = new int[2];
    a.getLocationOnScreen(on);
    int[] pad = background == null ? new int[4] : java.util.Objects.requireNonNullElse(Drawing.padding(vm, background), new int[4]);
    Widget c = (Widget) content;
    int roomW = fw.width, below = fw.height - fw.imeInset() - (on[1] + a.height) - (!fw.profile.systemBars() ? 0 : fw.imeInset() > 0 ? 0 : Insets.NAVIGATION), up = on[1] - (!fw.profile.systemBars() ? 0 : Insets.STATUS);
    if (overlap) below += a.height;
    int ws = width >= 0 ? Widget.spec(Math.max(0, width - pad[0] - pad[2]), Widget.EXACTLY) : width == Lp.MATCH ? Widget.spec(roomW - pad[0] - pad[2], Widget.EXACTLY) : Widget.spec(roomW - pad[0] - pad[2], Widget.AT_MOST);
    int hs = height >= 0 ? Widget.spec(Math.max(0, height - pad[1] - pad[3]), Widget.EXACTLY) : Widget.spec(fw.height, Widget.AT_MOST);
    Lp own = c.lp;
    if (width == Lp.WRAP && own != null && own.width >= 0) ws = Widget.spec(own.width, Widget.EXACTLY);
    vm.call(c.peer, "measure", "(II)V", ws, hs);
    int w = c.measuredWidth + pad[0] + pad[2], h = c.measuredHeight + pad[1] + pad[3];
    int x = on[0] + anchorX, y = on[1] + (overlap ? 0 : a.height) + anchorY;
    int g = Gravity.absolute(anchorGravity, a.rtl()) & 7;
    if (g == 5) x = on[0] + a.width - w + anchorX;
    above = false;
    if (y + h > fw.height - (fw.imeInset() > 0 ? fw.imeInset() : !fw.profile.systemBars() ? 0 : Insets.NAVIGATION)) {
      if (up - anchorY > below) { above = true; int over = on[1] + (overlap ? a.height : 0) - h + anchorY; y = Math.max(!fw.profile.systemBars() ? 0 : Insets.STATUS, over); h = Math.min(h, on[1] + (overlap ? a.height : 0) + anchorY - y); }
      else h = Math.max(1, below - anchorY);
    }
    if (clipping) x = Math.max(0, Math.min(x, fw.width - w));
    if (aboveAnchor == null || aboveAnchor != (above ? 1 : 0)) {
      aboveAnchor = above ? 1 : 0;
      if (background != null) Drawing.state(vm, background, above ? new int[]{0x010100aa} : new int[0]);
    }
    return new int[]{x, y, w, h};
  }
  int getMaxAvailableHeight(View a) { return getMaxAvailableHeight(a, 0, false); }
  int getMaxAvailableHeight(View a, int y) { return getMaxAvailableHeight(a, y, false); }
  int getMaxAvailableHeight(View a, int y, boolean ignoreKeyboard) {
    Framework fw = vm.framework;
    int[] on = new int[2];
    ((Widget) a).getLocationOnScreen(on);
    int bottom = fw.height - (ignoreKeyboard || fw.imeInset() == 0 ? !fw.profile.systemBars() ? 0 : Insets.NAVIGATION : fw.imeInset());
    int[] pad = background == null ? new int[4] : java.util.Objects.requireNonNullElse(Drawing.padding(vm, background), new int[4]);
    return Math.max(bottom - on[1] - (overlap ? 0 : a.height) - y, on[1] - (!fw.profile.systemBars() ? 0 : Insets.STATUS) + y) - pad[1] - pad[3];
  }

  void update() { if (win != null) { win.params.flags = win.params.flags & ~(8 | 16 | 0x40000) | (focusable ? 0 : 8) | (touchable ? 0 : 16) | (outsideTouchable ? 0x40000 : 0); vm.framework.windows.refocus(); } }
  void update(int w, int h) { if (win != null) update(win.params.x, win.params.y, w, h, false); }
  void update(int x, int y, int w, int h) { update(x, y, w, h, false); }
  void update(int x, int y, int w, int h, boolean force) {
    if (w >= 0) width = w;
    if (h >= 0) height = h;
    if (win == null) return;
    win.params.x = x;
    win.params.y = y;
    if (w != -1) win.params.width = w;
    if (h != -1) win.params.height = h;
    win.requestLayout();
  }
  void update(View anchor, int w, int h) { update(anchor, anchorX, anchorY, w, h); }
  void update(View anchor, int x, int y, int w, int h) {
    if (win == null) return;
    this.anchor = anchor;
    anchorX = x;
    anchorY = y;
    if (w != -1) width = w;
    if (h != -1) height = h;
    int[] at = place();
    win.params.x = at[0];
    win.params.y = at[1];
    win.params.width = at[2];
    win.params.height = at[3];
    win.requestLayout();
  }
  void dismiss() {
    if (win == null || dismissing) return;
    dismissing = true;
    Win old = win;
    Holder was = holder;
    win = null;
    holder = null;
    Runnable close = () -> {
      vm.framework.windows.remove(old);
      was.removeAllViews();
    };
    if (exit == null || !was.laidOut) close.run();
    else {
      old.params.flags |= 8 | 16; // it only fades out: neither focus nor touches are its own now
      old.outside = null;
      vm.framework.windows.refocus();
      vm.callStatic(MOVES, "exit", "(Landroid/view/ViewGroup;" + TRANSITION + "Ljava/lang/Runnable;)V", was.peer, exit, Loopers.task(close));
    }
    dismissing = false;
    if (onDismiss != null) vm.call(onDismiss, "onDismiss", "()V");
  }

  /** The message TextView.setError shows by the field. */
  static void error(Text field, Object message) {
    if (field.vm.framework.errorPopup != null) field.vm.framework.errorPopup.dismiss();
    Text t = Views.make(field.vm, "Landroid/widget/TextView;", (Obj) field.context, Text.class);
    t.setText(message);
    t.setPadding(24, 16, 24, 16);
    t.setTextColor(0xff000000);
    t.setBackgroundColor(0xffffffff);
    Obj peer = field.vm.allocate("Landroid/widget/PopupWindow;");
    Popups p = new Popups(field.vm, peer);
    peer.data = p;
    p.init(t, Lp.WRAP, Lp.WRAP, false);
    p.elevation = 8;
    p.outsideTouchable = true;
    field.vm.framework.errorPopup = p;
    if (field.laidOut) p.showAsDropDown(field, 0, 0, 0x800035);
  }

  interface Pick { void pick(Widget row, int position, long id); }

  /** ListPopupWindow. */
  static final class Rows implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private Obj context, adapter, selector;
    final Popups popup;
    Lists.Rows list;
    private View anchor, prompt;
    private int width = Lp.WRAP, height = Lp.WRAP, x, y, gravity, selection = -1, promptAt;
    private boolean ySet;
    boolean focusable, dropRows;
    Pick picked;
    private Object itemClick, itemSelected;
    private Runnable closed;
    Rows(Vm vm, Obj peer) {
      this.vm = vm;
      this.peer = peer;
      Obj p = vm.allocate("Landroid/widget/PopupWindow;");
      popup = new Popups(vm, p);
      p.data = popup;
    }
    @Override public Obj peer() { return peer; }
    void init(Obj context) { init(context, null, A.listPopupWindowStyle, 0); }
    void init(Obj context, Obj set) { init(context, set, A.listPopupWindowStyle, 0); }
    void init(Obj context, Obj set, int attr) { init(context, set, attr, 0); }
    void init(Obj context, Obj set, int attr, int style) {
      this.context = context;
      Attrs a = new Attrs(vm, context, set, attr, style);
      x = a.px(A.dropDownHorizontalOffset, 0);
      y = a.px(A.dropDownVerticalOffset, 0);
      ySet = y != 0;
      popup.init(context, set, attr, style);
      popup.inputMode = 1;
    }
    void setAdapter(Obj a) { adapter = a; if (list != null) list.setAdapter(a); }
    void setAnchorView(View v) { anchor = v; }
    View getAnchorView() { return anchor; }
    void setModal(boolean v) { focusable = v; }
    boolean isModal() { return focusable; }
    int getWidth() { return width; }
    void setWidth(int v) { width = v; }
    void setContentWidth(int v) { int[] p = popup.background == null ? null : Drawing.padding(vm, popup.background); width = v + (p == null ? 0 : p[0] + p[2]); }
    int getHeight() { return height; }
    void setHeight(int v) { height = v; }
    int getHorizontalOffset() { return x; }
    void setHorizontalOffset(int v) { x = v; }
    int getVerticalOffset() { return ySet ? y : 0; }
    void setVerticalOffset(int v) { y = v; ySet = true; }
    void setDropDownGravity(int v) { gravity = v; }
    void setBackgroundDrawable(Obj d) { popup.setBackgroundDrawable(d); }
    Obj getBackground() { return popup.background; }
    void setListSelector(Obj d) { selector = d; }
    void setAnimationStyle(int v) { popup.animation = v; }
    int getAnimationStyle() { return popup.animation; }
    void setPromptView(View v) { prompt = v; }
    void setPromptPosition(int v) { promptAt = v; }
    int getPromptPosition() { return promptAt; }
    void setInputMethodMode(int v) { popup.inputMode = v; }
    int getInputMethodMode() { return popup.inputMode; }
    boolean isInputMethodNotNeeded() { return popup.inputMode == 2; }
    void setSoftInputMode(int v) { popup.softInput = v; }
    int getSoftInputMode() { return popup.softInput; }
    void setWindowLayoutType(int v) { popup.layoutType = v; }
    void setEpicenterBounds(Obj v) {}
    void setOnItemClickListener(Object o) { itemClick = o; }
    void setOnItemSelectedListener(Object o) { itemSelected = o; }
    void setOnDismissListener(Object o) { popup.onDismiss = o; }
    boolean isShowing() { return popup.isShowing(); }
    boolean isDropDownAlwaysVisible() { return false; }
    View getListView() { return list; }
    int getSelectedItemPosition() { return list == null ? -1 : list.getSelectedItemPosition(); }
    long getSelectedItemId() { return list == null ? Long.MIN_VALUE : list.getSelectedItemId(); }
    Object getSelectedItem() { return list == null ? null : list.getSelectedItem(); }
    View getSelectedView() { return list == null ? null : list.getSelectedView(); }
    void clearListSelection() { if (list != null) list.selectedPosition = -1; }
    void setSelection(int i) { selection = i; if (list != null && i >= 0) list.setSelection(i); }
    boolean performItemClick(int i) { if (!isShowing()) return false; list.vItemClick(null, i, list.getItemIdAtPosition(i)); return true; }
    void postShow() { vm.framework.loopers.postMain(() -> vm.call(peer, "show", "()V")); }
    Object createDragToOpenListener(View v) { return Guest.callback("Landroid/view/View$OnTouchListener;", (n, a) -> 0); }
    boolean onKeyDown(int code, Keys e) { return isShowing() && list != null && list.onKeyDown(code, e); }
    boolean onKeyUp(int code, Keys e) { return isShowing() && list != null && list.onKeyUp(code, e); }
    boolean onKeyPreIme(int code, Keys e) { if (code == 4 && isShowing()) { if (e.action == 1) dismiss(); return true; } return false; }

    /** The widest of the first rows, for a popup that wraps its content. */
    int widest() {
      Lists.Rows probe = make();
      int most = 0;
      for (int i = 0; i < Math.min(15, probe.count()); i++) {
        Widget w = probe.obtain(i, null);
        if (w.lp == null) w.setLayoutParams(probe.generateDefaultLayoutParams());
        w.vMeasureTo(0, 0);
        most = Math.max(most, w.measuredWidth);
      }
      int[] p = popup.background == null ? null : Drawing.padding(vm, popup.background);
      return most + (p == null ? 0 : p[0] + p[2]);
    }
    private Lists.Rows make() {
      Lists.Rows rows = Views.make(vm, "Landroid/widget/ListView;", context, A.dropDownListViewStyle, 0, Lists.Rows.class);
      rows.dropRows = dropRows;
      if (selector != null) rows.setSelector(selector);
      rows.setAdapter(adapter);
      return rows;
    }
    void show() {
      if (adapter == null || anchor == null) { if (anchor == null) throw new Vm.Thrown(new IllegalStateException("ListPopupWindow needs an anchor view")); return; }
      boolean fresh = !popup.isShowing();
      if (fresh) {
        list = make();
        list.focusInTouch = list.focusable = true;
        list.setOnItemClickListener(Guest.callback("Landroid/widget/AdapterView$OnItemClickListener;", (n, a) -> {
          Obj row = (Obj) a[1];
          if (picked != null) picked.pick(row == null ? null : (Widget) row.data, (int) a[2], (long) a[3]);
          if (itemClick != null) vm.call(itemClick, "onItemClick", "(Landroid/widget/AdapterView;Landroid/view/View;IJ)V", a);
          return null;
        }));
        if (itemSelected != null) list.setOnItemSelectedListener(itemSelected);
        popup.content = list;
        if (prompt != null) {
          Box.Linear box = Views.make(vm, "Landroid/widget/LinearLayout;", context, Box.Linear.class);
          box.setOrientation(1);
          if (prompt.parent instanceof Group g) g.removeView(prompt);
          if (promptAt == 0) box.addView(prompt);
          box.addView(list, -1, Views.linear(vm, Lp.MATCH, 0, 1));
          if (promptAt != 0) box.addView(prompt);
          popup.content = box;
        }
      }
      int[] pad = popup.background == null ? new int[4] : java.util.Objects.requireNonNullElse(Drawing.padding(vm, popup.background), new int[4]);
      int w = width == Lp.WRAP ? anchor.width : width == Lp.MATCH ? vm.framework.width : width;
      int room = popup.getMaxAvailableHeight(anchor, ySet ? y : 0, popup.inputMode == 2) + pad[1] + pad[3], h = height;
      if (h == Lp.WRAP || h == Lp.MATCH) {
        Widget c = (Widget) popup.content;
        c.vMeasureTo(Widget.spec(Math.max(0, w - pad[0] - pad[2]), Widget.EXACTLY), Widget.spec(Math.max(0, room - pad[1] - pad[3]), Widget.AT_MOST));
        h = height == Lp.MATCH ? room : Math.min(room, c.measuredHeight + pad[1] + pad[3]);
      }
      popup.focusable = focusable;
      popup.outsideTouchable = !focusable;
      popup.width = w;
      popup.height = h;
      if (fresh) popup.showAsDropDown(anchor, x, ySet ? y : 0, gravity == 0 ? 0x800033 : gravity); else popup.update(anchor, x, ySet ? y : 0, w, h);
      if (selection >= 0) { list.setSelection(selection); selection = -1; }
    }
    void dismiss() { popup.dismiss(); }
  }

  /** PopupMenu. */
  static final class Menu implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private Obj context;
    private View anchor;
    private int gravity, style;
    private Obj menu;
    private Object click, dismiss;
    private Rows rows;
    Menu(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    void init(Obj context, View anchor) { init(context, anchor, 0, A.popupMenuStyle, 0); }
    void init(Obj context, View anchor, int gravity) { init(context, anchor, gravity, A.popupMenuStyle, 0); }
    void init(Obj context, View anchor, int gravity, int attr, int style) {
      this.context = context;
      this.anchor = anchor;
      this.gravity = gravity;
      this.style = style;
      menu = Menus.make(vm, context, item -> click != null && (int) vm.call(click, "onMenuItemClick", "(Landroid/view/MenuItem;)Z", item) != 0);
    }
    Obj getMenu() { return menu; }
    Obj getMenuInflater() { return Menus.Inflater.make(vm, context); }
    void inflate(int id) { ((Menus.Inflater) getMenuInflater().data).inflate(id, menu); }
    void setGravity(int v) { gravity = v; }
    int getGravity() { return gravity; }
    void setOnMenuItemClickListener(Object o) { click = o; }
    void setOnDismissListener(Object o) { dismiss = o; }
    void setForceShowIcon(boolean v) { ((Menus) menu.data).icons = v; }
    Object getDragToOpenListener() { return Guest.callback("Landroid/view/View$OnTouchListener;", (n, a) -> 0); }
    View getMenuListView() { return rows == null ? null : rows.list; }
    void show() { rows = Menus.show(vm, context, (Menus) menu.data, anchor, gravity, A.popupMenuStyle, () -> { if (dismiss != null) vm.call(dismiss, "onDismiss", "(Landroid/widget/PopupMenu;)V", peer); }); }
    void dismiss() { if (rows != null) rows.dismiss(); }
  }

  static final class Toast implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private Obj context;
    private View view;
    private Object text;
    private int duration, gravity = 0x51, x, y = 128;
    private float marginX, marginY;
    private final java.util.List<Object> callbacks = new java.util.ArrayList<>();
    private Win win;
    Toast(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    void init(Obj context) { this.context = context; }
    @Hosts.Sig("(Landroid/content/Context;Ljava/lang/CharSequence;I)") static Obj makeText(Vm vm, Obj context, Object text, int duration) {
      Obj peer = vm.allocate("Landroid/widget/Toast;");
      Toast t = new Toast(vm, peer);
      peer.data = t;
      t.context = context;
      t.text = text;
      t.duration = duration;
      return peer;
    }
    @Hosts.Sig("(Landroid/content/Context;II)") static Obj makeText(Vm vm, Obj context, int id, int duration) { return makeText(vm, context, vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id), duration); }
    void setView(View v) { view = v; }
    View getView() { return view; }
    void setDuration(int v) { duration = v; }
    int getDuration() { return duration; }
    void setMargin(float h, float v) { marginX = h; marginY = v; }
    float getHorizontalMargin() { return marginX; }
    float getVerticalMargin() { return marginY; }
    void setGravity(int g, int x, int y) { gravity = g; this.x = x; this.y = y; }
    int getGravity() { return gravity; }
    int getXOffset() { return x; }
    int getYOffset() { return y; }
    void setText(int id) { setText(vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id)); }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setText(Object v) { text = v; if (shownText != null) shownText.setText(v); }
    private Text shownText;
    void addCallback(Object o) { callbacks.add(o); }
    void removeCallback(Object o) { callbacks.remove(o); }
    void show() {
      if (!vm.threads.isMain()) { vm.framework.loopers.postMain(this::show); return; }
      if (view == null && text == null) throw new Vm.Thrown(new IllegalStateException("You must either set a text or a view"));
      Toast old = vm.framework.toast;
      if (old != null) old.close();
      // A text toast is also announced when the app has no window of its own.
      UiAutomation.toast(vm, text);
      Screen owner = vm.framework.stack.peek();
      if (owner == null) return;
      vm.framework.toast = this;
      View root = view;
      if (root == null) {
        // The system's own toast: a light rounded box with the app's text.
        shownText = Views.make(vm, "Landroid/widget/TextView;", context, Text.class);
        shownText.id = 0x0102000b;
        shownText.setText(text);
        shownText.setTextSize(14);
        shownText.setMaxLines(2);
        shownText.setTextColor(vm.framework.context.nightMode == 2 ? 0xffe3e3e3 : 0xff1f1f1f);
        shownText.setPadding(48, 30, 48, 30);
        Obj box = vm.construct("Landroid/graphics/drawable/GradientDrawable;");
        vm.call(box, "setColor", "(I)V", vm.framework.context.nightMode == 2 ? 0xff303030 : 0xfff2f2f2);
        vm.call(box, "setCornerRadius", "(F)V", Float.floatToIntBits(56));
        shownText.setBackground(box);
        shownText.setPadding(48, 30, 48, 30);
        root = shownText;
      }
      if (root.parent instanceof Group g) g.removeView(root);
      Lp.Window p = Lp.make(vm, "Landroid/view/WindowManager$LayoutParams;", Lp.Window.class);
      p.type = 2005;
      p.flags = 8 | 16;
      p.width = p.height = Lp.WRAP;
      p.gravity = gravity;
      p.x = x;
      p.y = y;
      p.horizontalMargin = marginX;
      p.verticalMargin = marginY;
      win = vm.framework.windows.add((Widget) root, p, owner);
      for (Object o : java.util.List.copyOf(callbacks)) vm.call(o, "onToastShown", "()V");
      Win mine = win;
      vm.framework.loopers.postMain(() -> { if (win == mine) close(); }, duration == 1 ? 3500 : 2000);
    }
    void cancel() { close(); }
    private void close() {
      if (win == null) return;
      Win old = win;
      win = null;
      if (vm.framework.toast == this) vm.framework.toast = null;
      vm.framework.windows.remove(old);
      for (Object o : java.util.List.copyOf(callbacks)) vm.call(o, "onToastHidden", "()V");
    }
    /** The text on the screen, for checks. */
    String shown() { return win == null ? "" : text == null ? "" : text.toString(); }
  }
}
