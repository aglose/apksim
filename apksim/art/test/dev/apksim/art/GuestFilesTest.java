package dev.apksim.art;

import java.io.FileNotFoundException;
import java.io.IOException;
import java.nio.file.Path;
import java.util.List;
import java.util.Objects;

public final class GuestFilesTest {
  private static final String FILE = "Ljava/io/File;", IN = "Ljava/io/FileInputStream;", OUT = "Ljava/io/FileOutputStream;";
  private static final String RAF = "Ljava/io/RandomAccessFile;";

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static Vm.Obj create(Vm vm, String owner, String desc, Object... args) {
    Vm.Obj obj = vm.allocate(owner);
    vm.call(obj, "<init>", desc, args);
    return obj;
  }

  private static void fails(Class<?> exception, Runnable action) {
    try {
      action.run();
      throw new AssertionError("expected " + exception);
    } catch (Vm.Thrown t) {
      if (!exception.isInstance(t.value)) throw t;
    }
  }

  private static void kotlin(Path path) throws Exception {
    Apk apk = Apk.read(path);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    Object f = create(vm, FILE, "(Ljava/io/File;Ljava/lang/String;)V", vm.storage.directory(vm.storage.tempDir()), "data");
    String kt = "Lkotlin/io/FilesKt;", message = "a\n雪🌱";
    vm.callStatic(kt, "writeText$default", "(Ljava/io/File;Ljava/lang/String;Ljava/nio/charset/Charset;ILjava/lang/Object;)V",
        f, message, null, 2, null);
    expect(message, vm.callStatic(kt, "readText$default",
        "(Ljava/io/File;Ljava/nio/charset/Charset;ILjava/lang/Object;)Ljava/lang/String;", f, null, 1, null));
  }

  /** Both compression methods, including reads across the last page of a large APK entry. */
  private static void library() throws Exception {
    Path from = Path.of("testapks/arm64-fixture/arm64-fixture.apk"), apk = java.nio.file.Files.createTempFile("library", ".apk");
    try {
      byte[] big = new byte[(1 << 20) + 5];
      big[1 << 20] = 7;
      try (var in = new java.util.zip.ZipFile(from.toFile()); var out = new java.util.zip.ZipOutputStream(java.nio.file.Files.newOutputStream(apk))) {
        for (var e : java.util.Collections.list(in.entries())) {
          if (!e.getName().equals("AndroidManifest.xml") && !e.getName().equals("resources.arsc")) continue;
          out.putNextEntry(new java.util.zip.ZipEntry(e.getName()));
          in.getInputStream(e).transferTo(out);
        }
        out.putNextEntry(new java.util.zip.ZipEntry("lib/arm64-v8a/libbig.so"));
        out.write(big);
        var stored = new java.util.zip.ZipEntry("lib/arm64-v8a/libstored.so");
        var crc = new java.util.zip.CRC32();
        crc.update(big);
        stored.setMethod(java.util.zip.ZipEntry.STORED);
        stored.setSize(big.length);
        stored.setCrc(crc.getValue());
        out.putNextEntry(stored);
        out.write(big);
        for (String other : List.of("lib/arm64-v8a/sub/libnested.so", "lib/x86_64/libother.so", "lib/arm64-v8a/data.txt")) {
          out.putNextEntry(new java.util.zip.ZipEntry(other));
          out.write(42);
        }
      }
      Vm vm = new Vm(List.of(), "guest");
      vm.resources.configure(apk, "en-US");
      NativeWay.enable(vm, from);
      String source = vm.framework.context.sourceDir(), dir = source.substring(0, source.lastIndexOf('/')) + "/lib/arm64";
      long free = vm.storage.freeBlocks();
      expect(List.of("libbig.so", "libstored.so"), List.of(vm.storage.children(dir)));
      for (String name : vm.storage.children(dir)) {
        String path = dir + "/" + name;
        Object file = create(vm, FILE, "(Ljava/lang/String;)V", path);
        expect((long) big.length, vm.call(file, "length", "()J"));
        expect(0, vm.call(file, "canWrite", "()Z"));
        fails(FileNotFoundException.class, () -> create(vm, OUT, "(Ljava/io/File;)V", file));
        Object input = create(vm, RAF, "(Ljava/io/File;Ljava/lang/String;)V", file, "r");
        vm.call(input, "seek", "(J)V", 1L << 20);
        byte[] tail = new byte[10];
        // First read materializes the mapping, including a temporary file for a large compressed library.
        Thread.currentThread().interrupt();
        try {
          expect(5, vm.call(input, "read", "([BII)I", tail, 2, 8));
          expect(true, Thread.currentThread().isInterrupted());
        } finally {
          Thread.interrupted();
        }
        expect(7, (int) tail[2]);
        expect(-1, vm.call(input, "read", "()I"));
        vm.call(input, "close", "()V");
        expect(true, java.util.Arrays.equals(big, vm.storage.read(path)));
      }
      expect(free, vm.storage.freeBlocks());
    } finally { java.nio.file.Files.delete(apk); }
  }

