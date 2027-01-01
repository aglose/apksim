package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.io.ByteArrayOutputStream;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Compiles one DEX method to a JVM class. A DEX register becomes up to three JVM locals, for its int-like, wide and
 * reference uses, so no local ever changes type. Most opcodes name the kind they use. A constant 0 sets both the int and
 * the reference, and a type pass finds which one a register holds where the opcode does not say (move, if-eq, if-eqz).
 *
 * <p>Uses only what is resolved when it runs, which is after the method has run for a while. A reference that is not
 * resolved yet, in code that has not run, goes through its link at run time and keeps its order of initialization.
 */
final class JitMethod {
  /** Not a failure: this method stays interpreted. */
  static final class Unsupported extends RuntimeException {
    Unsupported(String why) { super(why, null, false, false); }
  }
  /** A method that cannot be written into another one after all. */
  private static final class Refused extends RuntimeException {
    final DexMethod method;
    Refused(DexMethod method) { super(null, null, false, false); this.method = method; }
  }

  /** Sizes in 16-bit units of methods written in place of a call, and of all those in one method. */
  private static final int SMALL = Integer.getInteger("apksim.art.inline", 24), GUARDED = SMALL * 3 / 5, BUDGET = 600, DEEP = 5, ROOM = 12_000;

  // Register contents. ZERO is both 0 and null.
  private static final byte UNSET = 0, INT = 1, REF = 2, ZERO = 3, WIDE = 4, MIXED = 5;
  private static final String P = CallShapes.PACKAGE, RT = P + "Rt", O = CallShapes.OBJECT, CODE = CallShapes.CODE,
      LINK = "L" + P + "MethodLink;", FIELD = "L" + P + "FieldLink;", TYPE = "L" + P + "TypeLink;", INST_TYPE = P + "Inst";
  private static final int ILOAD = 0x15, LLOAD = 0x16, ALOAD = 0x19, ISTORE = 0x36, LSTORE = 0x37, ASTORE = 0x3a,
      INVOKEVIRTUAL = 0xb6, INVOKESPECIAL = 0xb7, INVOKESTATIC = 0xb8;
  private static final int POLL = 10_000;

  private final Vm vm;
  private final DexMethod m;
  private final DexLinks links;
  private final char[] c;
  private final int size, registers;
  /** Where to enter, for code that takes over a running invocation. -1: the method's start. */
  private final int osr;
  private final CallShapes.Shape shape;

  private final byte[][] states;   // at leaders: each register's contents
  private final boolean[] reached, loops;
  private final int[] tries;       // the try item covering each pc, or -1
  private final int tryTable, tryCount;

  private ClassBytes file;
  private ClassBytes.Code body;
  private List<Object> constants = new ArrayList<>();
  private List<String> constantTypes = new ArrayList<>();
  private Map<Object, Integer> constantIndex = new IdentityHashMap<>();
  private final Map<Integer, Integer> locals = new HashMap<>(); // register * 4 + kind
  /** Every local from {@link #firstSlot} on: its number, kind and register (or -1). */
  private List<int[]> slots = new ArrayList<>();
  /** Locals that no method uses now, by kind. */
  private List<ArrayDeque<Integer>> spare = List.of(new ArrayDeque<>(), new ArrayDeque<>(), new ArrayDeque<>(), new ArrayDeque<>());
  private int nextLocal, firstSlot, countLocal, caughtLocal = -1, lockLocal;

  /** The method whose class file this one is written into: itself, unless it stands in place of a call. */
  private JitMethod out = this;
  private JitMethod from;
  private int depth, budget = BUDGET;
  /** One more than the index in {@link #inlined}, or 0. */
  private int number;
  private List<GuestStack.Inlined> inlined = new ArrayList<>();
  private final Set<DexMethod> taken = new HashSet<>();
  private Set<DexMethod> refused = new HashSet<>();
  private byte[] bytes;
  /** Where a method in place of a call goes on, and its result's local. Null when its one return is at its end. */
  private ClassBytes.Label done;
  private int resultLocal = -1;
  private boolean wanted;

  /** Registers with an argument that the method never changes. */
  private final boolean[] stable;
  /** Registers whose object is also in a local of kind INST. For the ones that are not early, only in the code since the last label. */
  private boolean[] typed;
  /** Stable registers with an instance of an app class, or null, whose INST local can have its value before the first instruction. */
  private final boolean[] early;
  private static final int INST = 3;
  private ClassBytes.Label[] labels;

  /** The compiler of a method, with its class file. */
  static JitMethod of(Vm vm, DexMethod m, int osr) {
    Set<DexMethod> refused = new HashSet<>();
    while (true) {
      JitMethod made = new JitMethod(vm, m, osr);
      made.refused = refused;
      try {
        made.bytes = made.emit();
        return made;
      } catch (Refused e) {
        refused.add(e.method);
      }
    }
  }

  byte[] file() { return bytes; }
  List<GuestStack.Inlined> inlined() { return inlined; }
  /** The methods whose code stands in this one's, also those that no stack trace names. */
  Set<DexMethod> taken() { return taken; }

  /** A method in place of a call in another one. */
  private JitMethod(JitMethod from, DexMethod m) {
    this(from.vm, m, -1);
    this.from = from;
    out = from.out;
    depth = from.depth + 1;
    file = from.file;
    body = from.body;
    constants = from.constants;
    constantTypes = from.constantTypes;
    constantIndex = from.constantIndex;
    countLocal = from.countLocal;
    lockLocal = from.lockLocal;
  }

  JitMethod(Vm vm, DexMethod m, int osr) {
    this.vm = vm;
    this.m = m;
    this.osr = osr;
    links = m.owner.links;
    c = m.insns();
    size = c.length - 1;
    registers = m.registers;
    shape = osr >= 0 ? null : CallShapes.of(m.key, !m.isStatic());
    if (osr < 0 && shape == null) throw new Unsupported("too many arguments");
    if (size > 12_000) throw new Unsupported("too long");
    stable = new boolean[registers];
    typed = new boolean[registers];
    early = new boolean[registers];
    states = new byte[size][];
    reached = new boolean[size];
    loops = new boolean[size];
    tries = new int[size + 1];
    DexFile dex = links.dex;
    tryCount = dex.u16(m.code + 6);
    tryTable = (m.code + 16 + size * 2 + 3) & ~3;
    Arrays.fill(tries, -1);
    for (int i = 0; i < tryCount; i++) {
      int start = dex.i32(tryTable + i * 8), n = dex.u16(tryTable + i * 8 + 4);
      for (int pc = start; pc < start + n && pc < size; pc++) tries[pc] = i;
    }
  }

  // ---- Control flow and register contents

  private record Catch(TypeLink type, int target) {}
  private final Map<Integer, List<Catch>> catches = new HashMap<>();

  private List<Catch> catches(int index) {
    return catches.computeIfAbsent(index, i -> {
      DexFile dex = links.dex;
      DexFile.Cursor cursor = dex.new Cursor(tryTable + tryCount * 8 + dex.u16(tryTable + i * 8 + 6));
      List<Catch> all = new ArrayList<>();
      int n = cursor.sleb();
      for (int j = 0; j < Math.abs(n); j++) {
        TypeLink type = links.type(cursor.uleb());
        all.add(new Catch(type, cursor.uleb()));
      }
      if (n <= 0) all.add(new Catch(null, cursor.uleb()));
      return all;
    });
  }

  /** The try item of the instruction at pc. monitor-exit throws as if it were the next one. */
  private int covering(int pc) { return tries[op(pc) == 0x1e ? pc + 1 : pc]; }

  private int op(int pc) { return c[pc] & 255; }
  private int i32(int at) { return c[at] | c[at + 1] << 16; }

  private static boolean canThrow(int op) {
    return !(op <= 0x1b && op != 0x1a || op >= 0x28 && op <= 0x3d || op >= 0x7b && op <= 0x92 || op >= 0x95 && op <= 0x9d
        || op >= 0xa0 && op <= 0xb2 || op >= 0xb5 && op <= 0xbd || op >= 0xc0 && op <= 0xd2 || op >= 0xd5 && op <= 0xda
        || op >= 0xdd && op <= 0xe2);
  }

  /** Branch targets of the instruction, apart from the next one. */
  private int[] targets(int pc) {
    int op = op(pc);
    if (op == 0x28) return new int[]{pc + (byte) (c[pc] >>> 8)};
    if (op == 0x29 || op >= 0x32 && op <= 0x3d) return new int[]{pc + (short) c[pc + 1]};
    if (op == 0x2a) return new int[]{pc + i32(pc + 1)};
    if (op == 0x2b || op == 0x2c) {
      int at = pc + i32(pc + 1), n = c[at + 1];
      int[] out = new int[n];
      for (int i = 0; i < n; i++) out[i] = pc + i32(at + (op == 0x2b ? 4 + i * 2 : 2 + (n + i) * 2));
      return out;
    }
    return new int[0];
  }

