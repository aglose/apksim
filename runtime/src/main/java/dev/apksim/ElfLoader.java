package dev.apksim;

import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.Enumeration;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/** Loads the APK's Android .so files (native/elfloader.c) and connects them to Java's native methods. */
final class ElfLoader {
  private static final String ABI_DIR = "lib/" + HostOs.apkAbi() + "/";
  private static Path libDir;

  private ElfLoader() {}

  // Called by the Mac JNI bridge. ART looks up loaded types by descriptor, so native callers also
  // pass slashed names and array descriptors. Leave a custom loader's dispatch and arguments alone.
  private static Class<?> loadFromNative(ClassLoader loader, String name) throws ClassNotFoundException {
    if (loader == ElfLoader.class.getClassLoader() && name != null && (name.startsWith("[") || name.indexOf('/') >= 0)) {
      return Class.forName(name.replace('/', '.'), false, loader);
    }
    return loader.loadClass(name);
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
  private static boolean reextracted;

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
    if (HostOs.MAC) {
      // Natives follow `network offline` too (native/bionic_net.c). Linux's shim has no network layer of its own.
      nativeSetOffline(dev.apksim.net.Net.offline());
      dev.apksim.net.Net.onOfflineChange(ElfLoader::nativeSetOffline);
    }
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

  static synchronized void load(String soName) {
    // --skip-library NAME: the app's System.loadLibrary throws as for a library the APK lacks, which an SDK that
    // treats its native part as optional catches (a debug-only one that cannot load here, say). Only the app's own
    // loads: a library another one needs, or dlopens, still loads.
    if (skipped(soName)) {
      throw new UnsatisfiedLinkError(ABI_DIR + soName + " is skipped (--skip-library)");
    }
    try {
      Path dir = extracted();
      Path so = dir.resolve(soName);
      if (!Files.exists(so) && !reextracted) {  // gone from the folder since the marker was written? Once a process.
        reextracted = true;
        extractAll(dir);
      }
      if (!Files.exists(so)) throw new UnsatisfiedLinkError(ABI_DIR + soName + " is not in the APK");
      // --move-shared-data, read at each load (a warm launch's properties arrive after the standby booted).
      if (HostOs.MAC) nativeSetMoveSharedData(Boolean.getBoolean("apksim.moveSharedData"));
      // An import the native census does not know is a missing one (native.md "The native census"); for one release this
      // takes it from the host's libraries again.
      nativeSetFallthrough(Boolean.getBoolean("apksim.nativeFallthrough"));
      long handle = nativeLoad(so.toString(), dir.toString());
      bindJavaSymbols(handle);
    } catch (IOException e) {
      throw new UnsatisfiedLinkError(e.toString());
    }
  }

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

  /** JNI's by-name lookup cannot see ELF symbols, so register each exported Java_* function explicitly. */
  private static void bindJavaSymbols(long handle) {
    String all = nativeJavaSymbols(handle);
    if (all.isEmpty()) return;
    for (String sym : all.split("\n")) {
      try {
        bindOne(handle, sym);
      } catch (ClassNotFoundException | LinkageError e) {
        // The class is not in this APK, or was stripped: nothing can call this symbol.
      }
    }
  }

  private static void bindOne(long handle, String sym) throws ClassNotFoundException {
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
    Class<?> cls = Class.forName(className, false, ElfLoader.class.getClassLoader());
    for (Method m : cls.getDeclaredMethods()) {
      if (!Modifier.isNative(m.getModifiers()) || !m.getName().equals(methodName)) continue;
      String desc = descriptor(m);
      if (signaturePart != null && !mangle(desc.substring(1, desc.indexOf(')'))).equals(signaturePart)) continue;
      nativeBind(handle, cls, methodName, desc, sym);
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

  private static native long nativeLoad(String path, String searchDir);

  private static native void nativeSetOffline(boolean offline);

  /** macOS only (native/jnibridge.c): move writable data off pages it shares with code instead of refusing. */
  private static native void nativeSetMoveSharedData(boolean on);

  private static native void nativeSetFallthrough(boolean on);

  private static native String nativeJavaSymbols(long handle);

  private static native void nativeBind(long handle, Class<?> target, String name, String signature, String symbol);
}
