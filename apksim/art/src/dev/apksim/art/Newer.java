package dev.apksim.art;

import java.util.*;

/**
 * Methods Android's library has and JDK 17, the oldest this engine runs on, has not. Kotlin code compiled for Android 15
 * or later calls List.getFirst and removeLast without knowing it. A newer JDK answers these itself.
 */
final class Newer {
  /** A signature and its place, for reflection. */
  record Method(String owner, String name, String descriptor, boolean isStatic) {}

  private static final String LIST = "Ljava/util/List;", OBJECT = "Ljava/lang/Object;";
  private static final Map<String, Core.Op> OPS = new LinkedHashMap<>();
  static final List<Method> METHODS = new ArrayList<>();

  private static void on(String owner, String name, String desc, boolean isStatic, Core.Op op) {
    if (Core.find(HostApi.type(owner), owner, name, desc, java.lang.invoke.MethodType.fromMethodDescriptorString(desc, null).parameterList().stream()
        .map(Class::descriptorString).toArray(String[]::new)) != null) return;
    OPS.put(owner + "." + name + desc, op);
    METHODS.add(new Method(owner, name, desc, isStatic));
  }

  private static List<?> list(Vm vm, Object self) { return (List<?>) vm.bridge.toHost(self, List.class); }
  @SuppressWarnings("unchecked") private static List<Object> open(Vm vm, Object self) { return (List<Object>) list(vm, self); }
  private static int last(List<?> l) { if (l.isEmpty()) throw new NoSuchElementException(); return l.size() - 1; }

  static {
    on(LIST, "getFirst", "()" + OBJECT, false, (vm, self, a) -> { List<?> l = list(vm, self); last(l); return vm.bridge.toGuest(l.get(0)); });
    on(LIST, "getLast", "()" + OBJECT, false, (vm, self, a) -> { List<?> l = list(vm, self); return vm.bridge.toGuest(l.get(last(l))); });
    on(LIST, "removeFirst", "()" + OBJECT, false, (vm, self, a) -> { List<?> l = list(vm, self); last(l); return vm.bridge.toGuest(l.remove(0)); });
    on(LIST, "removeLast", "()" + OBJECT, false, (vm, self, a) -> { List<?> l = list(vm, self); return vm.bridge.toGuest(l.remove(last(l))); });
    on(LIST, "addFirst", "(" + OBJECT + ")V", false, (vm, self, a) -> { open(vm, self).add(0, vm.bridge.toHost(a[0], Object.class)); return null; });
    on(LIST, "addLast", "(" + OBJECT + ")V", false, (vm, self, a) -> { open(vm, self).add(vm.bridge.toHost(a[0], Object.class)); return null; });
    on(LIST, "reversed", "()" + LIST, false, (vm, self, a) -> new Reversed(open(vm, self)));
    String math = "Ljava/lang/Math;", locale = "Ljava/util/Locale;", string = "Ljava/lang/String;";
    on(math, "clamp", "(JII)I", true, (vm, self, a) -> { order((int) a[1] <= (int) a[2], a[1], a[2]); return (int) Math.min((int) a[2], Math.max((long) a[0], (int) a[1])); });
    on(math, "clamp", "(JJJ)J", true, (vm, self, a) -> { order((long) a[1] <= (long) a[2], a[1], a[2]); return Math.min((long) a[2], Math.max((long) a[0], (long) a[1])); });
    on(math, "clamp", "(FFF)F", true, (vm, self, a) -> {
      float v = Float.intBitsToFloat((int) a[0]), min = Float.intBitsToFloat((int) a[1]), max = Float.intBitsToFloat((int) a[2]);
      order(Float.compare(min, max) <= 0 && min == min && max == max, min, max);
      return Float.floatToRawIntBits(Math.min(max, Math.max(v, min)));
    });
    on(math, "clamp", "(DDD)D", true, (vm, self, a) -> {
      double v = Double.longBitsToDouble((long) a[0]), min = Double.longBitsToDouble((long) a[1]), max = Double.longBitsToDouble((long) a[2]);
      order(Double.compare(min, max) <= 0 && min == min && max == max, min, max);
      return Double.doubleToRawLongBits(Math.min(max, Math.max(v, min)));
    });
    on(locale, "of", "(" + string + ")" + locale, true, (vm, self, a) -> new Locale((String) a[0]));
    on(locale, "of", "(" + string + string + ")" + locale, true, (vm, self, a) -> new Locale((String) a[0], (String) a[1]));
    on(locale, "of", "(" + string + string + string + ")" + locale, true, (vm, self, a) -> new Locale((String) a[0], (String) a[1], (String) a[2]));
  }

  private static void order(boolean ok, Object min, Object max) { if (!ok) throw new IllegalArgumentException(min + " > " + max); }

  /** The answer for a method of this class or of an interface it has. Null when there is none. */
  static Core.Op find(Class<?> owner, String key) {
    if (OPS.isEmpty() || owner == null) return null;
    Core.Op own = OPS.get(owner.descriptorString() + "." + key);
    return own != null || !List.class.isAssignableFrom(owner) ? own : OPS.get(LIST + "." + key);
  }

  private static final class Reversed extends AbstractList<Object> {
    private final List<Object> of;
    Reversed(List<Object> of) { this.of = of; }
    @Override public int size() { return of.size(); }
    @Override public Object get(int i) { return of.get(of.size() - 1 - i); }
    @Override public Object set(int i, Object v) { return of.set(of.size() - 1 - i, v); }
    @Override public void add(int i, Object v) { of.add(of.size() - i, v); }
    @Override public Object remove(int i) { return of.remove(of.size() - 1 - i); }
  }

  private Newer() {}
}
