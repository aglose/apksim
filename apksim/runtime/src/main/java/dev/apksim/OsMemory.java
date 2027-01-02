package dev.apksim;

import android.system.ErrnoException;
import android.system.OsConstants;
import java.io.FileDescriptor;
import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.util.Map;
import java.util.TreeMap;

/**
 * android.system.Os's mmap, munmap, msync, mincore, mlock and munlock (LocalSockets.ShadowSimLinux; issue 1172): the host's
 * system calls, so an address is good for native code and a file mapped shared is written. They answered 0 and did nothing.
 * Pages are the host's (16 KB on Apple Silicon), as sysconf says.
 *
 * <p>The process is the JVM's too. MAP_FIXED replaces what is at an address without asking, so it is only done inside what
 * the app mapped here; munmap is passed on whatever the address, as native code's is, since that may have mapped it.
 */
final class OsMemory {
  private OsMemory() {}

  /** What mmap here gave and munmap has not taken back, by page: start to end. Locked while it changes, with the call. */
  private static final TreeMap<Long, Long> MAPPED = new TreeMap<>();

  static long mmap(long address, long count, int prot, int flags, FileDescriptor fd, long offset) throws ErrnoException {
    boolean anonymous = (flags & OsConstants.MAP_ANONYMOUS) != 0;
    int n = anonymous || fd == null ? -1 : Descriptors.number(fd);
    if (n >= 0) ShadowSimSharedMemory.checkMap(fd, count, prot);
    synchronized (MAPPED) {
      if ((flags & OsConstants.MAP_FIXED) != 0 && (count <= 0 || !apps(address, address + pages(count)))) throw new ErrnoException("mmap", OsConstants.EINVAL);
      long at = Libc.callLong("mmap", address, count, prot, Libc.mapFlags(flags), n, offset);
      forget(at, at + pages(count));  // the app's own, replaced
      MAPPED.put(at, at + pages(count));
      return at;
    }
  }

  static void munmap(long address, long count) throws ErrnoException {
    synchronized (MAPPED) {
      Libc.call("munmap", address, count);
      forget(address, address + pages(count));
    }
  }

  static void msync(long address, long count, int flags) throws ErrnoException {
    int both = OsConstants.MS_SYNC | OsConstants.MS_ASYNC;
    if ((flags & ~(both | OsConstants.MS_INVALIDATE)) != 0 || (flags & both) == both) throw new ErrnoException("msync", OsConstants.EINVAL);
    if (count == 0 && address % LocalSockets.ShadowSimOs.hostPage() == 0) return;  // EINVAL on a Mac
    boolean sync = (flags & OsConstants.MS_SYNC) != 0;
    Libc.call("msync", address, count, sync && HostOs.MAC ? flags & ~OsConstants.MS_SYNC | 0x10 : flags);
  }

  /** [there]: a byte for each page. One too short is EFAULT; the device's writes past its end. */
  static void mincore(long address, long count, byte[] there) throws ErrnoException {
    long page = LocalSockets.ShadowSimOs.hostPage();
    if (address % page != 0) throw new ErrnoException("mincore", OsConstants.EINVAL);
    int n = (int) Math.min(Integer.MAX_VALUE, pages(count) / page);
    if (n < 0 || n > there.length) throw new ErrnoException("mincore", OsConstants.EFAULT);
    if (n == 0) return;
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment answer = arena.allocate(n);
      if (HostOs.MAC) Libc.call("msync", address, count, OsConstants.MS_ASYNC);  // a Mac's mincore has no error for what is not mapped
      Libc.call("mincore", address, count, answer);
      for (int i = 0; i < n; i++) there[i] = (byte) (answer.get(ValueLayout.JAVA_BYTE, i) & 1);  // a Mac tells more in the other bits
    } catch (ErrnoException e) {
      throw new ErrnoException("mincore", e.errno);
    }
  }

  /** mlock and munlock. */
  static void lock(String call, long address, long count) throws ErrnoException {
    Libc.call(call, address, count);
  }

  private static long pages(long count) {
    long page = LocalSockets.ShadowSimOs.hostPage();
    return (count + page - 1) / page * page;
  }

  /** Whether all of [from, to) is the app's, in one mapping or several side by side. */
  private static boolean apps(long from, long to) {
    for (long at = from; at < to; ) {
      Map.Entry<Long, Long> m = MAPPED.floorEntry(at);
      if (m == null || m.getValue() <= at) return false;
      at = m.getValue();
    }
    return true;
  }

  private static void forget(long from, long to) {
    for (Map.Entry<Long, Long> m; (m = MAPPED.lowerEntry(to)) != null && m.getValue() > from; ) {
      MAPPED.remove(m.getKey());
      if (m.getValue() > to) MAPPED.put(to, m.getValue());
      if (m.getKey() < from) {
        MAPPED.put(m.getKey(), from);
        return;
      }
    }
  }
}
