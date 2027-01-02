package dev.apksim.art;

import java.util.TreeMap;

/** mmap's address ranges, above the 4 GiB that images and the heap use. A PROT_NONE reservation costs nothing.
 * Accessible ranges count against the guest limit and take host memory page by page as they are touched. */
final class ArmMaps {
  private static final long LOW = ArmMemory.ANONYMOUS, HIGH = ArmMemory.BLOCKS;
  private final ArmMemory mem;
  private record Range(long end, int prot, int flags, GuestFiles.Entry file, long offset) {
    Range part(long until, long delta) {
      return new Range(until, prot, flags, file, file == null ? 0 : offset + delta);
    }
  }
  private final TreeMap<Long, Range> reserved = new TreeMap<>();

  // A Java array occupies complete 64 KiB table entries. A guard keeps other mappings
  // out of the last entry's unused tail. Only a whole view may be replaced or released.
  private record View(long end, GuestFiles.Node backing) {}
  private final TreeMap<Long, View> views = new TreeMap<>();
  private static long aligned(long end) { return end + ArmMemory.PAGE - 1 & -ArmMemory.PAGE; }

  private boolean overlapsView(long base, long end) {
    var view = views.lowerEntry(end);
    return view != null && aligned(view.getValue().end) > base;
  }

  // Takes ownership of a pin on success. The caller releases it on failure.
  synchronized long share(long hint, long size, int prot, int flags, GuestFiles.Entry file, long offset, GuestFiles.Node backing) {
    byte[] bytes = backing.bytes;
    if (mem.host != null || !valid(prot) || size <= 0 || offset < 0 || (offset & 4095) != 0 ||
        size > file.size() - offset || !room(bytes.length)) return -1;
    long length = pages(size);
    long base;
    if ((flags & 16) != 0) {
      if (hint < LOW || hint != aligned(hint) || hint > HIGH - length) return -1;
      long end = hint + length;
      // An exact replacement owns the tail guard. Any other live mapping there must survive.
      View old = views.get(hint);
      if ((old == null || old.end != end) && end < aligned(end) && !free(end, aligned(end))) return -1;
      if (!release(hint, length)) return -1;
      base = hint;
    } else {
      base = map(0, aligned(length), 0, flags, file, offset);
      if (base < 0) return -1;
    }
    long end = base + length;
    views.put(base, new View(end, backing));
    reserved.put(base, new Range(end, prot, flags, file, offset));
    if (end < aligned(end)) reserved.put(end, new Range(aligned(end), -1, 0, null, 0));
    mem.alias(base, bytes, (int) offset, (int) size, readable(prot), 7);
    return base;
  }

  /** Only guest reservations. In host execution the address space is not ours to describe. */
  synchronized String snapshot() {
    StringBuilder out = new StringBuilder();
    reserved.forEach((base, r) -> {
      int p = r.prot;
      if (p < 0) return;
      out.append(String.format(java.util.Locale.ROOT, "%012x-%012x %s%s%s%s %08x 00:00 %d%s\n",
          base, r.end, (p & 1) != 0 ? "r" : "-", (p & 2) != 0 ? "w" : "-", (p & 4) != 0 ? "x" : "-",
          (r.flags & 1) != 0 ? "s" : "p", r.offset, r.file == null ? 0 : r.file.id(),
          r.file == null || r.file.path() == null ? "" : " " + r.file.path().replace("\n", "\\012")));
    });
    return out.toString();
  }

  ArmMaps(ArmMemory mem) { this.mem = mem; }

  private static long pages(long size) { return size + 4095 & -4096L; }

  private boolean contains(long base, long end) {
    var r = reserved.floorEntry(base);
    while (r != null && r.getValue().end > base) {
      if (r.getValue().prot < 0) return false;
      if (end <= r.getValue().end) return true;
      base = r.getValue().end;
      r = reserved.floorEntry(base); // an adjacent mapping
    }
    return false;
  }

  private static int access(int prot) { return (prot & 1) * ArmMemory.READ | prot & ArmMemory.WRITE | (prot & 4) >> 2; }

