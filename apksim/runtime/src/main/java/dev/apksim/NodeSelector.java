package dev.apksim;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Which accessibility nodes a selector names (`ui find`; docs/internals/control-commands.md): `key=value` words, all
 * of which a node must meet. A word without a key continues the value before it, as the control channel splits a line
 * at spaces: `text=Add trip` is one value (a run of spaces arrives as one). Text comparisons ignore case.
 */
final class NodeSelector {
  private static final List<String> KEYS = List.of("text", "textContains", "desc", "resId", "testTag", "role", "clickable", "enabled", "field", "visible");
  static final String USAGE = "error: usage: ui find KEY=VALUE... [limit=N] (keys: " + String.join(" ", KEYS) + ")";

  private final Map<String, String> want = new LinkedHashMap<>();
  int limit = 20;

  /** The selector in a[from...]; throws IllegalArgumentException (its message an `error:` answer) for a bad one. */
  static NodeSelector parse(String[] a, int from) {
    NodeSelector s = new NodeSelector();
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

  interface Item {
    String text();
    String description();
    String resource();
    String testTag();
    String role();
    boolean clickable();
    boolean visible();
    boolean enabled();
    boolean editable();
  }

  boolean matches(Item n) {
    return met(n, true) == want.size();
  }

  /** How many of the selector's keys [n] meets (`wait until`'s closest node on a timeout). */
  int met(Item n, boolean shortCircuit) {
    int met = 0;
    for (Map.Entry<String, String> e : want.entrySet()) {
      String v = e.getValue();
      boolean ok = switch (e.getKey()) {
        case "text" -> n.text().equalsIgnoreCase(v);
        case "textContains" -> n.text().toLowerCase(Locale.ROOT).contains(v.toLowerCase(Locale.ROOT));
        case "desc" -> n.description().equalsIgnoreCase(v);
        case "resId" -> {
          String id = n.resource();
          yield id.equals(v) || id.endsWith(":id/" + v) || n.testTag().equals(v);
        }
        case "role" -> n.role().equalsIgnoreCase(v);
        case "clickable" -> n.clickable() == v.equals("true");
        case "visible" -> n.visible() == v.equals("true");
        case "enabled" -> n.enabled() == v.equals("true");
        default -> n.editable() == v.equals("true");  // field
      };
      if (ok) met++;
      else if (shortCircuit) return met;
    }
    return met;
  }

  int keys() {
    return want.size();
  }

}
