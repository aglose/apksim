package dev.apksim;

import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.net.URI;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.MappedByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.StandardOpenOption;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.jar.JarFile;
import java.util.zip.DataFormatException;
import java.util.zip.Inflater;
import java.util.zip.ZipEntry;

/**
 * Replaces {@code URLClassPath$JarLoader} entries on the application class loader with read-only memory-mapped ZIP
 * readers ({@code URLClassPath$Loader} with a custom {@link URLStreamHandler}).
 *
 * <p>Each JDK {@link JarFile} retains its full central directory ({@code ZipFile$Source.cen}), entry offset table
 * ({@code entries}), and hash table ({@code table}) on the Java heap (~7.4 MB for {@code android-all-flat.jar} alone,
 * ~9.9 MB across the class path) plus native zlib inflater caches. Because {@link AppClasses} appends its {@code apksim:}
 * URL at the end of {@code URLClassPath}, every app class lookup walks the class-path jars first.
 *
 * <p>To keep warm launches fast, {@code android-all-flat.jar} stays its own {@link MappedGroup} (preserving its exact
 * {@code file:/.../android-all-flat.jar} {@code CodeSource}) and the remaining library jars are merged into one
 * {@link MappedGroup} (splitting only if two jars share a {@code META-INF/services/} file), shrinking
 * {@code URLClassPath.loaders} from ~37 entries to ~3. Each group's compact open-addressed CEN hash table (~0.8 MB
 * total) is pre-built during {@link Standby#await()} off the launch path, and dropped on idle trim ({@link #trimIdle}).
 *
 * <p>Installed only in single-threaded {@link Standby#await()} (never while app threads run, and never during
 * {@code -XX:AOTMode=record} training). Disable with {@code APKSIM_MAPPED_CLASS_PATH=0} (standbys/warm launches) or
 * {@code -Dapksim.mappedClassPath=false} (cold).
 */
final class MappedClassPath {
  private static final boolean ON =
      !"false".equals(System.getProperty("apksim.mappedClassPath"))
          && !"0".equals(System.getenv("APKSIM_MAPPED_CLASS_PATH"));
  private static final int LOCAL_SIG = 0x04034b50;
  private static final int CEN_SIG = 0x02014b50;
  private static final int EOCD_SIG = 0x06054b50;
  private static final int ZIP64_LOCATOR_SIG = 0x07064b50;
  private static final int ZIP64_EOCD_SIG = 0x06064b50;
  private static final int RUNTIME_VERSION = Runtime.version().feature();

  private static final FileNotFoundException NOT_FOUND = new FileNotFoundException() {
    @Override
    public synchronized Throwable fillInStackTrace() {
      return this;
    }
  };

  /** Zero-allocation connection returned on misses so URLClassPath$Loader does not allocate a URLConnection per miss. */
  private static final URLConnection MISS_CONNECTION = new URLConnection(null) {
    @Override
    public void connect() throws IOException {
      throw NOT_FOUND;
    }

    @Override
    public InputStream getInputStream() throws IOException {
      throw NOT_FOUND;
    }
  };

  private static final AtomicBoolean INSTALLED = new AtomicBoolean();
  private static volatile List<MappedGroup> groups = List.of();

  private MappedClassPath() {}

