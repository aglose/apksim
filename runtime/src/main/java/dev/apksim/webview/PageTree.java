package dev.apksim.webview;

import android.graphics.Rect;
import android.os.Bundle;
import android.text.InputType;
import android.view.View;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction;
import android.view.accessibility.AccessibilityNodeInfo.RangeInfo;
import android.view.accessibility.AccessibilityNodeProvider;
import android.webkit.WebView;
import dev.apksim.Host;
import dev.apksim.Nodes;
import java.util.HashMap;
import java.util.Map;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.json.JSONTokener;

/**
 * A page's elements as the accessibility nodes of its WebView, which `nodes`, `ui tree`, `tap-text`, UiAutomator, `adb shell
 * uiautomator` and the screen reader read. {@link PageScripts#TREE} makes them in the page; the rules are Chromium's for a
 * device with a screen reader (browser_accessibility_android.cc, AccessibilityNodeInfoBuilder.java).
 *
 * <p>The main thread never waits for the page. It answers with the last tree there was and asks for another when the page has
 * said that it changed; a control command waits for that one before it reads ({@link #awaited}). Nothing runs in a page whose
 * tree nobody reads. Main thread.
 */
final class PageTree extends AccessibilityNodeProvider {
  // PageScripts.TREE's flags.
  private static final int CLICKABLE = 1, FOCUSABLE = 2, FOCUSED = 4, CHECKABLE = 8, CHECKED = 16, DISABLED = 32, EDITABLE = 64, PASSWORD = 128,
      HEADING = 256, SELECTED = 512, UP = 1024, DOWN = 2048, LEFT = 4096, RIGHT = 8192, MULTILINE = 16384, EXPANDED = 32768, COLLAPSED = 65536,
      POPUP = 131072, INVALID = 262144;

  /** A tree younger than this is not asked for again by a command, unless the page changed or was given input since. */
  private static final long FRESH_NANOS = 100_000_000L;
  /** How long a command waits: a page whose script never ends has no other tree. */
  private static final long AWAITED_NANOS = 1_000_000_000L;
  /** While somebody has read the tree this recently a page that changes is asked for the next one at once. */
  private static final long READ_NANOS = 5_000_000_000L;

  private record Node(int id, int parent, JSONObject at, int[] kids, int flags) {
    boolean is(int flag) {
      return (flags & flag) != 0;
    }

    String text(String key) {
      return at.optString(key);
    }
  }

  private final SimWebView page;
  private final WebView view;
  private final float density;
  private Map<Integer, Node> nodes = Map.of();
  private int root;            // its id; 0: no tree yet
  private String last = "";    // the tree as the page gave it
  private int first = 1;       // where the next page's ids begin: a node of the page before is not taken for one of this page
  private boolean taught;      // the page has the script
  private boolean changed;     // since the page was asked
  private long asking;         // the ask on its way; 0: none
  private long asks;
  private long askedAt;        // the ask on its way, or the last
  private long gotAt;          // the last answer
  private long readAt;
  private long waitingSince;   // a command waits; 0: none does
  private int accessibilityFocus = HOST_VIEW_ID;

  PageTree(SimWebView page, WebView view, float density) {
    this.page = page;
    this.view = view;
    this.density = density;
  }

  // Robolectric's instrumented class has this, which javac does not see.
  public Object $$robo$getData() {
    return RoboData.of(this);
  }

  /** Another page, or none. */
  void reset() {
    for (int id : nodes.keySet()) first = Math.max(first, id + 1);
    nodes = Map.of();
    root = 0;
    last = "";
    taught = changed = false;
    asking = 0;
    askedAt = gotAt = 0;
    accessibilityFocus = HOST_VIEW_ID;
    Host.treeChanged();
  }

  /** The page says so once after each tree. */
  void changed() {
    changed = true;
    Host.treeChanged();
    if (System.nanoTime() - readAt < READ_NANOS) ask();
  }

  /** Whether a command that reads the screen has to wait: for the page to have done its input, and then for what it shows. */
  boolean awaited() {
    long now = System.nanoTime();
    readAt = now;
    boolean owes = page.owes() > 0;
    if (!owes && asking == 0 && !changed && root != 0 && now - gotAt < FRESH_NANOS && askedAt > page.sentAt()) {
      waitingSince = 0;
      return false;
    }
    if (waitingSince == 0 || now - waitingSince > 2 * AWAITED_NANOS) waitingSince = now;
    if (now - waitingSince > AWAITED_NANOS) return false;
    if (!owes) ask();
    return true;
  }

