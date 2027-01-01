package dev.apksim.art;

import java.util.Arrays;
import java.util.Random;

/**
 * The same code in a library's place, where cold instructions are decoded once and hot ones translated, and in memory that
 * the guest may write, where each is decoded again every time. Registers, memory and instruction counts must agree.
 */
public final class ArmLoopTest {
  private static final ArmCpu.Trap UNEXPECTED = (c, target) -> { throw new AssertionError("trap " + target); };
  private static final int RET = 0xd65f03c0, NZCV = 0xd53b4210; // mrs x16, nzcv
  private final ArmMemory mem = new ArmMemory();
  private final Random random = new Random(4217);
  private final long writable = ArmMemory.ANONYMOUS, data = mem.allocate(4096);
  private long image = ArmMemory.IMAGE_START + (16 << 20);

  private int bits(int n) { return random.nextInt(1 << n); }
  private int reg() { return bits(4); }
  /** A register, or now and then the zero register. */
  private int zr() { return bits(3) == 0 ? 31 : reg(); }
  private int three() { return zr() | zr() << 5 | zr() << 16; }
  private int wide() { return bits(1) << 31; }

  private int compare() {
    int sf = wide(), amount = bits(5) << 10;
    return sf | switch (bits(3)) {
      case 0, 1 -> 0x71000000 | bits(12) << 10 | bits(1) << 22 | reg() << 5 | zr();   // subs, cmp #imm
      case 2, 3 -> 0x6b000000 | amount | three();                                     // subs, cmp reg
      case 4 -> 0x72000000 | bits(4) << 10 | bits(5) << 16 | reg() << 5 | zr();       // ands, tst #imm
      case 5 -> 0x31000000 | bits(12) << 10 | reg() << 5 | zr();                      // adds
      case 6 -> 0x6a000000 | amount | bits(2) % 3 << 22 | three();                    // ands, tst reg
      default -> 0x2b000000 | amount | bits(2) % 3 << 22 | three();
    };
  }

  private int any() {
    int sf = wide(), size = bits(2);
    return switch (bits(5)) {
      case 0 -> sf | 0x11000000 | bits(1) << 30 | bits(13) << 10 | reg() << 5 | reg();
      case 1 -> sf | 0x12800000 | bits(1) << 21 | bits(16) << 5 | reg();              // movn
      case 2, 3 -> sf | 0x72800000 | bits(1) << 21 | bits(16) << 5 | reg();           // movk
      case 4 -> sf | 0x52800000 | bits(1) << 21 | bits(16) << 5 | zr();
      case 5 -> sf | 0x12000000 | bits(2) % 3 << 29 | bits(4) << 10 | bits(5) << 16 | reg() << 5 | reg();
      case 6, 7 -> sf | sf >>> 9 & 1 << 22 | 0x13000000 | bits(2) % 3 << 29 | bits(5) << 10 | bits(5) << 16 | zr() << 5 | zr();
      case 8, 9 -> sf | 0x0a000000 | bits(2) << 29 | bits(3) << 21 | bits(5) << 10 | three();
      case 10 -> sf | 0x0b000000 | bits(2) << 29 | bits(2) % 3 << 22 | bits(5) << 10 | three();
      case 11 -> sf | 0x0b204000 | bits(1) << 30 | bits(1) << 15 | bits(2) << 10 | zr() << 16 | reg() << 5 | reg();
      case 12, 13 -> sf | 0x1a800000 | bits(1) << 30 | bits(1) << 10 | bits(4) << 12 | three();
      case 14 -> sf | 0x7a400000 | bits(1) << 11 | bits(4) << 12 | zr() << 5 | zr() << 16 | bits(4);
      case 15 -> sf | 0x1b000000 | bits(1) << 15 | reg() << 10 | three();
      case 16 -> sf | 0x1ac02000 | bits(2) << 10 | three();
      case 17 -> bits(1) == 0 ? 0x9bc07c00 | three() : sf == 0 ? 0x5ac00800 | reg() << 5 | reg() : 0xdac00c00 | reg() << 5 | reg();
      case 18, 19 -> size << 30 | 0x39000000 | bits(1) << 22 | bits(6) << 10 | 20 << 5 | zr();
      case 20 -> size << 30 | 0x38000000 | bits(1) << 22 | bits(8) << 12 | 20 << 5 | zr(); // ldur, stur
      case 21 -> 0xb9800000 | bits(6) << 10 | 20 << 5 | zr();                              // ldrsw
      case 22 -> size << 30 | 0x38000400 | bits(1) << 11 | bits(1) << 22 | bits(4) << 12 | 20 << 5 | zr(); // writeback
      case 23 -> bits(1) << 31 | 0x28800000 | bits(1) << 24 | bits(1) << 22 | bits(3) << 15 | 7 << 10 | 20 << 5 | reg() % 7;
      case 24 -> bits(1) << 31 | 0x29000000 | bits(1) << 22 | bits(5) << 15 | 7 << 10 | 20 << 5 | reg() % 7;
      case 25 -> bits(1) << 30 | 0x3d000000 | bits(1) << 31 | bits(1) << 22 | bits(5) << 10 | 20 << 5 | bits(3);
      case 26 -> 0x3d800000 | bits(1) << 22 | bits(4) << 10 | 20 << 5 | bits(3);
      case 27 -> bits(1) << 30 | 0x2d000000 | bits(1) << 22 | bits(4) << 15 | 17 << 10 | 20 << 5 | bits(3);
      case 28 -> 0x1e200800 | bits(1) << 22 | bits(2) << 12 | (bits(3) | 8) << 16 | (bits(3) | 8) << 5 | bits(3); // of numbers: the JVM may give either NaN
      case 29 -> bits(1) << 30 | 0x0f000400 | bits(2) << 13 | bits(3) << 16 | bits(5) << 5 | bits(3);
      case 30 -> bits(1) << 30 | 0x0ea01c00 | reg() * 0x10020 | bits(3);
      default -> NZCV;
    };
  }

