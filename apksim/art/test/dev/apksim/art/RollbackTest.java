package dev.apksim.art;

import com.sun.management.ThreadMXBean;
import dev.apksim.dex.DexFile;
import java.lang.management.ManagementFactory;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.function.Supplier;

/**
 * Roll back a three-cell editor between key presses. Only its int[] survives a guest call.
 * This is a DEX experiment, with neither Android views nor an APK's heap or running stacks.
 */
public final class RollbackTest {
  private static final int TIMES = 10, SPACE = 11, CURSOR = 3, TICK = 4;
  private static final int CODE = 128;

  private record Snapshot(int left, int middle, int right, int cursor, int tick) {
    int[] restore() { return new int[]{left, middle, right, cursor, tick}; }
  }

  private static Snapshot save(int[] s) { return new Snapshot(s[0], s[1], s[2], s[CURSOR], s[TICK]); }

  // As in InterpreterTest.code, construct a single code_item. Only two-unit operations,
  // only forward skips to instruction boundaries, no invokes (including clocks, threads,
  // native methods and file I/O), no host references except the branch's own int[].
  private static DexFile program(int... body) {
    if (body.length % 2 != 0) throw new IllegalArgumentException("incomplete operation");
    for (int pc = 0; pc < body.length; pc += 2) {
      int op = body[pc] & 255;
      switch (op) {
        case 0x44, 0x4b, 0x90, 0x92, 0xdb, 0xdc -> {} // aget, aput, add, mul, div and rem
        case 0x35 -> {
          int skip = (short) body[pc + 1];
          if (skip <= 0 || skip % 2 != 0 || pc + skip > body.length)
            throw new IllegalArgumentException("unsupported branch");
        }
        default -> throw new IllegalArgumentException("unsupported opcode " + op);
      }
    }
    // The sole clock advances once per key. No instruction reads host time.
    int[] end = {0x0544, 0x0407, 0x0590, 0x0105, 0x054b, 0x0407, 0x0e}; // ++state[4]; return
    int size = body.length + end.length;
    ByteBuffer file = ByteBuffer.allocate(CODE + 16 + 2 * size).order(ByteOrder.LITTLE_ENDIAN);
    file.putInt(0, 0x0a786564).putInt(0x34, 112);
    file.putShort(CODE, (short) 9).putShort(CODE + 2, (short) 9).putInt(CODE + 12, size);
    int at = CODE + 16;
    for (int[] units : List.of(body, end)) for (int unit : units) {
      file.putShort(at, (short) unit);
      at += 2;
    }
    return new DexFile(file);
  }

  // v0..v4 are the indices 0..4, v5 and v6 scratch, v7 state, v8 the next glyph.
  private static final DexFile INSERT = program(
      0x0544, 0x0307,                                       // v5 = state[3] (cursor)
      0x2535, 6, 0x0644, 0x0107, 0x064b, 0x0207,           // if cursor < 2: state[2] = state[1]
      0x1535, 6, 0x0644, 0x0007, 0x064b, 0x0107,           // if cursor < 1: state[1] = state[0]
      0x084b, 0x0507, 0x0590, 0x0105, 0x054b, 0x0307);     // state[cursor++] = v8
  private static final DexFile EQUALS = program(
      0x0544, 0x0007, 0x0644, 0x0207, 0x0592, 0x0605,      // v5 = state[0] * state[2]
      0x06db, 0x0a05, 0x064b, 0x0007,                      // state[0] = v5 / 10
      0x05dc, 0x0a05, 0x054b, 0x0107,                      // state[1] = v5 % 10
      0x084b, 0x0207, 0x024b, 0x0307);                     // blank final cell, cursor = 2

  private static void insert(Vm vm, int[] s, int glyph) {
    if (glyph < 0 || glyph > TIMES || s[CURSOR] < 0 || s[CURSOR] >= 3)
      throw new IllegalArgumentException("unsupported insertion");
    Interpreter.run(vm, INSERT, CODE, new Object[]{0, 1, 2, 3, 4, 0, 0, s, glyph});
  }

  private static void evaluate(Vm vm, int[] s) {
    if (s[1] != TIMES || s[0] > 9 || s[2] > 9) throw new IllegalArgumentException("unsupported expression");
    Interpreter.run(vm, EQUALS, CODE, new Object[]{0, 1, 2, 3, 4, 0, 0, s, SPACE});
  }

  // Three 3x5 monochrome glyphs, one octal digit per row. The cursor is deliberately invisible.
  private static final int[] GLYPH = {
      075557, 026227, 071747, 071717, 055711, 074717, 074757, 071111, 075757, 075717, 005250, 0
  };

