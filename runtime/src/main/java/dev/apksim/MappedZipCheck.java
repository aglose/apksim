package dev.apksim;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.lang.reflect.Method;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;
import org.robolectric.res.android.ZipArchiveHandle;

/**
 * Verifies {@link MappedClassPath} (multi-release JAR precedence, merged-group shadowing, non-ASCII percent-encoded
 * resource URLs, {@code META-INF/services/} scanning, live {@code install(true)}) and {@link ZipArchiveHandle}
 * (standard EOCD and ZIP64 EOCD with >65,535 entries, stored/deflated reads, asset listing, {@code entries()}).
 */
public final class MappedZipCheck {
  private MappedZipCheck() {}

  public static void main(String[] args) throws Exception {
    Path dir = Path.of(args[0]);
    checkMappedClassPath(dir);
    checkZipArchiveHandle(dir);
    checkLiveInstall();
    System.out.println("mapped zip + class path check ok");
  }

  private static void checkMappedClassPath(Path dir) throws Exception {
    // Jar A: multi-release JAR with v17 override, v99 future override (must be ignored), non-ASCII entry, and a service.
    File jarA = dir.resolve("a.jar").toFile();
    try (ZipOutputStream z = new ZipOutputStream(new FileOutputStream(jarA))) {
      put(z, "META-INF/MANIFEST.MF", "Manifest-Version: 1.0\r\nMulti-Release: true\r\n\r\n", ZipEntry.DEFLATED);
      put(z, "pkg/Foo.txt", "base-foo", ZipEntry.DEFLATED);
      put(z, "META-INF/versions/17/pkg/Foo.txt", "v17-foo", ZipEntry.DEFLATED);
      put(z, "META-INF/versions/99/pkg/Foo.txt", "v99-future", ZipEntry.DEFLATED);
      put(z, "pkg/Shadow.txt", "from-A", ZipEntry.STORED);
      put(z, "res/caf\u00e9 100%.txt", "coffee-ok", ZipEntry.DEFLATED);
      put(z, "META-INF/services/example.Svc", "example.ImplA\n", ZipEntry.DEFLATED);
    }

    // Jar B: NOT multi-release (versions/17 must NOT shadow base), plus shadowed entry and unique entry.
    File jarB = dir.resolve("b.jar").toFile();
    try (ZipOutputStream z = new ZipOutputStream(new FileOutputStream(jarB))) {
      put(z, "META-INF/MANIFEST.MF", "Manifest-Version: 1.0\r\n\r\n", ZipEntry.DEFLATED);
      put(z, "pkg/Bar.txt", "base-bar", ZipEntry.DEFLATED);
      put(z, "META-INF/versions/17/pkg/Bar.txt", "should-not-win", ZipEntry.DEFLATED);
      put(z, "pkg/Shadow.txt", "from-B", ZipEntry.DEFLATED);
      put(z, "pkg/OnlyB.txt", "only-B", ZipEntry.STORED);
      put(z, "META-INF/services/example.Other", "example.ImplB\n", ZipEntry.DEFLATED);
    }

    assertEq(List.of("META-INF/services/example.Svc"), MappedClassPath.scanServices(jarA), "scanServices A");
    assertEq(List.of("META-INF/services/example.Other"), MappedClassPath.scanServices(jarB), "scanServices B");

    URL base = MappedClassPath.openGroupForTest(List.of(jarA, jarB));
    assertEq("v17-foo", readUrl(base, "pkg/Foo.txt"), "MR v17 overrides base and ignores v99");
    assertEq("base-bar", readUrl(base, "pkg/Bar.txt"), "non-MR jar ignores META-INF/versions");
    assertEq("from-A", readUrl(base, "pkg/Shadow.txt"), "earlier jar shadows later jar");
    assertEq("only-B", readUrl(base, "pkg/OnlyB.txt"), "unique entry in second jar");
    assertEq("example.ImplA\n", readUrl(base, "META-INF/services/example.Svc"), "service in jar A");
    assertEq("example.ImplB\n", readUrl(base, "META-INF/services/example.Other"), "service in jar B");

    String encoded = "res/" + URLEncoder.encode("caf\u00e9 100%.txt", StandardCharsets.UTF_8).replace("+", "%20");
    assertEq("coffee-ok", readUrl(base, encoded), "non-ASCII and percent-encoded resource");
    // Written by hand, not encoded: the name takes more bytes than it has characters.
    assertEq("coffee-ok", readUrl(base, "res/caf\u00e9 100%.txt"), "non-ASCII resource with a literal percent sign");

    try {
      readUrl(base, "pkg/DoesNotExist.class");
      throw new AssertionError("expected FileNotFoundException on miss");
    } catch (FileNotFoundException expected) {
    }
  }