  private long[] run(int[] program, long at, long[] registers, byte[] memory) {
    ArmCpu cpu = new ArmCpu(mem);
    for (int i = 0; i < memory.length; i++) mem.write(data + i, 1, memory[i]);
    System.arraycopy(registers, 0, cpu.x, 0, 32);
    for (int i = 0; i < 32; i++) { cpu.v[i] = i < 8 ? registers[i] * 31 : (0x3f900000L + i << 32 | 0x3f900000 + 7 * i); cpu.hi[i] = ~registers[i]; }
    cpu.run(at, UNEXPECTED);
    long[] state = Arrays.copyOf(cpu.x, 98 + memory.length / 8);
    state[30] = 0;
    System.arraycopy(cpu.v, 0, state, 32, 32);
    System.arraycopy(cpu.hi, 0, state, 64, 32);
    state[96] = cpu.instructions;
    for (int i = 0; i < memory.length / 8; i++) state[98 + i] = mem.read(data + 8 * i, 8);
    return state;
  }

  private static byte[] bytes(int[] program) {
    var buf = java.nio.ByteBuffer.allocate(program.length * 4).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    for (int i : program) buf.putInt(i);
    return buf.array();
  }

  private void same(int[] program, int times) {
    byte[] code = bytes(program);
    mem.map(image, code, code.length, ArmMemory.READ | ArmMemory.EXEC);
    for (int i = 0; i < program.length; i++) mem.write(writable + 4 * i, 4, program[i]);
    for (int t = 0; t < times; t++) {
      long[] registers = new long[32];
      for (int i = 0; i < 32; i++) registers[i] = bits(2) == 0 ? bits(2) - 2 : random.nextLong();
      registers[20] = data + 1024;
      registers[31] = data + 4096;
      byte[] memory = new byte[2048];
      random.nextBytes(memory);
      long[] want = run(program, writable, registers, memory), got = run(program, image, registers, memory);
      int i = Arrays.mismatch(want, got);
      if (i >= 0) throw new AssertionError("run %d: %d is 0x%x, not 0x%x\n%s".formatted(t, i, got[i], want[i],
          program.length > 200 ? "" : Arrays.stream(program).mapToObj("%08x"::formatted).toList()));
    }
    mem.unmap(image, code.length);
  }

