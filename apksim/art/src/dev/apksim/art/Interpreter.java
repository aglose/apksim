package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.lang.reflect.Array;
import java.util.IdentityHashMap;
import java.util.Objects;

/** Executes DEX code_items directly. Offsets within a method are in 16-bit code units. */
final class Interpreter {
  // Registers live in two parallel arrays. p has int-like values and raw float bits (sign-extended) and wide values in
  // their first word, r has references. An int write clears r, so a stale reference is not kept alive. A const 0 can be
  // an int or a null reference until an instruction gives it a type, and reads as either.

  /** Taken branches between looks at the closed flag and at compiled code for a running loop. */
  private static final int POLL = 1024;

  /** Runs one code item with boxed words, for checks of single instructions. */
  static Object run(Vm vm, DexFile dex, int code, Object[] words) {
    int registers = dex.u16(code);
    if (dex.u16(code + 2) != words.length || registers < words.length)
      throw new IllegalArgumentException("bad DEX argument count");
    char[] c = dex.units(code + 16, dex.i32(code + 12), 1);
    long[] p = new long[registers + 1];
    Object[] r = new Object[registers];
    for (int i = 0, at = registers - words.length; i < words.length; i++, at++) {
      if (words[i] instanceof Integer n) p[at] = n;
      else if (words[i] instanceof Long n) p[at] = n;
      else r[at] = words[i];
    }
    for (int pc = 0; pc < c.length - 1; pc += Math.max(1, length(c[pc] & 255)))
      switch (c[pc] & 255) {
        case 0x0e: run(vm, null, vm.links(dex), code, c, p, r); return null;
        case 0x0f: run(vm, null, vm.links(dex), code, c, p, r); return (int) p[0];
        case 0x10: run(vm, null, vm.links(dex), code, c, p, r); return p[0];
        case 0x11: return run(vm, null, vm.links(dex), code, c, p, r);
      }
    throw new IllegalArgumentException("code without a return");
  }

  /** Runs a method whose words are in the last registers. Returns a reference, or leaves a primitive in p[0]. */
  static Object run(Vm vm, DexMethod m, long[] p, Object[] r) { return run(vm.stack.current(), vm, m, p, r); }

  private static Object run(GuestStack.Frames f, Vm vm, DexMethod m, long[] p, Object[] r) {
    try {
      return GuestStack.interpret(f, vm, m, p, r);
    } catch (UnsupportedOperationException e) {
      vm.stack.where(e, m);
      throw e;
    }
  }

  /** A phone refuses a class with a method that can run past its end. Here the method says so once it does. */
  private static RuntimeException outside(DexMethod m, int pc) {
    String why = "execution left the code at " + pc;
    return m == null ? new IllegalArgumentException(why) : new Vm.Thrown(new VerifyError(m + ": " + why));
  }

  /** One frame of this name per interpreted method: GuestStack counts them. */
  static Object interpret(Vm vm, DexMethod m, long[] p, Object[] r) {
    return run(vm, m, m.owner.links, m.code, m.insns(), p, r);
  }

