package dev.apksim.art;

import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.util.Map;

/** Where one guest field lives, for JNI, reflection and atomic updaters. Every access is volatile. */
abstract class Slot {
  private static final VarHandle LONGS = MethodHandles.arrayElementVarHandle(long[].class);
  private static final VarHandle REFS = MethodHandles.arrayElementVarHandle(Object[].class);

  abstract Object get();
  abstract void set(Object value);
  /** Compares references by guest identity, primitives by value. */
  abstract boolean compareAndSet(Object expected, Object value);

  static Slot prim(long[] at, int index, boolean wide) {
    return new Slot() {
      Object get() {
        long bits = (long) LONGS.getVolatile(at, index);
        if (wide) return bits;
        return (int) bits;
      }
      private long bits(Object value) { return wide ? (long) value : (int) value; }
      void set(Object value) { LONGS.setVolatile(at, index, bits(value)); }
      boolean compareAndSet(Object expected, Object value) {
        return LONGS.compareAndSet(at, index, bits(expected), bits(value));
      }
    };
  }

  static Slot ref(Object[] at, int index) {
    return new Slot() {
      Object get() { return REFS.getVolatile(at, index); }
      void set(Object value) { REFS.setVolatile(at, index, Interpreter.reference(value)); }
      boolean compareAndSet(Object expected, Object value) {
        Object want = Interpreter.identity(expected), put = Interpreter.reference(value);
        while (true) {
          Object now = REFS.getVolatile(at, index);
          if (Interpreter.identity(now) != want) return false;
          if (REFS.compareAndSet(at, index, now, put)) return true;
        }
      }
    };
  }

  /** A DEX field of an object the framework made without its class, or one inherited from a platform class. */
  static Slot named(Map<String, Object> fields, String key, String type) {
    return new Slot() {
      Object get() { return fields.getOrDefault(key, Vm.zero(type)); }
      void set(Object value) { fields.put(key, Vm.reference(type) ? Interpreter.reference(value) : value); }
      boolean compareAndSet(Object expected, Object value) {
        synchronized (fields) {
          Object now = get();
          if (Vm.reference(type) ? Interpreter.identity(now) != Interpreter.identity(expected) : !now.equals(expected))
            return false;
          set(value);
          return true;
        }
      }
    };
  }
}
