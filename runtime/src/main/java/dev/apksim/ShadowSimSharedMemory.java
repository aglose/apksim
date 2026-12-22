package dev.apksim;

import android.os.SharedMemory;
import android.system.ErrnoException;
import android.system.OsConstants;
import java.io.FileDescriptor;
import java.nio.ByteBuffer;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowSharedMemory;

/**
 * SharedMemory whose protection holds (issue 1058). Robolectric keeps the memory in a file and maps it to read and write
 * whatever was asked for, and setProtect had no shadow: it answered true and took nothing away, so what an app shared
 * read-only could still be written. The rules are ashmem's: every later map may do no more than the last setProtect left
 * (EPERM), what was taken away does not come back (false), and maps made before keep what they could do.
 */
@Implements(SharedMemory.class)
public class ShadowSimSharedMemory extends ShadowSharedMemory {
  private static final int ALL = 7;  // PROT_READ | PROT_WRITE | PROT_EXEC
  /** What each memory's maps may do where that is not all, by its descriptor's number, which a Parcel's copy has too. */
  private static final Map<Integer, Integer> allowed = new ConcurrentHashMap<>();

  /** Between tests (SimTestEnvironment.resetState). */
  static void resetAllowed() {
    allowed.clear();
  }

  @RealObject private SharedMemory memory;

  @Implementation
  protected static FileDescriptor nCreate(String name, int size) throws ErrnoException {
    FileDescriptor fd = ShadowSharedMemory.nCreate(name, size);
    allowed.remove(Descriptors.number(fd));  // the number may have been another's
    return fd;
  }

  private static int allowed(FileDescriptor fd) {
    return allowed.getOrDefault(Descriptors.number(fd), ALL);
  }

  /** 0, or the errno: only what is still allowed can be kept. */
  @Implementation
  protected static int nSetProt(FileDescriptor fd, int prot) {
    Integer now = allowed.compute(Descriptors.number(fd), (n, was) -> (prot & ~(was == null ? ALL : was)) == 0 ? (Integer) prot : was);
    return now != null && now == prot ? 0 : OsConstants.EINVAL;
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
    ByteBuffer map = super.map(prot, offset, length);
    return (prot & OsConstants.PROT_WRITE) == 0 ? map.asReadOnlyBuffer() : map;
  }

  /** The framework asks the descriptor for ashmem's mask or a memfd's seals; here it is a file and has neither. */
  @Implementation
  protected boolean isRegionReadOnly() {
    memory.getSize();
    return (allowed(memory.getFileDescriptor()) & OsConstants.PROT_WRITE) == 0;
  }
}