  /**
   * Swaps class-path {@code JarLoader}s (except {@code apksim.jar}) for mapped readers. Must only be called while
   * single-threaded (in {@link Standby#await()}), since {@code URLClassPath.getResource} iterates {@code loaders}
   * without holding {@code ucp}'s monitor; closes old {@link JarFile}s immediately and pre-builds the compact CEN
   * indices off the launch critical path.
   */
  @SuppressWarnings("unchecked")
  static void install(boolean closeExisting) {
    if (!ON) return;
    if (!INSTALLED.compareAndSet(false, true)) return;
    try {
      // Ensure apksim.jar (index 0 on the class path) is already opened into ucp.loaders on cold launches where
      // app.aot loaded Main without opening URLClassPath yet; otherwise it sits at the head of unopenedUrls.
      ClassLoader.getSystemResource("dev/apksim/Main.class");
      ClassLoader app = ClassLoader.getSystemClassLoader();
      Field ucpField = findField(app.getClass(), "ucp");
      if (ucpField == null) return;
      ucpField.setAccessible(true);
      Object ucp = ucpField.get(app);
      if (ucp == null) return;

      Class<?> ucpClass = ucp.getClass();
      Field loadersField = ucpClass.getDeclaredField("loaders");
      Field lmapField = ucpClass.getDeclaredField("lmap");
      Field unopenedField = ucpClass.getDeclaredField("unopenedUrls");
      loadersField.setAccessible(true);
      lmapField.setAccessible(true);
      unopenedField.setAccessible(true);

      Class<?> loaderClass = Class.forName("jdk.internal.loader.URLClassPath$Loader");
      Constructor<?> loaderCtor = loaderClass.getDeclaredConstructor(URL.class);
      loaderCtor.setAccessible(true);

      Class<?> jarLoaderClass = Class.forName("jdk.internal.loader.URLClassPath$JarLoader");
      Field csuField = jarLoaderClass.getDeclaredField("csu");
      Field jarField = jarLoaderClass.getDeclaredField("jar");
      csuField.setAccessible(true);
      jarField.setAccessible(true);

      List<MappedGroup> installedGroups = new ArrayList<>();
      int closedCount = 0;
      int jarCount = 0;

      synchronized (ucp) {
        ArrayList<Object> loaders = (ArrayList<Object>) loadersField.get(ucp);
        HashMap<String, Object> lmap = (HashMap<String, Object>) lmapField.get(ucp);
        ArrayDeque<URL> unopened = (ArrayDeque<URL>) unopenedField.get(ucp);

        // Collect all items in exact classpath order: existing loaders followed by replaceable unopened jar URLs.
        List<Object> newLoaders = new ArrayList<>();
        List<File> pendingLibs = new ArrayList<>();
        List<String> pendingKeys = new ArrayList<>();
        List<JarFile> toClose = new ArrayList<>();

        for (Object loader : loaders) {
          if (jarLoaderClass.isInstance(loader)) {
            URL csu = (URL) csuField.get(loader);
            File file = replaceableJar(csu);
            if (file != null) {
              jarCount++;
              if (closeExisting) {
                JarFile jf = (JarFile) jarField.get(loader);
                if (jf != null) {
                  jarField.set(loader, null);
                  toClose.add(jf);
                }
              }
              if (keepSeparate(file)) {
                flushLibGroup(pendingLibs, pendingKeys, newLoaders, lmap, installedGroups, loaderCtor);
                MappedGroup mg = new MappedGroup(file.toURI(), List.of(file));
                Object rep = loaderCtor.newInstance(mg.baseUrl());
                newLoaders.add(rep);
                lmap.put(urlNoFragString(csu), rep);
                installedGroups.add(mg);
              } else {
                pendingLibs.add(file);
                pendingKeys.add(urlNoFragString(csu));
              }
              continue;
            }
          }
          flushLibGroup(pendingLibs, pendingKeys, newLoaders, lmap, installedGroups, loaderCtor);
          newLoaders.add(loader);
        }

        List<URL> keptUnopened = new ArrayList<>();
        while (!unopened.isEmpty()) {
          URL next = unopened.pollFirst();
          File file = replaceableJar(next);
          if (file == null) {
            keptUnopened.add(next);
            continue;
          }
          String key = urlNoFragString(next);
          if (lmap.containsKey(key)) continue;
          jarCount++;
          if (keepSeparate(file)) {
            flushLibGroup(pendingLibs, pendingKeys, newLoaders, lmap, installedGroups, loaderCtor);
            MappedGroup mg = new MappedGroup(file.toURI(), List.of(file));
            Object rep = loaderCtor.newInstance(mg.baseUrl());
            newLoaders.add(rep);
            lmap.put(key, rep);
            installedGroups.add(mg);
          } else {
            pendingLibs.add(file);
            pendingKeys.add(key);
          }
        }
        flushLibGroup(pendingLibs, pendingKeys, newLoaders, lmap, installedGroups, loaderCtor);
        for (URL u : keptUnopened) unopened.addLast(u);

        loaders.clear();
        loaders.addAll(newLoaders);

        for (JarFile jf : toClose) {
          try {
            jf.close();
            closedCount++;
          } catch (IOException ignored) {
          }
        }
      }

      groups = List.copyOf(installedGroups);
      int urlClosed = clearUrlJarCache(closeExisting);
      if (closeExisting) {
        // Pre-build the compact CEN indices on standby boot time so the first app class lookup pays 0 ms.
        for (MappedGroup g : groups) g.preindex();
      }
      if ("verbose".equals(System.getProperty("apksim.timing"))) {
        System.err.printf("[apksim] mapped class path: %d jars in %d groups (%d closed, %d url-cached cleared)%n",
            jarCount, groups.size(), closedCount, urlClosed);
      }
    } catch (Throwable t) {
      if ("verbose".equals(System.getProperty("apksim.timing"))) {
        System.err.println("[apksim] mapped class path skipped: " + t);
      }
    }
  }

  private static void flushLibGroup(List<File> files, List<String> keys, List<Object> newLoaders,
      HashMap<String, Object> lmap, List<MappedGroup> installedGroups, Constructor<?> loaderCtor) throws Exception {
    if (files.isEmpty()) return;
    // Keep any jar whose META-INF/services/ collides with an earlier jar in a separate group so getResources() sees both.
    List<File> chunk = new ArrayList<>();
    List<String> chunkKeys = new ArrayList<>();
    Set<String> seenServices = new HashSet<>();
    for (int i = 0; i < files.size(); i++) {
      File f = files.get(i);
      String k = keys.get(i);
      List<String> svcs = scanServices(f);
      boolean collision = false;
      for (String s : svcs) {
        if (seenServices.contains(s)) {
          collision = true;
          break;
        }
      }
      if (collision && !chunk.isEmpty()) {
        addGroup(chunk, chunkKeys, newLoaders, lmap, installedGroups, loaderCtor);
        chunk = new ArrayList<>();
        chunkKeys = new ArrayList<>();
        seenServices.clear();
      }
      chunk.add(f);
      chunkKeys.add(k);
      seenServices.addAll(svcs);
    }
    if (!chunk.isEmpty()) addGroup(chunk, chunkKeys, newLoaders, lmap, installedGroups, loaderCtor);
    files.clear();
    keys.clear();
  }

