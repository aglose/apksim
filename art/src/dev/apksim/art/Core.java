package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.io.*;
import java.lang.invoke.*;
import java.lang.reflect.*;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The boot library: the host JDK's public java.* and javax.* API, reached by method handles that are looked up
 * once per DEX signature. {@link HostApi} says which classes Android also has, {@link HostHooks} replaces the
 * calls that must not reach the host or differ on Android, and {@link Bridge} converts arguments and results.
 */
final class Core {
  /** A resolved boot call. Arguments are interpreter words without the unused halves of wide pairs. */
  interface Op { Object call(Vm vm, Object receiver, Object[] args) throws Throwable; }

  private static final Map<String, Map<String, Op>> OPS = new ConcurrentHashMap<>();
  private static final MethodHandles.Lookup LOOKUP = MethodHandles.publicLookup();

  static String superType(String type) {
    Class<?> c = HostApi.type(type);
    if (c == null) return null;
    for (c = c.getSuperclass(); c != null && HostApi.type(c.descriptorString()) == null; c = c.getSuperclass()) {}
    return c == null ? null : c.descriptorString();
  }

  static String[] interfaces(String type) {
    if (type.startsWith("[")) return new String[]{"Ljava/lang/Cloneable;", "Ljava/io/Serializable;"};
    Class<?> c = HostApi.type(type);
    return c == null ? new String[0] : Arrays.stream(c.getInterfaces()).map(Class::descriptorString)
        .filter(d -> HostApi.type(d) != null).toArray(String[]::new);
  }

  static int modifiers(String type) {
    Class<?> c = HostApi.type(type);
    return c == null ? Modifier.PUBLIC : c.getModifiers();
  }

  static boolean known(String type) { return HostApi.type(type) != null; }

  static boolean isInstance(Object value, String target) {
    Class<?> t = HostApi.boot(target) ? HostApi.type(target) : null;
    return t != null && t.isInstance(value);
  }

  static boolean assignable(String actual, String target) {
    if (!HostApi.boot(target)) return false;
    Class<?> t = HostApi.type(target), a = HostApi.type(actual);
    // A nonpublic implementation class only exists as the descriptor of a value the JDK returned.
    if (a == null && t != null && !HostApi.boot(actual) || a == null && actual.startsWith("Ljava/")) a = implementation(actual);
    return t != null && a != null && t.isAssignableFrom(a);
  }

  private static final Map<String, Object> IMPLEMENTATIONS = new ConcurrentHashMap<>();
  private static Class<?> implementation(String type) {
    Object found = IMPLEMENTATIONS.computeIfAbsent(type, d -> {
      try { return Class.forName(d.substring(1, d.length() - 1).replace('/', '.'), false, Core.class.getClassLoader()); }
      catch (ClassNotFoundException | LinkageError e) { return ""; }
    });
    return found instanceof Class<?> c && c.getClassLoader() == null ? c : null;
  }

  // A guest may supply its own subtype of an interface or open class, but final boot types
  // (notably String) can use real typed arrays for library methods such as String.join.
  static Class<?> arrayComponent(String descriptor) {
    int dimensions = 0;
    while (descriptor.charAt(dimensions) == '[') dimensions++;
    String element = descriptor.substring(dimensions);
    Class<?> c = element.length() == 1 || HostApi.boot(element) ? HostApi.type(element) : null;
    if (c == null || c == void.class || HostApi.redirected(c) || c != Object.class && !Modifier.isFinal(c.getModifiers())) return null;
    for (int i = 0; i < dimensions; i++) c = c.arrayType();
    return c;
  }

  private static Class<?> javaType(String type) {
    Class<?> c = HostApi.type(type);
    if (c == null) throw new UnsupportedOperationException("boot type " + type);
    return c;
  }

