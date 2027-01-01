package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.view.ActionMode: the contextual bar over the action bar, and the floating bar of a text selection. */
final class ActionModes implements Hosts.Attached {
  private final Vm vm;
  private final Obj peer;
  private Obj callback, menu;
  private Object tag;
  private Object title, subtitle;
  private int type;
  private Widget view, bar;
  private Bars tools;
  private Popups floating;
  private Win win;
  private boolean finished, hint;
  private View custom;
  ActionModes(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  private static ActionModes make(Vm vm, Widget w, Obj callback, int type) {
    Obj peer = vm.allocate("Landroid/view/ActionMode;");
    ActionModes m = new ActionModes(vm, peer);
    peer.data = m;
    m.view = w;
    m.callback = callback;
    m.type = type;
    m.win = w.attachedWin();
    m.menu = Menus.make(vm, (Obj) w.context, item -> (int) vm.call(callback, "onActionItemClicked", "(Landroid/view/ActionMode;Landroid/view/MenuItem;)Z", peer, item) != 0);
    return m;
  }

  /** Start a mode for a view: 0 is the bar at the top of the window, 1 floats by the view. */
  static Obj start(Widget w, Obj callback, int type) {
    Win win = w.attachedWin();
    if (win == null) return null;
    Vm vm = w.vm;
    // The activity may answer with a mode of its own, as AppCompat does.
    if (win.phone != null && win.phone.callback != null) {
      Obj own = (Obj) vm.call(win.phone.callback, "onWindowStartingActionMode", "(Landroid/view/ActionMode$Callback;I)Landroid/view/ActionMode;", callback, type);
      if (own != null) return own;
    }
    if (win.mode != null) win.mode.finish();
    ActionModes m = make(vm, w, callback, type);
    win.mode = m;
    if ((int) vm.call(callback, "onCreateActionMode", "(Landroid/view/ActionMode;Landroid/view/Menu;)Z", m.peer, m.menu) == 0) { win.mode = null; return null; }
    vm.call(callback, "onPrepareActionMode", "(Landroid/view/ActionMode;Landroid/view/Menu;)Z", m.peer, m.menu);
    m.show();
    if (win.phone != null && win.phone.callback != null) vm.call(win.phone.callback, "onActionModeStarted", "(Landroid/view/ActionMode;)V", m.peer);
    return m.peer;
  }

  private void show() {
    ((Menus) menu.data).changed = this::redraw;
    Obj context = (Obj) view.context;
    if (type == 1) { redraw(); return; }
    Attrs theme = new Attrs(vm, context, null, 0, 0);
    Attrs a = Attrs.style(vm, context, theme.res(A.actionModeStyle, 0));
    tools = Views.make(vm, "Landroid/widget/Toolbar;", context, Bars.class);
    tools.setTitleTextAppearance(null, a.res(A.titleTextStyle, 0));
    tools.setSubtitleTextAppearance(null, a.res(A.subtitleTextStyle, 0));
    tools.setMinimumHeight(theme.px(A.actionBarSize, 112));
    Obj back = a.drawable(A.background);
    tools.setBackground(back != null ? back : Drawables.vmColor(vm, 0xff424242));
    Obj close = theme.drawable(A.actionModeCloseDrawable);
    if (close == null) close = theme.drawable(A.homeAsUpIndicator);
    tools.setNavigationIcon(close);
    tools.setNavigationOnClickListener(Guest.callback("Landroid/view/View$OnClickListener;", (n, x) -> { finish(); return null; }));
    bar = tools;
    redraw();
    PhoneWindow w = win.phone;
    if (w == null) throw new UnsupportedOperationException("ActionMode in a window without a decor");
    if (w.bar != null && w.bar.container != null) { w.bar.container.addView(tools, -1, Views.frame(vm, Lp.MATCH, Lp.MATCH)); w.bar.bar.setVisibility(4); }
    else w.frame.addView(tools, 0, Views.linear(vm, Lp.MATCH, theme.px(A.actionBarSize, 112), 0));
  }
  private void redraw() {
    if (finished) return;
    if (tools != null) {
      tools.setTitle(title);
      tools.setSubtitle(subtitle);
      Menus shown = (Menus) tools.getMenu().data;
      shown.items.clear();
      shown.items.addAll(((Menus) menu.data).items);
      shown.chosen = ((Menus) menu.data).chosen;
      shown.changed.run();
    } else if (type == 1) floating();
  }

  /** The bar of text actions: above what it is about, or below that when there is no room above. */
  private void floating() {
    if (floating != null) floating.dismiss();
    floating = null;
    Menus m = (Menus) menu.data;
    Obj context = (Obj) view.context;
    Box.Linear row = Views.make(vm, "Landroid/widget/LinearLayout;", context, Box.Linear.class);
    int ink = color("materialColorOnSurface");
    for (Menus.Item i : m.items) if (i.visible) {
      Text b = Views.make(vm, "Landroid/widget/TextView;", context, Text.class);
      b.id = i.id;
      b.setText(i.title);
      b.setContentDescription(i.description);
      b.setTextSize(14);
      b.setTextColor(ink);
      b.setSingleLine();
      b.setGravity(17);
      b.setMinWidth(96);
      b.setMinHeight(96);
      b.setEnabled(i.enabled);
      b.setOnClickListener(Guest.callback("Landroid/view/View$OnClickListener;", (n, a) -> { m.pick(i, b); return null; }));
      row.addView(b, -1, Views.linear(vm, Lp.WRAP, Lp.WRAP, 0));
    }
    int count = row.children.size();
    if (count == 0) return;
    for (int i = 0; i < count; i++) ((Widget) row.children.get(i)).setPadding(i == 0 ? 33 : 22, 0, i == count - 1 ? 33 : 22, 0);
    Obj box = vm.construct("Landroid/graphics/drawable/GradientDrawable;");
    vm.call(box, "setColor", "(I)V", color("materialColorSurfaceContainerHighest"));
    vm.call(box, "setCornerRadius", "(F)V", Float.floatToRawIntBits(48));
    Obj p = vm.allocate("Landroid/widget/PopupWindow;");
    floating = new Popups(vm, p);
    p.data = floating;
    row.vMeasureTo(Widget.spec(win.width - 64, Widget.AT_MOST), 0);
    floating.init(row, row.measuredWidth, 96, false);
    floating.background = box;
    floating.elevation = 4;
    int[] at = new int[2];
    view.getLocationInWindow(at);
    Obj rect = vm.construct(Rects.TYPE);
    if (vm.isInstance(callback, "Landroid/view/ActionMode$Callback2;")) vm.call(callback, "onGetContentRect", "(Landroid/view/ActionMode;Landroid/view/View;Landroid/graphics/Rect;)V", peer, view.peer, rect);
    else { view.getFocusedRect(rect); int[] r = Rects.get(rect); Rects.set(rect, r[0] - view.scrollX, r[1] - view.scrollY, r[2] - view.scrollX, r[3] - view.scrollY); }
    int[] r = Rects.get(rect);
    int top = at[1] + r[1], bottom = at[1] + r[3], gap = 16, y = top - gap - 96;
    if (y < Insets.STATUS) y = bottom + gap + 96 + gap <= win.height - Insets.NAVIGATION ? bottom + gap : Insets.STATUS + gap;
    int x = at[0] + (r[0] + r[2] - row.measuredWidth) / 2;
    floating.showAtLocation(view, 0x33, Math.max(32, Math.min(win.width - 32 - row.measuredWidth, x)), y);
  }
  private int color(String name) {
    int id = vm.resources.identifier(name, "color", "android");
    if (id == 0) throw new UnsupportedOperationException("android:color/" + name);
    return (int) vm.call(view.context, "getColor", "(I)I", id);
  }

  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setTitle(Object v) { title = v; redraw(); }
  void setTitle(int id) { setTitle(vm.call(view.context, "getText", "(I)Ljava/lang/CharSequence;", id)); }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setSubtitle(Object v) { subtitle = v; redraw(); }
  void setSubtitle(int id) { setSubtitle(vm.call(view.context, "getText", "(I)Ljava/lang/CharSequence;", id)); }
  Object getTitle() { return title; }
  Object getSubtitle() { return subtitle; }
  void setTitleOptionalHint(boolean v) { hint = v; }
  boolean getTitleOptionalHint() { return hint; }
  boolean isTitleOptional() { return hint; }
  void setCustomView(View v) { if (custom != null && tools != null) tools.removeView(custom); custom = v; if (v != null && tools != null) tools.addView(v); }
  View getCustomView() { return custom; }
  void setType(int v) { type = v; }
  int getType() { return type; }
  void setTag(Object v) { tag = v; }
  Object getTag() { return tag; }
  Obj getMenu() { return menu; }
  Obj getMenuInflater() { return Menus.Inflater.make(vm, (Obj) view.context); }
  void invalidate() { if (!finished) { vm.call(callback, "onPrepareActionMode", "(Landroid/view/ActionMode;Landroid/view/Menu;)Z", peer, menu); redraw(); } }
  void invalidateContentRect() { if (type == 1 && !finished) floating(); }
  void hide(long ms) {
    if (floating == null) return;
    floating.dismiss();
    if (ms != 0) vm.framework.loopers.postMain(this::redraw, ms < 0 ? 2000 : ms);
    else redraw();
  }
  void onWindowFocusChanged(boolean v) {}
  boolean isUiFocusable() { return true; }
  void finish() {
    if (finished) return;
    finished = true;
    vm.call(callback, "onDestroyActionMode", "(Landroid/view/ActionMode;)V", peer);
    if (floating != null) floating.dismiss();
    if (bar != null && bar.parent instanceof Group g) g.removeView(bar);
    if (win.phone != null && win.phone.bar != null && bar != null) win.phone.bar.bar.setVisibility(0);
    if (win.mode == this) win.mode = null;
    if (win.phone != null && win.phone.callback != null) vm.call(win.phone.callback, "onActionModeFinished", "(Landroid/view/ActionMode;)V", peer);
  }

  // ---- text selection ----

  static void text(Text t) {
    Vm vm = t.vm;
    Obj own = (Obj) (t.hasSelection() ? t.getCustomSelectionActionModeCallback() : t.getCustomInsertionActionModeCallback());
    Obj wrapped = Guest.callback("Landroid/view/ActionMode$Callback2;", (name, a) -> {
      Object given = a.length > 1 && name.startsWith("on") && !name.equals("onGetContentRect") ? a[1] : null;
      switch (name) {
        case "onCreateActionMode" -> {
          Menus m = (Menus) ((Obj) given).data;
          boolean some = t.hasSelection(), edits = t.getKeyListener() != null;
          java.util.function.IntFunction<Object> label = id -> vm.call(t.context, "getText", "(I)Ljava/lang/CharSequence;", id);
          if (some && edits && !t.password) m.add(0, 0x01020020, 4, label.apply(0x01040003)).setShowAsAction(2);
          if (some && !t.password) m.add(0, 0x01020021, 5, label.apply(0x01040001)).setShowAsAction(2);
          if (edits && t.canPaste()) m.add(0, 0x01020022, 6, label.apply(0x0104000b)).setShowAsAction(2);
          if (some && !t.password) m.add(0, 0x01020035, 7, label.apply(vm.resources.identifier("share", "string", "android"))).setShowAsAction(1);
          if (t.length() > 0 && !t.password && Math.abs(t.getSelectionEnd() - t.getSelectionStart()) < t.length()) m.add(0, 0x0102001f, 8, label.apply(0x0104000d)).setShowAsAction(1);
          return own == null ? 1 : vm.call(own, name, "(Landroid/view/ActionMode;Landroid/view/Menu;)Z", a);
        }
        case "onPrepareActionMode" -> { return own == null ? 0 : vm.call(own, name, "(Landroid/view/ActionMode;Landroid/view/Menu;)Z", a); }
        case "onActionItemClicked" -> {
          if (own != null && (int) vm.call(own, name, "(Landroid/view/ActionMode;Landroid/view/MenuItem;)Z", a) != 0) return 1;
          return vm.call(t.peer, "onTextContextMenuItem", "(I)Z", ((Menus.Item) ((Obj) given).data).id);
        }
        case "onDestroyActionMode" -> { if (own != null) vm.call(own, name, "(Landroid/view/ActionMode;)V", a); return null; }
        case "onGetContentRect" -> { int[] r = t.chosen(); Rects.set((Obj) a[2], r[0], r[1], r[2], r[3]); return null; }
        default -> throw new UnsupportedOperationException("Landroid/view/ActionMode$Callback2;." + name);
      }
    });
    start(t, wrapped, 1);
    Win win = t.attachedWin();
    if (win != null && win.mode != null && win.mode.callback == wrapped) win.mode.ofText = true;
    vm.framework.invalidate();
  }
  /** The text whose selection this mode's bar is for, or null. */
  Text selection() { return ofText ? (Text) view : null; }
  private boolean ofText;
  private static ActionModes of(Text t) { Win win = t.attachedWin(); return win != null && win.mode != null && win.mode.selection() == t ? win.mode : null; }
  /** A finger moves an end of the selection: the bar comes back when it is lifted. */
  static void hold(Text t) { ActionModes m = of(t); if (m != null && m.floating != null) { m.floating.dismiss(); m.floating = null; } }
  static void moved(Text t) { ActionModes m = of(t); if (m != null) m.invalidateContentRect(); }
  static void again(Text t) { if (of(t) != null) text(t); }
  static void toggle(Text t) { if (of(t) != null) close(t); else text(t); }
  static void close(Widget w) {
    Win win = w.attachedWin();
    if (win != null && win.mode != null && win.mode.type == 1 && win.mode.view == w) win.mode.finish();
  }
}
