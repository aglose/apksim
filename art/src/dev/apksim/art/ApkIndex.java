package dev.apksim.art;

import java.io.*;
import java.nio.*;
import java.nio.channels.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.*;
import java.util.zip.*;

/**
 * The installed APK's directory, read once and kept, for the many small files a screen is made of. A ZipFile would
 * do the same but on Windows nobody could replace or delete the APK while the app runs. A FileChannel allows that.
 * Safe for any thread. Nothing closes it: the JDK closes a channel that is no longer referenced, so a thread that is
 * still reading an APK that has just been replaced is not cut off.
 */
final class ApkIndex {
  private static final int HEADER = 46, LOCAL = 30;
  private static final boolean WINDOWS = System.getProperty("os.name", "").startsWith("Windows");

  /** One reading of the directory. The table holds the place of each name in it plus one, by hash. */
  private record Directory(FileChannel file, long modified, long length, ByteBuffer bytes, long first, int[] table) {}

  private final Path apk;
  private volatile Directory directory;

  ApkIndex(Path apk) { this.apk = apk; }

  /** An entry's content, or null without such a file. */
  byte[] read(String name) throws IOException {
    return retry(d -> {
      int at = find(d, name);
      if (at < 0) return null;
      int method = u16(d.bytes, at + 10);
      long packed = u32(d.bytes, at + 20), size = u32(d.bytes, at + 24);
      if (size > 256 << 20 || packed > 256 << 20) throw new IOException("asset exceeds 256 MiB");
      if ((d.bytes.getShort(at + 8) & 1) != 0) throw new ZipException("encrypted ZIP entry " + name);
      long start = start(d, at);
      if (method == ZipEntry.STORED) return fill(d.file, start, (int) size, (int) size).array();
      if (method != ZipEntry.DEFLATED) throw new ZipException("invalid compression method " + method + " of " + name);
      Inflater inflater = new Inflater(true);
      try {
        // Without a zlib header, Inflater asks for one more byte after the data.
        inflater.setInput(fill(d.file, start, (int) packed, (int) packed + 1).array());
        byte[] out = new byte[(int) size];
        for (int n = 0; n < out.length;) {
          int more = inflater.inflate(out, n, out.length - n);
          if (more == 0) throw new EOFException("truncated ZIP entry " + name);
          n += more;
        }
        return out;
      } catch (DataFormatException e) {
        throw new ZipException("invalid data in ZIP entry " + name + ": " + e.getMessage());
      } finally { inflater.end(); }
    });
  }

  /** Metadata for one entry in the APK's central directory, resolved to its data offset. */
  record Entry(String name, int method, long offset, long packed, long size) {}

  /** Entry metadata, or null if absent. */
  Entry entry(String name) throws IOException {
    return retry(d -> {
      int at = find(d, name);
      if (at < 0) return null;
      if ((d.bytes.getShort(at + 8) & 1) != 0) throw new ZipException("encrypted ZIP entry " + name);
      int method = u16(d.bytes, at + 10);
      long packed = u32(d.bytes, at + 20), size = u32(d.bytes, at + 24);
      return new Entry(name, method, start(d, at), packed, size);
    });
  }

