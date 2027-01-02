package dev.apksim.art;

import static dev.apksim.art.ArmAsm.*;

import java.lang.invoke.MethodHandles;
import java.util.Arrays;

/**
 * Turns the ARM64 code reachable from one address by direct branches into one Java method, which the JVM then
 * compiles. Guest registers are local variables inside it. They are loaded from ArmCpu on entry, and only the
 * ones that may have changed are stored back on the way out. A return or computed branch leaves the method with
 * the guest address to go on from. A call is a Java call of the other function's code. Everything is stored before
 * it, and when it comes back to the instruction after it, what is needed there is loaded again.
 *
 * Every instruction is generated twice. The first pass goes to a scratch buffer and records which registers it
 * reads and writes, so there is no second table of operands to keep right.
 */
final class ArmEmitter {
  private static final int BEFORE = 1024, WINDOW = 8192, MOST = 600, BYTES = 7900;
  private static final String CPU = "dev/apksim/art/ArmCpu", MEM = "dev/apksim/art/ArmMemory",
      UNSAFE = "jdk/internal/misc/Unsafe", RAW = "dev/apksim/art/ArmRaw", OPS = "dev/apksim/art/ArmOps", CODE = "dev/apksim/art/ArmBlocks$Code", ENTRY_CLASS = "dev/apksim/art/ArmBlocks$Entry", SELF = "dev/apksim/art/Arm64";
  private static final int SEEN = 1, LEADER = 2, ENTRY = 4, AFTER = 8;
  // Local variables before the guest registers.
  private static final int L_CPU = 1, L_ENTRY = 2, L_X = 3, L_V = 4, L_HI = 5, L_RD = 6, L_WR = 7, L_MEM = 8,
      L_N = 9, L_KIND = 10, L_PC = 11, L_FA = 13, L_FB = 15, L_SPAN = 17, SPANS = 4, L_FROM = L_SPAN + SPANS, L_REGS = L_FROM + 2 * SPANS;
  private static final int FUEL = 1 << 20;
  private static final long FLAGS = 1L << 63; // among the X bits kept in a long: 0-30, SP at 31, flags at 63

  private final ArmMemory mem;
  private final ArmBlocks blocks;
  private final long start, base;
  private int limit = MOST;
  /** The guest handles SIGSEGV, as Go does to turn a nil pointer into a panic: a fault leaves its place and registers. */
  private final boolean precise;
  private byte[] state;
  private int[] code;
  private int first, last;

  private int[] leaders;     // instruction indices, ascending
  private int[] blockOf;     // by instruction index
  private int count;         // blocks
  private int[] end;         // the last instruction of each block
  private int[] entryIndex;
  private int entryCount;

  // Recorded by the first pass, per block: registers read before they are written, and written.
  private long useX, defX, useV, defV;
  private long[] upX, outX, upV, outV; // live
  private long[] exposedX, writtenX, exposedV, writtenV, dirtyInX, dirtyInV, dirtyOutX, dirtyOutV;
  private boolean[] flushes;           // a call out of the method inside the block stored everything
  private boolean flushed;

  private final java.util.List<ArmBlocks.Entry> links = new java.util.ArrayList<>();
  private ArmAsm a;
  private boolean recording;
  private int[] xLocal = new int[32], vLocal = new int[32], hLocal = new int[32];
  private int temps;
  private int kind;                    // of the flags, or -1 if it differs between paths
  private int[] kindIn;
  private long dirtyX, dirtyV;
  private int[] labels;
  private final java.util.HashMap<java.util.List<Long>, Integer> exits = new java.util.HashMap<>();

  ArmEmitter(ArmMemory mem, ArmBlocks blocks, long start) {
    this.mem = mem;
    this.blocks = blocks;
    this.start = start;
    precise = blocks.precise;
    base = Math.max(ArmMemory.IMAGE_START, start - 4 * BEFORE);
  }

  long[] entries() {
    long[] out = new long[entryCount];
    for (int i = 0; i < count; i++) if (entryIndex[i] >= 0) out[entryIndex[i]] = base + 4L * leaders[i];
    return out;
  }

  /** Every place inside that a branch or a return of interpreted code can come to. */
  long[] places() {
    long[] out = new long[count];
    for (int b = 0; b < count; b++) out[b] = base + 4L * leaders[b];
    return out;
  }

  private boolean after(int b) { return (state[leaders[b]] & AFTER) != 0; }

  ArmBlocks.Code translate() {
    for (; limit >= 1; limit /= 2) {
      byte[] bytes = attempt();
      if (bytes == null) continue;
      try {
        ArmBlocks.Code code = (ArmBlocks.Code) MethodHandles.lookup().defineHiddenClass(bytes, true, CallShapes.options()).lookupClass()
            .getDeclaredConstructor().newInstance();
        code.links = links.toArray(new ArmBlocks.Entry[0]);
        return code;
      } catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    }
    return null;
  }

  // -- Control flow

  private static int rd(int i) { return i & 31; }
  private static int rn(int i) { return i >>> 5 & 31; }
  private static int ra(int i) { return i >>> 10 & 31; }
  private static int rm(int i) { return i >>> 16 & 31; }
  private static boolean jump(int i) { return (i & 0xfc000000) == 0x14000000; }
  private static boolean call(int i) { return (i & 0xfc000000) == 0x94000000; }
  private static boolean conditional(int i) {
    return (i & 0xff000010) == 0x54000000 || (i & 0x7c000000) == 0x34000000;
  }
  private static boolean indirect(int i) { return (i & 0xff9ffc1f) == 0xd61f0000; } // BR, BLR, RET
  private static boolean supervisor(int i) { return (i & 0xffe0001f) == 0xd4000001; }
  private static boolean hint(int i) {
    return (i & 0xfffff01f) == 0xd503201f || (i & 0xfffff09f) == 0xd503309f || (i & 0xfffff0ff) == 0xd503305f;
  }
  // Rare system instructions run in the interpreter, with everything stored, and leave the method.
  private static boolean system(int i) {
    return (i >>> 25 & 14) == 10 && !jump(i) && !call(i) && !conditional(i) && !indirect(i) && !supervisor(i)
        && !hint(i) && (i & ~31) != 0xd53bd040 || (i >>> 25 & 15) < 4;
  }

  private static long target(long pc, int i) {
    if (jump(i) || call(i)) return pc + (i << 6 >> 4);
    if ((i & 0xff000010) == 0x54000000 || (i & 0x7e000000) == 0x34000000) return pc + (i << 8 >> 13 << 2);
    return pc + (i << 13 >> 18 << 2); // TBZ, TBNZ
  }

  /** See through a PLT entry whose GOT slot is read-only by now. */
  private long resolve(long target) {
    try {
      long pc = target;
      int i = mem.fetch(pc);
      if (i == 0xd503245f) i = mem.fetch(pc += 4); // BTI C
      if ((i & 0x9f00001f) != 0x90000010) return target;
      long page = (pc & -4096) + (((long) (i << 8 >> 13) << 2 | i >>> 29 & 3) << 12);
      int ldr = mem.fetch(pc + 4);
      if ((ldr & 0xffc003ff) != 0xf9400211 || mem.fetch(pc + 12) != 0xd61f0220) return target;
      long slot = page + (ldr >>> 10 & 4095) * 8L;
      return mem.readOnly(slot) ? mem.read(slot, 8) : target;
    } catch (IllegalArgumentException outside) { return target; }
  }

  private boolean trap(long target) {
    return target >>> 24 == 0x70 && !blocks.jumps.contains(target);
  }

  private boolean add(int[] stack, int n, long target, int flags) {
    long index = target - base >> 2;
    if (index < 0 || index >= WINDOW || !mem.fixedCode(target)) return false;
    state[(int) index] |= LEADER | flags;
    stack[n] = (int) index;
    return true;
  }

  private void discover() {
    state = new byte[WINDOW];
    code = new int[WINDOW];
    int[] stack = new int[4 * limit + 16];
    int n = 0, total = 0;
    if (add(stack, n, start, ENTRY)) n++;
    first = WINDOW;
    last = -1;
    while (n > 0) {
      int at = stack[--n];
      while (at < WINDOW && (state[at] & SEEN) == 0 && total < limit) {
        long pc = base + 4L * at;
        if ((pc & 4095) == 0 && !mem.fixedCode(pc)) break;
        int i = code[at] = mem.fetch(pc);
        state[at] |= SEEN;
        first = Math.min(first, at);
        last = Math.max(last, at);
        total++;
        long next = pc + 4;
        if (jump(i)) {
          if (blocks.warm(target(pc, i)) && add(stack, n, target(pc, i), 0)) n++;
          break;
        }
        if (indirect(i)) {
          if ((i & 0xfffffc1f) == 0xd63f0000 && blocks.warm(next) && add(stack, n, next, AFTER)) n++;
          break;
        }
        if (call(i) && !trap(resolve(target(pc, i))) || system(i)) {
          if (blocks.warm(next) && add(stack, n, next, call(i) ? AFTER : ENTRY)) n++;
          break;
        }
        if (conditional(i)) {
          long to = target(pc, i);
          if (blocks.warm(to) && add(stack, n, to, to <= pc ? ENTRY : 0)) n++;
          if (!blocks.warm(next)) break;
          add(stack, n, next, 0);
        }
        at++;
      }
    }
    // A jump back whose target was already seen is a loop too. Its head must be able to resume.
    for (int at = first; at <= last; at++) {
      if ((state[at] & SEEN) == 0) continue;
      long pc = base + 4L * at;
      if (!jump(code[at]) && !conditional(code[at])) continue;
      long index = target(pc, code[at]) - base >> 2;
      if (index >= 0 && index <= at && (state[(int) index] & SEEN) != 0) state[(int) index] |= LEADER | ENTRY;
    }
  }

  private boolean ends(int at) {
    int i = code[at];
    if (jump(i) || conditional(i) || indirect(i) || system(i)) return true;
    return call(i) && !trap(resolve(target(base + 4L * at, i)));
  }

  private int block(long index) {
    return index >= first && index <= last && (state[(int) index] & (SEEN | LEADER)) == (SEEN | LEADER) ? blockOf[(int) index] : -1;
  }

  private void divide() {
    leaders = new int[last - first + 1];
    blockOf = new int[WINDOW];
    end = new int[last - first + 1];
    count = 0;
    for (int at = first; at <= last; at++) {
      if ((state[at] & SEEN) == 0) continue;
      if (at == first || (state[at - 1] & SEEN) == 0 || ends(at - 1)) state[at] |= LEADER;
      if ((state[at] & LEADER) != 0) leaders[count++] = at;
      blockOf[at] = count - 1;
      end[count - 1] = at;
    }
    entryIndex = new int[count];
    entryCount = 0;
    for (int b = 0; b < count; b++) entryIndex[b] = (state[leaders[b]] & ENTRY) != 0 ? entryCount++ : -1;
    // The first entry is where translation was asked for.
    int asked = blockOf[(int) (start - base >> 2)];
    for (int b = 0; b < count; b++) if (entryIndex[b] == 0) entryIndex[b] = entryIndex[asked];
    entryIndex[asked] = 0;
  }

  /** The blocks control can go to inside the method, or -1. */
  private int taken(int b) {
    int i = code[end[b]];
    return jump(i) || conditional(i) ? block(target(base + 4L * end[b], i) - base >> 2) : -1;
  }

  private int following(int b) {
    int i = code[end[b]];
    return ends(end[b]) && !conditional(i) ? -1 : block(end[b] + 1);
  }

  // -- Registers

  private void useX(int bit) { if ((defX >>> bit & 1) == 0) useX |= 1L << bit; }
  private void defX(int bit) { defX |= 1L << bit; dirtyX |= 1L << bit; }

  private void rx(int n) {
    if (n == 31) { a.push(0L); return; }
    useX(n);
    a.local(LLOAD, xLocal[n]);
  }
  private void rsp(int n) { useX(n); a.local(LLOAD, xLocal[n]); }
  private void rw(int n) { rx(n); if (n != 31) mask32(); }
  private void ri(int n) { rx(n); a.op(L2I); }
  private void r(int n, boolean wide) { if (wide) rx(n); else rw(n); }
  private void wx(int n) {
    if (n == 31) { a.op(POP2); return; }
    defX(n);
    a.local(LSTORE, xLocal[n]);
  }
  private void wsp(int n) { defX(n); a.local(LSTORE, xLocal[n]); }
  private void mask32() { a.push(0xffffffffL); a.op(LAND); }
  private void wide32() { a.op(I2L); mask32(); }