  private static Object run(Vm vm, DexMethod m, DexLinks links, int code, char[] c, long[] p, Object[] r) {
    DexClass caller = m == null ? null : m.owner;
    Held held = null;
    CallCode osr = null;
    int pc = 0, count = 0, poll = POLL, at, previousMark = -1; // A call also counts the move-result it completes.
    try {
      while (osr == null) {
        try {
          while (true) {
            int insn = c[pc], op = insn & 255, aa = insn >>> 8;
            count++;
            switch (op) {
              case 0x00:
                if (aa != 0 || pc == c.length - 1) throw outside(m, pc);
                pc++;
                continue;
              case 0x01: case 0x07: p[aa & 15] = p[aa >>> 4]; r[aa & 15] = r[aa >>> 4]; pc++; continue;
              case 0x04: p[aa & 15] = p[aa >>> 4]; pc++; continue;
              case 0x02: case 0x08: { int b = c[pc + 1]; p[aa] = p[b]; r[aa] = r[b]; pc += 2; continue; }
              case 0x05: p[aa] = p[c[pc + 1]]; pc += 2; continue;
              case 0x03: case 0x06: case 0x09: { int a = c[pc + 1], b = c[pc + 2]; p[a] = p[b]; r[a] = r[b]; pc += 3; continue; }
              case 0x0e: if (m != null && m.freezes) java.lang.invoke.VarHandle.releaseFence(); return null;
              case 0x0f: case 0x10: p[0] = p[aa]; return null;
              case 0x11: return r[aa];
              case 0x12: { int a = aa & 15; p[a] = (byte) aa >> 4; r[a] = null; pc++; continue; }
              case 0x13: p[aa] = (short) c[pc + 1]; r[aa] = null; pc += 2; continue;
              case 0x14: p[aa] = c[pc + 1] | c[pc + 2] << 16; r[aa] = null; pc += 3; continue;
              case 0x15: p[aa] = c[pc + 1] << 16; r[aa] = null; pc += 2; continue;
              case 0x16: p[aa] = (short) c[pc + 1]; pc += 2; continue;
              case 0x17: p[aa] = c[pc + 1] | c[pc + 2] << 16; pc += 3; continue;
              case 0x18: p[aa] = wide(c, pc + 1); pc += 5; continue;
              case 0x19: p[aa] = (long) c[pc + 1] << 48; pc += 2; continue;
              case 0x1a: r[aa] = links.string(c[pc + 1]); p[aa] = 1; pc += 2; continue;
              case 0x1b: r[aa] = links.string(c[pc + 1] | c[pc + 2] << 16); p[aa] = 1; pc += 3; continue;
              case 0x1c: r[aa] = links.type(c[pc + 1]).literal; p[aa] = 1; pc += 2; continue;
              case 0x1d:
                if (held == null) held = new Held();
                held.enter(vm, identity(Objects.requireNonNull(r[aa])));
                pc++;
                continue;
              case 0x1e:
                // monitor-exit throws as if the instruction pointer had already advanced (DEX specification).
                pc++;
                if (held == null) throw new IllegalMonitorStateException();
                held.exit(vm, identity(Objects.requireNonNull(r[aa])));
                continue;
              case 0x1f: {
                Object value = r[aa];
                if (value != null) links.type(c[pc + 1]).cast(value);
                pc += 2;
                continue;
              }
              case 0x20: {
                Object value = r[aa >>> 4];
                int a = aa & 15;
                p[a] = value != null && links.type(c[pc + 1]).accepts(value) ? 1 : 0;
                r[a] = null;
                pc += 2;
                continue;
              }
              case 0x21: { int a = aa & 15; p[a] = length(r[aa >>> 4]); r[a] = null; pc++; continue; }
              case 0x22: r[aa] = vm.allocate(links.type(c[pc + 1])); p[aa] = 1; pc += 2; continue;
              case 0x23: {
                int a = aa & 15;
                r[a] = links.type(c[pc + 1]).array((int) p[aa >>> 4]);
                p[a] = 1;
                pc += 2;
                continue;
              }
              case 0x24: case 0x25: pc = filledArray(vm, links, c, pc, p, r); continue;
              case 0x26: fillArray(c, pc + (c[pc + 1] | c[pc + 2] << 16), r[aa]); pc += 3; continue;
              case 0x27: throw new Vm.Thrown(Objects.requireNonNull(r[aa]));
              case 0x28: pc += (byte) aa; break;
              case 0x29: pc += (short) c[pc + 1]; break;
              case 0x2a: pc += c[pc + 1] | c[pc + 2] << 16; break;
              case 0x2b: case 0x2c:
                pc += switchOffset(c, pc + (c[pc + 1] | c[pc + 2] << 16), op, (int) p[aa]);
                break;
              case 0x2d: case 0x2e: case 0x2f: case 0x30: case 0x31: {
                int pair = c[pc + 1];
                p[aa] = Arithmetic.compare(op, p[pair & 255], p[pair >>> 8]);
                r[aa] = null;
                pc += 2;
                continue;
              }
              case 0x32: {
                int a = aa & 15, b = aa >>> 4;
                if (!same(p[a], r[a], p[b], r[b])) { pc += 2; continue; }
                pc += (short) c[pc + 1];
                break;
              }
              case 0x33: {
                int a = aa & 15, b = aa >>> 4;
                if (same(p[a], r[a], p[b], r[b])) { pc += 2; continue; }
                pc += (short) c[pc + 1];
                break;
              }
              case 0x34: if (p[aa & 15] >= p[aa >>> 4]) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x35: if (p[aa & 15] < p[aa >>> 4]) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x36: if (p[aa & 15] <= p[aa >>> 4]) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x37: if (p[aa & 15] > p[aa >>> 4]) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x38: if (r[aa] != null || (int) p[aa] != 0) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x39: if (r[aa] == null && (int) p[aa] == 0) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x3a: if (p[aa] >= 0) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x3b: if (p[aa] < 0) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x3c: if (p[aa] <= 0) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x3d: if (p[aa] > 0) { pc += 2; continue; } pc += (short) c[pc + 1]; break;
              case 0x44: case 0x45: case 0x47: case 0x48: case 0x49: case 0x4a: {
                int pair = c[pc + 1];
                p[aa] = arrayBits(r[pair & 255], (int) p[pair >>> 8]);
                if (op != 0x45) r[aa] = null;
                pc += 2;
                continue;
              }
              case 0x46: {
                int pair = c[pc + 1];
                Object value = ((Object[]) r[pair & 255])[(int) p[pair >>> 8]];
                set(p, r, aa, value instanceof Inst ? value : boxed(value));
                pc += 2;
                continue;
              }
              case 0x4b: case 0x4c: case 0x4e: case 0x4f: case 0x50: case 0x51: {
                int pair = c[pc + 1];
                putBits(r[pair & 255], (int) p[pair >>> 8], p[aa]);
                pc += 2;
                continue;
              }
              case 0x4d: {
                int pair = c[pc + 1];
                arrayPut(vm, r[pair & 255], (int) p[pair >>> 8], r[aa]);
                pc += 2;
                continue;
              }
              case 0x52: case 0x53: case 0x55: case 0x56: case 0x57: case 0x58: {
                int a = aa & 15;
                p[a] = links.field(false, c[pc + 1]).prim(r[aa >>> 4]);
                if (op != 0x53) r[a] = null;
                pc += 2;
                continue;
              }
              case 0x54: set(p, r, aa & 15, links.field(false, c[pc + 1]).reference(r[aa >>> 4])); pc += 2; continue;
              case 0x59: case 0x5a: case 0x5c: case 0x5d: case 0x5e: case 0x5f:
                links.field(false, c[pc + 1]).prim(r[aa >>> 4], p[aa & 15]);
                pc += 2;
                continue;
              case 0x5b: links.field(false, c[pc + 1]).reference(r[aa >>> 4], r[aa & 15]); pc += 2; continue;
              case 0x60: case 0x61: case 0x63: case 0x64: case 0x65: case 0x66:
                p[aa] = links.field(true, c[pc + 1]).staticPrim();
                if (op != 0x61) r[aa] = null;
                pc += 2;
                continue;
              case 0x62: set(p, r, aa, links.field(true, c[pc + 1]).staticReference()); pc += 2; continue;
              case 0x67: case 0x68: case 0x6a: case 0x6b: case 0x6c: case 0x6d:
                links.field(true, c[pc + 1]).staticPrim(p[aa]);
                pc += 2;
                continue;
              case 0x69: links.field(true, c[pc + 1]).staticReference(r[aa]); pc += 2; continue;
              case 0x6e: case 0x72: case 0x74: case 0x78:
                at = pc; pc = invoke(vm, links.method(MethodLink.VIRTUAL, c[pc + 1], caller), c, pc, p, r); count += pc - at - 3; continue;
              case 0x70: case 0x76:
                at = pc; pc = invoke(vm, links.method(MethodLink.DIRECT, c[pc + 1], caller), c, pc, p, r); count += pc - at - 3; continue;
              case 0x71: case 0x77:
                at = pc; pc = invoke(vm, links.method(MethodLink.STATIC, c[pc + 1], caller), c, pc, p, r); count += pc - at - 3; continue;
              case 0x6f: case 0x75:
                at = pc;
                pc = invoke(vm, caller == null ? links.method(MethodLink.DIRECT, c[pc + 1], null)
                    : caller.own(MethodLink.SUPER, c[pc + 1]), c, pc, p, r);
                count += pc - at - 3;
                continue;
              case 0x7b: case 0x7c: case 0x7f: case 0x82: case 0x87: case 0x8d: case 0x8e: case 0x8f: {
                int a = aa & 15;
                p[a] = Arithmetic.unary32(op, (int) p[aa >>> 4]);
                r[a] = null;
                pc++;
                continue;
              }
              case 0x7d: case 0x7e: case 0x80: case 0x81: case 0x83: case 0x84: case 0x85: case 0x86: case 0x88: case 0x89:
              case 0x8a: case 0x8b: case 0x8c: {
                int a = aa & 15;
                p[a] = Arithmetic.convert(op, p[aa >>> 4]);
                if (op == 0x84 || op == 0x85 || op == 0x8a || op == 0x8c) r[a] = null;
                pc++;
                continue;
              }
              case 0x90: { int pair = c[pc + 1]; p[aa] = (int) p[pair & 255] + (int) p[pair >>> 8]; r[aa] = null; pc += 2; continue; }
              case 0x91: { int pair = c[pc + 1]; p[aa] = (int) p[pair & 255] - (int) p[pair >>> 8]; r[aa] = null; pc += 2; continue; }
              case 0xb0: { int a = aa & 15; p[a] = (int) p[a] + (int) p[aa >>> 4]; pc++; r[a] = null; continue; }
              case 0xb1: { int a = aa & 15; p[a] = (int) p[a] - (int) p[aa >>> 4]; pc++; r[a] = null; continue; }
              case 0xd8: { int pair = c[pc + 1]; p[aa] = (int) p[pair & 255] + (pair << 16 >> 24); r[aa] = null; pc += 2; continue; }
              default:
                if (op >= 0x90 && op <= 0xaf) {
                  int pair = c[pc + 1];
                  binary(op, p, r, aa, p[pair & 255], p[pair >>> 8]);
                  pc += 2;
                } else if (op >= 0xb0 && op <= 0xcf) {
                  int a = aa & 15;
                  binary(op - 0x20, p, r, a, p[a], p[aa >>> 4]);
                  pc++;
                } else if (op >= 0xd0 && op <= 0xe2) {
                  int arg = c[pc + 1];
                  boolean small = op >= 0xd8;
                  int literal = small ? (byte) (arg >>> 8) : (short) arg, source = (int) p[small ? arg & 255 : aa >>> 4];
                  int kind = op - (small ? 0x48 : 0x40), a = small ? aa : aa & 15;
                  p[a] = kind == 0x91 ? literal - source : Arithmetic.binary32(kind, source, literal);
                  r[a] = null;
                  pc += 2;
                } else if (op == TestCoverage.MARK && m instanceof DexMethod.Observed covered) {
                  c = covered.line(c, previousMark, pc);
                  previousMark = pc;
                  count--;
                } else pc = rare(vm, links, c, pc, p, r);
                continue;
            }
            // A taken branch. Look at the flag only now and then.
            if (--poll < 0) {
              poll = POLL;
              if (vm.threads.closed) throw new IllegalStateException("guest VM has closed");
              // Compiled code can take over at a loop header, which has the registers in their declared state.
              if (m != null && held == null && (osr = vm.jit.osr(m, pc)) != null) break;
            }
          }
        } catch (RuntimeException | StackOverflowError | OutOfMemoryError e) {
          Object exception = guest(e);
          if (exception == null) throw e;
          vm.stack.note(exception);
          int target = handler(vm, links.dex, code, pc, exception);
          if (target < 0) {
            if (e instanceof Vm.Thrown thrown) throw thrown;
            throw new Vm.Thrown(e);
          }
          if (vm.threads.closed) throw new IllegalStateException("guest VM has closed");
          pc = target;
          if ((c[pc] & 255) == 0x0d) {
            set(p, r, c[pc] >>> 8, exception);
            pc++;
          }
        }
      }
      return osr.enter(p, r);
    } finally {
      if (m == null) vm.instructions.add(count);
      else if ((m.count += count) > m.limit) vm.jit.hot(m);
      if (held != null) held.release(vm);
    }
  }

