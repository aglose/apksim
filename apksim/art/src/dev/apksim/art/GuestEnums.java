package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.*;

/** Enum, EnumMap and EnumSet. A guest enum has no java.lang.Class for the host collections, only an ordinal. */
final class GuestEnums {
  private static final String ENUM = "Ljava/lang/Enum;", MAP = "Ljava/util/EnumMap;", SET = "Ljava/util/EnumSet;";

  record Value(String name, int ordinal) {
    @Override public String toString() { return name; }
  }

  private static int ordinal(Vm vm, Object value) {
    if (value instanceof Obj o && o.data instanceof Value v) return v.ordinal;
    if (Interpreter.identity(value) instanceof Enum<?> e) return e.ordinal();
    throw new ClassCastException(String.valueOf(value));
  }

  static final class Constants extends TreeSet<Object> implements Vm.Data {
    final Vm vm;
    final String type;
    Constants(Vm vm, String type) {
      super(Comparator.comparingInt(v -> ordinal(vm, v)));
      this.vm = vm;
      this.type = type;
    }
    private boolean member(Object o) { return o != null && vm.isInstance(o, type); }
    @Override public boolean add(Object o) {
      if (!member(Objects.requireNonNull(o))) throw new ClassCastException(vm.type(o) + " != " + type);
      return super.add(o);
    }
    @Override public boolean contains(Object o) { return member(o) && super.contains(o); }
    @Override public boolean remove(Object o) { return member(o) && super.remove(o); }
  }

  static final class Table extends TreeMap<Object, Object> implements Vm.Data {
    final Vm vm;
    final String type;
    Table(Vm vm, String type) {
      super(Comparator.comparingInt(v -> ordinal(vm, v)));
      this.vm = vm;
      this.type = type;
    }
    private boolean member(Object o) { return o != null && vm.isInstance(o, type); }
    @Override public Object put(Object k, Object v) {
      if (!member(Objects.requireNonNull(k))) throw new ClassCastException(vm.type(k) + " != " + type);
      return super.put(k, v);
    }
    @Override public boolean containsKey(Object o) { return member(o) && super.containsKey(o); }
    @Override public Object get(Object o) { return member(o) ? super.get(o) : null; }
    @Override public Object remove(Object o) { return member(o) ? super.remove(o) : null; }
  }

  static String declaring(Vm vm, String type) {
    // A constant with a body is an instance of an anonymous subclass.
    return ENUM.equals(vm.superType(type)) ? type : vm.superType(type);
  }

  /** The declaration-order constants, or null for a class that is not an enum. */
  static Object[] constants(Vm vm, String type) {
    if (!ENUM.equals(vm.superType(type))) return null;
    return (Object[]) vm.callStatic(type, "values", "()[" + type);
  }

  private static Obj set(Constants values) {
    Obj result = new Obj(SET);
    result.data = values;
    return result;
  }

  private static Constants constants(Object self) { return (Constants) ((Obj) self).data; }

  /** Everything else is the interface's own contract, with the constants as plain objects. */
  private static Core.Op plain(Class<?> type, String key) {
    int open = key.indexOf('(');
    String desc = key.substring(open).replace("Ljava/lang/Enum;", "Ljava/lang/Object;");
    String[] params = java.lang.invoke.MethodType.fromMethodDescriptorString(desc, null).parameterList().stream().map(Class::descriptorString).toArray(String[]::new);
    if (key.equals("toString()Ljava/lang/String;")) return (vm, self, a) -> ((Obj) self).data.toString();
    if (key.equals("equals(Ljava/lang/Object;)Z")) return (vm, self, a) -> ((Obj) self).data.equals(HostHooks.collection(vm, a[0])) ? 1 : 0;
    if (key.equals("hashCode()I")) return (vm, self, a) -> ((Obj) self).data.hashCode();
    Core.Op op = Core.find(type, type.descriptorString(), key.substring(0, open), desc, params);
    return op == null ? null : (vm, self, a) -> op.call(vm, self instanceof Obj o ? o.data : self, a);
  }