  private static void addGroup(List<File> chunk, List<String> chunkKeys, List<Object> newLoaders,
      HashMap<String, Object> lmap, List<MappedGroup> installedGroups, Constructor<?> loaderCtor) throws Exception {
    URI baseUri = chunk.size() == 1 ? chunk.get(0).toURI() : chunk.get(0).getParentFile().toURI();
    MappedGroup mg = new MappedGroup(baseUri, List.copyOf(chunk));
    Object rep = loaderCtor.newInstance(mg.baseUrl());
    newLoaders.add(rep);
    for (String k : chunkKeys) lmap.put(k, rep);
    installedGroups.add(mg);
  }

  /** Preserves android-all-flat.jar's exact file:/.../android-all-flat.jar CodeSource (InstallState, health.Store). */
  private static boolean keepSeparate(File file) {
    return file.getName().startsWith("android-all-");
  }

  /** Evicts any cached URLJarFiles on idle trim; keeps the compact pre-built CEN hash tables to avoid post-idle hitches. */
  static void trimIdle() {
    if (!ON) return;
    clearUrlJarCache(false);
  }

  /**
   * Evicts cached {@code URLJarFile}s from {@code sun.net.www.protocol.jar.JarFileFactory} (which otherwise retains
   * jars like {@code android-all-flat.jar} forever after any {@code jar:file:} resource read during boot).
   */
  @SuppressWarnings("unchecked")
  private static int clearUrlJarCache(boolean closeNow) {
    try {
      Class<?> factoryClass = Class.forName("sun.net.www.protocol.jar.JarFileFactory");
      Field instF = factoryClass.getDeclaredField("instance");
      Field fileCacheF = factoryClass.getDeclaredField("fileCache");
      Field urlCacheF = factoryClass.getDeclaredField("urlCache");
      instF.setAccessible(true);
      fileCacheF.setAccessible(true);
      urlCacheF.setAccessible(true);
      Object inst = instF.get(null);
      List<JarFile> evicted;
      synchronized (inst) {
        Map<?, JarFile> fc = (Map<?, JarFile>) fileCacheF.get(null);
        Map<?, ?> uc = (Map<?, ?>) urlCacheF.get(null);
        evicted = new ArrayList<>(fc.values());
        fc.clear();
        uc.clear();
      }
      if (closeNow) {
        for (JarFile jf : evicted) {
          try {
            jf.close();
          } catch (IOException ignored) {
          }
        }
      }
      return evicted.size();
    } catch (Throwable t) {
      return 0;
    }
  }

  private static File replaceableJar(URL u) {
    if (u == null || !"file".equals(u.getProtocol())) return null;
    try {
      File f = new File(u.toURI());
      String name = f.getName();
      if (!name.endsWith(".jar") || "apksim.jar".equals(name) || !f.isFile()) return null;
      return f;
    } catch (Exception e) {
      return null;
    }
  }

  private static Field findField(Class<?> cls, String name) {
    for (Class<?> c = cls; c != null; c = c.getSuperclass()) {
      try {
        return c.getDeclaredField(name);
      } catch (NoSuchFieldException ignored) {
      }
    }
    return null;
  }

  private static String urlNoFragString(URL url) {
    StringBuilder sb = new StringBuilder();
    String protocol = url.getProtocol();
    if (protocol != null) sb.append(protocol.toLowerCase(java.util.Locale.ROOT)).append("://");
    String host = url.getHost();
    if (host != null) {
      sb.append(host.toLowerCase(java.util.Locale.ROOT));
      int port = url.getPort();
      if (port == -1) port = url.getDefaultPort();
      if (port != -1) sb.append(':').append(port);
    }
    String file = url.getFile();
    if (file != null) sb.append(file);
    return sb.toString();
  }

  /** Package-private test hook: builds a pre-indexed mapped group over {@code files} and returns its base URL. */
  static URL openGroupForTest(List<File> files) throws IOException {
    URI base = files.size() == 1 ? files.get(0).toURI() : files.get(0).getParentFile().toURI();
    MappedGroup mg = new MappedGroup(base, List.copyOf(files));
    mg.preindex();
    return mg.baseUrl();
  }

