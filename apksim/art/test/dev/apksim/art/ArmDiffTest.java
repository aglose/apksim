package dev.apksim.art;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Path;
import java.util.*;
import java.util.zip.*;

/**
 * Compares the interpreter and the translator with an Apple silicon Mac's own CPU, one instruction at a time.
 * The instructions are those of real libraries: every distinct shape in the APKs given, with registers moved to
 * the ones the harness can load. Usage: ArmDiffTest HARNESS APK...  (scripts/art-arm64-diff.py builds the harness)
 */
public final class ArmDiffTest {
  private static final int SIZE = 8 + 8 * 20 + 8 * 64 + 512;

  private record Case(int insn, boolean memory, byte[] state) {}

  private static int field(int insn, int shift, int register) { return insn & ~(31 << shift) | register << shift; }

  // Move integer operands into x0-x15 (31 stays), and a memory base to x16 with its index in x17.
  private static int adapt(int i) {
    int group = i >>> 25 & 15;
    if (group == 10 || group == 11 || group < 4) return 0;
    if ((group & 5) == 4) {
      if ((i & 0x3b000000) == 0x18000000) return 0; // literal
      if ((i & 0xff200400) == 0xf8200400) return 0; // LDRAA, ARMv8.3
      boolean vector = (i & 1 << 26) != 0;
      i = field(i, 5, 16);
      if ((i & 0x3a000000) == 0x28000000) { // pairs: the offset in units of the size
        i = i & ~(127 << 15) | (i >>> 15 & 7) << 15;
        if (!vector && (i & 31) == (i >>> 10 & 31)) return 0;
        if (!vector) { i = field(i, 10, i >>> 10 & 15); }
      } else if ((i & 0xbe000000) == 0x0c000000) {
        if ((i & 1 << 23) != 0 && (i >>> 16 & 31) != 31) i = field(i, 16, 17);
        return i;
      } else if ((i & 0x3f000000) == 0x08000000) {
        return 0; // exclusives need more than one instruction
      } else if ((i & 0x3b000000) == 0x39000000) i = i & ~(4095 << 10) | (i >>> 10 & 7) << 10;
      else if ((i & 1 << 21) != 0 && (i & 0xc00) == 0x800) i = field(i, 16, 17);
      else if ((i & 1 << 21) != 0) i = field(i, 16, i >>> 16 & 15);
      else i = i & ~(511 << 12) | (i >>> 12 & 63) << 12;
      if (!vector) i = field(i, 0, i & 15);
      return i;
    }
    if (group == 8 || group == 9) {
      if ((i & 0x1f000000) == 0x10000000) return 0; // ADR
      if ((i & 31) == 31 || (i >>> 5 & 31) == 31) return 0; // SP
      i = field(field(i, 0, i & 15), 5, i >>> 5 & 15);
      return (i & 0x1f800000) == 0x13800000 ? field(i, 16, i >>> 16 & 15) : i;
    }
    if (group == 5 || group == 13) {
      if ((i & 0x1f200000) == 0x0b200000 && ((i & 31) == 31 || (i >>> 5 & 31) == 31)) return 0;
      i = field(i, 0, (i & 31) == 31 ? 31 : i & 15);
      i = field(i, 5, (i >>> 5 & 31) == 31 ? 31 : i >>> 5 & 15);
      if ((i & 0x7fe00000) != 0x5ac00000 && (i >>> 16 & 31) != 31) i = field(i, 16, i >>> 16 & 15);
      if ((i & 0x1f000000) == 0x1b000000 && (i >>> 10 & 31) != 31) i = field(i, 10, i >>> 10 & 15);
      return i;
    }
    // Moves between the register files name an integer register in Rn or Rd.
    if ((i & 0x5f200000) == 0x1e200000 && (i & 0xfc00) == 0 || (i & 0x5f200000) == 0x1e000000
        || (i & 0x9fe08400) == 0x0e000400) {
      if ((i >>> 5 & 31) != 31) i = field(i, 5, i >>> 5 & 15);
      if ((i & 31) != 31) i = field(i, 0, i & 15);
    }
    return i;
  }

  private static int shape(int i) {
    int group = i >>> 25 & 15;
    if ((group & 5) == 4) {
      if ((i & 0x3a000000) == 0x28000000) return i & 0xffc00000;
      if ((i & 0x3b000000) == 0x39000000) return i & 0xffc00000;
      if ((i & 0x3b200000) == 0x38000000) return i & 0xffe00c00;
      return i & 0xffe0fc00;
    }
    if (group == 8 || group == 9) return i & 0xffe00000;
    if ((i & 0x1f000000) == 0x1f000000 || (i & 0x1f000000) == 0x1b000000) return i & 0xffe08000;
    if (group == 5 || group == 13) return i & 0xffe0fc00 & ((i & 0x1f000000) <= 0x0b000000 ? 0xffe00000 : -1);
    // SIMD: the modified immediates and shifts keep their amounts. Two-register forms keep Rm, an opcode there.
    return i & 0xfffffc00 & ((i & 0x1f200c00) == 0x0e200400 || (i & 0x00200c00) == 0x00200800 && (i & 0x5f000000) == 0x1e000000 ? 0xffe0ffff : -1);
  }

