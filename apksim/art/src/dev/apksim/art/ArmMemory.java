package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Map;
import java.util.TreeMap;

/**
 * One VM's sparse AArch64 address space. There are no host pointers. Guest addresses index a table of
 * 64 KiB pages, allocated at the first access. Translated code reads {@link #rd} and {@link #wr} without a
 * lock: an entry is present only if every 4 KiB part that the array covers allows the access. An array is shorter
 * than its page only at the end of a large malloc block, where nothing follows. Everything else (a page's
 * first use, mixed permissions, an access across pages, shared arrays, faults) takes the slow path here.
 * Plain accesses have the guest's own weak ordering. Atomic ones act on the array itself.
 */
final class ArmMemory {
  static final int LIMIT = 384 << 20;
  static final int EXEC = 1, WRITE = 2, READ = 4;
  private static final int MAPPED = 8;
  static final long IMAGE_START = 0x3000_0000L, IMAGE_END = 0x7000_0000L, SPACE = 1L << 35;
  private static final int BITS = 35;
  static final long ANONYMOUS = 1L << 32, BLOCKS = SPACE - (2L << 30); // mmap's range, then malloc's large blocks
  static final int PAGE = 65536, SHIFT = 16;
  final byte[][] rd, wr;
  /** The entry where the slow path has to look. No access fits, so translated code need not ask for null as well. */
  static final byte[] NONE = new byte[0];
  /** With native code: addresses are the process's, every access takes the slow path, and that goes to memory itself. */
  final ArmHost host;
  /** The tables then, where no page ever is. */
  private static final class Hollow { static final byte[][] TABLE = table(); }

  private static byte[][] table() {
    byte[][] made = new byte[(int) (SPACE >>> SHIFT)][];
    Arrays.fill(made, NONE);
    return made;
  }

  ArmMemory() { this(null); }

  ArmMemory(ArmHost host) {
    this.host = host;
    rd = host != null ? Hollow.TABLE : table();
    wr = host != null ? Hollow.TABLE : table();
  }

  private final Page[][] pages = new Page[(int) (SPACE >>> SHIFT + 9)][];
  private final TreeMap<Long, Long> shared = new TreeMap<>();
  // Fully anonymous pages of each ELF segment, keyed by its exclusive end for rollback.
  private final TreeMap<Long, Long> bss = new TreeMap<>();
  private long mapped;
  private int committed; // bytes
  final ArmIdle idle = new ArmIdle(this);
  final ArmHeap heap = new ArmHeap(this);
  final ArmBlocks blocks = new ArmBlocks(this);
  /** Held for 128-bit atomic operations, which are only atomic among themselves. */
  final Object pairs = new Object();
  volatile boolean closed;

  static final class Page {
    final long base;  // guest address of data[0]
    byte[] data;
    byte[] packed;    // compressed instead of data, still charged to the guest's memory limit
    long prot;        // four bits for each 4 KiB
    int size = PAGE;  // of data
    Backing file;     // where the contents come from at the first access
    long offset;
    boolean exposedToWrites;
    byte maxProt = -1; // Linux protection mask at mmap of a SharedMemory, unrestricted elsewhere
    Page(long base, byte[] data) { this.base = base; this.data = data; }
  }

  /** A file that cannot change. */
  interface Backing { void read(long position, byte[] into) throws java.io.IOException; }

  /** Fill a new private mapping from its file: whole pages when they are first used, what is before and after them now. */
  synchronized void load(long start, long length, Backing file, long offset) {
    if (host != null) {
      for (long at = 0; at < length; at += PAGE) {
        int n = (int) Math.min(PAGE, length - at);
        put(start + at, contents(file, offset + at), 0, n);
      }
      return;
    }
    long end = start + length, first = start + PAGE - 1 & -PAGE, last = end & -PAGE;
    boolean later = last > first;
    for (long a = first; a < last; a += PAGE) {
      Page p = page(a);
      later &= p != null && p.data == null && p.packed == null && p.file == null && p.base == a;
    }
    for (long a = start; a < end;) {
      int n = (int) (Math.min(end, (a & -PAGE) + PAGE) - a);
      if (later && a >= first && a < last) {
        Page p = page(a);
        p.file = file;
        p.offset = offset + a - start;
      } else put(a, contents(file, offset + a - start), 0, n);
      a += n;
    }
  }

  private static byte[] contents(Backing file, long offset) { return contents(file, offset, PAGE); }

  private static byte[] contents(Backing file, long offset, int size) {
    byte[] data = new byte[size];
    if (file != null) try { file.read(offset, data); }
    catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
    return data;
  }

  /** What is a SIGSEGV or SIGBUS on a phone. */
  static final class Fault extends IllegalArgumentException {
    final long address;
    Fault(String operation, long address) {
      super("ARM64 " + operation + " at 0x" + Long.toHexString(address));
      this.address = address;
    }
  }

  static IllegalArgumentException fault(String operation, long address) {
    return new Fault(operation, address);
  }