  private static void set(long[] p, Object[] r, int index, Object value) {
    r[index] = value;
    p[index] = 0;
  }

  /**
   * The guest's view of a host exception, or null for a failure of the engine itself. Library calls wrap what the
   * library throws. The others here are raised by instructions.
   */
  static Object guest(Throwable e) {
    if (e instanceof Vm.Thrown thrown) return thrown.value;
    return e instanceof ArithmeticException || e instanceof NullPointerException || e instanceof ClassCastException
        || e instanceof ArrayStoreException || e instanceof ArrayIndexOutOfBoundsException
        || e instanceof NegativeArraySizeException || e instanceof IllegalMonitorStateException
        || e instanceof StackOverflowError || e instanceof OutOfMemoryError ? e : null;
  }

  /** Monitors an invocation has entered by instruction, so a failing one cannot strand a lock. */
  static final class Held {
    private final IdentityHashMap<Object, Integer> depths = new IdentityHashMap<>(4);

    void enter(Vm vm, Object lock) {
      vm.monitors.enter(lock);
      depths.merge(lock, 1, Integer::sum);
    }
    void exit(Vm vm, Object lock) {
      Integer depth = depths.get(lock);
      if (depth == null) throw new IllegalMonitorStateException();
      vm.monitors.exit(lock);
      if (depth == 1) depths.remove(lock);
      else depths.put(lock, depth - 1);
    }
    void release(Vm vm) {
      depths.forEach((lock, n) -> { for (; n > 0; n--) vm.monitors.exit(lock); });
      depths.clear();
    }
  }

