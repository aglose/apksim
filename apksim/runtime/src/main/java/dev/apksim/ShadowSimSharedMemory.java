package dev.apksim;

import android.os.SharedMemory;
import android.system.ErrnoException;
import android.system.OsConstants;
import android.system.StructStat;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowSharedMemory;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * SharedMemory whose protection holds (issue 1058). Robolectric keeps the memory in a file and maps it to read and write
 * whatever was asked for, and setProtect had no shadow: it answered true and took nothing away, so what an app shared
 * read-only could still be written. The rules are ashmem's: every later map may do no more than the last setProtect left
 * (EPERM), what was taken away does not come back (false), and maps made before keep what they could do.
 *
 * <p>What is still allowed is kept in the file's permission bits, where native code reads and writes it too
 * (native/sharedmem.c): so every descriptor of the memory, whoever has it, gives the same answer.
 */
@Implements(SharedMemory.class)
public class ShadowSimSharedMemory extends ShadowSharedMemory {
  private static final int ALL = 7;  // PROT_READ | PROT_WRITE | PROT_EXEC
  /** The owner's and the group's bits, which say that a file is shared memory; the others' are what its maps may do. */
  private static final int MARK = 0630;

  @RealObject private SharedMemory memory;

  /** The framework's Closer closes the number, by itself: [fd], which a Parcel or a RandomAccessFile gave, may not too. */
  @Implementation
  protected void __constructor__(FileDescriptor fd) {
    Shadow.invokeConstructor(SharedMemory.class, memory, ClassParameter.from(FileDescriptor.class, fd));
    Descriptors.disown(fd);
  }

  @Implementation
  protected static FileDescriptor nCreate(String name, int size) throws ErrnoException {
    FileDescriptor fd = ShadowSharedMemory.nCreate(name, size);
    allow(fd, ALL);
    return fd;
  }

  /** The open file, which every descriptor of a memory shares (a number is another file's once it is closed); null for one that is no memory's. */
  private static StructStat region(FileDescriptor fd) {
    try {
      StructStat s = OsFiles.fstat(fd);
      return OsConstants.S_ISREG(s.st_mode) && (s.st_mode & 07770) == MARK ? s : null;
    } catch (ErrnoException e) {
      return null;
    }
  }

  @Implementation
  protected static int nGetSize(FileDescriptor fd) {
    StructStat s = region(fd);
    return s == null ? -1 : (int) s.st_size;
  }

  private static int allowed(FileDescriptor fd) {
    StructStat s = region(fd);
    if (s == null) return ALL;
    return ((s.st_mode & 4) != 0 ? OsConstants.PROT_READ : 0) | ((s.st_mode & 2) != 0 ? OsConstants.PROT_WRITE : 0)
        | ((s.st_mode & 1) != 0 ? OsConstants.PROT_EXEC : 0);
  }

  /** F_GET_SEALS (1034) of a memory: F_SEAL_SHRINK | F_SEAL_GROW, and F_SEAL_FUTURE_WRITE once PROT_WRITE is gone; -1 for another file. */
  static int seals(FileDescriptor fd) {
    if (region(fd) == null) return -1;
    return 0x02 | 0x04 | ((allowed(fd) & OsConstants.PROT_WRITE) != 0 ? 0 : 0x10);
  }

  /** What mmap of [fd] answers when it is a memory's and [prot] or [count] is more than it has, as native code's does (sharedmem_limit). */
  static void checkMap(FileDescriptor fd, long count, int prot) throws ErrnoException {
    StructStat s = region(fd);
    if (s == null) return;
    long page = LocalSockets.ShadowSimOs.hostPage();
    if (count > (s.st_size + page - 1) / page * page) throw new ErrnoException("mmap", OsConstants.EINVAL);
    if ((prot & ALL & ~allowed(fd)) != 0) throw new ErrnoException("mmap", OsConstants.EPERM);
  }

  private static void allow(FileDescriptor fd, int prot) throws ErrnoException {
    int bits = ((prot & OsConstants.PROT_READ) != 0 ? 4 : 0) | ((prot & OsConstants.PROT_WRITE) != 0 ? 2 : 0)
        | ((prot & OsConstants.PROT_EXEC) != 0 ? 1 : 0);
    Libc.call("fchmod", Descriptors.number(fd), MARK | bits);
  }

  /** 0, or the errno: only what is still allowed can be kept. */
  @Implementation
  protected static synchronized int nSetProt(FileDescriptor fd, int prot) {
    if (region(fd) == null || (prot & ~allowed(fd)) != 0) return OsConstants.EINVAL;
    try {
      allow(fd, prot);
      return 0;
    } catch (ErrnoException e) {
      return e.errno;
    }
  }

  @Implementation
  @Override
  protected ByteBuffer map(int prot, int offset, int length) throws ErrnoException {
    int size = memory.getSize();  // an IllegalStateException when it is closed
    if ((prot & ~ALL) != 0) throw new IllegalArgumentException("Invalid prot value");
    if (offset < 0) throw new IllegalArgumentException("Offset must be >= 0");
    if (length <= 0) throw new IllegalArgumentException("Length must be > 0");
    if (offset + length > size) throw new IllegalArgumentException("offset + length must not exceed getSize()");
    if ((prot & ~allowed(memory.getFileDescriptor())) != 0) throw new ErrnoException("mmap", OsConstants.EPERM);
    try (RandomAccessFile f = Descriptors.dupAsFile(memory.getFileDescriptor())) {
      ByteBuffer map = Descriptors.uninterruptible(f.getChannel()).map(FileChannel.MapMode.READ_WRITE, offset, length);
      return (prot & OsConstants.PROT_WRITE) == 0 ? map.asReadOnlyBuffer() : map;
    } catch (IOException e) {
      throw Errnos.of("mmap", e);
    }
  }

  /** The framework asks the descriptor for ashmem's mask or a memfd's seals; here it is a file whose protection lives in its mode (seals() exposes the matching F_GET_SEALS mask). */
  @Implementation
  protected boolean isRegionReadOnly() {
    memory.getSize();
    return (allowed(memory.getFileDescriptor()) & OsConstants.PROT_WRITE) == 0;
  }
}