  /** Lock-free read/inflate of an APK entry into heap (small) or a file-backed read-only mapping. */
  ByteBuffer mapEntry(Entry e, long total) throws IOException {
    if (e.size < 0 || e.size > Integer.MAX_VALUE) throw new IOException("oversized ZIP entry " + e.name);
    int size = (int) e.size;
    if (e.method == ZipEntry.STORED) {
      if (!WINDOWS) {
        return retry(d -> d.file.map(FileChannel.MapMode.READ_ONLY, e.offset, size).order(ByteOrder.LITTLE_ENDIAN));
      }
      if (size <= 256 * 1024 && total <= 4 * 1024 * 1024) {
        byte[] bytes = new byte[size];
        readAt(e.offset, bytes, size);
        return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
      }
      java.nio.file.Path file = java.nio.file.Files.createTempFile("apksim-art-", ".bin");
      try (FileChannel out = FileChannel.open(file, java.nio.file.StandardOpenOption.READ,
          java.nio.file.StandardOpenOption.WRITE, java.nio.file.StandardOpenOption.DELETE_ON_CLOSE)) {
        byte[] buf = new byte[256 * 1024];
        long pos = e.offset, left = size;
        while (left > 0) {
          int chunk = (int) Math.min(buf.length, left);
          readAt(pos, buf, chunk);
          ByteBuffer src = ByteBuffer.wrap(buf, 0, chunk);
          while (src.hasRemaining()) out.write(src);
          pos += chunk;
          left -= chunk;
        }
        return out.map(FileChannel.MapMode.READ_ONLY, 0, size).order(ByteOrder.LITTLE_ENDIAN);
      }
    }
    if (e.method != ZipEntry.DEFLATED) throw new ZipException("invalid compression method " + e.method + " of " + e.name);
    if (e.packed > 256L << 20) throw new IOException("oversized compressed ZIP entry " + e.name);
    long packedLeft = e.packed, inPos = e.offset;
    // Stream compressed chunks via lock-free FileChannel.read with a bounded buffer so parallel
    // multidex inflation never spikes the managed heap with multi-megabyte compressed arrays.
    byte[] raw = new byte[(int) Math.min(64 * 1024, packedLeft) + 1];
    Inflater inflater = new Inflater(true);
    try {
      if (size <= 256 * 1024 && total <= 4 * 1024 * 1024) {
        byte[] out = new byte[size];
        for (int n = 0; n < size;) {
          if (inflater.needsInput()) {
            if (packedLeft <= 0) throw new EOFException("truncated ZIP entry " + e.name);
            int chunk = (int) Math.min(raw.length - 1, packedLeft);
            readAt(inPos, raw, chunk);
            inPos += chunk;
            packedLeft -= chunk;
            inflater.setInput(raw, 0, packedLeft == 0 ? chunk + 1 : chunk);
          }
          int more = inflater.inflate(out, n, size - n);
          if (more == 0 && (inflater.finished() || !inflater.needsInput())) throw new EOFException("truncated ZIP entry " + e.name);
          n += more;
        }
        return ByteBuffer.wrap(out).order(ByteOrder.LITTLE_ENDIAN);
      }
      java.nio.file.Path file = java.nio.file.Files.createTempFile("apksim-art-", ".bin");
      try (FileChannel out = FileChannel.open(file, java.nio.file.StandardOpenOption.READ,
          java.nio.file.StandardOpenOption.WRITE, java.nio.file.StandardOpenOption.DELETE_ON_CLOSE)) {
        byte[] buf = new byte[64 * 1024];
        int written = 0;
        while (written < size) {
          if (inflater.needsInput()) {
            if (packedLeft <= 0) throw new EOFException("truncated ZIP entry " + e.name);
            int chunk = (int) Math.min(raw.length - 1, packedLeft);
            readAt(inPos, raw, chunk);
            inPos += chunk;
            packedLeft -= chunk;
            inflater.setInput(raw, 0, packedLeft == 0 ? chunk + 1 : chunk);
          }
          int more = inflater.inflate(buf, 0, Math.min(buf.length, size - written));
          if (more == 0 && (inflater.finished() || !inflater.needsInput())) throw new EOFException("truncated ZIP entry " + e.name);
          if (more > 0) {
            ByteBuffer src = ByteBuffer.wrap(buf, 0, more);
            while (src.hasRemaining()) out.write(src);
            written += more;
          }
        }
        return out.map(FileChannel.MapMode.READ_ONLY, 0, size).order(ByteOrder.LITTLE_ENDIAN);
      }
    } catch (DataFormatException ex) {
      throw new ZipException("invalid data in ZIP entry " + e.name + ": " + ex.getMessage());
    } finally {
      inflater.end();
    }
  }

  /** Where the data of a stored entry starts and how long it is, or null when it is compressed. */
  long[] place(String name) throws IOException {
    return retry(d -> {
      int at = find(d, name);
      if (at < 0) throw new FileNotFoundException(name);
      return u16(d.bytes, at + 10) != ZipEntry.STORED ? null : new long[]{start(d, at), u32(d.bytes, at + 24)};
    });
  }

  /** Reads {@code length} bytes from absolute APK offset {@code offset} into {@code into}, reusing the open channel. */
  void readAt(long offset, byte[] into, int length) throws IOException {
    retry(d -> {
      ByteBuffer buf = ByteBuffer.wrap(into, 0, length);
      while (buf.hasRemaining()) {
        if (d.file.read(buf, offset + buf.position()) < 0) throw new EOFException("truncated APK");
      }
      return null;
    });
  }

  /** The sorted names of what a folder holds. Its own name ends in a slash. */
  String[] list(String folder) throws IOException {
    byte[] prefix = folder.getBytes(StandardCharsets.UTF_8);
    return retry(d -> {
      var names = new TreeSet<String>();
      for (int at = 0; at < d.bytes.limit(); at = next(d.bytes, at)) {
        int length = u16(d.bytes, at + 28), end = prefix.length;
        if (length <= end || !same(d.bytes, at, prefix, end)) continue;
        while (end < length && d.bytes.get(at + HEADER + end) != '/') end++;
        names.add(new String(d.bytes.array(), at + HEADER + prefix.length, end - prefix.length, StandardCharsets.UTF_8));
      }
      return names.toArray(String[]::new);
    });
  }

  private interface Use<T> { T of(Directory d) throws IOException; }