  private Page page(long address) {
    if (address < 0 || address >= SPACE) return null;
    Page[] group = pages[(int) (address >>> SHIFT + 9)];
    return group == null ? null : group[(int) (address >>> SHIFT) & 511];
  }

  private Page create(long address) {
    int index = (int) (address >>> SHIFT);
    Page[] group = pages[index >>> 9];
    if (group == null) group = pages[index >>> 9] = new Page[512];
    if (group[index & 511] == null) group[index & 511] = new Page((long) index << SHIFT, null);
    return group[index & 511];
  }

  private static boolean all(Page p, long bit) {
    long mask = bit * (0x1111111111111111L >>> 64 - p.size / 1024);
    return (p.prot & mask) == mask;
  }

  private void publish(Page p) {
    // A SharedMemory view can start part way into a larger array. Only slow() knows its array offset.
    if (p.maxProt >= 0) return;
    int index = (int) (p.base >>> SHIFT);
    if (p.file != null && p.data != null && (p.prot & (WRITE * 0x1111111111111111L)) != 0)
      p.exposedToWrites = true;
    rd[index] = p.data != null && all(p, READ) ? p.data : NONE;
    wr[index] = p.data != null && all(p, WRITE) ? p.data : NONE;
  }

  /** Release immutable pages immediately. A worker can still be reading the old Page or its
   * array, so replace the entry and let readers finish with the previous one intact.
   * For a large heap, also ask the idle worker to look for compressible private pages. */
  synchronized void trim() {
    if (host != null) return;
    blocks.forget(0, IMAGE_END);
    if (committed >= 96 << 20) idle.start();
    for (Page[] group : pages) if (group != null) {
      for (int i = 0; i < group.length; i++) {
        Page p = group[i];
        if (p == null || p.file == null || p.data == null || p.exposedToWrites) continue;
        Page fresh = new Page(p.base, null);
        fresh.prot = p.prot;
        fresh.size = p.size;
        fresh.file = p.file;
        fresh.offset = p.offset;
        group[i] = fresh;
        publish(fresh);
        committed -= p.size;
      }
    }
  }

  synchronized Page[] candidates() {
    var out = new java.util.ArrayList<Page>();
    for (Page[] group : pages) if (group != null) for (Page p : group) {
      if (p != null && p.maxProt < 0 && p.data != null && p.file == null && (p.base < IMAGE_START || p.base >= ANONYMOUS))
        out.add(p);
    }
    return out.toArray(Page[]::new);
  }

  // Caller holds this monitor and has excluded native execution. Check the original
  // page is still mapped: the guest may have freed or reused this address.
  boolean pack(Page p, byte[] snapshot, byte[] packed) {
    if (page(p.base) != p || p.file != null || p.data == null) return false;
    if (packed == null) System.arraycopy(p.data, 0, snapshot, 0, p.size);
    else {
      if (!Arrays.equals(p.data, 0, p.size, snapshot, 0, p.size)) return false;
      p.packed = packed;
      p.data = null;
      publish(p);
    }
    return true;
  }

  synchronized int used() {
    if (host != null) return (int) Math.max(0, Math.min(Integer.MAX_VALUE, hostBytes.get()));
    return (int) Math.min(Integer.MAX_VALUE, mapped - heap.spanBytes() + heap.used());
  }

  /** Change the access of whole 4 KiB parts. Newly mapped parts read as zero. */
  synchronized void protect(long start, long end, int access) {
    if ((start & 4095) != 0 || (end & 4095) != 0 || start < 65536 || end > SPACE || start > end) throw fault("invalid mapping", start);
    for (long a = start; a < end; a += 4096) {
      Page p = create(a);
      int shift = (int) (a >>> 12 & 15) * 4;
      if ((p.prot >>> shift & MAPPED) == 0) mapped += 4096;
      p.prot = p.prot & ~(15L << shift) | (long) (access | MAPPED) << shift;
      if ((a + 4096 & 65535) == 0 || a + 4096 == end) publish(p);
    }
    if (start < IMAGE_END) blocks.forget(start, end);
  }

  /** Map memory for a block whose last page nothing else will share. */
  synchronized void block(long start, long size) {
    protect(start, start + size, READ | WRITE);
    int last = (int) (size & PAGE - 1);
    if (last != 0) page(start + size - 1).size = last;
  }

