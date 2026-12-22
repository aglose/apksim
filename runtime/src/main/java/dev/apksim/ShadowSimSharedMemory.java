package dev.apksim;

import android.os.SharedMemory;
import android.system.ErrnoException;
import android.system.OsConstants;
import java.io.FileDescriptor;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowSharedMemory;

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
  private static final String MARK = "rw--wx";

  @RealObject private SharedMemory memory;

  @Implementation
  protected static FileDescriptor nCreate(String name, int size) throws ErrnoException {
    FileDescriptor fd = ShadowSharedMemory.nCreate(name, size);
    allow(fd, ALL);
    return fd;
  }

  private static int allowed(FileDescriptor fd) {
    try {
      String bits = PosixFilePermissions.toString(Files.getPosixFilePermissions(Path.of(RemoteFds.pathOf(fd))));
      if (bits.startsWith(MARK)) {
        return (bits.charAt(6) == 'r' ? OsConstants.PROT_READ : 0) | (bits.charAt(7) == 'w' ? OsConstants.PROT_WRITE : 0)
            | (bits.charAt(8) == 'x' ? OsConstants.PROT_EXEC : 0);
      }
    } catch (IOException | ReflectiveOperationException e) {
      // The file is gone, and Robolectric maps it by its path.
    }
    return ALL;
  }

  private static boolean allow(FileDescriptor fd, int prot) {
    String bits = MARK + ((prot & OsConstants.PROT_READ) != 0 ? "r" : "-") + ((prot & OsConstants.PROT_WRITE) != 0 ? "w" : "-")
        + ((prot & OsConstants.PROT_EXEC) != 0 ? "x" : "-");
    try {
      Files.setPosixFilePermissions(Path.of(RemoteFds.pathOf(fd)), PosixFilePermissions.fromString(bits));
      return true;
    } catch (IOException | ReflectiveOperationException e) {
      return false;
    }
  }

  /** 0, or the errno: only what is still allowed can be kept. */
  @Implementation
  protected static synchronized int nSetProt(FileDescriptor fd, int prot) {
    return (prot & ~allowed(fd)) == 0 && allow(fd, prot) ? 0 : OsConstants.EINVAL;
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