  private void ask() {
    if (asking != 0) return;
    long mine = asking = ++asks;
    askedAt = System.nanoTime();
    changed = false;
    String script = taught ? "window.apksimTree?apksimTree():0" : PageScripts.TREE + "(" + first + ");apksimTree()";
    taught = true;
    page.look("try{" + script + "}catch(e){'!'+e}", json -> {
      if (mine != asking) return;  // of the page before
      asking = 0;
      gotAt = System.nanoTime();
      try {
        if (!(new JSONTokener(json).nextValue() instanceof String tree)) taught = false;  // a document that came without a word, as about:blank's
        else if (tree.startsWith("!")) unread(tree.substring(1));
        else got(tree);
      } catch (JSONException e) {
        unread(e.toString());
      }
    });
  }

  private static boolean said;

  private static void unread(String why) {
    if (!said) System.err.println("[apksim] webview: a page's elements cannot be read: " + why);
    said = true;
  }

  private void got(String tree) throws JSONException {
    if (tree.equals(last)) return;
    Map<Integer, Node> all = new HashMap<>();
    JSONObject top = new JSONObject(tree);
    add(top, HOST_VIEW_ID, all);
    nodes = all;
    root = top.getInt("i");
    last = tree;
    Host.treeChanged();
    view.sendAccessibilityEvent(AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED);
  }

  private static void add(JSONObject o, int parent, Map<Integer, Node> all) throws JSONException {
    int id = o.getInt("i");
    JSONArray c = o.optJSONArray("c");
    int[] kids = new int[c == null ? 0 : c.length()];
    for (int i = 0; i < kids.length; i++) {
      JSONObject kid = c.getJSONObject(i);
      kids[i] = kid.getInt("i");
      add(kid, id, all);
    }
    o.remove("c");
    all.put(id, new Node(id, parent, o, kids, o.optInt("f")));
  }

  // ---------------------------------------------------------------- what is read

  @Override
  public AccessibilityNodeInfo createAccessibilityNodeInfo(int id) {
    if (id == HOST_VIEW_ID) {
      readAt = System.nanoTime();
      // A script that sets a field's value or a box's tick tells nobody, so an old answer is asked for again too.
      if (root == 0 || changed || page.sentAt() > askedAt && page.owes() == 0 || readAt - gotAt > FRESH_NANOS) ask();
      return host();
    }
    Node n = nodes.get(id);
    return n == null ? null : info(n);
  }

  private AccessibilityNodeInfo host() {
    AccessibilityNodeInfo i = AccessibilityNodeInfo.obtain(view);
    view.onInitializeAccessibilityNodeInfo(i);
    int viewId = view.getId();
    if (i.getViewIdResourceName() == null && Nodes.isResourceId(viewId)) {  // as Nodes gives it for a view without a provider
      try {
        i.setViewIdResourceName(view.getResources().getResourceName(viewId));
      } catch (RuntimeException e) {
        // a resource id absent from the table
      }
    }
    if (root != 0) i.addChild(view, root);
    return i;
  }

  private AccessibilityNodeInfo info(Node n) {
    AccessibilityNodeInfo i = AccessibilityNodeInfo.obtain(view, n.id);
    i.setPackageName(view.getContext().getPackageName());
    if (n.parent == HOST_VIEW_ID) i.setParent(view);
    else i.setParent(view, n.parent);
    for (int k : n.kids) i.addChild(view, k);
    i.setClassName(n.text("k"));
    if (n.at.has("t")) i.setText(n.text("t"));
    if (n.at.has("d")) i.setContentDescription(n.text("d"));
    if (n.at.has("h")) i.setHintText(n.text("h"));
    if (n.at.has("n")) i.setViewIdResourceName(n.text("n"));  // as Chromium: the element's id, with no package
    Bundle more = i.getExtras();
    more.putCharSequence("AccessibilityNodeInfo.chromeRole", n.text("r"));
    if (n.at.has("w")) more.putCharSequence("AccessibilityNodeInfo.roleDescription", n.text("w"));
    if (n.at.has("u")) more.putCharSequence("AccessibilityNodeInfo.targetUrl", n.text("u"));
    bounds(n, i, more);
    boolean enabled = !n.is(DISABLED);
    i.setEnabled(enabled);
    i.setClickable(n.is(CLICKABLE));
    i.setFocusable(n.is(FOCUSABLE));
    i.setFocused(n.is(FOCUSED) && view.isFocused());
    i.setCheckable(n.is(CHECKABLE));
    i.setChecked(n.is(CHECKED));
    i.setEditable(n.is(EDITABLE));
    i.setPassword(n.is(PASSWORD));
    i.setHeading(n.is(HEADING));
    i.setSelected(n.is(SELECTED));
    i.setMultiLine(n.is(MULTILINE));
    i.setCanOpenPopup(n.is(POPUP));
    i.setContentInvalid(n.is(INVALID));
    i.setScrollable(n.is(UP | DOWN | LEFT | RIGHT));
    i.setVisibleToUser(view.isShown());
    i.setAccessibilityFocused(n.id == accessibilityFocus);
    if (n.is(EDITABLE)) {
      i.setInputType(inputType(n));
      int at = n.at.optInt("s", -1);
      if (at >= 0) {
        int length = n.text("t").length();  // the page may have sent only the start of a long value
        i.setTextSelection(Math.min(at, length), Math.min(n.at.optInt("e", at), length));
      }
    }
    JSONArray range = n.at.optJSONArray("v");
    if (range != null) {
      i.setRangeInfo(new RangeInfo(RangeInfo.RANGE_TYPE_FLOAT, (float) range.optDouble(0), (float) range.optDouble(1), (float) range.optDouble(2)));
    }
    actions(n, i, enabled);
    return i;
  }