  private void rv(int n) { if ((defV >>> n & 1) == 0) useV |= 1L << n; a.local(LLOAD, vLocal[n]); }
  private void rh(int n) { if ((defV >>> n + 32 & 1) == 0) useV |= 1L << n + 32; a.local(LLOAD, hLocal[n]); }
  private void wv(int n) { defV |= 1L << n; dirtyV |= 1L << n; a.local(LSTORE, vLocal[n]); }
  private void wh(int n) { defV |= 1L << n + 32; dirtyV |= 1L << n + 32; a.local(LSTORE, hLocal[n]); }
  private void whZero(int n) { a.push(0L); wh(n); }
  private void setV(int n) { wv(n); whZero(n); }

  private int temp(int n) { return temps + 2 * n; }
  private void op(String name, String type) { a.call(OPS, name, type); }

  // -- Flags

  private void setFlags(int k) {
    a.push(k);
    a.local(ISTORE, L_KIND);
    kind = k;
    defX |= FLAGS;
    dirtyX |= FLAGS;
  }

  /** The operands are on the stack. */
  private void compareFlags(int k) {
    a.local(LSTORE, L_FB);
    a.local(LSTORE, L_FA);
    setFlags(k);
  }

  private void needFlags() { if ((defX & FLAGS) == 0) useX |= FLAGS; }

  private void fa() { a.local(LLOAD, L_FA); }
  private void fb() { a.local(LLOAD, L_FB); }
  private void signed32() { a.op(L2I); a.op(I2L); }

  /** Push an int and return the IFxx that branches if the condition holds. */
  private int condition(int c) {
    needFlags();
    if (c >= 14) { a.push(0); return IFEQ; }
    boolean negated = (c & 1) != 0;
    switch (kind) {
      case ArmOps.SUB32, ArmOps.SUB64 -> {
        boolean narrow = kind == ArmOps.SUB32;
        if (c >>> 1 == 3) break;
        switch (c >>> 1) {
          case 0 -> { fa(); fb(); a.op(LCMP); return negated ? IFNE : IFEQ; }
          case 2 -> {
            fa(); fb(); a.op(LSUB);
            if (narrow) signed32();
            a.push(0L);
            a.op(LCMP);
            return negated ? IFGE : IFLT;
          }
          case 1, 4 -> {
            fa();
            if (!narrow) { a.push(Long.MIN_VALUE); a.op(LADD); }
            fb();
            if (!narrow) { a.push(Long.MIN_VALUE); a.op(LADD); }
            a.op(LCMP);
            return c == 2 ? IFGE : c == 3 ? IFLT : c == 8 ? IFGT : IFLE;
          }
          default -> {
            fa();
            if (narrow) signed32();
            fb();
            if (narrow) signed32();
            a.op(LCMP);
            return c == 10 ? IFGE : c == 11 ? IFLT : c == 12 ? IFGT : IFLE;
          }
        }
      }
      case ArmOps.ADC32, ArmOps.ADC64 -> {
        if (c >>> 1 > 2) break;
        if (c >>> 1 == 1) { fb(); a.push(1L); a.op(LAND); } else fa();
        if (c >>> 1 == 2 && kind == ArmOps.ADC32) signed32();
        a.push(0L);
        a.op(LCMP);
        return switch (c) { case 0, 3 -> IFEQ; case 1, 2 -> IFNE; case 4 -> IFLT; default -> IFGE; };
      }
      case ArmOps.ADD32, ArmOps.ADD64 -> {
        if (c >>> 1 == 1) { // a carry
          fa(); fb(); a.op(LADD);
          if (kind == ArmOps.ADD32) { a.push(32); a.op(LUSHR); a.push(0L); a.op(LCMP); return c == 2 ? IFNE : IFEQ; }
          a.push(Long.MIN_VALUE); a.op(LADD);
          fa();
          a.push(Long.MIN_VALUE); a.op(LADD);
          a.op(LCMP);
          return c == 2 ? IFLT : IFGE;
        }
        if (c >>> 1 != 0 && c >>> 1 != 2) break;
        fa(); fb(); a.op(LADD);
        if (kind == ArmOps.ADD32) signed32();
        a.push(0L);
        a.op(LCMP);
        return c == 0 ? IFEQ : c == 1 ? IFNE : c == 4 ? IFLT : IFGE;
      }
      case ArmOps.LOGIC32, ArmOps.LOGIC64 -> {
        if (c == 2 || c == 6 || c == 8) { a.push(1); return IFEQ; }
        if (c == 3 || c == 7 || c == 9) { a.push(0); return IFEQ; }
        fa();
        if (kind == ArmOps.LOGIC32) signed32();
        a.push(0L);
        a.op(LCMP);
        return switch (c) {
          case 0 -> IFEQ;
          case 1 -> IFNE;
          case 4, 11 -> IFLT;
          case 5, 10 -> IFGE;
          case 12 -> IFGT;
          default -> IFLE;
        };
      }
      case ArmOps.FCMP32, ArmOps.FCMP64 -> {
        if (c >>> 1 == 3) break;
        String type = kind == ArmOps.FCMP32 ? "f" : "d";
        boolean swap = c >>> 1 >= 5;
        if (swap) { fb(); fa(); } else { fa(); fb(); }
        op(type + switch (c >>> 1) { case 0 -> "eq"; case 1, 2, 6 -> "lt"; default -> "le"; }, "(JJ)Z");
        // CS, HI and the odd half of the others hold for an unordered comparison too.
        return switch (c) { case 1, 2, 5, 8, 11, 13 -> IFEQ; default -> IFNE; };
      }
      case ArmOps.RAW -> {
        fa();
        a.op(L2I);
        if (c >>> 1 < 4) {
          a.push(switch (c >>> 1) { case 0 -> 4; case 1 -> 2; case 2 -> 8; default -> 1; });
          a.op(IAND);
          return negated ? IFEQ : IFNE;
        }
        a.local(ISTORE, temp(3));
        a.push(c);
        a.local(ILOAD, temp(3));
        op("raw", "(II)Z");
        return IFNE;
      }
      default -> {}
    }
    a.push(c);
    a.local(ILOAD, L_KIND);
    fa();
    fb();
    op("cond", "(IIJJ)Z");
    return IFNE;
  }

  private void truth(int c) {
    int branch = condition(c);
    op(switch (branch) {
      case IFEQ -> "eq";
      case IFNE -> "ne";
      case IFLT -> "lt";
      case IFGE -> "ge";
      case IFGT -> "gt";
      default -> "le";
    }, "(I)Z");
  }

  // -- Leaving the method

  /** Store what may have changed. The set is empty at every point where the arrays are up to date. */
  private void store(long xs, long vs) {
    for (int n = 0; n < 32; n++) {
      if ((xs >>> n & 1) != 0) {
        slot(L_X, n);
        a.local(LLOAD, xLocal[n]);
        a.virtual(UNSAFE, "putLong", "(Ljava/lang/Object;JJ)V");
      }
    }
    for (int n = 0; n < 64; n++) {
      if ((vs >>> n & 1) != 0) {
        slot(n < 32 ? L_V : L_HI, n & 31);
        a.local(LLOAD, n < 32 ? vLocal[n] : hLocal[n - 32]);
        a.virtual(UNSAFE, "putLong", "(Ljava/lang/Object;JJ)V");
      }
    }
    if ((xs & FLAGS) != 0) {
      a.local(ALOAD, L_CPU);
      a.local(ILOAD, L_KIND);
      a.field(PUTFIELD, CPU, "kind", "I");
      a.local(ALOAD, L_CPU);
      fa();
      a.field(PUTFIELD, CPU, "fa", "J");
      a.local(ALOAD, L_CPU);
      fb();
      a.field(PUTFIELD, CPU, "fb", "J");
    }
  }

  /** The next guest address is in L_PC. */
  private void leave() {
    if (recording) return;
    java.util.List<Long> key = java.util.List.of(dirtyX, dirtyV);
    Integer label = exits.get(key);
    if (label == null) exits.put(key, label = a.label());
    a.jump(GOTO, label);
  }

  private void leave(long pc) {
    a.push(pc);
    a.local(LSTORE, L_PC);
    leave();
  }

  private void count() {
    a.local(ALOAD, L_CPU);
    a.op(ArmAsm.DUP);
    a.field(GETFIELD, CPU, "instructions", "J");
    a.local(ILOAD, L_N);
    a.op(I2L);
    a.op(LADD);
    a.field(PUTFIELD, CPU, "instructions", "J");
  }

  private void flush() {
    store(dirtyX, dirtyV);
    dirtyX = dirtyV = 0;
    if (recording) flushed = true;
  }

  /** A register in its array, without a check of the constant index. No method of ours in between: it would be a real call
   * in what C1 makes first, and those calls were a tenth of an app's start. */
  private void slot(int array, int n) {
    a.field(GETSTATIC, RAW, "U", "L" + UNSAFE + ";");
    a.local(ALOAD, array);
    a.push(ArmRaw.slot(n));
  }

  private void loadX(int n) {
    slot(L_X, n);
    a.virtual(UNSAFE, "getLong", "(Ljava/lang/Object;J)J");
    a.local(LSTORE, xLocal[n]);
  }

  private void loadV(int n) { // 32 and up are high halves
    slot(n < 32 ? L_V : L_HI, n & 31);
    a.virtual(UNSAFE, "getLong", "(Ljava/lang/Object;J)J");
    a.local(LSTORE, n < 32 ? vLocal[n] : hLocal[n - 32]);
  }

  /** Call the runtime. Everything is stored first, and what a C function may return in is read back. */
  private void service(long address) {
    flush();
    a.local(ALOAD, L_CPU);
    a.push(address);
    a.virtual(CPU, "trap", "(J)V");
    for (int n = 0; n < 2; n++) { defX |= 1L << n; loadX(n); }
    for (int n = 0; n < 4; n++) { defV |= 0x100000001L << n; loadV(n); loadV(n + 32); }
  }

  /** Let the interpreter run one instruction on the arrays. */
  private void interpret(int i) {
    int n = rn(i);
    boolean group = (i >>> 25 & 7) == 7;
    int sp = (i >>> 25 & 5) == 4 && n == 31 ? 31 : -1; // a load or store's base
    long xs = 0, vs = 0;
    int[] fields = {rd(i), n, ra(i), rm(i)};
    for (int f : fields) if (f != 31) xs |= 1L << f;
    if (sp == 31) xs |= 1L << 31;
    long outV = 0;
    if (group || (i & 1 << 26) != 0) {
      for (int f : fields) vs |= 0x100000001L << f;
      if (!group || (i & 0xbf208c00) == 0x0e000000) { // LD1-4, ST1-4 and TBL name up to four in a row
        int from = group ? n : rd(i);
        for (int k = 1; k < 4; k++) vs |= 0x100000001L << (from + k & 31);
      }
      outV = 0x100000001L << rd(i);
      if (!group) for (int k = 1; k < 4; k++) outV |= 0x100000001L << (rd(i) + k & 31);
    }
    for (int k = 0; k < 32; k++) if ((xs >>> k & 1) != 0) useX(k);
    useV |= vs & ~defV;
    store(xs, vs);
    a.local(ALOAD, L_CPU);
    a.push(i);
    a.virtual(CPU, "interpret", "(I)V");
    for (int k = 0; k < 32; k++) if ((xs >>> k & 1) != 0) { loadX(k); defX(k); }
    for (int k = 0; k < 64; k++) if ((outV >>> k & 1) != 0) loadV(k);
    defV |= outV;
    dirtyV |= outV;
  }

  // -- Generation

  private void entryLoads(int b) {
    long xs = upX[b], vs = upV[b];
    for (int n = 0; n < 32; n++) if ((xs >>> n & 1) != 0) loadX(n);
    for (int n = 0; n < 64; n++) if ((vs >>> n & 1) != 0) loadV(n);
    if ((xs & FLAGS) != 0) {
      a.local(ALOAD, L_CPU);
      a.field(GETFIELD, CPU, "kind", "I");
      a.local(ISTORE, L_KIND);
      a.local(ALOAD, L_CPU);
      a.field(GETFIELD, CPU, "fa", "J");
      a.local(LSTORE, L_FA);
      a.local(ALOAD, L_CPU);
      a.field(GETFIELD, CPU, "fb", "J");
      a.local(LSTORE, L_FB);
    }
  }