  /** Fast CEN scan for META-INF/services/ entries in a jar (without opening a ZipFile). */
  static List<String> scanServices(File file) {
    List<String> out = new ArrayList<>();
    try {
      long size = file.length();
      if (size < 22 || size > Integer.MAX_VALUE) return out;
      try (FileChannel ch = FileChannel.open(file.toPath(), StandardOpenOption.READ)) {
        MappedByteBuffer b = ch.map(FileChannel.MapMode.READ_ONLY, 0, size);
        b.order(ByteOrder.LITTLE_ENDIAN);
        CenInfo ci = readCenInfo(b);
        if (ci == null) return out;
        int pos = ci.cenOffset;
        int end = ci.cenOffset + ci.cenSize;
        for (int i = 0; i < ci.entryCount; i++) {
          if (pos + 46 > end || b.getInt(pos) != CEN_SIG) break;
          int nameLen = b.getShort(pos + 28) & 0xffff;
          int extraLen = b.getShort(pos + 30) & 0xffff;
          int commentLen = b.getShort(pos + 32) & 0xffff;
          int nameOff = pos + 46;
          if (nameLen > 18 && nameOff + nameLen <= end && matchesAscii(b, nameOff, "META-INF/services/")
              && b.get(nameOff + nameLen - 1) != '/') {
            byte[] raw = new byte[nameLen];
            b.get(nameOff, raw);
            out.add(new String(raw, StandardCharsets.UTF_8));
          }
          pos = nameOff + nameLen + extraLen + commentLen;
        }
      }
    } catch (IOException ignored) {
    }
    return out;
  }

  private record CenInfo(int entryCount, int cenOffset, int cenSize) {}

  private static CenInfo readCenInfo(ByteBuffer b) {
    int size = b.capacity();
    int minPos = Math.max(0, size - 65535 - 22);
    int eocd = -1;
    for (int p = size - 22; p >= minPos; p--) {
      if (b.getInt(p) == EOCD_SIG && (b.getShort(p + 20) & 0xffff) == size - p - 22) {
        eocd = p;
        break;
      }
    }
    if (eocd < 0) return null;
    long entryCount = b.getShort(eocd + 10) & 0xffffL;
    long cenSize = b.getInt(eocd + 12) & 0xffffffffL;
    long cenOffset = b.getInt(eocd + 16) & 0xffffffffL;
    if (entryCount == 0xffffL || cenSize == 0xffffffffL || cenOffset == 0xffffffffL) {
      int loc = eocd - 20;
      if (loc < 0 || b.getInt(loc) != ZIP64_LOCATOR_SIG) return null;
      long eocd64Pos = b.getLong(loc + 8);
      if (eocd64Pos < 0 || eocd64Pos + 56 > size || b.getInt((int) eocd64Pos) != ZIP64_EOCD_SIG) return null;
      int p64 = (int) eocd64Pos;
      entryCount = b.getLong(p64 + 32);
      cenSize = b.getLong(p64 + 40);
      cenOffset = b.getLong(p64 + 48);
    }
    if (entryCount < 0 || entryCount > 4_000_000L || cenOffset < 0 || cenSize < 0 || cenOffset + cenSize > size) {
      return null;
    }
    return new CenInfo((int) entryCount, (int) cenOffset, (int) cenSize);
  }

  /** One or more class-path jars served through one URLClassPath$Loader and one unified open-addressed hash table. */
  private static final class MappedGroup {
    private final URI baseUri;
    private final List<File> files;
    private volatile MappedByteBuffer[] mapped;
    private volatile GroupIndex index;
    private volatile JarFile[] fallbacks;

    MappedGroup(URI baseUri, List<File> files) {
      this.baseUri = baseUri;
      this.files = files;
    }

    void preindex() {
      try {
        ensureIndex();
      } catch (IOException ignored) {
      }
    }

    void trimIdle() {
      index = null;
    }

    URL baseUrl() throws IOException {
      String rawBase = baseUri.getRawPath();
      String entryPrefix = rawBase + "!/";
      URLStreamHandler handler = new URLStreamHandler() {
        @Override
        protected void parseURL(URL u, String spec, int start, int limit) {
          String rel = spec.substring(start, limit);
          if (rel.startsWith("/")) rel = rel.substring(1);
          setURL(u, "file", "", -1, null, null, entryPrefix + rel, null, null);
        }

        @Override
        protected URLConnection openConnection(URL u) throws IOException {
          String p = u.getPath();
          if (p.startsWith(entryPrefix)) p = p.substring(entryPrefix.length());
          else if (p.startsWith("/")) p = p.substring(1);
          String name = decodePercent(p);
          if (name.isEmpty()) return MISS_CONNECTION;
          GroupIndex idx = index;
          if (idx == null && fallbacks == null) idx = ensureIndex();
          if (idx != null) {
            int slot = idx.findSlot(name);
            if (slot < 0) return MISS_CONNECTION;
            return new HitConnection(u, idx, slot);
          }
          byte[] fb = readFallback(name);
          if (fb == null) return MISS_CONNECTION;
          return new BytesConnection(u, fb);
        }
      };
      return new URL("file", "", -1, rawBase, handler);
    }

    private byte[] readFallback(String name) throws IOException {
      JarFile[] fbs = fallbacks;
      if (fbs == null) return null;
      for (JarFile jf : fbs) {
        if (jf == null) continue;
        ZipEntry ze = jf.getEntry(name);
        if (ze != null) {
          try (InputStream in = jf.getInputStream(ze)) {
            return in.readAllBytes();
          }
        }
      }
      return null;
    }