  private static int inputType(Node n) {
    int text = InputType.TYPE_CLASS_TEXT;
    return switch (n.text("y")) {
      case "password" -> text | InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD;
      case "email" -> text | InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS;
      case "url" -> text | InputType.TYPE_TEXT_VARIATION_URI;
      case "tel" -> InputType.TYPE_CLASS_PHONE;
      case "number" -> InputType.TYPE_CLASS_NUMBER;
      default -> text | InputType.TYPE_TEXT_VARIATION_WEB_EDIT_TEXT;
    };
  }

  /** On the screen, cut off at the view's edges and at those of the views it is in, as a view's own node is. What is scrolled away is an edge there and has no area: its extra says so, as Chromium's does. */
  private void bounds(Node n, AccessibilityNodeInfo i, Bundle more) {
    JSONArray b = n.at.optJSONArray("b");
    int[] at = new int[2];
    view.getLocationOnScreen(at);
    int w = view.getWidth(), h = view.getHeight();
    int l = pixel(b, 0, w), t = pixel(b, 1, h), r = Math.max(l, pixel(b, 2, w)), bottom = Math.max(t, pixel(b, 3, h));
    Rect seen = new Rect();
    if (view.getLocalVisibleRect(seen)) {
      seen.offset(-view.getScrollX(), -view.getScrollY());
      l = Math.clamp(l, seen.left, seen.right);
      r = Math.clamp(r, seen.left, seen.right);
      t = Math.clamp(t, seen.top, seen.bottom);
      bottom = Math.clamp(bottom, seen.top, seen.bottom);
    } else {
      r = l;
      bottom = t;
    }
    if (r == l || bottom == t) more.putBoolean(OFFSCREEN, true);
    i.setBoundsInScreen(new Rect(at[0] + l, at[1] + t, at[0] + r, at[1] + bottom));
  }

  static final String OFFSCREEN = "AccessibilityNodeInfo.offscreen";

  private int pixel(JSONArray b, int i, int max) {
    return b == null ? 0 : Math.clamp(Math.round(b.optDouble(i) * density), 0, max);
  }

  private void actions(Node n, AccessibilityNodeInfo i, boolean enabled) {
    i.addAction(AccessibilityAction.ACTION_SHOW_ON_SCREEN);
    if (n.is(EDITABLE) && enabled) {
      i.addAction(AccessibilityAction.ACTION_SET_TEXT);
      if (!n.text("t").isEmpty()) i.addAction(AccessibilityAction.ACTION_SET_SELECTION);
    }
    if (n.is(DOWN | RIGHT)) i.addAction(AccessibilityAction.ACTION_SCROLL_FORWARD);
    if (n.is(UP | LEFT)) i.addAction(AccessibilityAction.ACTION_SCROLL_BACKWARD);
    if (n.is(UP)) i.addAction(AccessibilityAction.ACTION_SCROLL_UP);
    if (n.is(DOWN)) i.addAction(AccessibilityAction.ACTION_SCROLL_DOWN);
    if (n.is(LEFT)) i.addAction(AccessibilityAction.ACTION_SCROLL_LEFT);
    if (n.is(RIGHT)) i.addAction(AccessibilityAction.ACTION_SCROLL_RIGHT);
    if (n.is(FOCUSABLE)) i.addAction(n.is(FOCUSED) ? AccessibilityAction.ACTION_CLEAR_FOCUS : AccessibilityAction.ACTION_FOCUS);
    i.addAction(n.id == accessibilityFocus ? AccessibilityAction.ACTION_CLEAR_ACCESSIBILITY_FOCUS : AccessibilityAction.ACTION_ACCESSIBILITY_FOCUS);
    if (n.is(CLICKABLE)) i.addAction(AccessibilityAction.ACTION_CLICK);
    if (n.is(COLLAPSED)) i.addAction(AccessibilityAction.ACTION_EXPAND);
    if (n.is(EXPANDED)) i.addAction(AccessibilityAction.ACTION_COLLAPSE);
  }

