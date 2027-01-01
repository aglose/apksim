package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Binds platform classes to host classes by name. A host class declares the Android methods it supports as
 * ordinary Java methods with the same names and parameter shapes, and DEX calls reach them by name and descriptor.
 * Java's own virtual dispatch then supplies the most derived platform implementation behind a guest's super call.
 * A method the host class lacks fails with the full Android name.
 */
final class Hosts {
  /** State behind one guest object. The constructor of a host class takes the VM and the guest object. */
  interface Peer {}

  /** Give the exact guest descriptor where overloads cannot be told apart by their Java parameters. */
  @java.lang.annotation.Retention(java.lang.annotation.RetentionPolicy.RUNTIME)
  @interface Sig { String value(); }

  /** Mark a helper whose Java shape matches an Android method but means something else. */
  @java.lang.annotation.Retention(java.lang.annotation.RetentionPolicy.RUNTIME)
  @interface Internal {}

  /** The type named by a static call, for a host class that stands for several. It follows the Vm parameter. */
  record Owner(String type) {}

  static final Object NONE = new Object();
  private static final java.util.Set<String> OBJECT = java.util.Set.of("hashCode()I", "equals(Ljava/lang/Object;)Z", "toString()Ljava/lang/String;",
      "getClass()Ljava/lang/Class;", "notify()V", "notifyAll()V", "wait()V", "wait(J)V", "clone()Ljava/lang/Object;", "finalize()V");
  private static final Map<String, Class<?>> HOSTS = new ConcurrentHashMap<>();
  private static final Map<Class<?>, String> NAMES = new ConcurrentHashMap<>();
  private static final Map<Class<?>, Host> SHAPES = new ConcurrentHashMap<>();

  static void host(String type, Class<?> impl) {
    HOSTS.put(type, impl);
    NAMES.putIfAbsent(impl, type);
  }

  static Class<?> of(String type) { return HOSTS.get(type); }

  private static final class Host {
    final Class<?> type;
    final Constructor<?> make;
    /** Only for a method's first call. Those of all hosts are 6 MB, so a quiet app drops them. */
    private volatile Map<String, List<Method>> named;
    final Map<String, Call> calls = new ConcurrentHashMap<>(), statics = new ConcurrentHashMap<>();
    final Map<String, Field> fields = new ConcurrentHashMap<>();

    Host(Class<?> type) {
      this.type = type;
      Constructor<?> found = null;
      for (Constructor<?> c : type.getDeclaredConstructors()) {
        Class<?>[] p = c.getParameterTypes();
        if (p.length == 2 && p[0] == Vm.class && p[1] == Obj.class) found = c;
      }
      if (found != null) found.setAccessible(true);
      make = Modifier.isAbstract(type.getModifiers()) ? null : found;
    }

    /** The methods with a name, the most derived class's first, or null. */
    List<Method> named(String name) {
      Map<String, List<Method>> known = named;
      if (known == null) {
        known = new HashMap<>();
        for (Class<?> c = type; c != null && c != Object.class; c = c.getSuperclass())
          for (Method m : c.getDeclaredMethods()) {
            if (m.isSynthetic() || Modifier.isPrivate(m.getModifiers()) || m.isAnnotationPresent(Internal.class)) continue;
            known.computeIfAbsent(m.getName(), key -> new ArrayList<>()).add(m);
          }
        named = known;
      }
      return known.get(name);
    }
  }

  private record Call(HostCode code, Class<?>[] params, Class<?> result, boolean isStatic, int own) {}
  private static final Call MISSING = new Call(null, null, null, false, 0);

  /** What is only read to find something for the first time, and can be read again. */
  static void trim() { for (Host h : SHAPES.values()) h.named = null; }

  private static Host shape(Class<?> type) { return SHAPES.computeIfAbsent(type, Host::new); }

  private static String[] params(String desc) {
    List<String> out = new ArrayList<>();
    for (int i = 1; desc.charAt(i) != ')';) {
      int start = i;
      while (desc.charAt(i) == '[') i++;
      i = desc.charAt(i) == 'L' ? desc.indexOf(';', i) + 1 : i + 1;
      out.add(desc.substring(start, i));
    }
    return out.toArray(String[]::new);
  }

