package dev.apksim.art;

import java.io.IOException;
import java.util.*;

/**
 * Guest virtual memory mappings for android.system.Os (mmap/munmap/msync/mlock/munlock/mincore)
 * and raw sun.misc.Unsafe address access. Stays entirely inside Java heap buffers; never touches host memory.
 */
final class GuestMemory {
  static final int PAGE = 4096;
  private static final long BASE = 0x2000_0000L;
  private static final int PROT_READ = 1, PROT_WRITE = 2;
  private static final int MAP_SHARED = 1, MAP_PRIVATE = 2, MAP_FIXED = 16, MAP_ANONYMOUS = 32;
  private static final int MS_ASYNC = 1, MS_SYNC = 4;
  private static final int EACCES = 13, EBADF = 9, EINVAL = 22, ENOMEM = 12, EPERM = 1;

  private static final class Region {
    long start;
    long length; // page-aligned span
    long requested; // user byte length (for file flush)
    int prot;
    boolean shared;
    byte[] backing; // for anonymous / private / file-copy
    Descriptors.SharedBlock sharedBlock; // direct alias for SharedMemory
    GuestFiles.Node fileNode; // for MAP_SHARED on a regular file
    GuestFiles storage;
    long fileOffset;
    int backingOffset; // offset inside backing/sharedBlock for start
    BitSet dirtyPages; // pages written through this mapping (for MAP_SHARED file sync)

    long end() { return start + length; }

    byte get(long addr) {
      int idx = backingOffset + (int) (addr - start);
      if (sharedBlock != null) return sharedBlock.bytes[idx];
      return backing[idx];
    }

    void put(long addr, byte value) {
      int idx = backingOffset + (int) (addr - start);
      if (sharedBlock != null) {
        sharedBlock.bytes[idx] = value;
      } else {
        backing[idx] = value;
        if (shared && fileNode != null) {
          if (dirtyPages == null) dirtyPages = new BitSet();
          dirtyPages.set((int) ((addr - start) / PAGE));
        }
      }
    }

    void sync() throws IOException {
      if (!shared || fileNode == null || (prot & PROT_WRITE) == 0 || dirtyPages == null || dirtyPages.isEmpty()) return;
      synchronized (storage) {
        long fileEnd = Math.min(requested, Math.max(0L, fileNode.size - fileOffset));
        for (int p = dirtyPages.nextSetBit(0); p >= 0; p = dirtyPages.nextSetBit(p + 1)) {
          long relOff = (long) p * PAGE;
          if (relOff >= fileEnd) break;
          int count = (int) Math.min(PAGE, fileEnd - relOff);
          if (count > 0) {
            fileNode.write((int) (fileOffset + relOff), backing, backingOffset + (int) relOff, count);
          }
        }
        fileNode.modified = System.currentTimeMillis();
        dirtyPages.clear();
      }
    }
  }

  private final TreeMap<Long, Region> regions = new TreeMap<>();
  private long cursor = BASE;

  static GuestMemory of(Vm vm) { return vm.state(GuestMemory.class, ignored -> new GuestMemory()); }

  private static long alignUp(long n) { return (n + PAGE - 1) & -(long) PAGE; }

  synchronized long mmap(Vm vm, long address, long byteCount, int prot, int flags, Object fd, long offset) {
    if (byteCount <= 0 || offset < 0 || (offset & (PAGE - 1)) != 0) return -EINVAL;
    boolean shared = (flags & MAP_SHARED) != 0, priv = (flags & MAP_PRIVATE) != 0;
    if (shared == priv) return -EINVAL; // must specify exactly one of MAP_SHARED or MAP_PRIVATE
    boolean anon = (flags & MAP_ANONYMOUS) != 0;
    boolean fixed = (flags & MAP_FIXED) != 0;
    if (fixed && (address <= 0 || (address & (PAGE - 1)) != 0)) return -EINVAL;
    long aligned = alignUp(byteCount);
    if (aligned <= 0 || aligned > (256L << 20)) return -ENOMEM;

    byte[] data = null;
    Descriptors.SharedBlock block = null;
    GuestFiles.Node fileNode = null;
    if (anon) {
      data = new byte[(int) aligned];
    } else {
      Object open = GuestOs.openOf(fd);
      if (open == null) return -EBADF;
      if (open instanceof Descriptors.SharedBlock sb) {
        if (offset + byteCount > sb.size()) return -EINVAL;
        if ((prot & ~sb.protection()) != 0) return -EPERM;
        if (shared) {
          block = sb;
        } else {
          data = new byte[(int) aligned];
          System.arraycopy(sb.bytes, (int) offset, data, 0, (int) byteCount);
        }
      } else if (open instanceof GuestFiles.Cursor c) {
        if (!c.read) return -EACCES;
        if (shared && (prot & PROT_WRITE) != 0 && !c.write) return -EACCES;
        data = new byte[(int) aligned];
        synchronized (vm.storage) {
          GuestFiles.Node n = c.node();
          if (n == null) return -EBADF;
          int avail = (int) Math.max(0L, Math.min(byteCount, n.size - offset));
          if (avail > 0) {
            try { n.read((int) offset, data, 0, avail); }
            catch (IOException e) { return -EINVAL; }
          }
          if (shared) fileNode = n;
        }
      } else {
        return -EBADF;
      }
    }

    long at;
    if (fixed) {
      // Unmap any overlapping regions in [address, address + aligned).
      unmapRange(address, aligned, false);
      at = address;
    } else {
      at = cursor;
      cursor = alignUp(cursor + aligned) + PAGE; // leave a guard page between mappings
    }

    Region r = new Region();
    r.start = at;
    r.length = aligned;
    r.requested = byteCount;
    r.prot = prot;
    r.shared = shared;
    r.backing = data;
    r.sharedBlock = block;
    r.fileNode = fileNode;
    r.storage = vm.storage;
    r.fileOffset = offset;
    r.backingOffset = block != null ? (int) offset : 0;
    regions.put(at, r);
    return at;
  }

