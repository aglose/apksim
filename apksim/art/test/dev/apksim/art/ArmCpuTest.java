package dev.apksim.art;

import java.math.BigInteger;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Random;
import java.util.concurrent.atomic.AtomicReference;

/** AArch64 instruction vectors. No host assembler, external binaries or JNI are required. */
public final class ArmCpuTest {
  private static final ArmCpu.Trap UNEXPECTED = (c, target) -> { throw new AssertionError("trap " + target); };
  private final ArmMemory mem = new ArmMemory();
  private final ArmCpu cpu = new ArmCpu(mem);
  private final long[] x = cpu.x;

  private long code(int... words) {
    ByteBuffer buf = ByteBuffer.allocate(4 + words.length * 4).order(ByteOrder.LITTLE_ENDIAN);
    for (int word : words) buf.putInt(word);
    buf.putInt(0xd65f03c0); // RET
    return mem.executable(buf.array());
  }

  private static void eq(long expected, long actual) {
    if (expected != actual) throw new AssertionError("expected 0x%x, got 0x%x".formatted(expected, actual));
  }

  private void arithmetic() {
    // ADDS W, carry/overflow materialization and ADC. SUBS X followed by unsigned and signed conditions.
    long flags = code(0x2b010002, 0x1a9f37e3, 0x1a9f77e4, 0x1a1f03e5, 0xeb010006, 0x9a9f37e7, 0x9a9fa7e8);
    // UMULH, UDIV, SDIV, RORV, REV16, SMULL
    long math = code(0x9bc17c09, 0x9ac1080a, 0x9ac10c0b, 0x9ac12c0c, 0x5ac0042d, 0x9b217c0e);
    // Logical immediate, UBFX, SBFIZ, BFI, EXTR
    long bits = code(0x92089c02, 0x53076403, 0x93744004, 0xb3783001, 0x93c12c05);
    Random random = new Random(8927);
    long[] boundary = {0, -1, 1, 2147483647, Integer.MIN_VALUE, Long.MIN_VALUE, Long.MAX_VALUE};
    BigInteger mask = BigInteger.ONE.shiftLeft(64).subtract(BigInteger.ONE);
    for (int i = 0; i < 1024; i++) {
      long a = x[0] = i < 49 ? boundary[i / 7] : random.nextLong();
      long b = x[1] = i < 49 ? boundary[i % 7] : random.nextLong();
      cpu.run(flags, UNEXPECTED);
      long sum = (a & 0xffffffffL) + (b & 0xffffffffL);
      eq(sum & 0xffffffffL, x[2]);
      eq(sum >>> 32, x[3]);
      eq((long)(int)a + (int)b == (int)sum ? 0 : 1, x[4]);
      eq(x[3], x[5]);
      eq(a - b, x[6]);
      eq(Long.compareUnsigned(a, b) >= 0 ? 1 : 0, x[7]);
      eq(a < b ? 1 : 0, x[8]);
      cpu.run(math, UNEXPECTED);
      eq(BigInteger.valueOf(a).and(mask).multiply(BigInteger.valueOf(b).and(mask)).shiftRight(64).longValue(), x[9]);
      eq(b == 0 ? 0 : Long.divideUnsigned(a, b), x[10]);
      eq(b == 0 ? 0 : a / b, x[11]);
      eq(Long.rotateRight(a, (int)b), x[12]);
      eq(Integer.toUnsignedLong(Integer.rotateRight(Integer.reverseBytes((int)b), 16)), x[13]);
      eq((long)(int)a * (int)b, x[14]);
      cpu.run(bits, UNEXPECTED);
      eq(a & 0xff00ff00ff00ff00L, x[2]);
      eq(a >>> 7 & 0x7ffff, x[3]);
      eq(a << 47 >> 35, x[4]);
      long merged = (b & ~0x1fff00L) | ((a & 0x1fff) << 8);
      eq(merged, x[1]);
      eq(a << 53 | merged >>> 11, x[5]);
    }
  }

  private void memory() {
    long buffer = x[0] = mem.allocate(8);
    x[1] = 1;
    x[2] = 128;
    // STRB [X0,X1], LDRSB X, LDRSB W, pre-index LDRB, post-index STR, LDURB
    cpu.run(code(0x38216802, 0x38a1c803, 0x38e1c804, 0x38401c05, 0xb8004403, 0x385ff006), UNEXPECTED);
    eq(buffer + 5, x[0]);
    eq(-128, x[3]);
    eq(0xffffff80L, x[4]);
    eq(128, x[5]);
    eq(255, x[6]);
  }