  private void body(int b) {
    int from = leaders[b], to = end[b];
    a.iinc(L_N, to - from + 1);
    if (entryIndex[b] >= 0 && loops[b]) {
      // Let ArmCpu.run look around now and then, and let the JVM switch a hot loop to newer code.
      int go = a.label();
      a.local(ILOAD, L_N);
      a.push(FUEL);
      a.jump(IF_ICMPLT, go);
      leave(base + 4L * from);
      a.bind(go);
    }
    plan(from, to);
    for (int at = from; at <= to; at++) {
      long pc = base + 4L * at;
      int i = code[at];
      Span span = spanOf[at - from];
      here = 0;
      if (span != null && span.local > 0) {
        if (span.first == at) lookUp(span, rn(i));
        here = span.local;
        within = lowOf[at - from] - span.low;
      }
      if (at == to && ends(at)) terminator(b, i, pc);
      else if (call(i)) {
        a.push(pc + 4);
        wx(30);
        service(resolve(target(pc, i)));
      } else instruction(i, pc);
    }
    if (!ends(to)) go(following(b), base + 4L * (to + 1), b + 1);
  }

  /**
   * Accesses in one block through the same register, at offsets that are known: a stack frame, the fields of an
   * object. Their page is looked up once, for all of them. If it is not one plain page, each takes the slow path.
   */
  private static final class Span {
    final boolean load;
    final int first;
    final long shift; // from the register at the first access to the origin of the offsets
    long low = Long.MAX_VALUE, high = Long.MIN_VALUE;
    int last, accesses, local;
    Span(boolean load, int first, long shift) { this.load = load; this.first = first; this.shift = shift; }
  }

  private Span[] spanOf = new Span[0]; // by instruction of the block
  private long[] lowOf = new long[0];  // where an access begins, in the offsets of its span
  private int here;                    // the local that holds the page of the current instruction, or 0
  private long within;                 // how far from the start of its span it begins
  private int from() { return L_FROM + 2 * (here - L_SPAN); }

  private void lookUp(Span s, int register) {
    a.local(ALOAD, s.load ? L_RD : L_WR);
    rsp(register);
    if (s.low + s.shift != 0) { a.push(s.low + s.shift); a.op(LADD); }
    a.op(DUP2);
    a.local(LSTORE, L_FROM + 2 * (s.local - L_SPAN));
    a.push((int) (s.high - s.low));
    a.call(MEM, "span", "([[BJI)[B");
    a.local(ASTORE, s.local);
  }

  private void plan(int from, int to) {
    spanOf = new Span[to - from + 1];
    lowOf = new long[to - from + 1];
    Span[] open = new Span[64]; // by register, loads and stores apart
    long[] moved = new long[32]; // what was added to a register since the origin
    java.util.List<Span> all = new java.util.ArrayList<>();
    for (int at = from; at <= to; at++) {
      int i = code[at], d = rd(i), n = rn(i), sz = i >>> 30;
      boolean vector = (i & 1 << 26) != 0, load = (i & 1 << 22) != 0;
      long gone = 0; // registers with another value after this
      switch (i >>> 25 & 15) {
        case 8, 9 -> {
          boolean sum = (i & 0x1f800000) == 0x11000000, flags = (i & 1 << 29) != 0;
          if (sum && !flags && d == n) {
            long by = (long) (i >>> 10 & 4095) << ((i & 1 << 22) != 0 ? 12 : 0);
            moved[n] += (i & 1 << 30) != 0 ? -by : by;
          } else if (d != 31 || sum && !flags || (i & 0x1f800000) == 0x12000000 && (i >>> 29 & 3) != 3) gone = 1L << d;
        }
        case 5, 13 -> { if (d != 31 || (i & 0x3f200000) == 0x0b200000) gone = 1L << d; }
        case 7, 15 -> { if (d != 31) gone = 1L << d; }
        case 4, 6, 12, 14 -> {
          boolean pair = (i & 0x3a000000) == 0x28000000;
          boolean single = (i & 0x3a000000) == 0x38000000 && ((i & 1 << 24) != 0 || (i & 1 << 21) == 0);
          int size, mode = 0;
          long offset;
          if (pair) {
            if (sz == 3 || !vector && sz == 1 && !load) { gone = -1; break; }
            size = vector ? 4 << sz : sz == 2 ? 8 : 4;
            mode = i >>> 23 & 3;
            offset = (long) (i << 10 >> 25) * size;
          } else if (single) {
            int op = i >>> 22 & 3;
            if (!vector && op >= 2 && (sz == 3 || op == 3 && sz == 2)) { if (op != 2) gone = -1; break; } // op 2: PRFM
            if (vector && op >= 2 && sz != 0) { gone = -1; break; }
            int scale = vector && op >= 2 ? 4 : sz;
            size = 1 << scale;
            load = op != 0 && !(vector && op == 2);
            if ((i & 1 << 24) != 0) offset = (long) (i >>> 10 & 4095) << scale;
            else { mode = i >>> 10 & 3; offset = i << 11 >> 23; }
          } else {
            boolean literal = (i & 0x3b000000) == 0x18000000, indexed = (i & 0x3f200c00) == 0x38200800;
            gone = literal || indexed || (i & 0x3b200c00) == 0x38200800 ? vector || d == 31 || !literal && (i >>> 22 & 3) == 0 ? 0 : 1L << d : -1;
            break;
          }
          boolean back = (mode & 1) != 0;
          if (mode == 3) moved[n] += offset;
          long low = moved[n] + (back ? 0 : offset), high = low + (pair ? 2 * size : size) - 1;
          int key = n + (load ? 32 : 0);
          Span s = open[key];
          if (s == null || Math.max(high, s.high) - Math.min(low, s.low) > 4096) {
            all.add(s = open[key] = new Span(load, at, mode == 3 ? offset - moved[n] : -moved[n]));
          }
          s.low = Math.min(low, s.low);
          s.high = Math.max(high, s.high);
          s.last = at;
          s.accesses += (pair ? 2 : 1) * (size == 16 ? 2 : 1);
          spanOf[at - from] = s;
          lowOf[at - from] = low;
          if (mode == 1) moved[n] += offset;
          if (load && !vector) {
            if (d != 31) gone = 1L << d;
            if (pair && ra(i) != 31) gone |= 1L << ra(i);
          }
        }
        default -> gone = -1;
      }
      if (gone != 0) for (int r = 0; r < 32; r++) if ((gone >>> r & 1) != 0) {
        open[r] = open[r + 32] = null;
        moved[r] = 0;
      }
    }
    int[] busy = new int[SPANS];
    Arrays.fill(busy, -1);
    for (Span s : all) {
      if (s.accesses < 2) continue;
      for (int k = 0; k < SPANS && s.local == 0; k++) if (busy[k] < s.first) { busy[k] = s.last; s.local = L_SPAN + k; }
    }
  }

  private void go(int block, long pc, int next) {
    if (block < 0) leave(pc);
    else if (block != next) a.jump(GOTO, labels[block]);
  }

  private void terminator(int b, int i, long pc) {
    long to = target(pc, i);
    if (jump(i)) go(taken(b), to, b + 1);
    else if (conditional(i)) {
      int branch;
      if ((i & 0xff000010) == 0x54000000) branch = condition(i & 15);
      else if ((i & 0x7e000000) == 0x34000000) {
        r(rd(i), i < 0);
        a.push(0L);
        a.op(LCMP);
        branch = (i & 1 << 24) != 0 ? IFNE : IFEQ;
      } else {
        rx(rd(i));
        a.push(1L << (i >>> 26 & 32 | i >>> 19 & 31));
        a.op(LAND);
        a.push(0L);
        a.op(LCMP);
        branch = (i & 1 << 24) != 0 ? IFNE : IFEQ;
      }
      int other = taken(b);
      if (other >= 0) {
        a.jump(branch, labels[other]);
        go(following(b), pc + 4, b + 1);
      } else {
        int stay = a.label();
        a.jump((branch - IFEQ ^ 1) + IFEQ, stay);
        leave(to);
        a.bind(stay);
        go(following(b), pc + 4, b + 1);
      }
    } else if (call(i)) {
      a.push(pc + 4);
      wx(30);
      store(dirtyX, dirtyV);
      long target = resolve(to);
      ArmBlocks.Entry callee = recording ? null : blocks.link(target);
      a.local(ALOAD, L_CPU);
      if (callee != null) {
        a.local(ALOAD, 0);
        a.field(GETFIELD, CODE, "links", "[L" + ENTRY_CLASS + ";");
        int link = links.indexOf(callee);
        if (link < 0) { link = links.size(); links.add(callee); }
        a.push(link);
        a.op(AALOAD);
      }
      a.push(target);
      a.push(pc + 4);
      a.virtual(CPU, "call", callee == null ? "(JJ)J" : "(L" + ENTRY_CLASS + ";JJ)J");
      returned(end[b] + 1, pc + 4);
    } else if (indirect(i)) {
      rx(rn(i));
      a.local(LSTORE, L_PC);
      if ((i & 0xfffffc1f) != 0xd63f0000) {
        leave();
        return;
      }
      a.push(pc + 4);
      wx(30);
      store(dirtyX, dirtyV);
      a.local(ALOAD, L_CPU);
      a.local(LLOAD, L_PC);
      a.push(pc + 4);
      a.virtual(CPU, "call", "(JJ)J");
      returned(end[b] + 1, pc + 4);
    } else {
      flush();
      a.local(ALOAD, L_CPU);
      a.push(i);
      a.push(pc);
      a.virtual(CPU, "system", "(IJ)V");
      leave(pc + 4);
    }
  }

  /** A call came back, to the address on the stack. */
  private void returned(int at, long pc) {
    a.local(LSTORE, L_PC);
    if (recording) return; // what was stored counts as needed in this block
    dirtyX = dirtyV = 0;
    int next = block(at);
    if (next >= 0) {
      int elsewhere = a.label();
      a.local(LLOAD, L_PC);
      a.push(pc);
      a.op(LCMP);
      a.jump(IFNE, elsewhere);
      entryLoads(next);
      a.jump(GOTO, labels[next]);
      a.bind(elsewhere);
    }
    leave();
  }

  private boolean[] loops;

