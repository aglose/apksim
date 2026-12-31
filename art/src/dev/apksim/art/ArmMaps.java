package dev.apksim.art;

import java.util.TreeMap;

/** mmap's address ranges, above the 4 GiB that images and the heap use. A PROT_NONE reservation costs nothing.
 * Accessible ranges count against the guest limit and take host memory page by page as they are touched. */
final class ArmMaps {
  private static final long LOW = ArmMemory.ANONYMOUS, HIGH = ArmMemory.BLOCKS;
  private final ArmMemory mem;
  private final TreeMap<Long, Long> reserved = new TreeMap<>();

  ArmMaps(ArmMemory mem) { this.mem = mem; }

  private static long pages(long size) { return size + 4095 & -4096L; }

  private boolean contains(long base, long end) {
    var r = reserved.floorEntry(base);
    while (r != null && r.getValue() > base) {
      if (end <= r.getValue()) return true;
      base = r.getValue();
      r = reserved.floorEntry(base); // an adjacent mapping
    }
    return false;
  }

  private static int access(int prot) { return (prot & 1) * ArmMemory.READ | prot & ArmMemory.WRITE | (prot & 4) >> 2; }

  // Linux allows a write-only or executable mapping to be read too. An app may have writable code: its JIT needs it.
  private static boolean valid(int prot) { return (prot & ~7) == 0; }
  static int readable(int prot) { return prot == 0 ? 0 : access(prot | 1); }

  private boolean room(long length) { return length <= ArmMemory.LIMIT - mem.used(); }

  synchronized long map(long hint, long size, int prot, boolean fixed) {
    if (size <= 0 || size > HIGH - LOW || !valid(prot)) return -1;
    if (mem.host != null) {
      long at = mem.host.map(hint, size, fixed);
      if (at != -1 && (prot & 3) != 3) mem.host.protect(at, size, prot);
      return at;
    }
    long length = pages(size), base = LOW;
    if (prot != 0 && !room(length)) return -1;
    if (fixed) {
      if ((hint & 4095) != 0 || hint < LOW || hint > HIGH - length) return -1;
      base = hint;
      mem.discard(base, base + length, false);
      cut(base, base + length);
    } else {
      long wanted = hint & -4096;
      if (wanted >= LOW && wanted <= HIGH - length && free(wanted, wanted + length)) base = wanted;
      else for (var r : reserved.entrySet()) {
        if (r.getKey() - base >= length) break;
        base = r.getValue();
      }
      if (base > HIGH - length) return -1;
    }
    reserved.put(base, base + length);
    if (prot != 0) mem.protect(base, base + length, readable(prot));
    return base;
  }

  private boolean free(long base, long end) {
    var r = reserved.lowerEntry(end);
    return r == null || r.getValue() <= base;
  }

  /** Take a range out of the reservations, keeping what is left on either side. */
  private void cut(long base, long end) {
    for (var r = reserved.lowerEntry(end); r != null && r.getValue() > base; r = reserved.lowerEntry(end)) {
      reserved.remove(r.getKey());
      if (r.getValue() > end) reserved.put(end, r.getValue());
      if (r.getKey() < base) reserved.put(r.getKey(), base);
    }
  }

  // Resize in place, or move if the caller allows it.
  synchronized long resize(long base, long oldSize, long newSize, boolean move) {
    if (oldSize <= 0 || newSize <= 0 || (base & 4095) != 0) return -22;
    if (mem.host != null) return -12;
    long end = base + pages(oldSize), next = base + pages(newSize);
    if (!contains(base, end)) return -14;
    if (next <= end) {
      mem.discard(next, end, false);
      cut(next, end);
      return base;
    }
    if (!room(next - end)) return -12;
    int access = mem.access(base);
    if (next <= HIGH && free(end, next)) {
      reserved.put(end, next);
      if (access != 0) mem.protect(end, next, access);
      return base;
    }
    if (!move) return -12;
    long to = map(0, newSize, 3, false);
    if (to == -1) return -12;
    mem.copy(to, base, end - base);
    if (access != (ArmMemory.READ | ArmMemory.WRITE)) mem.protect(to, to + next - base, access);
    release(base, oldSize);
    return to;
  }

  /** mprotect, here or on a library's own pages. */
  synchronized boolean protect(long base, long length, int prot) {
    if (mem.host != null) return length > 0 && mem.host.protect(base, length, prot);
    if (length <= 0 || (base & 4095) != 0 || base < 0 || length > HIGH - base || !valid(prot)) return false;
    long end = base + pages(length);
    if (base < LOW) return mem.reprotect(base, end, prot);
    if (!contains(base, end)) return false;
    if (prot == 0) mem.revoke(base, end);
    else {
      if (!room(mem.unmappedBytes(base, end))) return false;
      mem.protect(base, end, readable(prot));
    }
    return true;
  }

  synchronized boolean release(long base, long length) {
    if (mem.host != null) return length > 0 && mem.host.unmap(base, length);
    if (length <= 0 || (base & 4095) != 0 || base < LOW || base > HIGH || length > HIGH - base) return false;
    long end = base + pages(length);
    mem.discard(base, end, false);
    cut(base, end);
    return true;
  }

  /** MADV_DONTNEED: anonymous pages stay mapped and read as zero. */
  synchronized boolean drop(long base, long length) {
    if (mem.host != null) return true;
    if ((base & 4095) != 0 || length < 0 || base < ArmMemory.IMAGE_START || length > HIGH - base) return false;
    long end = base + pages(length);
    if (base < LOW) return end <= ArmMemory.IMAGE_END && mem.dropBss(base, end);
    mem.discard(base, end, true);
    return true;
  }
}
