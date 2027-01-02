package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.LinkedHashMap;
import java.util.Map;

/** android.content.ContentValues: column names and values, converted on reading as Android converts them. */
record GuestValues(Map<String, Object> map) implements Vm.Data {
  static final String TYPE = "Landroid/content/ContentValues;";

  static GuestValues of(Object values) { return values == null ? null : (GuestValues) ((Obj) values).data; }

  static Obj make(Vm vm, Map<String, Object> values) {
    Obj out = vm.allocate(TYPE);
    out.data = new GuestValues(new LinkedHashMap<>(values));
    return out;
  }

  private static Object number(String kind, Object value) {
    try {
      if (value instanceof Number n) return switch (kind) {
        case "getAsLong" -> n.longValue();
        case "getAsInteger" -> n.intValue();
        case "getAsShort" -> n.shortValue();
        case "getAsByte" -> n.byteValue();
        case "getAsDouble" -> n.doubleValue();
        default -> n.floatValue();
      };
      if (!(value instanceof CharSequence)) return null;
      String text = value.toString();
      return switch (kind) {
        case "getAsLong" -> Long.valueOf(text);
        case "getAsInteger" -> Integer.valueOf(text);
        case "getAsShort" -> Short.valueOf(text);
        case "getAsByte" -> Byte.valueOf(text);
        case "getAsDouble" -> Double.valueOf(text);
        default -> Float.valueOf(text);
      };
    } catch (NumberFormatException e) { return null; }
  }

  static Object call(Vm vm, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    if (name.equals("<init>")) {
      self.data = new GuestValues(new LinkedHashMap<>(a.length == 1 && a[0] instanceof Obj from ? of(from).map : Map.of()));
      return null;
    }
    Map<String, Object> map = of(self).map;
    switch (name) {
      case "put" -> map.put((String) a[0], Interpreter.identity(a[1]));
      case "putObject" -> map.put((String) a[0], Interpreter.identity(a[1]));
      case "putNull" -> map.put((String) a[0], null);
      case "putAll" -> map.putAll(of(a[0]).map);
      case "clear" -> map.clear();
      case "remove" -> map.remove(a[0]);
      case "size" -> { return map.size(); }
      case "isEmpty" -> { return map.isEmpty() ? 1 : 0; }
      case "containsKey" -> { return map.containsKey(a[0]) ? 1 : 0; }
      case "get" -> { return Interpreter.boxed(map.get(a[0])); }
      case "getAsString" -> { return map.get(a[0]) == null ? null : map.get(a[0]).toString(); }
      case "getAsByteArray" -> { return map.get(a[0]) instanceof byte[] bytes ? bytes : null; }
      case "getAsBoolean" -> {
        Object value = map.get(a[0]);
        return Interpreter.boxed(value instanceof Boolean || value == null ? value : value instanceof Number n ? (Object) (n.intValue() != 0)
            : value instanceof CharSequence text ? (Object) ("true".equalsIgnoreCase(text.toString()) || "1".contentEquals(text)) : null);
      }
      case "getAsLong", "getAsInteger", "getAsShort", "getAsByte", "getAsDouble", "getAsFloat" -> { return Interpreter.boxed(number(name, map.get(a[0]))); }
      case "keySet" -> { return map.keySet(); }
      case "valueSet" -> { return map.entrySet(); }
      case "describeContents" -> { return 0; }
      case "equals" -> { return a[0] instanceof Obj other && other.data instanceof GuestValues v && v.map.equals(map) ? 1 : 0; }
      case "hashCode" -> { return map.hashCode(); }
      case "toString" -> {
        StringBuilder out = new StringBuilder();
        map.forEach((key, value) -> out.append(out.isEmpty() ? "" : " ").append(key).append('=').append(value));
        return out.toString();
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
