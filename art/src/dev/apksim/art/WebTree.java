package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.net.BrowserJson;
import dev.apksim.webview.BrowserProvider;
import dev.apksim.webview.Mac;
import java.awt.Rectangle;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Virtual descendants of an ART WebView. PageScripts.TREE runs only on demand, in the isolated world. */
final class WebTree implements Dynamic.Target {
  private static final int CLICKABLE = 1, FOCUSABLE = 2, FOCUSED = 4, CHECKABLE = 8, CHECKED = 16, DISABLED = 32,
      EDITABLE = 64, PASSWORD = 128, HEADING = 256, SELECTED = 512, UP = 1024, DOWN = 2048, LEFT = 4096, RIGHT = 8192,
      MULTILINE = 16384, EXPANDED = 32768, COLLAPSED = 65536, POPUP = 131072, INVALID = 262144;
  private static final int ACTION_SHOW_ON_SCREEN = 0x01020036, ACTION_SCROLL_UP = 0x01020038,
      ACTION_SCROLL_LEFT = 0x01020039, ACTION_SCROLL_DOWN = 0x0102003a, ACTION_SCROLL_RIGHT = 0x0102003b;
  private static final int ACTION_SET_SELECTION = 1 << 17, ACTION_EXPAND = 1 << 18, ACTION_COLLAPSE = 1 << 19;
  private static final long READ_NANOS = 5_000_000_000L, FRESH_NANOS = 100_000_000L;

  private final Web web;
  private final Vm vm;
  final Obj provider;
  private final Map<Integer, Map<?, ?>> nodes = new HashMap<>();
  private final Map<Integer, Integer> parents = new HashMap<>();
  private int first = 1, root, accessibilityFocus = -1;
  private String last = "";
  private boolean pending, changed = true, taught;
  private long generation, askedAt, gotAt, readAt;

  WebTree(Web web) {
    this.web = web;
    vm = web.vm;
    provider = vm.allocate(AccessNodes.PROVIDER);
    provider.data = this;
  }

  void reset() {
    for (int id : nodes.keySet()) first = Math.max(first, id + 1);
    generation++;
    root = 0;
    last = "";
    nodes.clear();
    parents.clear();
    accessibilityFocus = -1;
    taught = pending = false;
    changed = true;
    askedAt = gotAt = 0;
  }

  void changed() {
    changed = true;
    if (System.nanoTime() - readAt < READ_NANOS) refresh(web.pageHandle());
  }

  private void refresh(BrowserProvider.Page page) {
    if (page == null || pending) return;
    // A script that sets a field's value or a box's tick tells nobody, so an old answer is asked for again too.
    if (!changed && root != 0 && askedAt >= web.lastInputSentAt() && System.nanoTime() - gotAt < FRESH_NANOS) return;
    long doc = generation;
    pending = true;
    changed = false;
    askedAt = System.nanoTime();
    String script = taught ? "window.apksimTree?apksimTree():0" : Mac.TREE + "(" + first + ");apksimTree()";
    taught = true;
    page.evaluate("try{" + script + "}catch(e){'!'+e}", true, json -> vm.framework.loopers.postMain(() -> {
      if (generation != doc) return;
      pending = false;
      gotAt = System.nanoTime();
      String raw = BrowserJson.parseString(json);
      if (raw == null) {
        taught = false;
        changed = true;
        return;
      }
      if (raw.startsWith("!")) {
        System.err.println("[apksim] webview: tree error: " + raw.substring(1));
        taught = false;
        changed = true;
        return;
      }
      if (raw.equals(last)) return;
      Map<String, Object> tree = BrowserJson.parseObject(raw);
      if (!(tree.get("i") instanceof Number id)) {
        taught = false;
        changed = true;
        return;
      }
      last = raw;
      nodes.clear();
      parents.clear();
      root = id.intValue();
      add(tree, -1);
      web.sendAccessibilityEvent(2048);
    }));
  }

  private void add(Map<?, ?> node, int parent) {
    int id = number(node, "i");
    first = Math.max(first, id + 1);
    nodes.put(id, node);
    parents.put(id, parent);
    if (node.get("c") instanceof List<?> kids)
      for (Object child : kids) if (child instanceof Map<?, ?> kid) add(kid, id);
  }

  private static int number(Map<?, ?> n, String key) { return n.get(key) instanceof Number v ? v.intValue() : 0; }
  private static int within(int v, int from, int size) { return Math.max(from, Math.min(v, from + size)); }
  private static int flag(int f, int mask) { return (f & mask) != 0 ? 1 : 0; }

  @Override public boolean matches(String key) {
    return key.startsWith("createAccessibilityNodeInfo(") || key.startsWith("performAction(") || key.startsWith("findFocus(");
  }