  /** An interrupt closes a channel for every thread that reads it, and an app interrupts its workers at any time. */
  private <T> T retry(Use<T> use) throws IOException {
    boolean interrupted = false;
    try {
      while (true) {
        try { return use.of(directory()); }
        catch (ClosedChannelException e) { interrupted |= Thread.interrupted(); }
      }
    } finally { if (interrupted) Thread.currentThread().interrupt(); }
  }

  /** Read again when a build has written a new APK there. One that is only gone stays readable. */
  private Directory directory() throws IOException {
    Directory d = directory;
    if (current(d)) return d;
    synchronized (this) {
      return current(directory) ? directory : (directory = open());
    }
  }

  private boolean current(Directory d) {
    if (d == null || !d.file.isOpen()) return false;
    File file = apk.toFile();
    long modified = file.lastModified();
    return modified == 0 || modified == d.modified && file.length() == d.length;
  }

  private Directory open() throws IOException {
    long modified = apk.toFile().lastModified();
    FileChannel file = FileChannel.open(apk);
    boolean done = false;
    try {
      long length = file.size();
      int tail = (int) Math.min(length, 22 + 0xffff);
      ByteBuffer end = fill(file, length - tail, tail, tail);
      int at = tail - 22;
      while (at >= 0 && (end.getInt(at) != 0x06054b50 || at + 22 + u16(end, at + 20) > tail)) at--;
      if (at < 0) throw new ZipException("no ZIP directory in " + apk);
      long size = u32(end, at + 12), offset = u32(end, at + 16), place = length - tail + at - size;
      if (offset == 0xffffffffL || size == 0xffffffffL) throw new ZipException("ZIP64 APK " + apk);
      if (place < offset || size > 256 << 20) throw new ZipException("invalid ZIP directory in " + apk);
      ByteBuffer bytes = fill(file, place, (int) size, (int) size);
      int count = 0;
      for (int p = 0; p < size; p = next(bytes, p), count++) {
        if (size - p < HEADER || bytes.getInt(p) != 0x02014b50 || next(bytes, p) > size)
          throw new ZipException("invalid ZIP directory in " + apk);
      }
      int[] table = new int[Integer.highestOneBit(Math.max(count, 1)) * 4];
      for (int p = 0; p < size; p = next(bytes, p)) {
        int slot = hash(bytes.array(), p + HEADER, u16(bytes, p + 28)) & table.length - 1;
        while (table[slot] != 0) slot = slot + 1 & table.length - 1;
        table[slot] = p + 1;
      }
      done = true;
      return new Directory(file, modified, length, bytes, place - offset, table);
    } finally { if (!done) file.close(); }
  }

  private static int find(Directory d, String text) {
    byte[] name = text.getBytes(StandardCharsets.UTF_8);
    if (text.endsWith("/")) return -1;
    int mask = d.table.length - 1;
    for (int slot = hash(name, 0, name.length) & mask; d.table[slot] != 0; slot = slot + 1 & mask) {
      int at = d.table[slot] - 1;
      if (u16(d.bytes, at + 28) == name.length && same(d.bytes, at, name, name.length)) return at;
    }
    return -1;
  }

  private static boolean same(ByteBuffer directory, int at, byte[] name, int length) {
    return Arrays.equals(directory.array(), at + HEADER, at + HEADER + length, name, 0, length);
  }

  private static int hash(byte[] bytes, int from, int length) {
    int h = 0;
    for (int i = from; i < from + length; i++) h = h * 31 + bytes[i];
    return h ^ h >>> 15;
  }

  private static int next(ByteBuffer d, int at) { return at + HEADER + u16(d, at + 28) + u16(d, at + 30) + u16(d, at + 32); }

  /** Its own header, whose extra field can differ from the directory's, comes first. */
  private static long start(Directory d, int at) throws IOException {
    long local = d.first + u32(d.bytes, at + 42);
    ByteBuffer header = fill(d.file, local, LOCAL, LOCAL);
    if (header.getInt(0) != 0x04034b50) throw new ZipException("invalid ZIP entry header");
    return local + LOCAL + u16(header, 26) + u16(header, 28);
  }

  private static ByteBuffer fill(FileChannel file, long at, int count, int capacity) throws IOException {
    ByteBuffer bytes = ByteBuffer.allocate(capacity).order(ByteOrder.LITTLE_ENDIAN).limit(count);
    while (bytes.hasRemaining()) if (file.read(bytes, at + bytes.position()) < 0) throw new EOFException("truncated APK");
    return bytes;
  }

  private static int u16(ByteBuffer b, int at) { return Short.toUnsignedInt(b.getShort(at)); }
  private static long u32(ByteBuffer b, int at) { return Integer.toUnsignedLong(b.getInt(at)); }
}