  private static void checkZipArchiveHandle(Path dir) throws Exception {
    // 1. Standard EOCD archive
    File normal = dir.resolve("normal.apk").toFile();
    try (ZipOutputStream z = new ZipOutputStream(new FileOutputStream(normal))) {
      put(z, "resources.arsc", "arsc-stored-bytes", ZipEntry.STORED);
      put(z, "res/raw/hello.txt", "deflated-hello-\u00e9", ZipEntry.DEFLATED);
      put(z, "assets/sub/a.txt", "asset-a", ZipEntry.DEFLATED);
      put(z, "assets/b.txt", "asset-b", ZipEntry.STORED);
    }
    verifyHandle(normal, "resources.arsc", "arsc-stored-bytes", "res/raw/hello.txt", "deflated-hello-\u00e9", 4);

    // 2. ZIP64 EOCD archive (>65,535 entries)
    File zip64 = dir.resolve("zip64.jar").toFile();
    int extra = 65_540;
    try (ZipOutputStream z = new ZipOutputStream(new FileOutputStream(zip64))) {
      put(z, "resources.arsc", "zip64-first", ZipEntry.STORED);
      byte[] empty = new byte[0];
      for (int i = 0; i < extra; i++) {
        // Use .class names so the resource hash table stays compact while EOCD still requires ZIP64 (>65535 entries).
        ZipEntry e = new ZipEntry("c/" + i + ".class");
        e.setMethod(ZipEntry.STORED);
        e.setSize(0);
        e.setCompressedSize(0);
        e.setCrc(0);
        z.putNextEntry(e);
        z.write(empty);
        z.closeEntry();
      }
      put(z, "res/raw/last.txt", "zip64-last-deflated", ZipEntry.DEFLATED);
    }
    verifyHandle(zip64, "resources.arsc", "zip64-first", "res/raw/last.txt", "zip64-last-deflated", extra + 2);

    checkLargeOffsetArchive(dir);
  }

