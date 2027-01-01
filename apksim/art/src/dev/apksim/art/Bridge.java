package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.lang.reflect.Array;
import java.lang.reflect.Modifier;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Values crossing between the guest and the JDK. A library object the guest created is a small wrapper whose
 * peer the host sees. A guest object is handed over as itself where the host only stores it (an Object
 * parameter), and as a {@link HostPeer} where the host may call it. Everything coming back is unwrapped again, so
 * a guest object keeps one identity.
 */
final class Bridge {
  private final Vm vm;
  private final Map<String, Shape> shapes = new ConcurrentHashMap<>();

  Bridge(Vm vm) { this.vm = vm; }

  /** State of a class the engine implements itself. The library reaches such an object through a peer. */
  interface Internal {}

  /** What a guest or platform type looks like from the JDK: its nearest library superclass and interfaces. */
  static final class Shape {
    final String type, parent; // parent: the descriptor of the first boot superclass
    final Class<?> base;       // the class a generated peer extends
    final boolean virtual;     // the superclass is one of the engine's own (File, Thread, ClassLoader, ...)
    final Set<Class<?>> interfaces;
    final PeerClass peers;
    private final Map<PeerClass.Entry, Boolean> overrides = new ConcurrentHashMap<>();
    Shape(String type, String parent, Class<?> base, boolean virtual, Set<Class<?>> interfaces) {
      this.type = type;
      this.parent = parent;
      this.base = base;
      this.virtual = virtual;
      this.interfaces = interfaces;
      peers = base == Object.class && interfaces.isEmpty() ? null : PeerClass.of(base, interfaces);
    }
    boolean implementsHost(Class<?> want) {
      if (want.isAssignableFrom(base)) return true;
      for (Class<?> i : interfaces) if (want.isAssignableFrom(i)) return true;
      return false;
    }
  }

  Shape shape(String type) {
    Shape known = shapes.get(type);
    if (known != null) return known;
    Set<Class<?>> faces = new LinkedHashSet<>();
    String parent = type;
    for (; parent != null && !HostApi.boot(parent); parent = vm.superType(parent)) interfaces(parent, faces);
    if (parent == null) parent = "Ljava/lang/Object;";
    Class<?> top = HostApi.type(parent), base = top == null ? Object.class : GuestSerial.base(top);
    if (base.isInterface()) { faces.add(base); base = Object.class; } // a lambda's type is its interface
    boolean virtual = HostApi.redirected(base);
    if (virtual) for (Class<?> c = base; c != null; c = c.getSuperclass()) Collections.addAll(faces, c.getInterfaces());
    // An enum constant, like a redirected class, has no usable constructor on the host.
    while (base != Object.class && (HostApi.redirected(base) || base == Enum.class || base == Record.class || virtual && !defaultConstructor(base)))
      base = base.getSuperclass();
    Class<?> chosen = base;
    faces.removeIf(i -> !Modifier.isPublic(i.getModifiers()) || i.isSealed() || i.isAnnotation() || i.isAssignableFrom(chosen));
    for (Class<?> i : List.copyOf(faces))
      if (faces.stream().anyMatch(other -> other != i && i.isAssignableFrom(other))) faces.remove(i);
    Shape made = new Shape(type, parent, base, virtual, faces);
    Shape raced = shapes.putIfAbsent(type, made);
    return raced == null ? made : raced;
  }

  private static boolean defaultConstructor(Class<?> c) {
    try { return (c.getDeclaredConstructor().getModifiers() & (Modifier.PUBLIC | Modifier.PROTECTED)) != 0; }
    catch (NoSuchMethodException none) { return false; }
  }

  private void interfaces(String type, Set<Class<?>> out) {
    for (String i : vm.interfacesOf(type)) {
      Class<?> host = HostApi.boot(i) ? HostApi.type(i) : null;
      if (host != null) out.add(host);
      else interfaces(i, out);
    }
  }

  /** The object's library half when it has one: a wrapped JDK object, or the peer its constructor made. */
  static Object data(Obj o) {
    Object data = o.data;
    if (data instanceof HostPeer || data != null && HostApi.boot(o.type) && !(data instanceof Dynamic.Target) && !(data instanceof Internal)
        && !GuestThreads.managed(data) && !GuestFiles.name(data)) return data;
    return null;
  }

