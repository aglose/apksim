package dev.apksim.art;

import dev.apksim.dex.DexFile;
import dev.apksim.dex.DexFile.MethodRef;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.concurrent.atomic.AtomicIntegerArray;

/**
 * Code coverage (--coverage DIR) of an instrumentation run: method and line hits of the selected classes, by the
 * lines their DEX debug info names, in the files the default engine writes ({@code dev.apksim.CoverageDump}).
 * Selected code stays interpreted. Everything else compiles as usual.
 */
final class TestCoverage {
  private final Path dir;
  private final List<String> packages;
  private final String universeKey;
  private final Map<String, ClassTrack> classes = new TreeMap<>(); // internalName -> ClassTrack

  static final class ClassTrack {
    final String internalName, kind, source, smap;
    final Map<String, MethodTrack> methods = new LinkedHashMap<>(); // name+desc -> MethodTrack

    ClassTrack(String internalName, String kind, String source, String smap) {
      this.internalName = internalName;
      this.kind = kind;
      this.source = source;
      this.smap = smap;
    }
  }

  static final class MethodTrack {
    final String name, desc;
    final int[] lines; // unique line numbers in order; slot 0 is method entry, slots 1..lines.length are line hits
    final int[] pcToSlot; // pc (code unit offset) -> slot index (1..lines.length), or -1
    final AtomicIntegerArray hits;

    MethodTrack(String name, String desc, int[] lines, int[] pcToSlot) {
      this.name = name;
      this.desc = desc;
      this.lines = lines;
      this.pcToSlot = pcToSlot;
      this.hits = new AtomicIntegerArray(1 + lines.length);
    }
  }

  /** An opcode DEX leaves unused. It stands where a line starts in a covered method's own copy of its code. */
  static final int MARK = 0x73;

  /**
   * A method whose lines are counted. The interpreter has no check for coverage: such a method's code has a mark at
   * each line's first instruction. Each frame restores its current instruction and re-arms the previous mark.
   * Its limit stays below any count, so it is never compiled and each invocation ends in {@link #left}.
   * A line that loops to itself counts once until another line runs.
   */
  static final class Covered extends DexMethod.Observed {
    private final MethodTrack track;
    private char[] code;

    Covered(DexClass owner, MethodKey key, int access, int code, MethodTrack track) {
      super(owner, key, access, code);
      this.track = track;
    }

    @Override synchronized char[] insns() {
      if (insns != null) return insns;
      code = read();
      if (track.lines.length == 0) return insns = code;
      char[] marked = code.clone();
      for (int pc = 0; pc < track.pcToSlot.length; pc++) if (track.pcToSlot[pc] > 0) marked[pc] = MARK;
      return insns = marked;
    }

    void left() { track.hits.incrementAndGet(0); }

    char[] line(char[] frame, int previous, int pc) {
      int slot = track.pcToSlot[pc];
      if (slot < 1 || (code[pc] & 255) == MARK) throw new IllegalArgumentException("unexpected coverage marker at " + pc);
      track.hits.incrementAndGet(slot);
      if (track.lines.length == 1) return code;
      // One private array per active frame, even in a recursive or concurrent invocation. Keeping
      // a complete copy per source line instead can exhaust the heap on large generated methods.
      if (previous < 0) frame = frame.clone();
      else frame[previous] = MARK;
      frame[pc] = code[pc];
      return frame;
    }
  }

  DexMethod method(DexClass owner, MethodKey key, int access, int code) {
    MethodTrack track = code == 0 ? null : track(owner.type, key.name, key.descriptor);
    return track == null ? new DexMethod(owner, key, access, code) : new Covered(owner, key, access, code, track);
  }

  /** Lines start at instructions the interpreter dispatches, or the mark would replace an operand. */
  private static int[] dispatched(DexFile dex, int code, int count, int[] slots) {
    char[] c = dex.units(code + 16, count, 1);
    int[] out = new int[count];
    Arrays.fill(out, -1);
    for (int pc = 0, carry = -1; pc < count; ) {
      int op = c[pc] & 255, high = c[pc] >>> 8, slot = slots[pc] > 0 ? slots[pc] : carry;
      if (op == 0 && high != 0) break; // the payloads of switches and array literals end the code
      // The call before it reads a move-result, and the handler search a move-exception.
      boolean taken = op >= 0x0a && op <= 0x0d;
      if (!taken) out[pc] = slot;
      carry = taken ? slot : -1;
      pc += Interpreter.length(op);
    }
    return out;
  }

  TestCoverage(Path dir, String appPackage, Path apk, Path testApk, List<DexFile> appDex, List<DexFile> testDex) {
    this.dir = dir;
    this.packages = selectedPackages(appPackage);
    this.universeKey = computeKey(apk, testApk, packages);
    index(appDex, "app");
    index(testDex, "test");
  }