  /** The instruction after this one, or -1 when control never falls through. */
  private int next(int pc) {
    int op = op(pc);
    return op >= 0x0e && op <= 0x11 || op >= 0x27 && op <= 0x2a ? -1 : pc + Interpreter.length(op);
  }

  private final ArrayDeque<Integer> work = new ArrayDeque<>();

  private void flow(int to, byte[] state) {
    if (to < 0 || to >= size) throw new Unsupported("branch outside the code");
    byte[] known = states[to];
    if (known == null) {
      states[to] = state.clone();
      work.add(to);
      return;
    }
    boolean changed = false;
    for (int i = 0; i < known.length; i++) {
      byte a = known[i], b = state[i];
      if (a == b) continue;
      byte joined = a == ZERO && (b == INT || b == REF) ? b : b == ZERO && (a == INT || a == REF) ? a : MIXED;
      if (joined != a) { known[i] = joined; changed = true; }
    }
    if (changed && !work.contains(to)) work.add(to);
  }

  private void analyze() {
    boolean[] leaders = new boolean[size];
    // Find leaders by a walk, so data between instructions is never read as code.
    ArrayDeque<Integer> todo = new ArrayDeque<>();
    todo.add(0);
    leaders[0] = true;
    while (!todo.isEmpty()) {
      int pc = todo.remove();
      while (pc >= 0 && !reached[pc]) {
        reached[pc] = true;
        for (int t : targets(pc)) {
          if (t < 0 || t >= size) throw new Unsupported("branch outside the code");
          if (t <= pc) loops[t] = true;
          leaders[t] = true;
          todo.add(t);
        }
        int covering = covering(pc);
        if (covering >= 0 && canThrow(op(pc))) for (Catch k : catches(covering)) {
          if (k.target <= pc) loops[k.target] = true;
          leaders[k.target] = true;
          todo.add(k.target);
        }
        int op = op(pc);
        pc = next(pc);
        if (pc >= size) throw new Unsupported("code without an end");
        if (op == 0x2b || op == 0x2c) leaders[pc] = true; // where no case matches
      }
    }
    byte[] start = new byte[registers];
    int at = registers - m.ins;
    if (!m.isStatic()) start[at++] = REF;
    for (byte k : m.key.words) start[at++] = k == MethodKey.REF ? REF : k == MethodKey.WIDE ? WIDE : k == MethodKey.INT ? INT : UNSET;
    flow(0, start);
    while (!work.isEmpty()) {
      int pc = work.remove();
      byte[] state = states[pc].clone();
      while (true) {
        int covering = covering(pc);
        if (covering >= 0 && canThrow(op(pc))) for (Catch k : catches(covering)) flow(k.target, state);
        step(pc, state);
        for (int t : targets(pc)) flow(t, state);
        int next = next(pc);
        if (next < 0) break;
        if (leaders[next]) { flow(next, state); break; }
        pc = next;
      }
    }
    if (osr >= 0 && states[osr] == null) throw new Unsupported("no loop at the entry");
    if (osr < 0) Arrays.fill(stable, registers - m.ins, registers, true);
    else if (!m.isStatic()) stable[registers - m.ins] = true;
    for (int pc = 0; pc < size; pc++) if (reached[pc]) {
      int to = written(pc);
      if (to >= 0) stable[to] = false;
    }
    if (out != this) return;
    int arg = registers - m.ins;
    if (!m.isStatic()) {
      early[arg] = stable[arg] && !m.owner.isInterface;
      arg++;
    }
    if (osr < 0) for (int i = 0, p = 0; i < m.key.words.length; i++, arg++) {
      if (m.key.words[i] == MethodKey.UPPER) continue;
      String type = m.key.params[p++];
      DexClass d = m.key.words[i] == MethodKey.REF && stable[arg] ? vm.definition(type) : null;
      early[arg] = d != null && !d.isInterface;
    }
  }

  /** Whether the code reads or writes fields of the object in a register. */
  private boolean fields(int r) {
    for (int pc = 0; pc < size; pc++) if (reached[pc] && op(pc) >= 0x52 && op(pc) <= 0x5f && c[pc] >>> 12 == r) return true;
    return false;
  }

  /** The register an instruction writes, or -1. */
  private int written(int pc) {
    int insn = c[pc], op = insn & 255, aa = insn >>> 8;
    switch (op) {
      case 0x01, 0x04, 0x07 -> { return aa & 15; }
      case 0x02, 0x05, 0x08 -> { return aa; }
      case 0x03, 0x06, 0x09 -> { return c[pc + 1]; }
    }
    byte[] s = new byte[registers];
    step(pc, s); // every kind it can write is not UNSET
    for (int i = 0; i < s.length; i++) if (s[i] != UNSET) return i;
    return -1;
  }

  private void step(int pc, byte[] s) {
    int insn = c[pc], op = insn & 255, aa = insn >>> 8, a = aa & 15, b = aa >>> 4;
    switch (op) {
      case 0x01, 0x07 -> s[a] = s[b];
      case 0x02, 0x08 -> s[aa] = s[c[pc + 1]];
      case 0x03, 0x09 -> s[c[pc + 1]] = s[c[pc + 2]];
      case 0x04 -> s[a] = WIDE;
      case 0x05 -> s[aa] = WIDE;
      case 0x06 -> s[c[pc + 1]] = WIDE;
      case 0x0a -> s[aa] = INT;
      case 0x0b, 0x16, 0x17, 0x18, 0x19 -> s[aa] = WIDE;
      case 0x0c, 0x0d, 0x1a, 0x1b, 0x1c, 0x22, 0xfe, 0xff -> s[aa] = REF;
      case 0x12 -> s[a] = b == 0 ? ZERO : INT;
      case 0x13, 0x15 -> s[aa] = c[pc + 1] == 0 ? ZERO : INT;
      case 0x14 -> s[aa] = i32(pc + 1) == 0 ? ZERO : INT;
      case 0x20, 0x21 -> s[a] = INT;
      case 0x23 -> s[a] = REF;
      case 0x2d, 0x2e, 0x2f, 0x30, 0x31, 0x44, 0x47, 0x48, 0x49, 0x4a, 0x60, 0x63, 0x64, 0x65, 0x66 -> s[aa] = INT;
      case 0x45, 0x61 -> s[aa] = WIDE;
      case 0x46, 0x62 -> s[aa] = REF;
      case 0x52, 0x55, 0x56, 0x57, 0x58 -> s[a] = INT;
      case 0x53 -> s[a] = WIDE;
      case 0x54 -> s[a] = REF;
      case 0x7d, 0x7e, 0x80, 0x81, 0x83, 0x86, 0x88, 0x89, 0x8b -> s[a] = WIDE;
      case 0x7b, 0x7c, 0x7f, 0x82, 0x84, 0x85, 0x87, 0x8a, 0x8c, 0x8d, 0x8e, 0x8f -> s[a] = INT;
      default -> {
        if (op >= 0x90 && op <= 0xaf) s[aa] = wideResult(op) ? WIDE : INT;
        else if (op >= 0xb0 && op <= 0xcf) s[a] = wideResult(op - 0x20) ? WIDE : INT;
        else if (op >= 0xd0 && op <= 0xd7) s[a] = INT;
        else if (op >= 0xd8 && op <= 0xe2) s[aa] = INT;
      }
    }
  }

  private static boolean wideResult(int op) { return op >= 0x9b && op <= 0xa5 || op >= 0xab; }

  // ---- Emitting

  private int allocate(int words) {
    int at = nextLocal;
    nextLocal += words;
    return at;
  }

  /** A local of the class file's method that nobody else uses until {@link #give}. */
  private int take(int kind, int register) {
    Integer free = out.spare.get(kind).poll();
    if (free != null) return free;
    int at = out.allocate(kind == 1 ? 2 : 1);
    out.slots.add(new int[]{at, kind, register});
    return at;
  }
  /** Holds the exception that a handler starts with. A method in place of a call has none. */
  private int caught() { return caughtLocal >= 0 ? caughtLocal : (caughtLocal = take(2, -1)); }
  private void give(int kind, int local) { out.spare.get(kind).add(local); }

  private int local(int register, int kind) {
    if (register >= registers) throw new Unsupported("register out of range");
    Integer known = locals.get(register * 4 + kind);
    if (known != null) return known;
    // The prologue fills the locals of the outer method's own registers, so those are always new ones.
    int at;
    if (out == this) slots.add(new int[]{at = allocate(kind == 1 ? 2 : 1), kind, register});
    else at = take(kind, -1);
    locals.put(register * 4 + kind, at);
    return at;
  }

