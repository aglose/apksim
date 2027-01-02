package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/**
 * What {@link Vm#dispatch} works out about a call that the platform answers, kept at the call site. The receiver's type
 * and the class of what is behind it decide all of it: which platform class the call names, and for a library method
 * the operation. A call that depends on more than those two has none, and goes through dispatch each time.
 */
final class PlatformCall {
  private static final int MOST = 8;
  /** The receiver's type descriptor, or its host class when it is not a guest object. Null for a static call. */
  private final Object type;
  private final Class<?> data;
  private final String owner;
  /** Null: the framework answers. */
  private final Core.Op op;
  private final PlatformCall next;
  private final int length;
  /** Whether the site's generated code (MethodLink.java) is what this receiver reaches. */
  private byte direct;
  private static final byte YES = 1, NO = 2;

  private PlatformCall(Object type, Class<?> data, String owner, Core.Op op, PlatformCall next) {
    this.type = type;
    this.data = data;
    this.owner = owner;
    this.op = op;
    this.next = next;
    length = next == null ? 1 : next.length + 1;
  }

  /** The call for this receiver, or null when dispatch has to look. */
  static PlatformCall find(PlatformCall known, Object receiver) {
    if (receiver instanceof Obj o) {
      Object behind = o.data;
      Class<?> data = behind == null ? null : behind.getClass();
      for (; known != null; known = known.next) if (known.type == o.type && known.data == data) return known;
    } else if (known != null) {
      Class<?> type = receiver == null ? null : receiver.getClass();
      for (; known != null; known = known.next) if (known.type == type) return known;
    }
    return null;
  }

  /** Adds what this receiver needs in front of the calls a site knows. The same calls when it cannot be kept. */
  static PlatformCall add(PlatformCall known, MethodLink link, Object receiver) {
    if (known != null && known.length >= MOST) return known;
    Vm vm = link.vm;
    MethodKey k = link.key;
    String owner = link.kind == MethodLink.VIRTUAL ? vm.receiverType(receiver, link.owner) : link.owner;
    Object data = null;
    if (receiver instanceof Obj o) {
      data = o.data;
      if (data instanceof GuestMember || data instanceof Dynamic.Target || data instanceof Dynamic.Proto || GuestThreads.managed(data)) return known;
    } else if (receiver != null && receiver.getClass().isArray()) return known; // its type is not its class
    if (k.intrinsic || k == vm.equalsKey || k == vm.hashKey || k.text().equals("toString()Ljava/lang/String;")
        || k.text().equals("getClass()Ljava/lang/Class;")) return known;
    DexClass root = vm.definition(owner);
    if (root != null) {
      DexMethod m = root.declared(k);
      if (m == null && receiver != null && !k.name.equals("<init>")) m = root.defaultMethod(k);
      if (m != null) return known;
      owner = root.platformParent;
    } else if (receiver == null && vm.absent(owner)) return known;
    if (owner == null || vm.instrumentation != null && InstrumentationApi.handles(owner)) return known;
    if (owner.equals(SystemManagers.INFLATER)) owner = Layouts.INFLATER;
    if (vm.framework.guestPlugins != null && vm.framework.guestPlugins.hear(owner, k)) return known; // dispatch tells them
    Core.Op op = null;
    if (!Vm.framework(owner)) {
      // The loader of the calling class matters to these.
      if (link.caller != null && (k.name.equals("load") || k.name.equals("loadLibrary") || k.name.equals("forName") || k.name.equals("lookup"))) return known;
      op = Core.resolve(vm, owner, k.name, k.descriptor, k.text(), k.params, receiver);
    }
    return new PlatformCall(receiver instanceof Obj o ? o.type : receiver == null ? null : receiver.getClass(),
        data == null ? null : data.getClass(), owner, op, known);
  }

  /** The framework's Java method for a receiver, or null. */
  java.lang.reflect.Method java(Obj self, MethodKey key) { return op != null ? null : Hosts.direct(owner, self, key); }

  boolean reaches(java.lang.reflect.Method m, Obj self, MethodKey key) {
    if (direct == 0) {
      java.lang.reflect.Method own = java(self, key);
      // A subclass's own version is what a virtual call of the inherited one runs.
      direct = own != null && (own.equals(m) || own.getName().equals(m.getName()) && own.getReturnType() == m.getReturnType()
          && java.util.Arrays.equals(own.getParameterTypes(), m.getParameterTypes()) && m.getDeclaringClass().isAssignableFrom(own.getDeclaringClass())) ? YES : NO;
    }
    return direct == YES;
  }

  /** Runs with the call's words in place, and gives what dispatch does. */
  Object run(MethodLink link, Object receiver, long[] p, Object[] r) {
    Vm vm = link.vm;
    byte[] kinds = link.key.words;
    Object[] args = new Object[link.key.params.length];
    for (int i = 0, n = 0, at = link.kind == MethodLink.STATIC ? 0 : 1; i < kinds.length; i++, at++) switch (kinds[i]) {
      case MethodKey.REF -> args[n++] = text(r[at]);
      case MethodKey.INT -> args[n++] = (int) p[at];
      case MethodKey.WIDE -> args[n++] = p[at];
      default -> {}
    }
    if (op == null) return vm.framework.invoke(owner, link.key, receiver, args);
    try { return op.call(vm, receiver, args); }
    catch (Throwable t) { throw vm.bridge.toGuest(t); }
  }

  /** A string that the app made with a constructor is still its own object until the platform reads it. */
  static Object text(Object value) {
    return value instanceof Obj o && !(o instanceof Inst) && o.data instanceof String s && o.type.equals("Ljava/lang/String;") ? s : value;
  }
}