  private static void checkLargeOffsetArchive(Path dir) throws Exception {
    String name = "assets/large-offset.txt";
    String want = "large-offset-ok";
    File small = dir.resolve("small-offset.zip").toFile();
    try (ZipOutputStream out = new ZipOutputStream(new FileOutputStream(small))) {
      put(out, name, want, ZipEntry.STORED);
    }
    byte[] archive = Files.readAllBytes(small.toPath());
    int eocd = archive.length - 22;
    if (readIntLE(archive, eocd) != 0x06054b50) throw new AssertionError("small ZIP has no EOCD");
    long oldCentralOffset = Integer.toUnsignedLong(readIntLE(archive, eocd + 16));
    int centralSize = readIntLE(archive, eocd + 12);
    int centralEnd = Math.toIntExact(oldCentralOffset + centralSize);
    long prefix = (long) Integer.MAX_VALUE + 4096;

    for (int pos = Math.toIntExact(oldCentralOffset); pos < centralEnd;) {
      if (readIntLE(archive, pos) != 0x02014b50) throw new AssertionError("invalid central directory entry");
      long oldLocalOffset = Integer.toUnsignedLong(readIntLE(archive, pos + 42));
      writeIntLE(archive, pos + 42, prefix + oldLocalOffset);
      int nameLength = readShortLE(archive, pos + 28);
      int extraLength = readShortLE(archive, pos + 30);
      int commentLength = readShortLE(archive, pos + 32);
      pos += 46 + nameLength + extraLength + commentLength;
    }
    writeIntLE(archive, eocd + 16, prefix + oldCentralOffset);
    File zip = dir.resolve("large-offset.zip").toFile();
    try (RandomAccessFile out = new RandomAccessFile(zip, "rw")) {
      out.setLength(0);
      out.seek(prefix);
      out.write(archive);
    }

    long localHeaderOffset = prefix; // The single entry starts at offset zero in the small ZIP.
    Method open = ZipArchiveHandle.class.getDeclaredMethod("open", File.class);
    Method getEntry = ZipArchiveHandle.class.getDeclaredMethod("getEntry", String.class);
    Method dataOffset = ZipArchiveHandle.class.getDeclaredMethod("dataOffset", String.class);
    Method readBytes = ZipArchiveHandle.class.getDeclaredMethod("readEntryBytes", ZipEntry.class, long.class);
    open.setAccessible(true);
    getEntry.setAccessible(true);
    dataOffset.setAccessible(true);
    readBytes.setAccessible(true);
    ZipArchiveHandle handle = (ZipArchiveHandle) open.invoke(null, zip);
    try {
      var zipField = ZipArchiveHandle.class.getDeclaredField("zipFile");
      zipField.setAccessible(true);
      if (zipField.get(handle) == null) throw new AssertionError("large archive should use the ZipFile fallback");

      ZipEntry entry = (ZipEntry) getEntry.invoke(handle, name);
      Long offset = (Long) dataOffset.invoke(handle, name);
      if (entry == null || offset == null) throw new AssertionError("large-offset entry was not found");
      assertEq(localHeaderOffset + 30L + name.getBytes(StandardCharsets.UTF_8).length, offset, "large ZIP data offset");
      byte[] read = (byte[]) readBytes.invoke(handle, entry, offset);
      assertEq(want, new String(read, StandardCharsets.UTF_8), "large ZIP data");
    } finally {
      var randomAccessField = ZipArchiveHandle.class.getDeclaredField("randomAccessFile");
      randomAccessField.setAccessible(true);
      if (randomAccessField.get(handle) instanceof RandomAccessFile raf) raf.close();
      var zipField = ZipArchiveHandle.class.getDeclaredField("zipFile");
      zipField.setAccessible(true);
      if (zipField.get(handle) instanceof ZipFile zipFile) zipFile.close();
    }
  }

  private static int readShortLE(byte[] bytes, int offset) {
    return (bytes[offset] & 0xff) | ((bytes[offset + 1] & 0xff) << 8);
  }

  private static int readIntLE(byte[] bytes, int offset) {
    return readShortLE(bytes, offset) | (readShortLE(bytes, offset + 2) << 16);
  }

  private static void writeIntLE(byte[] bytes, int offset, long value) {
    bytes[offset] = (byte) value;
    bytes[offset + 1] = (byte) (value >>> 8);
    bytes[offset + 2] = (byte) (value >>> 16);
    bytes[offset + 3] = (byte) (value >>> 24);
  }