  static List<String> selectedPackages(String appPackage) {
    String given = System.getProperty("apksim.deps.packages");
    if (given == null || given.isBlank()) {
      String[] parts = appPackage.split("\\.");
      given = parts.length > 2 ? parts[0] + "." + parts[1] : appPackage;
    }
    List<String> out = new ArrayList<>();
    for (String p : given.split(",")) {
      if (!p.isBlank()) out.add(p.trim().replace('.', '/') + "/");
    }
    return out;
  }

  boolean selects(String internalName) {
    if (internalName.indexOf('/') < 0) return true;
    for (String p : packages) if (internalName.startsWith(p)) return true;
    return false;
  }

  MethodTrack track(String ownerDescriptor, String name, String desc) {
    if (!ownerDescriptor.startsWith("L")) return null;
    String internal = ownerDescriptor.substring(1, ownerDescriptor.length() - 1);
    ClassTrack cls = classes.get(internal);
    return cls == null ? null : cls.methods.get(name + desc);
  }

  private void index(List<DexFile> files, String kind) {
    for (DexFile dex : files) {
      for (int i = 0; i < dex.classDefsSize; i++) {
        String desc = dex.className(i);
        if (!desc.startsWith("L")) continue;
        String internal = desc.substring(1, desc.length() - 1);
        if (!selects(internal) || classes.containsKey(internal)) continue;
        int off = dex.classDefOffset(i);
        int srcIdx = dex.i32(off + 16);
        String source = srcIdx == -1 ? null : dex.string(srcIdx);
        String smap = readSmap(dex, dex.i32(off + 20));
        int data = dex.i32(off + 24);
        if (data == 0) continue;
        ClassTrack track = new ClassTrack(internal, kind, source, smap);
        DexFile.Cursor cur = dex.new Cursor(data);
        int sf = cur.uleb(), inf = cur.uleb(), dm = cur.uleb(), vm = cur.uleb();
        for (int f = 0; f < sf + inf; f++) { cur.uleb(); cur.uleb(); }
        for (int n : new int[]{dm, vm}) {
          int idx = 0;
          for (int m = 0; m < n; m++) {
            idx += cur.uleb();
            cur.uleb(); // access
            int code = cur.uleb();
            if (code == 0) continue;
            MethodRef ref = dex.method(idx);
            MethodTrack mt = readMethod(dex, code, ref.name(), ref.descriptor());
            track.methods.put(ref.name() + ref.descriptor(), mt);
          }
        }
        if (!track.methods.isEmpty()) classes.put(internal, track);
      }
    }
  }

  private static String readSmap(DexFile dex, int dirOff) {
    if (dirOff == 0) return null;
    int classAnnOff = dex.i32(dirOff);
    if (classAnnOff == 0) return null;
    int size = dex.i32(classAnnOff);
    for (int i = 0; i < size; i++) {
      int item = dex.i32(classAnnOff + 4 + i * 4);
      DexFile.Cursor cur = dex.new Cursor(item + 1); // skip visibility byte
      String type = dex.type(cur.uleb());
      int count = cur.uleb();
      if (!type.equals("Ldalvik/annotation/SourceDebugExtension;")) continue;
      for (int e = 0; e < count; e++) {
        String name = dex.string(cur.uleb());
        int header = cur.u1();
        int valType = header & 0x1f;
        int valArg = header >>> 5;
        if (name.equals("value") && valType == 0x17) { // VALUE_STRING
          int idx = 0;
          for (int b = 0; b <= valArg; b++) idx |= cur.u1() << (8 * b);
          return dex.string(idx);
        } else if (name.equals("value") && valType == 0x1c) { // VALUE_ARRAY of strings
          int len = cur.uleb();
          StringBuilder sb = new StringBuilder();
          for (int k = 0; k < len; k++) {
            int h = cur.u1();
            int vt = h & 0x1f, va = h >>> 5;
            if (vt == 0x17) {
              int idx = 0;
              for (int b = 0; b <= va; b++) idx |= cur.u1() << (8 * b);
              sb.append(dex.string(idx));
            }
          }
          return sb.length() == 0 ? null : sb.toString();
        }
        break;
      }
    }
    return null;
  }

