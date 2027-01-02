package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** android.widget.Toolbar, with ActionMenuView and the platform's ActionBar built on it. */
class Bars extends Group {
  private Text titleView, subtitleView;
  private Image navView, logoView, collapseView;
  Actions menuView;
  private Object title, subtitle, navDescription, navClick, itemClick;
  private int titleStyle, subtitleStyle, buttonGravity = 48, gravity = 0x800013, maxButton = Integer.MAX_VALUE, minHeightAttr, popupTheme;
  private int titleStart, titleEnd, titleTop, titleBottom, insetStart, insetEnd, insetLeft = Integer.MIN_VALUE, insetRight = Integer.MIN_VALUE;
  private Obj titleColor, subtitleColor, navIcon;
  private boolean collapsible;
  private Menus.Item expanded;
  Bars(Vm vm, Obj peer) { super(vm, peer); }

  @Override int defaultStyle() { return A.toolbarStyle; }
  @Override void styled(Attrs a) {
    super.styled(a);
    titleStyle = a.res(A.titleTextAppearance, 0);
    subtitleStyle = a.res(A.subtitleTextAppearance, 0);
    gravity = a.i(A.gravity, gravity);
    buttonGravity = a.i(A.buttonGravity, 48);
    int margin = a.px(A.titleMargin, 0);
    titleStart = a.px(A.titleMarginStart, margin);
    titleEnd = a.px(A.titleMarginEnd, margin);
    titleTop = a.px(A.titleMarginTop, margin);
    titleBottom = a.px(A.titleMarginBottom, margin);
    maxButton = a.px(A.maxButtonHeight, Integer.MAX_VALUE);
    insetStart = a.px(A.contentInsetStart, 0);
    insetEnd = a.px(A.contentInsetEnd, 0);
    insetNav = a.px(A.contentInsetStartWithNavigation, Integer.MIN_VALUE);
    insetActions = a.px(A.contentInsetEndWithActions, Integer.MIN_VALUE);
    if (a.has(A.contentInsetLeft)) insetLeft = a.px(A.contentInsetLeft, 0);
    if (a.has(A.contentInsetRight)) insetRight = a.px(A.contentInsetRight, 0);
    popupTheme = a.res(A.popupTheme, 0);
    if (a.has(A.titleTextColor)) titleColor = a.colors(A.titleTextColor);
    if (a.has(A.subtitleTextColor)) subtitleColor = a.colors(A.subtitleTextColor);
    navDescription = a.text(A.navigationContentDescription);
    if (a.has(A.navigationIcon)) setNavigationIcon(a.drawable(A.navigationIcon));
    if (a.has(A.logo)) setLogo(a.drawable(A.logo));
    if (a.has(A.title)) setTitle(a.text(A.title));
    if (a.has(A.subtitle)) setSubtitle(a.text(A.subtitle));
  }

  @Override Lp.ToolbarParams make() { return Lp.make(vm, "Landroid/widget/Toolbar$LayoutParams;", Lp.ToolbarParams.class); }
  @Override boolean checkLayoutParams(Lp lp) { return lp instanceof Lp.ToolbarParams; }
  @Override Lp copy(Lp src) { Lp.ToolbarParams lp = make(); if (src instanceof Lp.Bar b) lp.init(b); else if (src instanceof Lp.Margin m) lp.init(m); else lp.init(src); return lp; }
  private void place(Widget w) {
    if (w.parent == this) return;
    Lp.ToolbarParams lp = make();
    lp.width = lp.height = Lp.WRAP;
    lp.system = true;
    addView(w, -1, lp);
  }
  private boolean system(View v) { return v instanceof Widget w && w.lp instanceof Lp.ToolbarParams p && p.system; }

