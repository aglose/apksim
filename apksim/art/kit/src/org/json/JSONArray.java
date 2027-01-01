package org.json;

import java.lang.reflect.Array;
import java.util.ArrayList;
import java.util.Collection;
import java.util.List;

/** Values in order. */
public class JSONArray {
  private final List<Object> values;

  public JSONArray() { values = new ArrayList<>(); }
  public JSONArray(Collection copyFrom) {
    this();
    if (copyFrom != null) for (Object value : copyFrom) values.add(JSONObject.wrap(value));
  }
  public JSONArray(JSONTokener readFrom) throws JSONException { values = ((JSONArray) Values.parse(readFrom, JSONArray.class)).values; }
  public JSONArray(String json) throws JSONException { this(new JSONTokener(json)); }
  public JSONArray(Object array) throws JSONException {
    if (!array.getClass().isArray()) throw new JSONException("Not a primitive array: " + array.getClass());
    int length = Array.getLength(array);
    values = new ArrayList<>(length);
    for (int i = 0; i < length; i++) values.add(JSONObject.wrap(Array.get(array, i)));
  }

  public int length() { return values.size(); }
  public JSONArray put(boolean value) { values.add(value); return this; }
  public JSONArray put(double value) throws JSONException { values.add(Values.finite(value)); return this; }
  public JSONArray put(int value) { values.add(value); return this; }
  public JSONArray put(long value) { values.add(value); return this; }
  public JSONArray put(Object value) { values.add(value); return this; }
  void checkedPut(Object value) throws JSONException {
    if (value instanceof Number n) Values.finite(n.doubleValue());
    values.add(value);
  }
  public JSONArray put(int index, boolean value) throws JSONException { return put(index, (Boolean) value); }
  public JSONArray put(int index, double value) throws JSONException { return put(index, (Double) value); }
  public JSONArray put(int index, int value) throws JSONException { return put(index, (Integer) value); }
  public JSONArray put(int index, long value) throws JSONException { return put(index, (Long) value); }
  public JSONArray put(int index, Object value) throws JSONException {
    if (value instanceof Number n) Values.finite(n.doubleValue());
    while (values.size() <= index) values.add(null);
    values.set(index, value);
    return this;
  }

  public boolean isNull(int index) { Object value = opt(index); return value == null || value == JSONObject.NULL; }
  public Object get(int index) throws JSONException {
    if (index < 0 || index >= values.size()) throw new JSONException("Index " + index + " out of range [0.." + values.size() + ")");
    Object value = values.get(index);
    if (value == null) throw new JSONException("Value at " + index + " is null.");
    return value;
  }
  public Object opt(int index) { return index < 0 || index >= values.size() ? null : values.get(index); }
  public Object remove(int index) { return index < 0 || index >= values.size() ? null : values.remove(index); }

  public boolean getBoolean(int index) throws JSONException {
    Object value = get(index);
    Boolean result = Values.bool(value);
    if (result == null) throw Values.mismatch(index, value, "boolean");
    return result;
  }
  public boolean optBoolean(int index) { return optBoolean(index, false); }
  public boolean optBoolean(int index, boolean fallback) { Boolean result = Values.bool(opt(index)); return result != null ? result : fallback; }
  public double getDouble(int index) throws JSONException {
    Object value = get(index);
    Double result = Values.real(value);
    if (result == null) throw Values.mismatch(index, value, "double");
    return result;
  }
  public double optDouble(int index) { return optDouble(index, Double.NaN); }
  public double optDouble(int index, double fallback) { Double result = Values.real(opt(index)); return result != null ? result : fallback; }
  public int getInt(int index) throws JSONException {
    Object value = get(index);
    Integer result = Values.whole(value);
    if (result == null) throw Values.mismatch(index, value, "int");
    return result;
  }
  public int optInt(int index) { return optInt(index, 0); }
  public int optInt(int index, int fallback) { Integer result = Values.whole(opt(index)); return result != null ? result : fallback; }
  public long getLong(int index) throws JSONException {
    Object value = get(index);
    Long result = Values.wide(value);
    if (result == null) throw Values.mismatch(index, value, "long");
    return result;
  }
  public long optLong(int index) { return optLong(index, 0); }
  public long optLong(int index, long fallback) { Long result = Values.wide(opt(index)); return result != null ? result : fallback; }
  public String getString(int index) throws JSONException { return Values.text(get(index)); }
  public String optString(int index) { return optString(index, ""); }
  public String optString(int index, String fallback) { String result = Values.text(opt(index)); return result != null ? result : fallback; }
  public JSONArray getJSONArray(int index) throws JSONException {
    Object value = get(index);
    if (value instanceof JSONArray array) return array;
    throw Values.mismatch(index, value, "JSONArray");
  }
  public JSONArray optJSONArray(int index) { return opt(index) instanceof JSONArray array ? array : null; }
  public JSONObject getJSONObject(int index) throws JSONException {
    Object value = get(index);
    if (value instanceof JSONObject object) return object;
    throw Values.mismatch(index, value, "JSONObject");
  }
  public JSONObject optJSONObject(int index) { return opt(index) instanceof JSONObject object ? object : null; }

  public JSONObject toJSONObject(JSONArray names) throws JSONException {
    int length = names == null ? 0 : Math.min(names.length(), values.size());
    if (length == 0) return null;
    JSONObject result = new JSONObject();
    for (int i = 0; i < length; i++) result.put(Values.text(names.opt(i)), opt(i));
    return result;
  }

  public String join(String separator) throws JSONException {
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < values.size(); i++) {
      if (i > 0) out.append(separator);
      Object value = values.get(i);
      out.append(value == null || value == JSONObject.NULL ? "null" : value instanceof String s ? JSONObject.quote(s)
          : value instanceof Number n ? JSONObject.numberToString(n) : value.toString());
    }
    return out.toString();
  }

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
    out.array();
    for (Object value : values) out.value(value);
    out.endArray();
  }

  @Override public boolean equals(Object o) { return o instanceof JSONArray other && other.values.equals(values); }
  @Override public int hashCode() { return values.hashCode(); }
}
