package dev.apksim.art;

import dev.apksim.dex.DexFile;

/** One method of a loaded guest class. Observed methods keep private interpreter markers. */
class DexMethod extends CallTarget {
  final DexClass owner;
  final MethodKey key;
  final int access, code;
  /** Neither synchronized, native nor abstract: calls can run its code directly. */
  final boolean plain;

  // Read from the code item at the first call.
  char[] insns;
  int registers, ins;
  /** A constructor whose class has final fields: they must be visible to any thread that gets the object. */
  boolean freezes;
  /** Guest instructions interpreted here. Approximate when several threads run the method. */
  long count;
  /** Hand the method to the compiler when count passes this. */
  long limit = Jit.USED;
  /** Set together with entry once the method has been compiled. */
  CallCode compiled;
  /** The question that a mocking library put ahead of this method. Its {@code compiled} then asks it. */
  volatile GuestMocks.Advised advised;
  /** The method's own compiled code while it is advised. */
  CallCode own;
  /** Compiled versions that start at a loop header, for a method which stays in one invocation. */
  Jit.Osr osr;

  DexMethod(DexClass owner, MethodKey key, int access, int code) {
    this.owner = owner;
    this.key = key;
    this.access = access;
    this.code = code;
    plain = code != 0 && (access & 0x120) == 0;
  }

  /** A negative JIT limit keeps the probes in interpreted code, even at a hot loop header. */
  abstract static class Observed extends DexMethod {
    Observed(DexClass owner, MethodKey key, int access, int code) {
      super(owner, key, access, code);
      limit = -1;
    }
    abstract char[] line(char[] frame, int previous, int pc);
    void left() {}
  }

  boolean isStatic() { return (access & 8) != 0; }
  boolean isPrivate() { return (access & 2) != 0; }
  /** Native methods have no code item. Their words are the descriptor's. */
  @Override int words() { return key.words.length + (isStatic() ? 0 : 1); }
  @Override MethodKey key() { return key; }
  @Override boolean receiver() { return !isStatic(); }

  @Override void prepare() {
    super.prepare();
    if (!plain) return;
    insns();
    base = registers - ins;
    size = Math.max(1, registers);
  }

  @Override Object run(Vm vm, long[] p, Object[] r) {
    GuestMocks.Advised a = advised;
    if (a != null) {
      int n = words(), from = plain ? registers - ins : 0;
      long[] np = new long[Math.max(1, n)];
      Object[] nr = new Object[n];
      System.arraycopy(p, from, np, 0, n);
      System.arraycopy(r, from, nr, 0, n);
      Object result = a.run(np, nr);
      p[0] = np[0];
      return result;
    }
    return plain ? Interpreter.run(vm, this, p, r) : vm.execute(this, p, r);
  }

  /** The method's own code, whatever a mocking library put ahead of it. Leaves p and r as they were but for the result. */
  Object original(Vm vm, long[] p, Object[] r) {
    CallCode c = own;
    if (c != null) return c.enter(p, r);
    return !plain ? vm.execute(this, p, r) : interpret(vm, p, r);
  }


  long executed() {
    long sum = count + (compiled == null ? 0 : compiled.count);
    for (Jit.Osr o = osr; o != null; o = o.next()) if (o.code() != null) sum += o.code().count;
    return sum;
  }

  char[] insns() {
    char[] all = insns;
    return all != null ? all : (insns = read());
  }

  /** The code item's units, with the register counts set. */
  final char[] read() {
    DexFile dex = owner.file;
    int registers = dex.u16(code), ins = dex.u16(code + 2);
    if (ins != words() || registers < ins) throw new IllegalArgumentException("bad DEX argument count in " + this);
    this.registers = registers;
    this.ins = ins;
    freezes = owner.hasFinals && key.name.equals("<init>");
    // One zero unit past the end, so an instruction can look at the next opcode.
    return dex.units(code + 16, dex.i32(code + 12), 1);
  }

  /** Runs with words in caller-owned arrays of at least {@code words()}. */
  Object invoke(Vm vm, long[] p, Object[] r) {
    CallCode c = compiled;
    if (c != null) return c.enter(p, r);
    return !plain ? vm.execute(this, p, r) : interpret(vm, p, r);
  }

  private Object interpret(Vm vm, long[] p, Object[] r) {
    int n = words();
    insns();
    long[] np = new long[Math.max(1, registers)];
    Object[] nr = new Object[registers];
    System.arraycopy(p, 0, np, registers - n, n);
    System.arraycopy(r, 0, nr, registers - n, n);
    Object result = Interpreter.run(vm, this, np, nr);
    p[0] = np[0];
    return result;
  }

  @Override public String toString() { return owner.type + "." + key.text(); }
}