    private synchronized GroupIndex ensureIndex() throws IOException {
      if (index != null) return index;
      if (fallbacks != null) return null;
      try {
        MappedByteBuffer[] bufs = mapped;
        if (bufs == null) {
          bufs = new MappedByteBuffer[files.size()];
          for (int i = 0; i < files.size(); i++) {
            File f = files.get(i);
            long size = f.length();
            if (size < 22 || size > Integer.MAX_VALUE) {
              initFallbacks();
              return null;
            }
            try (FileChannel ch = FileChannel.open(f.toPath(), StandardOpenOption.READ)) {
              MappedByteBuffer m = ch.map(FileChannel.MapMode.READ_ONLY, 0, size);
              m.order(ByteOrder.LITTLE_ENDIAN);
              bufs[i] = m;
            }
          }
          mapped = bufs;
        }
        GroupIndex built = GroupIndex.loadOrBuild(files, bufs);
        if (built == null) {
          initFallbacks();
          return null;
        }
        index = built;
        return built;
      } catch (IOException e) {
        initFallbacks();
        return null;
      }
    }

    private void initFallbacks() throws IOException {
      JarFile[] fbs = new JarFile[files.size()];
      for (int i = 0; i < files.size(); i++) {
        fbs[i] = new JarFile(files.get(i), false, JarFile.OPEN_READ, JarFile.runtimeVersion());
      }
      fallbacks = fbs;
    }
  }

  private static final class HitConnection extends URLConnection {
    private final GroupIndex idx;
    private final int slot;
    private byte[] data;

    HitConnection(URL u, GroupIndex idx, int slot) {
      super(u);
      this.idx = idx;
      this.slot = slot;
    }

    @Override
    public void connect() throws IOException {
      if (data == null) data = idx.readSlot(slot);
    }

    @Override
    public InputStream getInputStream() throws IOException {
      connect();
      return new ByteArrayInputStream(data);
    }

    @Override
    public long getContentLengthLong() {
      return idx.uncompSize(slot);
    }
  }

  private static final class BytesConnection extends URLConnection {
    private final byte[] data;

    BytesConnection(URL u, byte[] data) {
      super(u);
      this.data = data;
    }

    @Override
    public void connect() {}

    @Override
    public InputStream getInputStream() {
      return new ByteArrayInputStream(data);
    }

    @Override
    public long getContentLengthLong() {
      return data.length;
    }
  }

  /**
   * Unified open-addressed hash table over one or more mapped JARs, stored in a read-only mmapped index file under
   * {@code STATE/cache/framework/} so it consumes zero Java heap across standbys and launches. Multi-release versioned
   * entries ({@code META-INF/versions/<v>/<name>} with {@code v <= RUNTIME_VERSION}) are resolved at build time
   * directly under their logical name {@code <name>}, so every lookup is a single O(1) probe with zero allocations.
   */
  private static final class GroupIndex {
    private static final int IDX_MAGIC = 0x41504B49;  // "APKI"
    private static final int IDX_VERSION = 1;
    private static final int HEADER_BYTES = 16;

    private final ByteBuffer[] bufs;
    /** Little-endian read-only buffer (mmapped from disk cache, or heap ByteBuffer fallback if cache dir unwritable). */
    private final ByteBuffer idx;
    private final int jarIdsOff;    // -1 if single-jar group
    private final int prefixOff;    // -1 if no multi-release entries
    private final int mask;

    private GroupIndex(ByteBuffer[] bufs, ByteBuffer idx, int cap, boolean multiJar, boolean anyMr) {
      this.bufs = bufs;
      this.idx = idx;
      this.mask = cap - 1;
      int next = HEADER_BYTES + (cap << 2);
      this.jarIdsOff = multiJar ? next : -1;
      if (multiJar) next += (cap << 1);
      this.prefixOff = anyMr ? next : -1;
    }

    static GroupIndex loadOrBuild(List<File> files, MappedByteBuffer[] mbb) {
      int nJars = mbb.length;
      if (nJars > Short.MAX_VALUE) return null;
      ByteBuffer[] bufs = new ByteBuffer[nJars];
      for (int j = 0; j < nJars; j++) {
        bufs[j] = mbb[j].duplicate().order(ByteOrder.LITTLE_ENDIAN);
      }
      java.nio.file.Path cacheFile = indexCachePath(files);
      if (cacheFile != null) {
        GroupIndex cached = tryMapCache(cacheFile, bufs, nJars > 1);
        if (cached != null) return cached;
      }
      return buildAndCache(bufs, cacheFile);
    }

    private static java.nio.file.Path indexCachePath(List<File> files) {
      String cacheRoot = System.getProperty("apksim.cacheRoot");
      if (cacheRoot == null || cacheRoot.isEmpty()) return null;
      try {
        // The JDK's, by name: this runs at a group's first class load, which may be inside an app's provider's (ClassHash).
        java.security.MessageDigest md = java.security.MessageDigest.getInstance("SHA-256", "SUN");
        md.update((byte) IDX_VERSION);
        md.update(Integer.toString(RUNTIME_VERSION).getBytes(StandardCharsets.UTF_8));
        for (File f : files) {
          md.update(f.getName().getBytes(StandardCharsets.UTF_8));
          md.update((byte) ':');
          md.update(Long.toString(f.length()).getBytes(StandardCharsets.UTF_8));
          md.update((byte) ':');
          md.update(Long.toString(f.lastModified()).getBytes(StandardCharsets.UTF_8));
          md.update((byte) '\n');
        }
        byte[] d = md.digest();
        String hex = java.util.HexFormat.of().formatHex(d, 0, 8);
        return java.nio.file.Path.of(cacheRoot, "framework", "cp-" + hex + ".idx");
      } catch (Exception e) {
        return null;
      }
    }