  private static MethodTrack readMethod(DexFile dex, int code, String name, String desc) {
    int unitCount = dex.i32(code + 12);
    int debugOff = dex.i32(code + 8);
    if (debugOff == 0 || unitCount <= 0) {
      return new MethodTrack(name, desc, new int[0], new int[0]);
    }
    DexFile.Cursor cur = dex.new Cursor(debugOff);
    int line = cur.uleb();
    int nParams = cur.uleb();
    for (int j = 0; j < nParams; j++) cur.ulebP1();
    int address = 0;
    Map<Integer, Integer> lineToSlot = new LinkedHashMap<>();
    int[] pcToSlot = new int[unitCount];
    Arrays.fill(pcToSlot, -1);
    int lastLine = -1;
    loop:
    while (true) {
      int o = cur.u1();
      switch (o) {
        case 0x00 -> { break loop; }
        case 0x01 -> address += cur.uleb();
        case 0x02 -> line += cur.sleb();
        case 0x03 -> { cur.uleb(); cur.ulebP1(); cur.ulebP1(); }
        case 0x04 -> { cur.uleb(); cur.ulebP1(); cur.ulebP1(); cur.ulebP1(); }
        case 0x05, 0x06 -> cur.uleb();
        case 0x07, 0x08 -> {}
        case 0x09 -> cur.ulebP1();
        default -> {
          int adj = o - 0x0a;
          line += adj % 15 - 4;
          address += adj / 15;
          if (address >= 0 && address < unitCount && line > 0) {
            if (line != lastLine) {
              int slot = lineToSlot.computeIfAbsent(line, k -> lineToSlot.size() + 1);
              pcToSlot[address] = slot;
              lastLine = line;
            }
          }
        }
      }
    }
    int[] lines = new int[lineToSlot.size()];
    int idx = 0;
    for (int l : lineToSlot.keySet()) lines[idx++] = l;
    return new MethodTrack(name, desc, lines, lines.length == 0 ? new int[0] : dispatched(dex, code, unitCount, pcToSlot));
  }

  void write() {
    try {
      Files.createDirectories(dir);
      if (!Files.isDirectory(dir, java.nio.file.LinkOption.NOFOLLOW_LINKS)) throw new IOException("invalid coverage directory");
      StringBuilder hits = new StringBuilder("V\t1\n");
      for (ClassTrack cls : classes.values()) emit(hits, cls, false);
      put(dir.resolve("cov-" + ProcessHandle.current().pid() + "-" + Long.toHexString(System.nanoTime()) + ".cov"), hits);
      Path universe = dir.resolve("universe-" + universeKey + ".cov");
      if (!Files.exists(universe)) {
        StringBuilder u = new StringBuilder("V\t1\n");
        for (ClassTrack cls : classes.values()) emit(u, cls, true);
        put(universe, u);
      }
    } catch (IOException | RuntimeException e) {
      System.err.println("[apksim] coverage not written: " + e);
    }
  }

  private static void emit(StringBuilder out, ClassTrack cls, boolean universe) {
    StringBuilder body = new StringBuilder();
    for (MethodTrack m : cls.methods.values()) {
      // Invocations count as they end. One still running at the end of the process shows by its lines.
      int mh = universe ? 0 : m.hits.get(0);
      StringBuilder ls = new StringBuilder();
      for (int i = 0; i < m.lines.length; i++) {
        int lh = universe ? 0 : m.hits.get(1 + i);
        if (universe || lh > 0) ls.append("L\t").append(m.lines[i]).append('\t').append(lh).append('\n');
      }
      if (mh == 0 && ls.length() > 0 && !universe) mh = 1;
      if (universe || mh > 0) {
        body.append("M\t").append(m.name).append('\t').append(m.desc).append('\t').append(mh).append('\n').append(ls);
      }
    }
    if (body.length() == 0 && !universe) return;
    out.append("C\t").append(cls.internalName).append('\t').append(cls.kind).append('\t')
        .append(cls.source == null ? "-" : cls.source).append('\n');
    if (universe && cls.smap != null) {
      out.append("S\t").append(cls.smap.replace("\\", "\\\\").replace("\n", "\\n").replace("\t", "\\t")).append('\n');
    }
    out.append(body);
  }

  private static void put(Path file, StringBuilder text) throws IOException {
    Path tmp = file.resolveSibling(file.getFileName() + "." + ProcessHandle.current().pid() + "-"
        + Long.toHexString(System.nanoTime()) + ".tmp");
    Files.writeString(tmp, text, StandardCharsets.UTF_8, java.nio.file.StandardOpenOption.CREATE_NEW);
    Files.move(tmp, file, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
  }

  static String computeKey(Path apk, Path testApk, List<String> packages) {
    try {
      MessageDigest md = MessageDigest.getInstance("SHA-256");
      String info = apk.toAbsolutePath() + ":" + (Files.isDirectory(apk) ? ArtRecorder.sha256Hex(apk)
          : Files.size(apk) + ":" + Files.getLastModifiedTime(apk))
          + "|" + testApk.toAbsolutePath() + ":" + Files.size(testApk) + ":" + Files.getLastModifiedTime(testApk)
          + "|" + String.join(",", packages) + "|art";
      md.update(info.getBytes(StandardCharsets.UTF_8));
      byte[] sum = md.digest();
      StringBuilder b = new StringBuilder();
      for (int i = 0; i < 8; i++) b.append(String.format("%02x", sum[i]));
      return b.toString();
    } catch (Exception e) {
      return Long.toHexString(System.nanoTime());
    }
  }
}
