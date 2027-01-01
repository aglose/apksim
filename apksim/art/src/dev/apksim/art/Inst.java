package dev.apksim.art;

/**
 * An instance of a class in the APK. Its DEX fields live in two arrays that DexClass lays out: raw bits of primitives,
 * and references. Both are final, so another thread never sees them unset however the object reached it.
 */
class Inst extends Vm.Obj {
  final DexClass cls;
  final long[] prims;
  final Object[] refs;

  Inst(DexClass cls) {
    super(cls.type);
    this.cls = cls;
    prims = cls.prims == 0 ? DexClass.NO_PRIMS : new long[cls.prims];
    refs = cls.refs == 0 ? DexClass.NO_REFS : new Object[cls.refs];
  }

  static Inst of(DexClass cls) { return cls.overridesEquality ? new Keyed(cls) : new Inst(cls); }

  /**
   * A class with its own equals, hashCode, toString or compareTo, or a library superclass that has them. Host collections call the Java methods directly, including for DEX data
   * classes used as keys. Keep the VM reference off lightweight framework peers.
   */
  static final class Keyed extends Inst implements Comparable<Object> {
    Keyed(DexClass cls) { super(cls); }
    @Override public boolean equals(Object other) {
      return this == other || cls.vm.invokeKey(this, cls.equalsMethod(), Interpreter.boxed(other), true) != 0;
    }
    @Override public int hashCode() { return cls.vm.invokeKey(this, cls.hashMethod(), null, false); }
    @Override public String toString() { return cls.vm.text(this); }
    @Override public int compareTo(Object other) { return cls.vm.compare(this, other); }
  }
}