  /** Drop the contents, and unless {@code keep} the mapping too. */
  synchronized void discard(long start, long end, boolean keep) {
    for (long a = start; a < end;) {
      if (pages[(int) (a >>> SHIFT + 9)] == null) { // nothing in these 32 MiB
        a = (a & -((long) PAGE << 9)) + ((long) PAGE << 9);
        continue;
      }
      long next = Math.min(end, (a & -PAGE) + PAGE);
      Page p = page(a);
      if (p != null) {
        if (!keep) {
          for (long part = a; part < next; part += 4096) {
            int shift = (int) (part >>> 12 & 15) * 4;
            if ((p.prot >>> shift & MAPPED) != 0) mapped -= 4096;
            p.prot &= ~(15L << shift);
          }
        }
        boolean whole = next - a == PAGE || p.prot == 0;
        if (p.file != null && !(whole && keep)) { // a part of a file's page, or no longer the file's
          if (!whole && p.data == null) { p.data = contents(p.file, p.offset); committed += p.size; }
          p.file = null;
        }
        if (p.packed != null) {
          if (whole) committed -= p.size;
          else p.data = ArmIdle.restore(p.packed, p.size);
          p.packed = null;
        }
        if (p.data != null) {
          if (whole) { p.data = null; committed -= p.size; }
          else if (a - p.base < p.size) Arrays.fill(p.data, (int) (a - p.base), (int) Math.min(next - p.base, p.size), (byte) 0);
        }
        publish(p);
        if (p.prot == 0) pages[(int) (a >>> SHIFT + 9)][(int) (a >>> SHIFT) & 511] = null;
      }
      a = next;
    }
  }

  synchronized boolean mapped(long start, long end) {
    for (long a = start & -4096; a < end; a += 4096) {
      Page p = page(a);
      if (p == null || (p.prot >>> (int) (a >>> 12 & 15) * 4 & MAPPED) == 0) return false;
    }
    return true;
  }

  /** mprotect below the anonymous mappings. Check the entire range before changing any page. */
  synchronized boolean reprotect(long start, long end, int prot) {
    if (!mapped(start, end)) return false;
    for (long a = start; a < end; a = (a & -PAGE) + PAGE)
      if ((prot & ~page(a).maxProt) != 0) return false;
    protect(start, end, ArmMaps.readable(prot));
    return true;
  }

  /** The access of the 4 KiB at this address. */
  synchronized int access(long address) {
    Page p = page(address);
    return p == null ? 0 : (int) (p.prot >>> (int) (address >>> 12 & 15) * 4) & 7;
  }

  synchronized long unmappedBytes(long start, long end) {
    long bytes = 0;
    for (long a = start; a < end; a += 4096) if (!mapped(a, a + 1)) bytes += 4096;
    return bytes;
  }

  /** PROT_NONE for parts that are mapped. Their contents stay. */
  synchronized void revoke(long start, long end) {
    for (long a = start; a < end;) {
      Page p = page(a);
      if (p == null) { a = (a & -PAGE) + PAGE; continue; }
      int shift = (int) (a >>> 12 & 15) * 4;
      p.prot &= ~(7L << shift);
      publish(p);
      a += 4096;
    }
  }

  /** Code that cannot change without a mprotect first. A guest compiler's writable code stays with the interpreter. */
  boolean fixedCode(long address) {
    Page p = page(address);
    return p != null && p.maxProt < 0 && (p.prot >>> (int) (address >>> 12 & 15) * 4 & (EXEC | WRITE)) == EXEC;
  }

  boolean mapped(long address) {
    if (host != null) return address >>> 16 != 0;
    Page p = page(address);
    return p != null && (p.prot >>> (int) (address >>> 12 & 15) * 4 & MAPPED) != 0;
  }

  boolean readOnly(long address) {
    Page p = page(address);
    return p != null && p.maxProt < 0 && (p.prot >>> (int) (address >>> 12 & 15) * 4 & (READ | WRITE)) == READ;
  }

  /** The page behind an access that the tables do not answer: one whose 4 KB parts differ in what they allow. */
  private Page slow(long address, int size, int access) {
    Page p = page(address);
    byte[] data = p == null ? null : p.data;
    if (data != null && address + size - p.base <= data.length) {
      long prot = p.prot;
      if ((prot >>> (int) (address >>> 12 & 15) * 4 & access) != 0
          && (prot >>> (int) (address + size - 1 >>> 12 & 15) * 4 & access) != 0) return p;
    }
    return commit(address, size, access);
  }

  /** The page that holds an access of {@code size} bytes, checked and with its storage in place. */
  private synchronized Page commit(long address, int size, int access) {
    Page p = page(address);
    if (p != null) {
      long last = address + size - 1;
      boolean ok = (p.prot >>> (int) (address >>> 12 & 15) * 4 & access) != 0
          && (p.prot >>> (int) (last >>> 12 & 15) * 4 & access) != 0;
      if (ok && p.packed != null) {
        p.data = ArmIdle.restore(p.packed, p.size);
        p.packed = null;
        publish(p);
      } else if (ok && p.data == null) {
        if (committed + p.size > LIMIT)
          throw new IllegalArgumentException("ARM64 guest memory limit exceeded");
        committed += p.size;
        p.data = contents(p.file, p.offset, p.size);
        publish(p);
      }
      if (ok && last - p.base < p.data.length) return p;
      if (p.prot != 0 && (p.prot >>> (int) (address >>> 12 & 15) * 4 & MAPPED) != 0)
        throw fault(access == WRITE ? "write protected" : access == READ ? "read protected" : "non-executable address", address);
    }
    throw fault("unmapped access", address);
  }

