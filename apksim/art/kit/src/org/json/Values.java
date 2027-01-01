package org.json;

/** Conversions that JSONObject and JSONArray share. Each gives null when the value has no such form. */
final class Values {
  private Values() {}

  static Boolean bool(Object value) {
    if (value instanceof Boolean b) return b;
    if (value instanceof String s) return "true".equalsIgnoreCase(s) ? Boolean.TRUE : "false".equalsIgnoreCase(s) ? Boolean.FALSE : null;
    return null;
  }

  static Double real(Object value) {
    if (value instanceof Double d) return d;
    if (value instanceof Number n) return n.doubleValue();
    if (value instanceof String s) try { return Double.valueOf(s); } catch (NumberFormatException e) { return null; }
    return null;
  }

  static Integer whole(Object value) {
    if (value instanceof Integer i) return i;
    if (value instanceof Number n) return n.intValue();
    if (value instanceof String s) try { return (int) Double.parseDouble(s); } catch (NumberFormatException e) { return null; }
    return null;
  }

  static Long wide(Object value) {
    if (value instanceof Long l) return l;
    if (value instanceof Number n) return n.longValue();
    if (value instanceof String s) {
      try { return Long.parseLong(s); } catch (NumberFormatException e) { /* it may have a fraction */ }
      try { return (long) Double.parseDouble(s); } catch (NumberFormatException e) { return null; }
    }
    return null;
  }

  static String text(Object value) { return value instanceof String s ? s : value == null ? null : String.valueOf(value); }

  static double finite(double d) throws JSONException {
    if (Double.isInfinite(d) || Double.isNaN(d)) throw new JSONException("Forbidden numeric value: " + d);
    return d;
  }

  static JSONException mismatch(Object where, Object actual, String wanted) {
    if (actual == null) return new JSONException("Value at " + where + " is null.");
    return new JSONException("Value " + actual + " at " + where + " of type " + actual.getClass().getName() + " cannot be converted to " + wanted);
  }

  static JSONException mismatch(Object actual, String wanted) {
    if (actual == null) return new JSONException("Value is null.");
    return new JSONException("Value " + actual + " of type " + actual.getClass().getName() + " cannot be converted to " + wanted);
  }

  static Object parse(JSONTokener from, Class<?> type) throws JSONException {
    Object value = from.nextValue();
    if (!type.isInstance(value)) throw mismatch(value, type.getSimpleName());
    return value;
  }
}
