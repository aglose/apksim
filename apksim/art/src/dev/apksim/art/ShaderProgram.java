package dev.apksim.art;

import dev.apksim.art.ShaderMath.Kernel;
import java.lang.invoke.MethodHandles;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.BitSet;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeSet;
import java.util.function.UnaryOperator;

/**
 * A shader's operations as JVM code that works out one pixel. The code is written from ShaderCode's operations, never
 * from the guest's text. A register is a local variable, or a place in the state array when it holds a uniform, a
 * coordinate, the result, or something that two methods use: a long program is cut into methods, because HotSpot leaves
 * any method over 8000 bytes interpreted.
 */
abstract class ShaderProgram {
  abstract void run(float[] state, Object[] children);

  // ---- operations ----

  abstract static class Op {
    /** Registers that this reads and writes itself, without what is in its blocks. */
    int[] reads = {}, writes = {};
    List<List<Op>> blocks() { return List.of(); }
    /** The same with other blocks. */
    Op with(List<List<Op>> blocks) { return this; }
    /** About how many bytes of code this takes. */
    abstract int size();
  }
  static final class Compute extends Op {
    final Kernel kernel;
    Compute(Kernel kernel, int out, int... in) { this.kernel = kernel; reads = in; writes = new int[]{out}; }
    @Override int size() { return 22; }
  }
  static final class Select extends Op {
    Select(int out, int test, int yes, int no) { reads = new int[]{test, yes, no}; writes = new int[]{out}; }
    @Override int size() { return 38; }
  }
  /** A copy, for pixels of a mask only when {@code under} is not negative. */
  static final class Move extends Op {
    final int under;
    Move(int to, int from, int under) {
      this.under = under;
      reads = under < 0 ? new int[]{from} : new int[]{from, under};
      writes = new int[]{to};
    }
    @Override int size() { return under < 0 ? 14 : 24; }
  }
  /** child.eval(...) with coordinates, a color, or two colors. */
  static final class Sample extends Op {
    final int child, under, count;
    Sample(int child, int[] from, int[] to, int under) {
      this.child = child;
      this.under = under;
      count = from.length;
      reads = under < 0 ? from : Arrays.copyOf(from, count + 1);
      if (under >= 0) reads[count] = under;
      writes = to;
    }
    @Override int size() { return 130; }
  }
  static final class Branch extends Op {
    private final List<Op> body;
    Branch(int under, List<Op> body) { reads = new int[]{under}; this.body = body; }
    @Override List<List<Op>> blocks() { return List.of(body); }
    @Override Op with(List<List<Op>> blocks) { return new Branch(reads[0], blocks.get(0)); }
    @Override int size() { return 11 + total(body); }
  }
  /** Rounds while {@code live} is set after the test. With {@code post} the first round comes before the first test. */
  static final class Loop extends Op {
    final boolean post;
    private final List<Op> test, round;
    Loop(int live, List<Op> test, List<Op> round, boolean post) {
      reads = new int[]{live};
      this.test = test;
      this.round = round;
      this.post = post;
    }
    @Override List<List<Op>> blocks() { return List.of(test, round); }
    @Override Op with(List<List<Op>> blocks) { return new Loop(reads[0], blocks.get(0), blocks.get(1), post); }
    @Override int size() { return 40 + total(test) + total(round); }
  }
  private static final class Part extends Op {
    final List<Op> body;
    Part(List<Op> body) { this.body = body; }
    @Override int size() { return 7; }
  }

  private static int total(List<Op> ops) {
    int size = 0;
    for (Op op : ops) size += op.size();
    return size;
  }

  // ---- compiler ----

  private static final int LIMIT = 8000;

  /**
   * @param constant values by register, null where it is not known
   * @param steady registers that no operation here writes
   * @param kept registers whose values stay in the state afterwards
   */
  static ShaderProgram compile(List<Op> ops, List<Float> constant, BitSet steady, int[] kept) {
    ops = useful(ops, kept);
    for (int budget = LIMIT * 7 / 8; ; budget = budget * 3 / 4) {
      if (budget < 400) throw new UnsupportedOperationException("AGSL program size");
      byte[] file = new Compiler(split(ops, budget), constant, steady, kept).file();
      if (file == null) continue; // the estimate was short: smaller methods
      try {
        // Not STRONG: the class goes when the last shader made from this source does.
        return (ShaderProgram) MethodHandles.lookup().defineHiddenClass(file, true).lookupClass().getDeclaredConstructor().newInstance();
      } catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    }
  }