  // -- Native code's memory

  private final java.util.concurrent.atomic.AtomicLong hostBytes = new java.util.concurrent.atomic.AtomicLong();

  long hostAllocate(long size, long alignment) {
    long address = size < 0 ? 0 : host.malloc(size, alignment);
    if (address == 0) throw new IllegalArgumentException("ARM64 guest memory limit exceeded");
    hostBytes.addAndGet(host.size(address));
    return address;
  }

  void hostFree(long address) {
    hostBytes.addAndGet(-host.size(address));
    host.free(address);
  }

  /** No mapping is in the first 64 KiB of a phone's process, nor in the first 4 GiB of a Mac's. */
  private static long real(long address, String operation) {
    if (address >>> 16 == 0 || address >>> 47 != 0) throw fault(operation, address);
    return address;
  }

  /**
   * An array that native code has mapped: a file's contents or shared memory, which the engine keeps in Java. Native code
   * has a copy. Where it calls Java or returns, what either side changed since goes to the other ({@code seen} is what
   * both had).
   */
  private static final class Alias {
    final byte[] bytes, seen;
    final long address;
    int uses = 1;
    Alias(byte[] bytes, long address) { this.bytes = bytes; this.address = address; seen = bytes.clone(); }
  }
  private final java.util.List<Alias> aliases = new java.util.concurrent.CopyOnWriteArrayList<>();

  void sync() {
    if (host == null || aliases.isEmpty()) return;
    synchronized (aliases) { for (Alias a : aliases) sync(a); }
  }

  /** Native code's side, while it is compared. This runs twice for each call between Java and native code while a
   * database's index is mapped, and a new buffer each time was three quarters of all that such an app allocated. */
  private byte[] now;

  /** With {@code aliases} held. */
  private void sync(Alias a) {
    if (now == null) now = new byte[(int) PAGE];
    for (int at = 0; at < a.bytes.length; at += PAGE) {
      int n = Math.min(PAGE, a.bytes.length - at);
      ArmRaw.get(a.address + at, now, 0, n);
      boolean theirs = Arrays.mismatch(now, 0, n, a.seen, at, at + n) >= 0;
      if (!theirs && Arrays.mismatch(a.bytes, at, at + n, a.seen, at, at + n) < 0) continue;
      for (int i = 0; i < n; i++) {
        if (now[i] != a.seen[at + i]) a.bytes[at + i] = a.seen[at + i] = now[i];
        else if (a.bytes[at + i] != now[i]) ArmRaw.write(a.address + at + i, 1, a.seen[at + i] = a.bytes[at + i]);
      }
    }
  }

  private long hostShare(byte[] bytes) {
    synchronized (aliases) {
      for (Alias a : aliases) if (a.bytes == bytes) { a.uses++; return a.address; }
      long address = host.map(0, Math.max(1, bytes.length), false);
      if (address == -1) throw new IllegalArgumentException("ARM64 shared mapping space exhausted");
      if (!host.shared(address, Math.max(1, bytes.length))) {
        host.unmap(address, Math.max(1, bytes.length));
        throw new IllegalArgumentException("ARM64 shared mapping space exhausted");
      }
      ArmRaw.put(address, bytes, 0, bytes.length);
      aliases.add(new Alias(bytes, address));
      return address;
    }
  }

  private boolean hostUnshare(long address) {
    if (aliases.isEmpty()) return false;
    synchronized (aliases) {
      for (Alias a : aliases) if (a.address == address) {
        sync(a);
        if (--a.uses == 0) {
          aliases.remove(a);
          host.shared(address, 0);
          host.unmap(address, Math.max(1, a.bytes.length));
        }
        return true;
      }
    }
    return false;
  }

  private static boolean crosses(long address, int size) { return (address & 65535) + size > PAGE; }

  private long slowRead(long address, int size) {
    if (host != null) return ArmRaw.read(real(address, "read"), size);
    if (crosses(address, size)) {
      long value = 0;
      for (int i = size - 1; i >= 0; i--) value = value << 8 | r1(this, rd, address + i);
      return value;
    }
    Page p = slow(address, size, READ);
    int i = (int) (address - p.base);
    return switch (size) {
      case 1 -> ArmRaw.r1(p.data, i);
      case 2 -> ArmRaw.r2(p.data, i);
      case 4 -> ArmRaw.r4(p.data, i);
      default -> ArmRaw.r8(p.data, i);
    };
  }

  private void slowWrite(long address, int size, long value) {
    if (host != null) { ArmRaw.write(real(address, "write"), size, value); return; }
    if (crosses(address, size)) {
      slowCheck(address, size);
      for (int i = 0; i < size; i++) w1(this, wr, address + i, value >>> 8 * i);
      return;
    }
    Page p = slow(address, size, WRITE);
    int i = (int) (address - p.base);
    switch (size) {
      case 1 -> ArmRaw.w1(p.data, i, value);
      case 2 -> ArmRaw.w2(p.data, i, value);
      case 4 -> ArmRaw.w4(p.data, i, value);
      default -> ArmRaw.w8(p.data, i, value);
    }
  }

