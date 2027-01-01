package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Platform types that only carry values: builders, infos, requests and attribute sets. beans.txt names each
 * type's properties. A type or property that is not listed there stays unsupported.
 *
 * <pre>
 * android/foo/Thing$Builder size=4 title items* : (ILjava/lang/String;)=size,title >android/foo/Thing
 * </pre>
 * A property answers getX, isX, hasX and setX (which returns the object when the signature says so) and the
 * public field x. "=v" is its initial value, "items*" also answers addItem and copies the list on the way out.
 * After the colon each constructor signature names the properties it fills, "-" to ignore one, and ">T" is what
 * build() makes from a copy of the values. "~" after the type compares by value.
 */
final class Beans {
  private record Spec(Map<String, Object> defaults, Map<String, String[]> constructors, String target, boolean value) {}

  private static final Map<String, Object> SPECS = new ConcurrentHashMap<>();

  static {
    try (InputStream in = Beans.class.getResourceAsStream("beans.txt")) {
      for (String line : new String(in.readAllBytes(), StandardCharsets.UTF_8).split("\n")) {
        line = line.strip();
        if (line.isEmpty() || line.startsWith("#")) continue;
        int space = line.indexOf(' ');
        SPECS.put("L" + (space < 0 ? line : line.substring(0, space)) + ";", space < 0 ? "" : line.substring(space + 1));
      }
    } catch (IOException e) {
      throw new UncheckedIOException(e);
    }
  }

  private Beans() {}

  static boolean handles(String type) { return SPECS.containsKey(type); }

  private static Spec spec(String type) {
    Object entry = SPECS.get(type);
    if (!(entry instanceof String line)) return (Spec) entry;
    Map<String, Object> defaults = new LinkedHashMap<>();
    Map<String, String[]> constructors = new HashMap<>();
    String target = null;
    boolean value = false, after = false;
    for (String part : line.split("\\s+")) {
      if (part.isEmpty()) continue;
      if (part.equals(":")) after = true;
      else if (part.equals("~")) value = true;
      else if (part.startsWith(">")) target = "L" + part.substring(1) + ";";
      else if (after) {
        int close = part.indexOf(")=");
        String names = part.substring(close + 2);
        constructors.put("<init>" + part.substring(0, close + 1) + "V", names.isEmpty() ? new String[0] : names.split(","));
      } else {
        int at = part.indexOf('=');
        if (part.endsWith("*")) defaults.put(part.substring(0, part.length() - 1), List.of());
        else defaults.put(at < 0 ? part : part.substring(0, at), at < 0 ? null : literal(part.substring(at + 1)));
      }
    }
    Spec parsed = new Spec(defaults, constructors, target, value);
    SPECS.put(type, parsed);
    return parsed;
  }

  private static Object literal(String text) {
    if (text.startsWith("'")) return text.substring(1);
    if (text.equals("true")) return 1;
    if (text.endsWith("L")) return Long.decode(text.substring(0, text.length() - 1));
    if (text.endsWith("f")) return Float.floatToIntBits(Float.parseFloat(text));
    if (text.endsWith("d")) return Double.doubleToLongBits(Double.parseDouble(text));
    return Long.decode(text).intValue();
  }

  private static String plain(String name) {
    return name.isEmpty() || name.length() > 1 && Character.isUpperCase(name.charAt(1)) ? name
        : Character.toLowerCase(name.charAt(0)) + name.substring(1);
  }

  private static Object copy(Object value) { return value instanceof ArrayList<?> list ? new ArrayList<>(list) : value; }

  /** A property's current value: what was stored, else the listed default, else the type's zero. */
  static Object value(Obj self, String name, String type) {
    synchronized (self) {
      if (self.fields != null && self.fields.containsKey(name)) return self.fields.get(name);
    }
    Spec spec = spec(self.type);
    Object initial = spec == null ? null : spec.defaults.get(name);
    if (initial instanceof List<?>) return new ArrayList<>();
    if (initial == null) return Vm.zero(type);
    return Vm.wide(type) && initial instanceof Integer i ? (Object) i.longValue() : initial;
  }

  static void set(Obj self, String name, Object value) {
    synchronized (self) {
      if (self.fields == null) self.fields = new HashMap<>();
      self.fields.put(name, value);
    }
  }

  /** A new object with these properties: name, value, name, value... */
  static Obj make(Vm vm, String type, Object... values) {
    Obj made = vm.allocate(type);
    for (int i = 0; i < values.length; i += 2) set(made, (String) values[i], values[i + 1]);
    return made;
  }