  /** Puts a register's object on the stack as an instance of an app class. Null stays null, and nothing else can be there. */
  private void loadInst(int r) {
    if (typed[r]) { body.local(ALOAD, local(r, INST)); return; }
    if (early[r]) {
      typed[r] = true; // the prologue does it
      body.local(ALOAD, local(r, INST));
      return;
    }
    loadRef(r);
    body.type(0xc0, INST_TYPE);
    body.op(0x59);
    body.local(ASTORE, local(r, INST));
    typed[r] = true;
  }

  /** At a label, only what holds wherever the code came from is left. */
  private void forget() { for (int r = 0; r < registers; r++) if (!early[r]) typed[r] = false; }

  private void loadInt(int r) { body.local(ILOAD, local(r, 0)); }
  private void loadWide(int r) { body.local(LLOAD, local(r, 1)); }
  private void loadRef(int r) { body.local(ALOAD, local(r, 2)); }
  private void storeInt(int r) { body.local(ISTORE, local(r, 0)); }
  private void storeWide(int r) { body.local(LSTORE, local(r, 1)); }
  private void storeRef(int r) { body.local(ASTORE, local(r, 2)); }
  private void self() { body.local(ALOAD, 0); }
  private void vm() { self(); body.field(0xb4, CODE, "vm", "L" + CallShapes.VM + ";"); }

  private void constant(Object value, String type) {
    Integer known = constantIndex.get(value);
    if (known == null) {
      constantIndex.put(value, known = constants.size());
      constants.add(value);
      constantTypes.add(type);
    } else if (!constantTypes.get(known).equals(type)) throw new IllegalStateException("one constant of two types");
    body.field(0xb2, file.name, "c" + known, type);
  }

  private void rt(String name, String desc) { body.invoke(INVOKESTATIC, RT, name, desc); }

  /** The class file. {@link #constants} go to Jit.handoff first. */
  byte[] emit() {
    analyze();
    file = new ClassBytes(P + "Compiled", osr >= 0 ? CODE : shape.internal(), ClassBytes.SUPER | ClassBytes.FINAL);
    file.constructor();
    // this, the arguments (or the two register arrays), then the instruction count and the caught exception.
    int arguments = osr >= 0 ? 2 : 0;
    if (osr < 0) for (int i = 0; i < shape.kinds().length(); i++) arguments += shape.kinds().charAt(i) == 'J' ? 2 : 1;
    nextLocal = 1 + arguments;
    countLocal = allocate(1);
    boolean locked = osr < 0 && (m.access & 0x20) != 0;
    if (locked) lockLocal = allocate(1);
    firstSlot = nextLocal;

    body = file.new Code(0);
    labels = new ClassBytes.Label[size + 1];
    ClassBytes.Label bodyStart = new ClassBytes.Label();
    body.place(bodyStart);
    if (osr > 0) body.jump(0xa7, label(osr));
    List<Object[]> ranges = code();
    ClassBytes.Label bodyEnd = mark();
    handlers(ranges, bodyStart, bodyEnd, locked);
    return finish(locked);
  }

  /** Writes the instructions. Returns the ranges of the try items. */
  private List<Object[]> code() {
    int run = -1; // the try item of the open range
    ClassBytes.Label runStart = null;
    List<Object[]> ranges = new ArrayList<>();
    boolean falls = osr <= 0;
    for (int pc = 0; pc < size; pc++) {
      if (!reached[pc] || states[pc] == null && !falls) continue;
      byte[] state = states[pc];
      if (state != null) {
        current = state.clone();
        // OSR jumps to 0 only when 0 is the header itself.
        body.bind(label(pc));
        forget();
        startBlock(pc);
      }
      int covering = canThrow(op(pc)) ? covering(pc) : run;
      if (covering != run) {
        if (run >= 0) ranges.add(new Object[]{runStart, mark(), run});
        run = covering;
        runStart = mark();
      }
      int before = pc;
      instruction(pc);
      step(before, current);
      int to = written(before);
      if (to >= 0) typed[to] = false;
      int next = next(pc);
      if (conditional(pc) && states[next] == null) count(next);
      falls = next >= 0;
      if (next >= 0) {
        // Data can sit between instructions only after an unconditional jump, so the next one follows directly.
        pc = next - 1;
      }
    }
    if (run >= 0) ranges.add(new Object[]{runStart, mark(), run});
    return ranges;
  }

  private byte[] current;

  private ClassBytes.Label mark() {
    ClassBytes.Label l = new ClassBytes.Label();
    body.place(l);
    return l;
  }

  private ClassBytes.Label label(int pc) {
    ClassBytes.Label l = labels[pc];
    return l != null ? l : (labels[pc] = new ClassBytes.Label());
  }

  private boolean conditional(int pc) { return op(pc) >= 0x32 && op(pc) <= 0x3d; }

  /** Counts the instructions from pc that run together: up to a branch or the next block. */
  private void count(int pc) {
    int n = 0;
    for (int at = pc; at >= 0 && (at == pc || states[at] == null); at = next(at)) {
      n++;
      if (conditional(at)) break;
    }
    body.increment(countLocal, n);
  }

  private void startBlock(int pc) {
    count(pc);
    if (loops[pc]) {
      ClassBytes.Label on = new ClassBytes.Label();
      body.local(ILOAD, countLocal);
      body.constant(POLL);
      body.jump(0xa1, on); // if_icmplt
      self();
      body.local(ILOAD, countLocal);
      rt("poll", "(L" + CODE + ";I)I");
      body.local(ISTORE, countLocal);
      body.bind(on);
    }
  }

  private void leave() {
    self();
    body.op(0x59);
    body.field(0xb4, CODE, "count", "J");
    body.local(ILOAD, countLocal);
    body.op(0x85);
    body.op(0x61);
    body.field(0xb5, CODE, "count", "J");
    if (m.freezes) rt("freeze", "()V");
    if (osr < 0 && (m.access & 0x20) != 0) {
      body.local(ALOAD, lockLocal);
      self();
      rt("exit", "(" + O + "L" + CODE + ";)V");
    }
  }

  /** Dispatches each try item's exceptions, then unlocks on the way out. */
  private void handlers(List<Object[]> ranges, ClassBytes.Label bodyStart, ClassBytes.Label bodyEnd, boolean locked) {
    Map<Integer, ClassBytes.Label> stubs = new HashMap<>();
    ClassBytes.Label rethrow = new ClassBytes.Label();
    int thrown = ranges.isEmpty() ? -1 : take(2, -1); // the original, to throw on
    boolean rethrows = false;
    for (Object[] range : ranges) {
      int item = (int) range[2];
      ClassBytes.Label stub = stubs.get(item);
      if (stub == null) {
        stubs.put(item, stub = new ClassBytes.Label());
        body.handler(stub);
        body.op(0x59);
        body.local(ASTORE, thrown);
        self();
        rt("caught", "(Ljava/lang/Throwable;L" + CODE + ";)" + O);
        body.local(ASTORE, caught());
        boolean all = false;
        for (Catch k : catches(item)) {
          if (k.type == null) {
            body.jump(0xa7, label(k.target));
            all = true;
            break;
          }
          body.local(ALOAD, caught());
          constant(k.type, TYPE);
          rt("matches", "(" + O + TYPE + ")Z");
          body.jump(0x9a, label(k.target)); // ifne
        }
        if (!all) {
          body.jump(0xa7, rethrow);
          rethrows = true;
        }
      }
      body.range((ClassBytes.Label) range[0], (ClassBytes.Label) range[1], stub);
    }
    if (rethrows) {
      body.bind(rethrow);
      body.local(ALOAD, thrown);
      body.type(0xc0, "java/lang/Throwable");
      body.op(0xbf);
    }
    // Without a handler, C1 keeps no locals for the places that can throw: a sixth of what compiled code takes.
    if (!locked) return;
    ClassBytes.Label end = mark(), last = new ClassBytes.Label();
    // Handlers' own code is covered too: caught() throws on what is not a guest exception.
    body.handler(last);
    body.local(ALOAD, lockLocal);
    self();
    rt("exit", "(" + O + "L" + CODE + ";)V");
    body.op(0xbf);
    body.range(bodyStart, end, last);
  }