  // A store across two pages must not write the first half and then fault.
  private void slowCheck(long address, int size) {
    slow(address, 1, WRITE);
    slow(address + size - 1, 1, WRITE);
  }

  // The accesses of translated code. The tables come from its locals, so C2 keeps them in registers. They are written
  // out, and C1 inlines them because of C1MaxInlineSize in art/jvm-native.options.

  /** The page that holds all of {@code a ... a + more}, or null if the slow path has to look. */
  static byte[] span(byte[][] table, long a, int more) {
    byte[] b;
    return a >>> BITS == 0 && (a & 65535) + more < (b = table[(int) (a >>> SHIFT)]).length ? b : null;
  }
  static long r1(ArmMemory m, byte[] b, long from, long by) {
    return b != null ? ArmRaw.r1(b, from & 65535, by) : m.slowRead(from + by, 1);
  }
  static long r1(ArmMemory m, byte[][] rd, long a) {
    byte[] b;
    return a >>> BITS == 0 && (a & 65535) < (b = rd[(int) (a >>> SHIFT)]).length ? ArmRaw.r1(b, a & 65535) : m.slowRead(a, 1);
  }
  static long r2(ArmMemory m, byte[] b, long from, long by) {
    return b != null ? ArmRaw.r2(b, from & 65535, by) : m.slowRead(from + by, 2);
  }
  static long r2(ArmMemory m, byte[][] rd, long a) {
    byte[] b;
    return a >>> BITS == 0 && (a & 65535) + 1 < (b = rd[(int) (a >>> SHIFT)]).length ? ArmRaw.r2(b, a & 65535) : m.slowRead(a, 2);
  }
  static long r4(ArmMemory m, byte[] b, long from, long by) {
    return b != null ? ArmRaw.r4(b, from & 65535, by) : m.slowRead(from + by, 4);
  }
  static long r4(ArmMemory m, byte[][] rd, long a) {
    byte[] b;
    return a >>> BITS == 0 && (a & 65535) + 3 < (b = rd[(int) (a >>> SHIFT)]).length ? ArmRaw.r4(b, a & 65535) : m.slowRead(a, 4);
  }
  static long r8(ArmMemory m, byte[] b, long from, long by) {
    return b != null ? ArmRaw.r8(b, from & 65535, by) : m.slowRead(from + by, 8);
  }
  static long r8(ArmMemory m, byte[][] rd, long a) {
    byte[] b;
    return a >>> BITS == 0 && (a & 65535) + 7 < (b = rd[(int) (a >>> SHIFT)]).length ? ArmRaw.r8(b, a & 65535) : m.slowRead(a, 8);
  }
  static void w1(ArmMemory m, byte[] b, long from, long by, long v) {
    if (b != null) ArmRaw.w1(b, from & 65535, by, v); else m.slowWrite(from + by, 1, v);
  }
  static void w1(ArmMemory m, byte[][] wr, long a, long v) {
    byte[] b;
    if (a >>> BITS == 0 && (a & 65535) < (b = wr[(int) (a >>> SHIFT)]).length) ArmRaw.w1(b, a & 65535, v); else m.slowWrite(a, 1, v);
  }
  static void w2(ArmMemory m, byte[] b, long from, long by, long v) {
    if (b != null) ArmRaw.w2(b, from & 65535, by, v); else m.slowWrite(from + by, 2, v);
  }
  static void w2(ArmMemory m, byte[][] wr, long a, long v) {
    byte[] b;
    if (a >>> BITS == 0 && (a & 65535) + 1 < (b = wr[(int) (a >>> SHIFT)]).length) ArmRaw.w2(b, a & 65535, v); else m.slowWrite(a, 2, v);
  }
  static void w4(ArmMemory m, byte[] b, long from, long by, long v) {
    if (b != null) ArmRaw.w4(b, from & 65535, by, v); else m.slowWrite(from + by, 4, v);
  }
  static void w4(ArmMemory m, byte[][] wr, long a, long v) {
    byte[] b;
    if (a >>> BITS == 0 && (a & 65535) + 3 < (b = wr[(int) (a >>> SHIFT)]).length) ArmRaw.w4(b, a & 65535, v); else m.slowWrite(a, 4, v);
  }
  static void w8(ArmMemory m, byte[] b, long from, long by, long v) {
    if (b != null) ArmRaw.w8(b, from & 65535, by, v); else m.slowWrite(from + by, 8, v);
  }
  static void w8(ArmMemory m, byte[][] wr, long a, long v) {
    byte[] b;
    if (a >>> BITS == 0 && (a & 65535) + 7 < (b = wr[(int) (a >>> SHIFT)]).length) ArmRaw.w8(b, a & 65535, v); else m.slowWrite(a, 8, v);
  }