  private byte[] attempt() {
    discover();
    if (last < 0) return null;
    divide();
    loops = new boolean[count];
    for (int b = 0; b < count; b++) {
      int to = taken(b);
      if (to >= 0 && to <= b) loops[to] = true;
    }
    // First pass.
    recording = true;
    a = new ArmAsm();
    Arrays.fill(xLocal, 100);
    Arrays.fill(vLocal, 100);
    Arrays.fill(hLocal, 100);
    temps = 100;
    labels = new int[count];
    for (int b = 0; b < count; b++) labels[b] = a.label();
    exposedX = new long[count]; writtenX = new long[count];
    exposedV = new long[count]; writtenV = new long[count];
    flushes = new boolean[count];
    int[] kindOut = new int[count];
    // The dirty sets at the end of a block that calls out hold only what changed after the call.
    long[] lateX = new long[count], lateV = new long[count];
    long allX = 0, allV = 0;
    for (int b = 0; b < count; b++) {
      useX = defX = useV = defV = dirtyX = dirtyV = 0;
      flushed = false;
      kind = -1;
      body(b);
      exposedX[b] = useX; writtenX[b] = defX;
      exposedV[b] = useV; writtenV[b] = defV;
      lateX[b] = dirtyX; lateV[b] = dirtyV;
      flushes[b] = flushed;
      kindOut[b] = (defX & FLAGS) != 0 ? kind : -2; // -2: unchanged
      allX |= useX | defX;
      allV |= useV | defV;
    }
    // What may have changed since the last store, forwards.
    dirtyInX = new long[count]; dirtyInV = new long[count];
    dirtyOutX = new long[count]; dirtyOutV = new long[count];
    kindIn = new int[count];
    Arrays.fill(kindIn, -3); // -3: not reached yet
    for (int b = 0; b < count; b++) if (entryIndex[b] >= 0 || after(b)) kindIn[b] = -1;
    for (boolean again = true; again;) {
      again = false;
      for (int b = 0; b < count; b++) {
        dirtyOutX[b] = lateX[b] | (flushes[b] ? 0 : dirtyInX[b]);
        dirtyOutV[b] = lateV[b] | (flushes[b] ? 0 : dirtyInV[b]);
        int k = kindOut[b] == -2 ? kindIn[b] : kindOut[b];
        for (int s : new int[]{taken(b), following(b)}) {
          if (s < 0) continue;
          long x = dirtyInX[s] | dirtyOutX[b], v = dirtyInV[s] | dirtyOutV[b];
          int merged = kindIn[s] == -3 ? k : k == -3 || k == kindIn[s] ? kindIn[s] : -1;
          if (x != dirtyInX[s] || v != dirtyInV[s] || merged != kindIn[s]) again = true;
          dirtyInX[s] = x;
          dirtyInV[s] = v;
          kindIn[s] = merged;
        }
      }
    }
    // What is still needed, backwards. Storing a register on the way out needs it.
    upX = new long[count]; upV = new long[count];
    for (boolean again = true; again;) {
      again = false;
      for (int b = count - 1; b >= 0; b--) {
        int t = taken(b), f = following(b);
        long x = 0, v = 0;
        boolean leaves = t < 0 || f < 0 || loops[b];
        if (leaves) { x = dirtyOutX[b]; v = dirtyOutV[b]; }
        if (t >= 0) { x |= upX[t]; v |= upV[t]; }
        if (f >= 0) { x |= upX[f]; v |= upV[f]; }
        x = exposedX[b] | x & ~writtenX[b];
        v = exposedV[b] | v & ~writtenV[b];
        if (flushes[b] || loops[b]) { x |= dirtyInX[b]; v |= dirtyInV[b]; }
        if (x != upX[b] || v != upV[b]) again = true;
        upX[b] = x;
        upV[b] = v;
      }
    }
    // The handler of a fault stores every register that the method may write, so all are loaded at first.
    if (precise) for (int b = 0; b < count; b++) if (entryIndex[b] >= 0 || after(b)) { upX[b] |= allX; upV[b] |= allV; }
    // Second pass.
    recording = false;
    a = new ArmAsm();
    int next = L_REGS, live = 0;
    for (int n = 0; n < 32; n++) if ((allX >>> n & 1) != 0) { xLocal[n] = next; next += 2; }
    for (int n = 0; n < 32; n++) {
      if ((allV >>> n & 1) != 0) { vLocal[n] = next; next += 2; }
      if ((allV >>> n + 32 & 1) != 0) { hLocal[n] = next; next += 2; }
    }
    temps = next;
    live = (next - L_REGS) / 2;
    exits.clear();
    links.clear();
    for (int b = 0; b < count; b++) labels[b] = a.label();
    int begin = a.label();
    a.local(ILOAD, L_ENTRY);
    a.jump(IFGE, begin);
    a.push(0L);
    a.op(LRETURN); // see ArmBlocks.start
    a.early(begin);
    for (Object[] f : new Object[][]{{"x", "[J", L_X}, {"v", "[J", L_V}, {"hi", "[J", L_HI}, {"mem", "L" + MEM + ";", L_MEM}}) {
      a.local(ALOAD, L_CPU);
      a.field(GETFIELD, CPU, (String) f[0], (String) f[1]);
      a.local(ASTORE, (int) f[2]);
    }
    a.local(ALOAD, L_MEM);
    a.field(GETFIELD, MEM, "rd", "[[B");
    a.local(ASTORE, L_RD);
    a.local(ALOAD, L_MEM);
    a.field(GETFIELD, MEM, "wr", "[[B");
    a.local(ASTORE, L_WR);
    a.push(0);
    a.local(ISTORE, L_N);
    a.push(0);
    a.local(ISTORE, L_KIND);
    for (int l = L_PC; l < L_SPAN; l += 2) { a.push(0L); a.local(LSTORE, l); }
    for (int l = L_SPAN; l < L_FROM; l++) { a.op(ACONST_NULL); a.local(ASTORE, l); }
    for (int l = L_FROM; l < next; l += 2) { a.push(0L); a.local(LSTORE, l); }
    a.guard();
    int[] stubs = new int[entryCount];
    if (entryCount > 1) {
      for (int e = 0; e < entryCount; e++) stubs[e] = a.label();
      a.local(ILOAD, L_ENTRY);
      a.table(stubs);
    }
    for (int e = 0; e < entryCount; e++) {
      int b = 0;
      while (entryIndex[b] != e) b++;
      if (entryCount > 1) a.bind(stubs[e]);
      entryLoads(b);
      if (precise) {
        a.local(ALOAD, L_CPU);
        a.field(GETFIELD, CPU, "depth", "I");
        a.local(ISTORE, L_ENTRY); // for the handler
      }
      a.jump(GOTO, labels[b]);
    }
    for (int b = 0; b < count; b++) {
      a.bind(labels[b]);
      dirtyX = dirtyInX[b];
      dirtyV = dirtyInV[b];
      kind = kindIn[b];
      body(b);
      if (a.size > BYTES) return null;
    }
    for (var exit : exits.entrySet()) {
      a.bind(exit.getValue());
      store(exit.getKey().get(0), exit.getKey().get(1));
      count();
      a.local(LLOAD, L_PC);
      a.op(LRETURN);
    }
    if (precise) {
      a.handler(MEM + "$Fault");
      a.local(ALOAD, L_CPU);
      a.op(SWAP);
      a.field(PUTFIELD, CPU, "fault", "L" + MEM + "$Fault;");
      int inner = a.label(); // a fault in a function that this one called: the registers are that one's
      a.local(ALOAD, L_CPU);
      a.field(GETFIELD, CPU, "depth", "I");
      a.local(ILOAD, L_ENTRY);
      a.jump(IF_ICMPNE, inner);
      store(allX, allV);
      count();
      a.local(ALOAD, L_CPU);
      a.local(LLOAD, L_PC);
      a.virtual(CPU, "faulted", "(J)V");
      a.bind(inner);
      a.local(ALOAD, L_CPU);
      a.field(GETFIELD, CPU, "fault", "L" + MEM + "$Fault;");
      a.op(ATHROW);
    }
    if (a.size > BYTES && limit > 1) return null;
    String[] types = new String[14 + 2 * SPANS + live];
    int t = 0;
    types[t++] = SELF;
    types[t++] = CPU;
    types[t++] = "I";
    types[t++] = types[t++] = types[t++] = "[J";
    types[t++] = types[t++] = "[[B";
    types[t++] = MEM;
    types[t++] = types[t++] = "I";
    types[t++] = types[t++] = types[t++] = "J";
    for (int n = 0; n < SPANS; n++) types[t++] = "[B";
    while (t < types.length) types[t++] = "J";
    return a.finish(SELF, CODE, "run", "(L" + CPU + ";I)J", types);
  }
  // -- Instructions

  private void instruction(int i, long pc) {
    switch (i >>> 25 & 15) {
      case 8, 9 -> immediate(i, pc);
      case 5, 13 -> register(i);
      case 4, 6, 12, 14 -> {
        if (precise) { a.push(pc); a.local(LSTORE, L_PC); }
        memory(i, pc);
      }
      case 7, 15 -> { if (!floating(i) && !vector(i)) interpret(i); }
      default -> { // hints, barriers, TLS and SVC. The rest ends the method.
        if ((i & ~31) == 0xd53bd040) {
          a.local(ALOAD, L_CPU);
          a.field(GETFIELD, CPU, "tls", "J");
          wx(rd(i));
        } else if (supervisor(i)) service(ArmRuntime.SVC);
        else if ((i & 0xfffff09f) == 0xd503309f) a.call(RAW, "fence", "()V");
        else if ((i & 0xfffff0ff) == 0xd503305f) {
          a.local(ALOAD, L_CPU);
          a.virtual(CPU, "clearExclusive", "()V");
        }
      }
    }
  }

  /** ADD or SUB with the second operand made by {@code operand}, which leaves a long. */
  private void sum(int i, boolean sp, Runnable operand) {
    boolean wide = i < 0, subtract = (i & 1 << 30) != 0, flags = (i & 1 << 29) != 0;
    int d = rd(i), n = rn(i);
    if (sp && n == 31) { rsp(31); if (flags && !wide) mask32(); }
    else if (flags) r(n, wide);
    else rx(n);
    operand.run();
    if (flags) {
      if (!wide) mask32();
      compareFlags(subtract ? wide ? ArmOps.SUB64 : ArmOps.SUB32 : wide ? ArmOps.ADD64 : ArmOps.ADD32);
      if (d == 31) return;
      fa();
      fb();
    }
    a.op(subtract ? LSUB : LADD);
    if (!wide) mask32();
    if (sp && !flags) wsp(d); else wx(d);
  }

  private void logical(int i, boolean sp, Runnable operand) {
    int op = i >>> 29 & 3, d = rd(i);
    boolean wide = i < 0;
    if (op == 1 && rn(i) == 31) operand.run(); // MOV
    else {
      rx(rn(i));
      operand.run();
      a.op(op == 1 ? LOR : op == 2 ? LXOR : LAND);
    }
    if (!wide) mask32();
    if (op == 3) {
      a.push(0L);
      compareFlags(wide ? ArmOps.LOGIC64 : ArmOps.LOGIC32);
      if (d == 31) return;
      fa();
      wx(d);
    } else if (sp) wsp(d);
    else wx(d);
  }

  private void immediate(int i, long pc) {
    int d = rd(i), bits = i < 0 ? 64 : 32, op = i >>> 29 & 3, n = i >>> 22 & 1;
    int r = i >>> 16 & 63, s = i >>> 10 & 63;
    boolean wide = i < 0;
    switch (i >>> 23 & 7) {
      case 0, 1 -> {
        long delta = (long) (i << 8 >> 13) << 2 | op;
        a.push(wide ? (pc & ~4095L) + (delta << 12) : pc + delta);
        wx(d);
      }
      case 2 -> {
        long value = (long) (i >>> 10 & 4095) << 12 * n;
        sum(i, true, () -> a.push(value));
      }
      case 4 -> {
        long value = ArmCpu.bitmask(n, r, s, bits);
        if (value == 0) { interpret(i); return; }
        logical(i, true, () -> a.push(value));
      }
      case 5 -> {
        int shift = (i >>> 21 & 3) * 16;
        if (shift >= bits || op == 1) { interpret(i); return; }
        long value = (long) (i >>> 5 & 65535) << shift, mask = ArmCpu.mask(bits);
        if (op == 3) {
          rx(d);
          a.push(~(65535L << shift) & mask);
          a.op(LAND);
          a.push(value);
          a.op(LOR);
        } else a.push((op == 0 ? ~value : value) & mask);
        wx(d);
      }
      case 6 -> {
        if (op == 3 || n != i >>> 31 || r >= bits || s >= bits) { interpret(i); return; }
        int m = rn(i);
        if (op == 0) { // SBFM
          rx(m);
          if (63 - s != 0) { a.push(63 - s); a.op(LSHL); }
          int right = s >= r ? 63 - s + r : 63 - s;
          if (right != 0) { a.push(right); a.op(LSHR); }
          if (s < r) { a.push(bits - r); a.op(LSHL); }
          if (!wide) mask32();
        } else {
          int length = s >= r ? s - r + 1 : s + 1, left = s >= r ? 0 : bits - r;
          rx(m);
          if (s >= r && r != 0) { a.push(r); a.op(LUSHR); }
          if (!(s >= r && s == 63)) { a.push(ArmCpu.mask(length)); a.op(LAND); }
          if (left != 0) { a.push(left); a.op(LSHL); }
          if (op == 1) { // BFM
            rx(d);
            a.push(~(ArmCpu.mask(length) << left) & ArmCpu.mask(bits));
            a.op(LAND);
            a.op(LOR);
          }
        }
        wx(d);
      }
      case 7 -> {
        if (n != i >>> 31 || s >= bits || op != 0 || (i & 1 << 21) != 0) { interpret(i); return; }
        r(rm(i), wide);
        if (s != 0) {
          a.push(s);
          a.op(LUSHR);
          rx(rn(i));
          a.push(bits - s);
          a.op(LSHL);
          a.op(LOR);
        }
        if (!wide) mask32();
        wx(d);
      }
      default -> interpret(i);
    }
  }