  @Override public Object call(Vm vm, String key, Object[] a) {
    if (key.startsWith("findFocus(")) {
      int focus = (int) a[1];
      if (focus == 2) return accessibilityFocus == -1 ? null : create(accessibilityFocus);
      if (!web.focused) return null;
      for (var entry : nodes.entrySet()) {
        int id = entry.getKey();
        if (id != root && (number(entry.getValue(), "f") & FOCUSED) != 0) return info(id, entry.getValue());
      }
      return null;
    }
    int id = (int) a[1];
    if (key.startsWith("performAction(")) {
      if (id == -1) return vm.call(web.peer, "performAccessibilityAction", "(ILandroid/os/Bundle;)Z", a[2], a[3]);
      return act(id, (int) a[2], a[3]) ? 1 : 0;
    }
    return create(id);
  }

  private Obj create(int id) {
    if (id == -1) {
      readAt = System.nanoTime();
      refresh(web.pageHandle());
      Obj host = Nodes.create(web);
      if (root != 0) AccessNodes.children(host).add(root);
      return host;
    }
    Map<?, ?> n = nodes.get(id);
    return n == null ? null : info(id, n);
  }

  private Obj info(int id, Map<?, ?> n) {
    int f = number(n, "f");
    boolean enabled = (f & DISABLED) == 0;
    Obj i = Beans.make(vm, AccessNodes.INFO, "source", web.peer, "sourceId", id, "className", n.get("k"),
        "packageName", vm.framework.context.pkg, "importantForAccessibility", 1,
        "text", n.get("t"), "contentDescription", n.get("d"), "hintText", n.get("h"), "viewIdResourceName", n.get("n"),
        "clickable", flag(f, CLICKABLE), "focusable", flag(f, FOCUSABLE), "focused", web.focused ? flag(f, FOCUSED) : 0,
        "checkable", flag(f, CHECKABLE), "checked", flag(f, CHECKED), "enabled", enabled ? 1 : 0,
        "editable", flag(f, EDITABLE), "password", flag(f, PASSWORD), "heading", flag(f, HEADING),
        "selected", flag(f, SELECTED), "scrollable", flag(f, UP | DOWN | LEFT | RIGHT),
        "multiLine", flag(f, MULTILINE), "canOpenPopup", flag(f, POPUP), "contentInvalid", flag(f, INVALID),
        "visibleToUser", web.isShown() ? 1 : 0, "accessibilityFocused", id == accessibilityFocus ? 1 : 0);
    int parent = parents.getOrDefault(id, -1);
    Beans.set(i, "parent", web.peer);
    Beans.set(i, "parentId", parent);
    if (n.get("c") instanceof List<?> kids)
      for (Object child : kids) if (child instanceof Map<?, ?> kid) AccessNodes.children(i).add(number(kid, "i"));
    Object more = vm.call(i, "getExtras", "()Landroid/os/Bundle;");
    extra(more, "chromeRole", n.get("r"));
    extra(more, "roleDescription", n.get("w"));
    extra(more, "targetUrl", n.get("u"));
    int[] at = new int[2];
    web.getLocationOnScreen(at);
    int l = 0, t = 0, r = 0, bottom = 0;
    if (n.get("b") instanceof List<?> bounds && bounds.size() == 4) {
      l = pixel(bounds.get(0), web.width);
      t = pixel(bounds.get(1), web.height);
      r = Math.max(l, pixel(bounds.get(2), web.width));
      bottom = Math.max(t, pixel(bounds.get(3), web.height));
    }
    // Cut off at the edges of the views it is in too, as a view's own node is.
    Rectangle seen = web.shown();
    if (seen == null) seen = new Rectangle();
    else {
      int[] in = new int[2];
      web.getLocationInWindow(in);
      seen = new Rectangle(seen.x - in[0], seen.y - in[1], seen.width, seen.height);
    }
    l = within(l, seen.x, seen.width);
    r = within(r, seen.x, seen.width);
    t = within(t, seen.y, seen.height);
    bottom = within(bottom, seen.y, seen.height);
    Rectangle rect = new Rectangle(at[0] + l, at[1] + t, r - l, bottom - t);
    Beans.set(i, "BoundsInScreen", rect);
    if (rect.isEmpty()) vm.call(more, "putBoolean", "(Ljava/lang/String;Z)V", "AccessibilityNodeInfo.offscreen", 1);
    if ((f & EDITABLE) != 0) {
      Beans.set(i, "inputType", switch (String.valueOf(n.get("y"))) {
        case "password" -> 0xe1; case "email" -> 0xd1; case "url" -> 0x11;
        case "tel" -> 3; case "number" -> 2; default -> 0xa1;
      });
      if (n.get("s") instanceof Number sNum) {
        int len = n.get("t") instanceof String txt ? txt.length() : 0;
        int start = Math.min(Math.max(0, sNum.intValue()), len);
        int end = Math.min(Math.max(start, n.get("e") instanceof Number eNum ? eNum.intValue() : start), len);
        Beans.set(i, "textSelectionStart", start);
        Beans.set(i, "textSelectionEnd", end);
      }
      if (enabled) {
        action(i, AccessNodes.SET_TEXT);
        if (n.get("t") instanceof String txt && !txt.isEmpty()) action(i, ACTION_SET_SELECTION);
      }
    }
    if (n.get("v") instanceof List<?> range && range.size() >= 3
        && range.get(0) instanceof Number min && range.get(1) instanceof Number max && range.get(2) instanceof Number cur) {
      Beans.set(i, "rangeInfo", Beans.make(vm, AccessNodes.RANGE, "type", 1,
          "min", min.floatValue(), "max", max.floatValue(), "current", cur.floatValue()));
    }
    action(i, ACTION_SHOW_ON_SCREEN);
    action(i, id == accessibilityFocus ? 128 : 64);
    if ((f & CLICKABLE) != 0) action(i, 16);
    if ((f & FOCUSABLE) != 0) action(i, (f & FOCUSED) == 0 ? 1 : 2);
    if ((f & (DOWN | RIGHT)) != 0) action(i, 4096);
    if ((f & (UP | LEFT)) != 0) action(i, 8192);
    if ((f & UP) != 0) action(i, ACTION_SCROLL_UP);
    if ((f & DOWN) != 0) action(i, ACTION_SCROLL_DOWN);
    if ((f & LEFT) != 0) action(i, ACTION_SCROLL_LEFT);
    if ((f & RIGHT) != 0) action(i, ACTION_SCROLL_RIGHT);
    if ((f & COLLAPSED) != 0) action(i, ACTION_EXPAND);
    if ((f & EXPANDED) != 0) action(i, ACTION_COLLAPSE);
    return i;
  }

