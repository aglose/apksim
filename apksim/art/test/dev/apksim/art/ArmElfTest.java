package dev.apksim.art;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;

/** No NDK, host JNI, executable host mappings or native access required. */
public final class ArmElfTest {
  private static void eq(long want, long got) {
    if (want != got) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void fault(Runnable op) {
    try { op.run(); } catch (IllegalArgumentException | ArmRuntime.Crash expected) { return; }
    throw new AssertionError("invalid memory access accepted");
  }

  private static void reject(ArmElf elf, String library) {
    try { elf.load(library); } catch (UnsatisfiedLinkError expected) { return; }
    throw new AssertionError("invalid library accepted: " + library);
  }

  private static void memory() {
    ArmMemory mem = new ArmMemory();
    long first = mem.allocate(17), second = mem.allocate(8);
    eq(0, (first | second) & 15);
    mem.write(first + 1, 8, 0xabcdef1234567890L);
    eq(0xabcdef12L, mem.read(first + 5, 4));
    mem.put(first + 9, new byte[]{97, 0});
    if (!mem.string(first + 9).equals("a")) throw new AssertionError();
    long pages = mem.allocate(5 * 4096); // a large block ends at an unmapped page
    mem.write(pages + 5 * 4096 - 1, 1, 1);
    fault(() -> mem.write(pages + 5 * 4096 - 1, 2, 1));
    mem.free(pages);
    fault(() -> mem.read(pages, 1));
    fault(() -> mem.read(first - 1, 2));
    fault(() -> mem.get(Long.MAX_VALUE, 8));
    fault(() -> mem.fetch(first));
    fault(() -> mem.allocate(Integer.MAX_VALUE));
    mem.free(second);
    mem.free(first);
    fault(() -> mem.free(first));
    fault(() -> mem.free(first + 16));
    eq(first, mem.allocate(20));
    eq(0, mem.read(first, 8));
    mem.free(first);
    // Malloc and free in a random order. Live blocks never overlap and new ones are zero.
    Random random = new Random(7);
    List<long[]> live = new ArrayList<>();
    for (int i = 0; i < 20000; i++) {
      if (live.size() > 200 || !live.isEmpty() && random.nextInt(3) == 0) {
        long[] block = live.remove(random.nextInt(live.size()));
        eq(block[0], mem.read(block[0], 8));
        eq(block[0], mem.read(block[0] + block[1] - 8, 8));
        mem.free(block[0]);
      } else {
        int size = 16 + random.nextInt(random.nextInt(10) == 0 ? 100000 : 600);
        long block = random.nextInt(8) == 0 ? mem.allocateAligned(size, 1 << random.nextInt(14)) : mem.allocate(size);
        eq(0, mem.read(block, 8) | mem.read(block + size - 8, 8));
        mem.write(block, 8, block);
        mem.write(block + size - 8, 8, block);
        live.add(new long[]{block, size});
      }
    }
    for (long[] block : live) mem.free(block[0]);
    eq(0, mem.used());
    blocks();
  }

  /** Large blocks: as many as the guest limit allows, reachable without the slow path up to their last byte. */
  private static void blocks() {
    ArmMemory mem = new ArmMemory();
    long[] many = new long[ArmMemory.LIMIT / 12288 - 1000];
    for (int i = 0; i < many.length; i++) mem.write(many[i] = mem.allocate(8200 + i % 4000), 8, i);
    for (int i = 0; i < many.length; i++) {
      eq(i, mem.read(many[i], 8));
      mem.free(many[i]);
    }
    eq(0, mem.used());
    for (int size : new int[]{9 * 4096, 65536, 65536 + 4096, 3 * 65536 - 4096}) {
      long block = mem.allocate(size), end = block + size;
      mem.write(end - 8, 8, 0x1122334455667788L);
      byte[] last = mem.wr[(int) (end - 1 >>> 16)];
      if (last == ArmMemory.NONE || last != mem.rd[(int) (end - 1 >>> 16)]) throw new AssertionError("slow end of a block of " + size);
      eq(0x1122334455667788L, ArmMemory.r8(mem, mem.rd, end - 8));
      for (int more = 1; more < 8; more++) {
        long at = end - 8 + more;
        fault(() -> ArmMemory.r8(mem, mem.rd, at));
        fault(() -> ArmMemory.w8(mem, mem.wr, at, 0));
      }
      fault(() -> mem.put(end - 1, new byte[2]));
      fault(() -> mem.get(end - 1, 2));
      fault(() -> mem.fill(end - 1, 2, 1));
      eq(0x1122334455667788L, mem.read(end - 8, 8)); // nothing written by a refused store
      if (mem.idle.compress(0) <= 0 || mem.rd[(int) (end - 1 >>> 16)] != ArmMemory.NONE) throw new AssertionError("not packed: " + size);
      eq(0x1122334455667788L, mem.read(end - 8, 8));
      if (mem.wr[(int) (end - 1 >>> 16)] == ArmMemory.NONE) throw new AssertionError("slow after packing");
      fault(() -> mem.read(end - 7, 8));
      mem.write(block, 8, 5);
      mem.idle.compress(0);
      mem.discard(end - 4096, end, true); // a part of a packed page
      eq(0, mem.read(end - 8, 8));
      mem.free(block);
      fault(() -> ArmMemory.r8(mem, mem.rd, block));
    }
    // Two blocks with nothing mapped between them: no transfer may pass over it.
    long one = mem.allocate(9 * 4096), two = mem.allocate(9 * 4096), low = Math.min(one, two), high = Math.max(one, two);
    int across = (int) (high - low) + 100;
    fault(() -> mem.copy(low + 8, low, across));
    fault(() -> mem.copy(low, low + 8, across));
    fault(() -> mem.get(low, across));
  }

  private static void mappings() {
    ArmMemory mem = new ArmMemory();
    ArmMaps maps = new ArmMaps(mem);
    int page = 4096;
    byte[] a = new byte[2 * page], b = new byte[2 * page];
    GuestFiles.Entry file = new GuestFiles.Entry(123, "/data/guest", a.length, 0, a.length);
    GuestFiles.Node left = new GuestFiles.Node(false), right = new GuestFiles.Node(false);
    left.bytes = a;
    right.bytes = b;
    left.pin();
    long at = maps.share(0, page, 3, 1, file, page, left);
    eq(ArmMemory.ANONYMOUS, at);
    mem.write(at, 1, 42);
    eq(42, a[page]);
    // The unused tail of the table entry must never become guest memory.
    if (maps.protect(at + page, page, 3) || maps.protect(at, 2 * page, 3)
        || maps.release(at + page, page)) throw new AssertionError();
    fault(() -> mem.read(at + page, 1));
    eq(-1, maps.map(at + page, page, 3, 18, null, 0));
    right.pin();
    eq(at, maps.share(at, page, 3, 17, file, 0, right));
    mem.write(at, 1, 7);
    eq(7, b[0]);
    eq(42, a[page]);
    if (!maps.snapshot().contains("rw-s 00000000 00:00 123 /data/guest\n")) throw new AssertionError();
    eq(at, maps.map(at, page, 3, 18, null, 0));
    eq(at + page, maps.map(at + page, page, 3, 18, null, 0));
    mem.write(at + page, 1, 99);
    left.pin();
    eq(-1, maps.share(at, page, 3, 17, file, 0, left));
    left.unpin();
    eq(99, mem.read(at + page, 1));
    if (!maps.release(at, 2 * page) || !maps.snapshot().isEmpty()) throw new AssertionError();
    eq(0, mem.used());
  }

  /** A file grown and mapped in 32 KiB regions, as for a SQLite shared memory index. */
  private static void growingViews() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    try {
      vm.natives.enable(Path.of("testapks/arm64-fixture/arm64-fixture.apk"), GuestNatives.Mode.INTERPRET);
      ArmRuntime rt = vm.natives.armRuntime();
      ArmMemory mem = rt.mem;
      int size = 32768;
      long buf = mem.allocate(128);
      mem.put(buf, "/data/user/0/fixture/index-shm\0".getBytes(java.nio.charset.StandardCharsets.UTF_8));
      long fd = rt.function(rt.resolve("open"), buf, 66, 0600);
      if (fd < 0) throw new AssertionError();
      long resize = rt.resolve("ftruncate"), map = rt.resolve("mmap"), unmap = rt.resolve("munmap");
      eq(0, rt.function(resize, fd, size));
      long first = rt.function(map, 0, size, 3, 1, fd, 0);
      eq(0, rt.function(resize, fd, size * 2));
      long second = rt.function(map, 0, size, 3, 1, fd, size);
      mem.write(first, 1, 42);
      mem.write(second, 1, 77);
      eq(1, rt.function(rt.resolve("pread"), fd, buf, 1, 0));
      eq(42, mem.read(buf, 1));
      eq(1, rt.function(rt.resolve("pread"), fd, buf, 1, size));
      eq(77, mem.read(buf, 1));
      eq(1, rt.function(rt.resolve("pwrite"), fd, buf, 1, 0));
      eq(77, mem.read(first, 1));
      // Neither a failed map nor a fixed replacement may leak a reference to the backing.
      eq(-1, rt.function(map, 0, size, 3, 1, fd, 2 * size));
      eq(-1, rt.function(map, first + 4096, size, 3, 17, fd, 0));
      eq(first, rt.function(map, first, size, 3, 17, fd, 0));
      eq(-1, rt.function(resize, fd, 0));
      eq(-1, rt.function(unmap, first, 4096));
      eq(0, rt.function(unmap, first, size));
      eq(0, rt.function(rt.resolve("close"), fd));
      mem.put(buf, "/data/user/0/fixture/index-shm\0".getBytes(java.nio.charset.StandardCharsets.UTF_8));
      eq(-1, rt.function(rt.resolve("open"), buf, 514, 0600)); // O_TRUNC would detach the live view
      fd = rt.function(rt.resolve("open"), buf, 2, 0600);
      eq(-1, rt.function(resize, fd, 2 << 20));
      eq(77, mem.read(second, 1));
      eq(0, rt.function(unmap, second, size));
      eq(0, rt.function(resize, fd, 2 << 20));
      eq(1, rt.function(rt.resolve("pread"), fd, buf, 1, 0));
      eq(77, mem.read(buf, 1));
      eq(0, rt.function(resize, fd, 0));
      eq(0, rt.function(rt.resolve("close"), fd));
      mem.free(buf);
    } finally {
      vm.threads.close();
    }
  }

