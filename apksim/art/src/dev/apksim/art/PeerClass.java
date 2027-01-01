package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * One generated class per JDK superclass and interface set, shared by every guest class of that shape. The
 * bodies have no branches (box the arguments, call {@link #dispatch}, unbox the answer), so they need no
 * stack maps and this file is the whole class writer. No guest name or bytecode reaches the JVM's class loader.
 */
final class PeerClass {
  /** A method the JDK may call on a peer. */
  static final class Entry {
    final String name, descriptor, key;
    final String[] params;
    final String ret;
    final Class<?> declaring, returns;
    final boolean isAbstract;
    volatile MethodHandle parent;
    Entry(Method m) {
      name = m.getName();
      MethodType type = MethodType.methodType(m.getReturnType(), m.getParameterTypes());
      descriptor = type.descriptorString();
      key = name + descriptor;
      params = type.parameterList().stream().map(Class::descriptorString).toArray(String[]::new);
      ret = m.getReturnType().descriptorString();
      declaring = m.getDeclaringClass();
      returns = m.getReturnType();
      isAbstract = Modifier.isAbstract(m.getModifiers());
    }
  }

  private static final Map<List<Class<?>>, PeerClass> CACHE = new ConcurrentHashMap<>();
  private static final String HERE = "dev/apksim/art/";
  private static final MethodHandles.Lookup LOOKUP = MethodHandles.lookup();
  private static int serial;

  final Class<?> type, base;
  final Entry[] entries;
  private final List<Class<?>> interfaces;
  private final Map<String, Integer> index = new HashMap<>();
  /** Protected final methods, such as AbstractQueuedSynchronizer.setState: a subclass calls them but has no say in them. */
  private final Map<String, Entry> fixed = new HashMap<>();
  private final Map<String, MethodHandle> constructors = new ConcurrentHashMap<>();
  private final MethodHandles.Lookup inside;

  static PeerClass of(Class<?> base, Collection<Class<?>> interfaces) {
    List<Class<?>> key = new ArrayList<>(interfaces);
    key.sort(Comparator.comparing(Class::getName));
    key.add(0, base);
    PeerClass known = CACHE.get(key);
    if (known != null) return known;
    synchronized (PeerClass.class) {
      known = CACHE.get(key);
      if (known == null) CACHE.put(key, known = new PeerClass(base, key.subList(1, key.size())));
      return known;
    }
  }

  private PeerClass(Class<?> base, List<Class<?>> interfaces) {
    this.base = base;
    this.interfaces = interfaces;
    entries = methods();
    for (int i = 0; i < entries.length; i++) index.put(entries[i].key, i);
    List<Constructor<?>> ctors = new ArrayList<>();
    for (Constructor<?> c : base.getDeclaredConstructors())
      if ((c.getModifiers() & (Modifier.PUBLIC | Modifier.PROTECTED)) != 0 && usable(c.getParameterTypes())) ctors.add(c);
    try {
      type = LOOKUP.defineClass(new Writer(HERE + "HostPeer$" + ++serial).write(ctors));
      inside = MethodHandles.privateLookupIn(type, LOOKUP);
      inside.findStaticVarHandle(type, "apksim$class", PeerClass.class).set(this);
      for (Constructor<?> c : ctors) {
        MethodType shape = MethodType.methodType(void.class, c.getParameterTypes());
        constructors.put(shape.descriptorString(), inside.findConstructor(type, shape.insertParameterTypes(0, Vm.class, Vm.Obj.class)));
      }
    } catch (ReflectiveOperationException | IOException e) {
      throw new IllegalStateException("cannot derive from " + base + " " + interfaces, e);
    }
  }

  static MethodHandle spread(MethodHandle h, int count) {
    return h.asFixedArity().asType(h.type().generic().changeReturnType(Object.class)).asSpreader(Object[].class, count);
  }

  private static boolean usable(Class<?>[] types) {
    for (Class<?> t : types) {
      while (t.isArray()) t = t.componentType();
      if (!t.isPrimitive() && !Modifier.isPublic(t.getModifiers())) return false;
    }
    return true;
  }

  private Entry[] methods() {
    Map<String, Entry> found = new LinkedHashMap<>();
    Set<String> closed = new HashSet<>();
    for (Class<?> c = base; c != null; c = c.getSuperclass()) {
      for (Method m : c.getDeclaredMethods()) {
        int flags = m.getModifiers();
        if ((flags & (Modifier.PUBLIC | Modifier.PROTECTED)) == 0 || Modifier.isStatic(flags)) continue;
        // Overriding finalize would put every peer on the finalizer queue.
        if (m.getName().equals("finalize") && m.getParameterCount() == 0) continue;
        if (c == Object.class && m.getName().equals("clone")) continue;
        Entry e = new Entry(m);
        if (Modifier.isFinal(flags) || !usable(m.getParameterTypes()) || !usable(new Class<?>[]{m.getReturnType()})) {
          closed.add(e.key);
          if (Modifier.isFinal(flags) && Modifier.isProtected(flags)) fixed.putIfAbsent(e.key, e);
        }
        else if (!closed.contains(e.key)) found.putIfAbsent(e.key, e);
      }
    }
    Set<Class<?>> all = new LinkedHashSet<>();
    for (Class<?> i : interfaces) collect(i, all);
    for (Class<?> c = base; c != null; c = c.getSuperclass()) for (Class<?> i : c.getInterfaces()) collect(i, all);
    for (Class<?> i : all) {
      for (Method m : i.getDeclaredMethods()) {
        if (!Modifier.isPublic(m.getModifiers()) || Modifier.isStatic(m.getModifiers())) continue;
        Entry e = new Entry(m);
        Entry other = found.get(e.key);
        if (!closed.contains(e.key) && (other == null || other.isAbstract && !e.isAbstract)) found.put(e.key, e);
      }
    }
    return found.values().toArray(Entry[]::new);
  }

  private static void collect(Class<?> i, Set<Class<?>> out) {
    if (out.add(i)) for (Class<?> parent : i.getInterfaces()) collect(parent, out);
  }

  private final Map<String, Object> fields = new ConcurrentHashMap<>();
  /** A protected instance field of a library superclass. The handle only accepts peers of this class. */
  java.lang.invoke.VarHandle field(String name, String descriptor) {
    Object found = fields.computeIfAbsent(name + ":" + descriptor, k -> {
      for (Class<?> c = base; c != null; c = c.getSuperclass()) {
        for (var f : c.getDeclaredFields()) {
          if (!f.getName().equals(name) || !f.getType().descriptorString().equals(descriptor)
              || !Modifier.isProtected(f.getModifiers()) || Modifier.isStatic(f.getModifiers())) continue;
          try { return inside.findVarHandle(type, name, f.getType()); }
          catch (ReflectiveOperationException e) { return ""; }
        }
      }
      return "";
    });
    return found instanceof java.lang.invoke.VarHandle h ? h : null;
  }

  Entry entry(String key) {
    Integer at = index.get(key);
    return at == null ? fixed.get(key) : entries[at];
  }

  /** The arguments are host values, preceded by the VM and the guest object. */
  HostPeer construct(String descriptor, Object[] args) throws Throwable {
    MethodHandle h = constructors.get(descriptor);
    if (h == null) return null;
    if (h.type().parameterCount() != 1 || h.type().parameterType(0) != Object[].class) constructors.put(descriptor, h = spread(h, args.length)); // the first use
    return (HostPeer) (Object) h.invokeExact(args);
  }

  boolean constructible() { return constructors.containsKey("()V"); }

  /** super.method(...), as invoke-super in the guest or as a method the guest left alone. Null when abstract. */
  MethodHandle parent(Entry e) {
    MethodHandle h = e.parent;
    if (h != null) return h;
    MethodType shape = MethodType.fromMethodDescriptorString(e.descriptor, PeerClass.class.getClassLoader());
    List<Class<?>> owners = new ArrayList<>(List.of(base));
    owners.addAll(interfaces);
    for (Class<?> owner : owners) {
      try {
        h = inside.findSpecial(owner, e.name, shape, type);
      } catch (ReflectiveOperationException | IncompatibleClassChangeError missing) { continue; }
      return e.parent = spread(h, e.params.length + 1);
    }
    return null;
  }

  Object callParent(HostPeer self, Entry e, Object[] args) throws Throwable {
    MethodHandle h = parent(e);
    if (h == null) throw new AbstractMethodError(base.getName() + "." + e.key);
    Object[] all = new Object[args.length + 1];
    all[0] = self;
    System.arraycopy(args, 0, all, 1, args.length);
    return (Object) h.invokeExact(all);
  }

  static Object dispatch(HostPeer self, PeerClass type, int index, Object[] args) throws Throwable {
    return self.apksim$vm().bridge.fromHost(self, type, type.entries[index], args);
  }

  /** The class file format, for exactly the one shape of class above. */
  private final class Writer {
    private final ByteArrayOutputStream poolBytes = new ByteArrayOutputStream();
    private final DataOutputStream pool = new DataOutputStream(poolBytes);
    private final Map<List<?>, Integer> constants = new HashMap<>();
    private final String name;
    private int next = 1;
    private final ByteArrayOutputStream codeBytes = new ByteArrayOutputStream();
    private final DataOutputStream code = new DataOutputStream(codeBytes);

    Writer(String name) { this.name = name; }

    private int utf8(String s) throws IOException {
      Integer known = constants.get(List.of(1, s));
      if (known != null) return known;
      pool.writeByte(1);
      pool.writeUTF(s);
      constants.put(List.of(1, s), next);
      return next++;
    }

    private int pair(int tag, int a, int b) throws IOException {
      Integer known = constants.get(List.of(tag, a, b));
      if (known != null) return known;
      pool.writeByte(tag);
      pool.writeShort(a);
      if (b >= 0) pool.writeShort(b);
      constants.put(List.of(tag, a, b), next);
      return next++;
    }

    private int type(String internal) throws IOException { return pair(7, utf8(internal), -1); }
    private int type(Class<?> c) throws IOException {
      return type(c.isArray() ? c.descriptorString() : c.getName().replace('.', '/'));
    }
    private int member(int tag, String owner, String name, String desc) throws IOException {
      return pair(tag, type(owner), pair(12, utf8(name), utf8(desc)));
    }

    private void op(int op, int operand) throws IOException {
      code.writeByte(op);
      code.writeShort(operand);
    }

    private void number(int n) throws IOException { op(17, n); } // sipush

    private int load(Class<?> c, int slot) throws IOException {
      int op = c == long.class ? 22 : c == float.class ? 23 : c == double.class ? 24 : c.isPrimitive() ? 21 : 25;
      code.writeByte(196); // wide
      code.writeByte(op);
      code.writeShort(slot);
      return slot + (c == long.class || c == double.class ? 2 : 1);
    }

    private void method(DataOutputStream out, int access, String name, String desc, int stack, int locals) throws IOException {
      out.writeShort(access);
      out.writeShort(utf8(name));
      out.writeShort(utf8(desc));
      out.writeShort(1);
      out.writeShort(utf8("Code"));
      out.writeInt(12 + codeBytes.size());
      out.writeShort(stack);
      out.writeShort(locals);
      out.writeInt(codeBytes.size());
      codeBytes.writeTo(out);
      out.writeShort(0);
      out.writeShort(0);
      codeBytes.reset();
    }

    byte[] write(List<Constructor<?>> ctors) throws IOException {
      String vm = "L" + HERE + "Vm;", obj = "L" + HERE + "Vm$Obj;", self = "L" + HERE + "PeerClass;";
      ByteArrayOutputStream bodyBytes = new ByteArrayOutputStream();
      DataOutputStream body = new DataOutputStream(bodyBytes);
      int me = type(name), parent = type(base);
      List<Integer> faces = new ArrayList<>(List.of(type(HERE + "HostPeer")));
      for (Class<?> i : interfaces) faces.add(type(i));
      body.writeShort(0x1031); // public final super synthetic
      body.writeShort(me);
      body.writeShort(parent);
      body.writeShort(faces.size());
      for (int i : faces) body.writeShort(i);
      String[][] fields = {{"apksim$class", self}, {"apksim$owner", vm}, {"apksim$obj", obj}};
      body.writeShort(fields.length);
      for (String[] f : fields) {
        body.writeShort(f[0].equals("apksim$class") ? 8 : 0);
        body.writeShort(utf8(f[0]));
        body.writeShort(utf8(f[1]));
        body.writeShort(0);
      }
      body.writeShort(ctors.size() + entries.length + 3);
      int guestField = member(9, name, "apksim$obj", obj), vmField = member(9, name, "apksim$owner", vm);
      for (Constructor<?> c : ctors) {
        // The links are set before super(...), which may already call an overridden method.
        code.writeByte(42); code.writeByte(43); op(181, vmField); // aload_0, aload_1, putfield
        code.writeByte(42); code.writeByte(44); op(181, guestField);
        code.writeByte(42);
        int slot = 3;
        for (Class<?> p : c.getParameterTypes()) slot = load(p, slot);
        String desc = MethodType.methodType(void.class, c.getParameterTypes()).descriptorString();
        op(183, member(10, base.getName().replace('.', '/'), "<init>", desc));
        code.writeByte(177);
        method(body, 1, "<init>", "(" + vm + obj + desc.substring(1), slot + 2, slot);
      }
      code.writeByte(42); op(180, vmField); code.writeByte(176);
      method(body, 1, "apksim$vm", "()" + vm, 1, 1);
      code.writeByte(42); op(180, guestField); code.writeByte(176);
      method(body, 1, "apksim$guest", "()" + obj, 1, 1);
      code.writeByte(42); code.writeByte(43); op(181, guestField); code.writeByte(177);
      method(body, 1, "apksim$bind", "(" + obj + ")V", 2, 2);
      int target = member(10, HERE + "PeerClass", "dispatch", "(L" + HERE + "HostPeer;" + self + "I[Ljava/lang/Object;)Ljava/lang/Object;");
      for (int i = 0; i < entries.length; i++) {
        MethodType shape = MethodType.fromMethodDescriptorString(entries[i].descriptor, PeerClass.class.getClassLoader());
        code.writeByte(42);
        op(178, member(9, name, "apksim$class", self));
        number(i);
        number(shape.parameterCount());
        op(189, type("java/lang/Object"));
        int slot = 1;
        for (int p = 0; p < shape.parameterCount(); p++) {
          Class<?> c = shape.parameterType(p);
          code.writeByte(89); // dup
          number(p);
          slot = load(c, slot);
          if (c.isPrimitive()) {
            String box = MethodType.methodType(c).wrap().returnType().getName().replace('.', '/');
            op(184, member(10, box, "valueOf", "(" + c.descriptorString() + ")L" + box + ";"));
          }
          code.writeByte(83); // aastore
        }
        op(184, target);
        Class<?> r = shape.returnType();
        if (r == void.class) { code.writeByte(87); code.writeByte(177); }
        else if (r.isPrimitive()) {
          String box = MethodType.methodType(r).wrap().returnType().getName().replace('.', '/');
          op(192, type(box));
          op(182, member(10, box, r.getName() + "Value", "()" + r.descriptorString()));
          code.writeByte(r == long.class ? 173 : r == float.class ? 174 : r == double.class ? 175 : 172);
        } else {
          op(192, type(r));
          code.writeByte(176);
        }
        method(body, 1, entries[i].name, entries[i].descriptor, 9, slot);
      }
      body.writeShort(0);
      ByteArrayOutputStream result = new ByteArrayOutputStream();
      DataOutputStream out = new DataOutputStream(result);
      out.writeInt(0xcafebabe);
      out.writeInt(52);
      out.writeShort(next);
      poolBytes.writeTo(out);
      bodyBytes.writeTo(out);
      return result.toByteArray();
    }
  }
}