  /** Puts the prologue, which needs every local, in front of the body. */
  private byte[] finish(boolean locked) {
    // The arguments' locals, by register.
    int first = registers - m.ins, at = 1;
    Map<Integer, Integer> homes = new HashMap<>();
    int[] homeKinds = new int[m.ins], homeLocals = new int[m.ins + slots.size()];
    if (osr < 0) for (int r = first, i = m.isStatic() ? 0 : -1; i < m.key.words.length; r++, i++) {
      byte word = i < 0 ? MethodKey.REF : m.key.words[i];
      if (word == MethodKey.UPPER) continue;
      homeLocals[homes.size()] = at;
      homeKinds[homes.size()] = word == MethodKey.WIDE ? 1 : word == MethodKey.INT ? 0 : 2;
      homes.put(r, homes.size());
      at += word == MethodKey.WIDE ? 2 : 1;
    }
    int[] nodes = new int[nextLocal], kinds = new int[slots.size()], home = new int[kinds.length];
    Arrays.fill(nodes, -1);
    for (int i = 0; i < kinds.length; i++) {
      int[] slot = slots.get(i);
      nodes[slot[0]] = i;
      kinds[i] = slot[1];
      Integer argument = homes.get(slot[2]);
      home[i] = argument != null && homeKinds[argument] == slot[1] ? argument : -1;
    }
    LocalSharing sharing = new LocalSharing(body, nodes, kinds, Arrays.copyOf(homeKinds, homes.size()), home);

    // Both parts go through one Code, so emit the prologue into a second one and splice.
    ClassBytes.Code out = file.new Code(0), main = body;
    body = out;
    ByteArrayOutputStream types = new ByteArrayOutputStream();
    int count = 2;
    frame(types, 7, file.name);
    if (osr >= 0) {
      frame(types, 7, "[J");
      frame(types, 7, "[Ljava/lang/Object;");
      count += 2;
    } else for (int i = 0; i < shape.kinds().length(); i++, count++) frameKind(types, shape.kinds().charAt(i));
    out.constant(0);
    out.local(ISTORE, countLocal);
    frame(types, 1, null);
    if (locked) {
      if (m.isStatic()) constant(vm.classObject(m.owner.type), O);
      else out.local(ALOAD, 1);
      out.op(0x59);
      out.local(ASTORE, lockLocal);
      self();
      rt("enter", "(" + O + "L" + CODE + ";)V");
      frame(types, 7, "java/lang/Object");
      count++;
    }
    // One local for each group, in the order of their members, so none gets a higher number than it had.
    int next = firstSlot;
    int[] value = new int[sharing.groups]; // the member with a value from the start, or -1
    Arrays.fill(value, -1);
    for (int i = 0; i < kinds.length; i++) if (sharing.entry[i]) value[sharing.group[i]] = i;
    for (int i = 0; i < kinds.length; i++) {
      int group = sharing.group[i], kind = kinds[i];
      if (group < homes.size() || homeLocals[group] != 0) continue;
      homeLocals[group] = next;
      int register = value[group] < 0 ? -1 : slots.get(value[group])[2];
      if (register >= 0 && kind == INST && !early[register]) register = -1;
      if (register >= 0 && osr >= 0) {
        out.local(ALOAD, kind >= 2 ? 2 : 1);
        out.constant(register);
        out.op(kind >= 2 ? 0x32 : 0x2f);
        if (kind == 0) out.op(0x88);
        if (kind == INST) out.type(0xc0, INST_TYPE);
      } else if (register >= 0 && kind == INST) {
        out.local(ALOAD, homeLocals[homes.get(register)]);
        out.type(0xc0, INST_TYPE);
      } else if (kind == 1) out.constant(0L);
      else if (kind == 0) out.constant(0);
      else out.op(1);
      out.local(kind == 0 ? ISTORE : kind == 1 ? LSTORE : ASTORE, next);
      if (kind == INST) frame(types, 7, INST_TYPE);
      else frameKind(types, kind == 0 ? 'I' : kind == 1 ? 'J' : 'L');
      count++;
      next += kind == 1 ? 2 : 1;
    }
    sharing.renumber(homeLocals);
    out.locals = next;
    out.frameLocals(types.toByteArray(), count);
    out.append(main);

    for (int i = 0; i < constants.size(); i++) file.field(ClassBytes.STATIC | ClassBytes.FINAL, "c" + i, constantTypes.get(i));
    ClassBytes.Code init = file.new Code(1);
    init.invoke(INVOKESTATIC, P + "Jit", "take", "()[Ljava/lang/Object;");
    init.local(ASTORE, 0);
    for (int i = 0; i < constants.size(); i++) {
      init.local(ALOAD, 0);
      init.constant(i);
      init.op(0x32);
      String t = constantTypes.get(i);
      if (!t.equals(O)) init.type(0xc0, t.startsWith("[") ? t : t.substring(1, t.length() - 1));
      init.field(0xb3, file.name, "c" + i, t);
    }
    init.op(0xb1);
    file.method(ClassBytes.STATIC, "<clinit>", "()V", init);
    if (osr >= 0) file.method(0, "enter", "([J[Ljava/lang/Object;)" + O, out);
    else file.method(0, "call", shape.descriptor(), out);
    return file.finish();
  }

  private void frameKind(ByteArrayOutputStream types, char kind) {
    if (kind == 'I') types.write(1);
    else if (kind == 'J') types.write(4);
    else frame(types, 7, "java/lang/Object");
  }

  private void frame(ByteArrayOutputStream types, int tag, String name) {
    types.write(tag);
    if (name == null) return;
    int index = file.type(name);
    types.write(index >> 8);
    types.write(index);
  }

  Object[] constants() { return constants.toArray(); }

  // ---- Instructions

