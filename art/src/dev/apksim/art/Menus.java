package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;
import java.util.function.Predicate;

/** android.view.Menu with its items, submenus and context menus, the menu inflater, and the popup that lists items. */
final class Menus implements Hosts.Attached {
  static final String MENU = "Landroid/view/Menu;", SUB = "Landroid/view/SubMenu;", CONTEXT = "Landroid/view/ContextMenu;", ITEM = "Landroid/view/MenuItem;";
  private static final String CHARS = "Ljava/lang/CharSequence;";
  private static final int[] CATEGORY = {1, 4, 5, 3, 2, 0};
  final Vm vm;
  final Obj peer;
  Obj context, info;
  final List<Item> items = new ArrayList<>();
  /** Gets each item that is picked and whose own listener let it through. */
  Predicate<Obj> chosen = item -> false;
  Runnable changed = () -> {};
  boolean icons;
  Item from; // the item that opens this submenu
  Object header;
  Obj headerIcon;
  View headerView;
  Menus(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  static Obj make(Vm vm, Obj context, Predicate<Obj> chosen) { return make(vm, MENU, context, chosen); }
  private static Obj make(Vm vm, String type, Obj context, Predicate<Obj> chosen) {
    Obj peer = vm.allocate(type);
    Menus m = new Menus(vm, peer);
    peer.data = m;
    m.context = context;
    m.chosen = chosen;
    return peer;
  }
  private Object string(int id) { return id == 0 ? null : vm.call(context, "getText", "(I)" + CHARS, id); }

  Item add(int group, int id, int order, Object title) {
    int category = order >>> 16 & 15;
    if (category >= CATEGORY.length) throw new Vm.Thrown(new IllegalArgumentException("order does not contain a valid category."));
    Obj p = vm.allocate(ITEM);
    Item item = new Item(vm, p);
    p.data = item;
    item.menu = this;
    item.group = group;
    item.id = id;
    item.order = order;
    item.sort = CATEGORY[category] << 16 | order & 0xffff;
    item.title = title;
    int at = items.size();
    while (at > 0 && items.get(at - 1).sort > item.sort) at--;
    items.add(at, item);
    changed.run();
    return item;
  }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") Item add(Object title) { return add(0, 0, 0, title); }
  Item add(int title) { return add(0, 0, 0, string(title)); }
  Item add(int group, int id, int order, int title) { return add(group, id, order, string(title)); }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") Menus addSubMenu(Object title) { return addSubMenu(0, 0, 0, title); }
  Menus addSubMenu(int title) { return addSubMenu(0, 0, 0, string(title)); }
  Menus addSubMenu(int group, int id, int order, int title) { return addSubMenu(group, id, order, string(title)); }
  Menus addSubMenu(int group, int id, int order, Object title) {
    Item item = add(group, id, order, title);
    Menus sub = (Menus) make(vm, SUB, context, chosen).data;
    sub.from = item;
    sub.header = title;
    sub.changed = changed;
    item.sub = sub;
    return sub;
  }
  Item find(int id) {
    for (Item i : items) {
      if (i.id == id) return i;
      Item in = i.sub == null ? null : i.sub.find(id);
      if (in != null) return in;
    }
    return null;
  }
  Item findItem(int id) { return find(id); }
  Item getItem(int i) { return items.get(i); }
  Item getItem() { return from; }
  int size() { return items.size(); }
  void clear() { items.clear(); changed.run(); }
  void close() { if (open != null) { Popups.Rows r = open; open = null; r.dismiss(); } }
  Popups.Rows open;
  void removeItem(int id) { if (items.removeIf(i -> i.id == id)) changed.run(); }
  void removeGroup(int id) { if (items.removeIf(i -> i.group == id)) changed.run(); }
  boolean hasVisibleItems() { for (Item i : items) if (i.visible) return true; return false; }
  void setGroupCheckable(int group, boolean on, boolean exclusive) { for (Item i : items) if (i.group == group) { i.checkable = on; i.exclusive = exclusive; } changed.run(); }
  void setGroupVisible(int group, boolean v) { for (Item i : items) if (i.group == group) i.visible = v; changed.run(); }
  void setGroupEnabled(int group, boolean v) { for (Item i : items) if (i.group == group) i.enabled = v; changed.run(); }
  void setGroupDividerEnabled(boolean v) { dividers = v; }
  boolean dividers;
  void setQwertyMode(boolean v) { qwerty = v; }
  boolean performIdentifierAction(int id, int flags) { Item i = find(id); return i != null && pick(i, null); }
  boolean isShortcutKey(int code, Keys e) { return shortcut(code, e) != null; }
  boolean performShortcut(int code, Keys e, int flags) { Item i = shortcut(code, e); return i != null && pick(i, null); }
  /** The enabled item, here or in a menu below, whose letter (or digit, on a number pad) and held keys these are. */
  private Item shortcut(int code, Keys e) {
    int c = code >= 29 && code <= 54 ? 'a' + code - 29 : code >= 7 && code <= 16 ? '0' + code - 7 : 0;
    if (c == 0) return null;
    int held = e.getMetaState() & 0x1100f; // meta, control, function, symbol, alt and shift, whichever side
    for (Item i : items) {
      Item in = i.sub == null ? null : i.sub.shortcut(code, e, qwerty);
      if (in != null) return in;
      if (i.enabled && (qwerty ? i.letter == c && i.letterKeys == held : i.digit == c && i.digitKeys == held)) return i;
    }
    return null;
  }
  private Item shortcut(int code, Keys e, boolean letters) { qwerty = letters; return shortcut(code, e); }
  private boolean qwerty;
  Menus setHeaderTitle(int id) { header = string(id); return this; }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") Menus setHeaderTitle(Object v) { header = v; return this; }
  Menus setHeaderIcon(int id) { headerIcon = Attrs.drawable(vm, Themes.of(vm, context), id); return this; }
  Menus setHeaderIcon(Obj d) { headerIcon = d; return this; }
  Menus setHeaderView(View v) { headerView = v; return this; }
  void clearHeader() { header = null; headerIcon = null; headerView = null; }
  Menus setIcon(int id) { from.setIcon(id); return this; }
  Menus setIcon(Obj d) { from.setIcon(d); return this; }

  /** What a tap on an item does. The anchor places a submenu. */
  boolean pick(Item i, View anchor) { return pick(i, anchor, () -> {}); }
  boolean pick(Item i, View anchor, Runnable closed) {
    if (!i.enabled) { closed.run(); return false; }
    if (i.click != null && (int) vm.call(i.click, "onMenuItemClick", "(" + ITEM + ")Z", i.peer) != 0) {
      closed.run();
      return true;
    }
    if (i.provider != null) {
      if ((int) vm.call(i.provider, "onPerformDefaultAction", "()Z") != 0) {
        closed.run();
        return true;
      }
      if ((int) vm.call(i.provider, "hasSubMenu", "()Z") != 0) {
        if (i.sub == null) { i.sub = (Menus) make(vm, SUB, context, chosen).data; i.sub.from = i; i.sub.header = i.title; }
        vm.call(i.provider, "onPrepareSubMenu", "(" + SUB + ")V", i.sub.peer);
      }
    }
    if (i.sub != null) {
      chosen.test(i.peer);
      if (anchor != null && i.sub.hasVisibleItems()) show(vm, context, i.sub, anchor, 0x800003, 0, closed);
      else closed.run();
      return true;
    }
    closed.run();
    if (chosen.test(i.peer)) return true;
    if (i.intent != null) { vm.call(context, "startActivity", "(Landroid/content/Intent;)V", i.intent); return true; }
    return false;
  }

  static final class Item implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    Menus menu, sub;
    int id, group, order, sort, show, digit, letter;
    Object title, condensed, description, tooltip, click, expand, tintMode;
    Obj icon, provider, intent, info, tint;
    View view;
    Widget button; // made while a bar counts what fits
    boolean enabled = true, visible = true, checkable, exclusive, checked, expanded;
    Item(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    private Item changed() { menu.changed.run(); return this; }
    int getItemId() { return id; }
    int getGroupId() { return group; }
    int getOrder() { return order; }
    Object getTitle() { return title; }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") Item setTitle(Object v) { title = v; return changed(); }
    Item setTitle(int id) { title = menu.string(id); return changed(); }
    Object getTitleCondensed() { return condensed != null ? condensed : title; }
    Item setTitleCondensed(Object v) { condensed = v; return changed(); }
    Obj getIcon() { return icon; }
    Item setIcon(Obj d) { icon = d; return tinted(); }
    Item setIcon(int id) { icon = Attrs.drawable(vm, Themes.of(vm, menu.context), id); return tinted(); }
    private Item tinted() {
      if (icon != null && (tint != null || tintMode != null)) {
        icon = (Obj) vm.call(icon, "mutate", "()" + Drawables.BASE);
        if (tint != null) vm.call(icon, "setTintList", "(" + Colors.LIST + ")V", tint);
        if (tintMode != null) vm.call(icon, "setTintMode", "(Landroid/graphics/PorterDuff$Mode;)V", tintMode);
      }
      return changed();
    }
    Item setIconTintList(Obj v) { tint = v; return tinted(); }
    Obj getIconTintList() { return tint; }
    Item setIconTintMode(Object v) { tintMode = v; return tinted(); }
    Object getIconTintMode() { return tintMode; }
    boolean isEnabled() { return enabled; }
    Item setEnabled(boolean v) { enabled = v; return changed(); }
    boolean isVisible() { return visible; }
    Item setVisible(boolean v) { if (visible != v) { visible = v; changed(); } return this; }
    boolean isCheckable() { return checkable; }
    Item setCheckable(boolean v) { checkable = v; return changed(); }
    boolean isChecked() { return checked; }
    Item setChecked(boolean v) {
      if (exclusive && v) for (Item i : menu.items) if (i.group == group) i.checked = false;
      checked = v;
      return changed();
    }
    boolean hasSubMenu() { return sub != null; }
    Menus getSubMenu() { return sub; }
    Item setIntent(Obj v) { intent = v; return this; }
    Obj getIntent() { return intent; }
    Item setOnMenuItemClickListener(Object v) { click = v; return this; }
    Obj getMenuInfo() { return menu.info; }
    void setShowAsAction(int v) { show = v; changed(); }
    Item setShowAsActionFlags(int v) { setShowAsAction(v); return this; }
    @Hosts.Sig("(Landroid/view/View;)") Item setActionView(View v) { view = v; if (v instanceof Widget w && w.id == -1 && id > 0) w.id = id; return changed(); }
    Item setActionView(int layout) {
      Obj parent = Views.make(vm, Framework.FRAME, menu.context, Box.Frame.class).peer;
      return setActionView((View) ((Layouts) Layouts.from(vm, menu.context).data).inflate(layout, parent, false).data);
    }
    View getActionView() {
      if (view == null && provider != null) { Obj v = (Obj) vm.call(provider, "onCreateActionView", "(" + ITEM + ")Landroid/view/View;", peer); view = v == null ? null : (View) v.data; }
      return view;
    }
    Item setActionProvider(Obj v) { provider = v; view = null; return changed(); }
    Obj getActionProvider() { return provider; }
    boolean isActionViewExpanded() { return expanded; }
    boolean expandActionView() { return expand(true); }
    boolean collapseActionView() { return expand(false); }
    private boolean expand(boolean on) {
      if ((show & 8) == 0 || view == null || expanded == on) return false;
      if (expand != null && (int) vm.call(expand, on ? "onMenuItemActionExpand" : "onMenuItemActionCollapse", "(" + ITEM + ")Z", peer) == 0) return false;
      expanded = on;
      if (vm.isInstance(view.peer, "Landroid/view/CollapsibleActionView;")) vm.call(view.peer, on ? "onActionViewExpanded" : "onActionViewCollapsed", "()V");
      changed();
      return true;
    }
    Item setOnActionExpandListener(Object v) { expand = v; return this; }
    Item setContentDescription(Object v) { description = v; return changed(); }
    Object getContentDescription() { return description; }
    Item setTooltipText(Object v) { tooltip = v; return changed(); }
    Object getTooltipText() { return tooltip; }
    Item setNumericShortcut(char c) { digit = c; return this; }
    Item setNumericShortcut(char c, int mods) { digit = c; digitKeys = mods; return this; }
    char getNumericShortcut() { return (char) digit; }
    int getNumericModifiers() { return digitKeys; }
    private int digitKeys = 4096, letterKeys = 4096; // control
    Item setAlphabeticShortcut(char c) { letter = Character.toLowerCase(c); return this; }
    Item setAlphabeticShortcut(char c, int mods) { letterKeys = mods; return setAlphabeticShortcut(c); }
    char getAlphabeticShortcut() { return (char) letter; }
    int getAlphabeticModifiers() { return letterKeys; }
    Item setShortcut(char n, char a) { digit = n; return setAlphabeticShortcut(a); }
    Item setShortcut(char n, char a, int nm, int am) { return setShortcut(n, a); }
  }

  // ---- popup list ----

  /** The rows of a menu as a list popup. */
  static Popups.Rows show(Vm vm, Obj context, Menus menu, View anchor, int gravity, int attr, Runnable closed) {
    List<Item> shown = new ArrayList<>();
    for (Item i : menu.items) if (i.visible) shown.add(i);
    Obj adapter = vm.allocate("Landroid/widget/BaseAdapter;");
    boolean icons = menu.icons && shown.stream().anyMatch(i -> i.icon != null);
    adapter.data = new Lists.Base(vm, adapter) {
      int getCount() { return shown.size(); }
      Object getItem(int i) { return shown.get(i).peer; }
      long getItemId(int i) { return i; }
      @Override boolean areAllItemsEnabled() { return false; }
      @Override boolean isEnabled(int i) { return shown.get(i).enabled; }
      View getView(int i, View convert, View parent) { return row(vm, context, shown.get(i), icons); }
    };
    Obj peer = vm.allocate("Landroid/widget/ListPopupWindow;");
    Popups.Rows rows = new Popups.Rows(vm, peer);
    peer.data = rows;
    rows.init(context, null, attr == 0 ? A.popupMenuStyle : attr, 0);
    if (rows.getBackground() == null) rows.setBackgroundDrawable(Drawables.vmColor(vm, vm.framework.context.nightMode == 2 ? 0xff424242 : 0xffffffff));
    rows.setAdapter(adapter);
    rows.setAnchorView(anchor);
    rows.setModal(true);
    rows.setDropDownGravity(gravity);
    // An item is at least 196 dp wide, and a menu no wider than half the screen or 320 dp.
    rows.setWidth(Math.min(Math.max(vm.framework.width / 2, 640), Math.max(392, rows.widest())));
    boolean[] into = {false};
    rows.picked = (view, position, id) -> {
      Item i = shown.get(position);
      if (!i.enabled) return;
      into[0] = i.sub != null;
      rows.dismiss();
      menu.pick(i, anchor, into[0] ? closed : () -> {});
    };
    rows.setOnDismissListener(Guest.callback("Landroid/widget/PopupWindow$OnDismissListener;", (n, a) -> { menu.open = null; if (!into[0]) closed.run(); return null; }));
    menu.open = rows;
    rows.show();
    return rows;
  }
  private static Widget row(Vm vm, Obj context, Item item, boolean icons) {
    Box.Linear row = Views.make(vm, "Landroid/widget/LinearLayout;", context, Box.Linear.class);
    row.setGravity(16);
    row.setMinimumHeight(96);
    row.setPadding(32, 0, 32, 0);
    row.setEnabled(item.enabled);
    if (icons) {
      Image icon = Views.make(vm, "Landroid/widget/ImageView;", context, Image.class);
      if (item.icon != null) icon.setImageDrawable(item.icon);
      Lp.Linear lp = Views.linear(vm, 48, 48, 0);
      lp.rightMargin = 32;
      row.addView(icon, -1, lp);
    }
    Text title = Views.make(vm, "Landroid/widget/TextView;", context, Text.class);
    title.id = 0x01020016;
    Attrs theme = new Attrs(vm, context, null, 0, 0);
    int look = theme.res(A.textAppearanceLargePopupMenu, 0);
    if (look != 0) title.setTextAppearance(look);
    title.setSingleLine();
    title.setText(item.title);
    title.setEnabled(item.enabled);
    row.addView(title, -1, Views.linear(vm, 0, Lp.WRAP, 1));
    if (item.checkable) {
      Buttons.Compound box = Views.make(vm, item.exclusive ? "Landroid/widget/RadioButton;" : "Landroid/widget/CheckBox;", context, Buttons.Compound.class);
      box.setClickable(false);
      box.setFocusable(false);
      box.setChecked(item.checked);
      box.setEnabled(item.enabled);
      row.addView(box, -1, Views.linear(vm, Lp.WRAP, Lp.WRAP, 0));
    } else if (item.sub != null) {
      Text arrow = Views.make(vm, "Landroid/widget/TextView;", context, Text.class);
      arrow.setText("\u25b8");
      row.addView(arrow, -1, Views.linear(vm, Lp.WRAP, Lp.WRAP, 0));
    }
    return row;
  }

  // ---- context menus ----

  /** The menu a view and its ancestors add to for a long press. */
  static void fillContext(Widget w, Obj menu) {
    Obj info = (Obj) vm(w).call(w.peer, "getContextMenuInfo", "()Landroid/view/ContextMenu$ContextMenuInfo;");
    Menus m = menu.data instanceof Menus own ? own : null;
    if (m != null && info != null) m.info = info;
    if (w.has("onCreateContextMenu", "(" + CONTEXT + ")V")) w.up("onCreateContextMenu", "(" + CONTEXT + ")V", menu); else w.onCreateContextMenu(menu);
    if (w.contextMenu != null) vm(w).call(w.contextMenu, "onCreateContextMenu", "(" + CONTEXT + "Landroid/view/View;Landroid/view/ContextMenu$ContextMenuInfo;)V", menu, w.peer, m == null ? info : m.info);
    if (w.parent instanceof Widget p) p.createContextMenu(menu);
  }
  private static Vm vm(Widget w) { return w.vm; }
  static boolean context(Widget w) { return open(w, w, null); }
  /** A long press on a list's row. */
  static boolean context(Widget list, Widget row, int position, long id) {
    Obj info = list.vm.allocate("Landroid/widget/AdapterView$AdapterContextMenuInfo;");
    info.fields = new java.util.HashMap<>();
    info.fields.put("targetView", row.peer);
    info.fields.put("position", position);
    info.fields.put("id", id);
    return open(list, row, info);
  }
  private static boolean open(Widget from, Widget anchor, Obj info) {
    boolean any = false;
    for (View v = from; v instanceof Widget w; v = v.parent) any |= w.contextMenu != null || w.has("onCreateContextMenu", "(" + CONTEXT + ")V");
    Win win = from.attachedWin();
    if (!any || win == null || win.phone == null) return false;
    Vm vm = from.vm;
    Object callback = win.phone.callback;
    Obj peer = make(vm, CONTEXT, (Obj) from.context, item -> callback != null && (int) vm.call(callback, "onMenuItemSelected", "(I" + ITEM + ")Z", 6, item) != 0);
    Menus menu = (Menus) peer.data;
    menu.info = info;
    fillContext(from, peer);
    if (!menu.hasVisibleItems()) return false;
    show(vm, (Obj) from.context, menu, anchor, 0, 0, () -> { if (callback != null) vm.call(callback, "onPanelClosed", "(I" + MENU + ")V", 6, peer); });
    return true;
  }

  // ---- android.view.MenuInflater ----

  static final class Inflater implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private Obj context;
    Inflater(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static Obj make(Vm vm, Obj context) {
      Obj peer = vm.allocate("Landroid/view/MenuInflater;");
      Inflater i = new Inflater(vm, peer);
      peer.data = i;
      i.context = context;
      return peer;
    }
    void init(Obj context) { this.context = context; }
    void inflate(int id, Obj menu) {
      Layouts.Tag tag = Layouts.read(vm, id);
      if (!tag.name().equals("menu")) throw new Vm.Thrown(new RuntimeException("Expecting menu, got " + tag.name()));
      fill(tag, menu, null);
    }
    private void fill(Layouts.Tag tag, Obj menu, Attrs group) {
      for (Layouts.Tag t : tag.children()) {
        Attrs a = Attrs.tag(vm, context, t);
        if (t.name().equals("group")) {
          fill(t, menu, a);
          int kind = a.i(A.checkableBehavior, 0), id = a.res(A.id, 0);
          if (kind != 0) vm.call(menu, "setGroupCheckable", "(IZZ)V", id, 1, kind == 2 ? 1 : 0);
        } else if (t.name().equals("item")) item(t, a, menu, group);
        else throw new Vm.Thrown(new RuntimeException("Unexpected menu tag " + t.name()));
      }
    }
    private void item(Layouts.Tag t, Attrs a, Obj menu, Attrs g) {
      int id = a.res(A.id, 0), group = g == null ? 0 : g.res(A.id, 0);
      int category = a.i(A.menuCategory, g == null ? 0 : g.i(A.menuCategory, 0)), order = a.i(A.orderInCategory, g == null ? 0 : g.i(A.orderInCategory, 0));
      int place = category & 0xffff0000 | order & 0xffff;
      Object title = a.text(A.title);
      Obj item, sub = null;
      Layouts.Tag nested = t.children().stream().filter(c -> c.name().equals("menu")).findFirst().orElse(null);
      if (nested != null) {
        sub = (Obj) vm.call(menu, "addSubMenu", "(III" + CHARS + ")" + SUB, group, id, place, title);
        item = (Obj) vm.call(sub, "getItem", "()" + ITEM);
      } else item = (Obj) vm.call(menu, "add", "(III" + CHARS + ")" + ITEM, group, id, place, title);
      if (a.has(A.titleCondensed)) vm.call(item, "setTitleCondensed", "(" + CHARS + ")" + ITEM, a.text(A.titleCondensed));
      Obj tint = a.colors(A.iconTint);
      Object mode = Attrs.mode(vm, a.i(A.iconTintMode, -1));
      if (mode != null) vm.call(item, "setIconTintMode", "(Landroid/graphics/PorterDuff$Mode;)" + ITEM, mode);
      if (tint != null) vm.call(item, "setIconTintList", "(" + Colors.LIST + ")" + ITEM, tint);
      if (a.res(A.icon, 0) != 0) vm.call(item, "setIcon", "(I)" + ITEM, a.res(A.icon, 0));
      boolean checkable = a.b(A.checkable, g != null && g.i(A.checkableBehavior, 0) != 0);
      vm.call(item, "setCheckable", "(Z)" + ITEM, checkable ? 1 : 0);
      vm.call(item, "setChecked", "(Z)" + ITEM, a.b(A.checked, false) ? 1 : 0);
      vm.call(item, "setVisible", "(Z)" + ITEM, a.b(A.visible, g == null || g.b(A.visible, true)) ? 1 : 0);
      vm.call(item, "setEnabled", "(Z)" + ITEM, a.b(A.enabled, g == null || g.b(A.enabled, true)) ? 1 : 0);
      String letter = a.string(A.alphabeticShortcut), digit = a.string(A.numericShortcut);
      if (letter != null && !letter.isEmpty()) vm.call(item, "setAlphabeticShortcut", "(CI)" + ITEM, (int) letter.charAt(0), a.i(A.alphabeticModifiers, 4096));
      if (digit != null && !digit.isEmpty()) vm.call(item, "setNumericShortcut", "(CI)" + ITEM, (int) digit.charAt(0), a.i(A.numericModifiers, 4096));
      if (a.has(A.contentDescription)) vm.call(item, "setContentDescription", "(" + CHARS + ")" + ITEM, a.text(A.contentDescription));
      if (a.has(A.tooltipText)) vm.call(item, "setTooltipText", "(" + CHARS + ")" + ITEM, a.text(A.tooltipText));
      if (a.has(A.showAsAction)) vm.call(item, "setShowAsAction", "(I)V", a.i(A.showAsAction, 0));
      String type = a.string(A.actionViewClass), provider = a.string(A.actionProviderClass), click = a.string(A.onClick);
      if (type != null) vm.call(item, "setActionView", "(Landroid/view/View;)" + ITEM, vm.construct("L" + type.replace('.', '/') + ";", "(Landroid/content/Context;)V", context));
      else if (a.res(A.actionLayout, 0) != 0) vm.call(item, "setActionView", "(I)" + ITEM, a.res(A.actionLayout, 0));
      if (provider != null) vm.call(item, "setActionProvider", "(Landroid/view/ActionProvider;)" + ITEM, vm.construct("L" + provider.replace('.', '/') + ";", "(Landroid/content/Context;)V", context));
      if (click != null) vm.call(item, "setOnMenuItemClickListener", "(Landroid/view/MenuItem$OnMenuItemClickListener;)" + ITEM,
          Guest.callback("Landroid/view/MenuItem$OnMenuItemClickListener;", (name, args) -> vm.call(Listeners.owner(vm, context), click, "(" + ITEM + ")Z", args[0])));
      if (nested != null) fill(nested, sub, null);
    }
  }
}