    private static GroupIndex tryMapCache(java.nio.file.Path file, ByteBuffer[] bufs, boolean expectMulti) {
      try {
        if (!java.nio.file.Files.isRegularFile(file)) return null;
        long size = java.nio.file.Files.size(file);
        if (size < HEADER_BYTES || size > Integer.MAX_VALUE) return null;
        try (FileChannel ch = FileChannel.open(file, StandardOpenOption.READ)) {
          MappedByteBuffer m = ch.map(FileChannel.MapMode.READ_ONLY, 0, size);
          m.order(ByteOrder.LITTLE_ENDIAN);
          if (m.getInt(0) != IDX_MAGIC || m.getInt(4) != IDX_VERSION) return null;
          int cap = m.getInt(8);
          int flags = m.getInt(12);
          if (cap < 16 || (cap & (cap - 1)) != 0) return null;
          boolean multiJar = (flags & 1) != 0;
          boolean anyMr = (flags & 2) != 0;
          if (multiJar != expectMulti) return null;
          long expected = HEADER_BYTES + ((long) cap << 2) + (multiJar ? ((long) cap << 1) : 0L) + (anyMr ? cap : 0L);
          if (size != expected) return null;
          return new GroupIndex(bufs, m, cap, multiJar, anyMr);
        }
      } catch (Throwable ignored) {
        return null;
      }
    }

    private static GroupIndex buildAndCache(ByteBuffer[] bufs, java.nio.file.Path cacheFile) {
      int nJars = bufs.length;
      CenInfo[] infos = new CenInfo[nJars];
      long totalEntries = 0;
      for (int j = 0; j < nJars; j++) {
        infos[j] = readCenInfo(bufs[j]);
        if (infos[j] == null) return null;
        totalEntries += infos[j].entryCount;
      }

      int cap = 16;
      long needed = Math.max(16L, totalEntries * 2L);
      while (cap < needed && cap > 0) cap <<= 1;
      if (cap <= 0) return null;

      boolean multiJar = nJars > 1;
      boolean anyMr = false;
      int[] cenOffs = new int[cap];
      short[] jarIds = multiJar ? new short[cap] : null;
      byte[] prefixLens = null;
      Arrays.fill(cenOffs, -1);
      int mask = cap - 1;

      for (int j = 0; j < nJars; j++) {
        ByteBuffer b = bufs[j];
        CenInfo ci = infos[j];
        int pos = ci.cenOffset;
        int end = ci.cenOffset + ci.cenSize;
        int manifestCen = -1;
        List<int[]> mrEntries = null;

        for (int i = 0; i < ci.entryCount; i++) {
          if (pos + 46 > end || b.getInt(pos) != CEN_SIG) return null;
          int nameLen = b.getShort(pos + 28) & 0xffff;
          int extraLen = b.getShort(pos + 30) & 0xffff;
          int commentLen = b.getShort(pos + 32) & 0xffff;
          long comp = b.getInt(pos + 20) & 0xffffffffL;
          long uncomp = b.getInt(pos + 24) & 0xffffffffL;
          long lfh = b.getInt(pos + 42) & 0xffffffffL;
          if (comp == 0xffffffffL || uncomp == 0xffffffffL || lfh == 0xffffffffL) return null;
          int nameOff = pos + 46;
          if (nameOff + nameLen > end) return null;

          if (nameLen == 20 && matchesAscii(b, nameOff, "META-INF/MANIFEST.MF")) {
            manifestCen = pos;
          } else if (nameLen > 19 && matchesAscii(b, nameOff, "META-INF/versions/")) {
            int slash = findByte(b, nameOff + 18, nameOff + nameLen, (byte) '/');
            if (slash > nameOff + 18 && slash + 1 < nameOff + nameLen) {
              int v = parseIntAscii(b, nameOff + 18, slash);
              if (v >= 9 && v <= RUNTIME_VERSION) {
                int pLen = (slash + 1) - nameOff;
                if (pLen < 127) {
                  if (mrEntries == null) mrEntries = new ArrayList<>();
                  mrEntries.add(new int[] {v, pos, pLen});
                }
              }
            }
          }
          pos = nameOff + nameLen + extraLen + commentLen;
        }

        if (mrEntries != null && manifestCen >= 0 && isMultiRelease(b, manifestCen)) {
          if (prefixLens == null) prefixLens = new byte[cap];
          anyMr = true;
          mrEntries.sort((x, y) -> Integer.compare(y[0], x[0]));
          for (int[] e : mrEntries) {
            int mrPos = e[1];
            int pLen = e[2];
            int nLen = (b.getShort(mrPos + 28) & 0xffff) - pLen;
            int nOff = mrPos + 46 + pLen;
            if (nLen > 0) {
              insertIfAbsent(bufs, cenOffs, jarIds, prefixLens, mask, j, mrPos, pLen, b, nOff, nLen);
            }
          }
        }

        pos = ci.cenOffset;
        for (int i = 0; i < ci.entryCount; i++) {
          int nameLen = b.getShort(pos + 28) & 0xffff;
          int extraLen = b.getShort(pos + 30) & 0xffff;
          int commentLen = b.getShort(pos + 32) & 0xffff;
          int nameOff = pos + 46;
          insertIfAbsent(bufs, cenOffs, jarIds, prefixLens, mask, j, pos, 0, b, nameOff, nameLen);
          pos = nameOff + nameLen + extraLen + commentLen;
        }
      }

      int totalBytes = HEADER_BYTES + (cap << 2) + (multiJar ? (cap << 1) : 0) + (anyMr ? cap : 0);
      ByteBuffer packed = ByteBuffer.allocate(totalBytes).order(ByteOrder.LITTLE_ENDIAN);
      packed.putInt(IDX_MAGIC);
      packed.putInt(IDX_VERSION);
      packed.putInt(cap);
      packed.putInt((multiJar ? 1 : 0) | (anyMr ? 2 : 0));
      for (int v : cenOffs) packed.putInt(v);
      if (multiJar) {
        for (short s : jarIds) packed.putShort(s);
      }
      if (anyMr) {
        packed.put(prefixLens);
      }
      packed.flip();

      if (cacheFile != null && !BeamSandbox.ON) {
        try {
          java.nio.file.Files.createDirectories(cacheFile.getParent());
          java.nio.file.Path tmp = cacheFile.resolveSibling(cacheFile.getFileName() + ".tmp." + ProcessHandle.current().pid());
          try (FileChannel out = FileChannel.open(tmp, StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING, StandardOpenOption.WRITE)) {
            while (packed.hasRemaining()) out.write(packed);
          }
          java.nio.file.Files.move(tmp, cacheFile, java.nio.file.StandardCopyOption.REPLACE_EXISTING,
              java.nio.file.StandardCopyOption.ATOMIC_MOVE);
          GroupIndex mapped = tryMapCache(cacheFile, bufs, multiJar);
          if (mapped != null) return mapped;
        } catch (Throwable ignored) {
          // Fall back to in-memory buffer.
        }
      }
      packed.rewind();
      return new GroupIndex(bufs, packed, cap, multiJar, anyMr);
    }