  private static Op inside(Op op, UnaryOperator<List<Op>> change) {
    if (op.blocks().isEmpty()) return op;
    List<List<Op>> blocks = new ArrayList<>();
    for (List<Op> b : op.blocks()) blocks.add(change.apply(b));
    return op.with(blocks);
  }

  /** Without the operations whose results nothing reads. */
  static List<Op> useful(List<Op> ops, int[] kept) {
    for (int pass = 0; ; pass++) {
      BitSet read = new BitSet();
      for (int r : kept) read.set(r);
      reads(ops, read);
      int[] dropped = {0};
      ops = drop(ops, read, dropped);
      if (dropped[0] == 0 || pass == 50) return ops;
    }
  }
  private static void reads(List<Op> ops, BitSet read) {
    for (Op op : ops) {
      for (int r : op.reads) read.set(r);
      for (List<Op> b : op.blocks()) reads(b, read);
    }
  }
  private static List<Op> drop(List<Op> ops, BitSet read, int[] dropped) {
    List<Op> left = new ArrayList<>(ops.size());
    for (Op op : ops) {
      boolean useful = op.writes.length == 0;
      for (int w : op.writes) useful |= read.get(w);
      if (!useful) { dropped[0]++; continue; }
      op = inside(op, b -> drop(b, read, dropped));
      if (op instanceof Branch && op.blocks().get(0).isEmpty()) { dropped[0]++; continue; }
      left.add(op);
    }
    return left;
  }

  /** Moves operations into parts, methods of their own, until what is left is within the budget. */
  private static List<Op> split(List<Op> ops, int budget) { return total(ops) <= budget ? ops : cut(ops, budget); }

  private static List<Op> cut(List<Op> ops, int budget) {
    List<Op> parts = new ArrayList<>(), now = new ArrayList<>();
    int size = 0;
    for (Op op : ops) {
      if (op.size() > budget / 2) op = inside(op, b -> cut(b, budget));
      if (size + op.size() > budget && !now.isEmpty()) {
        parts.add(new Part(now));
        now = new ArrayList<>();
        size = 0;
      }
      now.add(op);
      size += op.size();
    }
    if (!now.isEmpty()) parts.add(new Part(now));
    return parts;
  }

  private static final class Compiler {
    private static final String HERE = "dev/apksim/art/", MATH = HERE + "ShaderMath", RUN = "([F[Ljava/lang/Object;)V";
    private static final int IFEQ = 0x99, IFNE = 0x9a, GOTO = 0xa7;
    private final ClassBytes file = new ClassBytes(HERE + "ShaderPixel", HERE + "ShaderProgram", ClassBytes.SUPER | ClassBytes.FINAL);
    private final List<Float> constant;
    private final BitSet steady, state = new BitSet(), mixed = new BitSet();
    private final List<Op> ops;
    private int parts;
    private boolean fits = true;
    // Masks that are set wherever the code being written runs.
    private BitSet known = new BitSet();
    private ClassBytes.Code c;
    private Map<Integer, Integer> locals;
    private int turns; // local variables that count a loop's rounds

    Compiler(List<Op> ops, List<Float> constant, BitSet steady, int[] kept) {
      this.ops = ops;
      this.constant = constant;
      this.steady = steady;
      for (int r : kept) state.set(r);
      share(ops);
      state.or(mixed);
    }

    /** Finds registers that more than one method uses. */
    private void share(List<Op> body) {
      TreeSet<Integer> used = new TreeSet<>();
      List<Part> inner = new ArrayList<>();
      used(body, used, inner);
      for (int r : used) {
        if (seen.get(r)) mixed.set(r);
        seen.set(r);
      }
      for (Part p : inner) share(p.body);
    }
    private final BitSet seen = new BitSet();