  private void unmapRange(long address, long aligned, boolean sync) {
    long end = address + aligned;
    List<Region> overlapping = new ArrayList<>();
    var floor = regions.floorEntry(address);
    if (floor != null && floor.getValue().end() > address) overlapping.add(floor.getValue());
    for (Region r : regions.subMap(address, false, end, false).values()) overlapping.add(r);
    for (Region r : overlapping) {
      if (sync) {
        try { r.sync(); } catch (IOException ignored) {}
      }
      regions.remove(r.start);
      if (r.start < address) {
        Region left = slice(r, r.start, address - r.start);
        regions.put(left.start, left);
      }
      if (r.end() > end) {
        Region right = slice(r, end, r.end() - end);
        regions.put(right.start, right);
      }
    }
  }

  private static Region slice(Region r, long newStart, long newLen) {
    Region s = new Region();
    long delta = newStart - r.start;
    s.start = newStart;
    s.length = newLen;
    s.requested = Math.max(0, Math.min(newLen, r.requested - delta));
    s.prot = r.prot;
    s.shared = r.shared;
    s.backing = r.backing;
    s.sharedBlock = r.sharedBlock;
    s.fileNode = r.fileNode;
    s.storage = r.storage;
    s.fileOffset = r.fileOffset + delta;
    s.backingOffset = r.backingOffset + (int) delta;
    return s;
  }

  synchronized int munmap(long address, long byteCount) {
    if ((address & (PAGE - 1)) != 0 || byteCount <= 0) return -EINVAL;
    unmapRange(address, alignUp(byteCount), true);
    return 0;
  }

  private boolean allMapped(long address, long byteCount) {
    long end = address + alignUp(byteCount);
    long p = address;
    while (p < end) {
      var entry = regions.floorEntry(p);
      if (entry == null || entry.getValue().end() <= p) return false;
      p = entry.getValue().end();
    }
    return true;
  }

  synchronized int msync(long address, long byteCount, int flags) {
    if ((address & (PAGE - 1)) != 0) return -EINVAL;
    if ((flags & MS_SYNC) != 0 && (flags & MS_ASYNC) != 0) return -EINVAL;
    if (byteCount < 0) return -EINVAL;
    if (byteCount == 0) return 0;
    if (!allMapped(address, byteCount)) return -ENOMEM;
    long end = address + alignUp(byteCount);
    var floor = regions.floorEntry(address);
    if (floor != null && floor.getValue().end() > address) {
      try { floor.getValue().sync(); } catch (IOException e) { return -EINVAL; }
    }
    for (Region r : regions.subMap(address, false, end, false).values()) {
      try { r.sync(); } catch (IOException e) { return -EINVAL; }
    }
    return 0;
  }

  synchronized int mlock(long address, long byteCount) {
    if (byteCount < 0) return -EINVAL;
    if (byteCount == 0) return 0;
    long start = address & -(long) PAGE;
    long len = (address - start) + byteCount;
    return allMapped(start, len) ? 0 : -ENOMEM;
  }

  synchronized int munlock(long address, long byteCount) {
    return mlock(address, byteCount);
  }

  synchronized int mincore(long address, long byteCount, byte[] vector) {
    if ((address & (PAGE - 1)) != 0 || byteCount < 0) return -EINVAL;
    if (byteCount == 0) return 0;
    long pages = (byteCount + PAGE - 1) / PAGE;
    if (vector == null || vector.length < pages) return -14; // EFAULT
    if (!allMapped(address, byteCount)) return -ENOMEM;
    for (int i = 0; i < pages; i++) vector[i] = 1;
    return 0;
  }

  private Region find(long addr, int size) {
    var entry = regions.floorEntry(addr);
    if (entry == null) throw new IllegalArgumentException("unmapped guest address 0x" + Long.toHexString(addr));
    Region r = entry.getValue();
    if (addr + size > r.end()) throw new IllegalArgumentException("guest memory access past mapping at 0x" + Long.toHexString(addr));
    return r;
  }

  synchronized byte getByte(long addr) { return find(addr, 1).get(addr); }
  synchronized void putByte(long addr, byte value) { find(addr, 1).put(addr, value); }

  synchronized short getShort(long addr) {
    Region r = find(addr, 2);
    return (short) ((r.get(addr) & 0xff) | ((r.get(addr + 1) & 0xff) << 8));
  }
  synchronized void putShort(long addr, short value) {
    Region r = find(addr, 2);
    r.put(addr, (byte) value);
    r.put(addr + 1, (byte) (value >> 8));
  }

  synchronized int getInt(long addr) {
    Region r = find(addr, 4);
    return (r.get(addr) & 0xff) | ((r.get(addr + 1) & 0xff) << 8)
        | ((r.get(addr + 2) & 0xff) << 16) | ((r.get(addr + 3) & 0xff) << 24);
  }
  synchronized void putInt(long addr, int value) {
    Region r = find(addr, 4);
    for (int i = 0; i < 4; i++) r.put(addr + i, (byte) (value >> (8 * i)));
  }

  synchronized long getLong(long addr) {
    Region r = find(addr, 8);
    long v = 0;
    for (int i = 0; i < 8; i++) v |= (r.get(addr + i) & 0xffL) << (8 * i);
    return v;
  }
  synchronized void putLong(long addr, long value) {
    Region r = find(addr, 8);
    for (int i = 0; i < 8; i++) r.put(addr + i, (byte) (value >> (8 * i)));
  }
}