  // The register of argument word i.
  private static int register(boolean range, int aa, int arg, int i) {
    return range ? arg + i : (arg | (aa & 15) << 16) >>> 4 * i & 15;
  }

  /** Runs the call at pc and stores its result when a move-result follows. Returns the next pc. */
  private static int invoke(Vm vm, MethodLink link, char[] c, int pc, long[] p, Object[] r) {
    int insn = c[pc], aa = insn >>> 8, arg = c[pc + 2], n = link.words;
    boolean range = (insn & 255) >= 0x74;
    if (n != (range ? aa : aa >>> 4)) throw new IllegalArgumentException("bad DEX argument count");
    if (link.nothing) return pc + 3;
    DexMethod m;
    int at = 0;
    if (link.kind == MethodLink.STATIC) m = link.findStatic();
    else {
      Object receiver = r[register(range, aa, arg, 0)];
      if (receiver == null) throw new NullPointerException("Attempt to invoke '" + link.owner + "." + link.key + "' on a null object reference");
      m = receiver instanceof Inst o ? link.find(o).method() : null;
      at = 1;
    }
    CallCode compiled = m == null ? null : m.compiled;
    boolean plain = m != null && m.plain && compiled == null;
    int size = n;
    if (plain) {
      if (m.insns == null) m.insns();
      size = m.registers;
    }
    GuestStack.Frames f = vm.stack.current();
    boolean pooled = size <= GuestStack.Frames.LARGEST && f.depth < GuestStack.Frames.POOLED;
    int words = size == 0 ? 1 : size;
    long[] np = pooled ? f.longs(f.depth, words) : new long[words];
    Object[] nr = pooled ? f.refs(f.depth, words) : new Object[size];
    int to = size - n;
    if (at == 1) nr[to] = r[register(range, aa, arg, 0)];
    byte[] kinds = link.key.words;
    for (int i = 0; i < kinds.length; i++) {
      int reg = register(range, aa, arg, at + i), dest = to + at + i;
      if (kinds[i] == MethodKey.REF) nr[dest] = r[reg];
      else np[dest] = p[reg];
    }
    try {
      // What runs here copies these words or is done with them when it returns.
      CallCode hosted = link.hosted; // a mock takes it away
      Object result = plain ? run(f, vm, m, np, nr) : compiled != null ? compiled.enter(np, nr) : m != null ? vm.execute(m, np, nr) : hosted != null ? hosted.enter(np, nr) : link.platform(np, nr);
      return result(c, pc + 3, p, r, link.key.returns, np[0], result);
    } finally { if (pooled) GuestStack.Frames.clear(np, nr, words); }
  }

