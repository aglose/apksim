package org.robolectric.res.android;

// apksim's copy of Robolectric 4.18.1's ZipArchiveHandle, ahead of it on the class path.
// Replaces the per-archive ZipFile (2.5-8.5 MB of ZipFile$Source CEN/entries/table on the Java heap) and
// FileMap.guessDataOffsets' HashMap<String, Long> (~4.3 MB for the framework jar's ~20k non-class entries) with a
// read-only MappedByteBuffer of the archive (clean shared file pages: 0 dirty footprint) and a compact open-addressed
// int[] hash table of CEN offsets (~128 KB for the framework jar, ~8 KB for a typical APK). Falls back to ZipFile for
// archives over 2 GB or with 64-bit per-entry offsets/sizes.

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.MappedByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.NoSuchElementException;
import java.util.zip.DataFormatException;
import java.util.zip.Inflater;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

public class ZipArchiveHandle {
  private static final int EOCD_SIG = 0x06054b50;
  private static final int ZIP64_LOCATOR_SIG = 0x07064b50;
  private static final int ZIP64_EOCD_SIG = 0x06064b50;
  private static final int CEN_SIG = 0x02014b50;
  private static final int LOC_SIG = 0x04034b50;
  private static final byte[] DOT_CLASS = ".class".getBytes(StandardCharsets.US_ASCII);
  private static final byte[] ASSETS_PREFIX = "assets/".getBytes(StandardCharsets.US_ASCII);

  final ZipFile zipFile;
  private final File file;
  private final Map<String, Long> localHeaderOffsets;
  private final Map<String, Long> dataOffsetCache;
  private RandomAccessFile randomAccessFile;

  private static final List<java.lang.ref.WeakReference<ZipArchiveHandle>> MAPPED_HANDLES = new ArrayList<>();

  final MappedByteBuffer mapped;
  private final int cenStart;
  private final int cenEnd;
  private final int tableCap;
  private volatile int[] hashTable;

  public ZipArchiveHandle(ZipFile zipFile, File file, Map<String, Long> localHeaderOffsets) {
    this.zipFile = zipFile;
    this.file = file;
    this.localHeaderOffsets = localHeaderOffsets;
    this.dataOffsetCache = new HashMap<>();
    this.mapped = null;
    this.cenStart = 0;
    this.cenEnd = 0;
    this.tableCap = 0;
    this.hashTable = null;
  }

  private ZipArchiveHandle(File file, MappedByteBuffer mapped, int cenStart, int cenEnd, int[] hashTable) {
    this.zipFile = null;
    this.file = file;
    this.localHeaderOffsets = null;
    this.dataOffsetCache = null;
    this.mapped = mapped;
    this.cenStart = cenStart;
    this.cenEnd = cenEnd;
    this.tableCap = hashTable.length;
    this.hashTable = hashTable;
    if (hashTable.length >= 4096) {
      synchronized (MAPPED_HANDLES) {
        MAPPED_HANDLES.removeIf(ref -> ref.get() == null);
        MAPPED_HANDLES.add(new java.lang.ref.WeakReference<>(this));
      }
    }
  }

  /** Releases large CEN hash tables on idle trim; rebuilt lazily from the mapped buffer on the next lookup. */
  public static void trimIdle() {
    synchronized (MAPPED_HANDLES) {
      var it = MAPPED_HANDLES.iterator();
      while (it.hasNext()) {
        ZipArchiveHandle h = it.next().get();
        if (h == null) it.remove();
        else h.hashTable = null;
      }
    }
  }

  private int[] table() {
    int[] t = hashTable;
    if (t != null) return t;
    synchronized (this) {
      t = hashTable;
      if (t != null) return t;
      t = buildTable(mapped, cenStart, cenEnd, tableCap);
      hashTable = t;
      return t;
    }
  }