  private static void verifyHandle(File f, String storedName, String storedWant, String defName, String defWant,
      int expectedEntryCount) throws Exception {
    Method open = ZipArchiveHandle.class.getDeclaredMethod("open", File.class);
    open.setAccessible(true);
    ZipArchiveHandle h = (ZipArchiveHandle) open.invoke(null, f);
    Method getEntry = ZipArchiveHandle.class.getDeclaredMethod("getEntry", String.class);
    Method dataOffset = ZipArchiveHandle.class.getDeclaredMethod("dataOffset", String.class);
    Method readBytes = ZipArchiveHandle.class.getDeclaredMethod("readEntryBytes", ZipEntry.class, long.class);
    Method entries = ZipArchiveHandle.class.getDeclaredMethod("entries");
    getEntry.setAccessible(true);
    dataOffset.setAccessible(true);
    readBytes.setAccessible(true);
    entries.setAccessible(true);

    // Must be on the mapped path (zipFile == null), not the ZipFile fallback.
    var zfField = ZipArchiveHandle.class.getDeclaredField("zipFile");
    zfField.setAccessible(true);
    if (zfField.get(h) != null) throw new AssertionError("expected mapped path for " + f.getName());

    ZipEntry ze1 = (ZipEntry) getEntry.invoke(h, storedName);
    Long off1 = (Long) dataOffset.invoke(h, storedName);
    if (ze1 == null || off1 == null) throw new AssertionError("missing " + storedName);
    byte[] b1 = (byte[]) readBytes.invoke(h, ze1, off1);
    assertEq(storedWant, new String(b1, StandardCharsets.UTF_8), f.getName() + " " + storedName);

    ZipEntry ze2 = (ZipEntry) getEntry.invoke(h, defName);
    Long off2 = (Long) dataOffset.invoke(h, defName);
    if (ze2 == null || off2 == null) throw new AssertionError("missing " + defName);
    byte[] b2 = (byte[]) readBytes.invoke(h, ze2, off2);
    assertEq(defWant, new String(b2, StandardCharsets.UTF_8), f.getName() + " " + defName);

    var en = (java.util.Enumeration<?>) entries.invoke(h);
    int count = 0;
    while (en.hasMoreElements()) {
      en.nextElement();
      count++;
    }
    assertEq(expectedEntryCount, count, f.getName() + " entries count");
  }

  private static void checkLiveInstall() throws Exception {
    MappedClassPath.install(true);
    ClassLoader cl = ClassLoader.getSystemClassLoader();
    // Verify resource loading and META-INF/services loading through the live replaced AppClassLoader.
    URL svc = cl.getResource("META-INF/services/org.robolectric.internal.ShadowProvider");
    if (svc == null) throw new AssertionError("ShadowProvider service missing after MappedClassPath.install");
    try (InputStream in = svc.openStream()) {
      String text = new String(in.readAllBytes(), StandardCharsets.UTF_8);
      if (!text.contains("org.robolectric.Shadows")) {
        throw new AssertionError("unexpected ShadowProvider content: " + text);
      }
    }
    // Load an unreferenced class from the merged lib group (BouncyCastle multi-release jar).
    Class<?> bc = Class.forName("apksim.relocated.org.bouncycastle.jce.provider.BouncyCastleProvider", false, cl);
    if (bc == null) throw new AssertionError("failed to load BouncyCastleProvider through MappedClassPath");
  }

  private static void put(ZipOutputStream z, String name, String content, int method) throws IOException {
    byte[] data = content.getBytes(StandardCharsets.UTF_8);
    ZipEntry e = new ZipEntry(name);
    e.setMethod(method);
    if (method == ZipEntry.STORED) {
      e.setSize(data.length);
      e.setCompressedSize(data.length);
      CRC32 crc = new CRC32();
      crc.update(data);
      e.setCrc(crc.getValue());
    }
    z.putNextEntry(e);
    z.write(data);
    z.closeEntry();
  }

  private static String readUrl(URL base, String rel) throws IOException {
    URL u = new URL(base, rel);
    URLConnection c = u.openConnection();
    try (InputStream in = c.getInputStream()) {
      byte[] bytes = in.readAllBytes();
      long cl = c.getContentLengthLong();
      if (cl != bytes.length) throw new AssertionError("content length " + cl + " != " + bytes.length + " for " + rel);
      return new String(bytes, StandardCharsets.UTF_8);
    }
  }

  private static void assertEq(Object want, Object got, String label) {
    if (!want.equals(got)) throw new AssertionError(label + ": expected <" + want + "> got <" + got + ">");
  }
}