  // Higher is a better match. Negative rules the overload out.
  private static int fit(Class<?> java, String guest) {
    char kind = guest.charAt(0);
    if (java.isPrimitive()) {
      char want = java.descriptorString().charAt(0);
      return want == kind || want == 'I' && (kind == 'S' || kind == 'B' || kind == 'C') ? 4 : -1;
    }
    if (kind != 'L' && kind != '[') return -1;
    if (java == Object.class) return 1;
    if (java.isArray()) {
      if (kind != '[') return -1;
      if (java == Object[].class) return guest.charAt(1) == 'L' || guest.charAt(1) == '[' ? 2 : -1;
      return java.descriptorString().equals(guest) ? 4 : -1;
    }
    if (java == String.class) return guest.equals("Ljava/lang/String;") ? 4 : -1;
    if (kind == '[') return -1;
    if (java == Obj.class) return guest.startsWith("Ljava/lang/") ? -1 : 2;
    Class<?> host = HOSTS.get(guest);
    if (host != null) return java == host ? 4 : java.isAssignableFrom(host) ? 3 : -1;
    return View.class.isAssignableFrom(java) && guest.startsWith("Landroid/view/View") ? 2 : -1;
  }

  private static int own(Class<?>[] types) {
    return types.length == 0 || types[0] != Vm.class ? 0 : types.length > 1 && types[1] == Owner.class ? 2 : 1;
  }

  private static Call find(Host host, String name, String desc, boolean isStatic) {
    String[] want = params(desc);
    Method best = null;
    int score = -1;
    List<Method> candidates = host.named(name);
    if (candidates != null) for (Method m : candidates) {
      if (Modifier.isStatic(m.getModifiers()) != isStatic) continue;
      Class<?>[] have = m.getParameterTypes();
      int skip = isStatic ? own(have) : 0;
      if (have.length - skip != want.length) continue;
      Sig sig = m.getAnnotation(Sig.class);
      int total = 0;
      if (sig != null) {
        if (!desc.startsWith(sig.value())) continue;
        total = 1000;
      } else for (int i = 0; i < want.length && total >= 0; i++) {
        int fit = fit(have[i + skip], want[i]);
        total = fit < 0 ? -1 : total + fit;
      }
      // Methods come most derived first, so an override wins a tie with what it overrides.
      if (total > score) { best = m; score = total; }
    }
    if (best == null) return MISSING;
    try {
      best.setAccessible(true);
      MethodHandle code = MethodHandles.lookup().unreflect(best).asFixedArity();
      Class<?>[] types = best.getParameterTypes();
      int own = isStatic ? own(types) : 0;
      return new Call(new HostCode(best, code), java.util.Arrays.copyOfRange(types, own, types.length), best.getReturnType(), isStatic, own);
    } catch (IllegalAccessException e) { throw new AssertionError(e); }
  }

  /** Convert a guest value to the Java parameter that receives it. */
  private static Object in(Class<?> java, Object value) {
    if (java.isPrimitive()) {
      if (java == int.class) return value;
      if (java == boolean.class) return (int) value != 0;
      if (java == float.class) return Float.intBitsToFloat((int) value);
      if (java == char.class) return (char) (int) value;
      if (java == double.class) return value instanceof Long bits ? Double.longBitsToDouble(bits) : value;
      return value;
    }
    if (value == null || java == Object.class || java.isInstance(value)) return value;
    if (value instanceof Obj o) {
      if (java == Object.class) return value;
      if (o.data != null && java.isInstance(o.data)) return o.data;
      throw new UnsupportedOperationException("host " + java.getSimpleName() + " from guest " + o.type);
    }
    return value;
  }

  static Object out(Object value, Class<?> type) {
    if (type == void.class || value == null) return null;
    if (value instanceof Boolean b) return b ? 1 : 0;
    if (value instanceof Float f) return Float.floatToRawIntBits(f);
    if (value instanceof Character c) return (int) c;
    if (value instanceof Double d) return Double.doubleToRawLongBits(d);
    if (value instanceof View v) return v.peer;
    if (value instanceof Attached a) return a.peer();
    return value;
  }

  /** A host object that knows its guest object, so that a method can return the host side. */
  interface Attached extends Peer { Obj peer(); }

