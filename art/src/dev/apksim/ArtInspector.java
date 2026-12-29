package dev.apksim;

import java.awt.Rectangle;
import java.util.*;

/** Shared inspection helpers that access package-private {@link JsonOut} and {@link NodeSelector}. */
public final class ArtInspector {
  public record Node(String id, String parent, String type, Rectangle bounds, String text, String hint,
                     String description, String resource, String testTag, String role, boolean visible, boolean enabled,
                     boolean clickable, boolean editable, boolean focused, boolean selected,
                     List<String> actions) implements NodeSelector.Item {
    public Node(String id, String parent, String type, Rectangle bounds, String text, String hint,
                String description, String resource, String role, boolean visible, boolean enabled,
                boolean clickable, boolean editable, boolean focused, boolean selected, List<String> actions) {
      this(id, parent, type, bounds, text, hint, description, resource, resource.contains(":id/") ? "" : resource,
          role, visible, enabled, clickable, editable, focused, selected, actions);
    }

    void writeFind(JsonOut j) {
      j.obj().kv("id", id).ints("bounds", bounds.x, bounds.y, bounds.x + bounds.width, bounds.y + bounds.height);
      if (!text.isEmpty()) j.kv("text", text);
      if (!description.isEmpty()) j.kv("desc", description);
      if (!hint.isEmpty()) j.kv("hint", hint);
      if (!resource.isEmpty()) j.kv("resId", resource);
      if (!testTag.isEmpty()) j.kv("testTag", testTag);
      j.kv("role", role).key("actions").arr();
      actions.forEach(j::str);
      j.endArr().kv("clickable", clickable).kv("enabled", enabled).kv("field", editable);
      if (!visible) j.kv("offscreen", true);
      j.endObj();
    }

    void write(JsonOut j) {
      j.obj().kv("id", id).kv("type", parent == null ? "window" : "view").kv("class", type)
          .ints("bounds", bounds.x, bounds.y, bounds.x + bounds.width, bounds.y + bounds.height)
          .kv("text", text).kv("hint", hint).kv("desc", description).kv("role", role)
          .kv("resId", resource).kv("testTag", testTag).kv("enabled", enabled)
          .kv("clickable", clickable).kv("field", editable).kv("focused", focused).kv("selected", selected)
          .kv("offscreen", !visible).key("actions").arr();
      actions.forEach(j::str);
      j.endArr();
    }
  }

  private final Map<String, Node> all = new LinkedHashMap<>();
  private final Map<String, List<Node>> children = new HashMap<>();

  public void add(Node n) {
    if (all.putIfAbsent(n.id, n) == null) children.computeIfAbsent(n.parent, k -> new ArrayList<>()).add(n);
  }

  /** Evaluates `ui find KEY=VALUE... [limit=N]` using the shared {@link NodeSelector} grammar. */
  public static String findJson(List<Node> items, String[] args, int from) {
    NodeSelector selector;
    try { selector = NodeSelector.parse(args, from); }
    catch (IllegalArgumentException e) { return e.getMessage(); }
    List<Node> matched = new ArrayList<>();
    for (Node n : items) if (selector.matches(n)) matched.add(n);
    JsonOut j = new JsonOut(256 + 256 * Math.min(selector.limit, matched.size()));
    j.obj().kv("count", matched.size()).key("nodes").arr();
    for (int i = 0; i < Math.min(selector.limit, matched.size()); i++) matched.get(i).writeFind(j);
    return j.endArr().endObj().b.toString();
  }

  /** Lightweight public facade over {@link JsonOut} for ART inspection JSON formatting. */
  public static final class Json {
    private final JsonOut j;
    public Json(int capacity) { this.j = new JsonOut(capacity); }
    public Json obj() { j.obj(); return this; }
    public Json arr() { j.arr(); return this; }
    public Json endObj() { j.endObj(); return this; }
    public Json endArr() { j.endArr(); return this; }
    public Json key(String name) { j.key(name); return this; }
    public Json str(CharSequence s) { j.str(s); return this; }
    public Json num(long v) { j.num(v); return this; }
    public Json num(float v) { j.num(v); return this; }
    public Json bool(boolean v) { j.bool(v); return this; }
    public Json raw(CharSequence json) { j.raw(json); return this; }
    public Json kv(String k, CharSequence v) { j.kv(k, v); return this; }
    public Json kv(String k, long v) { j.kv(k, v); return this; }
    public Json kv(String k, float v) { j.kv(k, v); return this; }
    public Json kv(String k, boolean v) { j.kv(k, v); return this; }
    public Json ints(String k, int... v) { j.ints(k, v); return this; }
    public Json floats(String k, float... v) { j.floats(k, v); return this; }
    public static String quote(CharSequence s) { return JsonOut.quote(s); }
    @Override public String toString() { return j.toString(); }
  }

  private void tree(JsonOut j, String parent) {
    j.arr();
    for (Node n : children.getOrDefault(parent, List.of())) {
      n.write(j);
      tree(j.key("children"), n.id);
      j.endObj();
    }
    j.endArr();
  }

  public String command(String arg, String activity, int frame) {
    String[] a = arg.strip().split("\\s+");
    JsonOut j = new JsonOut(2048);
    if (arg.equals("tree")) {
      j.obj().kv("activity", activity).kv("frame", frame).kv("nodes", all.size())
          .key("compose").obj().kv("names", "unavailable").kv("recompositions", "unavailable").endObj()
          .key("unavailable").arr().str("Compose internals and virtual node parentage").endArr();
      tree(j.key("windows"), null);
    } else if (a[0].equals("node") && a.length == 2) {
      Node node = all.get(a[1]);
      if (node == null) return "error: no such node";
      node.write(j);
    } else if (a[0].equals("at") && a.length == 3) {
      int x, y;
      try { x = Integer.parseInt(a[1]); y = Integer.parseInt(a[2]); }
      catch (NumberFormatException e) { return "error: usage: ui at X Y"; }
      ArrayList<Node> hits = new ArrayList<>();
      for (Node n : all.values()) if (n.visible && n.parent != null && n.bounds.contains(x, y)) hits.add(n);
      if (hits.isEmpty()) return "{}";
      Node node = hits.remove(hits.size() - 1);
      j.obj().kv("id", node.id);
      node.write(j.key("node"));
      j.endObj().key("path").arr();
      Deque<String> path = new ArrayDeque<>();
      for (Node n = node; n != null; n = all.get(n.parent)) path.push(n.id);
      path.forEach(j::str);
      j.endArr().key("others").arr();
      for (Node n : hits) j.obj().kv("id", n.id).endObj();
      j.endArr();
    } else if (a[0].equals("find")) {
      return findJson(new ArrayList<>(all.values()), a, 1);
    } else return "error: usage: ui tree | at X Y | node ID | find KEY=VALUE...";
    return j.endObj().b.toString();
  }
}