  private static void bss() {
    ArmMemory mem = new ArmMemory();
    ArmMaps maps = new ArmMaps(mem);
    long base = ArmMemory.IMAGE_START;
    int rw = ArmMemory.READ | ArmMemory.WRITE;
    // The file ends in zeros part way through the second page. Neither file page is anonymous.
    mem.map(base + 32, new byte[4096], 5 * 4096 - 32, rw);
    for (int i = 1; i <= 5; i++) mem.write(base + i * 4096 - 1, 1, i);
    mem.protect(base + 8192, base + 12288, ArmMemory.READ);
    if (maps.drop(base + 1, 16384) || maps.drop(base, Long.MAX_VALUE)) throw new AssertionError();
    eq(3, mem.read(base + 12287, 1));
    if (!maps.drop(base, 12289)) throw new AssertionError();
    eq(1, mem.read(base + 4095, 1));
    eq(2, mem.read(base + 8191, 1));
    eq(0, mem.read(base + 12287, 1));
    fault(() -> mem.write(base + 12287, 1, 1));
    eq(0, mem.read(base + 16383, 1));
    eq(5, mem.read(base + 20479, 1));
    // A failed library load can give the same address back to a file-backed segment.
    mem.unmap(base + 32, 5 * 4096 - 32);
    mem.map(base, new byte[5 * 4096], 5 * 4096, rw);
    mem.write(base + 16383, 1, 7);
    maps.drop(base, 5 * 4096);
    eq(7, mem.read(base + 16383, 1));
  }

