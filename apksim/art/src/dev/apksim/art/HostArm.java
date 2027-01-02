package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.invoke.MethodHandles;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CancellationException;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * An app's ARM64 libraries run by the Mac's own processor (on Apple Silicon): the default engine's ELF
 * loader and C library, under this engine's JNI. ArmRuntime is the same for both ways: a call from native code arrives as
 * a trap with the caller's registers, whether an interpreted branch or a stub of artbridge.c brought it. What differs is
 * here, in ArmMemory (addresses are the process's) and in HostImports (which functions are the native C library's).
 *
 * An app has one way for all its libraries, chosen before any of their code has run.
 */
final class HostArm implements ArmHost.Calls {
  private static final String PREFIX = "lib/arm64-v8a/";
  private static final int REGISTERS = 128, SPILL = 256 * 8;
  private static final String FULL = "earlier apps of this process have used up its thread keys";
  private static volatile boolean full;
  final ArmHost bridge;
  private final Path folder;
  private final long error; // where the loader says why it failed
  private volatile ArmRuntime rt;

  private HostArm(Path library, Path folder, boolean moveSharedData) throws Exception {
    this.folder = folder;
    byte[] code;
    try (InputStream in = HostArm.class.getResourceAsStream("HostBridge.class")) {
      if (in == null) throw new IOException("no HostBridge.class");
      code = in.readAllBytes();
    }
    bridge = (ArmHost) new Loader().define(code).getConstructor().newInstance();
    bridge.start(library.toString(), folder.toString(), moveSharedData, this);
    error = bridge.malloc(2000, 16);
  }

  private static final class Loader extends ClassLoader {
    Loader() { super(HostArm.class.getClassLoader()); }
    Class<?> define(byte[] code) { return defineClass(null, code, 0, code.length); }
  }

  /** An Apple silicon Mac, whose processor runs Android's ARM64 code. */
  static boolean possible() {
    return System.getProperty("os.name").equals("Mac OS X") && System.getProperty("os.arch").equals("aarch64");
  }

  /** The library beside this engine's jar, never one from the working folder, a search path or the APK. */
  static Path library() {
    if (!possible()) return null;
    try {
      var source = HostArm.class.getProtectionDomain().getCodeSource();
      if (source == null) return null;
      Path jar = Path.of(source.getLocation().toURI()), found = jar.resolveSibling("runtime").resolve("libartelf.dylib");
      return Files.isRegularFile(jar) && Files.isRegularFile(found) ? found : null;
    } catch (java.net.URISyntaxException | RuntimeException e) { return null; }
  }