  @Override
  public AccessibilityNodeInfo findFocus(int focus) {
    if (focus == AccessibilityNodeInfo.FOCUS_ACCESSIBILITY) {
      return accessibilityFocus == HOST_VIEW_ID ? null : createAccessibilityNodeInfo(accessibilityFocus);
    }
    if (!view.isFocused()) return null;
    for (Node n : nodes.values()) if (n.is(FOCUSED) && n.id != root) return info(n);
    return null;
  }

  // ---------------------------------------------------------------- what is done

  @Override
  public boolean performAction(int id, int action, Bundle args) {
    if (id == HOST_VIEW_ID) return view.performAccessibilityAction(action, args);
    Node n = nodes.get(id);
    if (n == null) return false;
    if (action == AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS || action == AccessibilityNodeInfo.ACTION_CLEAR_ACCESSIBILITY_FOCUS) {
      boolean on = action == AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS;
      if (on == (accessibilityFocus == id)) return false;
      accessibilityFocus = on ? id : HOST_VIEW_ID;
      view.invalidate();
      return true;
    }
    if (action == AccessibilityNodeInfo.ACTION_FOCUS) return n.is(FOCUSABLE) && act(id, "focus", null);
    if (action == AccessibilityNodeInfo.ACTION_CLEAR_FOCUS) return n.is(FOCUSED) && act(id, "blur", null);
    if (action == AccessibilityAction.ACTION_SHOW_ON_SCREEN.getId()) return act(id, "show", null);
    if (action == AccessibilityNodeInfo.ACTION_CLICK) return n.is(CLICKABLE) && !n.is(DISABLED) && act(id, "click", null);
    if (action == AccessibilityNodeInfo.ACTION_EXPAND) return n.is(COLLAPSED) && !n.is(DISABLED) && act(id, "click", null);
    if (action == AccessibilityNodeInfo.ACTION_COLLAPSE) return n.is(EXPANDED) && !n.is(DISABLED) && act(id, "click", null);
    if (action == AccessibilityNodeInfo.ACTION_SET_TEXT) {
      CharSequence text = args == null ? null : args.getCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE);
      return n.is(EDITABLE) && !n.is(DISABLED) && act(id, "text", text == null ? "" : text.toString());
    }
    if (action == AccessibilityNodeInfo.ACTION_SET_SELECTION) {
      int end = n.text("t").length();
      int from = args == null ? end : args.getInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, end);
      int to = args == null ? end : args.getInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, from);
      return n.is(EDITABLE) && act(id, "select", new JSONArray().put(from).put(to));
    }
    int way = action == AccessibilityAction.ACTION_SCROLL_UP.getId() ? UP : action == AccessibilityAction.ACTION_SCROLL_DOWN.getId() ? DOWN
        : action == AccessibilityAction.ACTION_SCROLL_LEFT.getId() ? LEFT : action == AccessibilityAction.ACTION_SCROLL_RIGHT.getId() ? RIGHT
        : action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD ? n.is(DOWN) ? DOWN : RIGHT
        : action == AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD ? n.is(UP) ? UP : LEFT : 0;
    return way != 0 && n.is(way) && act(id, "scroll", new JSONArray().put(way == RIGHT ? 1 : way == LEFT ? -1 : 0).put(way == DOWN ? 1 : way == UP ? -1 : 0));
  }

  private boolean act(int id, String what, Object with) {
    if (!what.equals("show") && !what.equals("scroll") && !what.equals("blur")) view.requestFocus();
    page.act("window.apksimAct?apksimAct(" + id + ",'" + what + "'," + (with instanceof String s ? JSONObject.quote(s) : String.valueOf(with)) + "):''",
        what.equals("click"));
    changed = true;
    return true;
  }
}