  /** An installed APK over 2 GiB: its directory, a library and an asset all lie past an int's range. The hole before them takes no disk. */
  private static void largeApk() throws Exception {
    Path from = Path.of("testapks/arm64-fixture/arm64-fixture.apk"), apk = java.nio.file.Files.createTempFile("large", ".apk");
    java.nio.file.Files.delete(apk); // only a new file can be a sparse one on Windows
    byte[] content = "past two GiB".getBytes(java.nio.charset.StandardCharsets.US_ASCII);
    try {
      var packed = new java.io.ByteArrayOutputStream();
      byte[] library;
      try (var in = new java.util.zip.ZipFile(from.toFile()); var out = new java.util.zip.ZipOutputStream(packed)) {
        library = in.getInputStream(in.getEntry("lib/arm64-v8a/liboffset.so")).readAllBytes();
        for (String name : List.of("AndroidManifest.xml", "resources.arsc", "lib/arm64-v8a/liboffset.so", "assets/data.bin")) {
          byte[] bytes = name.startsWith("assets/") ? content : in.getInputStream(in.getEntry(name)).readAllBytes();
          var entry = new java.util.zip.ZipEntry(name);
          var crc = new java.util.zip.CRC32();
          crc.update(bytes);
          entry.setMethod(java.util.zip.ZipEntry.STORED);
          entry.setSize(bytes.length);
          entry.setCrc(crc.getValue());
          out.putNextEntry(entry);
          out.write(bytes);
        }
      }
      long hole = (1L << 31) + 4096;
      var zip = java.nio.ByteBuffer.wrap(packed.toByteArray()).order(java.nio.ByteOrder.LITTLE_ENDIAN);
      int end = zip.limit() - 22, directory = zip.getInt(end + 16);
      for (int at = directory; at < end; at += 46 + zip.getShort(at + 28) + zip.getShort(at + 30) + zip.getShort(at + 32))
        zip.putInt(at + 42, (int) (hole + zip.getInt(at + 42)));
      zip.putInt(end + 16, (int) (hole + directory));
      try (var out = java.nio.channels.FileChannel.open(apk, java.nio.file.StandardOpenOption.CREATE_NEW,
          java.nio.file.StandardOpenOption.SPARSE, java.nio.file.StandardOpenOption.WRITE)) {
        out.write(zip, hole);
      }
      long size = hole + zip.limit(), last = size - 22; // where the end of the ZIP directory starts
      byte[] tail = java.util.Arrays.copyOfRange(zip.array(), end, zip.limit());

      Vm vm = new Vm(List.of(), "guest");
      vm.resources.configure(apk, "en-US");
      NativeWay.enable(vm, from);
      String source = vm.framework.context.sourceDir(), dir = source.substring(0, source.lastIndexOf('/')) + "/lib/arm64";
      long free = vm.storage.freeBlocks();
      Object file = create(vm, FILE, "(Ljava/lang/String;)V", source);
      expect(size, vm.call(file, "length", "()J"));
      expect(List.of("liboffset.so"), List.of(vm.storage.children(dir)));
      expect(true, java.util.Arrays.equals(library, vm.storage.read(dir + "/liboffset.so")));
      expect(free, vm.storage.freeBlocks());

      Object random = create(vm, RAF, "(Ljava/io/File;Ljava/lang/String;)V", file, "r");
      expect(size, vm.call(random, "length", "()J"));
      vm.call(random, "seek", "(J)V", last);
      byte[] got = new byte[tail.length];
      vm.call(random, "readFully", "([B)V", got);
      expect(true, java.util.Arrays.equals(tail, got));
      expect(size, vm.call(random, "getFilePointer", "()J"));
      expect(-1, vm.call(random, "read", "()I"));
      vm.call(random, "seek", "(J)V", Long.MAX_VALUE);
      expect(-1, vm.call(random, "read", "()I"));
      vm.call(random, "close", "()V");

      Object stream = create(vm, IN, "(Ljava/io/File;)V", file);
      expect(Integer.MAX_VALUE, vm.call(stream, "available", "()I"));
      expect(last, vm.call(stream, "skip", "(J)J", last));
      expect(tail.length, vm.call(stream, "available", "()I"));
      expect(0x50, vm.call(stream, "read", "()I"));
      var channel = (java.nio.channels.FileChannel) vm.call(stream, "getChannel", "()Ljava/nio/channels/FileChannel;");
      expect(size, channel.size());
      expect(last + 1, channel.position());
      var mapped = channel.map(java.nio.channels.FileChannel.MapMode.READ_ONLY, last, tail.length);
      expect(java.nio.ByteBuffer.wrap(tail), mapped);
      try { // refused before any of the file is copied, or the end of the file would be the complaint
        channel.map(java.nio.channels.FileChannel.MapMode.READ_ONLY, last, 1L << 31);
        throw new AssertionError("mapped over 2 GiB");
      } catch (IllegalArgumentException expected) {}

      String fd = "Ljava/io/FileDescriptor;";
      Object handle = vm.call(stream, "getFD", "()" + fd);
      expect(last, vm.callStatic(GuestOs.OS, "lseek", "(" + fd + "JI)J", handle, last, 0));
      java.util.Arrays.fill(got, (byte) 0);
      expect(tail.length, vm.callStatic(GuestOs.OS, "pread", "(" + fd + "[BIIJ)I", handle, got, 0, got.length, last));
      expect(true, java.util.Arrays.equals(tail, got));
      vm.call(stream, "close", "()V");
      // As another process gets a descriptor over Binder, at the sender's place in the file.
      Object copy = Descriptors.reopen(vm, file, Descriptors.parse("r"), last);
      expect(0x50, vm.call(Descriptors.stream(vm, copy, false), "read", "()I"));

      Object context = vm.allocate("Landroid/content/Context;"), manager = vm.call(context, "getAssets", "()Landroid/content/res/AssetManager;");
      Object asset = vm.call(manager, "openFd", "(Ljava/lang/String;)Landroid/content/res/AssetFileDescriptor;", "data.bin");
      expect(true, (long) vm.call(asset, "getStartOffset", "()J") > hole);
      Object data = vm.call(asset, "createInputStream", "()" + IN);
      byte[] read = new byte[content.length];
      expect(read.length, vm.call(data, "read", "([B)I", read));
      expect(true, java.util.Arrays.equals(content, read));
      vm.call(data, "close", "()V");

      ArmRuntime rt = vm.natives.armRuntime();
      ArmRuntime.State state = rt.new State();
      rt.attach(state);
      ArmCpu cpu = new ArmCpu(rt.mem);
      cpu.tls = state.tls;
      long out = rt.mem.allocate(128), number = (int) vm.call(copy, "getFd", "()I");
      expect(last + 1, call(rt, state, cpu, "lseek", number, 0, 1));
      expect(0L, call(rt, state, cpu, "fstat", number, out));
      expect(size, rt.mem.read(out + 48, 8));
      expect(last, call(rt, state, cpu, "lseek", number, -tail.length, 2));
      expect(4L, call(rt, state, cpu, "read", number, out, 4));
      expect(0x06054b50L, rt.mem.read(out, 4));
      expect(4L, call(rt, state, cpu, "pread", number, out, 4, hole));
      expect(0x04034b50L, rt.mem.read(out, 4));
      long view = call(rt, state, cpu, "mmap", 0, 4096, 1, 2, number, hole);
      expect(0x04034b50L, rt.mem.read(view, 4));
      vm.call(copy, "close", "()V");
    } finally { java.nio.file.Files.deleteIfExists(apk); }
  }