  /** What the host stores for this object: the library's own value, or the guest object itself. */
  static Object value(Obj o) {
    if (o.data == null || o.data instanceof HostPeer || !HostApi.boot(o.type)) return o;
    Class<?> c = HostApi.type(o.type);
    return c != null && c.isInstance(o.data) ? o.data : o;
  }

  /** The object as host code can call it, or null when it is nothing the library knows. */
  Object peer(Obj o) {
    Object made = data(o);
    if (made != null) return made;
    if (o.peer != null) return o.peer;
    Shape shape = shape(o.type);
    if (shape.peers == null) return null;
    synchronized (o) {
      if (o.peer != null) return o.peer;
      try {
        if (Throwable.class.isAssignableFrom(shape.base)) {
          // An android.* exception the engine made. Its library half is its data.
          String text = o.data instanceof String s ? s : o.data instanceof Throwable t ? t.getMessage() : null;
          o.data = made = text == null ? shape.peers.construct("()V", new Object[]{vm, o})
              : shape.peers.construct("(Ljava/lang/String;)V", new Object[]{vm, o, text});
          return made;
        }
        return o.peer = shape.peers.construct("()V", new Object[]{vm, o});
      }
      catch (Throwable t) { throw failure(t); }
    }
  }

  /** The class a boot constructor called on a guest subclass must create. */
  HostPeer construct(Obj self, String descriptor, Object[] args) throws Throwable {
    Object[] all = new Object[args.length + 2];
    all[0] = vm;
    all[1] = self;
    System.arraycopy(args, 0, all, 2, args.length);
    PeerClass peers = shape(self.type).peers;
    return peers == null ? null : peers.construct(descriptor, all);
  }

  static RuntimeException failure(Throwable t) {
    if (t instanceof RuntimeException e) return e;
    if (t instanceof Error e) throw e;
    return new Vm.Thrown(t);
  }

  Object toHost(Object value, Class<?> want) {
    if (value == null) return null;
    if (value instanceof Obj o) {
      if (want == Object.class) return value(o);
      Object data = data(o);
      if (want.isInstance(data)) return data;
      if (want == Thread.class && o.data instanceof GuestThreads.State) return vm.threads.host(o);
      Object peer = data == null ? peer(o) : null;
      if (want.isInstance(peer)) return peer;
      Object own = HostHooks.convert(vm, o, want);
      if (own != null) return own;
      throw new Vm.Thrown(new ClassCastException(vm.binaryName(o.type) + " cannot be cast to " + want.getName()));
    }
    if (value instanceof Vm.Type t && want == Class.class) {
      Class<?> c = HostApi.type(t.descriptor());
      if (c == null) throw new UnsupportedOperationException("guest class " + t.descriptor() + " passed to the Java library");
      return c;
    }
    if (want.isInstance(value)) return value;
    if (value instanceof Object[] a && want.isArray()) {
      Class<?> element = want.componentType();
      Object[] copy = (Object[]) Array.newInstance(element, a.length);
      for (int i = 0; i < a.length; i++) copy[i] = toHost(a[i], element);
      return copy;
    }
    throw new Vm.Thrown(new ClassCastException(value.getClass().getName() + " cannot be cast to " + want.getName()));
  }

  /**
   * What an erased method such as Iterator.next hands to the library. The library copies a guest map by casting
   * what comes out of its entry set, so entries go out as peers. They come back as the same guest objects.
   */
  private Object element(Object value, Class<?> want) {
    if (want == Object.class && value instanceof Obj o && data(o) == null && shape(o.type).implementsHost(Map.Entry.class)) return peer(o);
    return toHost(value, want);
  }

  /** The elements of a collection which the library will use as this type. */
  List<Object> elements(Object collection, Class<?> type) {
    Objects.requireNonNull(collection);
    List<Object> out = new ArrayList<>();
    try {
      for (Object item : (Collection<?>) toHost(collection, Collection.class)) out.add(toHost(toGuest(item), type));
    } catch (Throwable t) {
      throw toGuest(t);
    }
    return out;
  }

