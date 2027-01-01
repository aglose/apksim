package dev.apksim.art;

import java.lang.invoke.VarHandle;
import java.util.Objects;

/** What compiled methods call. Short methods on the common path, so the JVM's compilers can inline them. */
final class Rt {
  private Rt() {}

  static CallCode target(Object receiver, MethodLink link) {
    if (receiver instanceof Inst o) {
      MethodLink.Cached k = link.cache;
      CallCode code;
      if (o.cls == k.cls() && (code = k.target().entry) != null) return code;
    }
    return link.code(receiver);
  }

  /** At a loop header, every so often: counts what ran and notices a VM that has been closed. */
  static int poll(CallCode code, int count) {
    code.count += count;
    if (code.vm.threads.closed) throw new IllegalStateException("guest VM has closed");
    return 0;
  }

  static Object caught(Throwable t, CallCode code) throws Throwable {
    Object guest = Interpreter.guest(t);
    if (guest == null) throw t;
    if (code.vm.threads.closed) throw new IllegalStateException("guest VM has closed");
    code.vm.stack.note(guest);
    return guest;
  }

  static boolean matches(Object exception, TypeLink type) { return type.accepts(exception); }

  static Throwable thrown(Object value) { return new Vm.Thrown(Objects.requireNonNull(value)); }

  static int getInt(Object o, int slot, FieldLink f) { return o instanceof Inst i ? (int) i.prims[slot] : (int) f.prim(o); }
  static long getLong(Object o, int slot, FieldLink f) { return o instanceof Inst i ? i.prims[slot] : f.prim(o); }
  static Object getRef(Object o, int slot, FieldLink f) { return o instanceof Inst i ? i.refs[slot] : f.reference(o); }
  static void putInt(Object o, int v, int slot, FieldLink f) { if (o instanceof Inst i) i.prims[slot] = v; else f.prim(o, v); }
  static void putLong(Object o, long v, int slot, FieldLink f) { if (o instanceof Inst i) i.prims[slot] = v; else f.prim(o, v); }
  static void putRef(Object o, Object v, int slot, FieldLink f) { if (o instanceof Inst i) i.refs[slot] = v; else f.reference(o, v); }

  static int arrayInt(Object a, int i) { return a instanceof int[] x ? x[i] : Float.floatToRawIntBits(((float[]) a)[i]); }
  static long arrayLong(Object a, int i) { return a instanceof long[] x ? x[i] : Double.doubleToRawLongBits(((double[]) a)[i]); }
  static Object arrayRef(Object a, int i) {
    Object v = ((Object[]) a)[i];
    return v == null || v instanceof Inst ? v : Interpreter.boxed(v);
  }
  static void arrayInt(Object a, int i, int v) { if (a instanceof int[] x) x[i] = v; else ((float[]) a)[i] = Float.intBitsToFloat(v); }
  static void arrayLong(Object a, int i, long v) { if (a instanceof long[] x) x[i] = v; else ((double[]) a)[i] = Double.longBitsToDouble(v); }
  static void arrayRef(Object a, int i, Object v, CallCode code) { Interpreter.arrayPut(code.vm, a, i, v); }

  static void cast(Object v, TypeLink t) { if (v != null && !(v instanceof Inst i && i.cls == t.yes)) t.cast(v); }
  static boolean instance(Object v, TypeLink t) { return v != null && (v instanceof Inst i && i.cls == t.yes || t.accepts(v)); }
  static boolean same(Object a, Object b) {
    return a == b || a != null && b != null && !(a instanceof Inst && b instanceof Inst) && Interpreter.identity(a) == Interpreter.identity(b);
  }
  static boolean differ(Object a, Object b) { return !same(a, b); }

  /** Whether code written for one receiver class can run. */
  static boolean is(Object o, DexClass c) { return o instanceof Inst i && i.cls == c; }

  static Object create(TypeLink type, CallCode code) { return code.vm.allocate(type); }
  static Object array(int n, TypeLink type) { return type.array(n); }
  static void fill(Object array, DexMethod m, int at) { Interpreter.fillArray(m.insns(), at, array); }

  static void enter(Object lock, CallCode code) { code.vm.monitors.enter(Interpreter.identity(Objects.requireNonNull(lock))); }
  static void exit(Object lock, CallCode code) { code.vm.monitors.exit(Interpreter.identity(Objects.requireNonNull(lock))); }
  /** A constructor's writes become visible before the object can be shared. */
  static void freeze() { VarHandle.releaseFence(); }
  /** A call through a method handle with the prototype given, or of a call site when that is -1. */
  static Object handle(DexLinks links, int id, int proto, Object[] words) {
    return proto < 0 ? links.vm.dynamic.custom(links.vm, links.dex, id, words)
        : Dynamic.polymorphic(links.vm, links.dex, links.dex.method(id), proto, words);
  }
  static Object constant(DexLinks links, int id, int op) { return links.vm.dynamic.constant(links.dex, id, op); }
}
