package dev.apksim.art;

import dev.apksim.dex.DexFile.FieldRef;
import java.lang.invoke.VarHandle;

/** A DEX field reference, resolved once. Platform fields and platform receivers go through Vm.get and Vm.put. */
final class FieldLink {
  static final int UNRESOLVED = 0, INSTANCE = 1, STATIC = 2, HOST = 3;

  final Vm vm;
  final FieldRef ref;
  final char letter; // I, J or L
  // Written before mode. A racing thread resolves to the same values.
  int slot;
  boolean isVolatile;
  DexClass owner;
  volatile int mode;

  FieldLink(Vm vm, FieldRef ref) {
    this.vm = vm;
    this.ref = ref;
    letter = MethodKey.letter(ref.type());
  }

  int resolve(boolean isStatic) {
    DexClass d = vm.definition(ref.owner());
    DexClass.Field f = d == null ? null : d.field(ref.name(), ref.type(), isStatic);
    if (f == null) return mode = HOST;
    slot = f.slot();
    isVolatile = f.isVolatile();
    owner = f.owner();
    return mode = isStatic ? STATIC : INSTANCE;
  }

  /** Whether a static access can go straight to the class's arrays. Runs its initializer first. */
  boolean direct() {
    int m = mode;
    if (m == UNRESOLVED) m = resolve(true);
    if (m != STATIC) return false;
    owner.initialize();
    return true;
  }

  private boolean instance(Object receiver) {
    int m = mode;
    if (m == UNRESOLVED) m = resolve(false);
    if (receiver == null) throw new NullPointerException();
    return m == INSTANCE && receiver instanceof Inst;
  }

  // Plain fields have plain accesses, as on a phone. A volatile one is fenced on both sides, so
  // the accesses around it cannot move across and volatile accesses have one order.

  long prim(Object receiver) {
    if (!instance(receiver)) return bits(vm.get(ref, receiver));
    long value = ((Inst) receiver).prims[slot];
    if (isVolatile) VarHandle.acquireFence();
    return value;
  }

  Object reference(Object receiver) {
    if (!instance(receiver)) return Interpreter.reference(vm.get(ref, receiver));
    Object value = ((Inst) receiver).refs[slot];
    if (isVolatile) VarHandle.acquireFence();
    return value;
  }

  void prim(Object receiver, long value) {
    if (!instance(receiver)) { vm.put(ref, receiver, boxed(value)); return; }
    if (isVolatile) VarHandle.releaseFence();
    ((Inst) receiver).prims[slot] = value;
    if (isVolatile) VarHandle.fullFence();
  }

  void reference(Object receiver, Object value) {
    if (!instance(receiver)) { vm.put(ref, receiver, value); return; }
    if (isVolatile) VarHandle.releaseFence();
    ((Inst) receiver).refs[slot] = value;
    if (isVolatile) VarHandle.fullFence();
  }

  /** A constant of the platform, such as Build.VERSION.SDK_INT or an enum's: nothing can write those. */
  private volatile boolean kept;
  private long keptBits;
  private Object keptValue;

  private boolean constant(Object value) {
    String owner = ref.owner();
    if (value == null || !Vm.platform(owner)) return false;
    if (owner.equals("Landroid/os/Build$VERSION;") || owner.equals("Landroid/os/Build;")) return true;
    Hierarchy.Type known = letter == 'L' && ref.type().equals(owner) ? Hierarchy.type(owner) : null;
    return known != null && java.util.Arrays.asList(known.constants()).contains(ref.name());
  }

  long staticPrim() {
    if (kept) return keptBits;
    if (!direct()) {
      Object value = vm.get(ref, null);
      long bits = bits(value);
      if (constant(value)) { keptBits = bits; kept = true; }
      return bits;
    }
    long value = owner.staticPrims[slot];
    if (isVolatile) VarHandle.acquireFence();
    return value;
  }

  Object staticReference() {
    if (kept) return keptValue;
    if (!direct()) {
      Object value = Interpreter.reference(vm.get(ref, null));
      if (constant(value) && value instanceof Vm.Obj) { keptValue = value; kept = true; }
      return value;
    }
    Object value = owner.staticRefs[slot];
    if (isVolatile) VarHandle.acquireFence();
    return value;
  }

  void staticPrim(long value) {
    if (!direct()) { vm.put(ref, null, boxed(value)); return; }
    if (isVolatile) VarHandle.releaseFence();
    owner.staticPrims[slot] = value;
    if (isVolatile) VarHandle.fullFence();
  }

  void staticReference(Object value) {
    if (!direct()) { vm.put(ref, null, value); return; }
    if (isVolatile) VarHandle.releaseFence();
    owner.staticRefs[slot] = value;
    if (isVolatile) VarHandle.fullFence();
  }

  private Object boxed(long value) {
    if (letter == 'J') return value;
    return (int) value;
  }

  private long bits(Object value) { return Interpreter.bits(value, ref); }
}
