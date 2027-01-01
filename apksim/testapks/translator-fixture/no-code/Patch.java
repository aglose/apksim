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
 * Changes methods of a DEX file to shapes that no compiler writes: {@code FILE.dex CLASS.METHOD=HOW...}, the class by its
 * last name. {@code native} and {@code abstract} set the flag and take the code away, {@code none} only takes it away,
 * and {@code open} makes the last instruction, a return-void, a nop, {@code jump} a goto to after itself.
 */
public final class Patch {
  private static ByteBuffer b;
  private static int at;

  public static void main(String[] args) throws Exception {
    Map<String, String> wanted = new HashMap<>();
    for (int i = 1; i < args.length; i++) wanted.put(args[i].split("=")[0], args[i].split("=")[1]);
    byte[] raw = Files.readAllBytes(Path.of(args[0]));
    b = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN);
    int types = b.getInt(68), methods = b.getInt(92), defs = b.getInt(96), classes = b.getInt(100);
    for (int c = 0; c < defs; c++) {
      int data = b.getInt(classes + 32 * c + 24);
      if (data == 0) continue;
      String owner = string(b.getInt(types + 4 * b.getInt(classes + 32 * c)));
      at = data;
      int fields = uleb() + uleb(), direct = uleb(), virtual = uleb();
      for (int i = 0; i < 2 * fields; i++) uleb();
      for (int n : new int[] {direct, virtual}) {
        for (int i = 0, index = 0; i < n; i++) {
          index += uleb();
          int flagsAt = at, flags = uleb(), codeAt = at, code = uleb();
          String how = wanted.remove(owner.replaceFirst(".*[/$](.*);", "$1") + "." + string(b.getInt(methods + 8 * index + 4)));
          if (how == null) continue;
          switch (how) {
            case "open", "jump" -> b.putShort(code + 16 + 2 * (b.getInt(code + 12) - 1), (short) (how.equals("open") ? 0 : 0x128));
            default -> {
              put(flagsAt, codeAt, flags | (how.equals("native") ? 0x100 : how.equals("abstract") ? 0x400 : 0));
              put(codeAt, at, 0);
            }
          }
        }
      }
    }
    if (!wanted.isEmpty()) throw new IllegalStateException("not found: " + wanted);
    MessageDigest sha1 = MessageDigest.getInstance("SHA-1");
    sha1.update(raw, 32, raw.length - 32);
    System.arraycopy(sha1.digest(), 0, raw, 12, 20);
    Adler32 adler = new Adler32();
    adler.update(raw, 12, raw.length - 12);
    b.putInt(8, (int) adler.getValue());
    Files.write(Path.of(args[0]), raw);
  }

  /** In as many bytes as the old value had. */
  private static void put(int from, int to, int value) {
    for (int i = from; i < to; i++, value >>>= 7) b.put(i, (byte) (value & 0x7f | (i + 1 < to ? 0x80 : 0)));
    if (value != 0) throw new IllegalStateException("no room");
  }

  private static int uleb() {
    int value = 0, shift = 0, next;
    do {
      next = b.get(at++);
      value |= (next & 0x7f) << shift;
      shift += 7;
    } while (next < 0);
    return value;
  }

  private static String string(int index) {
    int from = b.getInt(b.getInt(60) + 4 * index), to;
    while (b.get(from++) < 0) {}
    for (to = from; b.get(to) != 0;) to++;
    return new String(b.array(), from, to - from, StandardCharsets.UTF_8);
  }
}