  /** The engine's own gap, or for a class only a desktop Java has (java.lang.management) the error Android throws. */
  private static RuntimeException gap(String owner, String what) {
    return owner.startsWith("Ljava/") && !HostApi.onAndroid(owner) && HostApi.type(owner) == null
        ? new Vm.Thrown(new NoClassDefFoundError(owner.substring(1, owner.length() - 1))) : new UnsupportedOperationException(what);
  }

  // ---- fields ----

  private static final Map<String, Object> FIELDS = new ConcurrentHashMap<>();

  /** The handle of a public library field, or null. */
  private static VarHandle handle(String owner, String name, String type) {
    Object found = FIELDS.computeIfAbsent(owner + name + ":" + type, k -> {
      for (Class<?> c = HostApi.type(owner); c != null; c = c.getSuperclass()) {
        List<Class<?>> places = new ArrayList<>();
        allInterfaces(c, places);
        for (Class<?> place : places) for (Field f : place.getDeclaredFields()) {
          if (!f.getName().equals(name) || !f.getType().descriptorString().equals(type)) continue;
          if (!Modifier.isPublic(f.getModifiers()) || !Modifier.isPublic(place.getModifiers())) return "";
          try { return LOOKUP.unreflectVarHandle(f); }
          catch (IllegalAccessException e) { return ""; }
        }
      }
      return "";
    });
    return found instanceof VarHandle h ? h : null;
  }

  static Object field(Vm vm, FieldRef f) {
    Object own = HostHooks.field(vm, f);
    if (own != null) return own;
    VarHandle h = HostApi.boot(f.owner()) ? handle(f.owner(), f.name(), f.type()) : null;
    if (h == null || !h.coordinateTypes().isEmpty()) throw gap(f.owner(), "boot field " + f);
    return vm.bridge.toGuest(h.get(), f.type());
  }

  /** A field a library class declares: public, or protected state such as FilterInputStream.in that a guest
   * subclass sees through its own peer. Null when there is none. */
  static VarHandle libraryField(Vm vm, String owner, String name, String type, Object receiver) {
    String host = HostApi.boot(owner) ? owner : vm.bridge.shape(owner).parent;
    if (host.equals("Ljava/lang/Object;") && !vm.bridge.shape(owner).interfaces.isEmpty() || !host.equals("Ljava/lang/Object;")) {
      VarHandle h = handle(host, name, type);
      if (h == null && receiver == null) for (Class<?> i : vm.bridge.shape(owner).interfaces)
        if ((h = handle(i.descriptorString(), name, type)) != null) break;
      if (h != null) return h.coordinateTypes().size() == (receiver == null ? 0 : 1) ? h : null;
      if (receiver instanceof Obj o && o.data instanceof HostPeer) return vm.bridge.shape(o.type).peers.field(name, type);
    }
    return null;
  }

  static Object getField(Vm vm, VarHandle h, String type, Object receiver) {
    return vm.bridge.toGuest(receiver == null ? h.get() : h.get(fieldOwner(receiver)), type);
  }

  static void putField(Vm vm, VarHandle h, String type, Object receiver, Object value) {
    h.set(fieldOwner(receiver), Vm.reference(type) ? vm.bridge.toHost(Vm.ref(value), h.varType()) : host(value, type));
  }

  private static Object fieldOwner(Object receiver) {
    return receiver instanceof Obj o ? Objects.requireNonNull(Bridge.data(o), "library object is not constructed") : receiver;
  }

  // ---- values ----

  private static Object peer(Object o) {
    return o instanceof Obj obj ? Bridge.value(obj) : o;
  }

  static Object host(Object arg, String type) {
    return switch (type) {
      case "F" -> Float.intBitsToFloat((int) arg);
      case "D" -> Double.longBitsToDouble((long) arg);
      case "Z" -> (int) arg != 0;
      case "B" -> (byte) (int) arg;
      case "S" -> (short) (int) arg;
      case "C" -> (char) (int) arg;
      default -> peer(arg);
    };
  }

