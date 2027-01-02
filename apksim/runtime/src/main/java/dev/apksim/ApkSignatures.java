package dev.apksim;

import android.content.pm.SigningInfo;
import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.IOException;
import java.lang.foreign.Arena;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.channels.FileChannel;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.StandardCharsets;
import java.security.DigestException;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import java.util.zip.ZipEntry;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * What the framework's APK verifier (android.util.apk, behind PackageManager.getVerifiedSigningInfo) lacks on a JVM. The
 * verifier itself is the framework's own: which scheme is tried, what is digested and what is refused are its answers.
 * Its JDK internals are in {@link JdkInternals}. docs/internals/robolectric-overrides.md "Stand-ins for the JDK classes
 * the framework calls".
 */
public final class ApkSignatures {
  private ApkSignatures() {}

  /** How schemes v2 and up read the file, 1 MB at a time: the framework wraps its own mmap in a java.nio.DirectByteBuffer. */
  @Implements(className = "android.util.apk.MemoryMappedFileDataSource", isInAndroidSdk = false)
  public static class ShadowSimMappedFile {
    @RealObject private Object self;

    /** [digester] is an android.util.apk.DataDigester, an interface of the framework's own package. */
    @Implementation
    protected void feedIntoDataDigester(@org.robolectric.annotation.ClassName("android.util.apk.DataDigester") Object digester,
        long offset, int size) throws IOException, DigestException {
      FileDescriptor fd = ReflectionHelpers.getField(self, "mFd");
      long start = ReflectionHelpers.<Long>getField(self, "mFilePosition") + offset;
      try (Arena arena = Arena.ofConfined()) {
        // The descriptor is the caller's to close, not this stream's.
        ByteBuffer part = new FileInputStream(fd).getChannel().map(FileChannel.MapMode.READ_ONLY, start, size, arena).asByteBuffer();
        ReflectionHelpers.callInstanceMethod(digester, "consume", ClassParameter.from(ByteBuffer.class, part));
      }
    }
  }

  /**
   * How scheme v1 reads the archive: libziparchive's part of android.util.jar.StrictJarFile, whose natives found no entry
   * in any file. Refuses what libziparchive does: two entries of one name, bytes after the end record, names that are not
   * UTF-8, a local header that disagrees with the central directory. A ZIP64 archive is refused too, unlike there.
   */
  @Implements(className = "android.util.jar.StrictJarFile", isInAndroidSdk = false)
  public static class ShadowSimStrictJarFile {
    private static final Map<Long, Object> OPEN = new ConcurrentHashMap<>();
    private static final AtomicLong LAST = new AtomicLong();

    private record Iteration(Archive archive, Iterator<String> names) {}

    private static long handle(Object o) {
      long h = LAST.incrementAndGet();
      OPEN.put(h, o);
      return h;
    }

    @Implementation
    protected static long nativeOpenJarFile(String name, int fd) throws IOException {
      return handle(new Archive(fd));
    }

    @Implementation
    protected static long nativeStartIteration(long archive, String prefix) {
      Archive a = (Archive) OPEN.get(archive);
      return handle(new Iteration(a, a.directory.keySet().stream().filter(n -> n.startsWith(prefix)).iterator()));
    }

    /** The next entry; null after the last one, or at one that is broken. */
    @Implementation
    protected static ZipEntry nativeNextEntry(long iteration) {
      Iteration i = (Iteration) OPEN.get(iteration);
      ZipEntry e = i != null && i.names.hasNext() ? i.archive.find(i.names.next()) : null;
      if (e == null) OPEN.remove(iteration);
      return e;
    }

    @Implementation
    protected static ZipEntry nativeFindEntry(long archive, String name) {
      return ((Archive) OPEN.get(archive)).find(name);
    }

    @Implementation
    protected static void nativeClose(long archive) {
      if (OPEN.remove(archive) instanceof Archive a) {
        OPEN.values().removeIf(o -> o instanceof Iteration i && i.archive == a);
        a.close();
      }
    }
  }

  /**
   * SigningInfo as the framework has it. Robolectric's shadow answers only what a test told it (null, for the signers of
   * one the framework made), and writes that to a Parcel.
   */
  @Implements(SigningInfo.class)
  public static class ShadowSimSigningInfo {}

  /**
   * An entry that knows where its data starts: ZipEntry.getDataOffset, which libcore added. Its method is the archive's
   * number, any number: the framework inflates all but the stored ones, and the JDK's setMethod refuses the rest.
   */
  static final class Entry extends ZipEntry {
    final long dataOffset;
    private final int method;

    Entry(String name, int method, long dataOffset) {
      super(name);
      this.method = method;
      this.dataOffset = dataOffset;
    }

    @Override
    public int getMethod() {
      return method;
    }
  }