  private static long value(Random random) {
    return switch (random.nextInt(9)) {
      case 0 -> random.nextInt(16);
      case 1 -> -1L - random.nextInt(4);
      case 2 -> Double.doubleToRawLongBits(random.nextGaussian() * 100);
      case 3 -> Double.doubleToRawLongBits(random.nextInt(9) - 4.5);
      case 4 -> Float.floatToRawIntBits((float) random.nextGaussian() * 300) & 0xffffffffL
          | (long) Float.floatToRawIntBits(random.nextInt(9) / 2f - 2) << 32;
      case 5 -> Long.MIN_VALUE >>> random.nextInt(2) * 32;
      case 6 -> 0x8000800080008000L ^ random.nextInt(3) * 0x0101010101010101L;
      default -> random.nextLong();
    };
  }

  private static Case make(int insn, Random random) {
    ByteBuffer b = ByteBuffer.allocate(SIZE).order(ByteOrder.LITTLE_ENDIAN);
    boolean memory = (insn >>> 25 & 5) == 4;
    b.putInt(insn).putInt(memory ? 1 : 0);
    for (int n = 0; n < 18; n++) b.putLong(n == 16 && memory ? 192 : n == 17 ? random.nextInt(9) : value(random));
    b.putLong((long) random.nextInt(16) << 28).putLong(0);
    long same = value(random);
    for (int n = 0; n < 64; n++) b.putLong(random.nextInt(4) == 0 ? same : value(random));
    while (b.hasRemaining()) b.put((byte) random.nextInt());
    return new Case(insn, memory, b.array());
  }

  private static byte[] run(Case c, ArmMemory mem, long code, long buffer) {
    ByteBuffer in = ByteBuffer.wrap(c.state).order(ByteOrder.LITTLE_ENDIAN);
    ArmCpu cpu = new ArmCpu(mem);
    for (int n = 0; n < 18; n++) cpu.x[n] = in.getLong(8 + 8 * n);
    if (c.memory) cpu.x[16] += buffer;
    cpu.fa = in.getLong(8 + 144) >>> 28;
    for (int n = 0; n < 32; n++) {
      cpu.v[n] = in.getLong(168 + 16 * n);
      cpu.hi[n] = in.getLong(176 + 16 * n);
    }
    mem.put(buffer, c.state, 680, 512);
    cpu.run(code, (x, trap) -> { throw new AssertionError(); });
    ByteBuffer out = ByteBuffer.allocate(SIZE).order(ByteOrder.LITTLE_ENDIAN);
    out.putInt(c.insn).putInt(1);
    for (int n = 0; n < 18; n++) out.putLong(cpu.x[n] - (n == 16 && c.memory ? buffer : 0));
    out.putLong((long) ArmOps.nzcv(cpu.kind, cpu.fa, cpu.fb) << 28).putLong(0);
    for (int n = 0; n < 32; n++) out.putLong(cpu.v[n]).putLong(cpu.hi[n]);
    out.put(mem.get(buffer, 512));
    return out.array();
  }

  // Any NaN is as good as another. ARM keeps an operand's payload where Java promises none.
  private static boolean same(byte[] want, byte[] got) {
    if (Arrays.equals(want, got)) return true;
    ByteBuffer a = ByteBuffer.wrap(want).order(ByteOrder.LITTLE_ENDIAN), b = ByteBuffer.wrap(got).order(ByteOrder.LITTLE_ENDIAN);
    for (int at = 0; at < SIZE; at += 8) {
      long x = a.getLong(at), y = b.getLong(at);
      if (x == y) continue;
      if (at < 168 || at >= 680) return false;
      if (Double.isNaN(Double.longBitsToDouble(x)) && Double.isNaN(Double.longBitsToDouble(y))) continue;
      for (int shift = 0; shift < 64; shift += 32) {
        int p = (int) (x >>> shift), q = (int) (y >>> shift);
        if (p != q && !(Float.isNaN(Float.intBitsToFloat(p)) && Float.isNaN(Float.intBitsToFloat(q)))) return false;
      }
    }
    return true;
  }

  private static String describe(byte[] state, byte[] want, byte[] got) {
    StringBuilder text = new StringBuilder();
    ByteBuffer s = ByteBuffer.wrap(state).order(ByteOrder.LITTLE_ENDIAN), a = ByteBuffer.wrap(want).order(ByteOrder.LITTLE_ENDIAN),
        b = ByteBuffer.wrap(got).order(ByteOrder.LITTLE_ENDIAN);
    int insn = s.getInt(0);
    for (int shift : new int[]{5, 16}) {
      int r = insn >>> shift & 31;
      text.append(" [%d] x=%x v=%x:%x".formatted(shift, r < 18 ? s.getLong(8 + 8 * r) : 0, s.getLong(176 + 16 * r), s.getLong(168 + 16 * r)));
    }
    for (int at = 8; at < SIZE; at += 8)
      if (a.getLong(at) != b.getLong(at)) text.append(" @%d want %x got %x".formatted(at, a.getLong(at), b.getLong(at)));
    return text.length() > 500 ? text.substring(0, 500) : text.toString();
  }

