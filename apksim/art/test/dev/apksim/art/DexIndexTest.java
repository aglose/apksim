package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.zip.ZipFile;

/** The answers a DEX file gives without making strings, against the strings themselves. */
public final class DexIndexTest {
  private static void expect(Object expected, Object actual, String what) {
    if (!expected.equals(actual)) throw new AssertionError(what + ": expected " + expected + ", got " + actual);
  }

  private static DexFile open(byte[] dex) { return new DexFile(ByteBuffer.wrap(dex)); }

  /** @param sorted whether the file's strings are in order, which the lookup without a table needs. */
  private static void check(byte[] dex, boolean sorted) {
    int methods = ByteBuffer.wrap(dex).order(java.nio.ByteOrder.LITTLE_ENDIAN).getInt(0x58);
    DexFile named = open(dex), indexed = open(dex), plain = open(dex);
    // Hashes first, on files whose strings nobody has made, then again on one that has them.
    for (DexFile file : new DexFile[] {indexed, named}) {
      for (int i = 0; i < methods; i++) {
        if (file == named) named.method(i);
        int hash = file.methodHash(i);
        DexFile.MethodRef m = plain.method(i);
        expect(31 * m.name().hashCode() + m.descriptor().hashCode(), hash, "hash of " + m);
      }
    }
    indexed.indexClasses();
    for (int i = 0; i < plain.classDefsSize; i++) {
      String descriptor = plain.className(i);
      expect(i, indexed.classDefIndexOf(descriptor), "index of " + descriptor);
      if (sorted) expect(i, plain.classDefIndexOf(descriptor), "index without a table of " + descriptor);
      String longer = descriptor.substring(0, descriptor.length() - 1) + "\u00e8;";
      expect(-1, indexed.classDefIndexOf(longer), "index of " + longer);
    }
    for (String none : new String[] {"", "L", "Lnone/Such;", "I", "[Lnone/Such;"}) expect(-1, indexed.classDefIndexOf(none), "index of '" + none + "'");
  }

  /** Writes a class's name with a letter that takes two bytes in place of two that take one each. */
  private static void rename(byte[] dex, String descriptor) {
    byte[] text = descriptor.getBytes(StandardCharsets.US_ASCII);
    for (int at = 1; at < dex.length - text.length; at++) {
      if (dex[at - 1] != text.length || dex[at + text.length] != 0 || !java.util.Arrays.equals(dex, at, at + text.length, text, 0, text.length)) continue;
      dex[at - 1]--;
      dex[at + text.length - 3] = (byte) 0xc3;
      dex[at + text.length - 2] = (byte) 0xa9;
      return;
    }
    throw new AssertionError("no " + descriptor);
  }

  public static void main(String[] args) throws Exception {
    byte[] small = Files.readAllBytes(Path.of("testapks/vm-fixture/vm.dex"));
    check(small, true);
    rename(small, open(small).className(0));
    String now = open(small).className(0);
    if (now.indexOf('\u00e9') < 0) throw new AssertionError("not renamed: " + now);
    check(small, false);
    int files = 2;
    for (String apk : args) {
      try (ZipFile zip = new ZipFile(apk)) {
        for (var entry : java.util.Collections.list(zip.entries())) {
          if (!entry.getName().matches("classes\\d*\\.dex")) continue;
          check(zip.getInputStream(entry).readAllBytes(), true);
          files++;
        }
      }
    }
    System.out.println("DexIndexTest: " + files + " files ok");
  }
}