  /** A ZIP file read as system/libziparchive reads it (zip_archive.cc: MapCentralDirectory, ParseZipArchive, FindEntry). */
  private static final class Archive {
    private static final int END = 0x06054b50, CENTRAL = 0x02014b50, LOCAL = 0x04034b50;
    private static final int END_SIZE = 22, CENTRAL_SIZE = 46, LOCAL_SIZE = 30;
    private static final int DATA_DESCRIPTOR = 1 << 3;

    private final FileInputStream file;
    private final long directoryOffset;
    /** Each entry's record in the central directory, by name. */
    final Map<String, ByteBuffer> directory = new LinkedHashMap<>();

    Archive(int fd) throws IOException {
      file = new FileInputStream(Descriptors.owning(Descriptors.dup(fd)));  // read by position: the offset the two share stays
      try {
        long length = file.getChannel().size();
        if (length < END_SIZE) throw new IOException("Invalid file");
        int tail = (int) Math.min(length, 0xffff + END_SIZE);
        ByteBuffer b = read(length - tail, tail);
        int end = tail - END_SIZE;
        while (end >= 0 && b.getInt(end) != END) end--;
        if (end < 0 || end + END_SIZE + u16(b, end + 20) != tail) throw new IOException("Invalid file");
        int count = u16(b, end + 10);
        long size = u32(b, end + 12);
        directoryOffset = u32(b, end + 16);
        if (count == 0xffff || size == 0xffffffffL || directoryOffset == 0xffffffffL) throw new IOException("ZIP64 is not supported");
        if (directoryOffset + size > length - tail + end) throw new IOException("Invalid offset");
        if (count == 0) throw new IOException("Empty archive");
        if (read(0, 4).getInt(0) != LOCAL) throw new IOException("Invalid file");

        ByteBuffer records = read(directoryOffset, (int) size);
        for (int i = 0, at = 0; i < count; i++) {
          if (at + CENTRAL_SIZE > size || records.getInt(at) != CENTRAL) throw new IOException("Invalid file");
          int name = u16(records, at + 28);
          int next = at + CENTRAL_SIZE + name + u16(records, at + 30) + u16(records, at + 32);
          if (next > size || u32(records, at + 42) >= directoryOffset) throw new IOException("Invalid file");
          if (directory.put(name(records.slice(at + CENTRAL_SIZE, name)), records.slice(at, next - at).order(ByteOrder.LITTLE_ENDIAN)) != null) {
            throw new IOException("Duplicate entry");
          }
          at = next;
        }
      } catch (IOException | RuntimeException e) {
        close();
        throw e;
      }
    }

    /** The entry, or null when there is none or its local header says something else than the central directory. */
    ZipEntry find(String name) {
      ByteBuffer central = directory.get(name);
      if (central == null) return null;
      try {
        long crc = u32(central, 16), compressed = u32(central, 20), size = u32(central, 24), header = u32(central, 42);
        int nameLength = u16(central, 28);
        if (header + LOCAL_SIZE + nameLength > directoryOffset) return null;
        ByteBuffer local = read(header, LOCAL_SIZE + nameLength);
        if (local.getInt(0) != LOCAL || u16(local, 26) != nameLength
            || !local.slice(LOCAL_SIZE, nameLength).equals(central.slice(CENTRAL_SIZE, nameLength))) return null;
        if ((u16(local, 6) & DATA_DESCRIPTOR) == 0
            && (u32(local, 14) != crc || u32(local, 18) != compressed || u32(local, 22) != size)) return null;
        int method = u16(central, 10);
        long data = header + LOCAL_SIZE + nameLength + u16(local, 28);
        if (data + (method == ZipEntry.STORED ? Math.max(compressed, size) : compressed) > directoryOffset) return null;
        Entry e = new Entry(name, method, data);
        e.setCrc(crc);
        e.setCompressedSize(compressed);
        e.setSize(size);
        return e;
      } catch (IOException e) {
        return null;
      }
    }

    private static String name(ByteBuffer utf8) throws IOException {
      try {
        String name = StandardCharsets.UTF_8.newDecoder().decode(utf8).toString();
        if (!name.isEmpty() && name.indexOf(0) < 0) return name;
      } catch (CharacterCodingException e) {
        // refused below
      }
      throw new IOException("Invalid entry name");
    }

    private ByteBuffer read(long position, int size) throws IOException {
      ByteBuffer b = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN);
      while (b.hasRemaining()) {
        if (file.getChannel().read(b, position + b.position()) < 0) throw new IOException("I/O error");
      }
      return b.flip();
    }

    private static int u16(ByteBuffer b, int at) {
      return b.getShort(at) & 0xffff;
    }

    private static long u32(ByteBuffer b, int at) {
      return b.getInt(at) & 0xffffffffL;
    }

    void close() {
      try {
        file.close();
      } catch (IOException ignored) {
        // Only read from.
      }
    }
  }
}
