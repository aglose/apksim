package dev.apksim;

import android.graphics.Rect;
import android.view.View;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Which accessibility nodes a selector names (`ui find`; docs/internals/control-commands.md): `key=value` words, all
 * of which a node must meet. A word without a key continues the value before it, as the control channel splits a line
 * at spaces: `text=Add trip` is one value (a run of spaces arrives as one). Text comparisons ignore case.
 */
final class Selector {
  private static final List<String> KEYS = List.of("text", "textContains", "desc", "resId", "testTag", "role", "clickable", "enabled", "field", "visible");
  static final String USAGE = "error: usage: ui find KEY=VALUE... [limit=N] (keys: " + String.join(" ", KEYS) + ")";

  private final Map<String, String> want = new LinkedHashMap<>();
  int limit = 20;

  /** The selector in a[from...]; throws IllegalArgumentException (its message an `error:` answer) for a bad one. */
  static Selector parse(String[] a, int from) {
    Selector s = new Selector();
    String key = null;
    for (int i = from; i < a.length; i++) {
      int eq = a[i].indexOf('=');
      String k = eq > 0 ? a[i].substring(0, eq) : "";
      String v = a[i].substring(eq + 1);
      if (k.equals("limit")) {
        try {
          s.limit = Integer.parseInt(v);
        } catch (NumberFormatException e) {
          s.limit = 0;
        }
        if (s.limit < 1) throw new IllegalArgumentException("error: limit: a number above 0");
        key = null;
      } else if (KEYS.contains(k)) {
        key = k.equals("testTag") ? "resId" : k;
        if (s.want.containsKey(key)) throw new IllegalArgumentException("error: " + k + " given twice");
        if (v.isEmpty()) throw new IllegalArgumentException("error: " + k + "= needs a value");
        s.want.put(key, v);
      } else if (k.matches("[A-Za-z]+")) {
        throw new IllegalArgumentException("error: unknown key " + k + " (keys: " + String.join(" ", KEYS) + ")");
      } else if (key != null) {
        s.want.put(key, s.want.get(key) + " " + a[i]);
      } else {
        throw new IllegalArgumentException(USAGE);
      }
    }
    if (s.want.isEmpty()) throw new IllegalArgumentException(USAGE);
    for (String flag : List.of("clickable", "enabled", "field", "visible")) {
      String v = s.want.get(flag);
      if (v != null && !v.equals("true") && !v.equals("false")) throw new IllegalArgumentException("error: " + flag + "=true or false");
    }
    return s;
  }

  boolean matches(Nodes.Node n) {
    return met(n, true) == want.size();
  }

  /** How many of the selector's keys [n] meets (`wait until`'s closest node on a timeout). */
  int met(Nodes.Node n, boolean shortCircuit) {
    int met = 0;
    for (Map.Entry<String, String> e : want.entrySet()) {
      String v = e.getValue();
      boolean ok = switch (e.getKey()) {
        case "text" -> text(n).equalsIgnoreCase(v);
        case "textContains" -> text(n).toLowerCase(Locale.ROOT).contains(v.toLowerCase(Locale.ROOT));
        case "desc" -> n.description().equalsIgnoreCase(v);
        case "resId" -> {
          String id = resId(n);
          yield id.equals(v) || id.endsWith(":id/" + v) || n.testTag().equals(v);
        }
        case "role" -> n.role().equalsIgnoreCase(v);
        case "clickable" -> n.info.isClickable() == v.equals("true");
        case "visible" -> n.info.isVisibleToUser() == v.equals("true");
        case "enabled" -> n.info.isEnabled() == v.equals("true");
        default -> n.info.isEditable() == v.equals("true");  // field
      };
      if (ok) met++;
      else if (shortCircuit) return met;
    }
    return met;
  }

  int keys() {
    return want.size();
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
    JsonOut j = new JsonOut(256 + 256 * Math.min(limit, found.size()));
    j.obj().kv("count", found.size()).key("nodes").arr();
    Rect r = new Rect();
    for (Nodes.Node n : found.subList(0, Math.min(limit, found.size()))) node(j, n, r);
    return j.endArr().endObj().b.toString();
  }

  /** One node as `ui find` gives it. */
  static String json(Nodes.Node n) {
    JsonOut j = new JsonOut(256);
    node(j, n, new Rect());
    return j.b.toString();
  }

  private static void node(JsonOut j, Nodes.Node n, Rect r) {
    n.info.getBoundsInScreen(r);
    j.obj().kv("id", n.uiId()).ints("bounds", r.left, r.top, r.right, r.bottom);
    put(j, "text", text(n));
    put(j, "desc", n.description());
    put(j, "hint", n.hint());
    put(j, "resId", resId(n));
    put(j, "testTag", n.testTag());
    j.kv("role", n.role()).key("actions").arr();
    for (String a : n.actions()) j.str(a);
    j.endArr().kv("clickable", n.info.isClickable()).kv("enabled", n.info.isEnabled()).kv("field", n.info.isEditable());
    if (!n.info.isVisibleToUser()) j.kv("offscreen", true);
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