    private static void insertIfAbsent(ByteBuffer[] bufs, int[] cenOffs, short[] jarIds, byte[] prefixLens, int mask,
        int jarId, int cenPos, int pLen, ByteBuffer b, int nameOff, int nameLen) {
      int h = hashBytes(b, nameOff, nameLen);
      int slot = h & mask;
      while (true) {
        int existing = cenOffs[slot];
        if (existing < 0) {
          cenOffs[slot] = cenPos;
          if (jarIds != null) jarIds[slot] = (short) jarId;
          if (prefixLens != null) prefixLens[slot] = (byte) pLen;
          return;
        }
        ByteBuffer eb = bufs[jarIds != null ? jarIds[slot] : 0];
        int ep = prefixLens != null ? (prefixLens[slot] & 0xff) : 0;
        int eLen = (eb.getShort(existing + 28) & 0xffff) - ep;
        if (eLen == nameLen && equalsRange(eb, existing + 46 + ep, b, nameOff, nameLen)) {
          return; // earlier jar or higher MR version wins
        }
        slot = (slot + 1) & mask;
      }
    }

    private int cenOffAt(int slot) {
      return idx.getInt(HEADER_BYTES + (slot << 2));
    }

    private int jarIdAt(int slot) {
      return jarIdsOff >= 0 ? idx.getShort(jarIdsOff + (slot << 1)) : 0;
    }

    private int prefixLenAt(int slot) {
      return prefixOff >= 0 ? (idx.get(prefixOff + slot) & 0xff) : 0;
    }

    int findSlot(String name) {
      byte[] utf8 = null;
      int len = name.length();
      int h = 0;
      for (int i = 0; i < len; i++) {
        char c = name.charAt(i);
        if (c >= 0x80) {
          utf8 = name.getBytes(StandardCharsets.UTF_8);
          len = utf8.length;
          h = 0;
          for (byte v : utf8) h = 31 * h + (v & 0xff);
          break;
        }
        h = 31 * h + c;
      }
      int slot = h & mask;
      while (true) {
        int cenOff = cenOffAt(slot);
        if (cenOff < 0) return -1;
        ByteBuffer b = bufs[jarIdAt(slot)];
        int pLen = prefixLenAt(slot);
        int nLen = (b.getShort(cenOff + 28) & 0xffff) - pLen;
        if (nLen == len) {
          int nOff = cenOff + 46 + pLen;
          if (utf8 == null) {
            if (matchesAscii(b, nOff, name)) return slot;
          } else {
            if (matchesBytes(b, nOff, utf8)) return slot;
          }
        }
        slot = (slot + 1) & mask;
      }
    }

    long uncompSize(int slot) {
      ByteBuffer b = bufs[jarIdAt(slot)];
      return b.getInt(cenOffAt(slot) + 24) & 0xffffffffL;
    }