  private static long call(ArmRuntime rt, ArmRuntime.State state, ArmCpu cpu, String name, long... args) {
    System.arraycopy(args, 0, cpu.x, 0, args.length);
    return rt.libc.call(name, cpu, state);
  }

  private static void silence() throws Exception {
    Apk apk = Apk.read(Path.of("testapks/replaced-class-fixture/replaced-class-fixture.apk"));
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    Object activity = vm.construct("Ldev/apksim/replacedfixture/VideoActivity;");
    Object wav = vm.call(activity, "silence", "()Ljava/io/File;");
    expect("silence.wav", vm.call(wav, "getName", "()Ljava/lang/String;"));
    expect(48044L, vm.call(wav, "length", "()J"));
    Object input = create(vm, RAF, "(Ljava/io/File;Ljava/lang/String;)V", wav, "r");
    expect(0x52494646, vm.call(input, "readInt", "()I")); // RIFF
    vm.call(input, "close", "()V");
  }

  private static void isolation() {
    Vm vm = new Vm(List.of(), "guest");
    Object app = vm.construct("Landroid/app/Application;");
    Object dir = vm.call(app, "getFilesDir", "()Ljava/io/File;");
    expect("/data/user/0/guest/files", vm.call(dir, "getPath", "()Ljava/lang/String;"));
    Object file = create(vm, FILE, "(Ljava/io/File;Ljava/lang/String;)V", dir, "data");
    Object alias = create(vm, FILE, "(Ljava/lang/String;)V", "/data/data/guest/files/./data");
    Object out = vm.call(app, "openFileOutput", "(Ljava/lang/String;I)Ljava/io/FileOutputStream;", "data", 0);
    vm.call(out, "write", "([B)V", new byte[]{1, 2});
    vm.call(out, "close", "()V");
    fails(IOException.class, () -> vm.call(out, "write", "(I)V", 3));
    Object more = vm.call(app, "openFileOutput", "(Ljava/lang/String;I)Ljava/io/FileOutputStream;", "data", 0x8000);
    vm.call(more, "write", "(I)V", 255);
    vm.call(more, "close", "()V");
    expect(3L, vm.call(alias, "length", "()J"));
    Object in = create(vm, IN, "(Ljava/io/File;)V", file);
    Object moved = vm.storage.file("/data/user/0/guest/files/moved");
    expect(1, vm.call(file, "renameTo", "(Ljava/io/File;)Z", moved));
    expect(0, vm.call(alias, "exists", "()Z"));
    expect(List.of("moved"), List.of((String[]) vm.call(app, "fileList", "()[Ljava/lang/String;")));
    expect(1, vm.call(moved, "delete", "()Z"));
    // The handle still refers to the same contents after rename and unlink.
    for (int expected : new int[]{1, 2, 255, -1}) expect(expected, vm.call(in, "read", "()I"));
    vm.call(in, "close", "()V");
    fails(IllegalArgumentException.class, () -> vm.call(app, "openFileInput", "(Ljava/lang/String;)Ljava/io/FileInputStream;", "../cache/other"));
    fails(FileNotFoundException.class, () -> create(vm, RAF, "(Ljava/lang/String;Ljava/lang/String;)V", "/proc/1/stat", "r"));
    fails(FileNotFoundException.class, () -> create(vm, RAF, "(Ljava/lang/String;Ljava/lang/String;)V", "/proc/self/nothing", "r"));
    fails(FileNotFoundException.class, () -> create(vm, IN, "(Ljava/lang/String;)V", Path.of("README.md").toAbsolutePath().toString()));
    fails(FileNotFoundException.class, () -> create(vm, OUT, "(Ljava/lang/String;)V", "/data/data/guest/../other/f"));
    Object shared = vm.storage.file("/sdcard/one");
    expect(1, vm.call(shared, "createNewFile", "()Z"));
    expect(1, vm.call(vm.storage.file("/storage/emulated/0/one"), "exists", "()Z"));
    Vm other = new Vm(List.of(), "guest");
    expect(0, other.call(other.storage.file("/sdcard/one"), "exists", "()Z"));
  }