    private static void written(List<Op> body, BitSet to) {
      for (Op op : body) {
        for (int w : op.writes) to.set(w);
        for (List<Op> b : op.blocks()) written(b, to);
      }
    }

    private static int used(List<Op> body, TreeSet<Integer> registers, List<Part> inner) {
      int loops = 0;
      for (Op op : body) {
        for (int r : op.reads) registers.add(r);
        for (int r : op.writes) registers.add(r);
        for (List<Op> b : op.blocks()) loops += used(b, registers, inner);
        if (op instanceof Loop) loops++;
        if (op instanceof Part) inner.add((Part) op);
      }
      return loops;
    }

    byte[] file() {
      file.constructor();
      method("run", 0, ops);
      return fits ? file.finish() : null;
    }

    private void method(String name, int access, List<Op> body) {
      ClassBytes.Code outer = c;
      Map<Integer, Integer> before = locals;
      int turnsBefore = turns, baseBefore = base;
      int first = access == 0 ? 1 : 0; // run is an instance method
      TreeSet<Integer> used = new TreeSet<>();
      List<Part> inner = new ArrayList<>();
      int loops = used(body, used, inner);
      // A method that calls no other keeps shared registers in local variables between its first and last line.
      boolean leaf = inner.isEmpty();
      BitSet changed = new BitSet();
      if (leaf) written(body, changed);
      locals = new HashMap<>();
      int next = first + 3;
      turns = next;
      next += loops;
      for (int r : used) if (constant.get(r) == null && (steady.get(r) || leaf || !state.get(r))) locals.put(r, next++);
      c = file.new Code(next);
      base = first;
      for (int i = first + 2; i < turns + loops; i++) { c.constant(0); c.local(0x36, i); }
      for (Map.Entry<Integer, Integer> e : locals.entrySet()) {
        if (steady.get(e.getKey()) || state.get(e.getKey())) { c.local(0x19, base); c.constant((int) e.getKey()); c.op(0x30); }
        else c.op(0x0b);
        c.local(0x38, e.getValue());
      }
      java.io.ByteArrayOutputStream types = new java.io.ByteArrayOutputStream();
      if (first == 1) object(types, file.name);
      object(types, "[F");
      object(types, "[Ljava/lang/Object;");
      for (int i = first + 2; i < turns + loops; i++) types.write(1);
      for (int i = turns + loops; i < next; i++) types.write(2);
      c.frameLocals(types.toByteArray(), next);
      write(body);
      for (Map.Entry<Integer, Integer> e : locals.entrySet()) if (state.get(e.getKey()) && changed.get(e.getKey())) {
        c.local(0x19, base);
        c.constant((int) e.getKey());
        c.local(0x17, e.getValue());
        c.op(0x51);
      }
      c.op(0xb1);
      fits &= c.length < LIMIT;
      if (fits) file.method(access, name, RUN, c);
      c = outer;
      locals = before;
      turns = turnsBefore;
      base = baseBefore;
    }
    private int base; // the local with the state; children and a color follow it

    private void object(java.io.ByteArrayOutputStream to, String type) {
      int t = file.type(type);
      to.write(7);
      to.write(t >> 8);
      to.write(t);
    }

    private void write(List<Op> body) {
      for (Op op : body) {
        if (!fits) return;
        write(op);
        for (int w : op.writes) known.clear(w);
      }
    }