  private void extended(int m, int type) {
    switch (type) {
      case 0 -> { rx(m); a.push(255L); a.op(LAND); }
      case 1 -> { rx(m); a.push(65535L); a.op(LAND); }
      case 2 -> rw(m);
      case 4 -> { ri(m); a.op(I2B); a.op(I2L); }
      case 5 -> { ri(m); a.op(I2S); a.op(I2L); }
      case 6 -> { ri(m); a.op(I2L); }
      default -> rx(m);
    }
  }

  private void register(int i) {
    int d = rd(i), n = rn(i), m = rm(i), bits = i < 0 ? 64 : 32, amount = i >>> 10 & 63;
    boolean wide = i < 0, negate = (i & 1 << 30) != 0;
    if ((i & 0x10000000) == 0) {
      boolean sum = (i & 1 << 24) != 0, extra = (i & 1 << 21) != 0;
      int type = i >>> 22 & 3;
      if (sum && extra) {
        if (type != 0 || (amount & 7) > 4) { interpret(i); return; }
        sum(i, true, () -> {
          extended(m, amount >>> 3);
          if ((amount & 7) != 0) { a.push(amount & 7); a.op(LSHL); }
        });
        return;
      }
      if (amount >= bits || sum && type == 3) { interpret(i); return; }
      Runnable operand = () -> {
        if (amount == 0 && type != 2 || type == 0) rx(m);
        else if (type == 2) { if (wide) rx(m); else { ri(m); a.op(I2L); } }
        else r(m, wide);
        if (amount != 0) {
          if (type == 3) {
            a.push(amount);
            if (wide) a.call("java/lang/Long", "rotateRight", "(JI)J");
            else { a.op(I2L); op("rorw", "(JJ)J"); }
          } else {
            a.push(amount);
            a.op(type == 0 ? LSHL : type == 1 ? LUSHR : LSHR);
          }
        }
        if (!sum && extra) { a.push(-1L); a.op(LXOR); }
      };
      if (sum) sum(i, false, operand); else logical(i, false, operand);
      return;
    }
    if ((i & 0x1fe0fc00) == 0x1a000000) { // ADC, SBC
      Runnable second = () -> {
        rx(m);
        if (negate) { a.push(-1L); a.op(LXOR); }
        if (!wide) mask32();
      };
      truth(2);
      a.local(ISTORE, temp(3));
      r(n, wide);
      second.run();
      a.op(LADD);
      a.local(ILOAD, temp(3));
      a.op(I2L);
      a.op(LADD);
      if (!wide) mask32();
      a.local(LSTORE, temp(0));
      if ((i & 1 << 29) != 0) {
        a.local(LLOAD, temp(0));
        r(n, wide);
        second.run();
        a.local(LLOAD, temp(0));
        a.push(bits);
        op("carry", "(JJJI)J");
        compareFlags(wide ? ArmOps.ADC64 : ArmOps.ADC32);
      }
      a.local(LLOAD, temp(0));
      wx(d);
    } else if ((i & 0x3fe00410) == 0x3a400000) { // CCMP, CCMN
      truth(i >>> 12 & 15);
      r(n, wide);
      if ((i & 2048) != 0) a.push((long) m); else r(m, wide);
      a.push(bits);
      op(negate ? "sub" : "add", "(JJI)I");
      a.push(i & 15);
      op("pick", "(ZII)J");
      a.push(0L);
      compareFlags(ArmOps.RAW);
    } else if ((i & 0x3fe00800) == 0x1a800000) {
      int c = i >>> 12 & 15;
      boolean increment = (amount & 1) != 0;
      if (n == 31 && m == 31 && c < 14 && (increment || negate)) { // CSET, CSETM
        truth(c ^ 1);
        a.op(I2L);
        if (negate) { // xzr or ~xzr (CSINV), or -xzr, which is zero (CSNEG)
          a.op(LNEG);
          if (increment) { a.op(POP2); a.push(0L); }
        }
        if (!wide) mask32();
        wx(d);
        return;
      }
      truth(c);
      rx(n);
      rx(m);
      if (negate) { a.push(-1L); a.op(LXOR); }
      if (increment) { a.push(1L); a.op(LADD); }
      op("sel", "(ZJJ)J");
      if (!wide) mask32();
      wx(d);
    } else if ((i & 0x7f000000) == 0x1b000000) {
      boolean sub = (i & 32768) != 0;
      int kind = i >>> 21 & 7;
      if (kind == 2 || kind == 6) {
        if (!wide || sub || ra(i) != 31) { interpret(i); return; }
        rx(n);
        rx(m);
        op(kind == 2 ? "smulh" : "umulh", "(JJ)J");
      } else {
        if (kind != 0 && (kind != 1 && kind != 5 || !wide)) { interpret(i); return; }
        if (ra(i) != 31) rx(ra(i));
        if (kind == 0) { rx(n); rx(m); }
        else if (kind == 5) { rw(n); rw(m); }
        else { ri(n); a.op(I2L); ri(m); a.op(I2L); }
        a.op(LMUL);
        if (ra(i) != 31) a.op(sub ? LSUB : LADD);
        else if (sub) a.op(LNEG);
        if (!wide) mask32();
      }
      wx(d);
    } else if ((i & 0x7fe00000) == 0x1ac00000) {
      switch (amount) {
        case 2 -> { r(n, wide); r(m, wide); op("udiv", "(JJ)J"); }
        case 3 -> { rx(n); rx(m); op(wide ? "sdiv" : "sdivw", "(JJ)J"); }
        case 8 -> {
          rx(n); ri(m);
          if (!wide) { a.push(31); a.op(IAND); }
          a.op(LSHL);
          if (!wide) mask32();
        }
        case 9 -> {
          r(n, wide); ri(m);
          if (!wide) { a.push(31); a.op(IAND); }
          a.op(LUSHR);
        }
        case 10 -> {
          if (wide) { rx(n); ri(m); a.op(LSHR); }
          else { ri(n); ri(m); a.op(ISHR); wide32(); }
        }
        case 11 -> {
          rx(n);
          if (wide) { ri(m); a.call("java/lang/Long", "rotateRight", "(JI)J"); }
          else { rx(m); op("rorw", "(JJ)J"); }
        }
        case 16, 17, 18, 19, 20, 21, 22, 23 -> {
          rx(n);
          rx(m);
          a.push(1 << (amount & 3));
          a.push(amount >>> 2 & 1);
          op("crc", "(JJIZ)J");
        }
        default -> { interpret(i); return; }
      }
      wx(d);
    } else if ((i & 0x7fff0000) == 0x5ac00000) {
      r(n, wide);
      switch (amount) {
        case 0 -> {
          a.call("java/lang/Long", "reverse", "(J)J");
          if (!wide) { a.push(32); a.op(LUSHR); }
        }
        case 1 -> op("rev16", "(J)J");
        case 2 -> { // REV32, and REV of a W register
          a.call("java/lang/Long", "reverseBytes", "(J)J");
          a.push(32);
          if (wide) a.call("java/lang/Long", "rotateRight", "(JI)J"); else a.op(LUSHR);
        }
        case 3 -> a.call("java/lang/Long", "reverseBytes", "(J)J");
        case 4 -> {
          a.call("java/lang/Long", "numberOfLeadingZeros", "(J)I");
          if (!wide) { a.push(32); a.op(ISUB); }
          a.op(I2L);
        }
        case 5 -> { a.push(bits); op("cls", "(JI)J"); }
        default -> { a.op(POP2); interpret(i); return; }
      }
      wx(d);
    } else interpret(i);
  }

  private void address(Runnable value) {
    if (here != 0) return;
    value.run();
    a.local(LSTORE, temp(0));
  }

  private void table(boolean load) {
    a.local(ALOAD, L_MEM);
    a.local(ALOAD, here != 0 ? here : load ? L_RD : L_WR);
  }

  /** The address: where the span starts and how far from there, or the sum. */
  private void place(int offset) {
    if (here != 0) {
      a.local(LLOAD, from());
      a.push(within + offset);
    } else pushAddress(offset);
  }

  private void pushAddress(int offset) {
    a.local(LLOAD, temp(0));
    if (offset != 0) { a.push((long) offset); a.op(LADD); }
  }

  private void read(int size, int offset) {
    table(true);
    place(offset);
    a.call(MEM, "r" + size, "(L" + MEM + ";" + (here != 0 ? "[BJ" : "[[B") + "J)J");
  }

  private void write(int size, int offset, Runnable value) {
    table(false);
    place(offset);
    value.run();
    a.call(MEM, "w" + size, "(L" + MEM + ";" + (here != 0 ? "[BJ" : "[[B") + "JJ)V");
  }

  /** The register that an access with writeback moves. */
  private void moveBase(int n, int by) {
    rsp(n);
    a.push((long) by);
    a.op(LADD);
    wsp(n);
  }

  private void transfer(int d, int offset, int size, boolean vector, boolean load, int signBits) {
    if (vector) {
      if (load) {
        read(Math.min(8, size), offset);
        if (size == 16) {
          read(8, offset + 8);
          wh(d);
          wv(d);
        } else setV(d);
      } else {
        write(Math.min(8, size), offset, () -> rv(d));
        if (size == 16) write(8, offset + 8, () -> rh(d));
      }
    } else if (load) {
      read(size, offset);
      if (signBits != 0) {
        a.op(L2I);
        if (size == 1) a.op(I2B); else if (size == 2) a.op(I2S);
        a.op(I2L);
        if (signBits == 32) mask32();
      }
      wx(d);
    } else write(size, offset, () -> rx(d));
  }

  private void memory(int i, long pc) {
    int d = rd(i), n = rn(i), sz = i >>> 30, op = i >>> 22 & 3;
    boolean vector = (i & 1 << 26) != 0;
    if ((i & 0x3b000000) == 0x18000000) {
      if (sz == 3) { if (vector) interpret(i); return; }
      long at = pc + (i << 8 >> 13 << 2);
      boolean sign = !vector && sz == 2;
      address(() -> a.push(at));
      transfer(d, 0, sign ? 4 : 4 << sz, vector, true, sign ? 64 : 0);
    } else if ((i & 0x3a000000) == 0x28000000) {
      int mode = i >>> 23 & 3;
      boolean load = (op & 1) != 0, sign = !vector && sz == 1;
      if (sz == 3 || sign && !load) { interpret(i); return; }
      int size = vector ? 4 << sz : sz == 2 ? 8 : 4;
      int delta = (i << 10 >> 25) * size;
      address(() -> {
        rsp(n);
        if (mode != 1 && delta != 0) { a.push((long) delta); a.op(LADD); }
      });
      transfer(d, 0, size, vector, load, sign ? 64 : 0);
      transfer(ra(i), size, size, vector, load, sign ? 64 : 0);
      if ((mode & 1) != 0) moveBase(n, delta);
    } else if ((i & 0x3f000000) == 0x08000000) exclusive(i, n, 1 << sz);
    else if ((i & 0x3f200c00) == 0x38200000) interpret(i);
    else if ((i & 0x3a000000) == 0x38000000) {
      boolean sign = !vector && op >= 2;
      if (sign && sz == 3 && op == 2) return; // PRFM
      if (sign && (sz == 3 || op == 3 && sz == 2) || vector && op >= 2 && sz != 0) { interpret(i); return; }
      int scale = vector && op >= 2 ? 4 : sz, mode, offset;
      if ((i & 1 << 24) != 0) {
        mode = 0;
        offset = (i >>> 10 & 4095) << scale;
      } else if ((i & 1 << 21) != 0) {
        int type = i >>> 13 & 7;
        if ((i & 3072) != 2048 || (type & 2) == 0) { interpret(i); return; }
        mode = 0;
        offset = 0;
        address(() -> {
          rsp(n);
          extended(rm(i), type);
          if ((i & 4096) != 0 && scale != 0) { a.push(scale); a.op(LSHL); }
          a.op(LADD);
        });
      } else {
        mode = i >>> 10 & 3;
        offset = i << 11 >> 23;
      }
      if ((i & 1 << 24) != 0 || (i & 1 << 21) == 0) {
        address(() -> {
          rsp(n);
          if (mode != 1 && offset != 0) { a.push((long) offset); a.op(LADD); }
        });
      }
      transfer(d, 0, 1 << scale, vector, sign || (op & 1) != 0, sign ? op == 2 ? 64 : 32 : 0);
      if ((mode & 1) != 0) moveBase(n, offset);
    } else if (!structure(i)) interpret(i);
  }