  private static void trim() throws Exception {
    Vm vm = new Vm(List.of(), "fixture");
    vm.natives.enable(Path.of("testapks/arm64-fixture/arm64-fixture.apk"), GuestNatives.Mode.INTERPRET);
    ArmMemory mem = vm.natives.armRuntime().mem;
    int page = ArmMemory.PAGE;
    long base = ArmMemory.IMAGE_START + 16 * page;
    int[] reads = {0};
    mem.map(base, (offset, bytes) -> {
      reads[0]++;
      Arrays.fill(bytes, (byte) (1 + offset / page));
    }, 0, page * 3, page * 3, ArmMemory.READ | ArmMemory.EXEC);
    int before = mem.used();
    eq(0x1010101, mem.fetch(base));
    eq(2, mem.read(base + page, 1));
    mem.protect(base + page, base + page + 4096, ArmMemory.READ | ArmMemory.WRITE);
    mem.write(base + page, 1, 42);
    mem.protect(base + page, base + page + 4096, ArmMemory.READ);
    eq(2, reads[0]);
    vm.trim();
    eq(before, mem.used());
    eq(42, mem.read(base + page, 1)); // a formerly writable page cannot be reloaded
    eq(2, reads[0]);
    eq(0x1010101, mem.fetch(base));
    eq(3, reads[0]);
    eq(3, mem.read(base + page * 2, 1));
    eq(4, reads[0]);
    fault(() -> mem.write(base, 1, 7));

    // A bulk read can hold a page as the main thread drops it from the fast lookup table.
    var reader = new java.util.concurrent.FutureTask<Void>(() -> {
      byte[] bytes = new byte[8192];
      for (int i = 0; i < 500; i++) {
        mem.get(base + page - 4096, bytes, 0, bytes.length);
        eq(1, bytes[4095]);
        eq(42, bytes[4096]);
        eq(0x3030303, mem.fetch(base + 2 * page));
      }
      return null;
    });
    Thread worker = new Thread(reader, "apksim-test-arm-reader");
    worker.setDaemon(true);
    worker.start();
    for (int i = 0; i < 500; i++) mem.trim();
    reader.get(10, java.util.concurrent.TimeUnit.SECONDS);
    vm.threads.close();
    if (!mem.closed) throw new AssertionError("ARM64 work outlived the guest");
  }