  private void instruction(int pc) {
    int insn = c[pc], op = insn & 255, aa = insn >>> 8, a = aa & 15, b = aa >>> 4;
    switch (op) {
      case 0x00 -> { if (aa != 0) throw new Unsupported("data in the code"); }
      case 0x01, 0x07 -> move(a, b);
      case 0x02, 0x08 -> move(aa, c[pc + 1]);
      case 0x03, 0x09 -> move(c[pc + 1], c[pc + 2]);
      case 0x04 -> { loadWide(b); storeWide(a); }
      case 0x05 -> { loadWide(c[pc + 1]); storeWide(aa); }
      case 0x06 -> { loadWide(c[pc + 2]); storeWide(c[pc + 1]); }
      case 0x0a -> storeInt(aa); // the call or filled array before it left its result on the stack
      case 0x0b -> storeWide(aa);
      case 0x0c -> storeRef(aa);
      case 0x0d -> { body.local(ALOAD, caught()); storeRef(aa); }
      case 0x0e, 0x0f, 0x10, 0x11 -> giveBack(op, aa);
      case 0x12 -> literal(a, (byte) aa >> 4);
      case 0x13 -> literal(aa, (short) c[pc + 1]);
      case 0x14 -> literal(aa, i32(pc + 1));
      case 0x15 -> literal(aa, c[pc + 1] << 16);
      case 0x16 -> { body.constant((long) (short) c[pc + 1]); storeWide(aa); }
      case 0x17 -> { body.constant((long) i32(pc + 1)); storeWide(aa); }
      case 0x18 -> {
        body.constant(Integer.toUnsignedLong(i32(pc + 1)) | (long) i32(pc + 3) << 32);
        storeWide(aa);
      }
      case 0x19 -> { body.constant((long) c[pc + 1] << 48); storeWide(aa); }
      case 0x1a -> { constant(links.string(c[pc + 1]), "Ljava/lang/String;"); storeRef(aa); }
      case 0x1b -> { constant(links.string(i32(pc + 1)), "Ljava/lang/String;"); storeRef(aa); }
      case 0x1c -> { constant(links.type(c[pc + 1]).literal, O); storeRef(aa); }
      case 0x1d, 0x1e -> { loadRef(aa); self(); rt(op == 0x1d ? "enter" : "exit", "(" + O + "L" + CODE + ";)V"); }
      case 0x1f -> { loadRef(aa); constant(links.type(c[pc + 1]), TYPE); rt("cast", "(" + O + TYPE + ")V"); }
      case 0x20 -> { loadRef(b); constant(links.type(c[pc + 1]), TYPE); rt("instance", "(" + O + TYPE + ")Z"); storeInt(a); }
      case 0x21 -> { loadRef(b); body.invoke(INVOKESTATIC, P + "Interpreter", "length", "(" + O + ")I"); storeInt(a); }
      case 0x22 -> create(aa, links.type(c[pc + 1]));
      case 0x23 -> { loadInt(b); newArray(links.type(c[pc + 1])); storeRef(a); }
      case 0x24, 0x25 -> filled(pc);
      case 0x26 -> {
        loadRef(aa);
        constant(m, "L" + P + "DexMethod;");
        body.constant(pc + i32(pc + 1));
        rt("fill", "(" + O + "L" + P + "DexMethod;I)V");
      }
      case 0x27 -> { loadRef(aa); rt("thrown", "(" + O + ")Ljava/lang/Throwable;"); body.op(0xbf); }
      case 0x28, 0x29, 0x2a -> body.jump(0xa7, label(targets(pc)[0]));
      case 0x2b, 0x2c -> choose(pc, aa);
      case 0x2d, 0x2e -> { floats(c[pc + 1]); body.op(op == 0x2d ? 0x95 : 0x96); storeInt(aa); }
      case 0x2f, 0x30 -> { doubles(c[pc + 1]); body.op(op == 0x2f ? 0x97 : 0x98); storeInt(aa); }
      case 0x31 -> { loadWide(c[pc + 1] & 255); loadWide(c[pc + 1] >>> 8); body.op(0x94); storeInt(aa); }
      case 0x32, 0x33 -> equal(pc, op == 0x32, a, b);
      case 0x34, 0x35, 0x36, 0x37 -> { // if_icmplt, ge, gt, le
        loadInt(a);
        loadInt(b);
        body.jump(op == 0x34 ? 0xa1 : op == 0x35 ? 0xa2 : op == 0x36 ? 0xa3 : 0xa4, label(targets(pc)[0]));
      }
      case 0x38, 0x39 -> {
        ClassBytes.Label to = label(targets(pc)[0]);
        if (kind(aa) == REF) { loadRef(aa); body.jump(op == 0x38 ? 0xc6 : 0xc7, to); }
        else { loadInt(aa); body.jump(op == 0x38 ? 0x99 : 0x9a, to); }
      }
      case 0x3a, 0x3b, 0x3c, 0x3d -> { loadInt(aa); body.jump(0x9b + op - 0x3a, label(targets(pc)[0])); }
      case 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a -> arrayGet(op, aa, c[pc + 1]);
      case 0x4b, 0x4c, 0x4d, 0x4e, 0x4f, 0x50, 0x51 -> arrayPut(op, aa, c[pc + 1]);
      case 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58 -> fieldGet(links.field(false, c[pc + 1]), a, b);
      case 0x59, 0x5a, 0x5b, 0x5c, 0x5d, 0x5e, 0x5f -> putField(links.field(false, c[pc + 1]), a, b);
      case 0x60, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66 -> staticGet(links.field(true, c[pc + 1]), aa);
      case 0x67, 0x68, 0x69, 0x6a, 0x6b, 0x6c, 0x6d -> staticPut(links.field(true, c[pc + 1]), aa);
      case 0x6e, 0x72, 0x74, 0x78 -> call(pc, links.method(MethodLink.VIRTUAL, c[pc + 1], m.owner));
      case 0x70, 0x76 -> call(pc, links.method(MethodLink.DIRECT, c[pc + 1], m.owner));
      case 0x71, 0x77 -> call(pc, links.method(MethodLink.STATIC, c[pc + 1], m.owner));
      case 0x6f, 0x75 -> call(pc, m.owner.own(MethodLink.SUPER, c[pc + 1]));
      case 0xfa, 0xfb, 0xfc, 0xfd -> handle(pc, op);
      case 0xfe, 0xff -> {
        constant(links, "L" + P + "DexLinks;");
        body.constant(c[pc + 1]);
        body.constant(op);
        rt("constant", "(L" + P + "DexLinks;II)" + O);
        storeRef(aa);
      }
      default -> {
        if (op >= 0x7b && op <= 0x8f) unary(op, a, b);
        else if (op >= 0x90 && op <= 0xaf) binary(op, aa, c[pc + 1] & 255, c[pc + 1] >>> 8);
        else if (op >= 0xb0 && op <= 0xcf) binary(op - 0x20, a, a, b);
        else if (op >= 0xd0 && op <= 0xe2) {
          boolean small = op >= 0xd8;
          int arg = c[pc + 1], literal = small ? (byte) (arg >>> 8) : (short) arg, source = small ? arg & 255 : b;
          int kind = op - (small ? 0x48 : 0x40);
          if (kind == 0x91) { body.constant(literal); loadInt(source); }
          else { loadInt(source); body.constant(literal); }
          body.op(INT_OPS[kind - 0x90]);
          storeInt(small ? aa : a);
        } else throw new Unsupported("opcode 0x" + Integer.toHexString(op));
      }
    }
  }

  private byte kind(int r) {
    byte k = current[r];
    if (k == UNSET || k == MIXED || k == WIDE) throw new Unsupported("register " + r + " has no single type");
    return k;
  }

  private void move(int to, int from) {
    byte k = kind(from);
    if (k != REF) { loadInt(from); storeInt(to); }
    if (k != INT) { loadRef(from); storeRef(to); }
  }

  private void literal(int r, int value) {
    body.constant(value);
    storeInt(r);
    if (value == 0) { body.op(1); storeRef(r); }
  }

  /** The return of a method in place of its call: the result goes to the stack at the end. */
  private void goOn(int op, int r) {
    if (m.freezes) rt("freeze", "()V");
    if (m.key.returns != (op == 0x0e ? 'V' : op == 0x0f ? 'I' : op == 0x10 ? 'J' : 'L')) throw new Unsupported("return type");
    if (wanted) load(m.key.returns, r);
    if (done == null) return;
    if (wanted) body.local(m.key.returns == 'L' ? ASTORE : m.key.returns == 'J' ? LSTORE : ISTORE, resultLocal);
    body.jump(0xa7, done);
  }

  private void giveBack(int op, int r) {
    if (out != this) { goOn(op, r); return; }
    leave();
    if (osr >= 0) {
      if (op == 0x0f || op == 0x10) {
        body.local(ALOAD, 1);
        body.constant(0);
        if (op == 0x0f) { loadInt(r); body.op(0x85); }
        else loadWide(r);
        body.op(0x50);
      }
      if (op == 0x11) loadRef(r);
      else body.op(1);
      body.op(0xb0);
      return;
    }
    char returns = m.key.returns;
    if (returns != (op == 0x0e ? 'V' : op == 0x0f ? 'I' : op == 0x10 ? 'J' : 'L')) throw new Unsupported("return type");
    switch (op) {
      case 0x0e -> body.op(0xb1);
      case 0x0f -> { loadInt(r); body.op(0xac); }
      case 0x10 -> { loadWide(r); body.op(0xad); }
      default -> { loadRef(r); body.op(0xb0); }
    }
  }

  private void create(int r, TypeLink type) {
    DexClass d = type.cls();
    if (d == null || !d.ready || (d.access & 0x600) != 0) {
      constant(type, TYPE);
      self();
      rt("create", "(" + TYPE + "L" + CODE + ";)" + O);
    } else {
      String made = d.overridesEquality ? INST_TYPE + "$Keyed" : INST_TYPE;
      body.type(0xbb, made);
      body.op(0x59);
      constant(d, "L" + P + "DexClass;");
      body.invoke(INVOKESPECIAL, made, "<init>", "(L" + P + "DexClass;)V");
    }
    storeRef(r);
  }

  /** From the length on the stack. */
  private void newArray(TypeLink type) {
    int code = switch (type.descriptor) {
      case "[Z" -> 4;
      case "[C" -> 5;
      case "[F" -> 6;
      case "[D" -> 7;
      case "[B" -> 8;
      case "[S" -> 9;
      case "[I" -> 10;
      case "[J" -> 11;
      default -> 0;
    };
    if (code != 0) { body.op(0xbc); body.u1(code); }
    else if (type.descriptor.equals("[Ljava/lang/Object;")) body.type(0xbd, "java/lang/Object");
    else { constant(type, TYPE); rt("array", "(I" + TYPE + ")" + O); }
  }

  private int register(int pc, int i) {
    int aa = c[pc] >>> 8, op = op(pc), arg = c[pc + 2];
    boolean range = op == 0x25 || op >= 0x74 && op <= 0x78 || op == 0xfb || op == 0xfd;
    return range ? arg + i : (arg | (aa & 15) << 16) >>> 4 * i & 15;
  }

  private void filled(int pc) {
    int aa = c[pc] >>> 8, n = op(pc) == 0x25 ? aa : aa >>> 4;
    TypeLink type = links.type(c[pc + 1]);
    body.constant(n);
    newArray(type);
    char kind = type.descriptor.charAt(1);
    for (int i = 0; i < n; i++) {
      body.op(0x59);
      body.constant(i);
      int r = register(pc, i);
      switch (kind) {
        case 'L', '[' -> { loadRef(r); self(); rt("arrayRef", "(" + O + "I" + O + "L" + CODE + ";)V"); }
        case 'F', 'I' -> { loadInt(r); rt("arrayInt", "(" + O + "II)V"); }
        case 'Z', 'B' -> { loadInt(r); body.op(0x54); }
        case 'C' -> { loadInt(r); body.op(0x55); }
        case 'S' -> { loadInt(r); body.op(0x56); }
        default -> throw new Unsupported("filled array of " + type);
      }
    }
    if (op(pc + 3) != 0x0c) body.op(0x57);
  }