  private void rtemp(int k) { a.local(LLOAD, temp(k)); }
  private void wtemp(int k) { a.local(LSTORE, temp(k)); }

  /** Loads and stores of whole vector registers, of one lane, and of interleaved bytes. */
  private boolean structure(int i) {
    int d = rd(i), n = rn(i), m = rm(i), size = i >>> 10 & 3, width = 8 << size;
    boolean full = (i & 0x40000000) != 0, load = (i & 0x400000) != 0, post = (i & 0x800000) != 0;
    if (!post && m != 0) return false;
    int bytes;
    if ((i & 0xbf000000) == 0x0c000000) {
      if ((i & 1 << 21) != 0) return false;
      int op = i >>> 12 & 15, registers = switch (op) { case 0, 2 -> 4; case 6 -> 3; case 8, 10 -> 2; case 7 -> 1; default -> 0; };
      boolean mixed = op == 0 || op == 8;
      if (registers == 0 || mixed && (size == 3 && !full || op == 0 && size != 0)) return false;
      int one = full ? 16 : 8;
      bytes = registers * one;
      address(() -> rsp(n));
      if (!mixed) for (int k = 0; k < registers; k++) transfer(d + k & 31, k * one, one, true, load, 0);
      else if (load) {
        for (int k = 0; k < bytes / 8; k++) { read(8, 8 * k); wtemp(1 + k); }
        for (int k = 0; k < registers; k++) {
          int lane = k;
          halves(d + k & 31, full, high -> {
            int from = 1 + (high ? registers : 0);
            for (int j = 0; j < registers; j++) rtemp(from + j);
            if (op == 0) { a.push(8 * lane); op("every4th", "(JJJJI)J"); }
            else { a.push(width); a.push(lane); op("unzip", "(JJII)J"); }
          });
        }
      } else for (int k = 0; k < bytes / 8; k++) {
        int part = k % registers;
        boolean high = k >= registers;
        write(8, 8 * k, () -> {
          for (int j = 0; j < registers; j++) half(d + j & 31, high);
          if (op == 0) { a.push(16 * part); op("weave4", "(JJJJI)J"); }
          else { a.push(width); a.push(part); op("zip", "(JJII)J"); }
        });
      }
    } else if ((i & 0xbf20f000) == 0x0d00c000 && load) { // LD1R
      bytes = 1 << size;
      address(() -> rsp(n));
      read(bytes, 0);
      spread(width);
      if (full) { a.op(DUP2); wh(d); wv(d); } else setV(d);
    } else if ((i & 0xbf202000) == 0x0d000000) { // one lane
      int scale = i >>> 14 & 3, index = (full ? 8 : 0) | i >>> 10 & 7;
      if (scale == 3 || scale == 1 && (index & 1) != 0 || scale == 2 && (index & 2) != 0) return false;
      if (scale == 2 && (index & 1) != 0) {
        if ((index & 4) != 0) return false;
        scale = 3;
      }
      int element = 1 << scale, at = index >>> scale;
      bytes = element;
      address(() -> rsp(n));
      if (load) insert(d, at, 8 * element, () -> read(element, 0));
      else write(element, 0, () -> lane(d, at, 8 * element));
    } else return false;
    if (post) {
      pushAddress(m == 31 ? bytes : 0);
      if (m != 31) { rx(m); a.op(LADD); }
      wsp(n);
    }
    return true;
  }

  private void exclusive(int i, int n, int size) {
    boolean ordered = (i & 1 << 23) != 0, load = (i & 1 << 22) != 0, pair = (i & 1 << 21) != 0;
    if (!ordered || pair || (i & 0x001f7c00) != 0x001f7c00) { interpret(i); return; }
    a.local(ALOAD, L_MEM); // LDAR, STLR
    rsp(n);
    a.push(size);
    if (load) {
      a.virtual(MEM, "acquire", "(JI)J");
      wx(rd(i));
    } else {
      rx(rd(i));
      a.virtual(MEM, "release", "(JIJ)V");
    }
  }

  // -- Floating point

  private void fp(int n, boolean wide) {
    rv(n);
    if (wide) a.call("java/lang/Double", "longBitsToDouble", "(J)D");
    else { a.op(L2I); a.call("java/lang/Float", "intBitsToFloat", "(I)F"); }
  }

  private void setFp(int d, boolean wide) {
    if (wide) a.call("java/lang/Double", "doubleToRawLongBits", "(D)J");
    else { a.call("java/lang/Float", "floatToRawIntBits", "(F)I"); wide32(); }
    setV(d);
  }

  private void math(String name, boolean wide) { a.call("java/lang/Math", name, wide ? "(DD)D" : "(FF)F"); }

  private void unary(boolean wide, Runnable op) {
    if (!wide) a.op(F2D);
    op.run();
    if (!wide) a.op(D2F);
  }

  private void rounding(int mode) {
    switch (mode) {
      case 0 -> a.call("java/lang/Math", "rint", "(D)D");
      case 1 -> a.call("java/lang/Math", "ceil", "(D)D");
      case 2 -> a.call("java/lang/Math", "floor", "(D)D");
      case 3 -> op("toward", "(D)D");
      default -> op("away", "(D)D");
    }
  }

  private void toInteger(int d, boolean wide, boolean unsigned) { // from a double
    if (unsigned) op(wide ? "d2ul" : "d2uw", "(D)J");
    else { a.op(wide ? D2L : D2I); if (!wide) wide32(); }
    wx(d);
  }

  private void fromInteger(int n, boolean wideInt, boolean unsigned, boolean wide) {
    if (unsigned && wideInt) { rx(n); op(wide ? "ul2d" : "ul2f", wide ? "(J)D" : "(J)F"); return; }
    if (unsigned) rw(n); else if (wideInt) rx(n); else { ri(n); a.op(I2L); }
    a.op(wide ? L2D : L2F);
  }

  /** Scalar floating point. False leaves the instruction to the interpreter. */
  private boolean floating(int i) {
    if ((i & 0x5e000000) != 0x1e000000 || (i & 0x20800000) != 0) return false;
    boolean wide = (i & 0x400000) != 0, wideInt = i < 0;
    int d = rd(i), n = rn(i), m = rm(i);
    if ((i & 0x1000000) != 0) { // FMADD and its three relatives
      boolean negate = (i & 0x200000) != 0, minus = (i & 0x8000) != 0;
      fp(n, wide);
      if (negate != minus) a.op(wide ? DNEG : FNEG);
      fp(m, wide);
      fp(ra(i), wide);
      if (negate) a.op(wide ? DNEG : FNEG);
      a.call("java/lang/Math", "fma", wide ? "(DDD)D" : "(FFF)F");
      setFp(d, wide);
    } else if ((i & 0x200000) == 0) {
      int fraction = 64 - (i >>> 10 & 63);
      if (fraction > (wideInt ? 64 : 32)) return false;
      boolean unsigned = (m & 1) != 0;
      if (m == 2 || m == 3) {
        fromInteger(n, wideInt, unsigned, wide);
        if (wide) { a.push(Double.doubleToRawLongBits(Math.scalb(1.0, -fraction))); a.call("java/lang/Double", "longBitsToDouble", "(J)D"); a.op(DMUL); }
        else { a.push(Float.floatToRawIntBits(Math.scalb(1f, -fraction))); a.call("java/lang/Float", "intBitsToFloat", "(I)F"); a.op(FMUL); }
        setFp(d, wide);
      } else if (m == 24 || m == 25) {
        fp(n, wide);
        if (!wide) a.op(F2D);
        a.push(Double.doubleToRawLongBits(Math.scalb(1.0, fraction)));
        a.call("java/lang/Double", "longBitsToDouble", "(J)D");
        a.op(DMUL);
        toInteger(d, wideInt, unsigned);
      } else return false;
    } else if ((i & 0x201fe0) == 0x201000) {
      a.push(ArmSimd.immediateBits(i >>> 13 & 255, wide));
      setV(d);
    } else if ((i & 0x20fc07) == 0x202000) { // FCMP, FCMPE
      fpBits(n, wide);
      if ((i & 8) == 0) fpBits(m, wide); else a.push(0L);
      compareFlags(wide ? ArmOps.FCMP64 : ArmOps.FCMP32);
    } else if ((i & 0x200c00) == 0x200400) { // FCCMP
      truth(i >>> 12 & 15);
      fp(n, wide);
      if (!wide) a.op(F2D);
      fp(m, wide);
      if (!wide) a.op(F2D);
      op("compare", "(DD)I");
      a.push(i & 15);
      op("pick", "(ZII)J");
      a.push(0L);
      compareFlags(ArmOps.RAW);
    } else if ((i & 0x200c00) == 0x200c00) {
      truth(i >>> 12 & 15);
      rv(n);
      rv(m);
      op("sel", "(ZJJ)J");
      if (!wide) mask32();
      setV(d);
    } else if ((i & 0x200c00) == 0x200800) {
      int op = i >>> 12 & 15;
      if (op > 8) return false;
      fp(n, wide);
      if (op == 6 || op == 7) if (!wide) a.op(F2D);
      fp(m, wide);
      switch (op) {
        case 0 -> a.op(wide ? DMUL : FMUL);
        case 1 -> a.op(wide ? DDIV : FDIV);
        case 2 -> a.op(wide ? DADD : FADD);
        case 3 -> a.op(wide ? DSUB : FSUB);
        case 4 -> math("max", wide);
        case 5 -> math("min", wide);
        case 8 -> { a.op(wide ? DMUL : FMUL); a.op(wide ? DNEG : FNEG); }
        default -> {
          if (!wide) a.op(F2D);
          op(op == 6 ? "maxnm" : "minnm", "(DD)D");
          if (!wide) a.op(D2F);
        }
      }
      setFp(d, wide);
    } else if ((i & 0x207c00) == 0x204000) {
      int op = i >>> 15 & 63;
      switch (op) {
        case 0, 1, 2 -> {
          rv(n);
          if (!wide) mask32();
          long sign = wide ? Long.MIN_VALUE : 1L << 31;
          if (op == 1) { a.push(~sign); a.op(LAND); }
          if (op == 2) { a.push(sign); a.op(LXOR); }
          setV(d);
        }
        case 3 -> { fp(n, wide); unary(wide, () -> a.call("java/lang/Math", "sqrt", "(D)D")); setFp(d, wide); }
        case 4 -> { if (!wide) return false; fp(n, true); a.op(D2F); setFp(d, false); }
        case 5 -> { if (wide) return false; fp(n, false); a.op(F2D); setFp(d, true); }
        case 14, 15 -> { // FRINTX, FRINTI take their mode from the running CPU.
          a.local(ALOAD, L_CPU);
          fp(n, wide);
          unary(wide, () -> { a.push(op == 14 ? 1 : 0); a.virtual(CPU, "round", "(DZ)D"); });
          setFp(d, wide);
        }
        case 8, 9, 10, 11, 12 -> {
          fp(n, wide);
          unary(wide, () -> rounding(op - 8));
          setFp(d, wide);
        }
        default -> { return false; }
      }
    } else if ((i & 0x20fc00) == 0x200000) {
      boolean unsigned = (m & 1) != 0;
      switch (m) {
        case 2, 3 -> { fromInteger(n, wideInt, unsigned, wide); setFp(d, wide); }
        case 6 -> { rv(n); if (!wideInt) mask32(); wx(d); }
        case 7 -> { r(n, wideInt); setV(d); }
        case 0, 1, 4, 5, 8, 9, 16, 17, 24, 25 -> {
          fp(n, wide);
          if (!wide) a.op(F2D);
          switch (m >>> 1) {
            case 0 -> rounding(0);
            case 2 -> rounding(4);
            case 4 -> rounding(1);
            case 8 -> rounding(2);
            default -> {}
          }
          toInteger(d, wideInt, unsigned);
        }
        default -> { return false; }
      }
    } else return false;
    return true;
  }

  private void fpBits(int n, boolean wide) { rv(n); if (!wide) mask32(); }

  // -- Advanced SIMD, one 64-bit half at a time. False leaves the instruction to the interpreter.

