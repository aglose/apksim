package dev.apksim.art;

import java.math.BigInteger;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Random;

/**
 * Whole functions, which translated code joins: calls, a longjmp, a switch, carry chains, runs of loads and stores.
 * Each runs often enough to change from the interpreter to translated code on the way. The answers are Java's.
 */
public final class ArmCallsTest {
  private static final ArmCpu.Trap UNEXPECTED = (c, target) -> { throw new AssertionError("trap " + target); };
  private static final int ROUNDS = 8000;
  private final ArmMemory mem = new ArmMemory();
  private final ArmCpu cpu = new ArmCpu(mem);
  private final long[] x = cpu.x;
  private final long stack = mem.allocate(1 << 20) + (1 << 20);

  private long code(int... words) {
    ByteBuffer buf = ByteBuffer.allocate(words.length * 4).order(ByteOrder.LITTLE_ENDIAN);
    for (int word : words) buf.putInt(word);
    return mem.executable(buf.array());
  }

  private void run(long entry, long... args) {
    x[31] = stack;
    System.arraycopy(args, 0, x, 0, args.length);
    cpu.run(entry, UNEXPECTED);
    eq(stack, x[31]);
  }

  private static void eq(long expected, long actual) {
    if (expected != actual) throw new AssertionError("expected 0x%x, got 0x%x".formatted(expected, actual));
  }

  /** sum(n) = n == 0 ? 0 : n + sum(n - 1), far deeper than calls nest in the JVM. */
  private void recursion() {
    long sum = code(0xb40000c0, 0xa9bf7be0, 0xd1000400, 0x97fffffd, 0xa8c17be1, 0x8b010000, 0xd65f03c0);
    for (int i = 0; i < ROUNDS; i++) {
      long n = i % 100 == 0 ? 20000 : i % 7;
      run(sum, n);
      eq(n * (n + 1) / 2, x[0]);
    }
  }

  /** The innermost of n calls puts the stack pointer back and branches into the first caller, as longjmp does. */
  private void jump() {
    long jump = code(0xa9bf7bfd, 0x910003f4, 0x100000b5, 0x94000007, 0xd2800020, 0xa8c17bfd, 0xd65f03c0, 0x91013400,
        0xa8c17bfd, 0xd65f03c0,
        0xa9be7bfd, 0xb40000c0, 0xd1000400, 0x97fffffd, 0xd2800040, 0xa8c27bfd, 0xd65f03c0, 0x9100029f, 0xd61f02a0);
    for (int i = 0; i < ROUNDS; i++) {
      run(jump, i % 100 == 0 ? 1000 : i % 9);
      eq(77, x[0]);
    }
  }

  /** A loop over a switch, whose computed branch leaves translated code and comes back. */
  private void cases() {
    long sw = code(0xd2800001, 0x10000103, 0xb4000220, 0xd1000400, 0xd28000a4, 0x9ac40805, 0x9b0480a5, 0x8b050c66,
        0xd61f00c0, 0x91000421, 0x17fffff8, 0xd2401c21, 0x17fffff6, 0xd37ff821, 0x17fffff4, 0xd1000c21, 0x17fffff2,
        0x93c11c21, 0x17fffff0, 0xaa0103e0, 0xd65f03c0);
    for (int i = 0; i < ROUNDS; i++) {
      long n = i < ROUNDS / 2 ? 4 : 5 + i % 50, r = 0;
      run(sw, n);
      while (n > 0) switch ((int) (--n % 5)) {
        case 0 -> r++;
        case 1 -> r ^= 0xff;
        case 2 -> r <<= 1;
        case 3 -> r -= 3;
        default -> r = Long.rotateRight(r, 7);
      }
      eq(r, x[0]);
    }
  }

  private static long bit(boolean b) { return b ? 1 : 0; }

  /** ADDS, ADCS, SUBS, SBCS in both widths, and every condition that reads their flags. */
  private void carry() {
    long carry = code(0xab020004, 0xba030025, 0x9a9f37e6, 0x9a9f77e7, 0x9a9f57e8, 0x9a9f17e9, 0x9a9f97ea, 0x9a9fb7eb,
        0x9a9fd7ec, 0xeb02000d, 0xfa03002e, 0x9a9f37ef, 0x9a9fa7f0, 0x2b020011, 0x3a030032, 0x9a9f37f3, 0x9a9f77f4,
        0x9a9f87f5, 0x9a9fc7f6, 0x9a9f57f7, 0xd65f03c0);
    Random random = new Random(11);
    long[] edge = {0, 1, -1, Long.MIN_VALUE, Long.MAX_VALUE, Integer.MAX_VALUE, Integer.MIN_VALUE, 0xffffffffL, 0x80000000L};
    BigInteger one = BigInteger.ONE, m64 = one.shiftLeft(64).subtract(one);
    for (int i = 0; i < 2 * ROUNDS; i++) {
      long[] n = new long[4];
      for (int j = 0; j < 4; j++) n[j] = random.nextInt(3) == 0 ? random.nextLong() : edge[random.nextInt(edge.length)];
      run(carry, n);
      BigInteger a = BigInteger.valueOf(n[1]).shiftLeft(64).or(BigInteger.valueOf(n[0]).and(m64));
      BigInteger b = BigInteger.valueOf(n[3]).shiftLeft(64).or(BigInteger.valueOf(n[2]).and(m64)), sum = a.add(b);
      long low = n[0] + n[2], high = sum.shiftRight(64).longValue();
      BigInteger ua = a.and(one.shiftLeft(128).subtract(one)), ub = b.and(one.shiftLeft(128).subtract(one));
      boolean c = ua.add(ub).bitLength() > 128, v = sum.bitLength() > 127;
      eq(low, x[4]);
      eq(high, x[5]);
      eq(bit(c), x[6]);
      eq(bit(v), x[7]);
      eq(bit(high < 0), x[8]);
      eq(bit(high == 0), x[9]);
      eq(bit(c && high != 0), x[10]);
      eq(bit(high < 0 == v), x[11]);
      eq(bit(high < 0 == v && high != 0), x[12]);
      eq(n[0] - n[2], x[13]);
      eq(a.subtract(b).shiftRight(64).longValue(), x[14]);
      eq(bit(ua.compareTo(ub) >= 0), x[15]);
      eq(bit(a.compareTo(b) < 0), x[16]);
      long w = (n[0] & 0xffffffffL) + (n[2] & 0xffffffffL), wide = (n[1] & 0xffffffffL) + (n[3] & 0xffffffffL) + (w >>> 32);
      long signed = (long) (int) n[1] + (int) n[3] + (w >>> 32);
      int top = (int) wide;
      c = wide >>> 32 != 0;
      v = signed != top;
      eq(w & 0xffffffffL, x[17]);
      eq(wide & 0xffffffffL, x[18]);
      eq(bit(c), x[19]);
      eq(bit(v), x[20]);
      eq(bit(!c || top == 0), x[21]);
      eq(bit(top == 0 || top < 0 != v), x[22]);
      eq(bit(top < 0), x[23]);
    }
  }