  static Core.Op set(String name, String key) {
    if (name.equals("clone")) return (vm, self, a) -> { Constants copy = new Constants(vm, constants(self).type); copy.addAll(constants(self)); return set(copy); };
    return switch (name) {
      case "noneOf" -> (vm, self, a) -> set(new Constants(vm, ((Vm.Type) Objects.requireNonNull(a[0])).descriptor()));
      case "allOf" -> (vm, self, a) -> {
        Constants all = new Constants(vm, ((Vm.Type) Objects.requireNonNull(a[0])).descriptor());
        Collections.addAll(all, Objects.requireNonNull(constants(vm, all.type), all.type));
        return set(all);
      };
      case "of" -> (vm, self, a) -> {
        Constants some = new Constants(vm, declaring(vm, vm.type(Objects.requireNonNull(a[0]))));
        for (Object arg : a) if (arg instanceof Object[] rest) Collections.addAll(some, rest); else some.add(arg);
        return set(some);
      };
      case "range" -> (vm, self, a) -> {
        Constants some = new Constants(vm, declaring(vm, vm.type(Objects.requireNonNull(a[0]))));
        int from = ordinal(vm, a[0]), to = ordinal(vm, a[1]);
        if (from > to) throw new IllegalArgumentException(a[0] + " > " + a[1]);
        some.addAll(Arrays.asList(constants(vm, some.type)).subList(from, to + 1));
        return set(some);
      };
      case "complementOf" -> (vm, self, a) -> {
        Constants not = constants(a[0]), rest = new Constants(vm, not.type);
        for (Object c : constants(vm, not.type)) if (!not.contains(c)) rest.add(c);
        return set(rest);
      };
      case "copyOf" -> (vm, self, a) -> {
        if (a[0] instanceof Obj o && o.data instanceof Constants from) {
          Constants copy = new Constants(vm, from.type);
          copy.addAll(from);
          return set(copy);
        }
        Collection<?> from = (Collection<?>) vm.bridge.toHost(Objects.requireNonNull(a[0]), Collection.class);
        if (from.isEmpty()) throw new IllegalArgumentException("Collection is empty");
        Constants copy = null;
        for (Object item : from) {
          Object own = vm.bridge.toGuest(item);
          if (copy == null) copy = new Constants(vm, declaring(vm, vm.type(own)));
          copy.add(own);
        }
        return set(copy);
      };
      default -> plain(java.util.Set.class, key);
    };
  }

  static Core.Op map(String key) {
    return switch (key) {
      case "<init>(Ljava/lang/Class;)V" -> (vm, self, a) -> { ((Obj) self).data = new Table(vm, ((Vm.Type) a[0]).descriptor()); return null; };
      case "<init>(Ljava/util/EnumMap;)V", "<init>(Ljava/util/Map;)V" -> (vm, self, a) -> {
        Object source = a[0] instanceof Obj o && o.data instanceof Table t ? t : vm.bridge.toHost(a[0], Map.class);
        Map<?, ?> from = (Map<?, ?>) source;
        if (!(from instanceof Table) && from.isEmpty()) throw new IllegalArgumentException("Specified map is empty");
        Table copy = new Table(vm, from instanceof Table t ? t.type : declaring(vm, vm.type(vm.bridge.toGuest(from.keySet().iterator().next()))));
        from.forEach((k, v) -> copy.put(vm.bridge.toGuest(k), v));
        ((Obj) self).data = copy;
        return null;
      };
      case "clone()Ljava/util/EnumMap;", "clone()Ljava/lang/Object;" -> (vm, self, a) -> {
        Table from = (Table) ((Obj) self).data, copy = new Table(vm, from.type);
        copy.putAll(from);
        Obj result = new Obj(MAP);
        result.data = copy;
        return result;
      };
      default -> plain(Map.class, key);
    };
  }

  static void install(HostHooks.Table t) {
    t.on(ENUM, "<init>(Ljava/lang/String;I)V", (vm, self, a) -> { ((Obj) self).data = new Value((String) a[0], (int) a[1]); return null; });
    t.on(ENUM, "valueOf(Ljava/lang/Class;Ljava/lang/String;)Ljava/lang/Enum;", (vm, self, a) -> {
      String type = ((Vm.Type) Objects.requireNonNull(a[0], "enumClass == null")).descriptor();
      Objects.requireNonNull(a[1], "name == null");
      Object[] all = constants(vm, type);
      if (all == null) throw new IllegalArgumentException(vm.binaryName(type) + " is not an enum class");
      for (Object v : all) if (a[1].equals(name(v))) return v;
      throw new IllegalArgumentException("No enum constant " + vm.binaryName(type).replace('$', '.') + "." + a[1]);
    });
    t.on(ENUM, "name()Ljava/lang/String;", (vm, self, a) -> name(self));
    t.on(ENUM, "toString()Ljava/lang/String;", (vm, self, a) -> name(self));
    t.on(ENUM, "ordinal()I", (vm, self, a) -> ordinal(vm, self));
    t.on(ENUM, "hashCode()I", (vm, self, a) -> Header.hash(Interpreter.identity(self)));
    t.on(ENUM, "equals(Ljava/lang/Object;)Z", (vm, self, a) -> Interpreter.identity(self) == Interpreter.identity(a[0]) ? 1 : 0);
    for (String arg : new String[]{ENUM, "Ljava/lang/Object;"}) t.on(ENUM, "compareTo(" + arg + ")I", (vm, self, a) -> {
      String mine = declaring(vm, vm.type(self));
      if (!mine.equals(declaring(vm, vm.type(a[0])))) throw new ClassCastException(mine);
      return ordinal(vm, self) - ordinal(vm, a[0]);
    });
    t.on(ENUM, "getDeclaringClass()Ljava/lang/Class;", (vm, self, a) -> vm.classObject(declaring(vm, vm.type(self))));
  }

  private static String name(Object value) {
    if (value instanceof Obj o && o.data instanceof Value v) return v.name;
    return ((Enum<?>) Interpreter.identity(value)).name();
  }
}
