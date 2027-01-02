package org.json;

import java.util.ArrayList;
import java.util.List;

/** Writes one JSON value step by step. */
public class JSONStringer {
  private enum Scope { EMPTY_ARRAY, ARRAY, EMPTY_OBJECT, KEY, OBJECT, NULL }

  final StringBuilder out = new StringBuilder();
  private final List<Scope> stack = new ArrayList<>();
  private final String indent;

  public JSONStringer() { indent = null; }
  JSONStringer(int spaces) { indent = " ".repeat(spaces); }

  public JSONStringer array() throws JSONException { return open(Scope.EMPTY_ARRAY, "["); }
  public JSONStringer endArray() throws JSONException { return close(Scope.EMPTY_ARRAY, Scope.ARRAY, "]"); }
  public JSONStringer object() throws JSONException { return open(Scope.EMPTY_OBJECT, "{"); }
  public JSONStringer endObject() throws JSONException { return close(Scope.EMPTY_OBJECT, Scope.OBJECT, "}"); }

  private JSONStringer open(Scope empty, String bracket) throws JSONException {
    if (stack.isEmpty() && out.length() > 0) throw new JSONException("Nesting problem: multiple top-level roots");
    beforeValue();
    stack.add(empty);
    out.append(bracket);
    return this;
  }

  private JSONStringer close(Scope empty, Scope full, String bracket) throws JSONException {
    Scope now = top();
    if (now != full && now != empty) throw new JSONException("Nesting problem");
    stack.remove(stack.size() - 1);
    if (now == full) line();
    out.append(bracket);
    return this;
  }

  private Scope top() throws JSONException {
    if (stack.isEmpty()) throw new JSONException("Nesting problem");
    return stack.get(stack.size() - 1);
  }
  private void top(Scope scope) { stack.set(stack.size() - 1, scope); }

  public JSONStringer value(Object value) throws JSONException {
    if (stack.isEmpty()) throw new JSONException("Nesting problem");
    if (value instanceof JSONArray array) { array.writeTo(this); return this; }
    if (value instanceof JSONObject object) { object.writeTo(this); return this; }
    beforeValue();
    if (value == null || value instanceof Boolean || value == JSONObject.NULL) out.append(value);
    else if (value instanceof Number n) out.append(JSONObject.numberToString(n));
    else string(value.toString());
    return this;
  }
  public JSONStringer value(boolean value) throws JSONException { return plain(String.valueOf(value)); }
  public JSONStringer value(double value) throws JSONException { return plain(JSONObject.numberToString(value)); }
  public JSONStringer value(long value) throws JSONException { return plain(Long.toString(value)); }
  private JSONStringer plain(String text) throws JSONException {
    if (stack.isEmpty()) throw new JSONException("Nesting problem");
    beforeValue();
    out.append(text);
    return this;
  }

  void string(String value) {
    out.append('"');
    for (int i = 0; i < value.length(); i++) {
      char c = value.charAt(i);
      switch (c) {
        case '"': case '\\': case '/': out.append('\\').append(c); break;
        case '\t': out.append("\\t"); break;
        case '\b': out.append("\\b"); break;
        case '\n': out.append("\\n"); break;
        case '\r': out.append("\\r"); break;
        case '\f': out.append("\\f"); break;
        default:
          if (c <= 0x1f) {
            out.append("\\u00").append(Character.forDigit(c >> 4, 16)).append(Character.forDigit(c & 15, 16));
          } else out.append(c);
      }
    }
    out.append('"');
  }

  private void line() {
    if (indent == null) return;
    out.append('\n');
    for (int i = 0; i < stack.size(); i++) out.append(indent);
  }

  public JSONStringer key(String name) throws JSONException {
    if (name == null) throw new JSONException("Names must be non-null");
    Scope now = top();
    if (now == Scope.OBJECT) out.append(',');
    else if (now != Scope.EMPTY_OBJECT) throw new JSONException("Nesting problem");
    line();
    top(Scope.KEY);
    string(name);
    return this;
  }

  private void beforeValue() throws JSONException {
    if (stack.isEmpty()) return;
    switch (top()) {
      case EMPTY_ARRAY: top(Scope.ARRAY); line(); break;
      case ARRAY: out.append(','); line(); break;
      case KEY: out.append(indent == null ? ":" : ": "); top(Scope.OBJECT); break;
      case NULL: break;
      default: throw new JSONException("Nesting problem");
    }
  }

  @Override public String toString() { return out.length() == 0 ? null : out.toString(); }
}
