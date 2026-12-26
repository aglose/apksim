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
 * <p>The app's own loader, and files an app puts on its path, are {@link AppLoader}'s; the loader
 * {@code ClassLoader.getSystemClassLoader()} gives the app is {@link SystemLoader}. Loaded classes are kept between
 * launches ({@link ClassCache#atRunTime}). Not done: what ART's verifier would refuse beyond a file's header, tables and
 * checksum; a file opened for a loader is freed with the loader, whatever is closed before.
 */
final class DexLoading {
  static {
    ElfLoader.installSystemLibraryPath();
  }

  private DexLoading() {}

  private static final ClassLoader SYSTEM = ClassLoader.getSystemClassLoader();

  /** What a {@code dalvik.system.DexFile} holds as its cookie: the DEX files of one path element, or of one loader's buffers. */
  static final class Opened {
    /** The logical DEX files, each a view of the bytes with its header at the position; null until read, and once closed. */
    private List<ByteBuffer> dex;
    /** The bytes as they were mapped or allocated, to free. */
    private List<ByteBuffer> whole;
    private final String name;
    private final boolean cached;
    private boolean closed;
    /** The translations by the loader that defines them: nearly always one, the loader that opened the file. */
    private final Map<ClassLoader, AppClasses> byLoader = new WeakHashMap<>();

    private Opened(List<ByteBuffer> whole, List<ByteBuffer> dex, String name, boolean cached) {
      this.whole = whole;
      this.dex = dex;
      this.name = name;
      this.cached = cached;
    }

    /** The app's own APK on its own loader's path: read only if something asks, which the loader itself never does. */
    static Opened later(String name) {
      return new Opened(null, null, name, true);
    }

    private List<ByteBuffer> dex() {
      if (dex == null && !closed) {
        try {
          whole = read(name);
          dex = logicalFiles(whole, name);
        } catch (IOException e) {
          throw new java.io.UncheckedIOException(e);
        }
      }
      return dex;
    }

    /** The files' classes for that loader, or null: closed. */
    synchronized AppClasses classes(ClassLoader loader) {
      if (closed) return null;
      AppClasses c = byLoader.get(loader);
      if (c == null) {
        if (loader != SYSTEM) Natives.otherLoaders = true;
        // Each loader gets buffers of its own: a DEX reader keeps a position of its own, the bytes are shared.
        List<ByteBuffer> views = new ArrayList<>(dex().size());
        for (ByteBuffer b : dex) views.add(b.duplicate());
        byLoader.put(loader, c = AppClasses.loadedAtRunTime(views, loader, cached));
      }
      return c;
    }

    /** Every class of the files, "a.b.C", in the files' order. */
    synchronized String[] classNames() {
      if (closed) return new String[0];
      List<String> out = new ArrayList<>();
      for (ByteBuffer b : dex()) {
        dev.apksim.dex.DexFile d = new dev.apksim.dex.DexFile(b.duplicate());
        for (int i = 0; i < d.classDefsSize; i++) {
          String type = d.className(i);
          out.add(type.substring(1, type.length() - 1).replace('/', '.'));
        }
      }
      return out.toArray(new String[0]);
    }

    synchronized long size() {
      long n = 0;
      if (!closed && dex() != null) for (ByteBuffer b : whole) n += b.capacity();
      return n;
    }

    /**
     * Frees the bytes, which HotSpot does not count towards collecting (an APK a class path scanner opens is tens of
     * MB), unless a loader has read them: its classes go on being translated from them, and the bytes go with the
     * loader. True when nothing holds them any more, as ART answers for a file no class was loaded from. Every other
     * reader holds this lock for as long as it reads.
     */
    synchronized boolean close() {
      if (closed) return true;
      if (!byLoader.isEmpty()) return false;
      closed = true;
      List<ByteBuffer> buffers = whole;
      whole = dex = null;
      // These are the buffers allocated or mapped here: no view of them is left, and none was handed out.
      if (buffers != null) for (ByteBuffer b : buffers) DirectBuffers.free(b);
      return true;
    }

    @Override
    public String toString() {
      return name;
    }
  }

  /** The DEX files of an APK or jar (classes.dex, classes2.dex, ... up to the first missing number, as ART reads them) or the file itself. */
  private static List<ByteBuffer> read(String sourceName) throws IOException {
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
    return dex;
  }

  /** The logical DEX files in these, or the IOException ART has for a file it cannot read. */
  private static List<ByteBuffer> logicalFiles(List<ByteBuffer> whole, String name) throws IOException {
    List<ByteBuffer> out = new ArrayList<>(whole.size());
    for (ByteBuffer b : whole) {
      String wrong;
      try {
        wrong = split(b, out);
      } catch (RuntimeException e) {
        throw new IOException("Failed to open dex file '" + name + "': " + e, e);
      }
      if (wrong != null) throw new IOException("Failed to open dex file '" + name + "': " + wrong);
    }
    return out;
  }

  /**
   * The files as a cookie, or the IOException ART has for a file it cannot read, which a loader's path passes over
   * (a download cut short, a file that is not DEX after its first bytes). With the loader that opens them, they are
   * its files from here on: a path's files are asked about each other's classes ({@link AppClasses#loadedAtRunTime}).
   */
  private static Opened opened(List<ByteBuffer> whole, String name, ClassLoader loader, boolean cached) throws IOException {
    try {
      Opened opened = new Opened(whole, logicalFiles(whole, name), name, cached);
      if (loader != null) opened.classes(loader);
      return opened;
    } catch (RuntimeException e) {
      throw new IOException("Failed to open dex file '" + name + "': " + e, e);
    }
  }

  /**
   * Adds the logical DEX files in {@code whole} to {@code out}, each a view with its header at the position; what is
   * wrong with one, or null. Up to version 040 a file is one; a container (version 041) is several, one behind the
   * other, each {@code file_size} long and with offsets that all count from the container's start.
   */
  private static String split(ByteBuffer whole, List<ByteBuffer> out) {
    ByteBuffer d = whole.duplicate().order(java.nio.ByteOrder.LITTLE_ENDIAN);
    d.clear();
    for (int at = 0; ; ) {
      String wrong = wrongWith(d, at);
      if (wrong != null) return wrong;
      ByteBuffer one = whole.duplicate().clear().position(at);
      out.add(one);
      if (version(d, at) < CONTAINER) return null;
      long next = at + Integer.toUnsignedLong(d.getInt(at + 0x20));
      if (next >= Integer.toUnsignedLong(d.getInt(at + 0x70))) return null;
      at = (int) next;
    }
  }

  private static final int CONTAINER = 41;

  private static int version(ByteBuffer d, int at) {
    int v = 0;
    for (int i = 4; i < 7; i++) {
      int digit = d.get(at + i) - '0';
      if (digit < 0 || digit > 9) return -1;
      v = v * 10 + digit;
    }
    return v;
  }

  /** What is wrong with a logical DEX file's header, where it says its tables are, or its checksum; or null. */
  private static String wrongWith(ByteBuffer d, int at) {
    long limit = d.limit();
    if (limit - at < 0x70) return "shorter than a header";
    if (d.get(at) != 'd' || d.get(at + 1) != 'e' || d.get(at + 2) != 'x' || d.get(at + 3) != '\n' || d.get(at + 7) != 0) return "bad magic";
    int ver = version(d, at);
    if (ver < 35 || ver > CONTAINER) return "unsupported version";
    if (d.getInt(at + 0x28) != 0x12345678) return "bad endian tag";
    boolean container = ver >= CONTAINER;
    int header = container ? 0x78 : 0x70;
    if (Integer.toUnsignedLong(d.getInt(at + 0x24)) < header) return "bad header size";
    long size = Integer.toUnsignedLong(d.getInt(at + 0x20));
    if (size < header) return "bad file size (" + size + ")";
    if (size > limit - at) return "the header says " + size + " bytes, the file has " + (limit - at);
    if (container) {
      if (limit - at < header) return "shorter than a header";
      long all = Integer.toUnsignedLong(d.getInt(at + 0x70));
      if (all > limit) return "the header says a container of " + all + " bytes, the file has " + limit;
      if (at + size > all) return "a file ends after its container";
      if (d.getInt(at + 0x74) != at) return "bad header offset";
      limit = all;
    }
    // {offset of the count, offset of the table's offset, bytes an item}: strings, types, protos, fields, methods, classes
    int[][] tables = {{0x38, 0x3c, 4}, {0x40, 0x44, 4}, {0x48, 0x4c, 12}, {0x50, 0x54, 8}, {0x58, 0x5c, 8}, {0x60, 0x64, 32}};
    for (int[] t : tables) {
      long count = Integer.toUnsignedLong(d.getInt(at + t[0])), from = Integer.toUnsignedLong(d.getInt(at + t[1]));
      if (count != 0 && from + count * t[2] > limit) return "a table ends after the file";
    }
    if (Integer.toUnsignedLong(d.getInt(at + 0x34)) + 4 > limit) return "the map is after the file";
    // Adler-32 of all but the magic and itself. For a v041 container's first section, accept either the section's
    // own range or the whole container.
    java.util.zip.Adler32 sum = new java.util.zip.Adler32();
    sum.update(d.duplicate().limit((int) (at + size)).position(at + 12));
    int said = d.getInt(at + 8);
    if ((int) sum.getValue() == said) return null;
    if (container && at == 0 && limit > size) {
      sum.reset();
      sum.update(d.duplicate().limit((int) limit).position(12));
      if ((int) sum.getValue() == said) return null;
    }
    return String.format("Bad checksum (%08x, expected %08x)", (int) sum.getValue(), said);
  }

  /** Off the heap: a DEX file can be tens of MB, and it is read for as long as its loader lives. */
  private static ByteBuffer direct(byte[] bytes, int from, int length) {
    ByteBuffer b = ByteBuffer.allocateDirect(length);
    b.put(bytes, from, length);
    b.flip();
    return b;
  }

  /**
   * Whether the file is the app's APK, its test APK, one of its splits, or the tile host or renderer ({@link WearTiles}): the
   * system's files on a device, which an app can read (class path scanners open them as a DexFile) and never write. Here they
   * are the user's files, writable.
   */
  private static boolean installedApk(String sourceName) {
    List<Path> apks = new ArrayList<>(Splits.splitPaths());
    for (String property : new String[] {"apksim.apk", "apksim.testApk", "apksim.tileHost", "apksim.tileRenderer"}) {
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

  /** Whether the loader of the app's classes is among the loader's parents ({@link AppLoader} has it for one). */
  private static boolean reachesApp(ClassLoader loader) {
    for (ClassLoader l = loader.getParent(); l != null; l = l.getParent()) {
      if (l == SYSTEM) return true;
    }
    return false;
  }

  /**
   * The platform's class of that name, or null: what Android's boot class loader would answer. Here the JDK's classes,
   * the framework's, and apksim's own with Robolectric's, which translated code and the framework call into. Not the
   * app's or its test APK's, and not the libraries the runtime runs on (ASM, ICU4J, JUnit...): no
   * device has those, and a plugin that brings its own copy must get its own.
   */
  static Class<?> platformClass(String name) {
    name = name.replace('/', '.');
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

  private static final Method DEFINE, FIND_RESOURCE, FIND_RESOURCES;
  static final Method FIND_LOADED, FIND_CLASS;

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
  static <T, X extends Throwable> T call(Method m, ClassLoader loader, Object... args) throws X {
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
    @RealObject private dalvik.system.DexFile self;

    /** A path's message for a class it lacks names its files; one from memory prints its cookie there, as a long[]. */
    @Implementation
    @Override
    public String toString() {
      String name = self.getName();
      return name != null ? name : "InMemoryDexFile[cookie=[0, " + System.identityHashCode(self) + "]]";
    }

    @Implementation
    protected static Object openDexFileNative(String sourceName, String outputName, int flags, ClassLoader loader,
        @ClassName("[Ldalvik.system.DexPathList$Element;") Object elements) throws IOException {
      if (AppLoader.making()) return Opened.later(sourceName);
      if (isReadOnlyJavaDclEnforced() && !installedApk(sourceName) && writable(Path.of(sourceName))) {
        throw new SecurityException("Writable dex file '" + sourceName + "' is not allowed.");
      }
      return opened(read(sourceName), sourceName, loader, true);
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
      long bytes = 0;
      for (ByteBuffer b : dex) bytes += b.capacity();
      return opened(dex, "InMemoryDexFile", loader, bytes >= KEPT_FROM_MEMORY);
    }

    @Implementation
    protected static Class<?> defineClassNative(String name, ClassLoader loader, Object cookie, dalvik.system.DexFile dexFile)
        throws ClassNotFoundException, NoClassDefFoundError {
      if (!(cookie instanceof Opened opened) || loader == null) return null;
      String binary = name.replace('/', '.');
      if (AppLoader.hasOnPath(loader, opened)) {
        // The app's path is the JVM's application loader's here (AppLoader): a class of it is that one's.
        try {
          return Class.forName(binary, false, SYSTEM);
        } catch (ClassNotFoundException e) {
          return null;
        }
      }
      AppClasses classes = opened.classes(loader);
      byte[] bytes = classes == null ? null : classes.translate(binary.replace('.', '/'));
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
      return !(cookie instanceof Opened opened) || opened.close();
    }

    /** No odex or vdex file beside it: libcore then asks for the file to be verified in the background, which is nothing here. */
    @Implementation
    protected static boolean isBackedByOatFile(Object cookie) {
      return false;
    }

    @Implementation
    protected static void verifyInBackgroundNative(Object cookie, ClassLoader loader) {}

    @Implementation
    protected static long getStaticSizeOfDexFile(Object cookie) {
      return cookie instanceof Opened opened ? opened.size() : 0;
    }
  }

  /**
   * The least DEX code from memory worth keeping translated: less is mostly a class or two a library has just written
   * (dexmaker's), another one at each run, and would leave a file behind each time.
   */
  private static final int KEPT_FROM_MEMORY = 64 << 10;

  /**
   * A loader that does not lead to the app's asks the boot class loader first on a device, which has the platform. Here
   * its last parent is the JDK's, which has none of the framework: answer for it.
   */
  @Implements(className = "dalvik.system.BaseDexClassLoader")
  public static class ShadowSimBaseDexClassLoader {
    @RealObject private dalvik.system.BaseDexClassLoader self;

    @Implementation
    protected Class<?> findClass(String name) throws ClassNotFoundException {
      if (!reachesApp(self)) {
        Class<?> platform = platformClass(name);
        if (platform != null) return platform;
      }
      return org.robolectric.util.reflector.Reflector.reflector(BaseDexClassLoaderReflector.class, self).findClass(name);
    }
  }

  @org.robolectric.util.reflector.ForType(dalvik.system.BaseDexClassLoader.class)
  interface BaseDexClassLoaderReflector {
    @org.robolectric.util.reflector.Direct
    Class<?> findClass(String name) throws ClassNotFoundException;
  }

  /** A loader's library path: {@code System.mapLibraryName} in libcore's own code is the JDK's here, "libNAME.dylib" on a Mac. */
  @Implements(className = "dalvik.system.DexPathList", isInAndroidSdk = false)
  public static class ShadowSimDexPathList {
    @RealObject private Object self;

    @Implementation
    public String findLibrary(String libraryName) {
      String file = Natives.mapLibraryName(libraryName);
      try {
        for (Object element : (Object[]) Libraries.ELEMENTS.get(self)) {
          String path = (String) Libraries.FIND.invoke(element, file);
          if (path != null) return path;
        }
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException(e);
      }
      return null;
    }
  }

  private static final class Libraries {
    static final java.lang.reflect.Field ELEMENTS;
    static final Method FIND, OF_LOADER;

    static {
      try {
        ELEMENTS = Class.forName("dalvik.system.DexPathList", false, SYSTEM).getDeclaredField("nativeLibraryPathElements");
        FIND = Class.forName("dalvik.system.DexPathList$NativeLibraryElement", false, SYSTEM).getMethod("findNativeLibrary", String.class);
        OF_LOADER = ClassLoader.class.getDeclaredMethod("findLibrary", String.class);
        ELEMENTS.setAccessible(true);
        FIND.setAccessible(true);
        OF_LOADER.setAccessible(true);
      } catch (ReflectiveOperationException e) {
        throw new ExceptionInInitializerError(e);
      }
    }
  }

  /** {@code loader.findLibrary(name)}, protected for a loader of the app's own class: a file's path, or null. */
  static String findLibrary(ClassLoader loader, String name) {
    return DexLoading.<String, RuntimeException>call(Libraries.OF_LOADER, loader, name);
  }

  /**
   * DelegateLastClassLoader asks the boot class loader first by way of {@code Object.class.getClassLoader()}, which is
   * null on a JVM. The same order here: the platform, the loader's own files, then its parent.
   */
  @Implements(className = "dalvik.system.DelegateLastClassLoader")
  public static class ShadowSimDelegateLastClassLoader extends ShadowSimBaseDexClassLoader {
    @RealObject private ClassLoader self;

    @Implementation
    protected Class<?> loadClass(String name, boolean resolve) throws ClassNotFoundException {
      // The loader's own lock, as ClassLoader.loadClass takes it for a loader that is not parallel capable.
      synchronized (self) {
        Class<?> loaded = DexLoading.<Class<?>, RuntimeException>call(FIND_LOADED, self, name.replace('/', '.'));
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
          return JniNames.load(parent, name);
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
