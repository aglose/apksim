package org.json;

import java.util.Collection;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/** Names with values, in the order they were added. */
public class JSONObject {
  public static final Object NULL = new Object() {
    @Override public boolean equals(Object o) { return o == this || o == null; }
    @Override public int hashCode() { return Objects.hashCode(null); }
    @Override public String toString() { return "null"; }
  };
  private static final Double MINUS_ZERO = -0d;

  final LinkedHashMap<String, Object> values;

  public JSONObject() { values = new LinkedHashMap<>(); }

  public JSONObject(Map copyFrom) {
    this();
    for (Map.Entry<?, ?> entry : ((Map<?, ?>) copyFrom).entrySet()) {
      String key = (String) entry.getKey();
      if (key == null) throw new NullPointerException("key == null");
      values.put(key, wrap(entry.getValue()));
    }
  }

  public JSONObject(JSONTokener readFrom) throws JSONException { values = ((JSONObject) Values.parse(readFrom, JSONObject.class)).values; }
  public JSONObject(String json) throws JSONException { this(new JSONTokener(json)); }

  public JSONObject(JSONObject copyFrom, String[] names) throws JSONException {
    this();
    for (String name : names) {
      Object value = copyFrom.opt(name);
      if (value != null) values.put(name, value);
    }
  }

  private static String name(String name) throws JSONException {
    if (name == null) throw new JSONException("Names must be non-null");
    return name;
  }

  public int length() { return values.size(); }
  public JSONObject put(String name, boolean value) throws JSONException { values.put(name(name), value); return this; }
  public JSONObject put(String name, double value) throws JSONException { values.put(name(name), Values.finite(value)); return this; }
  public JSONObject put(String name, int value) throws JSONException { values.put(name(name), value); return this; }
  public JSONObject put(String name, long value) throws JSONException { values.put(name(name), value); return this; }
  public JSONObject put(String name, Object value) throws JSONException {
    if (value == null) { values.remove(name); return this; }
    if (value instanceof Number n) Values.finite(n.doubleValue());
    values.put(name(name), value);
    return this;
  }
  public JSONObject putOpt(String name, Object value) throws JSONException { return name == null || value == null ? this : put(name, value); }

  public JSONObject accumulate(String name, Object value) throws JSONException {
    Object now = values.get(name(name));
    if (now == null) return put(name, value);
    if (now instanceof JSONArray array) array.checkedPut(value);
    else {
      JSONArray array = new JSONArray();
      array.checkedPut(now);
      array.checkedPut(value);
      values.put(name, array);
    }
    return this;
  }

  public JSONObject append(String name, Object value) throws JSONException {
    Object now = values.get(name(name));
    if (now != null && !(now instanceof JSONArray)) throw new JSONException("Key " + name + " is not a JSONArray");
    JSONArray array = now == null ? new JSONArray() : (JSONArray) now;
    if (now == null) values.put(name, array);
    array.checkedPut(value);
    return this;
  }

  public Object remove(String name) { return values.remove(name); }
  public boolean isNull(String name) { Object value = values.get(name); return value == null || value == NULL; }
  public boolean has(String name) { return values.containsKey(name); }

  public Object get(String name) throws JSONException {
    Object value = values.get(name);
    if (value == null) throw new JSONException("No value for " + name);
    return value;
  }
  public Object opt(String name) { return values.get(name); }

  public boolean getBoolean(String name) throws JSONException {
    Object value = get(name);
    Boolean result = Values.bool(value);
    if (result == null) throw Values.mismatch(name, value, "boolean");
    return result;
  }
  public boolean optBoolean(String name) { return optBoolean(name, false); }
  public boolean optBoolean(String name, boolean fallback) { Boolean result = Values.bool(opt(name)); return result != null ? result : fallback; }

  public double getDouble(String name) throws JSONException {
    Object value = get(name);
    Double result = Values.real(value);
    if (result == null) throw Values.mismatch(name, value, "double");
    return result;
  }
  public double optDouble(String name) { return optDouble(name, Double.NaN); }
  public double optDouble(String name, double fallback) { Double result = Values.real(opt(name)); return result != null ? result : fallback; }

