package dev.apksim.art;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Hot ARM64 code gets a JVM method of its own from another thread, with the same answers before, during and after. */
public final class ArmHotTest {
  private static final ArmCpu.Trap UNEXPECTED = (c, target) -> { throw new AssertionError("trap " + target); };

  private static long code(ArmMemory mem, int... words) {
    ByteBuffer buf = ByteBuffer.allocate(4 + words.length * 4).order(ByteOrder.LITTLE_ENDIAN);
    for (int word : words) buf.putInt(word);
    buf.putInt(0xd65f03c0); // RET
    return mem.executable(buf.array());
  }

  private static void eq(long expected, long actual) {
    if (expected != actual) throw new AssertionError("expected 0x%x, got 0x%x".formatted(expected, actual));
  }

  private static boolean translated(ArmMemory mem, long pc) {
    ArmBlocks.Page page = mem.blocks.known(pc);
    ArmBlocks.Entry e = page == null ? null : page.entry((int) (pc >>> 2) & ArmLoop.WORDS - 1);
    return e != null && e.code != null;
  }

  /** A busy translator must not let the branch count wrap, and adjacent rows must not share a direct call. */
  private static void page() {
    ArmMemory mem = new ArmMemory();
    long pc = mem.executable(new byte[4096]);
    ArmBlocks blocks = mem.blocks;
    ArmBlocks.Page page = blocks.page(pc);
    for (int i = 0; i < 100000; i++) page.increment(31, page.hits(31));
    eq(Math.min(100000, ArmBlocks.THRESHOLD), page.hits(31));
    eq(0, page.hits(32));
    ArmBlocks.Entry left = blocks.link(pc + 31 * 4), right = blocks.link(pc + 32 * 4);
    if (left == null || right == null || left == right) throw new AssertionError("missing or shared direct call");
    left.code = new ArmBlocks.Code() {
      @Override long run(ArmCpu cpu, int entry) { throw new AssertionError(); }
    };
    mem.trim();
    if (page.entry(31) != left || page.entry(32) != right) throw new AssertionError("lost a direct call at idle");
    blocks.discard(pc + 31 * 4, pc + 32 * 4);
    eq(0, page.hits(31));
    if (left.code != null || page.entry(31) != null || page.entry(32) != right)
      throw new AssertionError("discarded the wrong direct call");
  }

  /** The guest goes on while a thread of the engine's translates, and changes over between two blocks. */
  private static void background() throws InterruptedException {
    ArmMemory mem = new ArmMemory();
    ArmCpu cpu = new ArmCpu(mem);
    long[] x = cpu.x;
    // MOV X1, #0; loop: STR X1, [X2]; LDR X3, [X2]; ADD X1, X3, X0; SUBS X0, X0, #1; B.NE loop
    long sum = code(mem, 0xd2800001, 0xf9000041, 0xf9400043, 0x8b000061, 0xf1000400, 0x54ffff81);
    long buffer = mem.allocate(8), end = System.nanoTime() + 20_000_000_000L;
    int after = 0;
    for (int round = 1; after < 50; round++) {
      boolean translated = translated(mem, sum + 4);
      if (translated) after++;
      else if (System.nanoTime() > end) throw new AssertionError("never translated, after " + round + " rounds");
      long n = 1 + round % 200;
      x[0] = n;
      x[2] = buffer;
      cpu.run(sum, UNEXPECTED);
      eq(n * (n + 1) / 2, x[1]);
      eq(0, x[0]);
      if (!translated && !translated(mem, sum + 4)) eq(2 + 5 * n, cpu.instructions);
    }
    if (ArmBlocks.THRESHOLD >= 100 && Thread.getAllStackTraces().keySet().stream().noneMatch(t -> t.getName().equals("apksim-arm-translator")))
      throw new AssertionError("not translated in the background");
  }

  public static void main(String[] args) throws Exception {
    page();
    background();
    System.out.println("ARM64 code translated in the background runs alike");
  }
}