    private void write(Op op) {
      if (op instanceof Compute) {
        Kernel k = ((Compute) op).kernel;
        open(op.writes[0]);
        for (int r : op.reads) get(r);
        if (k.instruction() != 0) c.op(k.instruction());
        else c.invoke(0xb8, MATH, k.name(), op.reads.length == 1 ? "(F)F" : "(FF)F");
        close(op.writes[0]);
      } else if (op instanceof Select) {
        ClassBytes.Label no = new ClassBytes.Label(), end = new ClassBytes.Label();
        test(op.reads[0], IFEQ, no);
        copy(op.writes[0], op.reads[1]);
        c.jump(GOTO, end);
        c.bind(no);
        copy(op.writes[0], op.reads[2]);
        c.bind(end);
      } else if (op instanceof Move) {
        guarded(((Move) op).under, () -> copy(op.writes[0], op.reads[0]));
      } else if (op instanceof Sample) {
        guarded(((Sample) op).under, () -> sample((Sample) op));
      } else if (op instanceof Branch) {
        BitSet outside = (BitSet) known.clone();
        List<Op> body = op.blocks().get(0);
        guarded(op.reads[0], () -> {
          known.set(op.reads[0]);
          write(body);
        });
        known = outside;
        forget(body);
      } else if (op instanceof Loop) loop((Loop) op);
      else {
        String name = "part" + parts++;
        c.local(0x19, base);
        c.local(0x19, base + 1);
        c.invoke(0xb8, file.name, name, RUN);
        method(name, ClassBytes.STATIC, ((Part) op).body);
      }
    }

    private void loop(Loop loop) {
      int live = loop.reads[0], count = turns++;
      forget(loop.test);
      forget(loop.round);
      BitSet outside = (BitSet) known.clone();
      ClassBytes.Label again = new ClassBytes.Label(), end = new ClassBytes.Label();
      c.constant(0);
      c.local(0x36, count);
      if (loop.post) test(live, IFEQ, end);
      c.bind(again);
      if (!loop.post) {
        write(loop.test);
        test(live, IFEQ, end);
      }
      known.set(live);
      c.increment(count, 1);
      c.local(0x15, count);
      c.invoke(0xb8, MATH, "turn", "(I)V");
      write(loop.round);
      if (loop.post) {
        write(loop.test);
        test(live, IFNE, again);
      } else c.jump(GOTO, again);
      c.bind(end);
      known = outside;
      known.clear(live);
    }

    private void forget(List<Op> body) {
      for (Op op : body) {
        for (int w : op.writes) known.clear(w);
        for (List<Op> b : op.blocks()) forget(b);
        if (op instanceof Part) forget(((Part) op).body);
      }
    }

    private void sample(Sample op) {
      c.local(0x19, base + 1);
      c.constant(op.child);
      c.op(0x32);
      for (int i = 0; i < 8; i++) {
        if (i < op.count) get(op.reads[i]);
        else c.op(0x0b);
      }
      c.constant(op.count);
      c.invoke(0xb8, HERE + "Shader", "sample", "(Ljava/lang/Object;FFFFFFFFI)I");
      c.local(0x36, base + 2);
      for (int i = 0; i < 4; i++) {
        open(op.writes[i]);
        c.local(0x15, base + 2);
        c.constant(i == 3 ? 24 : 16 - 8 * i);
        c.invoke(0xb8, MATH, "channel", "(II)F");
        close(op.writes[i]);
      }
    }

    /** Code for the pixels of a mask only. */
    private void guarded(int mask, Runnable code) {
      Float value = mask < 0 ? Float.valueOf(1) : constant.get(mask);
      if (value != null && value == 0) return;
      if (value != null || known.get(mask)) { code.run(); return; }
      ClassBytes.Label end = new ClassBytes.Label();
      test(mask, IFEQ, end);
      code.run();
      c.bind(end);
    }

    /** Jumps when a register is 0 (IFEQ) or is not (IFNE). */
    private void test(int register, int jump, ClassBytes.Label to) {
      get(register);
      c.op(0x0b);
      c.op(0x95);
      c.jump(jump, to);
    }

    private void copy(int to, int from) {
      if (to == from) return;
      open(to);
      get(from);
      close(to);
    }

    private void get(int r) {
      Float value = constant.get(r);
      Integer local = locals.get(r);
      if (value != null) c.constant(value.floatValue());
      else if (local != null) c.local(0x17, local);
      else {
        c.local(0x19, base);
        c.constant(r);
        c.op(0x30);
      }
    }

    private void open(int r) {
      if (locals.containsKey(r)) return;
      c.local(0x19, base);
      c.constant(r);
    }
    private void close(int r) {
      Integer local = locals.get(r);
      if (local != null) c.local(0x38, local);
      else c.op(0x51);
    }
  }
}