  long read(long address, int size) {
    return switch (size) {
      case 1 -> r1(this, rd, address);
      case 2 -> r2(this, rd, address);
      case 4 -> r4(this, rd, address);
      case 8 -> r8(this, rd, address);
      default -> {
        if (size < 1 || size > 8) throw fault("invalid read width", address);
        long value = 0;
        for (int i = size - 1; i >= 0; i--) value = value << 8 | r1(this, rd, address + i);
        yield value;
      }
    };
  }

  void write(long address, int size, long value) {
    switch (size) {
      case 1 -> w1(this, wr, address, value);
      case 2 -> w2(this, wr, address, value);
      case 4 -> w4(this, wr, address, value);
      case 8 -> w8(this, wr, address, value);
      default -> {
        if (size < 1 || size > 8) throw fault("invalid write width", address);
        for (int i = 0; i < size; i++) w1(this, wr, address + i, value >>> 8 * i);
      }
    }
  }

  private static void aligned(long address, int size) {
    if ((address & size - 1) != 0) throw fault("unaligned atomic access", address);
  }

  // LDAR and LDAPR. Android runs with unaligned plain accesses allowed, atomic ones must be aligned.
  long acquire(long address, int size) {
    aligned(address, size);
    if (host != null) return ArmRaw.acquire(real(address, "read"), size);
    byte[] b = span(rd, address, size - 1);
    if (b != null) return ArmRaw.acquire(b, (int) address & 65535, size);
    Page p = slow(address, size, READ);
    return ArmRaw.acquire(p.data, (int) (address - p.base), size);
  }

  void release(long address, int size, long value) {
    aligned(address, size);
    if (host != null) { ArmRaw.release(real(address, "write"), size, value); return; }
    byte[] b = span(wr, address, size - 1);
    if (b != null) { ArmRaw.release(b, (int) address & 65535, size, value); return; }
    Page p = slow(address, size, WRITE);
    ArmRaw.release(p.data, (int) (address - p.base), size, value);
  }

  /** Compare and exchange in the backing array. Returns what was there, zero extended. */
  long cas(long address, int size, long expected, long value) {
    aligned(address, size);
    if (host != null) return ArmRaw.cas(real(address, "write"), size, expected, value);
    byte[] b = span(wr, address, size - 1);
    if (b != null) return ArmRaw.cas(b, (int) address & 65535, size, expected, value);
    Page p = slow(address, size, WRITE);
    return ArmRaw.cas(p.data, (int) (address - p.base), size, expected, value);
  }

  int fetch(long address) {
    if ((address & 3) != 0) throw fault("unaligned fetch", address);
    Page p = page(address);
    if (p == null || p.data == null || p.maxProt >= 0 || (p.prot >>> (int) (address >>> 12 & 15) * 4 & EXEC) == 0)
      p = slow(address, 4, EXEC);
    return (int) ArmRaw.r4(p.data, (int) (address - p.base));
  }

  // Bulk transfers go page by page. Both ends are checked first, so a bad range changes nothing in the usual case.
  private byte[] chunk(long address, int access) {
    byte[] b = span(access == WRITE ? wr : rd, address, 0);
    return b != null ? b : slow(address, 1, access).data;
  }

  private int offset(long address) {
    Page p = page(address);
    return (int) (address - p.base);
  }

  // Within one 4 KiB part if the page is mixed, one page if it is whole, and never past a shared array.
  private int run(long address, int left, int access) {
    byte[] whole = (access == WRITE ? wr : rd)[(int) (address >>> SHIFT)];
    if (whole != NONE) return Math.min(whole.length - ((int) address & 65535), left);
    Page p = page(address);
    int n = Math.min(left, 4096 - ((int) address & 4095));
    // A trim after chunk() can replace a full file page. Shared arrays are never trimmed.
    byte[] data = p.data;
    return data == null ? n : Math.min(n, data.length - (int) (address - p.base));
  }

  void put(long address, byte[] bytes) { put(address, bytes, 0, bytes.length); }

  void put(long address, byte[] from, int start, int size) {
    if (host != null) { if (size > 0) ArmRaw.put(real(address, "write"), from, start, size); return; }
    if (size > 1) chunk(address + size - 1, WRITE);
    while (size > 0) {
      byte[] b = chunk(address, WRITE);
      int n = run(address, size, WRITE);
      System.arraycopy(from, start, b, offset(address), n);
      address += n;
      start += n;
      size -= n;
    }
  }

  byte[] get(long address, int size) {
    if (size < 0) throw fault("invalid size", address);
    if (host == null && size > 1) chunk(address + size - 1, READ);
    byte[] out = new byte[size];
    get(address, out, 0, size);
    return out;
  }