  private int pixel(Object v, int max) {
    if (!(v instanceof Number num)) return 0;
    return Math.max(0, Math.min(max, (int) Math.round(num.doubleValue() * web.density())));
  }

  private void action(Obj info, int id) {
    vm.call(info, "addAction", "(" + AccessNodes.ACTION + ")V", AccessNodes.action(vm, id, null));
  }
  private void extra(Object more, String name, Object value) {
    if (value != null) vm.call(more, "putCharSequence", "(Ljava/lang/String;Ljava/lang/CharSequence;)V",
        "AccessibilityNodeInfo." + name, value);
  }

  private boolean act(int id, int action, Object args) {
    Map<?, ?> n = nodes.get(id);
    if (n == null) return false;
    int f = number(n, "f");
    if (action == 64 || action == 128) {
      if ((action == 64) == (id == accessibilityFocus)) return false;
      accessibilityFocus = action == 64 ? id : -1;
      web.invalidate();
      return true;
    }
    String what = switch (action) {
      case 1 -> (f & FOCUSABLE) != 0 ? "focus" : null;
      case 2 -> (f & FOCUSED) != 0 ? "blur" : null;
      case 16 -> (f & (CLICKABLE | DISABLED)) == CLICKABLE ? "click" : null;
      case ACTION_EXPAND -> (f & (COLLAPSED | DISABLED)) == COLLAPSED ? "click" : null;
      case ACTION_COLLAPSE -> (f & (EXPANDED | DISABLED)) == EXPANDED ? "click" : null;
      case ACTION_SHOW_ON_SCREEN -> "show";
      case AccessNodes.SET_TEXT -> (f & (EDITABLE | DISABLED)) == EDITABLE ? "text" : null;
      case ACTION_SET_SELECTION -> (f & EDITABLE) != 0 ? "select" : null;
      case 4096, 8192, ACTION_SCROLL_UP, ACTION_SCROLL_DOWN, ACTION_SCROLL_LEFT, ACTION_SCROLL_RIGHT -> "scroll";
      default -> null;
    };
    if (what == null || web.pageHandle() == null) return false;
    String value = "null";
    if (what.equals("text")) {
      value = BrowserJson.quote(args == null ? "" : Framework.text(vm.call(args, "getCharSequence",
          "(Ljava/lang/String;)Ljava/lang/CharSequence;", "ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE")));
    } else if (what.equals("select")) {
      int end = n.get("t") instanceof String txt ? txt.length() : 0;
      int from = args == null ? end : (int) vm.call(args, "getInt", "(Ljava/lang/String;I)I", "ACTION_ARGUMENT_SELECTION_START_INT", end);
      int to = args == null ? end : (int) vm.call(args, "getInt", "(Ljava/lang/String;I)I", "ACTION_ARGUMENT_SELECTION_END_INT", from);
      value = "[" + from + "," + to + "]";
    } else if (what.equals("scroll")) {
      int way = action == ACTION_SCROLL_UP ? UP : action == ACTION_SCROLL_DOWN ? DOWN
          : action == ACTION_SCROLL_LEFT ? LEFT : action == ACTION_SCROLL_RIGHT ? RIGHT
          : action == 4096 ? (f & DOWN) != 0 ? DOWN : RIGHT
          : (f & UP) != 0 ? UP : LEFT;
      if ((f & way) == 0) return false;
      value = "[" + (way == RIGHT ? 1 : way == LEFT ? -1 : 0) + "," + (way == DOWN ? 1 : way == UP ? -1 : 0) + "]";
    }
    if (!what.equals("show") && !what.equals("scroll") && !what.equals("blur")) web.requestFocus();
    web.callPage("window.apksimAct?apksimAct(" + id + ",'" + what + "'," + value + "):''", true, what.equals("click"), ignored -> changed());
    changed();
    return true;
  }
}