  static Object guest(Vm vm, Object value, String ret) {
    if (value == null) return null;
    return switch (ret) {
      case "F" -> Float.floatToRawIntBits((float) value);
      case "D" -> Double.doubleToRawLongBits((double) value);
      case "Z" -> (boolean) value ? 1 : 0;
      case "C" -> (int) (char) value;
      case "B", "S" -> ((Number) value).intValue();
      case "I", "J" -> value;
      default -> vm.bridge.toGuest(value);
    };
  }

  static String throwableText(String type, String message) { return message == null ? type : type + ": " + message; }

  // ---- calls ----

  static Object invoke(Vm vm, String owner, String name, String desc, String[] params, Object receiver, Object[] args) {
    String key = name + desc;
    Op op = resolve(vm, owner, name, desc, key, params, receiver);
    try {
      return op.call(vm, receiver, args);
    } catch (Throwable t) {
      throw vm.bridge.toGuest(t);
    }
  }

  /** Cached per owner and signature, so a caller may keep the answer for a call site with the same receiver type. */
  static Op resolve(Vm vm, String owner, String name, String desc, String key, String[] params, Object receiver) {
    Map<String, Op> known = OPS.computeIfAbsent(owner, k -> new ConcurrentHashMap<>());
    Op op = known.get(key);
    if (op != null) return op;
    op = HostHooks.find(owner, key);
    if (op == null) op = HostHooks.owner(owner, name, desc, params);
    Class<?> c = HostApi.type(owner);
    if (op == null && c != null && !name.equals("<init>")) {
      // A hook on Throwable.getStackTrace also answers for the exceptions that inherit it.
      Class<?> declaring = declaring(c, name, params, desc.substring(desc.indexOf(')') + 1), receiver == null);
      if (declaring != null && declaring != c) {
        String type = declaring.descriptorString();
        op = HostHooks.find(type, key);
        if (op == null && !HostApi.redirected(c)) op = HostHooks.owner(type, name, desc, params);
      }
    }
    if (op == null && c != null && !HostApi.redirected(c)) op = reflect(c, owner, name, desc, params, receiver == null);
    if (op == null) op = Newer.find(c, key);
    if (op == null && receiver != null && !name.equals("<init>")) {
      // The method belongs to an interface of the receiver, e.g. a default method of a guest Comparator.
      String type = vm.type(receiver);
      if (!type.equals(owner)) return resolveInherited(vm, type, name, desc, key, params, receiver);
      op = inherited(vm, type, name, desc, key, params, receiver);
    }
    if (op == null) throw gap(owner, owner + "." + key);
    known.put(key, op);
    return op;
  }

  private static Op resolveInherited(Vm vm, String type, String name, String desc, String key, String[] params, Object receiver) {
    Map<String, Op> known = OPS.computeIfAbsent(type, k -> new ConcurrentHashMap<>());
    Op op = known.get(key);
    if (op == null) {
      op = inherited(vm, type, name, desc, key, params, receiver);
      if (op == null) throw new UnsupportedOperationException(type + "." + key);
      known.put(key, op);
    }
    return op;
  }

  private static Op inherited(Vm vm, String type, String name, String desc, String key, String[] params, Object receiver) {
    List<Class<?>> places = new ArrayList<>();
    if (receiver instanceof Obj) {
      Bridge.Shape shape = vm.bridge.shape(type);
      places.addAll(shape.interfaces);
      places.add(shape.base);
      Class<?> parent = HostApi.type(shape.parent);
      if (parent != null) places.add(parent);
    } else {
      // The JDK often returns nonpublic implementations. Their public contract keeps them usable.
      for (Class<?> c = receiver.getClass(); c != null; c = c.getSuperclass()) {
        places.add(c);
        for (Class<?> i : c.getInterfaces()) allInterfaces(i, places);
      }
    }
    for (Class<?> place : places) {
      String owner = place.descriptorString();
      if (HostApi.type(owner) != place) continue;
      Op op = HostHooks.find(owner, key);
      if (op == null) op = HostHooks.owner(owner, name, desc, params);
      if (op == null && !HostApi.redirected(place)) op = reflect(place, owner, name, desc, params, false);
      if (op == null) op = Newer.find(place, key);
      if (op != null) return op;
    }
    return null;
  }