  private static void temporaryDirectory() {
    Vm vm = new Vm(List.of(), "guest");
    String system = "Ljava/lang/System;", os = "Landroid/system/Os;", getenv = "(Ljava/lang/String;)Ljava/lang/String;";
    String cache = "/data/user/0/guest/cache";
    expect(cache, vm.callStatic(system, "getenv", getenv, "TMPDIR"));
    expect(1, vm.call(vm.storage.file(cache), "isDirectory", "()Z"));
    expect(cache, vm.callStatic(system, "getProperty", getenv, "java.io.tmpdir"));
    expect(1, vm.call(vm.storage.file(cache + "/temporary"), "mkdir", "()Z"));
    expect(0, vm.call(vm.storage.file("/tmp"), "mkdir", "()Z"));

    vm.callStatic(os, "setenv", "(Ljava/lang/String;Ljava/lang/String;Z)V", "TMPDIR", "/sdcard", 1);
    expect("/sdcard", vm.callStatic(system, "getenv", getenv, "TMPDIR"));
    expect(cache, vm.callStatic(system, "getProperty", getenv, "java.io.tmpdir"));
    vm.callStatic(os, "unsetenv", "(Ljava/lang/String;)V", "TMPDIR");
    expect(null, vm.callStatic(system, "getenv", getenv, "TMPDIR"));
    Vm other = new Vm(List.of(), "second");
    expect("/data/user/0/second/cache", other.callStatic(os, "getenv", getenv, "TMPDIR"));
    expect(0, other.call(other.storage.file(cache), "exists", "()Z"));
  }