    byte[] readSlot(int slot) throws IOException {
      return readBytesFrom(bufs[jarIdAt(slot)], cenOffAt(slot));
    }

    private static byte[] readBytesFrom(ByteBuffer b, int cenOff) throws IOException {
      int method = b.getShort(cenOff + 10) & 0xffff;
      int compSize = b.getInt(cenOff + 20);
      int uncompSize = b.getInt(cenOff + 24);
      int lfhOff = b.getInt(cenOff + 42);
      if (compSize < 0 || uncompSize < 0 || lfhOff < 0 || lfhOff + 30 > b.capacity() || b.getInt(lfhOff) != LOCAL_SIG) {
        throw new IOException("Bad local file header");
      }
      int lfhNameLen = b.getShort(lfhOff + 26) & 0xffff;
      int lfhExtraLen = b.getShort(lfhOff + 28) & 0xffff;
      int dataOff = lfhOff + 30 + lfhNameLen + lfhExtraLen;
      if (dataOff < 0 || (long) dataOff + compSize > b.capacity()) {
        throw new IOException("Truncated entry");
      }
      byte[] out = new byte[uncompSize];
      if (uncompSize == 0) return out;
      if (method == ZipEntry.STORED) {
        b.get(dataOff, out);
        return out;
      }
      if (method != ZipEntry.DEFLATED) {
        throw new IOException("Unsupported compression method: " + method);
      }
      ByteBuffer slice = b.slice(dataOff, compSize);
      Inflater inf = new Inflater(true);
      try {
        inf.setInput(slice);
        int off = 0;
        while (off < uncompSize) {
          int n = inf.inflate(out, off, uncompSize - off);
          if (n == 0) {
            if (inf.finished() || inf.needsInput()) throw new IOException("Truncated deflate stream");
          }
          off += n;
        }
      } catch (DataFormatException e) {
        throw new IOException("Corrupt deflate stream", e);
      } finally {
        inf.end();
      }
      return out;
    }

    private static boolean isMultiRelease(ByteBuffer b, int manifestCen) {
      try {
        String s = new String(readBytesFrom(b, manifestCen), StandardCharsets.UTF_8);
        for (String line : s.split("\r?\n")) {
          if (line.regionMatches(true, 0, "Multi-Release:", 0, 14)
              && line.substring(14).trim().equalsIgnoreCase("true")) {
            return true;
          }
        }
      } catch (IOException ignored) {
      }
      return false;
    }

    private static int hashBytes(ByteBuffer b, int off, int len) {
      int h = 0;
      for (int i = 0; i < len; i++) h = 31 * h + (b.get(off + i) & 0xff);
      return h;
    }

    private static boolean equalsRange(ByteBuffer a, int aOff, ByteBuffer b, int bOff, int len) {
      for (int i = 0; i < len; i++) {
        if (a.get(aOff + i) != b.get(bOff + i)) return false;
      }
      return true;
    }

    private static boolean matchesBytes(ByteBuffer b, int off, byte[] bytes) {
      for (int i = 0; i < bytes.length; i++) {
        if (b.get(off + i) != bytes[i]) return false;
      }
      return true;
    }

    private static int findByte(ByteBuffer b, int start, int end, byte target) {
      for (int i = start; i < end; i++) {
        if (b.get(i) == target) return i;
      }
      return -1;
    }

    private static int parseIntAscii(ByteBuffer b, int start, int end) {
      int v = 0;
      for (int i = start; i < end; i++) {
        int ch = b.get(i) & 0xff;
        if (ch < '0' || ch > '9') return -1;
        v = v * 10 + (ch - '0');
        if (v > 1000) return -1;
      }
      return v;
    }
  }

  private static boolean matchesAscii(ByteBuffer b, int off, String s) {
    int n = s.length();
    for (int i = 0; i < n; i++) {
      if ((b.get(off + i) & 0xff) != s.charAt(i)) return false;
    }
    return true;
  }

  /** A URL path as the name it encodes ({@code %20} a space, UTF-8); a {@code +} stays one. */
  static String decodePercent(String s) {
    int pct = s.indexOf('%');
    if (pct < 0) return s;
    int n = s.length();
    byte[] out = new byte[n];
    int o = 0;
    for (int i = 0; i < n; ) {
      char c = s.charAt(i);
      if (c == '%' && i + 2 < n) {
        int hi = Character.digit(s.charAt(i + 1), 16);
        int lo = Character.digit(s.charAt(i + 2), 16);
        if (hi >= 0 && lo >= 0) {
          out[o++] = (byte) ((hi << 4) | lo);
          i += 3;
          continue;
        }
      }
      if (c < 0x80) {
        out[o++] = (byte) c;
        i++;
      } else {
        byte[] u = String.valueOf(c).getBytes(StandardCharsets.UTF_8);
        if (o + u.length > out.length) out = Arrays.copyOf(out, Math.max(out.length * 2, o + u.length));
        System.arraycopy(u, 0, out, o, u.length);
        o += u.length;
        i++;
      }
    }
    return new String(out, 0, o, StandardCharsets.UTF_8);
  }
}