  private static void allInterfaces(Class<?> i, List<Class<?>> out) {
    if (out.contains(i)) return;
    out.add(i);
    for (Class<?> parent : i.getInterfaces()) allInterfaces(parent, out);
  }

  /** The JDK's own implementation, for a hook that only adds to it. */
  static Op library(Class<?> c, String owner, String name, String desc) {
    java.lang.invoke.MethodType type = java.lang.invoke.MethodType.fromMethodDescriptorString(desc, Core.class.getClassLoader());
    String[] params = type.parameterList().stream().map(Class::descriptorString).toArray(String[]::new);
    Op op = reflect(c, owner, name, desc, params, !name.equals("<init>"));
    if (op == null) op = reflect(c, owner, name, desc, params, false);
    return Objects.requireNonNull(op, owner + "." + name + desc);
  }

  static Op find(Class<?> c, String owner, String name, String desc, String[] params) {
    Op op = c == null ? null : reflect(c, owner, name, desc, params, !name.equals("<init>"));
    return op != null || c == null ? op : reflect(c, owner, name, desc, params, false);
  }

  private static Op reflect(Class<?> c, String owner, String name, String desc, String[] params, boolean isStatic) {
    Class<?>[] signature = new Class<?>[params.length];
    for (int i = 0; i < params.length; i++) signature[i] = HostApi.type(params[i]);
    if (Arrays.asList(signature).contains(null)) return null;
    String ret = desc.substring(desc.indexOf(')') + 1);
    String key = name + desc;
    try {
      if (name.equals("<init>")) {
        Constructor<?> ctor = c.getDeclaredConstructor(signature);
        if ((ctor.getModifiers() & (Modifier.PUBLIC | Modifier.PROTECTED)) == 0) return null;
        MethodHandle h = Modifier.isPublic(ctor.getModifiers()) && !Modifier.isAbstract(c.getModifiers())
            ? LOOKUP.unreflectConstructor(ctor) : null;
        return new New(owner, desc, h == null ? null : new HostCode(ctor, h), params, signature, Throwable.class.isAssignableFrom(c));
      }
      Class<?> returns = HostApi.type(ret);
      if (returns == null) return null;
      Method m = method(c, name, signature, ret, isStatic);
      if (m == null) return null;
      // Looked up through c: the method may be inherited from a nonpublic class (StringBuilder.length).
      MethodType type = MethodType.methodType(m.getReturnType(), signature);
      MethodHandle h = !Modifier.isPublic(m.getModifiers()) ? null
          : isStatic ? LOOKUP.findStatic(c, name, type) : LOOKUP.findVirtual(c, name, type);
      return new Call(c, key, h == null ? null : new HostCode(m, h), params, signature, ret, isStatic);
    } catch (NoSuchMethodException | IllegalAccessException missing) {
      return null;
    }
  }

  private static Class<?> declaring(Class<?> c, String name, String[] params, String ret, boolean isStatic) {
    Class<?>[] signature = new Class<?>[params.length];
    for (int i = 0; i < params.length; i++) if ((signature[i] = HostApi.type(params[i])) == null) return null;
    Method m = HostApi.type(ret) == null ? null : method(c, name, signature, ret, isStatic);
    return m == null ? null : m.getDeclaringClass();
  }