  void get(long address, byte[] to, int start, int size) {
    if (host != null) { if (size > 0) ArmRaw.get(real(address, "read"), to, start, size); return; }
    while (size > 0) {
      byte[] b = chunk(address, READ);
      int n = run(address, size, READ);
      System.arraycopy(b, offset(address), to, start, n);
      address += n;
      start += n;
      size -= n;
    }
  }

  void fill(long address, long size, int value) {
    if (size < 0) throw fault("invalid size", address);
    if (host != null) { if (size > 0) ArmRaw.fill(real(address, "write"), size, (byte) value); return; }
    if (size > 1) chunk(address + size - 1, WRITE);
    while (size > 0) {
      byte[] b = chunk(address, WRITE);
      int n = run(address, (int) Math.min(size, PAGE), WRITE), at = offset(address);
      Arrays.fill(b, at, at + n, (byte) value);
      address += n;
      size -= n;
    }
  }

  /** memmove. */
  void copy(long to, long from, long size) {
    if (size < 0 || size > LIMIT) throw fault("invalid size", to);
    if (size == 0 || to == from) return;
    if (host != null) { ArmRaw.copy(real(from, "read"), real(to, "write"), size); return; }
    chunk(to + size - 1, WRITE);
    chunk(from + size - 1, READ);
    if (Long.compareUnsigned(to - from, size) < 0) { // the end of the source would be overwritten first
      while (size > 0) {
        int n = (int) Math.min(size, Math.min((to + size - 1 & 65535) + 1, (from + size - 1 & 65535) + 1));
        long a = to + size - n, f = from + size - n;
        byte[] s = span(rd, f, n - 1), d = span(wr, a, n - 1);
        if (s != null && d != null) System.arraycopy(s, (int) f & 65535, d, (int) a & 65535, n);
        else put(a, get(f, n));
        size -= n;
      }
      return;
    }
    while (size > 0) {
      byte[] s = chunk(from, READ), d = chunk(to, WRITE);
      int n = run(to, run(from, (int) Math.min(size, PAGE), READ), WRITE);
      System.arraycopy(s, offset(from), d, offset(to), n);
      to += n;
      from += n;
      size -= n;
    }
  }

  /** Bytes before the first {@code value}, or {@code limit} if none of them has it. */
  long find(long address, int value, long limit) {
    if (host != null) {
      if (limit > 0) real(address, "read");
      for (long i = 0; i < limit; i++) if ((byte) ArmRaw.read(address + i, 1) == (byte) value) return i;
      return limit;
    }
    long left = limit;
    for (long a = address; left > 0;) {
      byte[] b = chunk(a, READ);
      int n = run(a, (int) Math.min(left, PAGE), READ), at = offset(a);
      for (int i = at; i < at + n; i++) if (b[i] == (byte) value) return a - address + i - at;
      a += n;
      left -= n;
    }
    return limit;
  }

  int compare(long a, long b, long size) {
    if (host != null) {
      for (long i = 0; i < size; i++) {
        int d = (int) (r1(this, rd, a + i) - r1(this, rd, b + i));
        if (d != 0) return d;
      }
      return 0;
    }
    while (size > 0) {
      byte[] x = chunk(a, READ), y = chunk(b, READ);
      int n = run(b, run(a, (int) Math.min(size, PAGE), READ), READ), i = offset(a), j = offset(b);
      int at = Arrays.mismatch(x, i, i + n, y, j, j + n);
      if (at >= 0) return (x[i + at] & 255) - (y[j + at] & 255);
      a += n;
      b += n;
      size -= n;
    }
    return 0;
  }

  String string(long address) { return string(address, 8 << 20); }

  String string(long address, int limit) {
    long n = find(address, 0, limit);
    if (n == limit) throw fault("unterminated string", address);
    return new String(get(address, (int) n), StandardCharsets.UTF_8);
  }

  long allocate(long size) { return heap.allocate(size, 16); }
  long allocateAligned(long size, long alignment) { return heap.allocate(size, alignment); }
  void free(long address) {
    if (host != null) {
      if (address != 0 && !hostUnshare(address)) hostFree(address);
      return;
    }
    if (address < IMAGE_END || !releaseShared(address)) heap.free(address);
  }

  /** Give an existing array a guest address, e.g. a file that two descriptors map. Java and guest see each other's writes. */
  synchronized long allocateShared(byte[] bytes) {
    if (host != null) return hostShare(bytes);
    if (mapped + bytes.length > LIMIT) throw new IllegalArgumentException("ARM64 guest memory limit exceeded");
    long base = mapShared(bytes, 0, bytes.length, READ | WRITE, -1);
    if (base == -1) throw new IllegalArgumentException("ARM64 shared mapping space exhausted");
    return base;
  }

  // A MAP_SHARED word can be reached through different mappings and page offsets.
  // Only shared mappings keep their backing array across an idle trim.
  private record SharedWord(byte[] bytes, long offset) {}
  Object futexKey(long address, boolean privateWord) {
    if (privateWord) return address;
    Page p = page(address);
    return p != null && p.maxProt >= 0 ? new SharedWord(p.data, address - p.base) : new SharedWord(null, address);
  }