  /** Stores a call's result when a move-result follows at pc. Returns the pc after it. */
  private static int result(char[] c, int pc, long[] p, Object[] r, char kind, long bits, Object ref) {
    int next = c[pc], a = next >>> 8;
    switch (next & 255) {
      case 0x0a: case 0x0b: case 0x0c:
        if (kind == 'L') set(p, r, a, ref);
        else {
          p[a] = bits;
          if (kind != 'J') r[a] = null;
        }
        return pc + 1;
      default: return pc;
    }
  }

  private static int filledArray(Vm vm, DexLinks links, char[] c, int pc, long[] p, Object[] r) {
    int insn = c[pc], aa = insn >>> 8, arg = c[pc + 2];
    boolean range = (insn & 255) == 0x25;
    int n = range ? aa : aa >>> 4;
    String type = links.type(c[pc + 1]).descriptor;
    Object array = newArray(vm, type, n);
    boolean ref = Vm.reference(type.substring(1));
    for (int i = 0; i < n; i++) {
      int reg = register(range, aa, arg, i);
      if (ref) arrayPut(vm, array, i, r[reg]);
      else putBits(array, i, p[reg]);
    }
    return result(c, pc + 3, p, r, 'L', 0, array);
  }

  /** Method handles and call sites, with boxed words. */
  private static int rare(Vm vm, DexLinks links, char[] c, int pc, long[] p, Object[] r) {
    int insn = c[pc], op = insn & 255, aa = insn >>> 8;
    if (op == 0xfe || op == 0xff) {
      set(p, r, aa, vm.dynamic.constant(links.dex, c[pc + 1], op));
      return pc + 2;
    }
    if (op < 0xfa) throw new UnsupportedOperationException("DEX opcode 0x" + Integer.toHexString(op) + " at pc " + pc);
    boolean polymorphic = op <= 0xfb, range = (op & 1) != 0;
    int n = range ? aa : aa >>> 4;
    Dynamic.Proto proto = polymorphic ? vm.dynamic.proto(links.dex, c[pc + 3]) : vm.dynamic.siteType(links.dex, c[pc + 1]);
    Object[] words = new Object[n];
    int i = 0;
    if (polymorphic) words[i++] = r[register(range, aa, c[pc + 2], 0)];
    for (String t : proto.params()) {
      int reg = register(range, aa, c[pc + 2], i);
      words[i++] = Vm.reference(t) ? r[reg] : Vm.wide(t) ? (Object) p[reg] : (Object) (int) p[reg];
      if (Vm.wide(t)) i++;
    }
    Object result = polymorphic ? Dynamic.polymorphic(vm, links.dex, links.dex.method(c[pc + 1]), c[pc + 3], words)
        : vm.dynamic.custom(vm, links.dex, c[pc + 1], words);
    char kind = proto.ret().equals("V") ? 'V' : MethodKey.letter(proto.ret());
    return result(c, pc + (polymorphic ? 4 : 3), p, r, kind, kind == 'I' || kind == 'J' ? bits(result, proto) : 0,
        kind == 'L' ? reference(result) : null);
  }