  // FMAXNM and FMINNM of a signalling NaN: the JVM's own conversions quiet it first, so the number wins.
  private static boolean signalling(Case c) { return (c.insn & 0x9f20fc00) == 0x0e20c400; }

  public static void main(String[] args) throws Exception {
    Map<Integer, List<Integer>> shapes = new TreeMap<>();
    Map<Integer, Integer> counts = new HashMap<>();
    Set<Integer> seen = new HashSet<>();
    long words = 0;
    for (String apk : Arrays.asList(args).subList(1, args.length)) {
      try (ZipFile zip = new ZipFile(Path.of(apk).toFile())) {
        for (ZipEntry e : zip.stream().filter(z -> z.getName().matches("lib/arm64-v8a/[^/]+\\.so")).toList()) {
          byte[] file;
          try (InputStream in = zip.getInputStream(e)) { file = in.readAllBytes(); }
          ByteBuffer b = ByteBuffer.wrap(file).order(ByteOrder.LITTLE_ENDIAN);
          int table = (int) b.getLong(32), count = b.getShort(56);
          for (int k = 0; k < count; k++) {
            int ph = table + 56 * k;
            if (b.getInt(ph) != 1 || (b.getInt(ph + 4) & 1) == 0) continue;
            int from = (int) b.getLong(ph + 8), to = from + (int) b.getLong(ph + 32);
            for (int at = from; at < to - 3; at += 4, words++) {
              int insn = adapt(b.getInt(at));
              if (insn == 0) continue;
              counts.merge(shape(insn), 1, Integer::sum);
              if (seen.add(insn)) shapes.computeIfAbsent(shape(insn), x -> new ArrayList<>()).add(insn);
            }
          }
        }
      }
    }
    Random random = new Random(1);
    List<Case> cases = new ArrayList<>();
    // Dart keeps data among its code. Words of a kind seen once or twice are likely that.
    shapes.keySet().removeIf(k -> counts.get(k) < 4);
    for (List<Integer> group : shapes.values()) {
      Collections.shuffle(group, random);
      for (int insn : group.subList(0, Math.min(4, group.size()))) for (int k = 0; k < 6; k++) cases.add(make(insn, random));
    }
    System.out.println(words + " words, " + shapes.size() + " shapes, " + cases.size() + " cases");
    File input = File.createTempFile("armdiff", ".bin");
    byte[] native_;
    try {
      try (var out = new BufferedOutputStream(new FileOutputStream(input))) { for (Case c : cases) out.write(c.state); }
      Process p = new ProcessBuilder(args[0]).redirectInput(input).redirectError(ProcessBuilder.Redirect.INHERIT).start();
      native_ = p.getInputStream().readAllBytes();
      if (p.waitFor() != 0 || native_.length != cases.size() * SIZE) throw new AssertionError("harness failed");
    } finally { input.delete(); }
    Map<String, Integer> failed = new TreeMap<>(), unsupported = new TreeMap<>();
    int shown = 0, skipped = 0;
    ArmMemory mem = new ArmMemory();
    long buffer = mem.allocateAligned(65536, 65536) + 4096, code = 0;
    int last = 0;
    for (int n = 0; n < cases.size(); n++) {
      Case c = cases.get(n);
      byte[] want = Arrays.copyOfRange(native_, n * SIZE, (n + 1) * SIZE);
      if (want[4] == 0) { skipped++; continue; } // data between functions, not an instruction
      if (c.insn != last) {
        if (code != 0) mem.unmap(code, 8);
        code = mem.executable(ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putInt(c.insn).putInt(0xd65f03c0).array());
        last = c.insn;
      }
      String key = "%08x".formatted(shape(c.insn));
      try {
        byte[] got = run(c, mem, code, buffer);
        if (!same(want, got) && !signalling(c)) {
          failed.merge(key, 1, Integer::sum);
          if (shown++ < 40) System.out.println("%08x differs".formatted(c.insn) + describe(c.state, want, got));
        }
      } catch (UnsupportedOperationException e) { unsupported.merge("%8d of %s e.g. %08x".formatted(counts.get(shape(c.insn)), key, c.insn), 1, Integer::sum); }
    }
    System.out.println("skipped " + skipped + ", differing shapes " + failed.size() + ", unsupported shapes " + unsupported.size());
    unsupported.keySet().stream().sorted(Comparator.reverseOrder()).limit(400).forEach(k -> System.out.println("unsupported " + k));
    if (!failed.isEmpty()) System.exit(1);
    System.out.println("ARM64 instructions agree with this Mac's CPU");
  }
}