  private void choose(int pc, int r) {
    int at = pc + i32(pc + 1), n = c[at + 1], op = op(pc);
    int[] to = targets(pc);
    ClassBytes.Label miss = label(pc + 3);
    loadInt(r);
    if (n == 0) { body.op(0x57); body.jump(0xa7, miss); return; }
    int from = body.length;
    body.op(op == 0x2b ? 0xaa : 0xab);
    // Offsets are aligned from the method's start, and the prologue in front is a multiple of four bytes.
    while ((body.length & 3) != 0) body.u1(0);
    body.target(from, miss);
    if (op == 0x2b) {
      int low = i32(at + 2);
      if (low > low + n - 1) throw new Unsupported("switch wraps around");
      body.u4(low);
      body.u4(low + n - 1);
      for (int t : to) body.target(from, label(t));
    } else {
      body.u4(n);
      for (int i = 0; i < n; i++) {
        body.u4(i32(at + 2 + i * 2));
        body.target(from, label(to[i]));
      }
    }
  }

  private void equal(int pc, boolean want, int a, int b) {
    ClassBytes.Label to = label(targets(pc)[0]);
    byte x = kind(a), y = kind(b);
    if (x == REF || y == REF) {
      if (x == INT || y == INT) throw new Unsupported("comparison of an int and a reference");
      loadRef(a);
      loadRef(b);
      rt(want ? "same" : "differ", "(" + O + O + ")Z");
      body.jump(0x9a, to);
    } else {
      loadInt(a);
      loadInt(b);
      body.jump(want ? 0x9f : 0xa0, to);
    }
  }

  private void arrayGet(int op, int to, int pair) {
    loadRef(pair & 255);
    String cast = op == 0x47 ? "[Z" : op == 0x48 ? "[B" : op == 0x49 ? "[C" : op == 0x4a ? "[S" : null;
    if (cast != null) body.type(0xc0, cast);
    loadInt(pair >>> 8);
    switch (op) {
      case 0x44 -> { rt("arrayInt", "(" + O + "I)I"); storeInt(to); }
      case 0x45 -> { rt("arrayLong", "(" + O + "I)J"); storeWide(to); }
      case 0x46 -> { rt("arrayRef", "(" + O + "I)" + O); storeRef(to); }
      default -> { body.op(op == 0x49 ? 0x34 : op == 0x4a ? 0x35 : 0x33); storeInt(to); }
    }
  }

  private void arrayPut(int op, int from, int pair) {
    loadRef(pair & 255);
    String cast = op == 0x4e ? "[Z" : op == 0x4f ? "[B" : op == 0x50 ? "[C" : op == 0x51 ? "[S" : null;
    if (cast != null) body.type(0xc0, cast);
    loadInt(pair >>> 8);
    switch (op) {
      case 0x4b -> { loadInt(from); rt("arrayInt", "(" + O + "II)V"); }
      case 0x4c -> { loadWide(from); rt("arrayLong", "(" + O + "IJ)V"); }
      case 0x4d -> { loadRef(from); self(); rt("arrayRef", "(" + O + "I" + O + "L" + CODE + ";)V"); }
      default -> { loadInt(from); body.op(op == 0x50 ? 0x55 : op == 0x51 ? 0x56 : 0x54); }
    }
  }

  private void load(char letter, int r) { if (letter == 'L') loadRef(r); else if (letter == 'J') loadWide(r); else loadInt(r); }
  private void store(char letter, int r) { if (letter == 'L') storeRef(r); else if (letter == 'J') storeWide(r); else storeInt(r); }

  private void fieldGet(FieldLink f, int to, int object) {
    getField(f, object);
    store(f.letter, to);
  }

  private void getField(FieldLink f, int object) {
    if (f.mode == FieldLink.UNRESOLVED) f.resolve(false);
    if (f.mode == FieldLink.INSTANCE && !f.isVolatile) {
      loadInst(object);
      body.field(0xb4, INST_TYPE, f.letter == 'L' ? "refs" : "prims", f.letter == 'L' ? CallShapes.REFS : "[J");
      body.constant(f.slot);
      body.op(f.letter == 'L' ? 0x32 : 0x2f);
      if (f.letter == 'I') body.op(0x88);
    } else {
      constant(f, FIELD);
      loadRef(object);
      if (f.letter == 'L') body.invoke(INVOKEVIRTUAL, P + "FieldLink", "reference", "(" + O + ")" + O);
      else {
        body.invoke(INVOKEVIRTUAL, P + "FieldLink", "prim", "(" + O + ")J");
        if (f.letter == 'I') body.op(0x88);
      }
    }
  }

  private void putField(FieldLink f, int from, int object) {
    if (f.mode == FieldLink.UNRESOLVED) f.resolve(false);
    if (f.mode == FieldLink.INSTANCE && !f.isVolatile) {
      loadInst(object);
      body.field(0xb4, INST_TYPE, f.letter == 'L' ? "refs" : "prims", f.letter == 'L' ? CallShapes.REFS : "[J");
      body.constant(f.slot);
      load(f.letter, from);
      if (f.letter == 'I') body.op(0x85);
      body.op(f.letter == 'L' ? 0x53 : 0x50);
    } else {
      constant(f, FIELD);
      loadRef(object);
      load(f.letter, from);
      if (f.letter == 'I') body.op(0x85);
      if (f.letter == 'L') body.invoke(INVOKEVIRTUAL, P + "FieldLink", "reference", "(" + O + O + ")V");
      else body.invoke(INVOKEVIRTUAL, P + "FieldLink", "prim", "(" + O + "J)V");
    }
  }

  /** Whether a static field's array can be a constant: its class is initialized, so no check is left to do. */
  private static boolean fixed(FieldLink f) {
    if (f.mode == FieldLink.UNRESOLVED) f.resolve(true);
    return f.mode == FieldLink.STATIC && f.owner.ready && !f.isVolatile;
  }

  private void staticGet(FieldLink f, int to) {
    getStatic(f);
    store(f.letter, to);
  }

  private void getStatic(FieldLink f) {
    if (fixed(f)) {
      boolean ref = f.letter == 'L';
      constant(ref ? f.owner.staticRefs : f.owner.staticPrims, ref ? CallShapes.REFS : "[J");
      body.constant(f.slot);
      body.op(ref ? 0x32 : 0x2f);
      if (f.letter == 'I') body.op(0x88);
    } else {
      constant(f, FIELD);
      if (f.letter == 'L') body.invoke(INVOKEVIRTUAL, P + "FieldLink", "staticReference", "()" + O);
      else {
        body.invoke(INVOKEVIRTUAL, P + "FieldLink", "staticPrim", "()J");
        if (f.letter == 'I') body.op(0x88);
      }
    }
  }

  private void staticPut(FieldLink f, int from) {
    if (fixed(f)) {
      boolean ref = f.letter == 'L';
      constant(ref ? f.owner.staticRefs : f.owner.staticPrims, ref ? CallShapes.REFS : "[J");
      body.constant(f.slot);
      load(f.letter, from);
      if (f.letter == 'I') body.op(0x85);
      body.op(ref ? 0x53 : 0x50);
    } else {
      constant(f, FIELD);
      load(f.letter, from);
      if (f.letter == 'I') body.op(0x85);
      if (f.letter == 'L') body.invoke(INVOKEVIRTUAL, P + "FieldLink", "staticReference", "(" + O + ")V");
      else body.invoke(INVOKEVIRTUAL, P + "FieldLink", "staticPrim", "(J)V");
    }
  }

  /**
   * The one method a call can reach, as far as is known now. Sole: while no class overrides it. Cls: on receivers of
   * that class, the only one the call has seen.
   */
  private record Known(DexMethod method, DexClass.Sole sole, DexClass cls) {}

  private Known known(MethodLink link) {
    DexMethod d = fixed(link);
    if (d != null) return new Known(d, null, null);
    if (link.kind != MethodLink.VIRTUAL || link.key.intrinsic || link.cache.method() == null) return null;
    DexClass named = vm.definition(link.owner);
    if (named != null && !named.isInterface) {
      d = named.declared(link.key);
      if (d != null && !d.isStatic() && !d.owner.isInterface && (d.code != 0 || (d.access & 0x100) != 0)) {
        DexClass.Sole sole = named.sole(link.key);
        if (sole != null) return new Known(d, sole, null);
      }
    }
    MethodLink.Cached last = link.cache;
    return link.turns < 2 && last.cls() != null && last.method() != null ? new Known(last.method(), null, last.cls()) : null;
  }