  private void control() {
    // Sum 8 ... 1 via SUBS and a backward B.NE.
    cpu.run(code(0xd2800004, 0xd2800103, 0x8b030084, 0xf1000463, 0x54ffffc1), UNEXPECTED);
    eq(36, x[4]);
    eq(27, cpu.instructions);
    cpu.tls = mem.allocate(64);
    long sp = x[31] = mem.allocate(128) + 128;
    x[7] = 0x7000000cL;
    x[0] = 0;
    // Save frame, BLR x7, SVC #1, read TPIDR_EL0 and restore frame.
    cpu.run(code(0xa9bf7bfd, 0xd63f00e0, 0xd4000021, 0xd53bd043, 0xa8c17bfd), (c, address) -> {
      eq(c.x[0]++ == 0 ? x[7] : 0x70fffff0L, address);
      eq(sp - 16, c.x[31]);
    });
    eq(2, x[0]);
    eq(cpu.tls, x[3]);
    eq(sp, x[31]);
    try {
      cpu.run(code(0), UNEXPECTED);
      throw new AssertionError("UDF was accepted");
    } catch (UnsupportedOperationException expected) {
      if (!expected.getMessage().contains("0x00000000")) throw expected;
    }
  }

  private void vectors() {
    x[8] = 7;
    cpu.v[0] = Double.doubleToRawLongBits(2);
    // SCVTF, FMUL, FMOV immediate, FMADD, FCVT, FCVTZS, FCMP and CSEL.
    cpu.run(code(0x9e620101, 0x1e600820, 0x1e6f1002, 0x1f420023, 0x1e624064, 0x1e380085,
        0x1e202088, 0x9a9fc106), UNEXPECTED);
    eq(Double.doubleToRawLongBits(24.5), cpu.v[3]);
    eq(Float.floatToRawIntBits(24.5f), cpu.v[4]);
    eq(24, x[5]);
    eq(7, x[6]);

    // MSR FPCR,X0, FRINTI D1,D0, FRINTX D2,D0, MRS X3,FPSR. Change mode on the same code.
    long round = code(0xd51b4400, 0x1e67c001, 0x1e674002, 0xd53b4423);
    cpu.v[0] = Double.doubleToLongBits(-1.25);
    for (int mode = 3; mode >= 0; mode--) {
      x[0] = mode << 22;
      cpu.run(round, UNEXPECTED);
      eq(Double.doubleToLongBits(mode == 2 ? -2 : -1), cpu.v[1]);
      eq(cpu.v[1], cpu.v[2]);
      eq(16, x[3]);
    }

    x[0] = mem.allocate(32);
    for (int i = 0; i < 4; i++) mem.write(x[0] + i * 4, 4, i - 2);
    x[1] = 1;
    // DUP W across four lanes, ADD, SMAX with zero, ADDV and STR Q.
    cpu.run(code(0x3dc00001, 0x4e040c22, 0x4ea28423, 0x6f00e404, 0x4ea46463, 0x4eb1b865, 0x3d800003), UNEXPECTED);
    eq(3, cpu.v[5]);
    eq(0, mem.read(x[0], 8));
    eq(0x200000001L, mem.read(x[0] + 8, 8));

    for (int i = 0; i < 4; i++) mem.write(x[0] + i * 8, 8, i + 1);
    long dest = x[1] = mem.allocate(32);
    cpu.run(code(0x4c408c00, 0x4c9fac20), UNEXPECTED); // LD2, ST1 post-index
    eq(dest + 32, x[1]);
    eq(3, mem.read(dest + 8, 8));
    eq(2, mem.read(dest + 16, 8));
    // FMLA v0.2s = -1 + 2*2, EXT by eight bytes, LD1R
    cpu.run(code(0x0f07f600, 0x0f026401, 0x0e21cc20, 0x6e004002, 0x4d40cc03), UNEXPECTED);
    eq(0x4040000040400000L, cpu.v[0]);
    eq(0, cpu.v[2]);
    eq(cpu.v[0], cpu.hi[2]);
    eq(1, cpu.hi[3]);

    cpu.v[0] = Long.MAX_VALUE;
    cpu.hi[0] = 5;
    cpu.hi[1] = -1;
    cpu.run(code(0x5ef1b801), UNEXPECTED); // ADDP D1, V0.2D
    eq(Long.MIN_VALUE + 4, cpu.v[1]);
    eq(0, cpu.hi[1]);

    // USRA adds each shifted unsigned source lane to the old destination, without
    // carrying between lanes. Shifting by the lane width leaves no unsigned bits.
    cpu.v[3] = 0xffff000100010002L;
    cpu.hi[3] = 0x800100007ffe0000L;
    cpu.v[4] = -1;
    cpu.hi[4] = 0x0000000100000002L;
    cpu.run(code(0x6f301464), UNEXPECTED); // USRA V4.4S, V3.4S, #16
    eq(0x0000fffe00000000L, cpu.v[4]);
    eq(0x0000800200008000L, cpu.hi[4]);
    cpu.v[0] = cpu.v[1] = -2;
    cpu.hi[0] = cpu.hi[1] = 7;
    cpu.run(code(0x4f401400, 0x6f401421), UNEXPECTED); // SSRA V0.2D, V0.2D, #64 and USRA V1.2D, V1.2D, #64
    eq(-3, cpu.v[0]);
    eq(7, cpu.hi[0]);
    eq(-2, cpu.v[1]);
    eq(7, cpu.hi[1]);
    // Unsigned integer conversion, widen the high half, then narrow into both halves.
    cpu.v[0] = -1;
    cpu.hi[0] = 0x8000000000000002L;
    cpu.run(code(0x6e21d800, 0x4e617801, 0x0e616822, 0x4e616822, 0x6ea1b843, 0x6ea2e404,
        0x6e22e405), UNEXPECTED);
    eq(0x8000000000000002L, cpu.v[3]);
    eq(cpu.v[3], cpu.hi[3]);
    eq(-1, cpu.v[4]);
    eq(0, cpu.hi[4]);
    eq(-1, cpu.hi[5]);
    // LD1/ST1 single lanes and post-index immediates leave the other lanes intact.
    cpu.hi[0] = -1;
    x[1] = dest;
    mem.write(x[0], 4, 0x12345678);
    cpu.run(code(0x4d400400, 0x4d9f0420, 0x0d409001, 0x0d9f9021), UNEXPECTED);
    eq(0xffffffffffff78ffL, cpu.hi[0]);
    eq(0x1234567878L, mem.read(dest, 5));
    eq(dest + 5, x[1]);
  }