  private static void constructor() {
    ArmMemory mem = new ArmMemory();
    ArmCpu cpu = new ArmCpu(mem);
    cpu.x[31] = mem.allocate(65536) + 65536;
    ArmCpu.Trap unexpected = (c, address) -> { throw new AssertionError("unexpected trap " + address); };
    Path path = Path.of("testapks/arm64-fixture/arm64-fixture.apk");
    int[] calls = {0};
    ArmElf elf = new ArmElf(mem, path, name -> 0, fn -> {
      calls[0]++;
      cpu.run(fn, unexpected);
    });
    long sensor = elf.load("sensor");
    eq(sensor, elf.load("libsensor.so"));
    long child = elf.load("offset");
    eq(1, calls[0]);
    long adjust = elf.symbol(sensor, "adjust");
    eq(adjust, elf.symbol(child, "adjust"));
    eq(0, elf.symbol(child, "JNI_OnLoad"));
    mem.fetch(elf.symbol(sensor, "JNI_OnLoad"));
    fault(() -> mem.write(adjust, 4, 0));
    fault(() -> mem.fetch(adjust + 2));
    fault(() -> mem.free(sensor));
    cpu.x[0] = 12;
    cpu.run(adjust, unexpected);
    eq(41, cpu.x[0]); // dependency's constructor supplies the 5 in n*3+5
    reject(elf, "../sensor");
    reject(elf, "absent");
    eq(adjust, elf.symbol(sensor, "adjust"));
  }

  // Sectionless ELF with both RELR and Android packed relocations. No executable bytes.
  private static byte[] packed() {
    ByteBuffer b = ByteBuffer.allocate(1024).order(ByteOrder.LITTLE_ENDIAN);
    b.putInt(0x464c457f).put((byte) 2).put((byte) 1).put((byte) 1);
    b.position(16).putShort((short) 3).putShort((short) 183).putInt(1);
    b.putLong(32, 64).putShort(52, (short) 64).putShort(54, (short) 56).putShort(56, (short) 3);
    b.position(64).putInt(1).putInt(6).putLong(0).putLong(0).putLong(0).putLong(1024).putLong(1024).putLong(4096);
    b.putInt(2).putInt(6).putLong(256).putLong(256).putLong(0).putLong(192).putLong(192).putLong(8);
    b.putInt(7).putInt(4).putLong(1000).putLong(1000).putLong(0).putLong(1).putLong(8).putLong(8);
    b.put(1000, (byte) 42);
    byte[] entries = {'A', 'P', 'S', '2', 4, (byte) 0xa8, 6,
        2, 11, 8, (byte) 0x83, 8, 16, 126, 2, 15, 8, (byte) 0x83, 8, 125};
    b.position(256);
    for (long n : new long[]{4, 512, 5, 608, 6, 576, 10, 1, 11, 24, 36, 624, 35, 16,
        0x60000011, 656, 0x60000012, entries.length, 0, 0}) b.putLong(n);
    b.position(512).putInt(1).putInt(1);
    b.position(624).putLong(768).putLong(11);
    b.position(656).put(entries);
    b.position(768).putLong(7).putLong(9).putLong(42).putLong(13);
    return b.array();
  }