  /** Instruction length in code units. */
  static int length(int op) {
    if (op <= 0x01 || op == 0x04 || op == 0x07 || op >= 0x0a && op <= 0x12 || op == 0x1d || op == 0x1e || op == 0x21
        || op == 0x27 || op == 0x28 || op >= 0x7b && op <= 0x8f || op >= 0xb0 && op <= 0xcf) return 1;
    if (op == 0x03 || op == 0x06 || op == 0x09 || op == 0x14 || op == 0x17 || op == 0x1b || op >= 0x24 && op <= 0x26
        || op >= 0x2a && op <= 0x2c || op >= 0x6e && op <= 0x78 && op != 0x73 || op == 0xfc || op == 0xfd) return 3;
    if (op == 0x18) return 5;
    if (op == 0xfa || op == 0xfb) return 4;
    return op >= 0x3e && op <= 0x43 || op == 0x73 || op == 0x79 || op == 0x7a || op >= 0xe3 && op <= 0xf9 ? 1 : 2;
  }

  /** Decode only the matching handler list, only on an actual guest exception. */
  private static int handler(Vm vm, DexFile dex, int code, int pc, Object exception) {
    int count = dex.u16(code + 6);
    int tries = (code + 16 + dex.i32(code + 12) * 2 + 3) & ~3;
    for (int i = 0; i < count; i++) {
      int at = tries + i * 8;
      int start = dex.i32(at);
      if (pc < start || pc - start >= dex.u16(at + 4)) continue;
      DexFile.Cursor cursor = dex.new Cursor(tries + count * 8 + dex.u16(at + 6));
      int n = cursor.sleb();
      for (int j = 0; j < Math.abs(n); j++) {
        String type = dex.type(cursor.uleb());
        int target = cursor.uleb();
        if (vm.isInstance(exception, type)) return target;
      }
      if (n <= 0) return cursor.uleb();
    }
    return -1;
  }

  private static long wide(char[] c, int at) {
    return c[at] | (long) c[at + 1] << 16 | (long) c[at + 2] << 32 | (long) c[at + 3] << 48;
  }

  /** A reference from the framework or a library, as registers hold it: a boxed value in its guest wrapper. */
  static Object reference(Object value) {
    if (value == null || value instanceof Vm.Obj) return value;
    return value instanceof Integer n && n == 0 ? null : boxed(value);
  }