  /** Ready to run the APK's libraries, or null if they have to be interpreted, which this says. */
  static HostArm prepare(GuestNatives natives, Path apk, boolean moveSharedData) {
    Path library = library();
    if (library == null) return interpret("this installation has no runtime/libartelf.dylib (scripts/build-native.sh)");
    if (full) return interpret(FULL);
    Path folder = null;
    boolean ready = false;
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      folder = Files.createTempDirectory("apksim-art-elf-").toRealPath();
      folder.toFile().deleteOnExit();
      List<Path> files = new ArrayList<>();
      long total = 0;
      for (var entries = zip.entries(); entries.hasMoreElements();) {
        ZipEntry e = entries.nextElement();
        if (!e.getName().startsWith(PREFIX)) continue;
        String name = e.getName().substring(PREFIX.length());
        if (!name.matches("lib[a-zA-Z0-9._+-]+\\.so") || natives.skipped(name)) continue;
        if (e.getSize() < 1 || e.getSize() > 512L << 20 || (total += e.getSize()) > 1L << 30)
          return interpret(PREFIX + name + " is empty or too large");
        Path file = folder.resolve(name);
        file.toFile().deleteOnExit();
        try (InputStream in = zip.getInputStream(e); OutputStream out = Files.newOutputStream(file)) { in.transferTo(out); }
        files.add(file);
      }
      // A copy for each VM: the library keeps its state in variables.
      Path copy = folder.resolve("libartelf.dylib");
      copy.toFile().deleteOnExit();
      Files.copy(library, copy);
      HostArm made = new HostArm(copy, folder, moveSharedData);
      for (Path file : files) {
        String split = natives.splitLibrary(file.getFileName().toString());
        if (split != null) made.bridge.splitLibrary(split);
        String why = made.bridge.refuses(file.toString());
        if (why != null) return interpret(PREFIX + file.getFileName() + " " + why);
      }
      System.err.println("[apksim] art: running ARM64 Android libraries natively, with this account's access to the host"
          + (Boolean.getBoolean("apksim.sandbox") ? ", inside the sandbox" : ""));
      ready = true;
      return made;
    } catch (IllegalStateException e) { // start0: what a closed VM's libraries hold does not come back
      full = true;
      return interpret(FULL);
    } catch (Exception | LinkageError e) {
      return interpret("the native loader does not start: " + e);
    } finally {
      if (!ready && folder != null) try (var files = Files.list(folder)) {
        for (Path file : files.toList()) Files.deleteIfExists(file);
        Files.deleteIfExists(folder);
      } catch (IOException ignored) {} // deleteOnExit has them too
    }
  }

  private static HostArm interpret(String why) {
    System.err.println("[apksim] art: interpreting ARM64 Android libraries: " + why);
    return null;
  }

  void attach(ArmRuntime rt) { this.rt = rt; }

  /**
   * The VM has closed. Its libraries stay mapped, as threads of theirs may still run: those end at their next call. The
   * native side holds this object for as long as the process lives, so it lets go of the VM.
   */
  void close() {
    rt = null;
    String[] files = folder.toFile().list();
    if (files != null) for (String file : files) folder.resolve(file).toFile().delete();
    folder.toFile().delete();
  }

  private ArmRuntime open() {
    ArmRuntime now = rt;
    if (now == null) throw new CancellationException("guest VM has closed");
    return now;
  }

  // -- Java calling native code

  /** Memory for the registers and stack arguments of a call. */
  long frame() { return bridge.malloc(REGISTERS + SPILL, 16); }
  static long stack(long frame) { return frame + REGISTERS + SPILL; }

  void run(ArmCpu cpu, long function, long frame) {
    ArmMemory mem = open().mem;
    for (int i = 0; i < 8; i++) {
      mem.write(frame + 8L * i, 8, cpu.x[i]);
      mem.write(frame + 64 + 8L * i, 8, cpu.v[i]);
    }
    mem.sync();
    long result = bridge.call(function, frame, cpu.x[31], (int) (stack(frame) - cpu.x[31] >> 3));
    mem.sync();
    cpu.x[0] = result;
    cpu.v[0] = mem.read(frame + 64, 8);
  }

  // -- Native code calling Java

  @Override public void enter(int index, long f) {
    ArmRuntime rt = open();
    ArmRuntime.State s = rt.upcall();
    ArmCpu cpu = s.current;
    ArmMemory mem = rt.mem;
    long[] x = cpu.x, v = cpu.v;
    for (int i = 0; i < 8; i++) x[i] = mem.read(f + 8L * i, 8);
    for (int i = 0; i < 8; i++) {
      v[i] = mem.read(f + ArmHost.VECTORS + 16L * i, 8);
      cpu.hi[i] = mem.read(f + ArmHost.VECTORS + 16L * i + 8, 8);
    }
    x[8] = mem.read(f + ArmHost.NUMBER, 8);
    x[29] = mem.read(f + ArmHost.FRAME_POINTER, 8);
    x[30] = mem.read(f + ArmHost.LINK, 8);
    x[31] = mem.read(f + ArmHost.STACK, 8);
    long errno = s.tls + 96;
    mem.write(errno, 4, mem.read(f + ArmHost.ERRNO, 4));
    mem.sync();
    try { rt.answer(cpu, s, trap(index)); }
    catch (IllegalArgumentException | IllegalStateException | IndexOutOfBoundsException | UnsupportedOperationException e) {
      if (e instanceof CancellationException) throw e;
      throw rt.crash(cpu, e); // now, while the callers' frames are there to be read
    }
    mem.sync();
    mem.write(f, 8, x[0]);
    mem.write(f + 8, 8, x[1]);
    mem.write(f + ArmHost.VECTORS, 8, v[0]);
    mem.write(f + ArmHost.VECTORS + 8, 8, cpu.hi[0]);
    mem.write(f + ArmHost.ERRNO, 8, mem.read(errno, 4));
  }

  private static long trap(int index) {
    if (index >= ArmHost.IMPORTS) return ArmRuntime.IMPORTS + 4L * (index - ArmHost.IMPORTS);
    if (index == ArmHost.SYSCALL) return ArmRuntime.SVC;
    return index >= ArmHost.JAVA_VM ? ArmRuntime.JAVA_VM + 4L * (index - ArmHost.JAVA_VM) : ArmRuntime.JNI + 4L * index;
  }

  /** The address that brings native code to a trap of ArmRuntime's. */
  long stub(long trap) {
    long index = trap >= ArmRuntime.IMPORTS ? ArmHost.IMPORTS + (trap - ArmRuntime.IMPORTS) / 4
        : trap >= ArmRuntime.JAVA_VM ? ArmHost.JAVA_VM + (trap - ArmRuntime.JAVA_VM) / 4 : (trap - ArmRuntime.JNI) / 4;
    long address = index < ArmHost.LIMIT ? bridge.stub((int) index) : 0;
    if (address == 0) throw new UnsatisfiedLinkError("ARM64 import limit");
    return address;
  }

  @Override public long resolve(String name, int ask) {
    ArmRuntime rt = open();
    ArmLibc libc = rt.libc;
    if (ask == 0) return switch (HostImports.of(name, libc)) {
      case ENGINE -> rt.resolve(name);
      case NATIVE -> 0;
      case NONE -> -1;
    };
    return name.equals("mmap") || name.equals("munmap") || name.equals("msync") || HostImports.either(name, libc) ? rt.resolve(name) : 0;
  }

  @Override public void died(Throwable error) {
    ArmRuntime now = rt;
    if (now != null) now.died(error);
  }
  @Override public void ended() {
    ArmRuntime now = rt;
    if (now != null) now.detach();
  }
  @Override public int tid() {
    ArmRuntime now = rt;
    return now == null ? 1 : now.vm.threads.tid();
  }
  /** A thread's name, after giving it one if {@code set} is not null. */
  @Override public String name(int tid, String set) {
    ArmRuntime now = rt;
    GuestThreads.State thread = now == null ? null : now.vm.threads.findByTid(tid);
    if (thread == null) return null;
    if (set != null) thread.name = set;
    return thread.name;
  }

  // -- Libraries

  long load(String file) {
    ArmRuntime rt = open();
    Path path = folder.resolve(file);
    if (!Files.isRegularFile(path)) throw new UnsatisfiedLinkError(PREFIX + file + " is not in the APK");
    ArmMemory mem = rt.mem;
    byte[] name = (path + "\0").getBytes(java.nio.charset.StandardCharsets.UTF_8);
    long at = mem.allocate(name.length);
    try {
      mem.put(at, name);
      synchronized (this) {
        mem.write(error, 1, 0);
        long module = rt.function(bridge.loader(), at, error, 2000);
        if (module == 0) throw new UnsatisfiedLinkError(mem.string(error, 2000));
        return module;
      }
    } finally { mem.free(at); }
  }

  /** ArmElf's questions, answered by the native loader. A library's handle is its Module. */
  static final class Elf extends ArmElf {
    private final HostArm host;

    Elf(HostArm host, ArmMemory mem, Path apk) {
      super(mem, apk, name -> 0, address -> {});
      this.host = host;
    }

    @Override void initTls(long tls) {}
    @Override long load(String name) {
      String file = name.startsWith("lib") && name.contains(".so") ? name : "lib" + name + ".so";
      return systemLibrary(file) ? systemHandle(file) : host.load(file);
    }
    @Override long loadChild(GuestDexNative scope, GuestDexNative.Entry entry, boolean noLoad) {
      throw new UnsatisfiedLinkError("child JNI requires --translate-arm64");
    }
    @Override long symbol(long handle, String name, GuestDexNative scope) { return isSystem(handle) ? 0 : host.bridge.symbol(handle, name); }
    @Override long symbolNext(long pc, String name, GuestDexNative scope) { return 0; } // dlsym is the native loader's own
    @Override String where(long address) {
      String known = host.bridge.where(address);
      return known == null ? "0x" + Long.toHexString(address) : known;
    }
    @Override String maps(GuestFiles storage) {
      StringBuilder out = new StringBuilder();
      for (String line : host.bridge.maps().split("\n")) {
        String[] f = line.split(" ");
        if (f.length != 6 && f.length != 4) continue; // older bridges lack the file offset and end
        long start = Long.parseUnsignedLong(f[0], 16), end = Long.parseUnsignedLong(f[1], 16);
        long offset = f.length == 6 ? Long.parseUnsignedLong(f[4], 16) : 0;
        long backed = f.length == 6 ? Long.parseUnsignedLong(f[5], 16) : end;
        ArmApkLibraries.segment(out, start, end, f[2], offset, backed, storage.library(f[3]),
            install == null ? f[3] : install + "!/" + PREFIX + f[3]);
      }
      return out.toString();
    }
  }
}
