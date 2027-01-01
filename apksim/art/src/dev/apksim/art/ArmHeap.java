package dev.apksim.art;

import java.util.Arrays;
import java.util.TreeMap;

/**
 * malloc for guest code. Small blocks share a 64 KiB span per size class. Larger ones begin a page of their own, so
 * translated code reaches all of it directly, and end at an unmapped address. They have their own address range, with
 * a page for each of the most blocks that the guest limit allows. The bookkeeping lives here, out of the guest's reach, so a stray guest write cannot corrupt it and a bad free is
 * reported. Memory is zero when handed out.
 */
final class ArmHeap {
  private static final long START = 0x10000, END = ArmMemory.IMAGE_START;
  private static final long BLOCKS = ArmMemory.BLOCKS, BLOCKS_END = ArmMemory.SPACE;
  private static final int SPAN = ArmMemory.PAGE, SMALL = 8192;
  private static final int[] SIZES = {16, 32, 48, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448, 512, 640, 768,
      1024, 1280, 1536, 2048, 2560, 3072, 4096, 4352, 5120, SMALL};
  private static final byte[] CLASS = new byte[SMALL / 16 + 1];
  static {
    for (int i = 0, c = 0; i < CLASS.length; i++) {
      if (i * 16 > SIZES[c]) c++;
      CLASS[i] = (byte) c;
    }
  }

  private static final class Span {
    final long base;
    final int kind, size;
    final long[] live;
    final short[] free;   // slots returned since the span was new
    int freeCount, fresh, count;
    Span prev, next;      // spans of the class with room
    boolean listed;
    Span(long base, int kind) {
      this.base = base;
      this.kind = kind;
      size = SIZES[kind];
      live = new long[(SPAN / size + 63) / 64];
      free = new short[SPAN / size];
    }
  }

  private final ArmMemory mem;
  private final Span[] room = new Span[SIZES.length];
  private final Span[] spans = new Span[(int) (END / SPAN)];
  private final TreeMap<Long, Long> holes = new TreeMap<>(), large = new TreeMap<>();
  private long used, spanBytes;

  ArmHeap(ArmMemory mem) {
    this.mem = mem;
    holes.put(START, END);
    holes.put(BLOCKS, BLOCKS_END);
  }

  long used() { return used; }
  /** Mapped for small blocks, whether or not any are live. Larger blocks count as mapped memory only. */
  long spanBytes() { return spanBytes; }

  /** Address space, in whole pages. */
  private long take(long size, long alignment, long from, long to) {
    for (var gap : holes.subMap(from, to).entrySet()) {
      long start = gap.getKey(), end = gap.getValue(), base = start + alignment - 1 & -alignment;
      if (end - base < size) continue;
      holes.remove(start);
      if (base > start) holes.put(start, base);
      if (base + size != end) holes.put(base + size, end);
      return base;
    }
    throw new IllegalArgumentException("ARM64 guest heap fragmented");
  }

  private static long whole(long size) { return size + SPAN - 1 & -(long) SPAN; }

  private void give(long base, long size) {
    mem.discard(base, base + size, false);
    long end = base + whole(size);
    Long next = holes.remove(end);
    var prev = holes.lowerEntry(base);
    if (prev != null && prev.getValue() == base) base = prev.getKey();
    holes.put(base, next == null ? end : next);
  }

  private void list(Span s) {
    s.next = room[s.kind];
    s.prev = null;
    if (s.next != null) s.next.prev = s;
    room[s.kind] = s;
    s.listed = true;
  }

  private void unlist(Span s) {
    if (s.prev == null) room[s.kind] = s.next; else s.prev.next = s.next;
    if (s.next != null) s.next.prev = s.prev;
    s.prev = s.next = null;
    s.listed = false;
  }

  // The lock order is memory, then heap: mem.used() asks this object while it holds its own monitor.
  long allocate(long size, long alignment) {
    if (alignment <= 0 || alignment > 1L << 32 || (alignment & alignment - 1) != 0)
      throw new IllegalArgumentException("invalid ARM64 alignment");
    if (mem.host != null) return mem.hostAllocate(size, alignment);
    if (size < 0 || size > ArmMemory.LIMIT) throw new IllegalArgumentException("ARM64 guest memory limit exceeded");
    int kind = size > SMALL || alignment > SMALL ? SIZES.length : CLASS[(int) (size + 15 >>> 4)];
    while (kind < SIZES.length && (SIZES[kind] & alignment - 1) != 0) kind++;
    long address;
    boolean dirty;
    synchronized (mem) {
      if (used + size > ArmMemory.LIMIT) throw new IllegalArgumentException("ARM64 guest memory limit exceeded");
      if (kind == SIZES.length) {
        long units = size + 4095 & -4096L;
        address = take(whole(units), Math.max(SPAN, alignment), BLOCKS, BLOCKS_END);
        mem.block(address, units);
        large.put(address, units);
        return address;
      }
      Span s = room[kind];
      if (s == null) {
        s = new Span(take(SPAN, SPAN, START, END), kind);
        mem.block(s.base, SPAN);
        spans[(int) (s.base / SPAN)] = s;
        spanBytes += SPAN;
        list(s);
      }
      dirty = s.freeCount > 0;
      int slot = dirty ? s.free[--s.freeCount] & 65535 : s.fresh++;
      s.live[slot >>> 6] |= 1L << slot;
      if (++s.count == s.free.length) unlist(s);
      used += s.size;
      address = s.base + (long) slot * s.size;
    }
    if (dirty) mem.fill(address, SIZES[kind], 0);
    return address;
  }

  void free(long address) {
    if (address == 0) return;
    if (mem.host != null) { mem.hostFree(address); return; }
    synchronized (mem) {
      Span s = address > 0 && address < END ? spans[(int) (address / SPAN)] : null;
      if (s == null) {
        Long size = large.remove(address);
        if (size == null) throw ArmMemory.fault("invalid free", address);
        give(address, size);
        return;
      }
      int offset = (int) (address - s.base), slot = offset / s.size;
      if (offset % s.size != 0 || slot >= s.free.length || (s.live[slot >>> 6] & 1L << slot) == 0)
        throw ArmMemory.fault("invalid free", address);
      s.live[slot >>> 6] &= ~(1L << slot);
      s.free[s.freeCount++] = (short) slot;
      used -= s.size;
      if (!s.listed) list(s);
      // Keep one empty span of a class, so a lone malloc and free pair does not map a page each time.
      if (--s.count == 0 && (s.prev != null || s.next != null)) {
        unlist(s);
        spans[(int) (s.base / SPAN)] = null;
        spanBytes -= SPAN;
        give(s.base, SPAN);
      }
    }
  }

  /** The bytes a block can hold, or -1 if the address is not a live block. */
  long size(long address) {
    if (mem.host != null) return mem.host.size(address);
    synchronized (mem) {
      Span s = address > 0 && address < END ? spans[(int) (address / SPAN)] : null;
      if (s == null) return large.getOrDefault(address, -1L);
      int offset = (int) (address - s.base), slot = offset / s.size;
      return offset % s.size == 0 && slot < s.free.length && (s.live[slot >>> 6] & 1L << slot) != 0 ? s.size : -1;
    }
  }
}
