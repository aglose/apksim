package dev.apksim;

import android.graphics.Rect;
import android.os.Bundle;
import android.view.View;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityNodeProvider;
import java.util.ArrayList;
import java.util.List;
import java.util.function.BiConsumer;
import java.util.function.Consumer;
import java.util.function.Predicate;

/**
 * The screen as accessibility services see it: every view and every virtual node (Compose publishes its
 * semantics this way), with text, hint, state and actions. Framework API only, so it works on minified apps.
 */
public final class Nodes {
  private Nodes() {}

  /**
   * True when {@code id} has the shape of an Android resource id ({@code 0xPPTTEEEE} with a real package byte
   * {@code 0x01..0xfe} and a non-zero type byte). Skips {@link View#NO_ID} (-1), {@code 0} ({@code Resources.ID_NULL}),
   * {@link View#generateViewId()} ({@code 0x00000001..0x00ffffff}), dynamic view tags (package 0), small negative ids
   * (package {@code 0xff}) and type-0 values that {@code CppAssetManager2.FindEntry} logs as {@code Invalid ID 0x...}
   * on stderr, while allowing framework ({@code 0x01}), shared/split ({@code 0x02..0x7e}, {@code 0x80..0xfe}) and app
   * ({@code 0x7f}) resource ids.
   */
  public static boolean isResourceId(int id) {
    int pkg = id >>> 24;
    return pkg != 0 && pkg != 0xff && (id & 0x00ff0000) != 0;
  }

  /**
   * Screen bounds of {@code info} with any inverted clip collapsed to the empty rect {@code [0,0,0,0]}.
   * {@link View#mapRectFromViewToWindowCoords} clamps {@code left}/{@code top} up to 0 and
   * {@code right}/{@code bottom} down to each ancestor's size independently, so a child scrolled or laid out past an
   * ancestor's edge reports {@code left > right} or {@code top > bottom} (for example {@code [35,176,787,62]}).
   * Non-inverted empty rects (such as a 0x0 view at x,y) keep their position.
   */
  public static Rect boundsInScreen(AccessibilityNodeInfo info, Rect out) {
    info.getBoundsInScreen(out);
    return normalizeBounds(out);
  }

  /** Collapses an inverted rectangle ({@code left > right} or {@code top > bottom}) to {@code [0,0,0,0]}. */
  public static Rect normalizeBounds(Rect r) {
    if (r.left > r.right || r.top > r.bottom) r.setEmpty();
    return r;
  }

  /**
   * Whether {@code bounds} (already normalized via {@link #normalizeBounds}) has positive area intersecting
   * {@code [0, 0, displayW, displayH]} and, when {@code hostClip} is non-null (a virtual node's host view clipped to
   * its ancestors), intersects {@code hostClip}.
   */
  public static boolean isBoundsOnScreen(Rect bounds, int displayW, int displayH, Rect hostClip) {
    if (bounds.isEmpty()) return false;
    if (bounds.right <= 0 || bounds.bottom <= 0 || bounds.left >= displayW || bounds.top >= displayH) return false;
    if (hostClip != null && (hostClip.isEmpty() || !Rect.intersects(bounds, hostClip))) return false;
    return true;
  }

  /**
   * Screen-space clip rectangle imposed on a virtual node's {@code host} view by clipping ancestors (any ancestor
   * {@link android.view.ViewGroup} with {@link android.view.ViewGroup#getClipChildren()} true, or any view in the
   * chain with explicit {@link View#getClipBounds()}). Returns {@code null} when nothing in the chain clips, so
   * virtual content (such as Compose) drawn outside a {@code clipChildren=false} zero-height wrapper stays on screen.
   */
  static Rect hostClip(View host) {
    Rect clip = clipBoundsOnScreen(host);
    android.view.ViewParent parent = host.getParent();
    while (parent instanceof View v) {
      boolean clips = !(v instanceof android.view.ViewGroup g) || g.getClipChildren();
      Rect r = null;
      if (clips) {
        r = new Rect();
        v.getBoundsOnScreen(r, false);
      }
      Rect cb = clipBoundsOnScreen(v);
      if (cb != null) {
        if (r == null) r = cb;
        else if (!r.intersect(cb)) r.setEmpty();
      }
      if (r != null) {
        if (clip == null) clip = r;
        else if (!clip.intersect(r)) {
          clip.setEmpty();
          return clip;
        }
        if (clip.isEmpty()) return clip;
      }
      parent = v.getParent();
    }
    return clip;
  }