  /** Every condition after every kind of comparison, taken and not. */
  private void conditions() {
    int[] program = new int[20_002];
    int n = 0;
    for (int i = 0; n < program.length - 2; i++) {
      program[n++] = compare();
      program[n++] = 0x54000000 | 2 << 5 | i & 15; // over the next one
      program[n++] = 0x11000400 | i % 16 * 33;     // add w, w, #1
      program[n++] = NZCV;
      program[n++] = 0xca100210 | 17 << 16 | 17;   // eor x17, x16, x17
    }
    program[program.length - 2] = 0xd503201f;
    program[program.length - 1] = RET;
    same(program, 40);
  }

  private void anything() {
    for (int round = 0; round < 400; round++) {
      int[] program = new int[round % 20 == 0 ? 2100 : 40];
      for (int i = 0; i < program.length - 1; i++) {
        program[i] = any();
        // Bring the base back, which writeback moves.
        if (i % 16 == 15) program[i] = 0x910002b4; // mov x20, x21
      }
      program[0] = 0xaa1403f5; // mov x21, x20
      if (program.length > 1030) { // a comparison and its branch on two pages
        program[1023] = compare();
        program[1024] = 0x54000040 | bits(4);
      }
      program[program.length - 1] = RET;
      same(program, 5);
    }
  }

  /** Loops, calls and jumps through a register go on inside the interpreter's loop. */
  private void jumps() {
    same(new int[]{
        0xaa1e03f3,             // mov x19, x30
        0xd2806400,             // mov x0, #800
        0x94000007,             // bl +7
        0xf1000400, 0x54ffffc1, // subs x0, x0, #1; b.ne -2
        0xb4000040, 0x91000421, // cbz x0, +2; add x1, x1, #1
        0xaa1303fe, RET,        // mov x30, x19; ret
        0x8b000042, 0x36000040, 0x91000463, RET}, 12); // add x2, x2, x0; tbz w0, #0, +2; add x3, x3, #1; ret
  }

  private long answer(long at) {
    ArmCpu cpu = new ArmCpu(mem);
    cpu.run(at, UNEXPECTED);
    return cpu.x[0];
  }
  private static void eq(long expected, long actual) {
    if (expected != actual) throw new AssertionError("expected 0x%x, got 0x%x".formatted(expected, actual));
  }

  /** Decoded code must go when the code does. */
  private void changes() {
    if (ArmBlocks.THRESHOLD == 1) return; // a translation stays until its library is unmapped
    for (int value = 1; value < 5; value++) {
      byte[] code = bytes(new int[]{0x52800000 | value << 5, RET}); // mov w0, #value
      mem.map(image, code, code.length, ArmMemory.READ | ArmMemory.EXEC);
      eq(value, answer(image));
      mem.trim();
      eq(value, answer(image));
      mem.protect(image, image + 4096, ArmMemory.READ | ArmMemory.WRITE);
      mem.write(image, 4, 0x52800000 | value + 100 << 5);
      mem.protect(image, image + 4096, ArmMemory.READ | ArmMemory.EXEC);
      eq(value + 100, answer(image));
      mem.unmap(image, code.length);
    }
  }

  /** A fault names the instruction that caused it, on whichever page the loop had got to. */
  private void faults() {
    int[] program = new int[1100];
    Arrays.fill(program, 0xd503201f);
    program[1050] = 0xf9400001; // ldr x1, [x0]
    program[1099] = RET;
    byte[] code = bytes(program);
    mem.map(image, code, code.length, ArmMemory.READ | ArmMemory.EXEC);
    ArmCpu cpu = new ArmCpu(mem);
    try {
      cpu.run(image, UNEXPECTED);
      throw new AssertionError("a null pointer was read");
    } catch (IllegalArgumentException expected) {
      if (cpu.exact) eq(image + 4 * 1050, cpu.at());
    }
    mem.unmap(image, code.length);
  }

  public static void main(String[] args) {
    ArmLoopTest test = new ArmLoopTest();
    test.mem.protect(test.writable, test.writable + (1 << 20), ArmMemory.READ | ArmMemory.WRITE | ArmMemory.EXEC);
    test.jumps();
    test.conditions();
    test.anything();
    test.changes();
    test.faults();
    System.out.println("ARM64 loop checks passed");
  }
}