  private static int[] buildTable(ByteBuffer buf, int cStart, int cEnd, int cap) {
    int[] table = new int[cap];
    Arrays.fill(table, -1);
    int mask = cap - 1;
    int p = cStart;
    while (p < cEnd) {
      int nameLen = buf.getShort(p + 28) & 0xffff;
      int extraLen = buf.getShort(p + 30) & 0xffff;
      int commentLen = buf.getShort(p + 32) & 0xffff;
      if (!endsWithDotClass(buf, p + 46, nameLen)) {
        int slot = hashBytes(buf, p + 46, nameLen) & mask;
        while (table[slot] != -1) slot = (slot + 1) & mask;
        table[slot] = p;
      }
      p += 46 + nameLen + extraLen + commentLen;
    }
    return table;
  }

  static ZipArchiveHandle open(File file) throws IOException {
    if (!"false".equals(System.getProperty("apksim.mappedZip"))) {
      ZipArchiveHandle fast = tryOpenMapped(file);
      if (fast != null) return fast;
    }
    ZipFile zf = new ZipFile(file);
    return new ZipArchiveHandle(zf, file, FileMap.guessDataOffsets(file, (int) file.length(), zf.size()));
  }

  private static ZipArchiveHandle tryOpenMapped(File file) throws IOException {
    long fileLen;
    MappedByteBuffer buf;
    try (FileChannel ch = FileChannel.open(file.toPath(), StandardOpenOption.READ)) {
      fileLen = ch.size();
      if (fileLen < 22 || fileLen > Integer.MAX_VALUE) return null;
      buf = ch.map(FileChannel.MapMode.READ_ONLY, 0, fileLen);
    }
    buf.order(ByteOrder.LITTLE_ENDIAN);
    int len = (int) fileLen;

    int eocd = -1;
    int minPos = Math.max(0, len - 65557);
    for (int p = len - 22; p >= minPos; p--) {
      if (buf.getInt(p) == EOCD_SIG && (buf.getShort(p + 20) & 0xffff) == len - (p + 22)) {
        eocd = p;
        break;
      }
    }
    if (eocd < 0) return null;

    long cdSize = buf.getInt(eocd + 12) & 0xffffffffL;
    long cdOff = buf.getInt(eocd + 16) & 0xffffffffL;
    int diskNum = buf.getShort(eocd + 4) & 0xffff;
    int cdDisk = buf.getShort(eocd + 6) & 0xffff;
    int totalEntries16 = buf.getShort(eocd + 10) & 0xffff;

    if (diskNum == 0xffff || cdDisk == 0xffff || totalEntries16 == 0xffff || cdSize == 0xffffffffL || cdOff == 0xffffffffL) {
      if (eocd < 20 || buf.getInt(eocd - 20) != ZIP64_LOCATOR_SIG) return null;
      long z64Off = buf.getLong(eocd - 12);
      if (z64Off < 0 || z64Off + 56 > eocd || buf.getInt((int) z64Off) != ZIP64_EOCD_SIG) return null;
      cdSize = buf.getLong((int) z64Off + 40);
      cdOff = buf.getLong((int) z64Off + 48);
    } else if (diskNum != 0 || cdDisk != 0) {
      return null;
    }

    if (cdOff < 0 || cdSize < 0 || cdOff + cdSize > eocd) return null;
    int cStart = (int) cdOff;
    int cEnd = (int) (cdOff + cdSize);

    // Pass 1: validate CEN records and count non-.class entries.
    int count = 0;
    int p = cStart;
    while (p < cEnd) {
      if (p + 46 > cEnd || buf.getInt(p) != CEN_SIG) return null;
      int compSize = buf.getInt(p + 20);
      int uncompSize = buf.getInt(p + 24);
      int locOff = buf.getInt(p + 42);
      if (compSize == -1 || uncompSize == -1 || locOff == -1) return null; // ZIP64 per-entry extra field: fall back
      int nameLen = buf.getShort(p + 28) & 0xffff;
      int extraLen = buf.getShort(p + 30) & 0xffff;
      int commentLen = buf.getShort(p + 32) & 0xffff;
      int next = p + 46 + nameLen + extraLen + commentLen;
      if (next > cEnd) return null;
      if (!endsWithDotClass(buf, p + 46, nameLen)) count++;
      p = next;
    }

    int cap = 16;
    while (cap < count * 2) cap <<= 1;
    return new ZipArchiveHandle(file, buf, cStart, cEnd, buildTable(buf, cStart, cEnd, cap));
  }