  /** The elements of an iterable as the guest sees them. */
  List<Object> items(Object iterable) {
    Objects.requireNonNull(iterable);
    List<Object> out = new ArrayList<>();
    try {
      for (Object item : (Iterable<?>) toHost(iterable, Iterable.class)) out.add(toGuest(item));
    } catch (Throwable t) {
      throw toGuest(t);
    }
    return out;
  }

  /** A converted array was a copy. Give the guest's own array what the library wrote into it. */
  void copyBack(Object guest, Object host) {
    if (guest == host || !(guest instanceof Object[] to) || !(host instanceof Object[] from)) return;
    for (int i = 0; i < to.length; i++) {
      Object value = toGuest(from[i]);
      if (Interpreter.identity(value) != Interpreter.identity(to[i])) Interpreter.arrayPut(vm, to, i, value);
    }
  }

  Object toGuest(Object value) {
    if (value == null || value instanceof Obj || value instanceof String) return value;
    if (value instanceof HostPeer p) return p.apksim$guest();
    if (value instanceof Vm.Thrown t) return t.value;
    if (value instanceof Class<?> c) return vm.classObject(c.descriptorString());
    if (value instanceof Thread t) return vm.threads.guest(t);
    if (value instanceof Object[] a) {
      for (int i = 0; i < a.length; i++) {
        if (!(a[i] instanceof HostPeer)) continue;
        // The guest reads elements without coming through here. Rebuild the array with its own objects.
        Object[] own = new Object[a.length];
        for (int j = 0; j < a.length; j++) own[j] = toGuest(a[j]);
        Class<?> element = a.getClass().componentType();
        vm.registerArray(own, "[" + (HostApi.type(element.descriptorString()) == null ? "Ljava/lang/Object;" : element.descriptorString()));
        return own;
      }
      return value;
    }
    return Interpreter.boxed(value);
  }

  /** A primitive as interpreter words, or a reference. */
  Object toGuest(Object value, String type) {
    return Vm.reference(type) ? toGuest(value) : Core.guest(vm, value, type);
  }

  /** What a guest exception is to the host code it passes through, so its catch clauses still match. */
  Throwable thrown(Vm.Thrown t) {
    Object value = t.value instanceof Obj o ? data(o) : t.value;
    if (value instanceof Throwable host && !(host instanceof Vm.Thrown)) {
      vm.stack.note(host);
      return host;
    }
    return t;
  }

  RuntimeException toGuest(Throwable t) {
    if (t instanceof AppRestarts.Restart restart) throw restart;
    if (!own(t)) return app(t);
    if (t instanceof Error e) throw e;
    return (RuntimeException) t;
  }

  /**
   * What a platform method written in Java threw: an exception that came from the guest becomes a {@link Vm.Thrown}
   * again so the guest can catch it around the platform call; the engine's own stays as it is.
   */
  RuntimeException passed(Throwable t) {
    if (t instanceof AppRestarts.Restart restart) throw restart;
    if (t instanceof Vm.Thrown thrown) return thrown;
    if (Boolean.FALSE.equals(vm.stack.failure(t))) return app(t);
    if (t instanceof RuntimeException e) return e;
    if (t instanceof Error e) throw e;
    return sneak(t);
  }

  @SuppressWarnings("unchecked")
  private static <T extends Throwable> RuntimeException sneak(Throwable t) throws T { throw (T) t; }

  /** The engine's own limits are not app exceptions. What came out of the guest is known, whatever it passed through since. */
  private boolean own(Throwable t) {
    if (t instanceof Vm.Thrown) return false;
    Boolean failure = vm.stack.failure(t);
    if (failure != null) return failure;
    return t instanceof UnsupportedOperationException && engine(t) || t instanceof AssertionError && engine(t)
        || t instanceof VirtualMachineError && !(t instanceof OutOfMemoryError || t instanceof StackOverflowError);
  }