  private static void attributeQuota() throws IOException {
    Vm vm = new Vm(List.of(), "guest");
    String path = vm.storage.tempDir() + "/attr";
    try (var file = vm.storage.create(path)) { file.write(1); }
    var view = java.nio.file.Files.getFileAttributeView(vm.nio.path(path), java.nio.file.attribute.UserDefinedFileAttributeView.class);
    var tooBig = java.nio.ByteBuffer.allocate(65537);
    try { view.write("large", tooBig); throw new AssertionError("oversized user attribute"); }
    catch (IOException expected) { expect(0, tooBig.position()); }
    byte[] value = new byte[65536];
    for (int i = 0; i < 255; i++) expect(true, vm.storage.setAttr(path, "key" + i, value));
    expect(-28, GuestOs.attribute(vm.storage, "setxattr", path, true, null, "user.more", value, 0, null));
    expect(true, vm.storage.setAttr(path, "key0", null));
    expect(65536, view.write("more", java.nio.ByteBuffer.wrap(value)));
    vm.storage.remove(path);
    expect(true, vm.storage.setAttr(vm.storage.tempDir(), "more", value));
  }

  private static void deepDirectories() throws IOException {
    GuestFiles files = new Vm(List.of(), "guest").storage;
    String dir = files.tempDir(), name = "x".repeat(200);
    for (int i = 0; i < 22; i++) {
      dir += "/" + name;
      expect(true, files.mkdirAt(dir));
    }
    expect(36, files.resolvePath(dir, true).errno()); // too long for a single syscall
    expect(36, files.resolveAt(dir + "/" + "y".repeat(256), true).errno());
    var bytes = new java.io.ByteArrayOutputStream();
    files.save(new java.io.DataOutputStream(bytes));
    GuestFiles restored = new Vm(List.of(), "guest").storage;
    restored.restore(new java.io.DataInputStream(new java.io.ByteArrayInputStream(bytes.toByteArray())));
    expect(0, restored.walkChildren(dir).length);
    expect(true, restored.removeAt(dir));
    expect(2, restored.resolveAt(dir, false).errno());
  }

  private static int enqueue(Vm vm, String path) {
    String op = "Landroid/os/storage/operations/";
    var source = Beans.make(vm, op + "sources/AppDataFileSource;", "file", vm.storage.file(path));
    var request = Beans.make(vm, op + "FileOperationRequest;", "source", source, "target", vm.allocate(op + "targets/PccTarget;"));
    var result = (Vm.Obj) vm.call(vm.allocate(FileOperations.MANAGER), "enqueueOperation",
        "(" + op + "FileOperationRequest;)" + op + "FileOperationEnqueueResult;", request);
    return (int) Beans.value(result, "errorCode", "I");
  }

  private static void fileOperations() {
    Vm vm = new Vm(List.of(), "guest");
    expect(3, enqueue(vm, "/data/user/0/GUEST/files/a"));
    expect(3, enqueue(vm, "/data/user/0/guest/../other/a"));
    expect(3, enqueue(vm, "/data/user/0/guest\\files/a"));
    expect(-1, enqueue(vm, "/data/user/0/guest/files/a:b"));
  }

  /** An interrupt belongs to one caller. The spilled file must outlive it, even after unlink. */
  private static void interruptedSpill() throws IOException {
    Vm vm = new Vm(List.of(), "guest");
    String path = vm.storage.tempDir() + "/large";
    int at = 1 << 20;
    try (var threads = vm.threads;
         var first = vm.storage.cursor(path, true, false, true);
         var second = vm.storage.cursor(path, false, false, false)) {
      first.write(at, new byte[]{42}, 0, 1);
      expect(1, vm.call(vm.storage.file(path), "delete", "()Z"));
      byte[] value = new byte[1];
      Thread.currentThread().interrupt();
      try {
        expect(1, first.read(at, value, 0, 1));
        expect(42, (int) value[0]);
        first.write(at, new byte[]{73}, 0, 1);
        expect(true, Thread.currentThread().isInterrupted());
      } finally {
        Thread.interrupted();
      }
      expect(1, second.read(at, value, 0, 1));
      expect(73, (int) value[0]);
    }
  }