  private static boolean endsWithDotClass(ByteBuffer buf, int off, int len) {
    if (len < 6) return false;
    int start = off + len - 6;
    for (int i = 0; i < 6; i++) {
      if (buf.get(start + i) != DOT_CLASS[i]) return false;
    }
    return true;
  }

  private static int hashBytes(ByteBuffer buf, int off, int len) {
    int h = 0x811c9dc5;
    for (int i = 0; i < len; i++) {
      h ^= (buf.get(off + i) & 0xff);
      h *= 0x01000193;
    }
    return h ^ (h >>> 16);
  }

  private static int hashBytes(byte[] b) {
    int h = 0x811c9dc5;
    for (byte v : b) {
      h ^= (v & 0xff);
      h *= 0x01000193;
    }
    return h ^ (h >>> 16);
  }

  private int findCenOffset(String name) {
    if (name == null) return -1;
    int n = name.length();
    boolean ascii = true;
    int h = 0x811c9dc5;
    for (int i = 0; i < n; i++) {
      char c = name.charAt(i);
      if (c >= 0x80) {
        ascii = false;
        break;
      }
      h ^= c;
      h *= 0x01000193;
    }
    int[] ht = table();
    int mask = ht.length - 1;
    if (ascii) {
      int slot = (h ^ (h >>> 16)) & mask;
      while (true) {
        int cen = ht[slot];
        if (cen < 0) return -1;
        if ((mapped.getShort(cen + 28) & 0xffff) == n && equalsAscii(mapped, cen + 46, name, n)) {
          return cen;
        }
        slot = (slot + 1) & mask;
      }
    }
    byte[] utf8 = name.getBytes(StandardCharsets.UTF_8);
    int slot = hashBytes(utf8) & mask;
    while (true) {
      int cen = ht[slot];
      if (cen < 0) return -1;
      if ((mapped.getShort(cen + 28) & 0xffff) == utf8.length && equalsBytes(mapped, cen + 46, utf8)) {
        return cen;
      }
      slot = (slot + 1) & mask;
    }
  }

  private static boolean equalsAscii(ByteBuffer buf, int off, String s, int len) {
    for (int i = 0; i < len; i++) {
      if ((buf.get(off + i) & 0xff) != s.charAt(i)) return false;
    }
    return true;
  }

  private static boolean equalsBytes(ByteBuffer buf, int off, byte[] b) {
    for (int i = 0; i < b.length; i++) {
      if (buf.get(off + i) != b[i]) return false;
    }
    return true;
  }

  String getName() {
    return file != null ? file.getPath() : zipFile.getName();
  }

  ZipEntry getEntry(String name) {
    if (mapped == null) return zipFile.getEntry(name);
    int cen = findCenOffset(name);
    if (cen < 0) return null;
    return entryFromCen(cen, name);
  }

  private ZipEntry entryFromCen(int cen, String name) {
    ZipEntry e = new ZipEntry(name);
    e.setMethod(mapped.getShort(cen + 10) & 0xffff);
    e.setCrc(mapped.getInt(cen + 16) & 0xffffffffL);
    e.setCompressedSize(mapped.getInt(cen + 20) & 0xffffffffL);
    e.setSize(mapped.getInt(cen + 24) & 0xffffffffL);
    return e;
  }

  private Long dataOffsetForCen(int cen) {
    long locOff = mapped.getInt(cen + 42) & 0xffffffffL;
    if (locOff + 30 > mapped.capacity() || mapped.getInt((int) locOff) != LOC_SIG) return null;
    int locNameLen = mapped.getShort((int) locOff + 26) & 0xffff;
    int locExtraLen = mapped.getShort((int) locOff + 28) & 0xffff;
    return locOff + 30L + locNameLen + locExtraLen;
  }

  Long dataOffset(String name) {
    if (mapped != null) {
      int cen = findCenOffset(name);
      return cen < 0 ? null : dataOffsetForCen(cen);
    }
    return dataOffsetFallback(name);
  }

