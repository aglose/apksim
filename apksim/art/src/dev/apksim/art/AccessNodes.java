package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.awt.Rectangle;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Accessibility nodes, as views and their AccessibilityNodeProviders describe what they show: AccessibilityNodeInfo
 * and its parts for the app, and for the control commands the nodes a provider makes up behind one view. A toolkit
 * that draws a whole screen in one view (Compose, Flutter, a chart) is readable only this way.
 */
final class AccessNodes {
  private static final String PACKAGE = "Landroid/view/accessibility/";
  static final String INFO = PACKAGE + "AccessibilityNodeInfo;", ACTION = PACKAGE + "AccessibilityNodeInfo$AccessibilityAction;";
  private static final String COLLECTION = PACKAGE + "AccessibilityNodeInfo$CollectionInfo;", ITEM = PACKAGE + "AccessibilityNodeInfo$CollectionItemInfo;";
  static final String RANGE = PACKAGE + "AccessibilityNodeInfo$RangeInfo;";
  private static final String EVENT = PACKAGE + "AccessibilityEvent;", RECORD = PACKAGE + "AccessibilityRecord;";
  static final String PROVIDER = PACKAGE + "AccessibilityNodeProvider;";
  private static final String VIEW = "Landroid/view/View;", RECT = "Landroid/graphics/Rect;";
  private static final int HOST = -1; // the id of a view itself in its provider

  static final int CLICK = 16, LONG_CLICK = 32, SCROLL_FORWARD = 4096, SCROLL_BACKWARD = 8192, SET_TEXT = 1 << 21;
  private static final Map<String, Integer> ACTIONS = new HashMap<>();
  static {
    String[] bits = {"FOCUS", "CLEAR_FOCUS", "SELECT", "CLEAR_SELECTION", "CLICK", "LONG_CLICK", "ACCESSIBILITY_FOCUS",
        "CLEAR_ACCESSIBILITY_FOCUS", "NEXT_AT_MOVEMENT_GRANULARITY", "PREVIOUS_AT_MOVEMENT_GRANULARITY", "NEXT_HTML_ELEMENT",
        "PREVIOUS_HTML_ELEMENT", "SCROLL_FORWARD", "SCROLL_BACKWARD", "COPY", "PASTE", "CUT", "SET_SELECTION", "EXPAND",
        "COLLAPSE", "DISMISS", "SET_TEXT"};
    for (int i = 0; i < bits.length; i++) ACTIONS.put(bits[i], 1 << i);
    // android.R.id values of the actions that have one.
    String[] ids = {"SHOW_ON_SCREEN=36", "SCROLL_TO_POSITION=37", "SCROLL_UP=38", "SCROLL_LEFT=39", "SCROLL_DOWN=3a", "SCROLL_RIGHT=3b",
        "CONTEXT_CLICK=3c", "SET_PROGRESS=3d", "MOVE_WINDOW=42", "SHOW_TOOLTIP=44", "HIDE_TOOLTIP=45", "PAGE_UP=46", "PAGE_DOWN=47",
        "PAGE_LEFT=48", "PAGE_RIGHT=49", "PRESS_AND_HOLD=4a", "IME_ENTER=54", "DRAG_START=55", "DRAG_DROP=56", "DRAG_CANCEL=57",
        "SHOW_TEXT_SUGGESTIONS=58", "SCROLL_IN_DIRECTION=5e", "SET_EXTENDED_SELECTION=5f"};
    for (String id : ids) ACTIONS.put(id.substring(0, id.indexOf('=')), 0x01020000 | Integer.parseInt(id.substring(id.indexOf('=') + 1), 16));
  }

  private AccessNodes() {}

  static boolean handles(String owner) {
    return owner.equals(INFO) || owner.equals(ACTION) || owner.equals(COLLECTION) || owner.equals(ITEM) || owner.equals(RANGE)
        || owner.equals(EVENT) || owner.equals(RECORD) || owner.equals(PROVIDER);
  }

  /** AccessibilityAction.ACTION_X and RangeInfo.INDETERMINATE, or MISSING. */
  static Object constant(Vm vm, FieldRef f) {
    if (f.owner().equals(ACTION) && f.name().startsWith("ACTION_")) {
      Integer id = ACTIONS.get(f.name().substring(7));
      return id == null ? Platform.MISSING : action(vm, id, null);
    }
    if (f.owner().equals(RANGE) && f.name().equals("INDETERMINATE")) return Beans.make(vm, RANGE);
    return Platform.MISSING;
  }