  private static void quota() {
    Vm vm = new Vm(List.of(), "guest");
    String desc = "(Ljava/lang/String;Ljava/lang/String;)V";
    Object a = create(vm, RAF, desc, "/sdcard/a", "rw");
    Object b = create(vm, RAF, desc, "/sdcard/b", "rw");
    Object stats = vm.construct(DeviceStorage.STATS, "(Ljava/lang/String;)V", "/sdcard");
    Object dir = vm.storage.file("/sdcard");
    long initial = (long) vm.call(dir, "getUsableSpace", "()J");
    expect((long) GuestFiles.LIMIT, initial);
    expect(vm.call(dir, "getTotalSpace", "()J"), vm.call(stats, "getTotalBytes", "()J"));
    vm.call(a, "setLength", "(J)V", (long) GuestFiles.LIMIT);
    expect(0L, vm.call(dir, "getUsableSpace", "()J"));
    fails(IllegalArgumentException.class, () -> vm.call(stats, "restat", "(Ljava/lang/String;)V", "/sdcard/missing"));
    expect(initial, vm.call(stats, "getAvailableBytes", "()J"));
    vm.call(stats, "restat", "(Ljava/lang/String;)V", "/sdcard/a");
    expect(0L, vm.call(stats, "getFreeBlocksLong", "()J"));
    expect(1, vm.call(vm.storage.file("/sdcard/a"), "delete", "()Z"));
    fails(IOException.class, () -> vm.call(b, "write", "(I)V", 42));
    expect(0L, vm.call(b, "length", "()J"));
    vm.call(a, "close", "()V");
    expect(initial, vm.call(dir, "getUsableSpace", "()J"));
    vm.call(b, "seek", "(J)V", 1L);
    vm.call(b, "write", "(I)V", 42);
    vm.call(b, "seek", "(J)V", 0L);
    expect(0, vm.call(b, "read", "()I"));
    expect(42, vm.call(b, "read", "()I"));
    vm.call(b, "close", "()V");
  }

  /** The number behind a FileDescriptor, which native libraries look up as a hidden field. */
  private static void descriptors() {
    Vm vm = new Vm(List.of(), "guest");
    String owner = "Ljava/io/FileDescriptor;", pfd = "Landroid/os/ParcelFileDescriptor;";
    GuestMember m = ArmMembers.find(vm, owner, "descriptor", "I", true, false);
    if (m == null) throw new AssertionError("no field");
    Object file = vm.storage.file("/sdcard/numbered");
    vm.call(file, "createNewFile", "()Z");
    Object open = vm.callStatic(pfd, "open", "(Ljava/io/File;I)" + pfd, file, 0x10000000);
    Object fd = vm.call(open, "getFileDescriptor", "()" + owner);
    var field = dev.apksim.dex.DexFile.fieldRef(owner, "I", "descriptor");
    expect(vm.call(open, "getFd", "()I"), vm.get(field, fd));
    Vm.Obj detached = create(vm, owner, "()V");
    expect(-1, vm.get(field, detached));
    vm.put(field, detached, vm.get(field, fd));
    expect(1, vm.call(detached, "valid", "()Z"));
    expect(vm.get(field, fd), vm.get(field, detached));
    // A number written to a fresh descriptor has no backing file. It cannot rebind another open handle.
    expect(null, GuestOs.openOf(detached));
    fails(IllegalStateException.class, () -> vm.put(field, fd, -1));
    vm.put(field, detached, -1);
    expect(0, vm.call(detached, "valid", "()Z"));
    vm.call(open, "close", "()V");
  }

  public static void main(String[] args) throws Exception {
    isolation();
    temporaryDirectory();
    deepDirectories();
    attributeQuota();
    fileOperations();
    quota();
    interruptedSpill();
    if (args.length == 1) kotlin(Path.of(args[0]));
    silence();
    library();
    largeApk();
    descriptors();
    System.out.println("Guest file checks passed");
  }
}
