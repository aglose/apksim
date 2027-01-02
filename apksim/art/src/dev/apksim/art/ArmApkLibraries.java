package dev.apksim.art;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;

/** Files in the installed ABI directory. Only a read needs the contents of an entry. */
final class ArmApkLibraries {
  private static final Pattern NAME = Pattern.compile("[a-zA-Z0-9_+.-]{1,240}\\.so");
  private static final int MAX_BYTES = 256 << 20; // same as ArmElf.Source

  private ArmApkLibraries() {}

  static final class Library {
    private final ApkIndex apk;
    private final ApkIndex.Entry entry;
    private final long total;
    private ByteBuffer data;

    Library(ApkIndex apk, ApkIndex.Entry entry, long total) {
      this.apk = apk;
      this.entry = entry;
      this.total = total;
    }

    // Under the guest filesystem lock. Absolute reads leave independent cursors alone.
    void read(int at, byte[] into, int off, int count) throws IOException {
      if (data == null) data = apk.mapEntry(entry, total);
      data.get(at, into, off, count);
    }
  }

  /** list() also returns folder names. Only take a direct child backed by an actual file. */
  static ApkIndex.Entry entry(ApkIndex apk, String prefix, String name, long apkSize) throws IOException {
    if (!NAME.matcher(name).matches()) return null;
    ApkIndex.Entry e;
    try { e = apk.entry(prefix + name); }
    catch (java.util.zip.ZipException | java.io.EOFException invalid) { return null; }
    if (e == null || e.size() > MAX_BYTES || e.packed() > MAX_BYTES || e.offset() > apkSize - e.packed()) return null;
    if (e.method() == ZipEntry.STORED && e.size() == e.packed()) return e;
    return e.method() == ZipEntry.DEFLATED ? e : null;
  }

  /** The named part ends at the last page with file bytes. Whole zero-fill pages are anonymous. */
  static void segment(StringBuilder out, long start, long end, String access, long offset, long backed,
                      GuestFiles.Entry file, String fallback) {
    if (start < backed) {
      String path = file == null ? fallback : file.path();
      long inode = file == null ? 0 : file.id();
      out.append("%012x-%012x %sp %08x 00:00 %d %s\n".formatted(start, backed, access, offset, inode, path));
    }
    if (backed < end) out.append("%012x-%012x %sp 00000000 00:00 0\n".formatted(backed, end, access));
  }
}