  static Object invoke(Vm vm, String owner, Obj self, MethodKey called, Object[] a) {
    String name = called.name, desc = called.descriptor;
    Class<?> type = HOSTS.get(owner);
    if (type == null) {
      // A call through an interface or a class nobody hosts, on an object that has a host.
      if (self == null || name.equals("<init>") || !(self.data instanceof Peer) || owner.startsWith("Ljava/")) return NONE;
      type = self.data.getClass();
      if (shape(type).calls.computeIfAbsent(called.text(), key -> find(shape(self.data.getClass()), called.name, desc, false)) == MISSING) return NONE;
    }
    Host host = shape(type);
    if (name.equals("<init>")) {
      if (self.data == null || !type.isInstance(self.data)) {
        if (host.make == null) return NONE;
        try { self.data = host.make.newInstance(vm, self); }
        catch (InvocationTargetException e) { throw sneak(e.getCause()); }
        catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
      }
      name = "init";
    }
    if (self != null) {
      if (!type.isInstance(self.data)) return NONE;
      if (self.data.getClass() != type) host = shape(self.data.getClass());
    }
    boolean isStatic = self == null;
    Host target = host;
    String method = name;
    Call call = (isStatic ? host.statics : host.calls).computeIfAbsent(called.text(), key -> find(target, method, desc, isStatic));
    if (call == MISSING) {
      if (self != null && self.data instanceof Web.Settings) { Object set = Web.setting(vm, self, name, desc, a); if (set != NONE) return set; }
      if (method.equals("init") && desc.equals("()V")) return null;
      if (OBJECT.contains(called.text())) return NONE;
      throw new UnsupportedOperationException(owner + "." + (method.equals("init") ? "<init>" : method) + desc);
    }
    Object[] args = new Object[a.length + (isStatic ? call.own : 1)];
    int p = 0;
    if (!isStatic) args[p++] = self.data;
    else {
      if (call.own > 0) args[p++] = vm;
      if (call.own > 1) args[p++] = new Owner(owner);
    }
    for (int i = 0; i < a.length; i++) args[p++] = in(call.params[i], a[i]);
    try { return out(call.code.call(args), call.result); }
    catch (Throwable t) { throw sneak(t); }
  }

  /** The Java method that invoke would call for this receiver. Null when more than its type decides that. */
  static Method direct(String owner, Obj self, MethodKey called) {
    if (called.name.equals("<init>") || owner.equals(NativeActivity.TYPE)) return null;
    Class<?> type = HOSTS.get(owner);
    if (self == null ? type == null : type != null ? !type.isInstance(self.data) : !(self.data instanceof Peer) || owner.startsWith("Ljava/")) return null;
    Host host = shape(self == null ? type : self.data.getClass());
    Call call = (self == null ? host.statics : host.calls).computeIfAbsent(called.text(), key -> find(host, called.name, called.descriptor, self == null));
    return call == MISSING || call.own > 1 ? null : (Method) call.code.executable();
  }

  @SuppressWarnings("unchecked")
  private static <T extends Throwable> RuntimeException sneak(Throwable t) throws T { throw (T) t; }

  private static Field field(Class<?> type, String name) {
    Host host = shape(type);
    return host.fields.computeIfAbsent(name, key -> {
      for (Class<?> c = type; c != null && c != Object.class; c = c.getSuperclass())
        for (Field f : c.getDeclaredFields())
          if (f.getName().equals(name) && Modifier.isPublic(f.getModifiers())) { f.setAccessible(true); return f; }
      return null;
    });
  }

  /** Read a public field that a host class declares under its Android name, or NONE. */
  static Object get(String owner, Obj receiver, String name) {
    Class<?> type = receiver != null && receiver.data instanceof Peer ? receiver.data.getClass() : HOSTS.get(owner);
    if (type == null) return NONE;
    Field f = field(type, name);
    if (f == null || Modifier.isStatic(f.getModifiers()) != (receiver == null)) return NONE;
    try { return out(f.get(receiver == null ? null : receiver.data), f.getType()); }
    catch (IllegalAccessException e) { throw new AssertionError(e); }
  }

  static boolean put(Obj receiver, String name, Object value) {
    if (receiver == null || !(receiver.data instanceof Peer peer)) return false;
    Field f = field(peer.getClass(), name);
    if (f == null) return false;
    try { f.set(peer, in(f.getType(), f.getType().isPrimitive() ? value : Vm.ref(value))); }
    catch (IllegalAccessException e) { throw new AssertionError(e); }
    return true;
  }

  /** Guest methods that a platform class calls on itself: the guest's override if it has one. */
  static final class Overrides {
    private final Map<MethodKey, Boolean> known = new ConcurrentHashMap<>();
    private static final Map<Vm, Map<String, Overrides>> TYPES = java.util.Collections.synchronizedMap(new java.util.WeakHashMap<>());
    static Overrides of(Vm vm, Obj peer) {
      return TYPES.computeIfAbsent(vm, key -> new ConcurrentHashMap<>()).computeIfAbsent(peer.type, key -> new Overrides());
    }
    boolean has(Vm vm, Obj peer, String name, String desc) {
      if (!Kit.code(peer.type)) return false;
      MethodKey key = vm.key(name, desc);
      Boolean hit = known.get(key);
      if (hit == null) known.put(key, hit = vm.hasMethod(peer, name, desc));
      return hit;
    }
  }
}
