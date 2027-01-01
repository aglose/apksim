package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * State attached to a guest View, including the bounds shared by input, accessibility and screenshots.
 * Sizes are device pixels.
 */
class View {
  final Obj peer;
  Object context;
  final String role;
  final List<View> children = new ArrayList<>();
  View parent;
  boolean duplicateParentState;
  boolean nestedScrolling, scrollContainer, splitMotion = true;
  Obj autofillId;
  int autofill, scrollIndicators;
  boolean autoHandwriting = true;
  Object longClick;
  boolean longClickable;
  Object click, onTouch, onKey, onFocus, dragListener, tag;
  Map<Integer, Object> tags;
  int systemUi;
  int accessibility, layoutDirection;
  boolean fitsSystemWindows;
  boolean keyboardCluster, blocksFocus, selected, activated, pressed, focusInTouch;
  int minimumHeight, minimumWidth;
  int descendantFocusability = 0x20000, overScrollMode;
  boolean saveFromParent = true, pendingInsets;
  String transitionName;
  boolean horizontalBar, verticalBar, clipPadding = true, saveEnabled = true;
  Object hierarchyListener, insetsListener, insetsAnimation, accessibilityDelegate, paneTitle;
  boolean skipDraw;
  Obj pointerIcon, layoutParams, backgroundDrawable, foregroundDrawable;

  boolean focusable, enabled = true;
  int visibility, id = -1, gravity, sourceLayout;
  Map<String, String> xmlAttributes;
  float rotation;
  String description = "";
  int left, top, width, height;
  int padLeft, padRight, padTop, padBottom;
  int scrollX, scrollY;

  boolean layoutRequested = true;
  int measuredWidth, measuredHeight;

  View(Obj peer, String owner, Object context) {
    this.peer = peer;
    this.context = context;
    peer.data = this;
    role = owner.substring(owner.lastIndexOf('/') + 1, owner.length() - 1);
  }

  View tagged(Object wanted) {
    if (wanted == null) return null;
    if (wanted.equals(tag)) return this;
    for (View child : children) {
      View found = child.tagged(wanted);
      if (found != null) return found;
    }
    return null;
  }

  void tag(int key, Object value) {
    if (tags == null) tags = new HashMap<>();
    if (value == null) tags.remove(key);
    else tags.put(key, value);
  }

  View find(int wanted) {
    if (id == wanted && wanted != -1) return this;
    for (View child : children) {
      View found = child.find(wanted);
      if (found != null) return found;
    }
    return null;
  }

  List<Object> attachListeners;
  record LayoutListener(Vm vm, Object peer) {}
  List<LayoutListener> layoutListeners;
  boolean attached;
  Object tooltip;

  int x() { return left + width / 2; }
  int y() { return top + height / 2; }

  /** The center of the first node that matches. */
  static int[] match(List<AccessNodes.Node> nodes, String query) {
    int[] line = null, hint = null;
    for (AccessNodes.Node n : nodes) {
      if (!n.visible() || n.bounds().isEmpty()) continue;
      int[] at = {n.x(), n.y()};
      if (n.text().trim().equalsIgnoreCase(query) || n.description().trim().equalsIgnoreCase(query)) return at;
      if (line == null && (hasLine(n.text(), query) || hasLine(n.description(), query))) line = at;
      if (hint == null && n.hint().trim().equalsIgnoreCase(query)) hint = at;
    }
    return line != null ? line : hint;
  }

  private static boolean hasLine(String text, String query) {
    return text.indexOf('\n') >= 0 && text.lines().anyMatch(line -> line.trim().equalsIgnoreCase(query));
  }

  static void node(StringBuilder b, AccessNodes.Node n) {
    boolean scroll = n.scrollable();
    if (n.text().isEmpty() && n.description().isEmpty() && n.hint().isEmpty() && !n.clickable() && !scroll && (n.provider() == null || n.resource().isEmpty())) return;
    b.append('[').append(n.bounds().x).append(',').append(n.bounds().y).append(',')
        .append(n.bounds().x + n.bounds().width).append(',').append(n.bounds().y + n.bounds().height).append("] ");
    if (n.editable()) b.append(n.password() ? "password-field " : "field ");
    if (n.clickable()) b.append("clickable ");
    if (n.checkable()) b.append(n.checked() ? "checked " : "unchecked ");
    if (n.selected()) b.append("selected ");
    if (n.focused()) b.append("focused ");
    if (!n.enabled()) b.append("disabled ");
    if (!n.visible()) b.append("offscreen ");
    if (!n.password()) attr(b, "text", n.text());
    attr(b, "hint", n.hint());
    if (!n.password()) attr(b, "desc", n.description());
    attr(b, "state", n.state());
    attr(b, "role", n.role());
    attr(b, "id", n.resource());
    java.util.StringJoiner actions = new java.util.StringJoiner(",");
    if (n.enabled()) {
      if (n.clickable()) actions.add("click");
      if (n.holds()) actions.add("long-click");
      if (n.editable()) actions.add("set-text");
    }
    if (scroll) actions.add("scroll");
    attr(b, "actions", actions.toString());
    b.append("; ");
  }

  private static void attr(StringBuilder b, String key, String value) {
    if (value.isEmpty()) return;
    String escaped = value.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\r", "\\r");
    b.append(key).append("=\"").append(escaped).append("\" ");
  }
}