  private void half(int n, boolean high) { if (high) rh(n); else rv(n); }

  private interface Half { void run(boolean high); }

  /** Work out both halves before writing either: the destination may be a source. */
  private void halves(int d, boolean full, Half value) {
    value.run(false);
    if (full) {
      value.run(true);
      wh(d);
      wv(d);
    } else setV(d);
  }

  private void lane(int n, int index, int bits) { // zero extended
    int at = index * bits;
    half(n, at >= 64);
    if ((at & 63) != 0) { a.push(at & 63); a.op(LUSHR); }
    if (bits < 64 && (at & 63) + bits < 64) { a.push(ArmCpu.mask(bits)); a.op(LAND); }
  }

  private void insert(int d, int index, int bits, Runnable value) {
    int at = index * bits;
    if (bits == 64) value.run();
    else {
      long mask = ArmCpu.mask(bits);
      half(d, at >= 64);
      a.push(~(mask << (at & 63)));
      a.op(LAND);
      value.run();
      a.push(mask);
      a.op(LAND);
      if ((at & 63) != 0) { a.push(at & 63); a.op(LSHL); }
      a.op(LOR);
    }
    if (at >= 64) wh(d); else wv(d);
  }

  private void spread(int bits) { // a lane to all lanes of 64 bits
    if (bits == 64) return;
    a.push(ArmCpu.mask(bits));
    a.op(LAND);
    a.push(ArmSimd.replicate(1, bits));
    a.op(LMUL);
  }

  private boolean vector(int i) {
    int d = rd(i), n = rn(i), m = rm(i), size = i >>> 22 & 3, bits = 8 << size;
    boolean full = (i & 0x40000000) != 0;
    if ((i & 0x9ff80c00) == 0x0f000400) { // MOVI, MVNI, FMOV, ORR and BIC with an immediate
      int mode = i >>> 12 & 15;
      long value = ArmSimd.modified(i);
      if (mode < 12 && (mode & 1) != 0) {
        halves(d, full, high -> {
          half(d, high);
          a.push(value);
          a.op((i & 0x20000000) != 0 ? LAND : LOR);
        });
      } else halves(d, full, high -> a.push(value));
      return true;
    }
    if ((i & 0xbfe08400) == 0x2e000000) { // EXT
      int offset = (i >>> 11 & 15) * 8;
      if (!full && offset >= 64) return false;
      int[] regs = full ? new int[]{n, n + 32, m, m + 32} : new int[]{n, m};
      halves(d, full, high -> {
        int k = (high ? 1 : 0) + offset / 64, shift = offset & 63;
        half(regs[k] & 31, regs[k] >= 32);
        if (shift == 0) return;
        a.push(shift);
        a.op(LUSHR);
        half(regs[k + 1] & 31, regs[k + 1] >= 32);
        a.push(64 - shift);
        a.op(LSHL);
        a.op(LOR);
      });
      return true;
    }
    if ((i & 0x8fe08400) == 0x0e000400) { // DUP, INS, SMOV, UMOV
      int imm = m, shift = Integer.numberOfTrailingZeros(imm);
      if (shift > 3) return false;
      int width = 8 << shift, index = imm >>> shift + 1, op = i >>> 11 & 15;
      if ((i & 1 << 29) != 0) {
        lane(n, op >>> shift, width);
        a.local(LSTORE, temp(1));
        insert(d, index, width, () -> a.local(LLOAD, temp(1)));
      } else if ((i & 1 << 28) != 0) {
        if (op != 0) return false;
        lane(n, index, width);
        setV(d);
      } else switch (op) {
        case 0, 1 -> {
          if (op == 0) lane(n, index, width); else rx(n);
          spread(width);
          if (full) { a.op(DUP2); wh(d); wv(d); } else setV(d);
        }
        case 3 -> insert(d, index, width, () -> rx(n));
        case 5, 7 -> {
          lane(n, index, width);
          if (op == 5 && width < 64) {
            a.op(L2I);
            if (width == 8) a.op(I2B); else if (width == 16) a.op(I2S);
            a.op(I2L);
            if (!full) mask32();
          }
          wx(d);
        }
        default -> { return false; }
      }
      return true;
    }
    if ((i & 0x9ff80400) == 0x0f000400) return false;
    if ((i & 0x9f800400) == 0x0f000400) return shifted(i, d, n, full);
    if ((i & 0x9f200400) == 0x0e200400) return same(i, d, n, m, size, bits, full);
    if ((i & 0xbf3ffc00) == 0x0e212800 && size < 3) { // XTN, XTN2
      Runnable value = () -> {
        if (size == 2) {
          rv(n); mask32();
          rh(n); a.push(32); a.op(LSHL); a.op(LOR);
        } else {
          String name = size == 0 ? "narrow16" : "narrow32";
          rv(n); op(name, "(J)J");
          rh(n); op(name, "(J)J"); a.push(32); a.op(LSHL); a.op(LOR);
        }
      };
      value.run();
      if (full) wh(d); else setV(d);
      return true;
    }
    if ((i & 0xbfbffc00) == 0x0e21d800 || (i & 0xbfbffc00) == 0x2e21d800) { // SCVTF, UCVTF
      boolean wide = size == 1, unsigned = (i & 0x20000000) != 0;
      if (wide && !full) return false;
      halves(d, full, high -> {
        half(n, high);
        if (!wide) op(unsigned ? "ucvtf2" : "scvtf2", "(J)J");
        else {
          if (unsigned) op("ul2d", "(J)D"); else a.op(L2D);
          a.call("java/lang/Double", "doubleToRawLongBits", "(D)J");
        }
      });
      return true;
    }
    if ((i & 0xbffffc00) == 0x0ea1b800) { // FCVTZS .2S, .4S
      halves(d, full, high -> { half(n, high); op("fcvtzs2", "(J)J"); });
      return true;
    }
    // FMLA, FMLS and FMUL by an element, single precision
    if ((i & 0xbfc0f400) == 0x0f809000 || (i & 0xbfc0b400) == 0x0f801000) {
      int index = i >>> 10 & 2 | i >>> 21 & 1;
      lane(m, index, 32);
      op("dup32", "(J)J");
      a.local(LSTORE, temp(1));
      boolean multiply = (i & 0x8000) != 0;
      halves(d, full, high -> {
        if (!multiply) half(d, high);
        half(n, high);
        a.local(LLOAD, temp(1));
        if (multiply) op("fmul2", "(JJ)J"); else op((i & 0x4000) != 0 ? "fmls2" : "fmla2", "(JJJ)J");
      });
      return true;
    }
    if ((i & 0x9f200c00) == 0x0e200000) return different(i, d, n, m, size, bits, full);
    if ((i & 0x9f3e0c00) == 0x0e200800) return each(i, d, n, size, bits, full);
    if ((i & 0x9f3e0c00) == 0x0e300800) { // across the lanes
      int op = i >>> 12 & 31;
      boolean u = (i & 0x20000000) != 0;
      if (size == 3 || size == 2 && !full || op != 10 && op != 26 && (op != 27 || u)) return false;
      rv(n);
      if (full) rh(n); else if (op == 27) a.push(0L); else rv(n);
      a.push(op == 27 ? 0 : (op == 10 ? 1 : 2) + (u ? 2 : 0));
      a.push(bits);
      op("across", "(JJII)J");
      setV(d);
      return true;
    }
    if ((i & 0xbf208c00) == 0x0e000800) return permute(i >>> 12 & 7, d, n, m, size, bits, full);
    if ((i & 0xbfe0fc00) == 0x0e000000) { // TBL of one register
      halves(d, full, high -> { half(m, high); rv(n); rh(n); op("table", "(JJJ)J"); });
      return true;
    }
    return false;
  }

  /** The low or high lanes of a register, twice as wide. */
  private void widened(int value, boolean second, int bits, boolean u) {
    rtemp(value);
    if (second) { a.push(32); a.op(LUSHR); }
    if (bits == 32) { if (u) mask32(); else signed32(); return; }
    op(bits == 8 ? "widen8" : "widen16", "(J)J");
    if (!u) {
      a.push(ArmSimd.replicate(1L << bits - 1, 2 * bits));
      a.op(LXOR);
      a.push(ArmSimd.replicate(1L << bits - 1, 2 * bits));
      a.push(ArmSimd.replicate(1L << 2 * bits - 1, 2 * bits));
      op("sub", "(JJJ)J");
    }
  }

  private void lanes(boolean minus, int bits) {
    if (bits == 64) { a.op(minus ? LSUB : LADD); return; }
    a.push(ArmSimd.replicate(1L << bits - 1, bits));
    op(minus ? "sub" : "add", "(JJJ)J");
  }

  /** Two vectors, with a result or a first operand of lanes twice as wide. */
  private boolean different(int i, int d, int n, int m, int size, int bits, boolean full) {
    int op = i >>> 12 & 15, wide = 2 * bits;
    boolean u = (i & 0x20000000) != 0;
    if (size == 3) return false;
    switch (op) {
      case 4, 6 -> { // ADDHN, SUBHN and their rounding forms
        for (int k = 0; k < 2; k++) {
          half(n, k == 1);
          half(m, k == 1);
          lanes(op == 6, wide);
          if (u) { a.push(ArmSimd.replicate(1L << bits - 1, wide)); lanes(false, wide); }
          a.push(bits);
          a.op(LUSHR);
          if (bits < 32) op(bits == 8 ? "narrow16" : "narrow32", "(J)J");
          if (k == 1) { a.push(32); a.op(LSHL); a.op(LOR); }
        }
        if (full) wh(d); else setV(d);
      }
      case 0, 1, 2, 3, 8, 10, 12 -> { // ADDL, ADDW, SUBL, SUBW, MLAL, MLSL, MULL
        if (op != 1 && op != 3) { half(n, full); wtemp(1); }
        half(m, full);
        wtemp(2);
        for (int k = 0; k < 2; k++) {
          boolean second = k == 1;
          if (op == 8 || op == 10) half(d, second);
          if (op == 1 || op == 3) half(n, second); else if (op < 8) widened(1, second, bits, u);
          if (op < 8) { widened(2, second, bits, u); lanes(op >= 2, wide); continue; }
          rtemp(1);
          if (second) { a.push(32); a.op(LUSHR); }
          rtemp(2);
          if (second) { a.push(32); a.op(LUSHR); }
          op((u ? "umull" : "smull") + bits, "(JJ)J");
          if (op < 12) lanes(op == 10, wide);
        }
        wh(d);
        wv(d);
      }
      default -> { return false; }
    }
    return true;
  }

  /** One vector, lane by lane. */
  private boolean each(int i, int d, int n, int size, int bits, boolean full) {
    int op = i >>> 12 & 31;
    boolean u = (i & 0x20000000) != 0;
    if (size == 3 && !full) return false;
    long h = ArmSimd.replicate(1L << bits - 1, bits);
    switch (op) {
      case 5 -> { // NOT. CNT and RBIT are elsewhere.
        if (!u || size != 0) return false;
        halves(d, full, high -> { half(n, high); a.push(-1L); a.op(LXOR); });
      }
      case 11 -> { // ABS, NEG
        if (size == 3) return false;
        halves(d, full, high -> {
          if (u) { a.push(0L); half(n, high); lanes(true, bits); }
          else { half(n, high); a.push(h); a.push(bits); op("abs", "(JJI)J"); }
        });
      }
      case 8, 9, 10 -> { // compare with zero
        if (op == 10 && u) return false;
        halves(d, full, high -> {
          boolean swap = op == 8 && !u || op == 9 && u; // 0 < x for GT, not 0 < x for LE
          if (swap) a.push(0L);
          half(n, high);
          if (!swap) a.push(0L);
          a.push(h);
          a.push(bits);
          op(op == 9 && !u ? "eq" : "lts", "(JJJI)J");
          if (u) { a.push(-1L); a.op(LXOR); } // GE and LE
        });
      }
      case 15 -> { // FABS, FNEG
        if (size < 2) return false;
        halves(d, full, high -> { half(n, high); a.push(u ? h : ~h); a.op(u ? LXOR : LAND); });
      }
      case 12, 13, 14 -> { // compare with zero, single precision
        if (size != 2 || op == 14 && u) return false;
        halves(d, full, high -> {
          boolean swap = op == 14 || op == 13 && u; // 0 > x for LT, 0 >= x for LE
          if (swap) a.push(0L);
          half(n, high);
          if (!swap) a.push(0L);
          op(op == 13 && !u ? "fcmeq2" : u ? "fcmge2" : "fcmgt2", "(JJ)J");
        });
      }
      case 24, 25, 26, 27, 28 -> { // FRINT* and FCVT* to integers, single precision
        boolean second = size >= 2;
        if ((size & 1) != 0 || op == 24 && u && second || op == 28 && second) return false;
        if (op == 25 && u) return false; // FRINTX, FRINTI use FPCR and FPSR in ArmSimd.
        int mode = switch (op) { // see ArmOps.round
          case 24 -> u ? 4 : second ? 1 : 0;
          case 25 -> second ? 3 : 2;
          case 26 -> second ? 1 : 0;
          case 27 -> second ? 3 : 2;
          default -> 4;
        };
        halves(d, full, high -> {
          half(n, high);
          a.push(mode);
          op(op < 26 ? "frint2" : u ? "fcvtu2" : "fcvts2", "(JI)J");
        });
      }
      case 31 -> { // FSQRT
        if (!u || size != 2) return false;
        halves(d, full, high -> { half(n, high); op("fsqrt2", "(J)J"); });
      }
      case 29 -> { // FRECPE, FRSQRTE. The conversions from integers are elsewhere.
        if (size != 2) return false;
        halves(d, full, high -> { half(n, high); a.push(u ? 1 : 0); op("estimate2", "(JZ)J"); });
      }
      default -> { return false; }
    }
    return true;
  }