  private static Rect clipBoundsOnScreen(View v) {
    Rect cb = v.getClipBounds();
    if (cb == null || !v.isAttachedToWindow()) return null;
    if (cb.isEmpty()) return new Rect();
    android.graphics.RectF rf = new android.graphics.RectF(cb);
    v.mapRectFromViewToScreenCoords(rf, false);
    return new Rect(Math.round(rf.left), Math.round(rf.top), Math.round(rf.right), Math.round(rf.bottom));
  }

  private static final String TEST_TAG = "androidx.compose.ui.semantics.testTag";

  /** One node and how to act on it. */
  static final class Node {
    final View host;
    final int virtualId;  // AccessibilityNodeProvider.HOST_VIEW_ID for the view itself.
    final AccessibilityNodeInfo info;

    Node(View host, int virtualId, AccessibilityNodeInfo info) {
      this.host = host;
      this.virtualId = virtualId;
      this.info = info;
      if (Device.headset()) dev.apksim.xr.XrScene.toScreen(host.getRootView(), info);  // a panel in the room
    }

    /**
     * Whether the node has visible area on the screen. A WebView keeps scrolled-away elements visible to accessibility
     * and marks them offscreen separately; a View inside a {@code clipChildren=false} parent can stay
     * {@code isVisibleToUser} even after {@code mapRectFromViewToWindowCoords} clips its bounds empty/inverted, and a
     * virtual node (such as Compose inside a scrolled Android ScrollView) can report unclipped bounds wholly outside
     * the display or its clipping ancestors. On a device AccessibilityInteractionController rejects empty/off-display
     * nodes against the interactive region.
     */
    boolean onScreen() {
      return onScreen(boundsInScreen(info, new Rect()));
    }

    /** Same as {@link #onScreen()}, reusing already-normalized screen bounds {@code r}. */
    boolean onScreen(Rect r) {
      if (!info.isVisibleToUser() || info.getExtras().getBoolean("AccessibilityNodeInfo.offscreen")) return false;
      android.graphics.Point display = AccessibleWindows.displaySize(host);
      Rect clip = virtualId != AccessibilityNodeProvider.HOST_VIEW_ID && host.isAttachedToWindow()
          ? hostClip(host) : null;
      // The bounds are already where the panel is seen in the room: the clip has to be there too.
      if (clip != null && Device.headset()) dev.apksim.xr.XrScene.toScreen(host.getRootView(), clip);
      return isBoundsOnScreen(r, display.x, display.y, clip);
    }

    String text() {
      return info.getText() == null ? "" : info.getText().toString();
    }

    String hint() {
      CharSequence h = info.getHintText();
      return h == null ? "" : h.toString();
    }

    String description() {
      return info.getContentDescription() == null ? "" : info.getContentDescription().toString();
    }

    /**
     * A Compose node's testTag, which Compose hands out as extra data on request even with testTagsAsResourceId off
     * (then the node has no resource id); "" for a view or an untagged node.
     */
    String testTag() {
      if (virtualId == AccessibilityNodeProvider.HOST_VIEW_ID || !info.getAvailableExtraData().contains(TEST_TAG)) return "";
      host.getAccessibilityNodeProvider().addExtraDataToAccessibilityNodeInfo(virtualId, info, TEST_TAG, new Bundle());  // Compose answers nothing for null
      CharSequence t = info.getExtras().getCharSequence(TEST_TAG);
      return t == null ? "" : t.toString();
    }

    /** The role a screen reader says: the role description (Compose's Tab) if any, else the class's simple name. */
    String role() {
      CharSequence d = info.getExtras().getCharSequence("AccessibilityNodeInfo.roleDescription");
      if (d != null && d.length() > 0) return d.toString();
      String c = info.getClassName() == null ? "" : info.getClassName().toString();
      return c.substring(c.lastIndexOf('.') + 1);
    }