  private static void privatePages() throws Exception {
    ArmMemory mem = new ArmMemory();
    int page = ArmMemory.PAGE;
    long start = mem.allocate(4 * page);
    long shared = mem.allocateShared(new byte[page]);
    int index = (int) (start / page);
    mem.write(start + 12, 4, 1);
    mem.write(start + 2 * page - 2, 4, 0x12345678);
    mem.write(start + 3 * page + 4096, 4, 3);
    int before = mem.used();
    mem.idle.enter();
    mem.idle.enter();
    int depth = mem.idle.pause();
    eq(2, depth);
    mem.idle.resume(depth);
    mem.idle.leave();
    try {
      var trim = new java.util.concurrent.FutureTask<Integer>(() -> mem.idle.compress(0));
      new Thread(trim, "apksim-test-trim").start();
      eq(0, trim.get(5, java.util.concurrent.TimeUnit.SECONDS));
      mem.write(start + 12, 4, 2);
    } finally { mem.idle.leave(); }
    // A guest can edit or free a page between the snapshot and its replacement.
    ArmMemory.Page first = mem.candidates()[0];
    byte[] copy = new byte[page];
    if (!mem.pack(first, copy, null)) throw new AssertionError();
    mem.write(start + 12, 4, 4);
    if (mem.pack(first, copy, new byte[1])) throw new AssertionError("stale page replaced a write");
    if (mem.idle.compress(0) < 3 * page || mem.rd[index] != ArmMemory.NONE || mem.wr[index] != ArmMemory.NONE)
      throw new AssertionError("did not release dormant pages");
    eq(before, mem.used());
    eq(4, mem.read(start + 12, 4));
    eq(0x12345678, mem.read(start + 2 * page - 2, 4));
    mem.discard(start + 3 * page, start + 3 * page + 4096, true);
    eq(3, mem.read(start + 3 * page + 4096, 4));
    mem.write(start + 12, 4, 2);
    mem.idle.compress(0);
    mem.discard(start, start + page, true);
    eq(0, mem.read(start + 12, 4));
    mem.free(start);
    eq(start, mem.allocate(4 * page));
    if (mem.pack(first, copy, new byte[1])) throw new AssertionError("stale page replaced a mapping");
    eq(0, mem.read(start + 2 * page - 2, 4));
    mem.free(start);
    mem.free(shared);
    eq(0, mem.used());
  }

  private static void compressed() throws IOException {
    int page = ArmMemory.PAGE, length = 4 * page + 7;
    Path apk = Files.createTempFile("arm64 compressed ", ".apk");
    ArmMemory mem = new ArmMemory();
    long start;
    try {
      byte[] bytes = Arrays.copyOf(packed(), page + length);
      ByteBuffer b = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
      // Replace PT_TLS with a large, executable PT_LOAD ending in a partial page.
      b.position(64 + 2 * 56).putInt(1).putInt(5).putLong(page).putLong(page).putLong(0)
          .putLong(length).putLong(length + 1).putLong(4096);
      b.putInt(page * 2, 0x12345678);
      bytes[bytes.length - 1] = 42;
      try (ZipOutputStream out = new ZipOutputStream(Files.newOutputStream(apk))) {
        out.putNextEntry(new ZipEntry("lib/arm64-v8a/libcompressed.so"));
        out.write(bytes);
      }
      start = new ArmElf(mem, apk, name -> 0, fn -> {}).load("compressed") + page;
    } finally {
      Files.delete(apk);
    }
    int index = (int) (start / page) + 1;
    if (mem.rd[index] != ArmMemory.NONE) throw new AssertionError("compressed code read eagerly");
    eq(0x12345678, mem.fetch(start + page));
    eq(42, mem.read(start + length - 1, 2));
    if (mem.rd[index] == ArmMemory.NONE) throw new AssertionError("code page missing");
    mem.trim();
    if (mem.rd[index] != ArmMemory.NONE) throw new AssertionError("compressed code retained");
    eq(0x12345678, mem.fetch(start + page));
    fault(() -> mem.write(start + page, 4, 0));
  }