  /** The bits of a primitive the framework or a library returned. Null stands for zero. */
  static long bits(Object value, Object what) {
    if (value instanceof Integer n) return n;
    if (value instanceof Long n) return n;
    if (value == null) return 0;
    throw new IllegalStateException(what + " gave " + value.getClass().getName() + ", not a primitive's bits");
  }

  /** Argument words as Vm.dispatch and native calls take them. The upper word of a wide value is null. */
  static Object[] box(MethodKey key, boolean receiver, long[] p, Object[] r) {
    byte[] kinds = key.words;
    int at = receiver ? 1 : 0;
    Object[] w = new Object[kinds.length + at];
    if (receiver) w[0] = r[0];
    for (int i = 0; i < kinds.length; i++, at++) switch (kinds[i]) {
      case MethodKey.INT -> w[at] = (int) p[at];
      case MethodKey.WIDE -> w[at] = p[at];
      case MethodKey.REF -> w[at] = r[at];
      default -> {}
    }
    return w;
  }

  /** A library can return the same object through different guest wrappers, e.g. Integer.valueOf. */
  static Object identity(Object value) {
    if (value instanceof Inst) return value;
    if (value instanceof Vm.Obj o && o.data != null && !(o.data instanceof HostPeer) && Core.isInstance(o.data, o.type)) return o.data;
    return Vm.ref(value);
  }

  /** A boxed zero in a library result or object array is a reference. A boxed Long occupies one word. */
  static Object boxed(Object value) {
    if (value == null || value instanceof Vm.Obj || value instanceof String) return value;
    if (value instanceof Number || value instanceof Boolean || value instanceof Character) {
      Vm.Obj box = new Vm.Obj(Vm.hostType(value.getClass()));
      box.data = value;
      return box;
    }
    return value;
  }

  /** if-eq on two registers: of two references, whether they are one guest object, else whether the bits are equal. */
  private static boolean same(long p, Object r, long q, Object s) {
    return r == s ? r != null || p == q : r != null && s != null && identity(r) == identity(s);
  }

  private static void binary(int op, long[] p, Object[] r, int a, long x, long y) {
    if (op >= 0x9b && op <= 0xa5 || op >= 0xab) p[a] = Arithmetic.binary64(op, x, y);
    else {
      p[a] = Arithmetic.binary32(op, (int) x, (int) y);
      r[a] = null;
    }
  }

  private static int switchOffset(char[] c, int at, int op, int key) {
    int count = c[at + 1];
    if (op == 0x2b) {
      int index = key - (c[at + 2] | c[at + 3] << 16);
      if (index >= 0 && index < count) return c[at + 4 + index * 2] | c[at + 5 + index * 2] << 16;
    } else {
      int low = 0, high = count;
      while (low < high) {
        int mid = low + high >>> 1, value = c[at + 2 + mid * 2] | c[at + 3 + mid * 2] << 16;
        if (value == key) {
          int target = at + 2 + (count + mid) * 2;
          return c[target] | c[target + 1] << 16;
        }
        if (value < key) low = mid + 1;
        else high = mid;
      }
    }
    return 3;
  }

  static int length(Object array) {
    if (array instanceof Object[] a) return a.length;
    if (array instanceof int[] a) return a.length;
    if (array == null) throw new NullPointerException();
    return Array.getLength(array);
  }

  static long arrayBits(Object array, int index) {
    if (array instanceof int[] a) return a[index];
    if (array instanceof long[] a) return a[index];
    if (array instanceof float[] a) return Float.floatToRawIntBits(a[index]);
    if (array instanceof byte[] a) return a[index];
    if (array instanceof char[] a) return a[index];
    if (array instanceof boolean[] a) return a[index] ? 1 : 0;
    if (array instanceof double[] a) return Double.doubleToRawLongBits(a[index]);
    return ((short[]) array)[index];
  }

  static void putBits(Object array, int index, long value) {
    if (array instanceof int[] a) a[index] = (int) value;
    else if (array instanceof long[] a) a[index] = value;
    else if (array instanceof float[] a) a[index] = Float.intBitsToFloat((int) value);
    else if (array instanceof byte[] a) a[index] = (byte) value;
    else if (array instanceof char[] a) a[index] = (char) value;
    else if (array instanceof boolean[] a) a[index] = (int) value != 0;
    else if (array instanceof double[] a) a[index] = Double.longBitsToDouble(value);
    else ((short[]) array)[index] = (short) value;
  }