  private DexMethod fixed(MethodLink link) {
    if (link.kind == MethodLink.STATIC) return link.target;
    String owner = link.owner;
    if (link.key.intrinsic) return null;
    DexClass named = vm.definition(owner);
    DexMethod d = named == null ? null : named.declared(link.key);
    if (d == null || d.isStatic() || d.code == 0 && (d.access & 0x100) == 0) return null;
    if (link.kind == MethodLink.DIRECT) return d;
    return link.kind == MethodLink.VIRTUAL && ((d.access & 0x12) != 0 || (named.access & 0x10) != 0) ? d : null;
  }

  /**
   * Writes a getter, setter, constant or empty method in place of its call: most calls of Kotlin code reach one, and
   * the JVM's compiler cannot see through a call by {@code entry}. False leaves the call as it is.
   */
  private boolean inline(int pc, DexMethod d) {
    if (!open(d)) return false;
    char[] i = d.insns();
    if (d.freezes) return false;
    int op = i[0] & 255, a = i[0] >>> 8 & 15, b = i[0] >>> 12, length = i.length - 1, first = d.registers - d.ins;
    int end = switch (op) {
      case 0x0e, 0x12 -> op == 0x0e ? 0 : 1;
      case 0x13, 0x15, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a, 0x5b, 0x5c, 0x5d, 0x5e, 0x5f,
          0x60, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66 -> 2;
      case 0x70 -> 3;
      default -> -1;
    };
    if (end < 0 || length != end + 1) return false;
    DexLinks from = d.owner.links;
    char returns = d.key.returns;
    int last = i[end], give = returns == 'V' ? 0x0e : returns == 'I' ? 0x0f : returns == 'J' ? 0x10 : 0x11;
    if ((last & 255) != give) return false;
    int result = last >>> 8;
    boolean receiver = !d.isStatic();
    FieldLink f = null;
    int value = -1; // the setter's argument
    if (op >= 0x52 && op <= 0x5f) {
      f = from.field(false, i[1]);
      if (f.mode == FieldLink.UNRESOLVED) f.resolve(false);
      if (!receiver || b != first || f.mode != FieldLink.INSTANCE || f.isVolatile) return false;
      if (op >= 0x59) {
        for (int at = 0, word = 1; at < d.key.words.length; at++, word++)
          if (first + word == a && d.key.words[at] == switch (f.letter) {
            case 'L' -> MethodKey.REF;
            case 'J' -> MethodKey.WIDE;
            default -> MethodKey.INT;
          }) value = word;
        if (value < 0 || returns != 'V') return false;
      } else if (result != a || f.letter != returns) return false;
    } else if (op >= 0x60 && op <= 0x66) {
      f = from.field(true, i[1]);
      if (!fixed(f) || result != i[0] >>> 8 || f.letter != returns) return false;
    } else if (op == 0x70) {
      if (!from.method(MethodLink.DIRECT, i[1], d.owner).nothing) return false;
    } else if (op != 0x0e && (returns != 'I' || result != (op == 0x12 ? a : i[0] >>> 8))) return false;

    if (receiver && !(op >= 0x52 && op <= 0x5f)) check(register(pc, 0)); // a field access checks by itself
    out.taken.add(d);
    body.increment(countLocal, op == 0x0e ? 1 : 2);
    if (op >= 0x59 && op <= 0x5f) putField(f, register(pc, value), register(pc, 0));
    else if (op >= 0x52 && op <= 0x58) getField(f, register(pc, 0));
    else if (op >= 0x60 && op <= 0x66) getStatic(f);
    else if (op == 0x12) body.constant((byte) (i[0] >>> 8) >> 4);
    else if (op == 0x13) body.constant((short) i[1]);
    else if (op == 0x15) body.constant(i[1] << 16);
    int next = op(pc + 3);
    if (returns != 'V' && (next < 0x0a || next > 0x0c)) body.op(returns == 'J' ? 0x58 : 0x57);
    return true;
  }

  /** Whether a method's code can stand in place of a call. Nothing may watch it, and its class is initialized. */
  private static boolean open(DexMethod d) { return d.plain && d.limit >= 0 && d.advised == null && (!d.isStatic() || d.owner.ready); }

  /** Fails as a call on null does. */
  private void check(int r) {
    if (!m.isStatic() && r == registers - m.ins && stable[r]) return; // this
    loadRef(r);
    body.invoke(INVOKEVIRTUAL, "java/lang/Object", "getClass", "()Ljava/lang/Class;");
    body.op(0x57);
  }

  private boolean fits(DexMethod d, int most) {
    if (!open(d) || SMALL == 0 || depth >= DEEP || body.length > ROOM || out.refused.contains(d) || d.count == 0 && d.compiled == null) return false;
    int units = d.insns().length - 1;
    if (units > most || units > out.budget || d.registers > 40 || d.owner.links.dex.u16(d.code + 6) != 0) return false; // no try items
    for (JitMethod at = this; at != null; at = at.from) if (at.m == d) return false;
    return true;
  }

  /** Writes a small method in place of its call. Its registers become locals of this method. */
  private void write(int pc, DexMethod d) {
    JitMethod in;
    try {
      in = new JitMethod(this, d);
      in.analyze();
      int returns = 0, end = -1;
      for (int at = 0; at < in.size; at++) if (in.reached[at]) {
        int op = in.op(at);
        if (op >= 0x0e && op <= 0x11) returns++;
        if (op == 0x1d || op == 0x1e) throw new Unsupported("a lock"); // the outer method's handler would not release it
        end = at;
      }
      if (returns == 0) throw new Unsupported("no return");
      in.labels = new ClassBytes.Label[in.size + 1];
      if (returns > 1 || in.op(end) < 0x0e || in.op(end) > 0x11) in.done = new ClassBytes.Label();
    } catch (Unsupported e) {
      throw new Refused(d);
    }
    out.budget -= in.size;
    char returns = d.key.returns;
    int next = op(pc + 3), first = in.registers - in.m.ins, at = 0;
    in.wanted = returns != 'V' && next >= 0x0a && next <= 0x0c;
    if (!d.isStatic()) {
      int r = register(pc, at++);
      check(r);
      loadRef(r);
      in.storeRef(first);
      if (in.stable[first] && !d.owner.isInterface && (typed[r] || in.fields(first))) {
        loadInst(r);
        body.local(ASTORE, in.local(first, INST));
        in.early[first] = in.typed[first] = true;
      }
    }
    for (byte k : d.key.words) {
      int r = register(pc, at), to = first + at++;
      switch (k) {
        case MethodKey.REF -> { loadRef(r); in.storeRef(to); }
        case MethodKey.WIDE -> { loadWide(r); in.storeWide(to); }
        case MethodKey.INT -> { loadInt(r); in.storeInt(to); }
        default -> {}
      }
    }
    int kind = returns == 'L' ? 2 : returns == 'J' ? 1 : 0;
    if (in.done != null && in.wanted) in.resultLocal = take(kind, -1);
    out.inlined.add(new GuestStack.Inlined(d, number));
    out.taken.add(d);
    in.number = out.inlined.size();
    body.line(in.number);
    try { in.code(); }
    catch (Unsupported e) { throw new Refused(d); }
    body.line(number);
    if (in.done != null) {
      body.bind(in.done);
      if (in.wanted) {
        body.local(returns == 'L' ? ALOAD : returns == 'J' ? LLOAD : ILOAD, in.resultLocal);
        give(kind, in.resultLocal);
      }
    }
    in.locals.forEach((id, local) -> give(id % 4, local));
  }

  private void call(int pc, MethodLink link) {
    int aa = c[pc] >>> 8, n = op(pc) >= 0x74 ? aa : aa >>> 4;
    if (n != link.words) throw new Unsupported("argument count");
    if (link.nothing) return;
    CallShapes.Shape callee = CallShapes.of(link.key, link.kind != MethodLink.STATIC);
    if (callee == null) throw new Unsupported("too many arguments");
    Known reached = known(link);
    DexMethod known = reached == null ? null : reached.method;
    if (reached != null && (reached.sole != null || reached.cls != null)) {
      guarded(pc, link, callee, reached);
      return;
    }
    if (known != null) {
      if (inline(pc, known)) return;
      if (fits(known, SMALL)) { write(pc, known); return; }
    }
    general(pc, link, callee, known);
  }

