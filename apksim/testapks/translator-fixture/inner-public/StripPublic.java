import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.HashSet;
import java.util.Set;
import java.util.zip.Adler32;

/**
 * Strips ACC_PUBLIC (0x0001) and ACC_PROTECTED (0x0004) from named DEX class_defs while leaving
 * dalvik.annotation.InnerClass's accessFlags intact, reproducing the DEX shape older D8/R8 builds emit for nested
 * types and nested @interfaces.
 */
public final class StripPublic {
  public static void main(String[] args) throws Exception {
    Path dexPath = Path.of(args[0]);
    Set<String> targets = new HashSet<>();
    for (int i = 1; i < args.length; i++) targets.add(args[i]);
    byte[] raw = Files.readAllBytes(dexPath);
    ByteBuffer b = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN);
    int stringIdsSize = b.getInt(56), stringIdsOff = b.getInt(60);
    int typeIdsSize = b.getInt(64), typeIdsOff = b.getInt(68);
    int classDefsSize = b.getInt(96), classDefsOff = b.getInt(100);
    Set<String> patched = new HashSet<>();
    for (int c = 0; c < classDefsSize; c++) {
      int def = classDefsOff + c * 32;
      int typeIdx = b.getInt(def);
      if (typeIdx < 0 || typeIdx >= typeIdsSize) continue;
      int strIdx = b.getInt(typeIdsOff + typeIdx * 4);
      if (strIdx < 0 || strIdx >= stringIdsSize) continue;
      String desc = readMutf8Ascii(b, b.getInt(stringIdsOff + strIdx * 4));
      if (targets.contains(desc)) {
        int access = b.getInt(def + 4);
        b.putInt(def + 4, access & ~(0x0001 | 0x0004));
        patched.add(desc);
      }
    }
    if (!patched.equals(targets)) {
      throw new IllegalStateException("expected " + targets + ", patched " + patched);
    }
    MessageDigest sha1 = MessageDigest.getInstance("SHA-1");
    sha1.update(raw, 32, raw.length - 32);
    System.arraycopy(sha1.digest(), 0, raw, 12, 20);
    Adler32 adler = new Adler32();
    adler.update(raw, 12, raw.length - 12);
    b.putInt(8, (int) adler.getValue());
    Files.write(dexPath, raw);
  }

  private static String readMutf8Ascii(ByteBuffer b, int off) {
    int p = off;
    int len = 0, shift = 0;
    while (true) {
      int v = b.get(p++) & 0xff;
      len |= (v & 0x7f) << shift;
      if ((v & 0x80) == 0) break;
      shift += 7;
    }
    return new String(b.array(), p, len, StandardCharsets.UTF_8);
  }
}