  /** 40 bytes a turn in all widths, over page borders, up to the last byte of a block, and onto themselves. */
  private void copy() {
    long copy = code(0xf9400429, 0xf9400028, 0xf9000409, 0xf9000008, 0x3940402a, 0x7940242b, 0xb940142c, 0x3900400a,
        0x7900240b, 0xb900140c, 0xa941a428, 0xa901a408, 0x9100a021, 0x9100a000, 0xf1000442, 0x54fffe21, 0xd65f03c0);
    int size = 65536 + 9 * 4096;
    long from = mem.allocate(size), to = mem.allocate(size);
    Random random = new Random(5);
    byte[] all = new byte[size];
    random.nextBytes(all);
    mem.put(from, all);
    for (int i = 0; i < ROUNDS / 8; i++) {
      int turns = 1 + random.nextInt(40), length = turns * 40;
      int at = i % 3 == 0 ? 65536 - random.nextInt(length) : i % 3 == 1 ? size - length : random.nextInt(size - length);
      mem.fill(to, size, 0);
      run(copy, to + at, from + at, turns);
      byte[] want = new byte[size];
      System.arraycopy(all, at, want, at, length);
      for (int j = at; j < at + length; j += 40) want[j + 17] = 0; // the byte that it leaves out
      if (!java.util.Arrays.equals(want, mem.get(to, size))) throw new AssertionError("copy of " + length + " at " + at);
    }
    // One turn past the end: the stores before the first bad one have happened, and that one has not.
    fault(() -> run(copy, to + size - 40, from + size - 80, 2));
    fault(() -> run(copy, to + size - 24, from, 1));
    eq(mem.read(from + 20, 4), mem.read(to + size - 4, 4));
    // Reads from the bytes just written.
    byte[] ripple = java.util.Arrays.copyOf(all, 800);
    for (int j = 0; j < 400; j += 40) {
      byte[] turn = java.util.Arrays.copyOfRange(ripple, j, j + 40);
      for (int k = 0; k < 40; k++) if (k != 17) ripple[j + 40 + k] = turn[k];
    }
    run(copy, from + 40, from, 10);
    if (!java.util.Arrays.equals(ripple, mem.get(from, 800))) throw new AssertionError("overlapping copy");
  }

  private static void fault(Runnable r) {
    try { r.run(); }
    catch (ArmMemory.Fault expected) { return; }
    throw new AssertionError("invalid memory access accepted");
  }

  /** A fault in a call in a call leaves the CPU as good as before. */
  private void faults() {
    long bad = code(0xa9bf7bfd, 0x94000003, 0xa8c17bfd, 0xd65f03c0, 0xa9bf7bfd, 0x94000003, 0xa8c17bfd, 0xd65f03c0,
        0xf9400000, 0x91000400, 0xd65f03c0);
    long good = mem.allocate(8);
    for (int i = 0; i < ROUNDS; i++) {
      mem.write(good, 8, i);
      run(bad, good);
      eq(i + 1, x[0]);
      if (i % 10 == 0) fault(() -> run(bad, 8));
      eq(0, cpu.depth);
    }
    // The same for an exception of the caller's own on its way out.
    long trap = code(0xa9bf7bfd, 0x94000003, 0xa8c17bfd, 0xd65f03c0, 0xd4000001, 0xd65f03c0);
    for (int i = 0; i < ROUNDS; i++) {
      x[31] = stack;
      try {
        cpu.run(trap, (c, target) -> { throw new IllegalStateException(); });
        throw new AssertionError("trap ignored");
      } catch (IllegalStateException expected) { eq(0, cpu.depth); }
    }
  }

  public static void main(String[] args) {
    ArmCallsTest test = new ArmCallsTest();
    test.recursion();
    test.jump();
    test.cases();
    test.carry();
    test.copy();
    test.faults();
    System.out.println("ARM64 calls, switches and carries passed");
  }
}
