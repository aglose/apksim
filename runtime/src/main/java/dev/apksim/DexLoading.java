package dev.apksim;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.net.URL;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Enumeration;
import java.util.List;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import org.robolectric.annotation.ClassName;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;

/**
 * DEX code an app loads at run time: {@code DexClassLoader}, {@code PathClassLoader}, {@code DelegateLastClassLoader}
 * and {@code InMemoryDexClassLoader} over an APK or jar, a bare .dex file or buffers. The framework's loaders are
 * libcore's own Java and run as they are; what ART does for them natively is here: opening the DEX files
 * ({@code DexFile}'s natives), and defining a class, which translates it as the app's own classes are translated and
 * defines the result in the loader the app made. Until this, the natives answered nothing and every class of such a
 * loader was "not found".
 *
 * <p>Not done: a class cache (each launch translates again what it loads of such files); native libraries from a
 * loader's library path; a loader whose parent is {@code ClassLoader.getSystemClassLoader()} sees the app's classes
 * here, and only the platform's on a device; a file is checked for its header and tables when it is opened, not for
 * its checksum or by ART's verifier; an opened file's bytes are freed when it is collected, not when it is closed.
 */
final class DexLoading {
  private DexLoading() {}

  private static final ClassLoader SYSTEM = ClassLoader.getSystemClassLoader();

  /** What a {@code dalvik.system.DexFile} holds as its cookie: the DEX files of one path element, or of one loader's buffers. */
  static final class Opened {
    private final List<ByteBuffer> dex;
    private final String name;
    /** The translations by the loader that defines them: nearly always one, the loader that opened the file. */
    private final Map<ClassLoader, AppClasses> byLoader = new WeakHashMap<>();

    Opened(List<ByteBuffer> dex, String name) {
      this.dex = dex;
      this.name = name;
    }

    synchronized AppClasses classes(ClassLoader loader) {
      // Each loader gets buffers of its own: a DEX reader keeps a position of its own, the bytes are shared.
      return byLoader.computeIfAbsent(loader, l -> {
        List<ByteBuffer> views = new ArrayList<>(dex.size());
        for (ByteBuffer b : dex) views.add(b.duplicate());
        return AppClasses.loadedAtRunTime(views, l);
      });
    }

    /** Every class of the files, "a.b.C", in the files' order. */
    String[] classNames() {
      List<String> out = new ArrayList<>();
      for (ByteBuffer b : dex) {
        dev.apksim.dex.DexFile d = new dev.apksim.dex.DexFile(b.duplicate());
        for (int i = 0; i < d.classDefsSize; i++) {
          String type = d.className(i);
          out.add(type.substring(1, type.length() - 1).replace('/', '.'));
        }
      }
      return out.toArray(new String[0]);
    }

    long size() {
      long n = 0;
      for (ByteBuffer b : dex) n += b.capacity();
      return n;
    }

    @Override
    public String toString() {
      return name;
    }
  }

  /** The DEX files of an APK or jar (classes.dex, classes2.dex, ... up to the first missing number, as ART reads them) or the file itself. */
  private static Opened open(String sourceName, ClassLoader loader) throws IOException {
    Path file = Path.of(sourceName);
    byte[] magic = new byte[4];
    try (InputStream in = Files.newInputStream(file)) {
      if (in.readNBytes(magic, 0, 4) < 4) throw new IOException("Failed to open dex file '" + sourceName + "': too short");
    }
    List<ByteBuffer> dex = new ArrayList<>();
    if (magic[0] == 'd' && magic[1] == 'e' && magic[2] == 'x' && magic[3] == '\n') {
      try (FileChannel ch = FileChannel.open(file, StandardOpenOption.READ)) {
        dex.add(ch.map(FileChannel.MapMode.READ_ONLY, 0, ch.size()));
      }
    } else if (magic[0] == 'P' && magic[1] == 'K') {
      try (ZipFile zip = new ZipFile(file.toFile())) {
        for (int i = 1; ; i++) {
          ZipEntry e = zip.getEntry(i == 1 ? "classes.dex" : "classes" + i + ".dex");
          if (e == null) break;
          try (InputStream in = zip.getInputStream(e)) {
            byte[] bytes = in.readAllBytes();
            dex.add(direct(bytes, 0, bytes.length));
          }
        }
      }
      if (dex.isEmpty()) throw new IOException("Failed to find entry 'classes.dex' in '" + sourceName + "'");
    } else {
      throw new IOException("Failed to open dex file '" + sourceName + "': neither a DEX file nor an archive");
    }
    return opened(dex, sourceName, loader);
  }

