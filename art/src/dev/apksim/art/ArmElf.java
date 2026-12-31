package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Path;
import java.util.*;
import java.util.function.LongConsumer;
import java.util.function.ToLongFunction;
import java.util.zip.ZipFile;
import java.util.zip.ZipEntry;

/**
 * ELF64/AArch64 dynamic linker for the interpreter. All addresses, including those in
 * relocated data, belong to ArmMemory. The APK is read directly on either host.
 */
class ArmElf {
  private static final String PREFIX = "lib/arm64-v8a/";
  private static final Set<String> SYSTEM = Set.of("libc.so", "libdl.so", "libm.so", "liblog.so",
      "libandroid.so", "libz.so", "libjnigraphics.so", "libEGL.so", "libGLESv1_CM.so", "libGLESv2.so",
      "libGLESv3.so", "libmediandk.so", "libOpenSLES.so", "libaaudio.so", "libvulkan.so", "libstdc++.so",
      "libnativewindow.so", "libcamera2ndk.so", "libOpenMAXAL.so");
  static boolean systemLibrary(String name) { return SYSTEM.contains(name); }
  static Set<String> systemLibraries() { return SYSTEM; }

  /** What a dependency scanner sees for the guest's built-in libraries. No code, sections or DT_NEEDED.
   * The linker resolves their names to system handles without mapping these bytes. */
  static byte[] systemStub(String name) {
    byte[] soname = name.getBytes(java.nio.charset.StandardCharsets.US_ASCII);
    int dynamic = 64 + 2 * 56, strings = dynamic + 4 * 16, size = strings + soname.length + 2;
    ByteBuffer b = ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN);
    b.putInt(0x464c457f).put((byte) 2).put((byte) 1).put((byte) 1); // ELF64, little endian
    b.position(16).putShort((short) 3).putShort((short) 183).putInt(1); // ET_DYN, AArch64
    b.putLong(32, 64);
    b.position(52).putShort((short) 64).putShort((short) 56).putShort((short) 2);
    b.position(64).putInt(1).putInt(4).putLong(0).putLong(0).putLong(0); // read-only PT_LOAD
    b.putLong(size).putLong(size).putLong(4096);
    b.putInt(2).putInt(4).putLong(dynamic).putLong(dynamic).putLong(dynamic); // PT_DYNAMIC
    b.putLong(strings - dynamic).putLong(strings - dynamic).putLong(8);
    b.putLong(5).putLong(strings).putLong(10).putLong(size - strings); // DT_STRTAB, DT_STRSZ
    b.putLong(14).putLong(1).putLong(0).putLong(0); // DT_SONAME, DT_NULL
    b.put((byte) 0).put(soname).put((byte) 0);
    return b.array();
  }

  private final ArmMemory mem;
  private final Path apk;
  private final ApkIndex files;
  private final ToLongFunction<String> imports;
  private final LongConsumer constructor;
  private volatile List<Image> loaded = List.of();
  private long next = ArmMemory.IMAGE_START;
  private int tlsEnd = 512;
  private long serial;

  ArmElf(ArmMemory mem, Path apk, ToLongFunction<String> imports, LongConsumer constructor) {
    this.mem = mem;
    this.apk = apk;
    files = new ApkIndex(apk);
    this.imports = imports;
    this.constructor = constructor;
  }

  private static void check(boolean ok, String reason) {
    if (!ok) throw new IllegalArgumentException(reason);
  }

  private static int bounded(long n, long max) {
    if (n < 0 || n > max) throw new IllegalArgumentException("ELF size or offset out of bounds: " + n);
    return (int) n;
  }

  private static long align(long n, long alignment) {
    return (n + alignment - 1) & -alignment;
  }

  // An APK entry is a file identity. Only a bare dependency or dlopen name may
  // also refer to a loaded library's SONAME, oldest first on duplicates.
  private static Image find(List<Image> images, String file, boolean bare) {
    for (Image im : images) if (im.scope == null && file.equals(im.file)) return im;
    if (bare) for (Image im : images) if (im.scope == null && file.equals(im.soname)) return im;
    return null;
  }

  /** TLS+504 records the last image initialized on this thread. A rejected constructor
   * can leave this marker behind, so serials are never reused, even on load rollback. */
  void initTls(long tls) {
    List<Image> images = loaded;
    if (images.isEmpty()) return;
    long latest = images.get(images.size() - 1).generation;
    long previous = mem.read(tls + 504, 8);
    if (previous >= latest) return;
    for (int i = images.size() - 1; i >= 0; i--) {
      Image im = images.get(i);
      if (im.generation <= previous) break;
      if (im.tlsTemplate != null) mem.put(tls + im.tlsOffset, im.tlsTemplate);
    }
    mem.write(tls + 504, 8, latest);
  }

  Path apk() { return apk; }
  /** The APK's own path on the phone. */
  String install;

  // Android's own libraries are not mapped. Their handles only say where dlsym may look.
  private final Map<String, Long> system = new LinkedHashMap<>();
  synchronized long systemHandle(String name) { return system.computeIfAbsent(name, k -> 0x7000_0000_0000L + 16L * system.size()); }
  boolean isSystem(long handle) { return handle >>> 40 == 0x70; }

  private Image image(long address) {
    for (Image im : loaded) if (address >= im.base && address < im.base + im.span) return im;
    return null;
  }

  /** dladdr: the library and the nearest exported symbol before an address. */
  long describe(long address, long info, ArmRuntime rt) {
    ArmLibc libc = rt.libc;
    Image im = image(address);
    if (im == null) return 0;
    long symbol = im.nearest(address), at = symbol == 0 ? 0 : im.defined(symbol);
    String best = symbol == 0 ? null : im.text(mem.read(symbol, 4));
    mem.write(info, 8, libc.literal(im.path(im.library(rt.vm.storage))));
    mem.write(info + 8, 8, im.base);
    mem.write(info + 16, 8, best == null ? 0 : libc.literal(best));
    mem.write(info + 24, 8, at);
    return 1;
  }

  /** dl_iterate_phdr, by which C++ finds the unwind tables of each library. */
  long iterate(long callback, long data, ArmRuntime rt, ArmLibc libc) {
    List<Image> images = loaded;
    long info = mem.allocate(64);
    try {
      for (Image im : images) {
        mem.write(info, 8, im.base);
        mem.write(info + 8, 8, libc.literal(im.path(im.library(rt.vm.storage))));
        mem.write(info + 16, 8, im.headers);
        mem.write(info + 24, 8, im.headerCount);
        mem.write(info + 32, 8, serial);
        mem.write(info + 40, 8, 0);
        mem.write(info + 48, 8, 0);
        mem.write(info + 56, 8, 0);
        int result = (int) rt.function(callback, info, 64, data);
        if (result != 0) return result;
      }
      return 0;
    } finally { mem.free(info); }
  }

  /** /proc/self/maps */
  String maps(GuestFiles storage) {
    StringBuilder out = new StringBuilder();
    for (Image im : loaded) {
      GuestFiles.Entry file = im.library(storage);
      for (var m : im.mapped.entrySet()) {
        long at = m.getKey(), start = at & -4096L;
        Segment segment = m.getValue();
        long end = align(at + segment.size, 4096);
        long backed = segment.length == 0 ? start : align(at + segment.length, 4096);
        int access = mem.access(at);
        String perms = ((access & ArmMemory.READ) != 0 ? "r" : "-") + ((access & ArmMemory.WRITE) != 0 ? "w" : "-")
            + ((access & ArmMemory.EXEC) != 0 ? "x" : "-");
        ArmApkLibraries.segment(out, start, end, perms, segment.offset & -4096L, backed, file, im.path(file));
      }
    }
    return out.toString();
  }

  /** Where a guest address is, as "libname.so+0x123 (symbol)". */
  String where(long address) {
    Image im = image(address);
    if (im == null) return "0x" + Long.toHexString(address);
    long symbol = im.nearest(address), at = symbol == 0 ? 0 : im.defined(symbol);
    String best = symbol == 0 ? null : im.text(mem.read(symbol, 4));
    return im.file + "+0x" + Long.toHexString(address - im.base) + (best == null ? "" : " (" + best + "+" + (address - at) + ")");
  }

  /** The guest's callers by its frame pointers. */
  String backtrace(ArmCpu cpu) {
    StringBuilder out = new StringBuilder("\n    at " + where(cpu.x[30]));
    long frame = cpu.x[29];
    try {
      for (int i = 0; i < 24 && frame != 0 && (frame & 7) == 0; i++) {
        long next = mem.read(frame, 8), from = mem.read(frame + 8, 8);
        if (from != ArmCpu.RETURN) out.append("\n    at ").append(where(from));
        if (next <= frame) break;
        frame = next;
      }
    } catch (IllegalArgumentException end) {} // a function without a frame pointer
    return out.toString();
  }

  long symbol(long handle, String name) { return symbol(handle, name, null); }

  long symbol(long handle, String name, GuestDexNative scope) {
    List<Image> images = loaded;
    if (handle == 0) return lookup(images.stream().filter(im -> im.scope == scope).toList(), name);
    for (Image im : images) if (im.scope == scope && im.base == handle) return lookup(im.group, name);
    return 0;
  }

  /** RTLD_NEXT: later global libraries, then the caller's dependencies in breadth-first order. */
  long symbolNext(long callerPc, String name, GuestDexNative scope) {
    Image caller = image(callerPc);
    List<Image> images = loaded;
    List<Image> after = new ArrayList<>();
    boolean past = caller == null;
    for (Image im : images) {
      if (im.scope != scope) continue;
      if (im == caller) { past = true; continue; }
      if (past && im.global) after.add(im);
    }
    long found = lookup(after, name);
    if (found != 0) return found;
    if (caller != null && caller.scope == scope) return lookup(caller.group.subList(1, caller.group.size()), name);
    return 0;
  }

  private static long lookup(List<Image> scope, String name) {
    byte[] wanted = (name + "\0").getBytes(java.nio.charset.StandardCharsets.UTF_8);
    int gnu = 5381, old = 0;
    for (int i = 0; i < wanted.length - 1; i++) {
      gnu = gnu * 33 + (wanted[i] & 255);
      old = (old << 4) + (wanted[i] & 255);
      old = (old ^ old >>> 24 & 0xf0) & 0xfffffff;
    }
    for (Image im : scope) {
      long symbol = im.find(wanted, gnu, old);
      if (symbol != 0) return im.defined(symbol);
    }
    return 0;
  }

  /** Map a whole group before binding it so cyclic dependency references can resolve. */
  synchronized long load(String name) {
    String file = name.startsWith("lib") && name.contains(".so") ? name : "lib" + name + ".so";
    if (SYSTEM.contains(file)) return systemHandle(file);
    return loadFile(file, false, 0);
  }

  synchronized long loadFile(String file, boolean bare, int flags) {
    Image old = find(loaded, file, bare);
    boolean global = (flags & 0x100) != 0; // RTLD_GLOBAL
    if (old != null) {
      if (global) old.global = true;
      return old.base;
    }
    if ((flags & 4) != 0) throw new UnsatisfiedLinkError(file + " is not loaded"); // RTLD_NOLOAD
    return mapGroup(file, null, null, global);
  }

  synchronized long loadChild(GuestDexNative scope, GuestDexNative.Entry entry, boolean noLoad) {
    for (Image im : loaded) {
      if (im.child == null || !im.child.id().equals(entry.id())) continue;
      if (im.scope == scope) return im.base;
      if (noLoad) return 0;
      throw new UnsatisfiedLinkError(entry.file() + " already opened by ClassLoader");
    }
    return noLoad ? 0 : mapGroup(entry.file(), scope, entry, false);
  }

  private long mapGroup(String file, GuestDexNative scope, GuestDexNative.Entry entry, boolean global) {
    long mark = next;
    int tlsMark = tlsEnd;
    List<Image> before = loaded;
    List<Image> fresh = new ArrayList<>(), order = new ArrayList<>();
    boolean success = false;
    try {
      Image root;
      if (scope != null) root = discoverChild(scope, entry, fresh, order);
      else try (ZipFile zip = new ZipFile(apk.toFile())) {
        root = discover(zip, file, fresh, order);
      }
      for (Image im : fresh) im.group = im.scope();
      if (global) root.global = true;
      // A handle still searches just the library and its dependencies. Relocations
      // see the namespace's earlier global definitions before the whole local group.
      List<Image> search = new ArrayList<>();
      for (Image im : before) if (im.scope == scope && im.global) search.add(im);
      search.addAll(root.group);
      for (Image im : order) im.link(search);
      List<Image> images = new ArrayList<>(before);
      images.addAll(fresh);
      loaded = List.copyOf(images);
      for (Image im : order) im.initialize();
      success = true;
      return root.base;
    } catch (IOException | IllegalArgumentException | IndexOutOfBoundsException e) {
      UnsatisfiedLinkError error = new UnsatisfiedLinkError("ARM64 " + file + ": " + e.getMessage());
      error.initCause(e);
      throw error;
    } finally {
      if (!success) {
        // Include images loaded recursively from constructors.
        List<Image> current = loaded;
        loaded = before;
        if (current == before) for (Image im : fresh) im.unmap();
        else for (int i = before.size(); i < current.size(); i++) current.get(i).unmap();
        next = mark;
        tlsEnd = tlsMark;
      }
    }
  }

  private Image discoverChild(GuestDexNative scope, GuestDexNative.Entry entry, List<Image> fresh, List<Image> order) throws IOException {
    check(loaded.size() + fresh.size() < 128, "too many ARM64 libraries");
    Image im = new Image(entry.file(), next);
    im.scope = scope;
    im.child = entry;
    fresh.add(im);
    try (Source source = new Source(scope.bytes(entry))) { im.map(source); }
    for (String file : im.needed) {
      if (SYSTEM.contains(file)) continue;
      Image dependency = null;
      for (List<Image> group : List.of(loaded, fresh)) {
        for (Image other : group) if (other.scope == scope && (file.equals(other.file) || file.equals(other.soname))) {
          dependency = other;
          break;
        }
        if (dependency != null) break;
      }
      if (dependency == null) {
        GuestDexNative.Entry child = scope.entry(scope.resolve(file));
        for (Image other : loaded) if (other.child != null && child.id().equals(other.child.id()))
          throw new UnsatisfiedLinkError(file + " already opened by ClassLoader");
        dependency = discoverChild(scope, child, fresh, order);
      }
      im.deps.add(dependency);
    }
    order.add(im);
    return im;
  }

  private Image discover(ZipFile zip, String file, List<Image> fresh, List<Image> order) throws IOException {
    if (!fresh.isEmpty()) { // DT_NEEDED. loadFile has already checked the root.
      Image known = find(loaded, file, true);
      if (known == null) known = find(fresh, file, true);
      if (known != null) return known;
    }
    check(loaded.size() + fresh.size() < 128, "too many ARM64 libraries");
    check(file.matches("[a-zA-Z0-9_+.-]{1,240}\\.so(?:\\.[0-9.]+)?"), "invalid library name");
    var entry = zip.getEntry(PREFIX + file);
    if (entry == null) throw new IllegalArgumentException("missing " + PREFIX + file);
    Image im = new Image(file, next);
    fresh.add(im);
    try (Source source = new Source(zip, entry, files)) {
      im.map(source);
    }
    for (String dependency : im.needed) {
      if (!SYSTEM.contains(dependency)) im.deps.add(discover(zip, dependency, fresh, order));
    }
    order.add(im);
    return im;
  }

  // Stream file-backed segments into their final storage. A multi-megabyte .so need
  // never coexist on the heap with a second, complete copy of its uncompressed file.
  private static final class Source implements AutoCloseable {
    final ZipFile zip;
    final ZipEntry entry;
    final int size;
    final ArmMemory.Backing stored; // for an entry that is not compressed
    ByteBuffer inflated;
    InputStream in;
    int position;

    Source(byte[] guest) {
      zip = null;
      entry = null;
      stored = null;
      size = guest.length;
      inflated = ByteBuffer.wrap(guest);
      in = InputStream.nullInputStream();
    }

    Source(ZipFile zip, ZipEntry entry, ApkIndex files) throws IOException {
      this.zip = zip;
      this.entry = entry;
      size = bounded(entry.getSize(), 256 << 20);
      in = zip.getInputStream(entry);
      long[] place = entry.getMethod() == ZipEntry.STORED ? files.place(entry.getName()) : null;
      stored = place == null ? null : (at, into) -> files.readAt(place[0] + at, into, (int) Math.min(into.length, place[1] - at));
    }

    // Deflated entries have no random access. Inflate once outside the heap, then
    // let untouched and evicted pages use the same fault path as a stored entry.
    ArmMemory.Backing backing() throws IOException {
      if (stored != null) return stored;
      if (inflated == null) {
        try (InputStream stream = zip.getInputStream(entry)) {
          inflated = Apk.readEntry(stream, size, size);
        }
      }
      ByteBuffer data = inflated; // the pages need only this mapping, not the ZipFile
      return (at, into) -> data.get((int) at, into, 0, Math.min(into.length, data.limit() - (int) at));
    }

    byte[] read(int offset, int length, int capacity) throws IOException {
      check(offset >= 0 && offset <= size - length, "invalid ELF file range");
      byte[] data = new byte[capacity];
      if (length == 0) return data;
      if (inflated != null) {
        inflated.get(offset, data, 0, length);
        return data;
      }
      if (offset < position) {
        in.close();
        in = zip.getInputStream(entry);
        position = 0;
      }
      in.skipNBytes(offset - position);
      check(in.readNBytes(data, 0, length) == length, "truncated ELF file");
      position = offset + length;
      return data;
    }

    @Override public void close() throws IOException { in.close(); }
  }

  private record Segment(int size, int offset, int length) {}

  private final class Image {
    final long base;
    final long generation = ++serial;
    final String file;
    final Map<Long, Segment> mapped = new LinkedHashMap<>();
    final List<String> needed = new ArrayList<>();
    final List<Image> deps = new ArrayList<>();
    final Map<Integer, Long> tags = new HashMap<>();
    List<Image> group;
    GuestDexNative scope;
    GuestDexNative.Entry child;
    String soname;
    volatile boolean global;
    long span, roStart, roEnd, strings, stringSize, symbols;
    int symbolCount, tlsOffset, headerCount;
    long headers;
    byte[] tlsTemplate;

    Image(String file, long base) { this.file = file; this.base = base; }

    void unmap() { mapped.forEach((at, segment) -> mem.unmap(at, segment.size)); }

    GuestFiles.Entry library(GuestFiles storage) { return child == null ? storage.library(file) : null; }

    String path(GuestFiles.Entry entry) {
      if (entry != null) return entry.path();
      return child != null ? child.path() : install == null ? file : install + "!/" + PREFIX + file;
    }

    List<Image> scope() {
      Set<Image> seen = new LinkedHashSet<>();
      ArrayDeque<Image> queue = new ArrayDeque<>();
      queue.add(this);
      while (!queue.isEmpty()) {
        Image im = queue.remove();
        if (seen.add(im)) queue.addAll(im.deps);
      }
      return List.copyOf(seen);
    }

    // Virtual offsets must also stay within this module. ArmMemory checks segment holes.
    long addr(long offset, long size) {
      if (size < 0 || offset < 0 || offset > span - size)
        throw new IllegalArgumentException(file + " outside image at 0x" + Long.toHexString(offset));
      return base + offset;
    }

    long tag(int key) { return tags.getOrDefault(key, 0L); }

    String text(long index) {
      check(index >= 0 && index < stringSize, "bad dynamic string index");
      return mem.string(strings + index, (int) Math.min(65536, stringSize - index));
    }

    void map(Source source) throws IOException {
      ByteBuffer b = ByteBuffer.wrap(source.read(0, 64, 64)).order(ByteOrder.LITTLE_ENDIAN);
      check(b.getInt(0) == 0x464c457f && b.get(4) == 2 && b.get(5) == 1
          && b.get(6) == 1 && b.getShort(16) == 3 && b.getShort(18) == 183 && b.getInt(20) == 1,
          "expected little-endian AArch64 shared object");
      int count = bounded(Short.toUnsignedInt(b.getShort(56)), 512);
      check(b.getShort(54) == 56, "bad program header size");
      int offsetTable = bounded(b.getLong(32), source.size - count * 56L);
      b = ByteBuffer.wrap(source.read(offsetTable, count * 56, count * 56)).order(ByteOrder.LITTLE_ENDIAN);
      headerCount = count;
      long dynamic = 0, dynamicSize = 0, filled = -1; // where the last segment ends
      int before = 0;
      for (int ph = 0; ph < b.limit(); ph += 56) {
        int type = b.getInt(ph), flags = b.getInt(ph + 4);
        if (type != 1 && type != 2 && type != 7 && type != 0x6474e552) continue;
        long va = b.getLong(ph + 16);
        int size = bounded(b.getLong(ph + 40), ArmMemory.LIMIT);
        if (size == 0) continue;
        check(va >= 0 && va <= 0x7000_0000L - base - size, "invalid segment address");
        int length = bounded(b.getLong(ph + 32), size);
        int offset = bounded(b.getLong(ph + 8), source.size - length);
        switch (type) {
          case 1 -> { // PT_LOAD, with the tail zeroed by the Java allocation.
            if ((flags & 2) == 0 && length >= 4 * ArmMemory.PAGE)
              mem.map(base + va, source.backing(), offset, length, size, flags & 5);
            else mem.map(base + va, source.read(offset, length, length), size, flags & 7);
            mapped.put(base + va, new Segment(size, offset, length));
            if (filled >= 0) fill(filled, base + va & -4096L, before, flags);
            filled = base + va + size + 4095 & -4096L;
            before = flags;
            span = Math.max(span, va + size);
            if (offset <= offsetTable && offsetTable + count * 56 <= offset + length) headers = base + va + offsetTable - offset;
          }
          case 2 -> { dynamic = va; dynamicSize = length; }
          case 7 -> {
            long alignment = Math.max(1, b.getLong(ph + 48));
            check(alignment <= 65536 && Long.bitCount(alignment) == 1, "invalid TLS alignment");
            tlsOffset = (int) align(tlsEnd, alignment);
            tlsEnd = bounded((long) tlsOffset + size, 65536);
            tlsTemplate = source.read(offset, length, size);
          }
          case 0x6474e552 -> { roStart = va; roEnd = va + size; }
        }
      }
      if (headers == 0) { // not in any segment: a copy will do
        headers = mem.allocate(Math.max(1, count * 56));
        mem.put(headers, b.array());
      }
      next = align(base + span, 65536);
      check(dynamicSize >= 16 && dynamicSize <= 65536, "missing or oversized PT_DYNAMIC");
      long start = addr(dynamic, dynamicSize);
      List<Long> names = new ArrayList<>();
      for (long p = start; ; p += 16) {
        check(p <= start + dynamicSize - 16, "unterminated dynamic table");
        long key = mem.read(p, 8), value = mem.read(p + 8, 8);
        if (key == 0) break;
        if (key == 1) names.add(value);
        else tags.put(bounded(key, Integer.MAX_VALUE), value);
      }
      check(tag(11) == 24 && (tag(9) == 0 || tag(9) == 24), "invalid symbol or relocation size");
      stringSize = tag(10);
      strings = addr(tag(5), stringSize);
      for (long index : names) needed.add(text(index));
      if (tag(14) != 0) soname = text(tag(14));
      global = (tag(0x6ffffffb) & 2) != 0; // DT_FLAGS_1, DF_1_GLOBAL
      symbolCount = countSymbols();
      symbols = addr(tag(6), symbolCount * 24L);
    }

    /**
     * Linkers align segments to 16 KiB or more and leave holes between them. Android 15's linker can extend a
     * segment over such a hole too. Here it matters for speed: ArmMemory answers at once only for whole 64 KiB pages.
     * The part in the first page of the next segment goes with that one, so that both sides gain.
     */
    private void fill(long from, long to, int before, int after) {
      if (from >= to || to - from > 1 << 20) return;
      long middle = Math.max(from, to & -65536L);
      for (int side = 0; side < 2; side++) {
        long start = side == 0 ? from : middle, end = side == 0 ? middle : to;
        if (start == end) continue;
        mem.protect(start, end, (side == 0 ? before : after) & (ArmMemory.READ | ArmMemory.WRITE));
        mapped.put(start, new Segment((int) (end - start), 0, 0));
      }
    }

    /** Whether other libraries and dlsym can see it. */
    private boolean exported(long sym) {
      int visibility = (int) mem.read(sym + 5, 1) & 3;
      return mem.read(sym + 4, 1) >= 16 && visibility != 1 && visibility != 2 && mem.read(sym + 6, 2) != 0;
    }

    private boolean matches(long index, byte[] name) {
      if (index <= 0 || index >= symbolCount || !exported(symbols + index * 24)) return false;
      long at = addr(tag(5) + mem.read(symbols + index * 24, 4), name.length);
      for (int i = 0; i < name.length; i++) if ((byte) mem.read(at + i, 1) != name[i]) return false;
      return true;
    }

    /** The exported symbol of a name, by the library's own hash table as Android's linker does, or 0. */
    long find(byte[] name, int gnu, int old) {
      long hash = tag(0x6ffffef5);
      if (hash == 0) {
        long table = addr(tag(4), 8), buckets = mem.read(table, 4);
        for (long i = buckets == 0 ? 0 : mem.read(table + 8 + 4 * (old % buckets), 4), n = 0; i != 0 && n < symbolCount; i = mem.read(table + 8 + 4 * (buckets + i), 4), n++)
          if (matches(i, name)) return symbols + i * 24;
        return 0;
      }
      long header = addr(hash, 16), buckets = mem.read(header, 4), first = mem.read(header + 4, 4), words = mem.read(header + 8, 4);
      long unsigned = gnu & 0xffffffffL, shift = mem.read(header + 12, 4);
      if (buckets == 0) return 0;
      if (words != 0) {
        long filter = mem.read(header + 16 + 8 * (unsigned / 64 % words), 8);
        if ((filter >>> (unsigned & 63) & filter >>> (unsigned >>> shift & 63) & 1) == 0) return 0;
      }
      long table = header + 16 + 8 * words, i = mem.read(table + 4 * (unsigned % buckets), 4);
      if (i < first) return 0;
      for (; i < symbolCount; i++) {
        int chained = (int) mem.read(table + 4 * buckets + 4 * (i - first), 4);
        if ((chained | 1) == (gnu | 1) && matches(i, name)) return symbols + i * 24;
        if ((chained & 1) != 0) return 0;
      }
      return 0;
    }

    /** The last exported symbol that does not start after an address, or 0. */
    long nearest(long address) {
      long best = 0, at = 0;
      for (int i = 1; i < symbolCount; i++) {
        long sym = symbols + i * 24L;
        if (!exported(sym)) continue;
        long value = defined(sym);
        if (value <= address && value > at) { best = sym; at = value; }
      }
      return best;
    }

    long defined(long sym) {
      long value = mem.read(sym + 8, 8);
      if (mem.read(sym + 6, 2) == 0xfff1) return value; // SHN_ABS
      if ((mem.read(sym + 4, 1) & 15) == 6) return tlsOffset + value;
      return addr(value, 0);
    }

    // Neither section headers nor an unstripped .symtab are needed. GNU hash chains
    // start at symoffset and are contiguous, with bit zero terminating each chain.
    int countSymbols() {
      int max = (int) Math.min(500000, span / 24);
      if (tag(4) != 0) return bounded(mem.read(addr(tag(4), 8) + 4, 4), max);
      long hash = tag(0x6ffffef5);
      check(hash != 0, "missing ELF symbol hash");
      long header = addr(hash, 16);
      int buckets = bounded(mem.read(header, 4), 1 << 20);
      int first = bounded(mem.read(header + 4, 4), max);
      long start = hash + 16 + 8 * mem.read(header + 8, 4);
      long table = addr(start, buckets * 4L);
      long last = 0;
      for (int i = 0; i < buckets; i++) last = Math.max(last, mem.read(table + 4L * i, 4));
      if (last == 0) return first;
      check(last >= first, "bad GNU hash bucket");
      for (long i = last; i < max; i++) {
        long chain = start + buckets * 4L + (i - first) * 4;
        if ((mem.read(addr(chain, 4), 4) & 1) != 0) return (int) (i + 1);
      }
      throw new IllegalArgumentException("unterminated GNU symbol hash");
    }

    long resolve(long index, List<Image> scope) {
      if (index == 0) return 0;
      check(index < symbolCount, "bad relocation symbol");
      long sym = symbols + index * 24;
      if (mem.read(sym + 6, 2) != 0) return defined(sym);
      String name = text(mem.read(sym, 4));
      long found = lookup(scope, name);
      if (found != 0 || mem.read(sym + 4, 1) >>> 4 == 2) return found; // undefined weak
      long shim = imports.applyAsLong(name);
      if (shim == 0) throw new IllegalArgumentException(file + ": unresolved import " + name);
      return shim;
    }

    void relocate(long offset, long info, long addend, List<Image> scope) {
      int type = (int) info;
      if (type == 0) return;
      long at = addr(offset, type == 1031 ? 16 : 8);
      long index = info >>> 32;
      switch (type) {
        case 1027 -> mem.write(at, 8, base + addend); // RELATIVE
        case 257, 1025, 1026 -> mem.write(at, 8, resolve(index, scope) + addend); // ABS64, GLOB_DAT, JUMP_SLOT
        case 1030, 1031 -> { // TLS_TPREL64 or TLSDESC
          long relative = (index == 0 ? tlsOffset : resolve(index, scope)) + addend;
          check(relative >= 512 && relative < 65536, "TLS outside static block");
          if (type == 1031) {
            long stub = imports.applyAsLong("__apksim_tlsdesc");
            check(stub != 0, "missing TLSDESC resolver");
            mem.write(at, 8, stub);
            at += 8;
          }
          mem.write(at, 8, relative);
        }
        default -> throw new IllegalArgumentException(file + ": unsupported AArch64 relocation " + type);
      }
    }

    void rela(long offset, long size, List<Image> scope) {
      long start = addr(offset, size);
      check(size % 24 == 0, "truncated RELA table");
      for (long p = start; p < start + size; p += 24)
        relocate(mem.read(p, 8), mem.read(p + 8, 8), mem.read(p + 16, 8), scope);
    }

    void relative(long offset) {
      long p = addr(offset, 8);
      mem.write(p, 8, base + mem.read(p, 8));
    }

    // Direct entries relocate one pointer. A following odd word selects up to 63 more.
    void relr(long offset, long size) {
      long start = addr(offset, size), cursor = 0;
      check(size % 8 == 0, "truncated RELR table");
      for (long p = start; p < start + size; p += 8) {
        long word = mem.read(p, 8);
        if ((word & 1) == 0) {
          relative(word);
          cursor = word + 8;
        } else {
          check(cursor != 0, "RELR bitmap without base");
          for (long mask = word >>> 1; mask != 0; mask &= mask - 1)
            relative(cursor + Long.numberOfTrailingZeros(mask) * 8L);
          cursor += 63 * 8;
        }
      }
    }

    // Android's APS2 groups delta-encoded entries. Each field may be common to a group.
    void packed(long offset, long size, List<Image> scope) {
      long p = addr(offset, size);
      check(size >= 4 && mem.read(p, 4) == 0x32535041, "missing APS2 header");
      class Reader {
        long cursor = p + 4;
        long next() {
          long value = 0;
          for (int shift = 0; shift < 64 && cursor < p + size; shift += 7) {
            long b = mem.read(cursor++, 1);
            if (shift == 63) check(b == 0 || b == 127, "overflowing APS2 integer");
            value |= (b & 127) << shift;
            if (b < 128) return shift < 63 && b >= 64 ? value | (-1L << (shift + 7)) : value;
          }
          throw new IllegalArgumentException("bad APS2 integer");
        }
      }
      Reader r = new Reader();
      int left = bounded(r.next(), span / 8);
      long at = r.next(), addend = 0;
      while (left > 0) {
        int count = bounded(r.next(), left), flags = bounded(r.next(), 15);
        check(count > 0 && (flags & 12) != 4, "bad APS2 group");
        long stride = (flags & 2) != 0 ? r.next() : 0;
        long common = (flags & 1) != 0 ? r.next() : 0;
        if ((flags & 8) == 0) addend = 0;
        else if ((flags & 4) != 0) addend += r.next();
        for (int i = 0; i < count; i++) {
          at += (flags & 2) != 0 ? stride : r.next();
          long info = (flags & 1) != 0 ? common : r.next();
          if ((flags & 12) == 8) addend += r.next();
          relocate(at, info, addend, scope);
        }
        left -= count;
      }
    }

    void link(List<Image> scope) {
      check(tag(17) == 0 && tag(0x6000000f) == 0 && (tag(20) == 0 || tag(20) == 7), "REL format unsupported");
      if (tag(36) != 0) relr(tag(36), tag(35));
      if (tag(0x6fffe000) != 0) relr(tag(0x6fffe000), tag(0x6fffe001));
      if (tag(0x60000011) != 0) packed(tag(0x60000011), tag(0x60000012), scope);
      rela(tag(7), tag(8), scope);
      rela(tag(23), tag(2), scope);
      if (roEnd > roStart) mem.protect(base + roStart & -4096, base + roEnd + 4095 & -4096L, ArmMemory.READ);
    }

    void initialize() {
      if (tag(12) != 0) constructor.accept(addr(tag(12), 4));
      long length = tag(27), array = addr(tag(25), length);
      check(length % 8 == 0 && length <= 65536, "bad init array");
      for (long p = array; p < array + length; p += 8) {
        long fn = mem.read(p, 8);
        if (fn != 0 && fn != -1) constructor.accept(fn);
      }
    }
  }
}