  static Obj action(Vm vm, int id, Object label) { return Beans.make(vm, ACTION, "id", id, "label", label); }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    return switch (owner) {
      case INFO -> info(vm, method, self, a);
      case ACTION -> switch (method) {
        case "<init>(ILjava/lang/CharSequence;)V" -> { Beans.set(self, "id", a[0]); Beans.set(self, "label", a[1]); yield null; }
        // A label only renames an action.
        case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && o.type.equals(ACTION) && id(o) == id(self) ? 1 : 0;
        case "hashCode()I" -> id(self);
        default -> Beans.call(vm, owner, method, self, a);
      };
      case PROVIDER -> switch (method) {
        case "<init>()V", "addExtraDataToAccessibilityNodeInfo(I" + INFO + "Ljava/lang/String;Landroid/os/Bundle;)V" -> null;
        case "createAccessibilityNodeInfo(I)" + INFO, "findFocus(I)" + INFO,
             "findAccessibilityNodeInfosByText(Ljava/lang/String;I)Ljava/util/List;" -> null;
        case "performAction(IILandroid/os/Bundle;)Z" -> 0;
        default -> Platform.MISSING;
      };
      default -> parts(vm, owner, method, self, a);
    };
  }

  private static Object parts(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (!method.startsWith("obtain(")) {
      if ((owner.equals(EVENT) || owner.equals(RECORD)) && self != null) {
        if (method.equals("recycle()V")) return null;
        if (method.equals("getText()Ljava/util/List;")) {
          synchronized (self) {
            if (self.fields == null) self.fields = new HashMap<>();
            return self.fields.computeIfAbsent("text", key -> new ArrayList<>());
          }
        }
        if (method.startsWith("setSource(" + VIEW)) {
          Beans.set(self, "source", a[0]);
          Beans.set(self, "sourceId", a.length > 1 ? a[1] : HOST);
          return null;
        }
        if (method.equals("getSource()" + INFO) || method.equals("getSource(I)" + INFO)) return UiAutomation.source(vm, self);
        if (method.equals("getRecordCount()I")) return 0;
      }
      return Beans.call(vm, owner, method, self, a);
    }
    if (a.length == 1 && a[0] instanceof Obj from) return Beans.copy(vm, from, owner);
    String[] names = switch (owner) {
      case COLLECTION -> new String[]{"rowCount", "columnCount", "hierarchical", "selectionMode"};
      case ITEM -> new String[]{"rowIndex", "rowSpan", "columnIndex", "columnSpan", "heading", "selected"};
      case RANGE -> new String[]{"type", "min", "max", "current"};
      case EVENT -> new String[]{"eventType"};
      default -> new String[0];
    };
    Obj made = vm.allocate(owner);
    for (int i = 0; i < a.length; i++) Beans.set(made, names[i], a[i]);
    return made;
  }

  private static Object info(Vm vm, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    boolean onView = method.startsWith("(" + VIEW, name.length());
    switch (name) {
      case "obtain" -> {
        if (a.length == 1 && a[0] instanceof Obj from && from.type.equals(INFO)) return Beans.copy(vm, from, INFO);
        Obj made = vm.allocate(INFO);
        if (onView) source(made, "source", a);
        return made;
      }
      case "<init>" -> {
        if (onView) source(self, "source", a);
        else if (a.length == 1) self.fields = Beans.copy(vm, (Obj) a[0], INFO).fields;
        return null;
      }
      case "recycle" -> { return null; } // Since API 33 a node is never pooled.
      case "setSource", "setParent", "setTraversalBefore", "setTraversalAfter", "setLabelFor", "setLabeledBy" -> {
        source(self, Character.toLowerCase(name.charAt(3)) + name.substring(4), a);
        return null;
      }
      case "addChild" -> { children(self).add(a.length > 1 ? a[1] : a[0]); return null; }
      case "removeChild" -> { return children(self).remove(a.length > 1 ? a[1] : a[0]) ? 1 : 0; }
      case "getChildCount" -> { return children(self).size(); }
      case "addAction" -> {
        Obj action = a[0] instanceof Obj o ? o : null;
        if (action != null) {
          actions(self).removeIf(x -> id((Obj) x) == id(action));
          actions(self).add(action);
        } else for (int bit = 1; bit <= SET_TEXT; bit <<= 1) if (((int) a[0] & bit) != 0 && !has(self, bit)) actions(self).add(action(vm, bit, null));
        return null;
      }
      case "removeAction" -> {
        int mask = a[0] instanceof Obj o ? id(o) : (int) a[0];
        boolean exact = a[0] instanceof Obj;
        boolean removed = actions(self).removeIf(x -> exact ? id((Obj) x) == mask : id((Obj) x) <= SET_TEXT && (id((Obj) x) & mask) != 0);
        return exact ? removed ? 1 : 0 : null;
      }
      case "getActionList" -> { return new ArrayList<>(actions(self)); }
      case "getActions" -> {
        int mask = 0;
        for (Object x : actions(self)) if (id((Obj) x) <= SET_TEXT) mask |= id((Obj) x);
        return mask;
      }
      case "setBoundsInParent", "setBoundsInScreen", "setBoundsInWindow" -> { Beans.set(self, name.substring(3), rect(vm, (Obj) a[0])); return null; }
      case "getBoundsInParent", "getBoundsInScreen", "getBoundsInWindow" -> {
        Rectangle r = (Rectangle) Beans.value(self, name.substring(3), RECT);
        if (r == null) r = new Rectangle();
        vm.call(a[0], "set", "(IIII)V", r.x, r.y, r.x + r.width, r.y + r.height);
        return null;
      }
      case "getExtras" -> {
        Object extras = Beans.value(self, "extras", "Landroid/os/Bundle;");
        if (extras == null) Beans.set(self, "extras", extras = vm.construct("Landroid/os/Bundle;"));
        return extras;
      }
      case "setTextSelection" -> { Beans.set(self, "textSelectionStart", a[0]); Beans.set(self, "textSelectionEnd", a[1]); return null; }
      case "setChecked" -> {
        // The older overload is a boolean. The newer one also has "partially", and isChecked means fully checked.
        Beans.set(self, "checked", a[0]);
        return null;
      }
      case "isChecked" -> { return (int) Beans.value(self, "checked", "I") == 1 ? 1 : 0; }
      default -> { return Beans.call(vm, INFO, method, self, a); }
    }
  }

  private static void source(Obj self, String name, Object[] a) {
    Beans.set(self, name, a[0]);
    Beans.set(self, name + "Id", a.length > 1 ? a[1] : HOST);
  }

  @SuppressWarnings("unchecked")
  private static List<Object> list(Obj self, String name) {
    synchronized (self) {
      if (self.fields == null) self.fields = new HashMap<>();
      return (List<Object>) self.fields.computeIfAbsent(name, key -> new ArrayList<>());
    }
  }

  static List<Object> children(Obj self) { return list(self, "children"); }
  private static List<Object> actions(Obj self) { return list(self, "actionList"); }
  private static int id(Obj action) { return (int) Beans.value(action, "id", "I"); }
  private static boolean has(Obj info, int action) { return actions(info).stream().anyMatch(x -> id((Obj) x) == action); }

  private static Rectangle rect(Vm vm, Obj rect) {
    int[] edge = new int[4];
    String[] names = {"left", "top", "right", "bottom"};
    for (int i = 0; i < 4; i++) edge[i] = (int) vm.get(new FieldRef(RECT, "I", names[i]), rect);
    return new Rectangle(edge[0], edge[1], edge[2] - edge[0], edge[3] - edge[1]);
  }

  /** Scrolling past an edge can invert either axis. Keep the position of an exact edge contact. */
  static Rectangle screenBounds(Obj info) {
    Rectangle r = (Rectangle) Beans.value(info, "BoundsInScreen", RECT);
    return r == null || r.width < 0 || r.height < 0 ? new Rectangle() : r;
  }

  static boolean offscreen(Vm vm, Obj info) {
    Object extras = Beans.value(info, "extras", "Landroid/os/Bundle;");
    return extras != null && (int) vm.call(extras, "getBoolean", "(Ljava/lang/String;)Z", "AccessibilityNodeInfo.offscreen") != 0;
  }

  /** One node behind a view, as a screen reader would get it. Bounds are in screen pixels. */
  record Node(Obj view, Object provider, int id, Rectangle bounds, String text, String hint, String description, String type,
              String role, String resource, String state, boolean clickable, boolean enabled, boolean editable, boolean password, boolean scrollable,
              boolean selected, boolean checkable, boolean checked, boolean focused, boolean visible, boolean holds) {
    boolean perform(Vm vm, int action) { return perform(vm, action, null); }
    boolean perform(Vm vm, int action, Obj args) {
      return (int) vm.call(provider, "performAction", "(IILandroid/os/Bundle;)Z", id, action, args) != 0;
    }
    int x() { return bounds.x + bounds.width / 2; }
    int y() { return bounds.y + bounds.height / 2; }
  }

  /** The provider of a view: its own, or the one of the delegate the app gave it. */
  static Object provider(Vm vm, Obj view, Object delegate) {
    if (delegate != null && vm.hasMethod(delegate, "getAccessibilityNodeProvider", "(" + VIEW + ")" + PROVIDER)) {
      Object found = vm.call(delegate, "getAccessibilityNodeProvider", "(" + VIEW + ")" + PROVIDER, view);
      if (found != null) return found;
    }
    if (vm.hasMethod(view, "getAccessibilityNodeProvider", "()" + PROVIDER))
      return vm.call(view, "getAccessibilityNodeProvider", "()" + PROVIDER);
    return view.data instanceof Web web ? web.getAccessibilityNodeProvider() : null;
  }

  /** Every node of a view's provider in reading order, without the view's own. */
  static List<Node> read(Vm vm, Obj view, Object provider) {
    List<Node> nodes = new ArrayList<>();
    walk(vm, view, provider, HOST, nodes, new HashSet<>(), hostClip(view));
    return nodes;
  }

  // A provider reports screen coordinates even when a scroller clips its host. Compute the clip once
  // for the whole tree. Children may overflow a non-clipping parent, but explicit clips always apply.
  private static Rectangle hostClip(Obj view) {
    if (!(view.data instanceof Widget host)) return null;
    Win win = host.attachedWin();
    if (win == null) return null;
    Rectangle clip = new Rectangle(-win.x, -win.y, host.vm.framework.width, host.vm.framework.height);
    for (View v = host; v instanceof Widget w && !clip.isEmpty(); v = v.parent) {
      if (w != host && w instanceof Group g && g.clipChildren)
        clip = clip.intersection(w.global().createTransformedShape(new Rectangle(w.width, w.height)).getBounds());
      if (w.clipBounds != null) {
        Rectangle local = rect(w.vm, w.clipBounds);
        if (local.isEmpty()) return new Rectangle(); // rotating a line can give it a nonempty bounding box
        clip = clip.intersection(w.global().createTransformedShape(local).getBounds());
      }
    }
    clip.translate(win.x, win.y);
    return clip;
  }

  private static void walk(Vm vm, Obj view, Object provider, int id, List<Node> out, Set<Integer> seen, Rectangle clip) {
    if (!seen.add(id)) return;
    Obj info = (Obj) vm.call(provider, "createAccessibilityNodeInfo", "(I)" + INFO, id);
    if (info == null) return;
    if (id != HOST) out.add(node(vm, view, provider, id, info, clip));
    // A child that is a real view is among the views already.
    for (Object child : new ArrayList<>(children(info))) if (child instanceof Integer next) walk(vm, view, provider, next, out, seen, clip);
  }

  static Node node(Vm vm, Obj view, Object provider, int id, Obj info) {
    return node(vm, view, provider, id, info, id == HOST ? null : hostClip(view));
  }

  private static Node node(Vm vm, Obj view, Object provider, int id, Obj info, Rectangle clip) {
    Rectangle bounds = screenBounds(info);
    boolean visible = flag(info, "visibleToUser") && bounds.intersects(0, 0, vm.framework.width, vm.framework.height)
        && (clip == null || bounds.intersects(clip)) && !offscreen(vm, info);
    Object extras = Beans.value(info, "extras", "Landroid/os/Bundle;");
    Object role = extras == null ? null : vm.call(extras, "getCharSequence", "(Ljava/lang/String;)Ljava/lang/CharSequence;",
        "AccessibilityNodeInfo.roleDescription");
    String type = text(info, "className");
    type = type.substring(type.lastIndexOf('.') + 1);
    return new Node(view, provider, id, bounds, text(info, "text"), text(info, "hintText"),
        text(info, "contentDescription"), type, role != null ? Framework.text(role) : type, text(info, "viewIdResourceName"), text(info, "stateDescription"),
        flag(info, "clickable") || has(info, CLICK), flag(info, "enabled"), flag(info, "editable"), flag(info, "password"),
        flag(info, "scrollable") || has(info, SCROLL_FORWARD) || has(info, SCROLL_BACKWARD), flag(info, "selected"), flag(info, "checkable"),
        (int) Beans.value(info, "checked", "I") == 1, flag(info, "focused"), visible, has(info, LONG_CLICK));
  }

  private static String text(Obj info, String name) { return Framework.text(Beans.value(info, name, "Ljava/lang/CharSequence;")); }
  private static boolean flag(Obj info, String name) { return (int) Beans.value(info, name, "Z") != 0; }
}