  // Linux allows a write-only or executable mapping to be read too. An app may have writable code: its JIT needs it.
  private static boolean valid(int prot) { return (prot & ~7) == 0; }
  static int readable(int prot) { return prot == 0 ? 0 : access(prot | 1); }

  private boolean room(long length) { return length <= ArmMemory.LIMIT - mem.used(); }

  synchronized long map(long hint, long size, int prot, int flags, GuestFiles.Entry file, long offset) {
    boolean fixed = (flags & 16) != 0;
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
      if (!release(base, length)) return -1;
    } else {
      long wanted = hint & -4096;
      if (wanted >= LOW && wanted <= HIGH - length && free(wanted, wanted + length)) base = wanted;
      else for (var r : reserved.entrySet()) {
        if (r.getKey() - base >= length) break;
        base = file == null ? r.getValue().end : aligned(r.getValue().end);
      }
      if (base > HIGH - length) return -1;
    }
    reserved.put(base, new Range(base + length, prot, flags, file, file == null ? 0 : offset));
    if (prot != 0) mem.protect(base, base + length, readable(prot));
    return base;
  }

  private boolean free(long base, long end) {
    var r = reserved.lowerEntry(end);
    return r == null || r.getValue().end <= base;
  }

  private void split(long at) {
    var entry = reserved.floorEntry(at);
    if (entry == null || entry.getKey() == at || entry.getValue().end <= at) return;
    Range r = entry.getValue();
    reserved.put(entry.getKey(), r.part(at, 0));
    reserved.put(at, r.part(r.end, at - entry.getKey()));
  }

  private void cut(long base, long end) {
    split(base);
    split(end);
    reserved.subMap(base, end).clear();
  }

  // Resize in place, or move if the caller allows it.
  synchronized long resize(long base, long oldSize, long newSize, boolean move) {
    if (oldSize <= 0 || newSize <= 0 || (base & 4095) != 0 || base < LOW || base >= HIGH
        || oldSize > HIGH - base || newSize > HIGH - LOW) return -22;
    if (mem.host != null) return -12;
    long end = base + pages(oldSize), next = base + pages(newSize);
    if (!contains(base, end) || overlapsView(base, end)) return -14;
    if (next <= end) {
      mem.discard(next, end, false);
      cut(next, end);
      return base;
    }
    if (!room(next - end)) return -12;
    int access = mem.access(base);
    var entry = reserved.floorEntry(base);
    Range original = entry.getValue().part(next, base - entry.getKey());
    if (next <= HIGH && free(end, next)) {
      reserved.put(end, original.part(next, end - base));
      if (access != 0) mem.protect(end, next, access);
      return base;
    }
    if (!move) return -12;
    long to = map(0, newSize, 3, original.flags & ~16, original.file, original.offset);
    if (to == -1) return -12;
    mem.copy(to, base, end - base);
    if (access != (ArmMemory.READ | ArmMemory.WRITE)) mem.protect(to, to + next - base, access);
    reserved.put(to, original.part(to + next - base, 0));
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
    split(base);
    split(end);
    reserved.subMap(base, end).replaceAll((at, r) -> new Range(r.end, prot, r.flags, r.file, r.offset));
    return true;
  }

  synchronized boolean release(long base, long length) {
    if (mem.host != null) return length > 0 && mem.host.unmap(base, length);
    if (length <= 0 || (base & 4095) != 0 || base < LOW || base > HIGH || length > HIGH - base) return false;
    long end = base + pages(length);
    if (overlapsView(base, end)) {
      View view = views.get(base);
      if (view == null || view.end != end) return false;
      views.remove(base);
      mem.unalias(base, end);
      view.backing.unpin();
      end = aligned(end);
    } else mem.discard(base, end, false);
    cut(base, end);
    return true;
  }

  /** MADV_DONTNEED: anonymous pages stay mapped and read as zero. */
  synchronized boolean drop(long base, long length) {
    if (mem.host != null) return true;
    if ((base & 4095) != 0 || length < 0 || base < ArmMemory.IMAGE_START || length > HIGH - base) return false;
    long end = base + pages(length);
    if (base < LOW) return end <= ArmMemory.IMAGE_END && mem.dropBss(base, end);
    if (overlapsView(base, end)) return false;
    mem.discard(base, end, true);
    return true;
  }
}