  private static void relocations() throws IOException {
    Path apk = Files.createTempFile("arm64 test ", ".apk");
    try {
      try (ZipOutputStream out = new ZipOutputStream(Files.newOutputStream(apk))) {
        for (String name : List.of("valid", "bad", "wrong", "rejected")) {
          byte[] bytes = packed();
          if (name.equals("rejected")) {
            ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).position(400).putLong(12).putLong(512);
            bytes[1000] = 99;
          }
          out.putNextEntry(new ZipEntry("lib/arm64-v8a/lib" + name + ".so"));
          if (name.equals("bad")) bytes[663] = 0; // zero-length APS2 group
          if (name.equals("wrong")) bytes[18] = 62; // x86-64
          out.write(bytes);
        }
      }
      ArmMemory mem = new ArmMemory();
      long tls = mem.allocate(65536);
      ArmElf[] owner = new ArmElf[1];
      ArmElf elf = owner[0] = new ArmElf(mem, apk, name -> 0, fn -> {
        owner[0].initTls(tls);
        eq(99, mem.read(tls + 512, 8));
        throw new UnsatisfiedLinkError("reject constructor");
      });
      reject(elf, "bad");
      reject(elf, "wrong");
      reject(elf, "rejected");
      eq(99, mem.read(tls + 512, 8));
      eq(65536, mem.used());
      long h = elf.load("valid");
      eq(ArmMemory.IMAGE_START, h);
      eq(h + 7, mem.read(h + 768, 8));
      eq(h + 9, mem.read(h + 776, 8));
      eq(42, mem.read(h + 784, 8));
      eq(h + 13, mem.read(h + 792, 8));
      eq(h + 16, mem.read(h + 816, 8));
      eq(h + 14, mem.read(h + 824, 8));
      eq(h + 11, mem.read(h + 832, 8));
      eq(h + 11, mem.read(h + 840, 8));
      elf.initTls(tls);
      eq(42, mem.read(tls + 512, 8));
      mem.write(tls + 512, 8, 13);
      elf.initTls(tls);
      eq(13, mem.read(tls + 512, 8));
      long other = mem.allocate(65536);
      elf.initTls(other);
      eq(42, mem.read(other + 512, 8));
    } finally {
      Files.deleteIfExists(apk);
    }
  }

  // Map each library independently. Import placeholders and captured constructor
  // addresses exercise the linker only. No CPU execution of these inputs.
  private static void scan(Path apk) throws IOException {
    int count = 0;
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      for (String file : zip.stream().map(ZipEntry::getName).filter(n -> n.matches("lib/arm64-v8a/[^/]+\\.so")).toList()) {
        ArmMemory mem = new ArmMemory();
        ArmElf elf = new ArmElf(mem, apk, name -> 0x70000000L, mem::fetch);
        long handle = elf.load(file.substring(file.lastIndexOf('/') + 1));
        long entry = elf.symbol(handle, "JNI_OnLoad");
        if (entry != 0) mem.fetch(entry);
        count++;
      }
    }
    if (count == 0) throw new AssertionError("no ARM64 libraries in " + apk);
    System.out.println("ARM64 ELF mapping only: " + apk.getFileName() + " " + count + " libraries");
  }

  private static void libraryNames() throws Exception {
    Path apk = Path.of("testapks/arm64-fixture/arm64-fixture.apk");
    Vm vm = new Vm(List.of(), "fixture");
    try (var workers = vm.threads) {
      vm.resources.configure(apk, "en-US");
      vm.natives.enable(apk, GuestNatives.Mode.INTERPRET);
      ArmRuntime rt = vm.natives.armRuntime();
      long offset = rt.elf.load("offset"), info = rt.mem.allocate(32);
      eq(1, rt.function(rt.resolve("dladdr"), rt.elf.symbol(offset, "adjust"), info));
      String name = rt.mem.string(rt.mem.read(info, 8));
      if (!name.equals(vm.storage.library("liboffset.so").path()) || !rt.elf.maps(vm.storage).contains(" " + name + "\n"))
        throw new AssertionError("inconsistent dladdr path " + name);
    }
  }

  public static void main(String[] args) throws Exception {
    libraryNames();
    memory();
    mappings();
    growingViews();
    bss();
    trim();
    constructor();
    compressed();
    privatePages();
    relocations();
    Path gaps = Path.of("testapks/gaps-fixture/gaps-fixture.apk");
    ArmMemory mem = new ArmMemory();
    reject(new ArmElf(mem, gaps, name -> 0, fn -> {}), "gapsfixture");
    eq(0, mem.used());
    scan(gaps);
    for (String apk : args) scan(Path.of(apk));
    System.out.println("ARM64 ELF checks passed");
  }
}