  private synchronized Long dataOffsetFallback(String name) {
    Long cached = dataOffsetCache.get(name);
    if (cached != null) return cached;
    Long localHeaderOffset = localHeaderOffsets.get(name);
    if (localHeaderOffset == null) return null;
    try {
      if (randomAccessFile == null) randomAccessFile = new RandomAccessFile(file, "r");
      long offset = FileMap.dataOffsetForLocalHeader(randomAccessFile, localHeaderOffset);
      dataOffsetCache.put(name, offset);
      return offset;
    } catch (IOException e) {
      throw new RuntimeException(e);
    }
  }

  /** Reads the uncompressed bytes of {@code entry} starting at {@code dataOffset}. */
  byte[] readEntryBytes(ZipEntry entry, long dataOffset) throws IOException {
    int uncompSize = Math.toIntExact(entry.getSize());
    if (mapped == null) {
      byte[] out = new byte[uncompSize];
      try (var in = zipFile.getInputStream(entry)) {
        FileMap.readFully(in, out);
      }
      return out;
    }
    if (uncompSize == 0) return new byte[0];
    if (entry.getMethod() == ZipEntry.STORED) {
      byte[] out = new byte[uncompSize];
      mapped.get(Math.toIntExact(dataOffset), out);
      return out;
    }
    if (entry.getMethod() == ZipEntry.DEFLATED) {
      int compSize = Math.toIntExact(entry.getCompressedSize());
      ByteBuffer slice = mapped.slice(Math.toIntExact(dataOffset), compSize);
      byte[] out = new byte[uncompSize];
      Inflater inf = new Inflater(true);
      try {
        inf.setInput(slice);
        int off = 0;
        while (off < uncompSize && !inf.finished()) {
          int n = inf.inflate(out, off, uncompSize - off);
          if (n == 0) {
            if (inf.needsInput() || inf.needsDictionary()) {
              throw new IOException("Truncated deflate stream for " + entry.getName());
            }
          }
          off += n;
        }
        if (off != uncompSize) throw new IOException("Expected " + uncompSize + " bytes for " + entry.getName() + ", got " + off);
        return out;
      } catch (DataFormatException e) {
        throw new IOException("Corrupt deflate stream for " + entry.getName(), e);
      } finally {
        inf.end();
      }
    }
    throw new IOException("Unsupported zip method " + entry.getMethod() + " for " + entry.getName());
  }

  /** Returns the names of all entries under {@code assets/} without opening a ZipFile. */
  List<String> listAssetNames() {
    if (mapped == null) {
      List<String> names = new ArrayList<>();
      Enumeration<? extends ZipEntry> en = zipFile.entries();
      while (en.hasMoreElements()) {
        String n = en.nextElement().getName();
        if (n.startsWith("assets/")) names.add(n);
      }
      return names;
    }
    List<String> names = new ArrayList<>();
    int p = cenStart;
    while (p < cenEnd) {
      int nameLen = mapped.getShort(p + 28) & 0xffff;
      int extraLen = mapped.getShort(p + 30) & 0xffff;
      int commentLen = mapped.getShort(p + 32) & 0xffff;
      if (nameLen >= 7 && startsWithAssets(mapped, p + 46)) {
        byte[] nb = new byte[nameLen];
        mapped.get(p + 46, nb);
        names.add(new String(nb, StandardCharsets.UTF_8));
      }
      p += 46 + nameLen + extraLen + commentLen;
    }
    return names;
  }

  private static boolean startsWithAssets(ByteBuffer buf, int off) {
    for (int i = 0; i < ASSETS_PREFIX.length; i++) {
      if (buf.get(off + i) != ASSETS_PREFIX[i]) return false;
    }
    return true;
  }

  Enumeration<? extends ZipEntry> entries() {
    if (mapped == null) return zipFile.entries();
    List<ZipEntry> list = new ArrayList<>();
    int pos = cenStart;
    while (pos < cenEnd) {
      int nameLen = mapped.getShort(pos + 28) & 0xffff;
      int extraLen = mapped.getShort(pos + 30) & 0xffff;
      int commentLen = mapped.getShort(pos + 32) & 0xffff;
      byte[] nb = new byte[nameLen];
      mapped.get(pos + 46, nb);
      list.add(entryFromCen(pos, new String(nb, StandardCharsets.UTF_8)));
      pos += 46 + nameLen + extraLen + commentLen;
    }
    return Collections.enumeration(list);
  }
}