  static Object newArray(Vm vm, String descriptor, int count) {
    // Keep primitive arrays compact. A guest class has no corresponding host Class for Array.newInstance.
    return switch (descriptor.charAt(1)) {
      case 'Z' -> new boolean[count];
      case 'B' -> new byte[count];
      case 'C' -> new char[count];
      case 'S' -> new short[count];
      case 'I' -> new int[count];
      case 'F' -> new float[count];
      case 'J' -> new long[count];
      case 'D' -> new double[count];
      case '[', 'L' -> {
        Class<?> element = Core.arrayComponent(descriptor.substring(1));
        if (element != null) yield Array.newInstance(element, count);
        Object[] result = new Object[count];
        vm.registerArray(result, descriptor);
        yield result;
      }
      default -> throw new IllegalArgumentException("bad DEX array type " + descriptor);
    };
  }

  static Object arrayGet(Object array, int index) {
    if (array instanceof Object[] a) return boxed(a[index]);
    if (array instanceof int[] a) return a[index];
    if (array instanceof long[] a) return a[index];
    if (array instanceof float[] a) return Float.floatToRawIntBits(a[index]);
    if (array instanceof double[] a) return Double.doubleToRawLongBits(a[index]);
    if (array instanceof byte[] a) return (int) a[index];
    if (array instanceof short[] a) return (int) a[index];
    if (array instanceof char[] a) return (int) a[index];
    return ((boolean[]) array)[index] ? 1 : 0;
  }

  static void arrayPut(Vm vm, Object array, int index, Object value) {
    Objects.requireNonNull(array);
    if (array instanceof Object[] a) {
      if (index < 0 || index >= a.length) throw new ArrayIndexOutOfBoundsException(index);
      Object obj = Vm.ref(value);
      if (obj != null) {
        // Null for a plain Object[], which most stores are into and which takes anything.
        TypeLink component = vm.component(a);
        if (component != null && !component.accepts(obj)) throw new ArrayStoreException(component.descriptor);
        // Varargs pass the array itself to library code (String.format, Arrays.asList, ...).
        // Keep boxed library references in their native representation until aget-object.
        if (!(obj instanceof Inst)) {
          Object peer = identity(obj);
          if (a.getClass() == Object[].class || a.getClass().componentType().isInstance(peer)) obj = peer;
        }
      }
      a[index] = obj;
    } else putBits(array, index, bits(value, "array element"));
  }

  /** The host sees most guest reference arrays as Object[], so it cannot check their component types. */
  static void arrayCopy(Vm vm, Object src, int start, Object dest, int offset, int length) {
    if (src instanceof Object[] from && dest instanceof Object[] to && !vm.sameArrays(from, to)
        && (!vm.isInstance(src, vm.arrayType(dest)) || !dest.getClass().isInstance(src))) {
      if (start < 0 || offset < 0 || length < 0 || length > from.length - start || length > to.length - offset)
        throw new ArrayIndexOutOfBoundsException();
      // Distinct arrays. Preserve the prefix before the first incompatible element, as System.arraycopy does.
      for (int i = 0; i < length; i++) arrayPut(vm, to, offset + i, arrayGet(from, start + i));
    } else {
      System.arraycopy(src, start, dest, offset, length);
    }
  }

  static void fillArray(char[] c, int at, Object array) {
    if (array == null) throw new NullPointerException();
    int width = c[at + 1], count = c[at + 2] | c[at + 3] << 16;
    if (count > Array.getLength(array)) throw new ArrayIndexOutOfBoundsException(count);
    if (array instanceof Object[] || count < 0 || c[at] != 0x0300)
      throw new IllegalArgumentException("bad DEX array payload");
    int from = at + 4;
    for (int i = 0; i < count; i++) {
      long value = switch (width) {
        case 1 -> (i & 1) == 0 ? c[from + (i >> 1)] & 255 : c[from + (i >> 1)] >>> 8;
        case 2 -> c[from + i];
        case 4 -> c[from + i * 2] | c[from + i * 2 + 1] << 16;
        case 8 -> wide(c, from + i * 4);
        default -> throw new IllegalArgumentException("bad DEX array element width");
      };
      putBits(array, i, value);
    }
  }
}