  /** Puts a method in place of its call for the receivers that reach it. */
  private void guarded(int pc, MethodLink link, CallShapes.Shape callee, Known reached) {
    DexMethod d = reached.method;
    boolean small = open(d) && d.insns().length <= 5 && !out.refused.contains(d);
    if (!small && !fits(d, reached.sole != null ? SMALL : GUARDED)) { general(pc, link, callee, null); return; }
    ClassBytes.Label other = new ClassBytes.Label(), after = new ClassBytes.Label();
    if (reached.sole != null) {
      constant(reached.sole, "L" + P + "DexClass$Sole;");
      body.field(0xb4, P + "DexClass$Sole", "holds", "Z");
    } else {
      loadRef(register(pc, 0));
      constant(reached.cls, "L" + P + "DexClass;");
      rt("is", "(" + O + "L" + P + "DexClass;)Z");
    }
    body.jump(0x99, other);
    boolean[] before = typed.clone();
    if (!inline(pc, d)) {
      if (!fits(d, reached.sole != null ? SMALL : GUARDED)) throw new Refused(d);
      write(pc, d);
    }
    char returns = link.key.returns;
    int next = op(pc + 3), kind = returns == 'L' ? 2 : returns == 'J' ? 1 : 0, result = -1;
    boolean wanted = returns != 'V' && next >= 0x0a && next <= 0x0c;
    int store = returns == 'L' ? ASTORE : returns == 'J' ? LSTORE : ISTORE;
    if (wanted) body.local(store, result = take(kind, -1));
    body.jump(0xa7, after);
    body.bind(other);
    typed = before.clone();
    general(pc, link, callee, null);
    if (wanted) body.local(store, result);
    body.bind(after);
    typed = before;
    if (wanted) {
      body.local(returns == 'L' ? ALOAD : returns == 'J' ? LLOAD : ILOAD, result);
      give(kind, result);
    }
  }

  private void general(int pc, MethodLink link, CallShapes.Shape callee, DexMethod known) {
    boolean stat = link.kind == MethodLink.STATIC;
    if (known != null) {
      if (!stat) check(register(pc, 0));
      known.code(vm);
      constant(known, "L" + P + "DexMethod;");
      body.field(0xb4, CallShapes.TARGET, "entry", "L" + CODE + ";");
      body.type(0xc0, callee.internal());
    }
    int at = 0;
    if (!stat) loadRef(register(pc, at++));
    for (byte k : link.key.words) {
      int r = register(pc, at++);
      switch (k) {
        case MethodKey.REF -> loadRef(r);
        case MethodKey.WIDE -> loadWide(r);
        case MethodKey.INT -> loadInt(r);
        default -> {}
      }
    }
    if (known != null) body.invoke(INVOKEVIRTUAL, callee.internal(), "call", callee.descriptor());
    else {
      constant(link, LINK);
      body.invoke(INVOKESTATIC, callee.internal(), stat ? "fixed" : "virtual", CallShapes.through(callee.descriptor()));
    }
    int next = op(pc + 3);
    if (link.key.returns != 'V' && (next < 0x0a || next > 0x0c)) body.op(link.key.returns == 'J' ? 0x58 : 0x57);
  }

  /** A method handle's or call site's call, with boxed words as the interpreter makes it. */
  private void handle(int pc, int op) {
    boolean polymorphic = op <= 0xfb;
    int aa = c[pc] >>> 8, n = (op & 1) != 0 ? aa : aa >>> 4;
    Dynamic.Proto proto;
    try { proto = polymorphic ? vm.dynamic.proto(links.dex, c[pc + 3]) : vm.dynamic.siteType(links.dex, c[pc + 1]); }
    catch (UnsupportedOperationException e) { throw new Unsupported(e.getMessage()); } // the call reports it if it runs
    constant(links, "L" + P + "DexLinks;");
    body.constant(c[pc + 1]);
    body.constant(polymorphic ? c[pc + 3] : -1);
    body.constant(n);
    body.type(0xbd, "java/lang/Object");
    int i = 0;
    if (polymorphic) word(pc, i++, 'L');
    for (String t : proto.params()) {
      word(pc, i, MethodKey.letter(t));
      i += Vm.wide(t) ? 2 : 1;
    }
    if (i != n) throw new Unsupported("argument count");
    rt("handle", "(L" + P + "DexLinks;II[" + O + ")" + O);
    char kind = proto.ret().equals("V") ? 'V' : MethodKey.letter(proto.ret());
    int next = op(pc + (polymorphic ? 4 : 3));
    if (kind == 'V' || next < 0x0a || next > 0x0c) { body.op(0x57); return; }
    if (kind == 'L') { body.invoke(INVOKESTATIC, P + "Interpreter", "reference", "(" + O + ")" + O); return; }
    body.op(1);
    body.invoke(INVOKESTATIC, P + "Interpreter", "bits", "(" + O + O + ")J");
    if (kind == 'I') body.op(0x88);
  }

  private void word(int pc, int i, char kind) {
    body.op(0x59);
    body.constant(i);
    load(kind, register(pc, i));
    if (kind == 'I') body.invoke(INVOKESTATIC, "java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;");
    if (kind == 'J') body.invoke(INVOKESTATIC, "java/lang/Long", "valueOf", "(J)Ljava/lang/Long;");
    body.op(0x53);
  }

  // ---- Arithmetic

  private static final int[] INT_OPS = {0x60, 0x64, 0x68, 0x6c, 0x70, 0x7e, 0x80, 0x82, 0x78, 0x7a, 0x7c};
  private static final int[] LONG_OPS = {0x61, 0x65, 0x69, 0x6d, 0x71, 0x7f, 0x81, 0x83, 0x79, 0x7b, 0x7d};
  private static final int[] FLOAT_OPS = {0x62, 0x66, 0x6a, 0x6e, 0x72};

  private void toFloat() { body.invoke(INVOKESTATIC, "java/lang/Float", "intBitsToFloat", "(I)F"); }
  private void fromFloat() { body.invoke(INVOKESTATIC, "java/lang/Float", "floatToRawIntBits", "(F)I"); }
  private void toDouble() { body.invoke(INVOKESTATIC, "java/lang/Double", "longBitsToDouble", "(J)D"); }
  private void fromDouble() { body.invoke(INVOKESTATIC, "java/lang/Double", "doubleToRawLongBits", "(D)J"); }
  private void floats(int pair) { loadInt(pair & 255); toFloat(); loadInt(pair >>> 8); toFloat(); }
  private void doubles(int pair) { loadWide(pair & 255); toDouble(); loadWide(pair >>> 8); toDouble(); }

  private void binary(int op, int to, int x, int y) {
    if (op <= 0x9a) { loadInt(x); loadInt(y); body.op(INT_OPS[op - 0x90]); storeInt(to); }
    else if (op <= 0xa5) {
      loadWide(x);
      if (op >= 0xa3) loadInt(y); else loadWide(y);
      body.op(LONG_OPS[op - 0x9b]);
      storeWide(to);
    } else if (op <= 0xaa) { floats(x | y << 8); body.op(FLOAT_OPS[op - 0xa6]); fromFloat(); storeInt(to); }
    else { doubles(x | y << 8); body.op(FLOAT_OPS[op - 0xab] + 1); fromDouble(); storeWide(to); }
  }

  private void unary(int op, int to, int from) {
    switch (op) {
      case 0x7b, 0x7c, 0x7f, 0x81, 0x82, 0x83, 0x87, 0x88, 0x89, 0x8d, 0x8e, 0x8f -> loadInt(from);
      default -> loadWide(from);
    }
    if (op >= 0x87 && op <= 0x89) toFloat();
    if (op >= 0x8a && op <= 0x8c) toDouble();
    switch (op) {
      case 0x7b -> body.op(0x74);
      case 0x7c -> { body.constant(-1); body.op(0x82); }
      case 0x7d -> body.op(0x75);
      case 0x7e -> { body.constant(-1L); body.op(0x83); }
      case 0x7f -> { body.constant(Integer.MIN_VALUE); body.op(0x82); }
      case 0x80 -> { body.constant(Long.MIN_VALUE); body.op(0x83); }
      case 0x81 -> body.op(0x85);
      case 0x82 -> body.op(0x86);
      case 0x83 -> body.op(0x87);
      case 0x84 -> body.op(0x88);
      case 0x85 -> body.op(0x89);
      case 0x86 -> body.op(0x8a);
      case 0x87 -> body.op(0x8b);
      case 0x88 -> body.op(0x8c);
      case 0x89 -> body.op(0x8d);
      case 0x8a -> body.op(0x8e);
      case 0x8b -> body.op(0x8f);
      case 0x8c -> body.op(0x90);
      case 0x8d -> body.op(0x91);
      case 0x8e -> body.op(0x92);
      default -> body.op(0x93);
    }
    switch (op) {
      case 0x82, 0x85, 0x8c -> fromFloat();
      case 0x83, 0x86, 0x89 -> fromDouble();
      default -> {}
    }
    switch (op) {
      case 0x7d, 0x7e, 0x80, 0x81, 0x83, 0x86, 0x88, 0x89, 0x8b -> storeWide(to);
      default -> storeInt(to);
    }
  }
}