  // Older DEX files name return types the JDK has since narrowed (Buffer.flip). Both methods exist in a
  // class then, so the exact descriptor decides. A protected method is for guest subclasses.
  static Method method(Class<?> c, String name, Class<?>[] signature, String ret, boolean isStatic) {
    Method wider = null;
    for (Method m : c.getMethods()) {
      if (!m.getName().equals(name) || Modifier.isStatic(m.getModifiers()) != isStatic || !Arrays.equals(m.getParameterTypes(), signature)) continue;
      if (m.getReturnType().descriptorString().equals(ret)) return m;
      if (HostApi.type(ret).isAssignableFrom(m.getReturnType())) wider = m;
    }
    if (wider != null) return wider;
    for (Class<?> k = c; k != null && !isStatic; k = k.getSuperclass()) {
      for (Method m : k.getDeclaredMethods())
        if (m.getName().equals(name) && Modifier.isProtected(m.getModifiers()) && !Modifier.isStatic(m.getModifiers())
            && Arrays.equals(m.getParameterTypes(), signature) && m.getReturnType().descriptorString().equals(ret)) return m;
    }
    return null;
  }

  /** Runs a library constructor and leaves the result behind the object new-instance made. */
  private record New(String owner, String descriptor, HostCode plain, String[] params, Class<?>[] signature, boolean throwable) implements Op {
    public Object call(Vm vm, Object receiver, Object[] args) throws Throwable {
      Obj self = (Obj) receiver;
      Object[] values = convert(vm, params, signature, args, 0);
      Object made = null;
      if (throwable || !self.type.equals(owner)) made = vm.bridge.construct(self, descriptor, values);
      if (made == null) {
        // The guest class adds nothing the library could call (or the class has no constructor to derive from).
        if (plain == null) throw new UnsupportedOperationException("abstract library class " + owner);
        made = plain.call(values);
      }
      self.data = made;
      if (throwable) vm.stack.note(self);
      return null;
    }
  }

  private static Object[] convert(Vm vm, String[] params, Class<?>[] signature, Object[] args, int offset) {
    Object[] values = new Object[args.length + offset];
    for (int i = 0; i < args.length; i++) {
      Class<?> want = signature[i];
      values[i + offset] = want.isPrimitive() ? host(args[i], params[i]) : vm.bridge.toHost(args[i], want);
    }
    return values;
  }

  private record Call(Class<?> owner, String key, HostCode handle, String[] params, Class<?>[] signature, String ret,
                      boolean isStatic) implements Op {
    public Object call(Vm vm, Object receiver, Object[] args) throws Throwable {
      Object result;
      Object[] values = convert(vm, params, signature, args, isStatic ? 0 : 1);
      // equals is the one place where a collection inspects an Object as a List, Set or Map.
      if (!isStatic && args.length == 1 && args[0] instanceof Obj other && key.equals("equals(Ljava/lang/Object;)Z")
          && values[1] == other) values[1] = Objects.requireNonNullElse(vm.bridge.peer(other), other);
      if (isStatic) result = handle.call(values);
      else {
        Object target = receiver instanceof Obj o ? target(vm, o) : receiver;
        values[0] = target;
        PeerClass.Entry e = null;
        PeerClass type = null;
        if (target instanceof HostPeer && receiver instanceof Obj o) {
          // Dispatch already found no guest override, so this is the library's own method (or super.method()).
          type = vm.bridge.shape(o.type).peers;
          e = type.entry(key);
        }
        if (e != null) result = vm.bridge.parent((HostPeer) target, type, e, Arrays.copyOfRange(values, 1, values.length));
        else if (handle != null) result = handle.call(values);
        else throw new UnsupportedOperationException(owner.descriptorString() + "." + key);
        if (result == target && Vm.reference(ret)) return receiver;
      }
      for (int i = 0; i < args.length; i++)
        if (args[i] instanceof Object[] a && values[isStatic ? i : i + 1] != a) vm.bridge.copyBack(a, values[isStatic ? i : i + 1]);
      return guest(vm, result, ret);
    }

    private Object target(Vm vm, Obj o) {
      Object target = vm.bridge.peer(o);
      if (owner.isInstance(target)) return target;
      if (target == null && Bridge.data(o) == null) throw new UnsupportedOperationException(o.type + "." + key + " before its library constructor");
      return vm.bridge.toHost(o, owner);
    }
  }
}
