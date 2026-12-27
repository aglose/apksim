package dev.apksim;

import android.graphics.Rect;
import android.view.View;
import java.util.ArrayList;
import java.util.List;

/** The default runtime's accessibility nodes, matched by the shared selector grammar. */
final class Selector {
  private final NodeSelector query;
  private Selector(NodeSelector query) { this.query = query; }
  static Selector parse(String[] a, int from) { return new Selector(NodeSelector.parse(a, from)); }
  boolean matches(Nodes.Node n) { return query.matches(new Item(n)); }
  int met(Nodes.Node n, boolean shortCircuit) { return query.met(new Item(n), shortCircuit); }
  int keys() { return query.keys(); }

  private record Item(Nodes.Node node) implements NodeSelector.Item {
    public String text() { return Selector.text(node); }
    public String description() { return node.description(); }
    public String resource() { return resId(node); }
    public String testTag() { return node.testTag(); }
    public String role() { return node.role(); }
    public boolean clickable() { return node.info.isClickable(); }
    public boolean enabled() { return node.info.isEnabled(); }
    public boolean editable() { return node.info.isEditable(); }
    public boolean visible() { return node.onScreen(); }
  }

  /** Every node under [roots] that matches, in `nodes` order. */
  List<Nodes.Node> find(List<View> roots) {
    List<Nodes.Node> out = new ArrayList<>();
    Nodes.walk(roots, n -> {
      if (matches(n)) out.add(n);
    });
    return out;
  }

  /** `ui find`'s answer: how many match, and the first [limit] of them. */
  String json(List<Nodes.Node> found) {
    JsonOut j = new JsonOut(256 + 256 * Math.min(query.limit, found.size()));
    j.obj().kv("count", found.size()).key("nodes").arr();
    Rect r = new Rect();
    for (Nodes.Node n : found.subList(0, Math.min(query.limit, found.size()))) node(j, n, r);
    return j.endArr().endObj().b.toString();
  }

  /** One node as `ui find` gives it. */
  static String json(Nodes.Node n) {
    JsonOut j = new JsonOut(256);
    node(j, n, new Rect());
    return j.b.toString();
  }

  private static void node(JsonOut j, Nodes.Node n, Rect r) {
    Nodes.boundsInScreen(n.info, r);
    j.obj().kv("id", n.uiId()).ints("bounds", r.left, r.top, r.right, r.bottom);
    put(j, "text", text(n));
    put(j, "desc", n.description());
    put(j, "hint", n.hint());
    put(j, "resId", resId(n));
    put(j, "testTag", n.testTag());
    j.kv("role", n.role()).key("actions").arr();
    for (String a : n.actions()) j.str(a);
    j.endArr().kv("clickable", n.info.isClickable()).kv("enabled", n.info.isEnabled()).kv("field", n.info.isEditable());
    if (!n.onScreen(r)) j.kv("offscreen", true);
    j.endObj();
  }

  private static void put(JsonOut j, String k, String v) {
    if (!v.isEmpty()) j.kv(k, v);
  }

  /** As `nodes` shows it: a password field's text is not matched or told. */
  private static String text(Nodes.Node n) {
    return n.info.isPassword() ? "" : n.text();
  }

  private static String resId(Nodes.Node n) {
    CharSequence id = n.info.getViewIdResourceName();
    return id == null ? "" : id.toString();
  }
}