    /** What the node offers to do, of click, long-click, set-text and scroll (any direction), in its own order. */
    List<String> actions() {
      List<String> out = new ArrayList<>(4);
      for (AccessibilityNodeInfo.AccessibilityAction a : info.getActionList()) {
        int id = a.getId();
        String name = id == AccessibilityNodeInfo.ACTION_CLICK ? "click"
            : id == AccessibilityNodeInfo.ACTION_LONG_CLICK ? "long-click"
            : id == AccessibilityNodeInfo.ACTION_SET_TEXT ? "set-text"
            : id == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD || id == AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
                || id == android.R.id.accessibilityActionScrollUp || id == android.R.id.accessibilityActionScrollDown
                || id == android.R.id.accessibilityActionScrollLeft || id == android.R.id.accessibilityActionScrollRight ? "scroll"
            : null;
        if (name != null && !out.contains(name)) out.add(name);
      }
      return out;
    }

    /** The node's id in `ui tree`: v12 for a view's own node, c345 for a Compose node, v12:7 for another provider's. */
    String uiId() {
      if (virtualId == AccessibilityNodeProvider.HOST_VIEW_ID) return "v" + InspectTree.id(host);
      return ViewTree.isCompose(host) ? "c" + virtualId : "v" + InspectTree.id(host) + ":" + virtualId;
    }

    /** The same node read again, or null if it is gone. */
    Node refresh() {
      AccessibilityNodeProvider p = host.getAccessibilityNodeProvider();
      AccessibilityNodeInfo i = p != null && virtualId != AccessibilityNodeProvider.HOST_VIEW_ID
          ? p.createAccessibilityNodeInfo(virtualId) : host.createAccessibilityNodeInfo();
      if (i != null && virtualId == AccessibilityNodeProvider.HOST_VIEW_ID) listItem(host, i);
      return i == null ? null : new Node(host, virtualId, i);
    }

    boolean perform(int action, Bundle args) {
      AccessibilityNodeProvider p = host.getAccessibilityNodeProvider();
      if (p != null && virtualId != AccessibilityNodeProvider.HOST_VIEW_ID) return p.performAction(virtualId, action, args);
      return host.performAccessibilityAction(action, args);
    }

    boolean setText(String value) {
      Bundle args = new Bundle();
      args.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value);
      return perform(AccessibilityNodeInfo.ACTION_SET_TEXT, args);
    }