  /** A translated mapping of a guest array. Each view has its own page permissions and lifetime. */
  synchronized long mapShared(byte[] bytes, int offset, int size, int access, int maxProt) {
    java.util.Objects.checkFromIndexSize(offset, size, bytes.length);
    if (mapped + bytes.length > LIMIT) return -1;
    int length = Math.max(PAGE, size + PAGE - 1 & -PAGE);
    long base = IMAGE_END + (256L << 20);
    for (Map.Entry<Long, Long> r : shared.entrySet()) {
      if (r.getKey() - base >= length) break;
      base = r.getValue();
    }
    if (base + length > ANONYMOUS) return -1;
    shared.put(base, base + length);
    alias(base, bytes, offset, size, access, maxProt);
    return base;
  }

  /** ArmMaps also uses this for a file view occupying exclusive, aligned table entries. */
  synchronized void alias(long base, byte[] bytes, int offset, int size, int access, int maxProt) {
    int length = Math.max(PAGE, size + PAGE - 1 & -PAGE);
    for (long a = base; a < base + length; a += PAGE) {
      Page p = new Page(base - offset, bytes);
      p.maxProt = (byte) maxProt;
      p.prot = (MAPPED | access) * 0x1111111111111111L;
      if (maxProt >= 0 && base + size - a < PAGE) {
        int parts = (int) (base + size - a + 4095) >>> 12;
        p.prot >>>= 64 - parts * 4;
      }
      create(a);
      pages[(int) (a >>> SHIFT + 9)][(int) (a >>> SHIFT) & 511] = p;
    }
    if (maxProt < 0 && length == PAGE) rd[(int) (base >>> SHIFT)] = wr[(int) (base >>> SHIFT)] = bytes; // the offsets agree
    mapped += bytes.length;
  }

  synchronized boolean releaseShared(long base) {
    if (host != null) return hostUnshare(base);
    Long end = shared.remove(base);
    if (end == null) return false;
    unalias(base, end);
    return true;
  }

  synchronized void unalias(long base, long end) {
    mapped -= page(base).data.length;
    rd[(int) (base >>> SHIFT)] = wr[(int) (base >>> SHIFT)] = NONE;
    for (long a = base; a < end; a += PAGE) pages[(int) (a >>> SHIFT + 9)][(int) (a >>> SHIFT) & 511] = null;
  }

  /** Map a loaded segment. Its unused tail in the last 4 KiB reads as zero, as on Android. */
  synchronized void map(long address, byte[] bytes, int size, int access) {
    int length = bytes.length;
    while (length > 0 && bytes[length - 1] == 0) length--; // leave a zero tail uncommitted
    int count = length;
    map(address, bytes.length, size, access, () -> put(address, bytes, 0, count));
  }

  /** The same, from a file that stays: its bytes are read page by page as they are used. */
  synchronized void map(long address, Backing file, long offset, int length, int size, int access) {
    map(address, length, size, access, () -> load(address, length, file, offset));
  }

  private void map(long address, int length, int size, int access, Runnable fill) {
    long start = address & -4096, end = address + size + 4095 & -4096L;
    if (start < IMAGE_START || end > IMAGE_END) throw fault("invalid mapping", address);
    if (mapped + size > LIMIT) throw new IllegalArgumentException("ARM64 guest memory limit exceeded");
    if (mapped(start, start + 1)) throw fault("overlapping mapping", address);
    protect(start, end, READ | WRITE);
    fill.run();
    protect(start, end, access);
    // Use p_filesz, including trailing zeros. Its last partial page still belongs to the file.
    long anonymous = length == 0 ? start : address + length + 4095 & -4096L;
    if (anonymous < end) bss.put(end, anonymous);
  }

  /** MADV_DONTNEED on a library can span file pages and anonymous pages in the same 64 KiB array. */
  boolean dropBss(long start, long end) {
    synchronized (blocks) { // a guest may have made some of the data executable. Take this lock first, as in fetch.
      synchronized (this) {
        if (!mapped(start, end)) return false;
        for (var range : bss.tailMap(start, false).entrySet()) {
          if (range.getValue() >= end) break;
          long from = Math.max(start, range.getValue()), to = Math.min(end, range.getKey());
          blocks.discard(from, to);
          discard(from, to, true);
        }
        return true;
      }
    }
  }

  void unmap(long address, int size) {
    long start = address & -4096, end = address + size + 4095 & -4096L;
    blocks.discard(start, end);
    synchronized (this) {
      bss.remove(end);
      discard(start, end, false);
    }
  }

  // For CPU microtests. Only the ELF loader maps executable code in a running app.
  synchronized long executable(byte[] instructions) {
    long base = IMAGE_START;
    while (page(base) != null) base += PAGE;
    map(base, instructions, instructions.length, READ | EXEC);
    return base;
  }
}