  private static long pixels(int[] s) {
    return ((long) GLYPH[s[0]] << 30) | ((long) GLYPH[s[1]] << 15) | GLYPH[s[2]];
  }

  private static void check(boolean ok) {
    if (!ok) throw new AssertionError();
  }

  private static void verify(int[] state, Snapshot answer, long frame) {
    check(save(state).equals(answer));
    check(pixels(state) == frame);
  }

  private static void expectMismatch(int[] state, Snapshot answer, long frame) {
    try { verify(state, answer, frame); } catch (AssertionError expected) { return; }
    throw new AssertionError("missed a wrong answer or frame");
  }

  private static void branch(Vm vm, Snapshot saved, int digit, int expected, long frame) {
    int[] state = saved.restore();
    insert(vm, state, digit);
    check(save(state).equals(new Snapshot(7, TIMES, digit, 3, 3)));
    evaluate(vm, state);
    Snapshot answer = new Snapshot(expected / 10, expected % 10, SPACE, 2, 4);
    verify(state, answer, frame);
    Snapshot wrong = new Snapshot(expected / 10, expected % 10 + 1, SPACE, 2, 4);
    expectMismatch(state, wrong, frame);
    expectMismatch(state, answer, pixels(wrong.restore()));
  }

  private static void refuse(Runnable action) {
    try { action.run(); } catch (IllegalArgumentException expected) { return; }
    throw new AssertionError("accepted unsupported operation");
  }

  private static void exercise(Vm vm, boolean measure) {
    int[] source = {SPACE, SPACE, SPACE, 0, 0};
    insert(vm, source, 7);
    insert(vm, source, TIMES);
    Snapshot saved = save(source);
    check(saved.equals(new Snapshot(7, TIMES, SPACE, 2, 2)));
    for (int round = 0; round < 3; round++) {
      branch(vm, saved, 6, 42, 055711_71747_00000L);
      branch(vm, saved, 8, 56, 074717_74757_00000L);
      branch(vm, saved, 8, 56, 074717_74757_00000L);
      branch(vm, saved, 6, 42, 055711_71747_00000L);
    }
    check(save(source).equals(saved));
    for (int digit : new int[]{6, 8}) {
      int[] lost = saved.restore();
      lost[CURSOR] = 0;
      expectMismatch(lost, saved, pixels(source));
      insert(vm, lost, digit);
      check(save(lost).equals(new Snapshot(digit, 7, TIMES, 1, 3)));
      refuse(() -> evaluate(vm, lost));
    }
    for (int opcode : new int[]{0x6e, 0x71, 0x74, 0x1d, 0x67}) // calls, monitor-enter, sput
      refuse(() -> program(0x054b, 0x0007, opcode, 0));
    refuse(() -> program(0x2535, -2));
    refuse(() -> program(0x2535, 1));
    System.out.println("3 rounds AB/BA: 42 and 56. Wrong pixels, lost cursor and unsafe code detected.");
    if (measure) {
      Benchmark.measure("snapshot", () -> save(source));
      Benchmark.measure("restore", saved::restore);
    }
  }

  // Keep the optional allocation counter out of the correctness check.
  private static final class Benchmark {
    // Keep each batch live. Count this thread's allocations, excluding the array holding the results.
    private static volatile Object[] retained;
    private static void measure(String name, Supplier<Object> op) {
      if (!(ManagementFactory.getThreadMXBean() instanceof ThreadMXBean threads)
          || !threads.isThreadAllocatedMemorySupported() || !threads.isThreadAllocatedMemoryEnabled())
        throw new UnsupportedOperationException("thread allocation counts unavailable");
      int n = 32768;
      long[] ns = new long[9], bytes = new long[9];
      for (int batch = -5; batch < ns.length; batch++) {
        Object[] output = new Object[n];
        long before = threads.getCurrentThreadAllocatedBytes(), start = System.nanoTime();
        for (int i = 0; i < n; i++) output[i] = op.get();
        long duration = System.nanoTime() - start, used = threads.getCurrentThreadAllocatedBytes() - before;
        retained = output;
        if (batch >= 0) {
          ns[batch] = duration;
          bytes[batch] = used;
        }
      }
      Arrays.sort(ns);
      Arrays.sort(bytes);
      System.out.printf(Locale.ROOT, "%s median %.1f ns/op, %.1f allocated B/op (20 B payload)%n",
          name, (double) ns[4] / n, (double) bytes[4] / n);
    }
  }

  public static void main(String[] args) {
    if (args.length != 0 && (args.length != 1 || !args[0].equals("--measure")))
      throw new IllegalArgumentException("usage: RollbackTest [--measure]");
    Vm vm = new Vm(List.of(INSERT, EQUALS), "fixture");
    try { exercise(vm, args.length != 0); } finally { vm.threads.close(); }
  }
}