  /** An exception that is known to be the app's. */
  Vm.Thrown app(Throwable t) {
    if (t instanceof Vm.Thrown e) return e;
    Object guest = t instanceof HostPeer p ? p.apksim$guest() : t;
    vm.stack.note(guest);
    return new Vm.Thrown(guest);
  }

  /** Raised by this engine's classes rather than by the JDK, e.g. for a call it does not implement, and not known to be the app's. */
  boolean engine(Throwable t) {
    if (Boolean.FALSE.equals(vm.stack.failure(t))) return false;
    StackTraceElement[] trace = t.getStackTrace();
    return trace.length != 0 && trace[0].getClassName().startsWith("dev.apksim.");
  }

  /** The JDK called a peer. Answer with the guest's method, or with the superclass's when it has none. */
  Object fromHost(HostPeer self, PeerClass type, PeerClass.Entry e, Object[] args) throws Throwable {
    Obj guest = self.apksim$guest();
    if (guest.data == null && !HostApi.boot(guest.type)) {
      Shape shape = shape(guest.type);
      if (shape.base != Object.class && !shape.virtual) guest.data = self; // called from the super constructor
    }
    if (overridden(guest, e)) {
      Object[] own = new Object[args.length];
      for (int i = 0; i < args.length; i++) own[i] = toGuest(args[i], e.params[i]);
      boolean timer = self instanceof TimerTask && e.key.equals("run()V");
      if (timer && !vm.threads.enterTimer()) return null;
      try {
        Object result = vm.call(guest, e.name, e.descriptor, own);
        if (e.returns == void.class) return null;
        if (!Vm.reference(e.ret)) return Core.host(result, e.ret);
        // The JDK casts a copy to the class it copied: MessageDigest does with its implementation.
        Object copied = e.key.equals("clone()Ljava/lang/Object;") && result instanceof Obj copy ? peer(copy) : null;
        if (copied != null) return copied;
        return element(Vm.ref(result), e.returns);
      } catch (Vm.Thrown t) {
        throw thrown(t);
      } catch (AppRestarts.Restart restart) {
        throw restart;
      } catch (Throwable t) {
        // A pool or future would keep this one to itself. The engine's own failure ends the run.
        if (own(t)) vm.threads.fail(t);
        throw t;
      } finally {
        if (timer) vm.threads.leaveTimer();
      }
    }
    return parent(self, type, e, args);
  }

  /** The library's own implementation of a method, for super.method() and methods the guest left alone. */
  Object parent(HostPeer self, PeerClass type, PeerClass.Entry e, Object[] args) throws Throwable {
    Obj guest = self.apksim$guest();
    if (args.length == 0 && self instanceof Throwable t && e.name.equals("toString")) return Core.throwableText(vm.binaryName(guest.type), t.getLocalizedMessage());
    if (e.declaring == Object.class) {
      switch (e.key) {
        case "equals(Ljava/lang/Object;)Z": return self == args[0] || toGuest(args[0]) == guest;
        case "hashCode()I": return Header.hash(guest);
        case "toString()Ljava/lang/String;": return vm.binaryName(guest.type) + "@" + Integer.toHexString(Header.hash(guest));
      }
    }
    Object result;
    try { result = type.callParent(self, e, args); }
    catch (Throwable t) {
      if (!(t instanceof AppRestarts.Restart) && !own(t)) vm.stack.note(t);
      throw t;
    }
    if (result != self && result instanceof HostPeer copy && copy.apksim$guest() == guest) {
      // super.clone() copied the library half together with its link to the original.
      Obj own = vm.cloneObject(guest);
      own.data = copy;
      copy.apksim$bind(own);
    }
    return result;
  }

  private boolean overridden(Obj guest, PeerClass.Entry e) {
    if (guest.data instanceof Dynamic.Target t) return t.matches(e.key);
    Shape shape = shape(guest.type);
    Boolean known = shape.overrides.get(e);
    if (known == null) {
      known = vm.hasMethod(guest, e.name, e.descriptor);
      // Redirected superclasses and android.* objects answer for themselves.
      if (!known && (shape.virtual || (e.isAbstract || e.declaring == Object.class) && vm.platformParent(guest.type))) known = true;
      shape.overrides.put(e, known);
    }
    return known;
  }
}