  private Text line(Text now, Object value, int style, Obj color) {
    if (value == null || value.toString().isEmpty()) { if (now != null && now.parent == this) removeView(now); return now; }
    if (now == null) {
      now = Views.make(vm, "Landroid/widget/TextView;", (Obj) context, Text.class);
      now.setSingleLine();
      now.setEllipsize((Obj) vm.framework.graphics.constant("Landroid/text/TextUtils$TruncateAt;", "END"));
      if (style != 0) now.setTextAppearance(style);
      if (color != null) now.setTextColor(color);
    }
    now.setText(value);
    place(now);
    return now;
  }
  void setTitle(int id) { setTitle(vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id)); }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setTitle(Object v) { title = v; titleView = line(titleView, v, titleStyle, titleColor); }
  Object getTitle() { return title; }
  void setSubtitle(int id) { setSubtitle(vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id)); }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setSubtitle(Object v) { subtitle = v; subtitleView = line(subtitleView, v, subtitleStyle, subtitleColor); }
  Object getSubtitle() { return subtitle; }
  void setTitleTextAppearance(Obj context, int style) { titleStyle = style; if (titleView != null) titleView.setTextAppearance(style); }
  void setSubtitleTextAppearance(Obj context, int style) { subtitleStyle = style; if (subtitleView != null) subtitleView.setTextAppearance(style); }
  void setTitleTextColor(int c) { setTitleTextColor(Colors.single(c)); }
  void setTitleTextColor(Obj c) { titleColor = c; if (titleView != null) titleView.setTextColor(c); }
  void setSubtitleTextColor(int c) { setSubtitleTextColor(Colors.single(c)); }
  void setSubtitleTextColor(Obj c) { subtitleColor = c; if (subtitleView != null) subtitleView.setTextColor(c); }
  void setTitleMargin(int s, int t, int e, int b) { titleStart = s; titleTop = t; titleEnd = e; titleBottom = b; vRequestLayout(); }
  int getTitleMarginStart() { return titleStart; }
  int getTitleMarginEnd() { return titleEnd; }
  int getTitleMarginTop() { return titleTop; }
  int getTitleMarginBottom() { return titleBottom; }
  void setTitleMarginStart(int v) { titleStart = v; vRequestLayout(); }
  void setTitleMarginEnd(int v) { titleEnd = v; vRequestLayout(); }
  void setTitleMarginTop(int v) { titleTop = v; vRequestLayout(); }
  void setTitleMarginBottom(int v) { titleBottom = v; vRequestLayout(); }

  private void nav() {
    if (navView != null) return;
    navView = Views.make(vm, "Landroid/widget/ImageButton;", (Obj) context, 0, A.Widget_Material_Toolbar_Button_Navigation, Image.class);
    navView.setOnClickListener(navClick);
    if (navDescription != null) navView.setContentDescription(navDescription);
  }
  void setNavigationIcon(int id) { setNavigationIcon(Attrs.drawable(vm, Themes.of(vm, (Obj) context), id)); }
  void setNavigationIcon(Obj d) {
    navIcon = d;
    if (d != null) { nav(); place(navView); } else if (navView != null && navView.parent == this) removeView(navView);
    if (navView != null) navView.setImageDrawable(d);
  }
  Obj getNavigationIcon() { return navIcon; }
  void setNavigationContentDescription(int id) { setNavigationContentDescription(id == 0 ? null : vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id)); }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setNavigationContentDescription(Object v) { navDescription = v; if (v != null) nav(); if (navView != null) navView.setContentDescription(v); }
  Object getNavigationContentDescription() { return navDescription; }
  void setNavigationOnClickListener(Object l) { navClick = l; nav(); navView.setOnClickListener(l); }
  View getNavigationView() { return navView; }
  void setLogo(int id) { setLogo(Attrs.drawable(vm, Themes.of(vm, (Obj) context), id)); }
  void setLogo(Obj d) {
    if (d != null) logoView();
    if (d != null) place(logoView); else if (logoView != null && logoView.parent == this) removeView(logoView);
    if (logoView != null) logoView.setImageDrawable(d);
  }
  private Image logoView() { return logoView != null ? logoView : (logoView = Views.make(vm, "Landroid/widget/ImageView;", (Obj) context, Image.class)); }
  Obj getLogo() { return logoView == null ? null : logoView.getDrawable(); }
  void setLogoDescription(int id) { setLogoDescription(vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id)); }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setLogoDescription(Object v) {
    if (v != null && !String.valueOf(v).isEmpty()) logoView();
    if (logoView != null) logoView.setContentDescription(v);
  }
  Object getLogoDescription() { return logoView == null ? null : logoView.getContentDescription(); }
  void setPopupTheme(int v) { popupTheme = v; if (menuView != null) menuView.setPopupTheme(v); }
  int getPopupTheme() { return popupTheme; }
  void setContentInsetsRelative(int s, int e) { insetStart = s; insetEnd = e; vRequestLayout(); }
  void setContentInsetsAbsolute(int l, int r) { insetLeft = l; insetRight = r; vRequestLayout(); }
  int getContentInsetStart() { return insetStart; }
  int getContentInsetEnd() { return insetEnd; }
  int getContentInsetLeft() { return insetLeft != Integer.MIN_VALUE ? insetLeft : rtl() ? insetEnd : insetStart; }
  int getContentInsetRight() { return insetRight != Integer.MIN_VALUE ? insetRight : rtl() ? insetStart : insetEnd; }
  private int insetNav = Integer.MIN_VALUE, insetActions = Integer.MIN_VALUE;
  int getContentInsetStartWithNavigation() { return insetNav != Integer.MIN_VALUE ? insetNav : getContentInsetStart(); }
  void setContentInsetStartWithNavigation(int v) { insetNav = v < 0 ? Integer.MIN_VALUE : v; vRequestLayout(); }
  int getContentInsetEndWithActions() { return insetActions != Integer.MIN_VALUE ? insetActions : getContentInsetEnd(); }
  void setContentInsetEndWithActions(int v) { insetActions = v < 0 ? Integer.MIN_VALUE : v; vRequestLayout(); }
  private int left(int own, int extra, boolean has) { return has ? Math.max(own, Math.max(extra, 0)) : own; }
  int getCurrentContentInsetStart() { return left(getContentInsetStart(), insetNav, getNavigationIcon() != null); }
  int getCurrentContentInsetEnd() { return left(getContentInsetEnd(), insetActions, menuView != null && menuView.children.size() > 0); }
  int getCurrentContentInsetLeft() { return insetLeft != Integer.MIN_VALUE ? left(insetLeft, insetNav, !rtl() && getNavigationIcon() != null) : rtl() ? getCurrentContentInsetEnd() : getCurrentContentInsetStart(); }
  int getCurrentContentInsetRight() { return insetRight != Integer.MIN_VALUE ? left(insetRight, insetNav, rtl() && getNavigationIcon() != null) : rtl() ? getCurrentContentInsetStart() : getCurrentContentInsetEnd(); }

  private Actions menu() {
    if (menuView == null) {
      menuView = Views.make(vm, "Landroid/widget/ActionMenuView;", (Obj) context, Actions.class);
      menuView.setPopupTheme(popupTheme);
      menuView.itemClick = Guest.callback("Landroid/widget/ActionMenuView$OnMenuItemClickListener;", (n, a) -> pick((Obj) a[0]) ? 1 : 0);
      menuView.expands = this::expandItem;
      Lp.ToolbarParams lp = make();
      lp.width = lp.height = Lp.WRAP;
      lp.gravity = 0x800005 | buttonGravity & 0x70;
      lp.system = true;
      addView(menuView, -1, lp);
    }
    return menuView;
  }
  boolean pick(Obj item) { return itemClick != null && (int) vm.call(itemClick, "onMenuItemClick", "(Landroid/view/MenuItem;)Z", item) != 0; }
  Obj getMenu() { return menu().getMenu(); }
  void inflateMenu(int id) { ((Menus.Inflater) Menus.Inflater.make(vm, (Obj) context).data).inflate(id, getMenu()); }
  void setOnMenuItemClickListener(Object l) { itemClick = l; }
  void setOverflowIcon(Obj d) { menu().setOverflowIcon(d); }
  Obj getOverflowIcon() { return menu().getOverflowIcon(); }
  boolean showOverflowMenu() { return menuView != null && menuView.showOverflowMenu(); }
  boolean hideOverflowMenu() { return menuView != null && menuView.hideOverflowMenu(); }
  boolean isOverflowMenuShowing() { return menuView != null && menuView.isOverflowMenuShowing(); }
  void dismissPopupMenus() { if (menuView != null) menuView.hideOverflowMenu(); }
  boolean hasExpandedActionView() { return expanded != null; }
  void collapseActionView() { if (expanded != null) expanded.collapseActionView(); }
  /** What the arrow of a collapsing action view starts with; the getters answer once there is an arrow, as a phone's do. */
  Obj collapseIcon;
  Object collapseDescription;
  void setCollapseIcon(Obj v) {
    if (v != null) collapseView().setImageDrawable(v); else if (collapseView != null) collapseView.setImageDrawable(collapseIcon);
  }
  void setCollapseIcon(int id) { setCollapseIcon(Attrs.drawable(vm, Themes.of(vm, (Obj) context), id)); }
  Obj getCollapseIcon() { return collapseView == null ? null : collapseView.getDrawable(); }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setCollapseContentDescription(Object v) {
    if (v != null && !String.valueOf(v).isEmpty()) collapseView();
    if (collapseView != null) collapseView.setContentDescription(v);
  }
  void setCollapseContentDescription(int id) { setCollapseContentDescription(id == 0 ? null : vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id)); }
  Object getCollapseContentDescription() { return collapseView == null ? null : collapseView.getContentDescription(); }
  private Image collapseView() {
    if (collapseView != null) return collapseView;
    collapseView = Views.make(vm, "Landroid/widget/ImageButton;", (Obj) context, 0, A.Widget_Material_Toolbar_Button_Navigation, Image.class);
    collapseView.setImageDrawable(collapseIcon);
    collapseView.setContentDescription(collapseDescription);
    collapseView.setOnClickListener(Guest.callback("Landroid/view/View$OnClickListener;", (n, a) -> { collapseActionView(); return null; }));
    return collapseView;
  }
  void setCollapsible(boolean v) { collapsible = v; vRequestLayout(); }

  /** A collapsing action view takes the bar over, with a back arrow in front of it. */
  private void expandItem(Menus.Item item) {
    if (item.expanded && expanded != item) {
      expanded = item;
      collapseView();
      if (item.view.parent instanceof Group g) g.removeView(item.view);
      for (View c : List.copyOf(children)) if (c != menuView) c.visibility = 8;
      menuView.visibility = 8;
      collapseView.visibility = 0;
      place(collapseView);
      place((Widget) item.view);
      vRequestLayout();
    } else if (!item.expanded && expanded == item) {
      expanded = null;
      removeView(item.view);
      removeView(collapseView);
      for (View c : children) c.visibility = 0;
      menuView.rebuild();
      vRequestLayout();
    }
  }

  // ---- layout ----

  private int used, tall, state;
  private void take(Widget c, int ws, int hs, int limit) {
    if (c == null || c.parent != this || c.visibility == GONE) return;
    Lp.Margin lp = (Lp.Margin) c.lp;
    int high = getChildMeasureSpec(hs, padTop + padBottom + lp.topMargin + lp.bottomMargin, lp.height);
    if (limit >= 0 && mode(high) != EXACTLY) high = spec(mode(high) == 0 ? limit : Math.min(limit, size(high)), EXACTLY); // buttons are as tall as the bar lets them be
    c.vMeasureTo(getChildMeasureSpec(ws, padLeft + padRight + lp.leftMargin + lp.rightMargin + used, lp.width), high);
    used += c.measuredWidth + lp.leftMargin + lp.rightMargin;
    tall = Math.max(tall, c.measuredHeight + lp.topMargin + lp.bottomMargin);
    state |= c.getMeasuredState();
  }
  @Override void onMeasure(int ws, int hs) {
    used = tall = state = 0;
    take(navView, ws, hs, maxButton);
    take(collapseView, ws, hs, maxButton);
    used = Math.max(used, getCurrentContentInsetStart());
    int before = used;
    take(menuView, ws, hs, maxButton);
    used = before + Math.max(getCurrentContentInsetEnd(), used - before);
    if (expanded != null) take((Widget) expanded.view, ws, hs, -1);
    take(logoView, ws, hs, -1);
    for (Widget c : widgets()) if (!system(c)) take(c, ws, hs, -1);
    int tw = 0, th = 0;
    for (Text t : new Text[]{titleView, subtitleView}) if (t != null && t.parent == this && t.visibility != GONE) {
      vMeasureChildWithMargins(t, ws, used + titleStart + titleEnd, hs, th + titleTop + titleBottom);
      tw = Math.max(tw, t.measuredWidth);
      th += t.measuredHeight;
    }
    int w = Math.max(used + (th > 0 ? tw + titleStart + titleEnd : 0) + padLeft + padRight, suggestedWidth());
    int h = Math.max(Math.max(tall, th) + padTop + padBottom, suggestedHeight());
    setMeasuredDimension(resolveSizeAndState(w, ws, state), collapsible ? 0 : resolveSizeAndState(h, hs, state << 16));
  }
  private int y(Widget c, int gravity) {
    Lp.Margin lp = (Lp.Margin) c.lp;
    int g = gravity & 0x70, room = height() - padTop - padBottom;
    if (g != 0x30 && g != 0x50) return padTop + Math.max(0, (room - c.measuredHeight) / 2) + lp.topMargin - lp.bottomMargin;
    return g == 0x30 ? padTop + lp.topMargin : height() - padBottom - c.measuredHeight - lp.bottomMargin;
  }
  private int height() { return b - t; }
  private int leading, trailing;
  /** What a content inset already keeps free on each side: margins count from the bar's edge, not on top of it. */
  private final int[] spare = new int[2];
  private int gap(int side, int margin) {
    int own = margin - spare[side];
    spare[side] = Math.max(0, -own);
    return Math.max(0, own);
  }
  private void put(Widget c, boolean lead) {
    if (c == null || c.parent != this || c.visibility == GONE) return;
    Lp.Margin lp = (Lp.Margin) c.lp;
    int y = y(c, lp instanceof Lp.Bar bar && (bar.gravity & 0x70) != 0 ? bar.gravity : system(c) && c != menuView && c != logoView ? 16 : gravity);
    int x;
    if (lead) { x = leading + gap(0, lp.leftMargin); leading = x + c.measuredWidth + lp.rightMargin; }
    else { x = trailing - gap(1, lp.rightMargin) - c.measuredWidth; trailing = x - lp.leftMargin; }
    c.vLayoutTo(x, y, x + c.measuredWidth, y + c.measuredHeight);
  }
  private int widest(Text... lines) {
    int w = 0;
    for (Text line : lines) if (line != null && line.parent == this && line.visibility != GONE) w = Math.max(w, line.measuredWidth);
    return w;
  }
  @Override void onLayout(boolean changed, int l, int t, int r, int b) {
    boolean rtl = rtl();
    spare[0] = spare[1] = 0;
    leading = padLeft;
    trailing = r - l - padRight;
    put(navView, !rtl);
    put(collapseView, !rtl);
    put(menuView, rtl);
    int insetL = getCurrentContentInsetLeft(), insetR = getCurrentContentInsetRight();
    spare[0] = Math.max(0, insetL - leading);
    spare[1] = Math.max(0, insetR - (r - l - padRight - trailing));
    leading = Math.max(leading, insetL);
    trailing = Math.min(trailing, r - l - padRight - insetR);
    if (expanded != null) put((Widget) expanded.view, !rtl);
    put(logoView, !rtl);
    List<Widget> middle = new ArrayList<>();
    for (Widget c : widgets()) if (!system(c) && c.visibility != GONE) {
      int g = Gravity.absolute(c.lp instanceof Lp.Bar bar ? bar.gravity : 0x800003, rtl) & 7;
      if (g == 5) put(c, false); else if (g == 1) middle.add(c); else put(c, !rtl || g == 3);
    }
    int height = 0;
    for (Text line : new Text[]{titleView, subtitleView}) if (line != null && line.parent == this && line.visibility != GONE) height += line.measuredHeight;
    if (height > 0) {
      int g = gravity & 0x70, y = g == 0x30 ? padTop + titleTop : g == 0x50 ? b - t - padBottom - titleBottom - height
          : Math.max(padTop + titleTop, padTop + (b - t - padTop - padBottom - height) / 2);
      int widest = 0, before = widest(titleView, subtitleView) == 0 ? 0 : gap(rtl ? 1 : 0, titleStart);
      if (rtl) trailing -= before; else leading += before;
      for (Text line : new Text[]{titleView, subtitleView}) if (line != null && line.parent == this && line.visibility != GONE) {
        int x = rtl ? trailing - line.measuredWidth : leading;
        line.vLayoutTo(x, y, x + line.measuredWidth, y + line.measuredHeight);
        y += line.measuredHeight;
        widest = Math.max(widest, line.measuredWidth);
      }
      if (rtl) trailing -= widest + titleEnd; else leading += widest + titleEnd;
    }
    int all = 0;
    for (Widget c : middle) all += c.measuredWidth + ((Lp.Margin) c.lp).leftMargin + ((Lp.Margin) c.lp).rightMargin;
    int x = Math.max(leading, Math.min((r - l - all) / 2, trailing - all));
    for (Widget c : middle) { leading = x; put(c, true); x = leading; }
  }
  @Override Object getAccessibilityClassName() { return "android.widget.Toolbar"; }

  /** android.widget.ActionMenuView: the items with room as buttons, the rest behind a dots button. */
  static final class Actions extends Box.Linear {
    private Obj menu, overflowIcon;
    Object itemClick;
    java.util.function.Consumer<Menus.Item> expands = i -> {};
    private int popupTheme;
    private boolean stale;
    private Image dots;
    private Popups.Rows open;
    private final List<Menus.Item> hidden = new ArrayList<>();
    Actions(Vm vm, Obj peer) { super(vm, peer); }
    @Override void styled(Attrs a) { super.styled(a); setBaselineAligned(false); }
    @Override Lp.Linear make() { return Lp.make(vm, "Landroid/widget/ActionMenuView$LayoutParams;", Lp.Linear.class); }
    @Override Lp generateDefaultLayoutParams() { Lp.Linear lp = make(); lp.width = lp.height = Lp.WRAP; lp.gravity = 16; return lp; }
    Obj getMenu() {
      if (menu == null) {
        menu = Menus.make(vm, (Obj) context, item -> itemClick != null && (int) vm.call(itemClick, "onMenuItemClick", "(Landroid/view/MenuItem;)Z", item) != 0);
        ((Menus) menu.data).changed = this::changed;
      }
      return menu;
    }
    private void changed() {
      if (stale) return;
      stale = true;
      vm.framework.loopers.postMain(() -> { if (stale) rebuild(); });
      vRequestLayout();
    }
    void setOnMenuItemClickListener(Object l) { itemClick = l; }
    void setPopupTheme(int v) { popupTheme = v; }
    int getPopupTheme() { return popupTheme; }
    void setOverflowIcon(Obj d) { overflowIcon = d; if (dots != null) dots.setImageDrawable(d); }
    Obj getOverflowIcon() { return dots != null ? dots.getDrawable() : overflowIcon; }
    void dismissPopupMenus() { hideOverflowMenu(); }

    // Its buttons are there as soon as somebody looks for them.
    @Override View find(int id) { if (stale) rebuild(); return super.find(id); }
    @Override int getChildCount() { if (stale) rebuild(); return super.getChildCount(); }
    @Override View getChildAt(int i) { if (stale) rebuild(); return super.getChildAt(i); }
    @Override void onMeasure(int ws, int hs) { if (stale) rebuild(); super.onMeasure(ws, hs); }

    void rebuild() {
      stale = false;
      removeAllViews();
      hidden.clear();
      if (menu == null) return;
      Menus m = (Menus) menu.data;
      for (Menus.Item i : m.items) if (i.view != null && i.expanded) { expands.accept(i); }
      List<Menus.Item> shown = fit(m);
      for (Menus.Item i : m.items) if (i.visible && !shown.contains(i)) hidden.add(i);
      for (Menus.Item i : shown) { Widget b = i.button; i.button = null; addView(b); }
      if (!hidden.isEmpty()) {
        dots = Views.make(vm, "Landroid/widget/ImageButton;", (Obj) context, A.actionOverflowButtonStyle, 0, Image.class);
        if (overflowIcon != null) dots.setImageDrawable(overflowIcon);
        dots.setContentDescription("More options");
        dots.setOnClickListener(Guest.callback("Landroid/view/View$OnClickListener;", (n, a) -> { showOverflowMenu(); return null; }));
        addView(dots);
      } else dots = null;
      vRequestLayout();
    }
    /** The items that get a button: those that must, then those that may while there is room for them. */
    private List<Menus.Item> fit(Menus m) {
      int room = m.items.stream().anyMatch(i -> i.expanded) ? 0 : most(), width = vm.framework.width / 2, first = 0, must = 0, may = 0;
      boolean more = false;
      for (Menus.Item i : m.items) if (i.visible) { if ((i.show & 2) != 0) must++; else if ((i.show & 1) != 0) may++; else more = true; }
      if (more || must + may > room) room--; // a place for the dots
      room -= must;
      width -= 80;
      Set<Integer> groups = new HashSet<>();
      List<Menus.Item> shown = new ArrayList<>();
      for (Menus.Item i : m.items) if (i.visible && (i.show & 3) != 0) {
        boolean always = (i.show & 2) != 0, known = groups.contains(i.group);
        if (!always && (room <= 0 && !known || width <= 0)) { if (known) room += demote(shown, groups, i.group); continue; }
        i.button = button(i);
        i.button.measure(0, 0);
        width -= i.button.measuredWidth;
        if (first == 0) first = i.button.measuredWidth;
        if (always || width + first > 0) {
          shown.add(i);
          if (i.group != 0) groups.add(i.group);
          if (!always) room--;
        } else {
          i.button = null;
          if (known) room += demote(shown, groups, i.group);
        }
      }
      return shown;
    }
    /** A group stays together: when one of it does not fit, none that only asked keeps a button. */
    private static int demote(List<Menus.Item> shown, Set<Integer> groups, int group) {
      groups.remove(group);
      int before = shown.size();
      shown.removeIf(i -> i.group == group && (i.show & 2) == 0);
      return before - shown.size();
    }
    /** How many buttons a screen of this size has room for, with the dots. */
    private int most() {
      Resources.Units u = Resources.units();
      int w = Math.round(vm.framework.width / u.dp()), h = Math.round(vm.framework.height / u.dp());
      return Math.min(w, h) > 600 || w > 960 && h > 720 || w > 720 && h > 960 ? 5 : w >= 500 || w > 640 && h > 480 || w > 480 && h > 640 ? 4 : w >= 360 ? 3 : 2;
    }
    private Widget button(Menus.Item i) {
      View own = i.getActionView();
      if (own instanceof Widget w && (i.show & 8) == 0) {
        if (w.parent instanceof Group g) g.removeView(w);
        return w;
      }
      Text b = Views.make(vm, "Landroid/widget/TextView;", (Obj) context, A.actionButtonStyle, 0, Text.class);
      b.id = i.id;
      b.setGravity(17);
      b.setClickable(true);
      b.setFocusable(true);
      b.setMinWidth(96);
      b.setMinHeight(96);
      b.setEnabled(i.enabled);
      Attrs look = new Attrs(vm, (Obj) context, null, 0, 0);
      int style = look.res(A.actionMenuTextAppearance, 0);
      if (style != 0) b.setTextAppearance(style);
      if (look.has(A.actionMenuTextColor)) b.setTextColor(look.colors(A.actionMenuTextColor));
      boolean text = i.icon == null || (i.show & 4) != 0 && vm.framework.width / 2 >= 480;
      // The platform's menu item layout sets its own padding over the style's.
      b.setPadding(16, 8, 16, 8);
      if (text) b.setText(i.getTitleCondensed());
      if (i.icon != null) {
        // A TextView with an icon and no text keeps it in the middle of its 48 dp.
        int w = Math.min(64, Math.max(1, Drawing.intrinsic(vm, i.icon, true)));
        Drawing.bounds(vm, i.icon, 0, 0, w, w);
        b.setCompoundDrawables(i.icon, null, null, null);
        if (!text) b.setPadding((96 - w) / 2, 0, (96 - w) / 2, 0);
        b.setContentDescription(i.description != null ? i.description : i.title);
      }
      b.setTooltipText(i.tooltip != null ? i.tooltip : text ? null : i.title);
      b.setOnClickListener(Guest.callback("Landroid/view/View$OnClickListener;", (n, a) -> {
        if ((i.show & 8) != 0 && i.getActionView() != null) i.expandActionView(); else ((Menus) menu.data).pick(i, b);
        return null;
      }));
      return b;
    }
    boolean showOverflowMenu() {
      if (stale) rebuild();
      if (dots == null || isOverflowMenuShowing()) return false;
      Menus part = (Menus) Menus.make(vm, Guest.themed(vm, (Obj) context, popupTheme), x -> false).data;
      part.items.addAll(hidden);
      part.chosen = ((Menus) menu.data).chosen;
      open = Menus.show(vm, part.context, part, dots, 0x800005, A.actionOverflowMenuStyle, () -> open = null);
      return true;
    }
    boolean hideOverflowMenu() { if (open == null) return false; Popups.Rows o = open; open = null; o.dismiss(); return true; }
    boolean isOverflowMenuShowing() { return open != null; }
    boolean perform(int id) { return menu != null && ((Menus) menu.data).performIdentifierAction(id, 0); }
  }

  /** android.app.ActionBar of an activity or dialog whose theme has one. */
  static final class Platform implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    PhoneWindow window;
    Box.Frame container;
    Bars bar;
    int size;
    private int options = 2 | 8;
    private Obj context, homeIcon;
    private View custom;
    private boolean made;
    private final List<Object> visibility = new ArrayList<>();
    Platform(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }

    static Platform make(PhoneWindow w) {
      Vm vm = w.vm;
      Obj peer = vm.allocate("Landroid/app/ActionBar;");
      Platform p = new Platform(vm, peer);
      peer.data = p;
      p.window = w;
      Attrs base = new Attrs(vm, w.context, null, 0, 0);
      p.context = Guest.themed(vm, w.context, base.res(A.actionBarTheme, 0));
      Attrs a = Attrs.style(vm, p.context, base.res(A.actionBarStyle, 0));
      p.container = Views.make(vm, Framework.FRAME, p.context, Box.Frame.class);
      p.container.id = 0x01020000;
      p.bar = Views.make(vm, "Landroid/widget/Toolbar;", p.context, Bars.class);
      p.bar.id = vm.resources.identifier("action_bar", "id", "android");
      p.bar.titleStyle = a.res(A.titleTextStyle, p.bar.titleStyle);
      p.bar.subtitleStyle = a.res(A.subtitleTextStyle, p.bar.subtitleStyle);
      p.bar.insetStart = a.px(A.contentInsetStart, 32);
      p.bar.insetEnd = a.px(A.contentInsetEnd, 0);
      int size = base.px(A.actionBarSize, 112), height = a.size(A.height, size);
      p.size = height > 0 ? height : size;
      p.bar.setMinimumHeight(height > 0 ? height : size);
      p.container.addView(p.bar, -1, Views.frame(vm, Lp.MATCH, height > 0 ? height : size));
      Obj back = a.drawable(A.background);
      if (back != null) p.container.setBackground(back);
      p.container.setElevation(a.px(A.elevation, 0));
      p.options = a.i(A.displayOptions, 8);
      p.icon = a.drawable(A.icon);
      p.logo = a.drawable(A.logo);
      p.wire();
      p.bar.navDescription = vm.call(p.context, "getText", "(I)Ljava/lang/CharSequence;", vm.resources.identifier("action_bar_up_description", "string", "android"));
      p.title(w.title);
      p.apply();
      return p;
    }
    /** The app's own Toolbar takes the place of the action bar. */
    static Platform over(PhoneWindow w, Bars bar) {
      Obj peer = w.vm.allocate("Landroid/app/ActionBar;");
      Platform p = new Platform(w.vm, peer);
      peer.data = p;
      p.window = w;
      p.context = (Obj) bar.context;
      p.bar = bar;
      p.container = null;
      p.title = bar.title != null ? bar.title : w.title;
      p.wire();
      return p;
    }
    private void wire() {
      PhoneWindow w = window;
      bar.itemClick = Guest.callback("Landroid/widget/Toolbar$OnMenuItemClickListener;", (n, x) -> w.callback == null ? 0 : vm.call(w.callback, "onMenuItemSelected", "(ILandroid/view/MenuItem;)Z", 0, x[0]));
      bar.navClick = Guest.callback("Landroid/view/View$OnClickListener;", (n, x) -> {
        if ((options & 4) == 0) return null;
        Menus home = (Menus) Menus.make(vm, context, i -> false).data;
        Menus.Item item = home.add(0, 0x0102002c, 0, bar.title);
        if (w.callback != null) vm.call(w.callback, "onMenuItemSelected", "(ILandroid/view/MenuItem;)Z", 0, item.peer());
        return null;
      });
    }
    private Object string(int id) { return vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id); }
    private Object title = "", subtitle;
    void title(Object v) { if (!own) { title = v; apply(); } }
    private boolean own;
    private void apply() {
      bar.setTitle((options & 8) != 0 ? title : null);
      bar.setSubtitle((options & 8) != 0 ? subtitle : null);
      if (home != (options & 4)) up();
      Obj art = (options & 2) == 0 ? null : (options & 1) != 0 && logo != null ? logo : icon;
      if (art != picture) bar.setLogo(picture = art);
      if (custom != null) {
        boolean show = (options & 16) != 0;
        if (show && custom.parent == null) bar.addView(custom); else if (!show && custom.parent == bar) bar.removeView(custom);
      }
    }
    // Only a change of the option or of its picture touches the bar's button: an app may have put its own there.
    private int home;
    private Obj icon, logo, picture;
    private void up() {
      home = options & 4;
      bar.setNavigationIcon(home == 0 ? null : homeIcon != null ? homeIcon : new Attrs(vm, context, null, 0, 0).drawable(A.homeAsUpIndicator));
    }
    void invalidate() {
      if (window.callback == null) return;
      Obj menu = bar.getMenu();
      Menus m = (Menus) menu.data;
      m.items.clear();
      if ((int) vm.call(window.callback, "onCreatePanelMenu", "(ILandroid/view/Menu;)Z", 0, menu) == 0
          || (int) vm.call(window.callback, "onPreparePanel", "(ILandroid/view/View;Landroid/view/Menu;)Z", 0, null, menu) == 0) m.items.clear();
      made = true;
      m.changed.run();
    }
    void firstMenu() { if (!made) invalidate(); }
    boolean showOverflow() { firstMenu(); if (window.callback != null) vm.call(window.callback, "onPreparePanel", "(ILandroid/view/View;Landroid/view/Menu;)Z", 0, null, bar.getMenu()); return bar.showOverflowMenu(); }
    boolean hideOverflow() { return bar.hideOverflowMenu(); }
    boolean toggleOverflow() { return bar.isOverflowMenuShowing() ? hideOverflow() : showOverflow(); }
    /** The menu as a keyboard with letters sees it. */
    Menus shortcuts() { firstMenu(); Menus m = (Menus) bar.getMenu().data; m.setQwertyMode(true); return m; }
    boolean shortcut(int code, Keys e, int flags) { return shortcuts().performShortcut(code, e, flags); }
    boolean perform(int id) { firstMenu(); return bar.menuView != null && bar.menuView.perform(id); }

    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setTitle(Object v) { own = true; title = v; apply(); }
    void setTitle(int id) { setTitle(string(id)); }
    Object getTitle() { return title; }
    void setWindowTitle(Object v) { title(v); }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setSubtitle(Object v) { subtitle = v; apply(); }
    void setSubtitle(int id) { setSubtitle(string(id)); }
    Object getSubtitle() { return subtitle; }
    void setDisplayOptions(int v) { options = v; apply(); }
    void setDisplayOptions(int v, int mask) { options = options & ~mask | v & mask; apply(); }
    int getDisplayOptions() { return options; }
    void setDisplayHomeAsUpEnabled(boolean v) { setDisplayOptions(v ? 4 : 0, 4); }
    void setDisplayShowHomeEnabled(boolean v) { setDisplayOptions(v ? 2 : 0, 2); }
    void setDisplayShowTitleEnabled(boolean v) { setDisplayOptions(v ? 8 : 0, 8); }
    void setDisplayShowCustomEnabled(boolean v) { setDisplayOptions(v ? 16 : 0, 16); }
    void setDisplayUseLogoEnabled(boolean v) { setDisplayOptions(v ? 1 : 0, 1); }
    void setHomeButtonEnabled(boolean v) {} // an action bar that is a Toolbar ignores it on a phone too
    void setHomeAsUpIndicator(Obj d) { homeIcon = d; if ((options & 4) != 0) up(); }
    void setHomeAsUpIndicator(int id) { setHomeAsUpIndicator(Attrs.drawable(vm, Themes.of(vm, context), id)); }
    void setHomeActionContentDescription(int id) { bar.setNavigationContentDescription(id); }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") void setHomeActionContentDescription(Object v) { bar.setNavigationContentDescription(v); }
    // Shown when the display options ask for it, which Material themes do not.
    void setIcon(int id) { setIcon(id == 0 ? null : Attrs.drawable(vm, Themes.of(vm, context), id)); }
    void setIcon(Obj d) { icon = d; apply(); }
    void setLogo(int id) { setLogo(id == 0 ? null : Attrs.drawable(vm, Themes.of(vm, context), id)); }
    void setLogo(Obj d) { logo = d; apply(); }
    void setBackgroundDrawable(Obj d) { container.setBackground(d); }
    void setStackedBackgroundDrawable(Obj d) {}
    void setSplitBackgroundDrawable(Obj d) {}
    @Hosts.Sig("(Landroid/view/View;)") void setCustomView(View v) { setCustomView(v, null); }
    void setCustomView(View v, Lp lp) {
      if (custom != null && custom.parent == bar) bar.removeView(custom);
      custom = v;
      if (v instanceof Widget w && lp != null) w.setLayoutParams(bar.copy(lp));
      apply();
    }
    void setCustomView(int layout) { setCustomView((View) ((Layouts) Layouts.from(vm, context).data).inflate(layout, bar.peer, false).data); }
    View getCustomView() { return custom; }
    int getHeight() { return container.getHeight(); }
    float getElevation() { return container.getElevation(); }
    void setElevation(float v) { container.setElevation(v); }
    boolean isShowing() { return container.visibility == 0; }
    void show() { visible(true); }
    void hide() { visible(false); }
    private void visible(boolean v) {
      if (isShowing() == v) return;
      container.setVisibility(v ? 0 : 8);
      for (Object l : List.copyOf(visibility)) vm.call(l, "onMenuVisibilityChanged", "(Z)V", v ? 1 : 0);
    }
    void addOnMenuVisibilityListener(Object l) { visibility.add(l); }
    void removeOnMenuVisibilityListener(Object l) { visibility.remove(l); }
    Obj getThemedContext() { return context; }
    void setHideOnContentScrollEnabled(boolean v) { if (v) throw new UnsupportedOperationException("Landroid/app/ActionBar;.setHideOnContentScrollEnabled(Z)V"); }
    boolean isHideOnContentScrollEnabled() { return false; }
    int getHideOffset() { return 0; }
    int getNavigationMode() { return 0; }
    void setNavigationMode(int v) { if (v != 0) throw new UnsupportedOperationException("Landroid/app/ActionBar;.setNavigationMode(I)V"); }
    int getTabCount() { return 0; }
  }
}