  /** A copy that shares no list with the original. */
  static Obj copy(Vm vm, Obj self, String type) {
    Obj made = vm.allocate(type);
    made.data = self.data;
    synchronized (self) {
      made.fields = new HashMap<>();
      if (self.fields != null) self.fields.forEach((key, value) -> made.fields.put(key, copy(value)));
    }
    return made;
  }

  private static Map<String, Object> values(Obj self, Spec spec) {
    Map<String, Object> all = new HashMap<>(spec.defaults);
    synchronized (self) { if (self.fields != null) all.putAll(self.fields); }
    all.values().removeIf(v -> v == null || v.equals(0) || v.equals(0L));
    return all;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] args) {
    Spec spec = spec(owner);
    if (spec == null || self == null) return Platform.MISSING;
    if (method.startsWith("<init>")) {
      String[] names = spec.constructors.get(method);
      if (names == null) {
        if (args.length != 0) return Platform.MISSING;
        names = new String[0];
      }
      if (names.length == 1 && names[0].equals("&")) { // copy constructor
        Obj copied = copy(vm, (Obj) Objects.requireNonNull(args[0]), owner);
        self.fields = copied.fields;
        self.data = copied.data;
        return null;
      }
      for (int i = 0; i < names.length; i++) if (!names[i].equals("-")) set(self, names[i], copy(args[i]));
      return null;
    }
    int open = method.indexOf('('), close = method.indexOf(')');
    String name = method.substring(0, open), result = method.substring(close + 1);
    if (args.length == 0) {
      if (spec.target != null && result.equals(spec.target)) return copy(vm, self, spec.target);
      for (String prefix : new String[]{"get", "is", "has", "should", ""}) {
        if (!name.startsWith(prefix)) continue;
        String property = prefix.isEmpty() ? name : plain(name.substring(prefix.length()));
        if (!result.equals("V") && spec.defaults.containsKey(property)) return copy(value(self, property, result));
      }
      if (name.equals("describeContents")) return 0;
      if (spec.value && name.equals("hashCode")) return values(self, spec).hashCode();
      if (name.equals("toString")) return self.type.substring(self.type.lastIndexOf('/') + 1, self.type.length() - 1) + values(self, spec);
      return Platform.MISSING;
    }
    if (args.length != 1) return Platform.MISSING;
    if (spec.value && method.equals("equals(Ljava/lang/Object;)Z"))
      return args[0] instanceof Obj other && other.type.equals(self.type) && values(self, spec).equals(values(other, spec)) ? 1 : 0;
    boolean fluent = result.equals(owner);
    if (!fluent && !result.equals("V")) return Platform.MISSING;
    String property = plain(name.startsWith("set") || name.startsWith("add") ? name.substring(3) : name);
    if (name.startsWith("add")) {
      String list = spec.defaults.containsKey(property + "s") ? property + "s"
          : property.endsWith("y") && spec.defaults.containsKey(property.substring(0, property.length() - 1) + "ies")
          ? property.substring(0, property.length() - 1) + "ies" : property;
      if (!(spec.defaults.get(list) instanceof List<?>)) return Platform.MISSING;
      synchronized (self) {
        List<Object> items = new ArrayList<>((List<?>) value(self, list, "Ljava/util/List;"));
        items.add(args[0]);
        set(self, list, items);
      }
      return fluent ? self : null;
    }
    if (!name.startsWith("set") || !spec.defaults.containsKey(property)) return Platform.MISSING;
    Object value = args[0];
    if (spec.defaults.get(property) instanceof List<?> && value != null && !(value instanceof Object[])) value = list(vm, value);
    set(self, property, value);
    return fluent ? self : null;
  }

  /** The elements of a host or guest collection, in a new list. */
  static ArrayList<Object> list(Vm vm, Object collection) {
    ArrayList<Object> items = new ArrayList<>();
    if (collection == null) return items;
    Object iterator = vm.call(collection, "iterator", "()Ljava/util/Iterator;");
    while ((int) vm.call(iterator, "hasNext", "()Z") != 0) items.add(vm.call(iterator, "next", "()Ljava/lang/Object;"));
    return items;
  }

  static Object get(FieldRef f, Obj self) {
    for (String type = self.type; type != null; type = Hierarchy.parent(type)) {
      Spec spec = spec(type);
      if (spec != null && spec.defaults.containsKey(f.name())) return value(self, f.name(), f.type());
    }
    Spec declared = spec(f.owner());
    if (declared == null || !declared.defaults.containsKey(f.name())) return Platform.MISSING;
    return value(self, f.name(), f.type());
  }

  static boolean put(FieldRef f, Obj self, Object value) {
    if (get(f, self) == Platform.MISSING) return false;
    set(self, f.name(), Vm.reference(f.type()) ? Vm.ref(value) : value);
    return true;
  }
}
