package dev.apksim;

import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Enumeration;
import java.util.List;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/** Loads the APK's Android .so files (native/elfloader.c) and connects them to Java's native methods. */
final class ElfLoader {
  private static final String ABI_DIR = "lib/" + HostOs.apkAbi() + "/";
  private static Path libDir;
  private static final StackWalker CALLER = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE);

  private ElfLoader() {}

  /**
   * JNI's FindClass for all but java/... names (native/jniclasses.h), as ART has it: the class, not initialized, from the
   * loader of the class whose native method calls. While a library's JNI_OnLoad runs that method is nativeOnLoad, and
   * {@code onLoad} the loader the library is loaded for; it is ignored for a native method JNI_OnLoad's Java code calls,
   * and null at any other time. A thread the library attached runs no Java method and gets the app's loader, as from
   * HotSpot (ART: the system's, which has none of the app). Null, for HotSpot's FindClass, when a class of the boot loader
   * calls (nearly all of the JDK's natives) and when there is no such class: HotSpot's then throws what native code gets.
   */
  private static Class<?> findFromNative(ClassLoader onLoad, String name) {
    Class<?> caller;
    try {
      caller = CALLER.getCallerClass();
    } catch (IllegalCallerException e) {
      caller = ElfLoader.class;
    }
    ClassLoader loader = caller == ElfLoader.class && onLoad != null ? onLoad : caller.getClassLoader();
    try {
      return loader == null ? null : Class.forName(name.replace('/', '.'), false, loader);
    } catch (Throwable e) {  // caught here: an ExceptionClear in native code would also drop one the caller had pending
      return null;
    }
  }

  /** Asked by native/criticalnative.h as native code registers natives of the class: AppClasses.criticalNatives, or null. Out of memory it throws. */
  private static String criticalNatives(Class<?> c) {
    try {
      return AppClasses.criticalNatives(c);
    } catch (VirtualMachineError e) {
      throw e;  // it may have some: nothing is registered then
    } catch (Throwable e) {
      return null;
    }
  }

  /** The folder the APK's libraries were extracted to, once per process. */
  private static Path filesDir;

  /**
   * The app's native library folder, its libraries extracted into it now: ApplicationInfo.nativeLibraryDir
   * (ShadowSimPackageParser). Loaders that list the folder and load each file by path rather than by
   * System.loadLibrary (SoLoader's ApplicationSoSource: React Native) need it, as on a device, where it is
   * /data/app/.../lib/arm64.
   */
  static synchronized Path libraryDir() throws IOException {
    if (filesDir != null) return filesDir;
    Path dir = Path.of(System.getProperty("apksim.cache"), "lib");
    // The cache folder is named for the APK's (or the set's) contents (ApkCache.key: its central directory, every
    // entry's CRC), so once a launch has extracted every library the marker says the folder is complete: a launch then
    // costs one stat, not opening the APK (2-4 ms on the main thread of the test app's cold launch).
    if (!Files.exists(dir.resolve(EXTRACTED))) extractAll(dir);
    filesDir = dir;
    return dir;
  }

  private static final String EXTRACTED = ".extracted";
  private static final String SYSLIB_READY = ".ready.v2";
  private static final java.util.Set<String> IMPLEMENTED_SYSTEM_LIBS = java.util.Set.of(
      "libc.so", "libm.so", "libdl.so", "liblog.so", "libandroid.so",
      "libEGL.so", "libGLESv1_CM.so", "libGLESv2.so", "libGLESv3.so",
      "libjnigraphics.so", "libz.so", "libstdc++.so", "libnativewindow.so", "libnativehelper.so");
  private static final java.util.List<String> SYSTEM_LIBS = java.util.List.of(
      "libc.so", "libm.so", "libdl.so", "liblog.so", "libandroid.so",
      "libEGL.so", "libGLESv1_CM.so", "libGLESv2.so", "libGLESv3.so",
      "libOpenSLES.so", "libjnigraphics.so", "libz.so", "libstdc++.so",
      "libmediandk.so", "libaaudio.so", "libnativewindow.so", "libnativehelper.so",
      "libvulkan.so", "libOpenMAXAL.so", "libamidi.so", "libbinder_ndk.so",
      "libcamera2ndk.so", "libicu.so", "libneuralnetworks.so", "libsync.so");
  private static Path syslib;
  private static boolean reextracted;

  /**
   * Minimal 64-bit ET_DYN ELF placeholders for implemented NDK system libraries, appended to {@code java.library.path}
   * so loaders walking {@code DexPathList.systemNativeLibraryDirectories} find regular ELF files with zero DT_NEEDED
   * entries, while {@code dlopen}, {@code System.load} and {@code System.loadLibrary} resolve them to the bionic shim.
   */
  static synchronized Path syslibDir() {
    if (syslib != null) return syslib;
    String abi = HostOs.apkAbi();
    String cacheRoot = BeamSandbox.ON ? null : System.getProperty("apksim.cacheRoot");
    if (cacheRoot != null) {
      try {
        syslib = ensureSyslib(Path.of(cacheRoot, "syslib-" + abi), abi);
        return syslib;
      } catch (IOException ignored) {
        // Read-only cache folder: fall back to this process's scratch directory.
      }
    }
    try {
      syslib = ensureSyslib(Storage.scratch().resolve("syslib-" + abi), abi);
      return syslib;
    } catch (IOException e) {
      return null;
    }
  }

  static void installSystemLibraryPath() {
    Path dir = syslibDir();
    if (dir == null) return;
    String target = dir.toString();
    String cur = System.getProperty("java.library.path", "");
    java.util.List<String> kept = new java.util.ArrayList<>();
    // Place placeholders ahead of host directories so Linux's own libz.so/libc.so are not found first.
    kept.add(target);
    for (String entry : cur.split(java.util.regex.Pattern.quote(java.io.File.pathSeparator))) {
      // HotSpot's default java.library.path ends with ".", which resolves to the checkout root and makes loaders
      // checking startsWith(systemDir) treat work/cache/<apk>/lib/* as system libraries.
      if (entry.isEmpty() || ".".equals(entry) || target.equals(entry)) continue;
      kept.add(entry);
    }
    String joined = String.join(java.io.File.pathSeparator, kept);
    if (!joined.equals(cur)) System.setProperty("java.library.path", joined);
  }

  static boolean inSyslibDir(Path file) {
    Path dir = syslibDir();
    Path parent = file == null ? null : file.getParent();
    if (dir == null || parent == null) return false;
    if (parent.equals(dir)) return true;
    try {
      return Files.isDirectory(parent) && Files.isSameFile(parent, dir);
    } catch (IOException e) {
      return false;
    }
  }

  /** Whether {@code file} lies in apksim's placeholder directory or an Android system library folder. */
  static boolean isSystemLibPath(Path file) {
    if (file == null) return false;
    if (inSyslibDir(file)) return true;
    String s = file.toString();
    return s.startsWith("/system/lib/") || s.startsWith("/system/lib64/")
        || s.startsWith("/vendor/lib/") || s.startsWith("/vendor/lib64/")
        || s.startsWith("/apex/");
  }

  private static Path ensureSyslib(Path dir, String abi) throws IOException {
    if (Files.exists(dir.resolve(SYSLIB_READY))) return dir;
    Files.createDirectories(dir);
    short machine = (short) ("x86_64".equals(abi) ? 62 : 183);
    String tag = Storage.tmpTag();
    for (String name : SYSTEM_LIBS) {
      Path out = dir.resolve(name);
      if (Files.isRegularFile(out)) continue;
      Path tmp = dir.resolve(name + tag);
      Files.write(tmp, systemStubElf(name, machine));
      Files.move(tmp, out, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    }
    Path readyTmp = dir.resolve(SYSLIB_READY + tag);
    Files.writeString(readyTmp, "");
    Files.move(readyTmp, dir.resolve(SYSLIB_READY), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    return dir;
  }

  private static byte[] systemStubElf(String soName, short machine) {
    byte[] soname = soName.getBytes(java.nio.charset.StandardCharsets.UTF_8);
    byte[] shstr = "\0.dynamic\0.dynstr\0.shstrtab\0".getBytes(java.nio.charset.StandardCharsets.UTF_8);
    int dynstrSize = 1 + soname.length + 1;
    byte[] b = new byte[560];
    java.nio.ByteBuffer buf = java.nio.ByteBuffer.wrap(b).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    // Elf64_Ehdr (0x00..0x40)
    b[0] = 0x7f; b[1] = 'E'; b[2] = 'L'; b[3] = 'F';
    b[4] = 2; b[5] = 1; b[6] = 1;
    buf.putShort(0x10, (short) 3);        // ET_DYN
    buf.putShort(0x12, machine);
    buf.putInt(0x14, 1);                  // EV_CURRENT
    buf.putLong(0x20, 0x40L);             // e_phoff
    buf.putLong(0x28, 0x130L);            // e_shoff
    buf.putShort(0x34, (short) 64);       // e_ehsize
    buf.putShort(0x36, (short) 56);       // e_phentsize
    buf.putShort(0x38, (short) 2);        // e_phnum
    buf.putShort(0x3a, (short) 64);       // e_shentsize
    buf.putShort(0x3c, (short) 4);        // e_shnum
    buf.putShort(0x3e, (short) 3);        // e_shstrndx
    // Phdr[0]: PT_LOAD covering the stub file (0x40..0x78)
    buf.putInt(0x40, 1);                  // PT_LOAD
    buf.putInt(0x44, 4);                  // PF_R
    buf.putLong(0x60, b.length);          // p_filesz
    buf.putLong(0x68, b.length);          // p_memsz
    buf.putLong(0x70, 0x1000L);           // p_align
    // Phdr[1]: PT_DYNAMIC (0x78..0xb0)
    buf.putInt(0x78, 2);                  // PT_DYNAMIC
    buf.putInt(0x7c, 6);                  // PF_R | PF_W
    buf.putLong(0x80, 0xb0L);             // p_offset
    buf.putLong(0x88, 0xb0L);             // p_vaddr
    buf.putLong(0x90, 0xb0L);             // p_paddr
    buf.putLong(0x98, 64L);               // p_filesz
    buf.putLong(0xa0, 64L);               // p_memsz
    buf.putLong(0xa8, 8L);                // p_align
    // .dynamic (0xb0..0xf0): DT_STRTAB, DT_STRSZ, DT_SONAME, DT_NULL (no DT_NEEDED)
    buf.putLong(0xb0, 5L);  buf.putLong(0xb8, 0xf0L);
    buf.putLong(0xc0, 10L); buf.putLong(0xc8, dynstrSize);
    buf.putLong(0xd0, 14L); buf.putLong(0xd8, 1L);
    // .dynstr (0xf0..0x110) and .shstrtab (0x110..0x130)
    System.arraycopy(soname, 0, b, 0xf1, soname.length);
    System.arraycopy(shstr, 0, b, 0x110, shstr.length);
    // Shdr[1]: .dynamic (0x170..0x1b0)
    buf.putInt(0x170, 1); buf.putInt(0x174, 6); buf.putLong(0x178, 3L);
    buf.putLong(0x180, 0xb0L); buf.putLong(0x188, 0xb0L); buf.putLong(0x190, 64L);
    buf.putInt(0x198, 2); buf.putLong(0x1a0, 8L); buf.putLong(0x1a8, 16L);
    // Shdr[2]: .dynstr (0x1b0..0x1f0)
    buf.putInt(0x1b0, 10); buf.putInt(0x1b4, 3); buf.putLong(0x1b8, 2L);
    buf.putLong(0x1c0, 0xf0L); buf.putLong(0x1c8, 0xf0L); buf.putLong(0x1d0, dynstrSize);
    buf.putLong(0x1e0, 1L);
    // Shdr[3]: .shstrtab (0x1f0..0x230)
    buf.putInt(0x1f0, 18); buf.putInt(0x1f4, 3);
    buf.putLong(0x208, 0x110L); buf.putLong(0x210, shstr.length);
    buf.putLong(0x220, 1L);
    return b;
  }

  private static void extractAll(Path dir) throws IOException {
    Files.createDirectories(dir);
    // The base APK's libraries, then its splits' (the ABI split's, when the app is a set of splits: Splits).
    java.util.List<Path> apks = new java.util.ArrayList<>();
    apks.add(Path.of(System.getProperty("apksim.apk")));
    apks.addAll(Splits.splitPaths());
    for (Path apk : apks) extract(apk, dir);
    Path tmp = dir.resolve(EXTRACTED + Storage.tmpTag());
    Files.writeString(tmp, "");
    Files.move(tmp, dir.resolve(EXTRACTED), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
  }

  private static synchronized Path extracted() throws IOException {
    if (libDir != null) return libDir;
    Path dir = libraryDir();
    System.load(HostOs.runtimeLib("libelfloader").toString());
    OsEnv.attachNative();
    SysProps.attachNative();
    nativeSetScratch(Storage.scratch().toString());
    Path sys = syslibDir();
    if (sys != null) nativeSetSyslibDir(sys.toString());
    if (HostOs.MAC) {
      // Natives follow `network offline` too (native/bionic_net.c). Linux's shim has no network layer of its own.
      nativeSetOffline(dev.apksim.net.Net.offline());
      dev.apksim.net.Net.onOfflineChange(ElfLoader::nativeSetOffline);
    }
    AdbLog.nativeLog();
    libDir = dir;
    return dir;
  }

  /** The APK's libraries for this machine's ABI, into dir (each once: a file whose CRC matches is kept). */
  private static void extract(Path apk, Path dir) throws IOException {
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      Enumeration<? extends ZipEntry> entries = zip.entries();
      while (entries.hasMoreElements()) {
        ZipEntry e = entries.nextElement();
        if (!e.getName().startsWith(ABI_DIR) || !e.getName().endsWith(".so")) continue;
        Path out = dir.resolve(e.getName().substring(ABI_DIR.length()));
        Path crc = dir.resolve(out.getFileName() + ".crc");
        String want = Long.toHexString(e.getCrc());
        if (Files.exists(out) && Files.exists(crc) && Files.readString(crc).equals(want)) continue;
        // Several processes can extract at once (instrument.py --isolate starts four after an APK changes): each writes its
        // own temporary file and renames it into place, so none loads a library another is still writing or replacing.
        // The CRC, not the size, says whether the file is this APK's (a rebuilt library can keep its size).
        String tag = Storage.tmpTag();
        Path tmp = dir.resolve(out.getFileName() + tag);
        try (InputStream in = zip.getInputStream(e)) {
          Files.copy(in, tmp, StandardCopyOption.REPLACE_EXISTING);
        }
        Files.move(tmp, out, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        Path crcTmp = dir.resolve(crc.getFileName() + tag);
        Files.writeString(crcTmp, want);
        Files.move(crcTmp, crc, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
      }
    }

  }

  /** Loads an APK library of the app's own and returns the native loader's module handle. */
  static synchronized long load(String soName) {
    return load(soName, true);
  }

  static synchronized long load(String soName, boolean allowSystemFallback) {
    // --skip-library NAME: the app's System.loadLibrary throws as for a library the APK lacks, which an SDK that
    // treats its native part as optional catches (a debug-only one that cannot load here, say). Only the app's own
    // loads: a library another one needs, or dlopens, still loads.
    if (skipped(soName)) {
      throw refused(soName, new UnsatisfiedLinkError(ABI_DIR + soName + " is skipped (--skip-library)"));
    }
    try {
      Path dir = extracted();
      Path so = dir.resolve(soName);
      if (!Files.exists(so) && !reextracted) {  // gone from the folder since the marker was written? Once a process.
        reextracted = true;
        extractAll(dir);
      }
      if (!Files.exists(so)) {
        if (allowSystemFallback) {
          Path sys = syslibDir();
          if (sys != null && IMPLEMENTED_SYSTEM_LIBS.contains(soName) && Files.isRegularFile(sys.resolve(soName))) return 0;
        }
        throw absent(soName);
      }
      return open(so.toString(), so, dir, null);
    } catch (IOException e) {
      throw new UnsatisfiedLinkError(e.toString());
    }
  }

  /** Whether the file is a library this machine can load: 64-bit ELF of its architecture. */
  static boolean loadable(Path file) {
    byte[] h = new byte[20];
    try (InputStream in = Files.newInputStream(file)) {
      if (in.readNBytes(h, 0, h.length) < h.length) return false;
    } catch (IOException e) {
      return false;
    }
    int machine = (h[18] & 0xff) | (h[19] & 0xff) << 8;
    return h[0] == 0x7f && h[1] == 'E' && h[2] == 'L' && h[3] == 'F' && h[4] == 2
        && machine == ("x86_64".equals(HostOs.apkAbi()) ? 62 : 183);
  }

  /**
   * Loads the library at {@code file}, "/a/b/libx.so" or "/a/b.apk!/lib/ABI/libx.so" (stored, not compressed), for the
   * code of {@code loader}: null for the app's own, else a class loader the app made (DexLoading), whose libraries are
   * its own: it may have one of the name of the app's, or of another loader's, and its classes' natives are bound to
   * its copy. As ART has it, a file one loader has open cannot be opened by another while that one lives.
   */
  static synchronized long loadFile(String file, ClassLoader loader) {
    Path at = Path.of(file);
    String name = at.getFileName().toString();
    if (skipped(name)) throw refused(name, new UnsatisfiedLinkError(file + " is skipped (--skip-library)"));
    try {
      Path dir = extracted();
      int zip = file.indexOf("!/");
      if (zip < 0 && inSyslibDir(at)) return 0;
      return open(file, zip < 0 ? at : fromZip(file.substring(0, zip), file.substring(zip + 2)), dir, loader);
    } catch (IOException e) {
      throw new UnsatisfiedLinkError("dlopen failed: " + e);
    }
  }

  /** The loader that has each library file open ({@code libraries_} in ART's JavaVMExt), by the path it was given as. */
  private static final java.util.Map<String, java.lang.ref.WeakReference<ClassLoader>> OPENED_BY = new java.util.HashMap<>();
  /** The number the native loader knows each loader's libraries by ({@code Module.space}); the app's own is 0. */
  private static final java.util.Map<ClassLoader, Long> SPACES = new java.util.WeakHashMap<>();
  /** Modules whose exported Java_* symbols have already been bound in each class loader. */
  private static final java.util.Map<ClassLoader, java.util.Set<Long>> BOUND = new java.util.WeakHashMap<>();
  private static long spaces;

  private static long open(String name, Path so, Path dir, ClassLoader loader) {
    ClassLoader of = loader == null ? ElfLoader.class.getClassLoader() : loader;
    java.lang.ref.WeakReference<ClassLoader> ref = OPENED_BY.get(name);
    ClassLoader had = ref == null ? null : ref.get();
    if (had != null && had != of) {
      throw new UnsatisfiedLinkError("Shared library \"" + name + "\" already opened by ClassLoader " + id(had)
          + "; can't open in ClassLoader " + id(of));
    }
    DevicePaths.fonts();
    // --move-shared-data, read at each load (a warm launch's properties arrive after the standby booted).
    if (HostOs.MAC) {
      nativeSetMoveSharedData(Boolean.getBoolean("apksim.moveSharedData"));
      nativeSetAAudio(Boolean.getBoolean("apksim.aaudio"));
    }
    // An import the native census does not know is a missing one (native.md "The native census"); for one release this
    // takes it from the host's libraries again.
    nativeSetFallthrough(Boolean.getBoolean("apksim.nativeFallthrough"));
    long space = loader == null ? 0 : SPACES.computeIfAbsent(loader, l -> ++spaces);
    try {
      long handle = nativeLoad(so.toString(), dir.toString(), space);
      OPENED_BY.put(name, new java.lang.ref.WeakReference<>(of));
      bindJavaSymbols(handle, of);
      nativeOnLoad(handle, of);
      return handle;
    } catch (UnsatisfiedLinkError e) {
      throw refused(so.getFileName().toString(), e);
    }
  }

  /** Marks the reason below, for EngineHint: what is missing is in the build of the app, not in apksim. */
  static final String OTHER_ABI = " only: this computer runs ";

  /** For {@link #otherAbiOnly}: every library the APK (its splits, those left out for their ABI too) has, by its file name, with its ABIs. */
  private static volatile java.util.Map<String, java.util.Set<String>> packaged;

  /** Why the last library was missing that the APK has for other CPUs only. Not in {@link #refused}: an optional one would replace what matters. */
  private static volatile String absent;

  /** HotSpot's words for a native method without a body, 'void a.B.c()', but not the framework's: that one is apksim's to have. */
  private static final java.util.regex.Pattern UNBOUND =
      java.util.regex.Pattern.compile("'\\S+ (?!(?:android|com\\.android|dalvik|libcore|java|javax|jdk|sun)\\.).*");

  private static UnsatisfiedLinkError absent(String soName) {
    String why = otherAbiOnly(soName);
    if (why == null) return new UnsatisfiedLinkError(ABI_DIR + soName + " is not in the APK");
    // Said now too, once a run: a library helper often catches this error and the app dies of something else later.
    KnownGaps.note("native-abi", why);
    absent = why;
    return new UnsatisfiedLinkError(why);
  }

  /**
   * Why {@code soName} is missing when the APK has it for other CPUs and not for this one, as an arm64-only build has on
   * x86_64 Linux; else null. Asked only once a library is missing: it opens the APK, the first time. Without the class's
   * lock: a crash asks too, and another thread may hold that for good in a JNI_OnLoad.
   */
  private static String otherAbiOnly(String soName) {
    java.util.Map<String, java.util.Set<String>> all = packaged;
    if (all == null) {
      java.util.Map<String, java.util.Set<String>> found = new java.util.HashMap<>();
      java.util.List<Path> apks = new java.util.ArrayList<>();
      apks.add(Path.of(System.getProperty("apksim.apk")));
      Splits.Apks set = Splits.current();
      if (set != null) {
        apks.addAll(set.splits());
        apks.addAll(set.others());
      }
      for (Path apk : apks) {
        try (ZipFile zip = new ZipFile(apk.toFile())) {
          for (Enumeration<? extends ZipEntry> e = zip.entries(); e.hasMoreElements(); ) {
            String entry = e.nextElement().getName();
            if (!entry.startsWith("lib/")) continue;  // most of a large APK, on the app's thread
            java.util.regex.Matcher m = LIBRARY.matcher(entry);
            if (m.matches()) found.computeIfAbsent(m.group(2), n -> new java.util.TreeSet<>()).add(m.group(1));
          }
        } catch (IOException ignored) {
          // Gone or being replaced: the plain reason then.
        }
      }
      packaged = all = found;
    }
    java.util.Set<String> abis = all.get(soName);
    String own = HostOs.apkAbi();
    if (abis == null || abis.contains(own)) return null;
    return ABI_DIR + soName + " is not in the APK, which has it for " + String.join(", ", abis) + OTHER_ABI + own
        + " native code. If the app needs it, use a build with " + own + " libraries"
        + (abis.contains("arm64-v8a") ? ", or an arm64 computer" : abis.contains("x86_64") ? ", or an x86_64 Linux computer" : "");
  }

  private static final java.util.regex.Pattern LIBRARY =
      java.util.regex.Pattern.compile("lib/(armeabi|armeabi-v7a|arm64-v8a|x86|x86_64|riscv64)/([^/]+\\.so)");
  private static final java.util.regex.Pattern LIBRARY_NAME = java.util.regex.Pattern.compile("lib[\\w.+-]+?\\.so\\b");

  /** The last library of the app's that would not load here, and why. */
  private static volatile String[] refused;

  private static UnsatisfiedLinkError refused(String soName, UnsatisfiedLinkError why) {
    String said = why.getMessage();
    String[] last = refused;
    // A second try of a library whose JNI_OnLoad failed says only that: the first one's reason stays.
    boolean again = said != null && said.startsWith("JNI_OnLoad failed on a previous attempt") && last != null && last[0].equals(soName);
    if (said != null && !again) refused = new String[] {soName, said};
    return why;
  }

  /**
   * For the exit line after a crash with {@code t}: why the library it names did not load, or null when it names none, or
   * says so itself. A loader helper (ReLinker, SoLoader) catches the UnsatisfiedLinkError with the reason and
   * throws its own exception later, which guesses at another: Flutter's "Could not find 'libflutter.so'. Looked for:
   * [armeabi-v7a]" stood last in the log of an app that only lacked a GLES library. For that one, and for a library the APK
   * has for other CPUs only, the reason is said again whatever {@code t} says, as it is what to do about it. The second is
   * also looked for in the APK when no load was refused: SoLoader (React Native) finds no file and never asks for one. And
   * it is said for a native method of the app's without a body, which a library whose failed load was ignored would have had.
   */
  static String refusal(Throwable t) {
    String[] last = refused;
    String name = last == null ? null : last[0], why = last == null ? null : last[1];
    boolean about = false, unbound = false;
    String other = null;
    int depth = 0;
    for (Throwable x = t; x != null && depth++ < 20; x = x.getCause()) {
      String m = x.getMessage();
      if (m == null) continue;
      unbound |= x instanceof UnsatisfiedLinkError && UNBOUND.matcher(m).matches();
      if (last != null) {
        if (m.contains(why) && !why.contains(GLES)) return null;
        about |= m.contains(name);
      }
      java.util.regex.Matcher named = LIBRARY_NAME.matcher(m);
      while (other == null && named.find()) other = otherAbiOnly(named.group());
    }
    if (about) return why.contains(name) ? why : name + ": " + why;
    return other != null || !unbound ? other : absent;
  }

  /** native/elfloader.c's words where a library needs the OpenGL ES library that this Mac lacks or cannot load. */
  private static final String GLES = " draws with OpenGL ES";

  /**
   * Whether the crash with {@code t} is over what this computer or this build of the app lacks, not apksim: an OpenGL ES
   * library on this Mac, or the app's own libraries for this CPU. The exit line says what to do, and another engine is no help.
   */
  static boolean notApksims(Throwable t) {
    String why = refusal(t);
    return why != null && (why.contains(GLES) || why.contains(OTHER_ABI));
  }

  private static String id(ClassLoader l) {
    return "0x" + Integer.toHexString(System.identityHashCode(l)) + "(" + l.getClass().getName() + ")";
  }

  /**
   * A library inside an archive, as a file: copied with its neighbours (what it needs is among them) into this
   * process's scratch folder, once per folder of an archive as it is now. Only stored entries, as Android can map no other.
   */
  private static Path fromZip(String archive, String entry) throws IOException {
    Path zipFile = Path.of(archive);
    String folder = entry.substring(0, entry.lastIndexOf('/') + 1);
    java.nio.file.attribute.BasicFileAttributes a =
        Files.readAttributes(zipFile, java.nio.file.attribute.BasicFileAttributes.class);
    String key = archive + "!/" + folder + " " + a.size() + " " + a.lastModifiedTime().toMillis() + " " + a.fileKey();
    Path out = FROM_ZIP.get(key);
    if (out == null) {
      out = Files.createTempDirectory("apksim-libs");  // java.io.tmpdir: work/tmp/PID, deleted as the process ends
      try (ZipFile zip = new ZipFile(zipFile.toFile())) {
        for (ZipEntry e : java.util.Collections.list(zip.entries())) {
          String n = e.getName();
          if (!n.startsWith(folder) || !n.endsWith(".so") || n.indexOf('/', folder.length()) >= 0 || e.getMethod() != ZipEntry.STORED) continue;
          try (InputStream in = zip.getInputStream(e)) {
            Files.copy(in, out.resolve(n.substring(folder.length())));
          }
        }
      }
      FROM_ZIP.put(key, out);
    }
    Path so = out.resolve(entry.substring(folder.length()));
    if (!Files.exists(so)) throw new UnsatisfiedLinkError("dlopen failed: library \"" + archive + "!/" + entry + "\" not found");
    return so;
  }

  private static final java.util.Map<String, Path> FROM_ZIP = new java.util.HashMap<>();

  /**
   * Whether -Dapksim.skipLibraries (comma-separated) names this library: as System.loadLibrary would ("foo" is
   * libfoo.so, and "libfoo" liblibfoo.so), else as its file name, with or without ".so" (libfoo.so, libfoo).
   */
  static boolean skipped(String soName) {
    String list = System.getProperty("apksim.skipLibraries", "");
    if (list.isEmpty()) return false;
    for (String n : list.split(",")) {
      n = n.trim();
      if (n.isEmpty()) continue;
      if (soName.equals("lib" + n + ".so") || soName.equals(n) || soName.equals(n + ".so")) return true;
    }
    return false;
  }

  /**
   * JNI's by-name lookup cannot see ELF symbols, so register exported Java_* functions explicitly. Walk the loaded
   * library's transitive DT_NEEDED local group in reverse breadth-first order so the library itself takes precedence
   * over its dependencies, matching ART's FindNativeMethod (which calls bionic dlsym(handle) on each loaded library).
   * Skip modules already bound for this loader so a later dependent load neither repeats reflection nor overwrites
   * bindings registered via RegisterNatives in an already-loaded dependency's JNI_OnLoad.
   */
  private static void bindJavaSymbols(long handle, ClassLoader loader) {
    long[] group = nativeLocalGroup(handle);
    if (group == null) return;
    java.util.Set<Long> bound = BOUND.computeIfAbsent(loader, l -> new java.util.HashSet<>());
    for (int i = group.length - 1; i >= 0; i--) {
      if (!bound.contains(group[i])) {
        bindModuleSymbols(group[i], loader);
        bound.add(group[i]);
      }
    }
  }

  private static void bindModuleSymbols(long handle, ClassLoader loader) {
    String all = nativeJavaSymbols(handle);
    if (all.isEmpty()) return;
    for (String sym : all.split("\n")) {
      try {
        bindOne(handle, sym, loader);
      } catch (ClassNotFoundException | LinkageError e) {
        // The class is not in this APK, or was stripped: nothing can call this symbol.
      }
    }
  }

  private static void bindOne(long handle, String sym, ClassLoader loader) throws ClassNotFoundException {
    String body = sym.substring("Java_".length());
    String signaturePart = null;
    int dbl = signatureSeparator(body);
    if (dbl >= 0) {
      signaturePart = body.substring(dbl + 2);
      body = body.substring(0, dbl);
    }
    int lastSep = lastSeparator(body);
    if (lastSep < 0) return;
    String className = demangle(body.substring(0, lastSep)).replace('/', '.');
    String methodName = demangle(body.substring(lastSep + 1));
    Class<?> cls = Class.forName(className, false, loader);
    if (loader != ElfLoader.class.getClassLoader() && cls.getClassLoader() != loader) return;  // a parent's class: its natives come from its own loader's libraries
    for (String desc : nativeMethods(cls, methodName)) {
      if (signaturePart != null && !mangle(desc.substring(1, desc.indexOf(')'))).equals(signaturePart)) continue;
      try {
        nativeBind(handle, cls, methodName, desc, sym);
      } catch (UnsatisfiedLinkError e) {
        // Mostly a @CriticalNative method that cannot be called (criticalnative.h, which says why in the log). It stays without a
        // function, so a call of it throws, as of a method no library has; the symbol's other overloads are bound.
      }
    }
  }

  /** The descriptors of a class's native methods of that name. */
  private static List<String> nativeMethods(Class<?> cls, String name) {
    List<String> out = new ArrayList<>();
    if (name.startsWith("<")) {  // <clinit> or <init>, which are no Methods
      AppClasses.Definition at = AppClasses.definition(cls);
      return at == null ? out : at.dex().nativeMethods(at.def(), name);
    }
    try {
      for (Method m : cls.getDeclaredMethods()) {
        if (Modifier.isNative(m.getModifiers()) && m.getName().equals(name)) out.add(descriptor(m));
      }
      return out;
    } catch (LinkageError e) {  // some method of it, which need not be native, names a class the app lacks (AnnotatedMethods)
      AppClasses.Definition at = AppClasses.definition(cls);
      if (at == null) throw e;
      return at.dex().nativeMethods(at.def(), name);
    }
  }

  /**
   * Finds the {@code __} separating an overloaded JNI method's name from its mangled argument signature, ignoring
   * {@code __0}/{@code __1}/{@code __2} formed when a method name starts with an escaped character (e.g.
   * {@code Java_com_sun_jna_Native__1getPointer} for {@code Native._getPointer}).
   */
  private static int signatureSeparator(String body) {
    for (int i = body.length() - 2; i >= 0; i--) {
      if (body.charAt(i) == '_' && body.charAt(i + 1) == '_') {
        if (i + 2 < body.length()) {
          char c = body.charAt(i + 2);
          if (c == '0' || c == '1' || c == '2') continue;
          if (c == '3' && i > 0 && body.charAt(i - 1) == '_') return i - 1;
        }
        return i;
      }
    }
    return -1;
  }

  /** The '_' between class and method: the last one not part of an escape (_0, _1, _2, _3). */
  private static int lastSeparator(String s) {
    for (int i = s.length() - 1; i >= 0; i--) {
      if (s.charAt(i) != '_') continue;
      char next = i + 1 < s.length() ? s.charAt(i + 1) : 0;
      if (next < '0' || next > '3') return i;
    }
    return -1;
  }

  private static String demangle(String s) {
    StringBuilder b = new StringBuilder();
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      if (c != '_') {
        b.append(c);
        continue;
      }
      char n = i + 1 < s.length() ? s.charAt(i + 1) : 0;
      switch (n) {
        case '1' -> {
          b.append('_');
          i++;
        }
        case '2' -> {
          b.append(';');
          i++;
        }
        case '3' -> {
          b.append('[');
          i++;
        }
        case '0' -> {
          b.append((char) Integer.parseInt(s.substring(i + 2, i + 6), 16));
          i += 5;
        }
        default -> b.append('/');
      }
    }
    return b.toString();
  }

  /**
   * JNI's mangling of an argument signature: every character but ASCII letters and digits is escaped, {@code '$'} of a
   * nested class as {@code _00024} and any other one as {@code _0xxxx} (lowercase hex of its UTF-16 unit, as javac -h and
   * ART write it). Passing them through left an overload naming a nested class unbound (issue 813).
   */
  private static String mangle(String s) {
    StringBuilder b = new StringBuilder();
    for (char c : s.toCharArray()) {
      switch (c) {
        case '/' -> b.append('_');
        case '_' -> b.append("_1");
        case ';' -> b.append("_2");
        case '[' -> b.append("_3");
        default -> {
          if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) b.append(c);
          else b.append("_0").append(String.format("%04x", (int) c));
        }
      }
    }
    return b.toString();
  }

  private static String descriptor(Method m) {
    StringBuilder b = new StringBuilder("(");
    for (Class<?> p : m.getParameterTypes()) b.append(p.descriptorString());
    return b.append(')').append(m.getReturnType().descriptorString()).toString();
  }

  /** Space 0 marks the app's own libraries. */
  private static native long nativeLoad(String path, String searchDir, long space);

  /** Runs JNI_OnLoad (the library's, else the first among those it needs) once for this library, resolving classes in {@code loader}; throws UnsatisfiedLinkError when it refused, now or before. */
  private static native void nativeOnLoad(long handle, ClassLoader loader);

  /** This library and its transitive DT_NEEDED dependencies, breadth first. */
  private static native long[] nativeLocalGroup(long handle);

  private static native void nativeSetOffline(boolean offline);

  /** The lines native code logged since the last call (AdbLog.nativeLines reads them), or null. */
  static native byte[] nativeTakeLog();

  /** Returns once native code has logged a line nobody took. */
  static native void nativeAwaitLog();

  /** Initializes or resets native/bionic_common.c's app-scoped environment from NUL-delimited UTF-8 "K=V" entries. */
  static native void nativeEnvInit(byte[] packed);

  static native byte[] nativeGetenv(byte[] name);

  static native int nativeSetenv(byte[] name, byte[] value, boolean overwrite);

  static native int nativeUnsetenv(byte[] name);

  static native byte[] nativeEnviron();
  /** An Android system property for the app's native code (SysProps); an empty value clears it. */
  static native void nativeSetProperty(byte[] name, byte[] value);

  private static native void nativeSetScratch(String folder);

  /** macOS only (native/jnibridge.c): move writable data off pages it shares with code instead of refusing. */
  private static native void nativeSetMoveSharedData(boolean on);

  private static native void nativeSetAAudio(boolean on);

  private static native void nativeSetFallthrough(boolean on);

  private static native void nativeSetSyslibDir(String folder);
  private static native String nativeJavaSymbols(long handle);

  private static native void nativeBind(long handle, Class<?> target, String name, String signature, String symbol);
}