  private boolean permute(int op, int d, int n, int m, int size, int bits, boolean full) {
    if (size == 3 && !full) return false;
    int second = op >>> 2 & 1;
    switch (op & 3) {
      case 1 -> { // UZP
        halves(d, full, high -> {
          int from = !full || high ? m : n;
          if (full) { rv(from); rh(from); } else { rv(n); rv(m); }
          if (bits == 64) { if (second == 0) a.op(POP2); else { a.local(LSTORE, temp(1)); a.op(POP2); rtemp(1); } return; }
          a.push(bits);
          a.push(second);
          op("unzip", "(JJII)J");
        });
      }
      case 2 -> { // TRN
        halves(d, full, high -> {
          if (bits == 64) { half(high ? m : n, second == 1); return; }
          half(n, high);
          half(m, high);
          a.push(bits);
          a.push(second);
          op("transpose", "(JJII)J");
        });
      }
      case 3 -> { // ZIP
        halves(d, full, high -> {
          if (bits == 64) { half(high ? m : n, second == 1); return; }
          half(n, full && second == 1);
          half(m, full && second == 1);
          a.push(bits);
          a.push(full ? high ? 1 : 0 : second);
          op("zip", "(JJII)J");
        });
      }
      default -> { return false; }
    }
    return true;
  }

  private boolean shifted(int i, int d, int n, boolean full) {
    int amount = i >>> 16 & 127, bits = Integer.highestOneBit(amount), op = i >>> 11 & 31;
    if (bits < 8) return false;
    if (bits > 64) return false;
    amount = i >>> 16 & 127;
    boolean unsigned = (i & 1 << 29) != 0;
    int left = amount - bits, right = 2 * bits - amount;
    long h = ArmSimd.replicate(1L << bits - 1, bits);
    switch (op) {
      case 0, 2 -> { // SSHR, USHR, SSRA, USRA
        halves(d, full, high -> {
          half(n, high);
          if (bits == 64) {
            if (right == 64) { if (unsigned) { a.op(POP2); a.push(0L); } else { a.push(63); a.op(LSHR); } }
            else { a.push(right); a.op(unsigned ? LUSHR : LSHR); }
          } else {
            int s = unsigned ? right : Math.min(right, bits - 1);
            if (unsigned && right == bits) { a.op(POP2); a.push(0L); }
            else {
              long mask = ArmSimd.replicate(ArmCpu.mask(bits) >>> s, bits);
              if (unsigned) { a.push(s); a.op(LUSHR); a.push(mask); a.op(LAND); }
              else {
                a.push(s);
                a.push(mask);
                a.push(ArmSimd.replicate(1L << bits - 1 - s, bits));
                a.push(h);
                op("sshr", "(JIJJJ)J");
              }
            }
          }
          if (op == 2) {
            half(d, high);
            if (bits == 64) a.op(LADD); else { a.push(h); op("add", "(JJJ)J"); }
          }
        });
        return true;
      }
      case 10 -> {
        if (unsigned) return false; // SLI
        halves(d, full, high -> {
          half(n, high);
          a.push(left);
          a.op(LSHL);
          if (bits < 64) { a.push(ArmSimd.replicate(ArmCpu.mask(bits) << left & ArmCpu.mask(bits), bits)); a.op(LAND); }
        });
        return true;
      }
      case 4, 6 -> { // URSHR, URSRA
        if (!unsigned || bits == 64) return false;
        halves(d, full, high -> {
          half(n, high);
          a.push(right);
          a.push(right == bits ? 0L : ArmSimd.replicate(ArmCpu.mask(bits) >>> right, bits));
          a.push(ArmSimd.replicate(1, bits));
          op("urshr", "(JIJJ)J");
          if (op == 6) { half(d, high); lanes(false, bits); }
        });
        return true;
      }
      case 16, 17 -> { // SHRN, RSHRN
        if (unsigned || bits == 64) return false;
        for (int k = 0; k < 2; k++) {
          half(n, k == 1);
          if (op == 17) { a.push(ArmSimd.replicate(1L << right - 1, 2 * bits)); lanes(false, 2 * bits); }
          a.push(right);
          a.op(LUSHR);
          if (bits == 32) mask32(); else op(bits == 8 ? "narrow16" : "narrow32", "(J)J");
          if (k == 1) { a.push(32); a.op(LSHL); a.op(LOR); }
        }
        if (full) wh(d); else setV(d);
        return true;
      }
      case 20 -> { // USHLL, SSHLL
        if (bits == 64 || !unsigned && bits != 32) return false;
        half(n, full);
        a.local(LSTORE, temp(1));
        for (int k = 0; k < 2; k++) {
          a.local(LLOAD, temp(1));
          if (k == 1) { a.push(32); a.op(unsigned ? LUSHR : LSHR); }
          else if (!unsigned) signed32();
          else if (bits == 32) mask32();
          if (bits < 32) op(bits == 8 ? "widen8" : "widen16", "(J)J");
          if (left != 0) { a.push(left); a.op(LSHL); }
        }
        wh(d);
        wv(d);
        return true;
      }
      default -> { return false; }
    }
  }

  private void pair(int d, int n, int m, boolean full, String name) {
    halves(d, full, high -> { half(n, high); half(m, high); op(name, "(JJ)J"); });
  }

  /** Two vectors of the same shape. */
  private boolean same(int i, int d, int n, int m, int size, int bits, boolean full) {
    int op = i >>> 11 & 31;
    boolean u = (i & 0x20000000) != 0, wideFp = (size & 1) != 0;
    if (op == 3) { // AND, BIC, ORR, ORN, EOR, BSL, BIT, BIF
      if (!u && size == 2 && n == m) { // MOV
        halves(d, full, high -> half(n, high));
        return true;
      }
      halves(d, full, high -> {
        if (u && size != 0) { // d ^ ((d ^ n) & m), and with m and d in other places
          int keep = size == 1 ? m : d, from = n, mask = size == 1 ? d : m;
          half(keep, high);
          half(from, high);
          a.op(LXOR);
          half(mask, high);
          if (size == 3) { a.push(-1L); a.op(LXOR); }
          a.op(LAND);
          half(keep, high);
          a.op(LXOR);
          return;
        }
        half(n, high);
        half(m, high);
        if (!u && (size & 1) != 0) { a.push(-1L); a.op(LXOR); }
        a.op(u ? LXOR : size >= 2 ? LOR : LAND);
      });
      return true;
    }
    if (op >= 24) { // floating point
      boolean second = size >= 2;
      if (wideFp && !full) return false;
      if (op == 25 && !u) { // FMLA, FMLS
        halves(d, full, high -> {
          if (wideFp) {
            half(n, high);
            a.call("java/lang/Double", "longBitsToDouble", "(J)D");
            if (second) a.op(DNEG);
            half(m, high);
            a.call("java/lang/Double", "longBitsToDouble", "(J)D");
            half(d, high);
            a.call("java/lang/Double", "longBitsToDouble", "(J)D");
            a.call("java/lang/Math", "fma", "(DDD)D");
            a.call("java/lang/Double", "doubleToRawLongBits", "(D)J");
          } else {
            half(d, high);
            half(n, high);
            half(m, high);
            op(second ? "fmls2" : "fmla2", "(JJJ)J");
          }
        });
        return true;
      }
      String name = switch (op) {
        case 24 -> u ? null : second ? "fminnm2" : "fmaxnm2";
        case 26 -> u ? second ? "fabd2" : null : second ? "fsub2" : "fadd2";
        case 27 -> u && !second ? "fmul2" : null;
        case 31 -> u ? second ? null : "fdiv2" : second ? "frsqrts2" : "frecps2";
        case 30 -> u ? null : second ? "fmin2" : "fmax2";
        case 28 -> !u ? second ? null : "fcmeq2" : second ? "fcmgt2" : "fcmge2";
        default -> null;
      };
      if (name == null) return false;
      if (!wideFp) { pair(d, n, m, full, name); return true; }
      if (op != 26 && op != 27 && op != 31 || op == 26 && u || op == 31 && !u) return false;
      halves(d, true, high -> {
        half(n, high);
        a.call("java/lang/Double", "longBitsToDouble", "(J)D");
        half(m, high);
        a.call("java/lang/Double", "longBitsToDouble", "(J)D");
        a.op(op == 26 ? second ? DSUB : DADD : op == 27 ? DMUL : DDIV);
        a.call("java/lang/Double", "doubleToRawLongBits", "(D)J");
      });
      return true;
    }
    if (size == 3 && !full) return false;
    long h = ArmSimd.replicate(1L << bits - 1, bits);
    switch (op) {
      case 8 -> { // SSHL, USHL
        if (bits < 32) return false;
        halves(d, full, high -> { half(n, high); half(m, high); op((u ? "ushl" : "sshl") + bits, "(JJ)J"); });
      }
      case 16 -> halves(d, full, high -> {
        half(n, high);
        half(m, high);
        if (bits == 64) a.op(u ? LSUB : LADD); else { a.push(h); op(u ? "sub" : "add", "(JJJ)J"); }
      });
      case 1, 5 -> { // UQADD, UQSUB
        if (!u || size == 3) return false;
        halves(d, full, high -> { half(n, high); half(m, high); a.push(h); a.push(bits); op(op == 1 ? "uqadd" : "uqsub", "(JJJI)J"); });
      }
      case 17, 6, 7 -> { // CMEQ, CMTST, CMGT, CMHI, CMGE, CMHS
        halves(d, full, high -> {
          boolean swap = op == 6; // a > b is b < a, a >= b is not a < b
          half(swap ? m : n, high);
          half(swap ? n : m, high);
          if (op == 17 && !u) { a.op(LAND); a.push(0L); }
          a.push(h);
          a.push(bits);
          op(op == 17 ? "eq" : u ? "ltu" : "lts", "(JJJI)J");
          if (op == 7 || op == 17 && !u) { a.push(-1L); a.op(LXOR); }
        });
      }
      case 12, 13 -> {
        if (size == 3) return false;
        halves(d, full, high -> {
          half(n, high);
          half(m, high);
          a.push(h);
          a.push(bits);
          op((op == 12 ? "max" : "min") + (u ? "u" : "s"), "(JJJI)J");
        });
      }
      case 19 -> {
        if (u || size == 0 || size == 3) return false;
        pair(d, n, m, full, size == 1 ? "mul16" : "mul32");
      }
      case 18 -> { // MLA, MLS
        if (size == 0 || size == 3) return false;
        halves(d, full, high -> {
          half(d, high);
          half(n, high);
          half(m, high);
          op(size == 1 ? "mul16" : "mul32", "(JJ)J");
          a.push(h);
          op(u ? "sub" : "add", "(JJJ)J");
        });
      }
      default -> { return false; }
    }
    return true;
  }
}