    boolean click() {
      return perform(AccessibilityNodeInfo.ACTION_CLICK, null);
    }
  }

  /**
   * A ListView or GridView row as a device describes it: clickable when enabled and holding no focusable of its own
   * (AbsListView.onInitializeAccessibilityNodeInfoForItem). On a device the list puts that on each row through an
   * accessibility delegate it sets only while accessibility is on, which it normally never is in a running instance, so a
   * popup menu's rows (PopupMenu, a toolbar's overflow, a ListPopupWindow sheet) had no clickable flag, and the
   * crawler found nothing to tap in them. Only nodes read here change: the app's views are left as they are.
   */
  static void listItem(View v, AccessibilityNodeInfo info) {
    if (info.isClickable() || !(v.getParent() instanceof android.widget.AbsListView list)) return;
    try {
      int position = list.getPositionForView(v);
      if (position != android.widget.AdapterView.INVALID_POSITION) list.onInitializeAccessibilityNodeInfoForItem(v, position, info);
    } catch (RuntimeException e) {
      // an adapter that cannot answer for this row: left as the view reported it
    }
  }

  /** Visits every node under [roots], depth first. */
  static void walk(List<View> roots, Consumer<Node> visit) {
    walk(roots, v -> true, visit);
  }

  /** Skip excluded views and their providers, still visiting native children. A WebView builds its tree on the first read. */
  static void walk(List<View> roots, Predicate<View> include, Consumer<Node> visit) {
    walkDepth(roots, include, (n, depth) -> visit.accept(n));
  }

  /** Visits every node under [roots], depth first, with its depth (a window's root view is 0). */
  static void walkDepth(List<View> roots, BiConsumer<Node, Integer> visit) {
    walkDepth(roots, v -> true, visit);
  }

  private static void walkDepth(List<View> roots, Predicate<View> include, BiConsumer<Node, Integer> visit) {
    for (View root : roots) walkView(root, 0, include, visit);
  }

  private static void walkView(View v, int depth, Predicate<View> include, BiConsumer<Node, Integer> visit) {
    if (v.getVisibility() != View.VISIBLE) return;
    if (include.test(v)) visitView(v, depth, visit);
    // Native children (including Compose's AndroidView interop) are separate from the provider's virtual nodes.
    if (v instanceof android.view.ViewGroup g) {
      for (int i = 0; i < g.getChildCount(); i++) walkView(g.getChildAt(i), depth + 1, include, visit);
    }
  }

  private static void visitView(View v, int depth, BiConsumer<Node, Integer> visit) {
    AccessibilityNodeProvider p = v.getAccessibilityNodeProvider();
    if (p != null) {
      walkVirtual(v, p, AccessibilityNodeProvider.HOST_VIEW_ID, depth, visit);
      return;
    }
    AccessibilityNodeInfo info = v.createAccessibilityNodeInfo();
    listItem(v, info);
    // A View reports its id only to a service that asked for ids (FLAG_REPORT_VIEW_IDS): given here, as UiAutomator
    // would get it, so `nodes` and journeys can find an unlabelled button by its id.
    int id = v.getId();
    if (info.getViewIdResourceName() == null && isResourceId(id)) {
      try {
        info.setViewIdResourceName(v.getResources().getResourceName(id));
      } catch (RuntimeException e) {
        // a resource id absent from the table
      }
    }
    visit.accept(new Node(v, AccessibilityNodeProvider.HOST_VIEW_ID, info), depth);
  }

  private static void walkVirtual(View host, AccessibilityNodeProvider p, int root, int depth0, BiConsumer<Node, Integer> visit) {
    // Depth first, each virtual id once (issue 114): a provider may list a node under several parents or an ancestor
    // as a child. The visited set bounds the walk, so no depth cap (which could hide a node a shorter path reaches).
    java.util.Set<Integer> seen = new java.util.HashSet<>();
    java.util.ArrayDeque<int[]> todo = new java.util.ArrayDeque<>();
    todo.push(new int[] {root, depth0});
    while (!todo.isEmpty()) {
      int[] top = todo.pop();
      int id = top[0];
      if (!seen.add(id)) continue;
      AccessibilityNodeInfo info = p.createAccessibilityNodeInfo(id);
      if (info == null) continue;
      visit.accept(new Node(host, id, info), top[1]);
      for (int i = info.getChildCount() - 1; i >= 0; i--) {
        long child = info.getChildId(i);  // Hidden API: the child's id within the provider.
        todo.push(new int[] {AccessibilityNodeInfo.getVirtualDescendantId(child), top[1] + 1});
      }
    }
  }

  /**
   * For the `tap-text` control command: the screen centre of the first node called [text] (case-insensitive), or null.
   * One whose whole text or description it is comes first, wherever it is on the screen; then one with a line that is
   * [text] (a Flutter bottom tab is described as "Send", line break, "Tab 2 of 3"); then one whose hint it is (an empty
   * field of Flutter's has nothing else). Tapping there behaves as a finger would, whichever element handles it.
   */
  static int[] centreOf(List<View> roots, String text) {
    String want = named(text);
    int[][] hits = new int[3][];
    Rect r = new Rect();
    walk(roots, n -> {
      if (hits[0] != null) return;
      if (n.host instanceof android.webkit.WebView && !n.onScreen()) return;  // scrolled away in a page: something else is there
      int rank = named(n.text()).equals(want) || named(n.description()).equals(want) ? 0
          : hits[1] == null && (hasLine(n.text(), want) || hasLine(n.description(), want)) ? 1
          : hits[2] == null && named(n.hint()).equals(want) ? 2 : -1;
      if (rank < 0) return;
      boundsInScreen(n.info, r);
      if (n.onScreen(r)) hits[rank] = new int[] {r.centerX(), r.centerY()};
    });
    return hits[0] != null ? hits[0] : hits[1] != null ? hits[1] : hits[2];
  }

  private static String named(String s) {
    return s.trim().toLowerCase(java.util.Locale.ROOT);
  }

  private static boolean hasLine(String s, String want) {
    return !want.isEmpty() && s.indexOf('\n') >= 0 && s.lines().anyMatch(l -> named(l).equals(want));
  }

  /**
   * A value as `nodes` prints it: a backslash, quote or line break escaped (\\, \", \n), so a label with quotes or a
   * semicolon reads back whole and the reply stays one line. Most labels have none and print unchanged.
   */
  static String quote(String v) {
    if (v.indexOf('\\') < 0 && v.indexOf('"') < 0 && v.indexOf('\n') < 0 && v.indexOf('\r') < 0) return v;
    return v.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\r", "\\r");
  }

  /** A text dump for the `nodes` control command: one line per node with something to say or do. */
  static String dump(List<View> roots) {
    StringBuilder b = new StringBuilder();
    List<Node> all = new ArrayList<>();
    walk(roots, all::add);
    Rect r = new Rect();
    for (Node n : all) {
      AccessibilityNodeInfo i = n.info;
      boolean useful = !n.text().isEmpty() || !n.hint().isEmpty() || !n.description().isEmpty() || i.isEditable()
          || i.isClickable();
      if (!useful) continue;
      boundsInScreen(i, r);
      b.append('[').append(r.left).append(',').append(r.top).append(',').append(r.right).append(',').append(r.bottom).append("] ");
      if (i.isEditable()) b.append(i.isPassword() ? "password-field " : "field ");
      if (i.isClickable()) b.append("clickable ");
      if (!n.onScreen(r)) b.append("offscreen ");  // in the tree, not on screen (a list item scrolled away)
      if (!n.text().isEmpty()) b.append("text=\"").append(i.isPassword() ? "•••" : quote(n.text())).append("\" ");
      if (!n.hint().isEmpty()) b.append("hint=\"").append(quote(n.hint())).append("\" ");
      if (!n.description().isEmpty()) b.append("desc=\"").append(quote(n.description())).append("\" ");
      CharSequence id = i.getViewIdResourceName();  // a View's id, or Compose's testTag with testTagsAsResourceId
      if (id != null && id.length() > 0) b.append("id=\"").append(quote(id.toString())).append("\" ");
      b.append("role=\"").append(quote(n.role())).append("\" ");
      List<String> actions = n.actions();
      if (!actions.isEmpty()) b.append("actions=\"").append(String.join(",", actions)).append("\" ");
      b.append("; ");
    }
    return b.toString();
  }

  /**
   * `nodes tree`: every node, with its depth, class, view id name, state flags and bounds, whether or not it has
   * anything to say (scripts/crawl.py hashes the structure and finds what to tap). Records are separated by \u001e,
   * fields by a tab: depth, class, id, flags (c clickable, l long-clickable, e editable, k checkable, K checked,
   * s scrollable, f focusable, F focused, S selected, p password, d disabled, v visible to the user, t text cut off: TextTruncation), l,t,r,b, text, description, hint
   * (tabs and line breaks in them become spaces). With [ids] (`nodes tree ids`) a ninth field: the node's id in
   * `ui tree` (Inspect), where the node is there as `a11y`: v12 for a view's own node, c345 for a node Compose publishes
   * (its layout node's semantics id), v12:7 for another provider's virtual node 7 under view v12.
   */
  static String tree(List<View> roots) {
    return tree(roots, true, false);
  }

  static String tree(List<View> roots, boolean checkTruncation) {
    return tree(roots, checkTruncation, false);
  }

  static String tree(List<View> roots, boolean checkTruncation, boolean ids) {
    StringBuilder b = new StringBuilder();
    Rect r = new Rect();
    TextTruncation.Cache cut = checkTruncation ? new TextTruncation.Cache() : null;
    walkDepth(roots, (n, depth) -> {
      AccessibilityNodeInfo i = n.info;
      boundsInScreen(i, r);
      StringBuilder f = flags(n, r);
      if (cut != null && !n.text().isEmpty() && cut.cutOff(n)) f.append('t');
      b.append(depth).append('\t').append(flat(String.valueOf(i.getClassName()))).append('\t')
          .append(i.getViewIdResourceName() == null ? "" : flat(i.getViewIdResourceName())).append('\t').append(f).append('\t')
          .append(r.left).append(',').append(r.top).append(',').append(r.right).append(',').append(r.bottom).append('\t')
          .append(flat(i.isPassword() ? "" : n.text())).append('\t').append(flat(n.description())).append('\t')
          .append(flat(n.hint()));
      if (ids) b.append('\t').append(n.uiId());
      b.append('\u001e');
    });
    return b.toString();
  }

  private static StringBuilder flags(Node n) {
    return flags(n, boundsInScreen(n.info, new Rect()));
  }

  private static StringBuilder flags(Node n, Rect r) {
    AccessibilityNodeInfo i = n.info;
    StringBuilder f = new StringBuilder();
    if (i.isClickable()) f.append('c');
    if (i.isLongClickable()) f.append('l');
    if (i.isEditable()) f.append('e');
    if (i.isCheckable()) f.append('k');
    if (i.isChecked()) f.append('K');
    if (i.isScrollable()) f.append('s');
    if (i.isFocusable()) f.append('f');
    if (i.isFocused()) f.append('F');
    if (i.isSelected()) f.append('S');
    if (i.isPassword()) f.append('p');
    if (!i.isEnabled()) f.append('d');
    if (n.onScreen(r)) f.append('v');
    return f;
  }

  interface McpVisitor {
    void visit(Node n, int depth, Rect bounds);
  }

  /** MCP reads, waits and destructive editor actions must agree on the usable part of a node.
   * Keep scroll ancestors even if accessibility marks the container itself invisible. */
  static void walkMcp(List<View> roots, int w, int h, boolean keepAncestors, McpVisitor visitor) {
    record Clip(int depth, Rect bounds) {}
    java.util.ArrayDeque<Clip> clips = new java.util.ArrayDeque<>();
    clips.push(new Clip(-1, new Rect(0, 0, w, h)));
    walkDepth(roots, (n, depth) -> {
      while (clips.peek().depth >= depth) clips.pop();
      Rect r = boundsInScreen(n.info, new Rect());
      Rect clip = clips.peek().bounds;
      if (clip.isEmpty() || r.isEmpty() || !r.intersect(clip)) r.setEmpty();
      if (n.info.isScrollable()) clips.push(new Clip(depth, r));
      // The serialized depth walk needs invisible ancestors too, or their children can join a previous sibling.
      if (keepAncestors || r.width() > 4 && r.height() > 4 && n.onScreen()) visitor.visit(n, depth, r);
    });
  }

  /** A lossless fast tree for MCP: tabs and newlines in editable text survive the one-line reply.
   * For a selector include its normal match data, so even a folded child has its ancestors for clipping. */
  static String mcp(List<View> roots, String activity, int w, int h, Selector selector) {
    JsonOut j = new JsonOut(4096).arr().str(activity).num(w).num(h).arr();
    walkMcp(roots, w, h, true, (n, depth, r) -> {
      String id = n.info.getViewIdResourceName();
      j.arr().num(depth).str(n.role()).str(id == null || id.isEmpty() ? n.testTag() : id).str(flags(n))
          .arr().num(r.left).num(r.top).num(r.right).num(r.bottom).endArr()
          .str(n.info.isPassword() ? "" : n.text()).str(n.description()).str(n.hint()).str(n.uiId());
      if (selector != null && selector.matches(n)) j.raw(Selector.json(n));
      j.endArr();
    });
    return j.endArr().endArr().b.toString();
  }

  /** Never clear a different editor if focus moved between resolving the target and dispatch. */
  static Node focusedEditor(List<View> roots, int w, int h, String id) {
    List<Node> found = new ArrayList<>();
    walkMcp(roots, w, h, false, (n, depth, bounds) -> {
      if (n.info.isEditable() && n.info.isEnabled() && n.info.isFocused()) found.add(n);
    });
    return found.size() == 1 && (id == null || id.equals(found.get(0).uiId())) ? found.get(0) : null;
  }

  private static String flat(String s) {
    return s.replace('\t', ' ').replace('\n', ' ').replace('\r', ' ').replace('\u001e', ' ');
  }
}
