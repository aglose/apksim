package dev.apksim.net;

import java.util.*;

/** JSON values for the guest WebView bridge and input scripts. */
public final class BrowserJson {
  private BrowserJson() {}

  public static Object parse(String text) { return Json.parse(text); }
  public static String write(Object value) { return Json.write(value); }

  @SuppressWarnings("unchecked")
  public static Map<String, Object> parseObject(String text) {
    try {
      Object v = Json.parse(text);
      if (v instanceof Map<?, ?> m) return (Map<String, Object>) m;
    } catch (IllegalArgumentException | IndexOutOfBoundsException | StackOverflowError malformed) {
      // The messages come from a page. Ignore malformed or deeply nested input.
    }
    return Map.of();
  }

  public static String parseString(String text) {
    try {
      Object v = Json.parse(text);
      if (v instanceof String s) return s;
    } catch (IllegalArgumentException | IndexOutOfBoundsException | StackOverflowError malformed) {
      // Ignore malformed JSON from a page.
    }
    return null;
  }

  public static String quote(CharSequence value) {
    if (value == null) return "null";
    StringBuilder b = new StringBuilder(value.length() + 2);
    appendString(b, value);
    return b.toString();
  }

  public static void appendString(StringBuilder b, CharSequence s) {
    b.append('"');
    for (int i = 0, n = s.length(); i < n; i++) {
      char c = s.charAt(i);
      switch (c) {
        case '"' -> b.append("\\\"");
        case '\\' -> b.append("\\\\");
        case '\b' -> b.append("\\b");
        case '\f' -> b.append("\\f");
        case '\n' -> b.append("\\n");
        case '\r' -> b.append("\\r");
        case '\t' -> b.append("\\t");
        default -> {
          if (c < 0x20 || c == 0x2028 || c == 0x2029) {
            b.append(String.format("\\u%04x", (int) c));
          } else {
            b.append(c);
          }
        }
      }
    }
    b.append('"');
  }

  public static String stringify(Object v) {
    if (v == null) return "null";
    if (v instanceof Boolean b) return b ? "true" : "false";
    if (v instanceof Character c) return quote(c.toString());
    if (v instanceof Number n) {
      double d = n.doubleValue();
      if (!Double.isFinite(d)) return "null";
      return d == Math.rint(d) && Math.abs(d) < 1e15 ? Long.toString((long) d) : Double.toString(d);
    }
    if (v instanceof CharSequence s) return quote(s);
    if (v instanceof List<?> list) {
      StringBuilder b = new StringBuilder("[");
      for (int i = 0; i < list.size(); i++) {
        if (i > 0) b.append(',');
        b.append(stringify(list.get(i)));
      }
      return b.append(']').toString();
    }
    if (v.getClass().isArray()) {
      int n = java.lang.reflect.Array.getLength(v);
      StringBuilder b = new StringBuilder("[");
      for (int i = 0; i < n; i++) {
        if (i > 0) b.append(',');
        b.append(stringify(java.lang.reflect.Array.get(v, i)));
      }
      return b.append(']').toString();
    }
    return "null";
  }

}