  public int getInt(String name) throws JSONException {
    Object value = get(name);
    Integer result = Values.whole(value);
    if (result == null) throw Values.mismatch(name, value, "int");
    return result;
  }
  public int optInt(String name) { return optInt(name, 0); }
  public int optInt(String name, int fallback) { Integer result = Values.whole(opt(name)); return result != null ? result : fallback; }

  public long getLong(String name) throws JSONException {
    Object value = get(name);
    Long result = Values.wide(value);
    if (result == null) throw Values.mismatch(name, value, "long");
    return result;
  }
  public long optLong(String name) { return optLong(name, 0); }
  public long optLong(String name, long fallback) { Long result = Values.wide(opt(name)); return result != null ? result : fallback; }

  public String getString(String name) throws JSONException { return Values.text(get(name)); }
  public String optString(String name) { return optString(name, ""); }
  public String optString(String name, String fallback) { String result = Values.text(opt(name)); return result != null ? result : fallback; }

  public JSONArray getJSONArray(String name) throws JSONException {
    Object value = get(name);
    if (value instanceof JSONArray array) return array;
    throw Values.mismatch(name, value, "JSONArray");
  }
  public JSONArray optJSONArray(String name) { return opt(name) instanceof JSONArray array ? array : null; }
  public JSONObject getJSONObject(String name) throws JSONException {
    Object value = get(name);
    if (value instanceof JSONObject object) return object;
    throw Values.mismatch(name, value, "JSONObject");
  }
  public JSONObject optJSONObject(String name) { return opt(name) instanceof JSONObject object ? object : null; }

  public JSONArray toJSONArray(JSONArray names) throws JSONException {
    if (names == null || names.length() == 0) return null;
    JSONArray result = new JSONArray();
    for (int i = 0; i < names.length(); i++) result.put(opt(Values.text(names.opt(i))));
    return result;
  }

  public Iterator<String> keys() { return values.keySet().iterator(); }
  public Set<String> keySet() { return values.keySet(); }
  public JSONArray names() { return values.isEmpty() ? null : new JSONArray(values.keySet()); }

  @Override public String toString() {
    try {
      JSONStringer out = new JSONStringer();
      writeTo(out);
      return out.toString();
    } catch (JSONException e) { return null; }
  }
  public String toString(int indentSpaces) throws JSONException {
    JSONStringer out = new JSONStringer(indentSpaces);
    writeTo(out);
    return out.toString();
  }

  void writeTo(JSONStringer out) throws JSONException {
    out.object();
    for (Map.Entry<String, Object> entry : values.entrySet()) out.key(entry.getKey()).value(entry.getValue());
    out.endObject();
  }

  public static String numberToString(Number number) throws JSONException {
    if (number == null) throw new JSONException("Number must be non-null");
    double value = Values.finite(number.doubleValue());
    if (number.equals(MINUS_ZERO)) return "-0";
    long whole = number.longValue();
    return value == (double) whole ? Long.toString(whole) : number.toString();
  }

  public static String quote(String data) {
    if (data == null) return "\"\"";
    JSONStringer out = new JSONStringer();
    out.string(data);
    return out.toString();
  }

  public static Object wrap(Object o) {
    if (o == null) return NULL;
    if (o instanceof JSONArray || o instanceof JSONObject || o == NULL) return o;
    try {
      if (o instanceof Collection) return new JSONArray((Collection) o);
      if (o.getClass().isArray()) return new JSONArray(o);
      if (o instanceof Map) return new JSONObject((Map) o);
      if (o instanceof Boolean || o instanceof Byte || o instanceof Character || o instanceof Double || o instanceof Float || o instanceof Integer
          || o instanceof Long || o instanceof Short || o instanceof String) return o;
      if (o.getClass().getName().startsWith("java.")) return o.toString();
    } catch (Exception ignored) { /* documented: a value that cannot be wrapped is null */ }
    return null;
  }
}
