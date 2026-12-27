import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.HashMap;
import java.util.Map;
import java.util.zip.Adler32;

/**
 * Rewrites {@code new-array vA, ...; fill-array-data vA, +off; sput-object vA, target; return-void} in
 * {@code fixture.Checks.fill4000} and {@code fill4001} into
 * {@code sget-object p0, target; fill-array-data p0, +off; return-void} (padding unused code units with {@code nop}).
 * That leaves {@code p0} overwritten from a static field and dead immediately after {@code fill-array-data} while its
 * JVM local slot still holds the caller's input array, exposing multi-chunk store elision across the 4000-element
 * {@code int[]} chunk boundary.
 */
public final class PatchFill {
  public static void main(String[] args) throws Exception {
    Path dexPath = Path.of(args[0]);
    byte[] raw = Files.readAllBytes(dexPath);
    ByteBuffer b = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN);

    int stringIdsOff = b.getInt(60);
    int typeIdsOff = b.getInt(68);
    int fieldIdsSize = b.getInt(80), fieldIdsOff = b.getInt(84);
    int methodIdsSize = b.getInt(88), methodIdsOff = b.getInt(92);
    int classDefsSize = b.getInt(96), classDefsOff = b.getInt(100);

    Map<String, Integer> fieldIdx = new HashMap<>();
    for (int i = 0; i < fieldIdsSize; i++) {
      int off = fieldIdsOff + i * 8;
      String cls = typeName(b, stringIdsOff, typeIdsOff, b.getShort(off) & 0xffff);
      String name = stringAt(b, stringIdsOff, b.getInt(off + 4));
      if ("Lfixture/Checks;".equals(cls)) fieldIdx.put(name, i);
    }

    Map<String, String> methodToField = Map.of("fill4000", "target4000", "fill4001", "target4001");
    int patched = 0;

    for (int c = 0; c < classDefsSize; c++) {
      int def = classDefsOff + c * 32;
      if (!"Lfixture/Checks;".equals(typeName(b, stringIdsOff, typeIdsOff, b.getInt(def)))) continue;
      int classDataOff = b.getInt(def + 24);
      if (classDataOff == 0) throw new IllegalStateException("missing class_data_item");
      int[] p = {classDataOff};
      int staticFields = uleb(b, p);
      int instanceFields = uleb(b, p);
      int directMethods = uleb(b, p);
      int virtualMethods = uleb(b, p);
      for (int i = 0; i < staticFields + instanceFields; i++) {
        uleb(b, p);
        uleb(b, p);
      }
      int mIdx = 0;
      for (int i = 0; i < directMethods; i++) {
        mIdx += uleb(b, p);
        uleb(b, p); // access_flags
        int codeOff = uleb(b, p);
        if (mIdx >= methodIdsSize || codeOff == 0) continue;
        String mName = stringAt(b, stringIdsOff, b.getInt(methodIdsOff + mIdx * 8 + 4));
        String targetField = methodToField.get(mName);
        if (targetField == null) continue;
        Integer fIdx = fieldIdx.get(targetField);
        if (fIdx == null) throw new IllegalStateException("missing field " + targetField);
        patchMethod(b, codeOff, fIdx, mName);
        patched++;
      }
      if (virtualMethods < 0) throw new AssertionError();
    }

    if (patched != methodToField.size()) {
      throw new IllegalStateException("expected " + methodToField.size() + " patched methods, got " + patched);
    }

    MessageDigest sha1 = MessageDigest.getInstance("SHA-1");
    sha1.update(raw, 32, raw.length - 32);
    System.arraycopy(sha1.digest(), 0, raw, 12, 20);
    Adler32 adler = new Adler32();
    adler.update(raw, 12, raw.length - 12);
    b.putInt(8, (int) adler.getValue());
    Files.write(dexPath, raw);
  }

  private static void patchMethod(ByteBuffer b, int codeOff, int fieldIdx, String name) {
    int regs = b.getShort(codeOff) & 0xffff;
    int ins = b.getShort(codeOff + 2) & 0xffff;
    int insnsSize = b.getInt(codeOff + 12);
    int insnsStart = codeOff + 16;
    if (ins != 1 || regs < 1 || regs > 255) {
      throw new IllegalStateException(name + ": unexpected regs=" + regs + " ins=" + ins);
    }
    int p0 = regs - ins;
    for (int u = 0; u + 8 <= insnsSize; u++) {
      int w0 = b.getShort(insnsStart + u * 2) & 0xffff;
      int w2 = b.getShort(insnsStart + (u + 2) * 2) & 0xffff;
      int w5 = b.getShort(insnsStart + (u + 5) * 2) & 0xffff;
      int w6 = b.getShort(insnsStart + (u + 6) * 2) & 0xffff;
      int w7 = b.getShort(insnsStart + (u + 7) * 2) & 0xffff;
      int vNew = (w0 >>> 8) & 0xf;
      int vFill = (w2 >>> 8) & 0xff;
      int vSput = (w5 >>> 8) & 0xff;
      if ((w0 & 0xff) == 0x23 && (w2 & 0xff) == 0x26 && (w5 & 0xff) == 0x69
          && vNew == vFill && vNew == vSput && w6 == fieldIdx && w7 == 0x000e) {
        // Clear preceding size setup (const/16) to nops.
        for (int k = 0; k < u; k++) b.putShort(insnsStart + k * 2, (short) 0);
        // new-array vA, vB, type@ -> sget-object p0, field@target (both 2 code units).
        b.putShort(insnsStart + u * 2, (short) ((p0 << 8) | 0x62));
        b.putShort(insnsStart + (u + 1) * 2, (short) fieldIdx);
        // fill-array-data vA, +off -> fill-array-data p0, +off (offset unchanged).
        b.putShort(insnsStart + (u + 2) * 2, (short) ((p0 << 8) | 0x26));
        // sput-object vA, field@target -> nop; nop (before return-void).
        b.putShort(insnsStart + (u + 5) * 2, (short) 0);
        b.putShort(insnsStart + (u + 6) * 2, (short) 0);
        return;
      }
    }
    throw new IllegalStateException(name + ": new-array + fill-array-data + sput-object + return-void pattern not found");
  }

  private static String typeName(ByteBuffer b, int stringIdsOff, int typeIdsOff, int typeIdx) {
    return stringAt(b, stringIdsOff, b.getInt(typeIdsOff + typeIdx * 4));
  }

  private static String stringAt(ByteBuffer b, int stringIdsOff, int strIdx) {
    int off = b.getInt(stringIdsOff + strIdx * 4);
    int[] p = {off};
    int utf16Len = uleb(b, p);
    int start = p[0];
    int end = start;
    while (b.get(end) != 0) end++;
    if (utf16Len < 0) throw new AssertionError();
    return new String(b.array(), start, end - start, StandardCharsets.UTF_8);
  }

  private static int uleb(ByteBuffer b, int[] p) {
    int v = 0, shift = 0;
    while (true) {
      int cur = b.get(p[0]++) & 0xff;
      v |= (cur & 0x7f) << shift;
      if ((cur & 0x80) == 0) return v;
      shift += 7;
    }
  }
}