  /**
   * The files as a cookie, or the IOException ART has for a file it cannot read, which a loader's path passes over
   * (a download cut short, a file that is not DEX after its first bytes). With the loader that opens them, they are
   * its files from here on: a path's files are asked about each other's classes ({@link AppClasses#loadedAtRunTime}).
   */
  private static Opened opened(List<ByteBuffer> dex, String name, ClassLoader loader) throws IOException {
    try {
      for (ByteBuffer b : dex) {
        String wrong = wrongWith(b);
        if (wrong != null) throw new IOException("Failed to open dex file '" + name + "': " + wrong);
      }
      Opened opened = new Opened(dex, name);
      if (loader != null) opened.classes(loader);
      return opened;
    } catch (RuntimeException e) {
      throw new IOException("Failed to open dex file '" + name + "': " + e, e);
    }
  }

  /** What is wrong with a DEX file's header or where it says its tables are, or null. */
  private static String wrongWith(ByteBuffer dex) {
    ByteBuffer d = dex.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN);
    long size = d.limit();
    if (size < 0x70) return "shorter than a header";
    if (d.get(0) != 'd' || d.get(1) != 'e' || d.get(2) != 'x' || d.get(3) != '\n' || d.get(7) != 0) return "bad magic";
    if (d.getInt(0x28) != 0x12345678) return "bad endian tag";
    if (Integer.toUnsignedLong(d.getInt(0x24)) < 0x70) return "bad header size";
    long fileSize = Integer.toUnsignedLong(d.getInt(0x20));
    if (fileSize > size) return "the header says " + fileSize + " bytes, the file has " + size;
    // {offset of the count, offset of the table's offset, bytes an item}: strings, types, protos, fields, methods, classes
    int[][] tables = {{0x38, 0x3c, 4}, {0x40, 0x44, 4}, {0x48, 0x4c, 12}, {0x50, 0x54, 8}, {0x58, 0x5c, 8}, {0x60, 0x64, 32}};
    for (int[] t : tables) {
      long count = Integer.toUnsignedLong(d.getInt(t[0])), at = Integer.toUnsignedLong(d.getInt(t[1]));
      if (count != 0 && at + count * t[2] > size) return "a table ends after the file";
    }
    if (Integer.toUnsignedLong(d.getInt(0x34)) + 4 > size) return "the map is after the file";
    return null;
  }

  /** Off the heap: a DEX file can be tens of MB, and it is read for as long as its loader lives. */
  private static ByteBuffer direct(byte[] bytes, int from, int length) {
    ByteBuffer b = ByteBuffer.allocateDirect(length);
    b.put(bytes, from, length);
    b.flip();
    return b;
  }

  /**
   * Whether the file is the app's APK, its test APK or one of its splits: the system's files on a device, which an app
   * can read (class path scanners open them as a DexFile) and never write. Here they are the user's files, writable.
   */
  private static boolean installedApk(String sourceName) {
    List<Path> apks = new ArrayList<>(Splits.splitPaths());
    for (String property : new String[] {"apksim.apk", "apksim.testApk"}) {
      String apk = System.getProperty(property);
      if (apk != null) apks.add(Path.of(apk));
    }
    Path source = Path.of(sourceName);
    for (Path apk : apks) {
      try {
        if (Files.isSameFile(apk, source)) return true;
      } catch (IOException e) {
        // not there: not it
      }
    }
    return false;
  }

  /**
   * What ART's access(W_OK) says for the app's own files on a device: whether the mode has a write bit. Not whether
   * this process may write, which is always yes for root (a container), read-only file or not.
   */
  private static boolean writable(Path file) {
    try {
      for (java.nio.file.attribute.PosixFilePermission p : Files.getPosixFilePermissions(file)) {
        switch (p) {
          case OWNER_WRITE, GROUP_WRITE, OTHERS_WRITE -> {
            return true;
          }
          default -> {
          }
        }
      }
      return false;
    } catch (IOException | UnsupportedOperationException e) {
      return Files.isWritable(file);
    }
  }

  /** Whether the app's own loader (what {@code Context.getClassLoader()} is here) is among the loader's parents. */
  private static boolean reachesApp(ClassLoader loader) {
    for (ClassLoader l = loader.getParent(); l != null; l = l.getParent()) {
      if (l == SYSTEM) return true;
    }
    return false;
  }

  /**
   * The platform's class of that name, or null: what Android's boot class loader would answer. Here the JDK's classes,
   * the framework's, and apksim's own with Robolectric's, which translated code and the framework call into. Not the
   * app's or its test APK's, and not the libraries the runtime runs on (ASM, Bouncy Castle, ICU4J, JUnit...): no
   * device has those, and a plugin that brings its own copy must get its own.
   */
  static Class<?> platformClass(String name) {
    try {
      return ClassLoader.getPlatformClassLoader().loadClass(name);
    } catch (ClassNotFoundException e) {
      // not the JDK's
    }
    if (AppClasses.installedHas(name.replace('.', '/'))) return null;
    Class<?> found;
    try {
      found = Class.forName(name, false, SYSTEM);
    } catch (ClassNotFoundException | LinkageError e) {
      return null;
    }
    if (name.startsWith("dev.apksim.") || name.startsWith("org.robolectric.")) return found;
    String jar = jarOf(found);
    // (A class whose jar cannot be told is taken for the platform's, as all of the class path was before.)
    return jar == null || Jars.FRAMEWORK == null || jar.equals(Jars.FRAMEWORK) || jar.equals(Jars.RUNTIME) ? found : null;
  }

  /** The jars a device's boot class path stands for here, found when a loader first needs them. */
  private static final class Jars {
    static final String FRAMEWORK = jarOf(android.app.Activity.class), RUNTIME = jarOf(DexLoading.class);
  }

  private static String jarOf(Class<?> c) {
    java.security.CodeSource source = c.getProtectionDomain().getCodeSource();
    return source == null || source.getLocation() == null ? null : source.getLocation().toString();
  }

  private static final Method DEFINE, FIND_LOADED, FIND_CLASS, FIND_RESOURCE, FIND_RESOURCES;

  static {
    try {
      DEFINE = ClassLoader.class.getDeclaredMethod("defineClass", String.class, byte[].class, int.class, int.class);
      FIND_LOADED = ClassLoader.class.getDeclaredMethod("findLoadedClass", String.class);
      FIND_CLASS = ClassLoader.class.getDeclaredMethod("findClass", String.class);
      FIND_RESOURCE = ClassLoader.class.getDeclaredMethod("findResource", String.class);
      FIND_RESOURCES = ClassLoader.class.getDeclaredMethod("findResources", String.class);
      for (Method m : new Method[] {DEFINE, FIND_LOADED, FIND_CLASS, FIND_RESOURCE, FIND_RESOURCES}) m.setAccessible(true);
    } catch (ReflectiveOperationException e) {
      throw new ExceptionInInitializerError(e);
    }
  }

  /** Calls one of ClassLoader's protected methods on the app's loader, with what it throws. */
  @SuppressWarnings("unchecked")
  private static <T, X extends Throwable> T call(Method m, ClassLoader loader, Object... args) throws X {
    try {
      return (T) m.invoke(loader, args);
    } catch (InvocationTargetException e) {
      throw (X) e.getCause();
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
  }

  @Implements(className = "dalvik.system.DexFile")
  public static class ShadowSimDexFile extends org.robolectric.shadows.ShadowDexFile {
    @Implementation
    protected static Object openDexFileNative(String sourceName, String outputName, int flags, ClassLoader loader,
        @ClassName("[Ldalvik.system.DexPathList$Element;") Object elements) throws IOException {
      if (isReadOnlyJavaDclEnforced() && !installedApk(sourceName) && writable(Path.of(sourceName))) {
        throw new SecurityException("Writable dex file '" + sourceName + "' is not allowed.");
      }
      return open(sourceName, loader);
    }

    /**
     * Android 14, for apps that target it: ART refuses a file the app could still change. The compat change
     * ENFORCE_READ_ONLY_JAVA_DCL, answered for the app's target as every other one is ({@link CompatShadows}).
     */
    @Implementation
    protected static boolean isReadOnlyJavaDclEnforced() {
      return android.compat.Compatibility.isChangeEnabled(218865702L);
    }

    @Implementation
    protected static Object openInMemoryDexFilesNative(ByteBuffer[] bufs, byte[][] arrays, int[] starts, int[] ends,
        ClassLoader loader, @ClassName("[Ldalvik.system.DexPathList$Element;") Object elements) throws IOException {
      // Copies, as ART takes: the app may reuse its buffers.
      List<ByteBuffer> dex = new ArrayList<>(bufs.length);
      for (int i = 0; i < bufs.length; i++) {
        int length = ends[i] - starts[i];
        if (arrays[i] != null) {
          dex.add(direct(arrays[i], bufs[i].arrayOffset() + starts[i], length));
        } else {
          ByteBuffer from = bufs[i].duplicate();
          from.limit(ends[i]).position(starts[i]);
          ByteBuffer copy = ByteBuffer.allocateDirect(length);
          copy.put(from);
          copy.flip();
          dex.add(copy);
        }
      }
      return opened(dex, "InMemoryDexFile", loader);
    }

    @Implementation
    protected static Class<?> defineClassNative(String name, ClassLoader loader, Object cookie, dalvik.system.DexFile dexFile)
        throws ClassNotFoundException, NoClassDefFoundError {
      if (!(cookie instanceof Opened opened) || loader == null) return null;
      String binary = name.replace('/', '.');
      // A loader that does not lead to the app's asks the boot class loader first on a device, which has the platform.
      // Here its last parent is the JDK's, which has none of the framework: answer for it.
      if (!reachesApp(loader)) {
        Class<?> platform = platformClass(binary);
        if (platform != null) return platform;
      }
      byte[] bytes = opened.classes(loader).translate(binary.replace('.', '/'));
      if (bytes == null) return null;
      try {
        return DexLoading.<Class<?>, LinkageError>call(DEFINE, loader, binary, bytes, 0, bytes.length);
      } catch (LinkageError e) {
        // Defined meanwhile (DexFile.loadClass from two threads, with no lock of the loader's).
        Class<?> loaded = DexLoading.<Class<?>, RuntimeException>call(FIND_LOADED, loader, binary);
        if (loaded != null) return loaded;
        throw e;
      }
    }

    @Implementation
    protected static String[] getClassNameList(Object cookie) {
      return cookie instanceof Opened opened ? opened.classNames() : new String[0];
    }

    @Implementation
    protected static boolean closeDexFile(Object cookie) {
      return true;
    }

    @Implementation
    protected static long getStaticSizeOfDexFile(Object cookie) {
      return cookie instanceof Opened opened ? opened.size() : 0;
    }
  }

  /**
   * DelegateLastClassLoader asks the boot class loader first by way of {@code Object.class.getClassLoader()}, which is
   * null on a JVM. The same order here: the platform, the loader's own files, then its parent.
   */
  @Implements(className = "dalvik.system.DelegateLastClassLoader")
  public static class ShadowSimDelegateLastClassLoader {
    @RealObject private ClassLoader self;

    @Implementation
    protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
      // The loader's own lock, as ClassLoader.loadClass takes it for a loader that is not parallel capable.
      synchronized (self) {
        Class<?> loaded = DexLoading.<Class<?>, RuntimeException>call(FIND_LOADED, self, name);
        if (loaded != null) return loaded;
        Class<?> platform = platformClass(name);
        if (platform != null) return platform;
        ClassNotFoundException fromOwnFiles;
        try {
          return DexLoading.<Class<?>, ClassNotFoundException>call(FIND_CLASS, self, name);
        } catch (ClassNotFoundException e) {
          fromOwnFiles = e;
        }
        ClassLoader parent = self.getParent();
        if (parent == null) throw fromOwnFiles;
        try {
          return parent.loadClass(name);
        } catch (ClassNotFoundException e) {
          throw fromOwnFiles;
        }
      }
    }

    @Implementation
    protected URL getResource(String name) {
      URL url = ClassLoader.getPlatformClassLoader().getResource(name);
      if (url == null) url = DexLoading.<URL, RuntimeException>call(FIND_RESOURCE, self, name);
      if (url == null && delegatesResources() && self.getParent() != null) url = self.getParent().getResource(name);
      return url;
    }

    @Implementation
    protected Enumeration<URL> getResources(String name) throws IOException {
      List<URL> all = new ArrayList<>(Collections.list(ClassLoader.getPlatformClassLoader().getResources(name)));
      all.addAll(Collections.list(DexLoading.<Enumeration<URL>, IOException>call(FIND_RESOURCES, self, name)));
      if (delegatesResources() && self.getParent() != null) all.addAll(Collections.list(self.getParent().getResources(name)));
      return Collections.enumeration(all);
    }

    /** The constructor's delegateResourceLoading (true unless the app said otherwise): whether the parent is asked at all. */
    private boolean delegatesResources() {
      try {
        java.lang.reflect.Field f = self.getClass().getDeclaredField("delegateResourceLoading");
        f.setAccessible(true);
        return f.getBoolean(self);
      } catch (ReflectiveOperationException e) {
        return true;
      }
    }
  }

  /**
   * Java resources of an APK or jar on a loader's path ({@code getResource}, {@code getResourceAsStream}). libcore's
   * handler opens the archive with a JarFile constructor only Android has; this one reads it with the JDK's and hands
   * out the JDK's own jar: URLs, which have the form a device's have (jar:file:/path/plugin.apk!/a/b.txt).
   */
  @Implements(className = "libcore.io.ClassPathURLStreamHandler", isInAndroidSdk = false)
  public static class ShadowSimClassPathUrls {
    private File file;
    private ZipFile zip;

    @Implementation
    protected void __constructor__(String jarFileName) throws IOException {
      file = new File(jarFileName);
      zip = new ZipFile(file);
    }

    @Implementation
    protected void __constructor__(String jarFileName, boolean enableZipPathValidator) throws IOException {
      __constructor__(jarFileName);
    }

    @Implementation
    protected URL getEntryUrlOrNull(String entryName) {
      if (zip == null || zip.getEntry(entryName) == null) return null;
      try {
        // The entry's name as a URI path, so a '#' or a space in it survives.
        String entry = new java.net.URI(null, null, "/" + entryName, null).getRawPath();
        return new URL("jar:" + file.toURI() + "!" + entry);
      } catch (java.net.URISyntaxException | java.net.MalformedURLException e) {
        return null;
      }
    }

    @Implementation
    protected boolean isEntryStored(String entryName) {
      ZipEntry e = zip == null ? null : zip.getEntry(entryName);
      return e != null && e.getMethod() == ZipEntry.STORED;
    }

    @Implementation
    protected void close() throws IOException {
      if (zip != null) zip.close();
    }
  }
}
