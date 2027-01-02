package dev.apksim.net;

import java.util.LinkedHashMap;
import java.util.Map;

/** Converts offline FCM data and notification fields into the RECEIVE broadcast extras. */
public final class PushPayload {
  private PushPayload() {}

  public static Map<String, String> parse(String text) {
    Map<String, String> out = new LinkedHashMap<>();
    if (text.trim().startsWith("{")) {
      Object value = Json.parse(text);
      if (!(value instanceof Map<?, ?> root)) throw new IllegalArgumentException("Expected JSON object");
      if (root.get("notification") instanceof Map<?, ?> notification) {
        out.put("gcm.n.e", "1");
        copy(notification, "gcm.notification.", out);
      }
      if (root.get("data") instanceof Map<?, ?> data) copy(data, "", out);
      else if (out.isEmpty()) copy(root, "", out);
    } else {
      for (String pair : text.trim().split("\\s+(?=[\\w.-]+=)")) {
        int eq = pair.indexOf('=');
        if (eq > 0) out.put(pair.substring(0, eq), pair.substring(eq + 1));
      }
    }
    if (out.isEmpty()) throw new IllegalArgumentException("usage: push key=value... | push {json}");
    return out;
  }

  private static void copy(Map<?, ?> values, String prefix, Map<String, String> out) {
    values.forEach((key, value) -> {
      String text = value instanceof Double n && n == n.longValue() ? Long.toString(n.longValue()) : String.valueOf(value);
      out.put(prefix + key, text);
    });
  }
}