  private void atomics() throws InterruptedException {
    long counter = x[1] = mem.allocate(8);
    // STXR fails after another writer changed the value.
    cpu.run(code(0x885f7c20, 0xd4000001, 0x88027c20), (c, address) -> {
      mem.write(counter, 4, 42);
    });
    eq(1, x[2]);
    eq(42, mem.read(counter, 4));
    mem.write(counter, 4, 0);
    // Mix LDADDAL with a retrying LDAXR / ADD / STLXR / CBNZ loop on the same counter.
    long lse = code(0xb8e00020);
    long retry = code(0x885ffc20, 0x11000400, 0x8802fc20, 0x35ffffa2);
    Thread[] workers = new Thread[4];
    AtomicReference<Throwable> failed = new AtomicReference<>();
    for (int n = 0; n < workers.length; n++) {
      long entry = n % 2 == 0 ? lse : retry;
      workers[n] = new Thread(() -> {
        try {
          ArmCpu worker = new ArmCpu(mem);
          worker.x[1] = counter;
          for (int i = 0; i < 1000; i++) {
            worker.x[0] = 1;
            worker.run(entry, UNEXPECTED);
          }
        } catch (Throwable problem) { failed.compareAndSet(null, problem); }
      });
      workers[n].start();
    }
    for (Thread t : workers) t.join();
    if (failed.get() != null) throw new AssertionError(failed.get());
    eq(4000, mem.read(counter, 4));
    x[0] = 4000;
    x[2] = counter;
    x[1] = 10;
    cpu.run(code(0x88e0fc41), UNEXPECTED); // CASAL W0,W1,[X2]
    eq(10, mem.read(counter, 4));
    eq(4000, x[0]);
  }

  public static void main(String[] args) throws Exception {
    ArmCpuTest test = new ArmCpuTest();
    test.arithmetic();
    test.memory();
    test.control();
    test.vectors();
    test.atomics();
    System.out.println("ARM64 CPU checks passed");
  }
}
