package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * Private to one guest. Paths use Android separators even on Windows. They are keys in a bounded map,
 * never arguments to a host filesystem API. Streams hold the file itself so renaming or unlinking works.
 */
final class GuestFiles {
  private static final String FILE = "Ljava/io/File;", IN = "Ljava/io/FileInputStream;", OUT = "Ljava/io/FileOutputStream;";
  private static final String READER = "Ljava/io/FileReader;", WRITER = "Ljava/io/FileWriter;", RANDOM = "Ljava/io/RandomAccessFile;";
  private static final String CHANNEL = "Ljava/nio/channels/FileChannel;", DESCRIPTOR = "Ljava/io/FileDescriptor;";
  private static final String EXTERNAL = "/storage/emulated/0";
  /** All files together. Contents above SPILL live in unnamed host temporary files, not on the Java heap. */
  static final int LIMIT = 1 << 30;
  private static final int SPILL = 1 << 20;
  private static final int MAX_ENTRIES = 100_000;
  // Older readers reject this mode bit. Files without attributes retain their original layout.
  private static final int WITH_XATTRS = 1 << 16;
  private static final int MAX_XATTR_BYTES = 16 << 20, XATTR_OVERHEAD = 128;
  static final int MAX_XATTR_VALUE = 65536;
  private int attrBytes;
  static final int MAX_PATH = 4096;
  // PATH_MAX bounds the name passed in a single call. A chain of mkdirat/openat calls with short
  // names can reach a deeper directory. Bound the assembled map key separately (also in saved slots).
  private static final int MAX_DIRECTORY_KEY = 16384;
  private static final byte[] EMPTY = new byte[0];
  private final Vm vm;
  private final String data, files, external;
  private final TreeMap<String, Node> tree = new TreeMap<>();
  // Count unlinked files still held by streams against the same quota. No strong reference to abandoned handles.
  private final Map<Node, Boolean> unlinked = new WeakHashMap<>();
  private int serial;
  private long nextId;

  GuestFiles(Vm vm, String pkg) {
    this.vm = vm;
    data = "/data/user/0/" + pkg;
    files = data + "/files";
    external = EXTERNAL + "/Android/data/" + pkg;
    for (String device : new String[]{"null", "zero", "random", "urandom"}) tree.put("/dev/" + device, new Node(false));
    // A fixed guest file, independent of the host's network configuration.
    Node hosts = new Node(false);
    hosts.bytes = "127.0.0.1 localhost\n::1 localhost\n".getBytes(StandardCharsets.US_ASCII);
    hosts.size = hosts.bytes.length;
    hosts.fixed = true;
    tree.put("/etc/hosts", hosts);
    Node fonts = new Node(true);
    fonts.fixed = true;
    fonts.mode = 0555;
    tree.put("/system/fonts", fonts);
    // The system's folders are there too. What is in them is not listed.
    for (String root : new String[]{data, external, "/system", "/dev", "/proc", "/sys", "/etc"}) {
      for (String p = root; p != null; p = parent(p)) tree.put(p, new Node(true));
    }
  }

  static boolean handles(String owner) {
    return switch (owner) {
      case FILE, IN, OUT, READER, WRITER, RANDOM, DESCRIPTOR -> true;
      default -> false;
    };
  }

  private static String base(String owner) {
    return switch (owner) {
      case IN -> "Ljava/io/InputStream;";
      case OUT -> "Ljava/io/OutputStream;";
      case READER -> "Ljava/io/InputStreamReader;";
      case WRITER -> "Ljava/io/OutputStreamWriter;";
      default -> "Ljava/lang/Object;";
    };
  }

  /** A File's path is guest data, not something the library may use. */
  static boolean name(Object data) { return data instanceof Name; }

  /** RandomAccessFile as the data streams it also is. */
  Object convert(Obj o, Class<?> want) {
    if (o.data instanceof Cursor c) {
      if (want == DataInput.class) return new DataInputStream(c.input);
      if (want == DataOutput.class) return new DataOutputStream(c.output);
    }
    if (o.data instanceof Name) throw new UnsupportedOperationException("guest file passed to a library call that opens it as " + want.getName());
    return null;
  }

  static Object field(FieldRef f) {
    return switch (f.name()) {
      case "separator" -> "/";
      case "separatorChar" -> (int) '/';
      case "pathSeparator" -> ":";
      case "pathSeparatorChar" -> (int) ':';
      case "in", "out", "err" -> {
        Obj standard = new Obj(DESCRIPTOR);
        standard.data = f.name();
        yield standard;
      }
      default -> throw new UnsupportedOperationException(f.toString());
    };
  }

  private static int bit(boolean b) { return b ? 1 : 0; }

  private record Name(String path) {
    @Override public String toString() { return path; }
  }

  /** java.io.File keeps . and .. in getPath, but removes redundant separators. */
  private static Name name(String raw) {
    Objects.requireNonNull(raw);
    if (raw.length() > MAX_PATH || raw.indexOf('\0') >= 0) throw new Vm.Thrown(new IOException("Invalid guest path"));
    String path = raw.contains("//") ? raw.replaceAll("/+", "/") : raw;
    if (path.length() > 1 && path.endsWith("/")) path = path.substring(0, path.length() - 1);
    return new Name(path);
  }

  String pathOf(Object f) { return ((Name) ((Obj) f).data).path; }

  Obj file(String path) {
    Obj f = vm.valueObject(FILE);
    f.data = name(path);
    return f;
  }

  private static String parent(String path) {
    int slash = path.lastIndexOf('/');
    return slash < 0 || path.equals("/") ? null : slash == 0 ? "/" : path.substring(0, slash);
  }

  private static String child(String dir, String name) {
    Objects.requireNonNull(name);
    return dir == null ? name : dir + "/" + name;
  }

  private static String absolute(String path) { return path.startsWith("/") ? path : "/" + path; }

  private static String canonical(String path) {
    String full = absolute(path);
    if (full.startsWith("/data/data/")) full = "/data/user/0/" + full.substring("/data/data/".length());
    for (String alias : new String[]{"/sdcard", "/mnt/sdcard", "/storage/self/primary"}) {
      if (full.equals(alias) || full.startsWith(alias + "/")) full = EXTERNAL + full.substring(alias.length());
    }
    if (!full.contains("/.")) return full;
    Deque<String> parts = new ArrayDeque<>();
    for (String part : full.split("/")) {
      if (part.equals("..")) parts.pollLast();
      else if (!part.isEmpty() && !part.equals(".")) parts.addLast(part);
    }
    return "/" + String.join("/", parts);
  }

  /** Set once an app follows files with FileObserver. */
  volatile FileWatch watch;
  /** Set once translated native code opens an inotify instance. */
  volatile InotifyHook inotify;
  interface InotifyHook {
    void onEvent(int kind, String path, long nodeId, boolean dir);
    void onMove(String fromPath, String toPath, long nodeId, boolean dir);
    default void onDeleteSelf(long nodeId) {}
  }
  record WatchTarget(long id, String path, boolean dir, int errno) {}
  record Resolved(String path, Node node, int errno) {}

  private void tell(int kind, String path) { if (watch != null && path != null) watch.on(kind, path); }
  private void notifyInotify(int kind, Node n, String fallbackPath) {
    InotifyHook hook = inotify;
    if (hook == null || n == null || n.id == 0) return;
    String p = n.currentPath != null ? n.currentPath : fallbackPath;
    if (p != null) hook.onEvent(kind, p, n.id, n.folder());
  }
  synchronized boolean present(String path) { return node(path) != null; }

  private boolean writable(String path) {
    return path.startsWith(data + "/") || path.startsWith(EXTERNAL + "/");
  }

  static final class Node {
    byte[] bytes;
    java.nio.channels.FileChannel spill; // replaces bytes for a large file
    // Only GuestFiles adds a pin, under its storage lock. Unmapping must not take that
    // lock while holding ArmMaps (a guest read of /proc/self/maps takes them in reverse).
    private volatile int pins;
    synchronized void pin() { pins++; }
    synchronized void unpin() { pins--; }

    long size; // over an int's range for a file of the host: the installed APK, or one that lend gives
    int handles, reserved; // fallocate(KEEP_SIZE) can reserve guest space beyond EOF
    long allocated() { return Math.max(size, reserved); }
    final List<GuestChannel.Lock> locks = new ArrayList<>();
    long modified = System.currentTimeMillis(), created = modified;
    long id;
    ArmApkLibraries.Library library;
    java.nio.file.Path host; // spill is this SQLite file, which the library opens by name
    boolean fixed; // part of the installation, not of the app's quota
    int mode; // who may do what, as chmod sets it
    Map<String, byte[]> xattrs;
    String target; // symlink target, or null
    boolean fifo; // named pipe (mkfifo)
    Descriptors.Pipe fifoPipe;
    int links = 1;
    String currentPath;
    Node(boolean folder) { bytes = folder ? null : EMPTY; mode = folder ? 0700 : 0600; }
    boolean folder() { return bytes == null && spill == null && target == null && !fifo; }
    boolean symlink() { return target != null; }
    synchronized Descriptors.Pipe fifoPipe() {
      if (fifoPipe == null) fifoPipe = new Descriptors.Pipe();
      return fifoPipe;
    }

    /** A failed temporary file is the host's problem, but the app sees it as its own full disk. */
    void grow(int capacity) throws IOException {
      if (spill != null) return;
      if (pins != 0) {
        if (capacity <= bytes.length) return;
        throw new IOException("Cannot replace a mapped file's storage");
      }
      if (capacity > SPILL) {
        java.nio.file.Path temp = java.nio.file.Files.createTempFile("apksim-art-", ".data");
        spill = HostChannel.open(temp, java.nio.file.StandardOpenOption.READ,
            java.nio.file.StandardOpenOption.WRITE, java.nio.file.StandardOpenOption.DELETE_ON_CLOSE);
        write(0, bytes, 0, (int) size);
        bytes = null;
      } else if (capacity > bytes.length) bytes = Arrays.copyOf(bytes, Math.min(SPILL, Math.max(capacity, Math.max(32, bytes.length * 2))));
    }

    void read(long at, byte[] to, int from, int count) throws IOException {
      if (library != null) { library.read((int) at, to, from, count); return; }
      if (spill == null) { System.arraycopy(bytes, (int) at, to, from, count); return; }
      var buffer = java.nio.ByteBuffer.wrap(to, from, count);
      while (buffer.hasRemaining()) {
        // A hole at the end of a file that was only made longer.
        if (spill.read(buffer, at + buffer.position() - from) < 0) { Arrays.fill(to, buffer.position(), from + count, (byte) 0); break; }
      }
    }

    void write(long at, byte[] data, int from, int count) throws IOException {
      if (spill == null) { System.arraycopy(data, from, bytes, (int) at, count); return; }
      var buffer = java.nio.ByteBuffer.wrap(data, from, count);
      while (buffer.hasRemaining()) spill.write(buffer, at + buffer.position() - from);
    }

    void truncate(int length) throws IOException {
      if (length < size && pins != 0) throw new IOException("Cannot shrink a mapped file");
      if (spill != null) {
        if (length < size) spill.truncate(length);
      } else if (length == 0) bytes = EMPTY;
      else if (length > size) Arrays.fill(bytes, (int) size, length, (byte) 0);
    }

    /** All of it. An array holds no more than an int's range. */
    byte[] all() throws IOException {
      if (size > Integer.MAX_VALUE) throw new IOException("File too large to read at once: " + size + " bytes");
      byte[] all = new byte[(int) size];
      read(0, all, 0, all.length);
      return all;
    }

    void release() {
      if (spill == null || handles > 0) return;
      try {
        spill.close();
        if (host != null) java.nio.file.Files.deleteIfExists(host); // Windows keeps it while a database has it open.
      } catch (IOException ignored) {} // Only the space until exit is at stake.
    }
  }

  /** The installed package can be read like any file. Its bytes come straight from the archive on the host. */
  private boolean installed, caLoaded;
  private static volatile Map<String, byte[]> systemCas;

  private static String subjectHashOld(java.security.cert.X509Certificate cert) {
    try {
      byte[] d = java.security.MessageDigest.getInstance("MD5").digest(cert.getSubjectX500Principal().getEncoded());
      return String.format(Locale.ROOT, "%02x%02x%02x%02x", d[3] & 0xff, d[2] & 0xff, d[1] & 0xff, d[0] & 0xff);
    } catch (java.security.GeneralSecurityException e) {
      throw new IllegalStateException(e);
    }
  }

  private static byte[] pemBytes(byte[] der) {
    String text = "-----BEGIN CERTIFICATE-----\n"
        + Base64.getMimeEncoder(64, new byte[]{'\n'}).encodeToString(der)
        + "\n-----END CERTIFICATE-----\n";
    return text.getBytes(StandardCharsets.US_ASCII);
  }

  private static Map<String, byte[]> systemCertificates() {
    Map<String, byte[]> cached = systemCas;
    if (cached != null) return cached;
    synchronized (GuestFiles.class) {
      if (systemCas != null) return systemCas;
      Map<String, byte[]> out = new LinkedHashMap<>();
      Set<java.nio.ByteBuffer> seen = new HashSet<>();
      try {
        java.nio.file.Path roots = java.nio.file.Path.of(System.getProperty("java.home"), "lib", "security", "cacerts").toRealPath();
        java.security.KeyStore ks;
        try { ks = java.security.KeyStore.getInstance("JKS", "SUN"); }
        catch (java.security.GeneralSecurityException e) { ks = java.security.KeyStore.getInstance(java.security.KeyStore.getDefaultType()); }
        try (InputStream in = java.nio.file.Files.newInputStream(roots)) { ks.load(in, null); }
        for (String alias : Collections.list(ks.aliases())) {
          if (!ks.isCertificateEntry(alias)) continue;
          if (!(ks.getCertificate(alias) instanceof java.security.cert.X509Certificate x)) continue;
          byte[] der = x.getEncoded();
          if (!seen.add(java.nio.ByteBuffer.wrap(der))) continue;
          String hash = subjectHashOld(x);
          int n = 0;
          while (out.containsKey(hash + "." + n)) n++;
          out.put(hash + "." + n, pemBytes(der));
        }
      } catch (Exception ignored) {
        // Fallback to default TrustManagerFactory if cacerts path is unusual.
        try {
          javax.net.ssl.TrustManagerFactory tmf = javax.net.ssl.TrustManagerFactory.getInstance(javax.net.ssl.TrustManagerFactory.getDefaultAlgorithm());
          tmf.init((java.security.KeyStore) null);
          for (javax.net.ssl.TrustManager tm : tmf.getTrustManagers()) {
            if (!(tm instanceof javax.net.ssl.X509TrustManager xtm)) continue;
            for (java.security.cert.X509Certificate x : xtm.getAcceptedIssuers()) {
              byte[] der = x.getEncoded();
              if (!seen.add(java.nio.ByteBuffer.wrap(der))) continue;
              String hash = subjectHashOld(x);
              int n = 0;
              while (out.containsKey(hash + "." + n)) n++;
              out.put(hash + "." + n, pemBytes(der));
            }
          }
        } catch (Exception alsoIgnored) {}
      }
      return systemCas = Collections.unmodifiableMap(out);
    }
  }

  synchronized void refreshCacerts() { caLoaded = false; }

  /** Both read-only partitions have the same zone index. Keep its bytes once, outside any guest's data slot. */
  private static final class Zones {
    static final byte[] bytes = load();
    private static byte[] load() {
      try { return File.separatorChar == '\\' ? JdkZones.bytes() : dev.apksim.ZoneData.system().bytes(); }
      catch (IOException | UncheckedIOException | SecurityException unavailable) { return null; }
    }
  }

  private void installSystemLibraries() {
    if (!vm.natives.translates() || tree.containsKey("/system/lib64")) return;
    Node dir = new Node(true);
    dir.mode = 0555;
    dir.fixed = true;
    tree.put("/system/lib64", dir);
    for (String name : ArmElf.systemLibraries()) {
      Node file = new Node(false);
      file.mode = 0444;
      file.fixed = true;
      file.bytes = ArmElf.systemStub(name);
      file.size = file.bytes.length;
      tree.put("/system/lib64/" + name, file);
    }
  }

  private boolean zonesLoaded;

  private void installZones() {
    zonesLoaded = true;
    if (Zones.bytes == null) return;
    for (String folder : new String[]{"/apex/com.android.tzdata/etc/tz", "/system/usr/share/zoneinfo"}) {
      for (String p = folder; p != null && !tree.containsKey(p); p = parent(p)) {
        Node dir = new Node(true);
        dir.fixed = true;
        dir.mode = 0555;
        tree.put(p, dir);
      }
      Node file = new Node(false);
      file.fixed = true;
      file.mode = 0444;
      file.bytes = Zones.bytes;
      file.size = file.bytes.length;
      tree.put(folder + "/tzdata", file);
    }
  }

  private void cacerts(String path) {
    if (caLoaded || (!path.startsWith("/apex") && !path.startsWith("/system/etc"))) return;
    caLoaded = true;
    String[] dirs = {"/apex/com.android.conscrypt/cacerts", "/system/etc/security/cacerts"};
    for (String dir : dirs) {
      for (String p = dir; p != null; p = parent(p)) {
        if (!tree.containsKey(p)) {
          Node d = new Node(true);
          d.fixed = true;
          tree.put(p, d);
        }
      }
    }
    Map<String, byte[]> files = new LinkedHashMap<>(systemCertificates());
    Set<java.nio.ByteBuffer> seen = new HashSet<>();
    List<java.security.cert.X509Certificate> extra = GuestSecurity.extraTrustedCertificates(vm);
    if (!extra.isEmpty()) {
      for (byte[] pem : files.values()) {
        try {
          var cert = java.security.cert.CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(pem));
          seen.add(java.nio.ByteBuffer.wrap(cert.getEncoded()));
        } catch (Exception ignored) {}
      }
      for (java.security.cert.X509Certificate x : extra) {
        try {
          byte[] der = x.getEncoded();
          if (!seen.add(java.nio.ByteBuffer.wrap(der))) continue;
          String hash = subjectHashOld(x);
          int n = 0;
          while (files.containsKey(hash + "." + n)) n++;
          files.put(hash + "." + n, pemBytes(der));
        } catch (Exception ignored) {}
      }
    }
    for (var entry : files.entrySet()) {
      byte[] data = entry.getValue();
      for (String dir : dirs) {
        Node f = new Node(false);
        f.bytes = data;
        f.size = data.length;
        f.fixed = true;
        tree.put(dir + "/" + entry.getKey(), f);
      }
    }
  }

  /** Virtual kernel files, directories, and symlinks (/proc, /sys, /system/bin). */
  private Node kernel(String path) {
    String linkTarget = ArtProc.readlink(vm, path);
    if (linkTarget != null) {
      Node sym = new Node(false);
      sym.target = linkTarget;
      sym.size = linkTarget.getBytes(StandardCharsets.UTF_8).length;
      sym.mode = 0777;
      sym.id = 0x7fff_0200L + (path.hashCode() & 0xffffL);
      return sym;
    }
    if (ArtProc.isDir(vm, path)) {
      Node dir = new Node(true);
      dir.mode = 0555;
      dir.id = 0x7fff_0000L + (path.hashCode() & 0xffffL);
      return dir;
    }
    byte[] data = ArtProc.read(vm, path);
    if (data == null) return null;
    Node made = new Node(false);
    made.bytes = data;
    made.size = data.length;
    made.mode = path.equals(ArtProc.EXECUTABLE) ? 0555 : 0444;
    made.id = 0x7fff_0100L + (path.hashCode() & 0xffffL);
    return made;
  }

  synchronized String resolvePath(String raw) {
    Resolved r = resolvePath(raw, true);
    return r.path.isEmpty() ? canonical(name(raw).path) : r.path;
  }

  /** Who keeps PATH, when that is the app's default process and this is another of its processes. Else null. */
  private ProcessFiles away(String path) {
    if (vm.processes == null || !vm.processes.isOther()) return null;
    return writable(path) || path.equals(data) || path.equals(EXTERNAL) ? vm.processes.files : null;
  }

  private boolean has(String path) { return away(path) == null ? tree.containsKey(path) : node(path) != null; }

  private Node node(String path) {
    Resolved r = resolvePath(path, true);
    return r.errno == 0 ? r.node : null;
  }

  private Node rawNode(String path) {
    install(path);
    if (path.equals("/system/lib64")) installSystemLibraries();
    cacerts(path);
    if (!zonesLoaded && (path.equals("/system/usr") || path.equals("/apex/com.android.tzdata"))) installZones();
    ProcessFiles there = away(path);
    if (there != null) {
      Info i = there.info(path);
      if (i == null) return null;
      Node n = new Node(i.folder);
      n.size = i.size;
      n.modified = i.modified;
      n.created = i.created;
      n.id = i.id;
      n.mode = i.mode;
      return n;
    }
    if (vm.framework != null && (path.equals("/proc") || path.startsWith("/proc/")
        || path.equals("/sys") || path.startsWith("/sys/")
        || path.equals("/system/bin") || path.startsWith("/system/bin/"))) {
      Node k = kernel(path);
      if (k != null) return k;
      if (path.startsWith("/proc/") || path.startsWith("/sys/") || path.startsWith("/system/bin/")) return null;
    }
    Node n = tree.get(path);
    if (n != null && n.host != null) {
      vm.framework.database.flush(n.host, vm.processes != null);
      try {
        n.size = n.spill.size();
        n.modified = java.nio.file.Files.getLastModifiedTime(n.host).toMillis();
      } catch (IOException e) { throw new UncheckedIOException(e); }
    }
    return n;
  }

  private int lent;
  private record Lent(java.nio.file.Path file, long size, long modified) {}
  private final Map<Lent, String> lentAt = new HashMap<>();

  /** A path at which the app can read a file of the host as it is there now, and nothing can write it. Null if it cannot be opened. */
  synchronized String lend(java.nio.file.Path file) {
    try {
      Lent key = new Lent(file, java.nio.file.Files.size(file), java.nio.file.Files.getLastModifiedTime(file).toMillis());
      String known = lentAt.get(key);
      if (known != null) return known;
      Node n = new Node(false);
      n.size = key.size;
      n.modified = key.modified;
      n.spill = HostChannel.open(file);
      n.bytes = null;
      n.handles = 1; // never released
      n.fixed = true;
      n.mode = 0444;
      String folder = "/mnt/lent/" + lent++, path = folder + "/" + file.getFileName();
      for (String p = folder; p != null; p = parent(p)) if (!tree.containsKey(p)) tree.put(p, new Node(true));
      tree.put(path, n);
      lentAt.put(key, path);
      return path;
    } catch (IOException e) { return null; }
  }

  private String libraryDir;
  private final Map<String, String> splitLibraries = new HashMap<>();

  synchronized String splitLibrary(String file) {
    install("/data/app");
    return splitLibraries.get(file);
  }

  /** Give /proc/self/maps the same path and inode as stat and open. */
  synchronized Entry library(String file) {
    install("/data/app");
    if (libraryDir == null) return null;
    String path = libraryDir + "/" + file;
    Node n = tree.get(path);
    return n == null || n.library == null ? null : new Entry(n.id, splitLibraries.getOrDefault(file, path), n.size, n.modified, n.allocated());
  }

  /** The installed app's own folder, including read-only views of its ABI's APK entries. */
  private void install(String path) {
    if (installed || !path.startsWith("/data/a") || vm.framework == null || vm.resources.apk() == null) return;
    installed = true;
    String apk = vm.framework.context.sourceDir(), folder = parent(apk);
    try {
      for (String p = folder; p != null; p = parent(p)) if (!tree.containsKey(p)) tree.put(p, new Node(true));
      String abi = vm.natives.abi(), prefix = "lib/" + abi + "/";
      libraryDir = folder + "/lib/" + (abi.equals("arm64-v8a") ? "arm64" : abi);
      tree.put(folder + "/lib", new Node(true));
      tree.put(libraryDir, new Node(true));
      long total = 0;
      for (Resources.Source source : vm.resources.installed()) {
        Node base = new Node(true);
        base.spill = HostChannel.open(source.apk);
        base.size = base.spill.size();
        base.handles = 1; // never released
        base.fixed = true;
        tree.put(source.path(), base);
        ApkIndex index = source.files;
        for (String name : index.list(prefix)) {
          if (tree.size() >= MAX_ENTRIES) break;
          if (tree.containsKey(libraryDir + "/" + name)) continue;
          ApkIndex.Entry e = ArmApkLibraries.entry(index, prefix, name, base.size);
          if (e == null || e.size() > LIMIT - total) continue;
          total += e.size();
          Node node = new Node(false);
          if (!source.path().equals(apk)) splitLibraries.put(name, source.path() + "!/" + prefix + name);
          node.library = new ArmApkLibraries.Library(index, e, total);
          node.id = ++nextId;
          node.mode = 0555;
          node.size = (int) e.size();
          node.fixed = true;
          tree.put(libraryDir + "/" + name, node);
        }
      }
    } catch (IOException e) { throw new Vm.Thrown(new IOException("installed APK", e)); }
  }

  // What a saved image has in place of a file's size. A build that does not know one refuses the image.
  private static final int SAVED_FOLDER = -1, SAVED_LINK = -2, SAVED_FIFO = -3;

  /** Save only app-writable nodes. A guest path remains a map key even in a saved slot, and a link the text the
   * app gave it: it can lead anywhere in the guest, or nowhere, and is only followed when the app uses it.
   * Stream spilled files and SQL databases in chunks so a snapshot need not fit on the heap. */
  synchronized void save(DataOutput out) throws IOException { save(out, null); }

  /** copies: for a running app, what to read in place of each of its databases. One made since then is left out. */
  synchronized void save(DataOutput out, Map<java.nio.file.Path, java.nio.file.Path> copies) throws IOException {
    byte[] buffer = new byte[64 * 1024];
    long total = 0;
    for (var entry : tree.entrySet()) {
      String path = entry.getKey();
      Node n = entry.getValue();
      if (!writable(path) || n.fixed) continue;
      if (n.host != null && copies != null) {
        java.nio.file.Path copy = copies.get(n.host);
        if (copy == null) continue;
        long size = java.nio.file.Files.size(copy);
        if (size > LIMIT || (total += size) > LIMIT) throw new IOException("ART data slot exceeds guest quota");
        head(out, path, n, (int) size);
        try (InputStream in = java.nio.file.Files.newInputStream(copy)) {
          for (int count; (count = in.read(buffer)) > 0;) out.write(buffer, 0, count);
        }
        continue;
      }
      if (n.host != null) Database.recoverForSave(n.host);
      long length = n.folder() ? SAVED_FOLDER : n.symlink() ? SAVED_LINK : n.fifo ? SAVED_FIFO : n.host == null ? n.size : n.spill.size();
      if (length > LIMIT || (total += Math.max(0, length)) > LIMIT) throw new IOException("ART data slot exceeds guest quota");
      head(out, path, n, (int) length);
      if (n.symlink()) out.writeUTF(n.target);
      for (int at = 0; at < length;) {
        int count = Math.min(buffer.length, (int) length - at);
        n.read(at, buffer, 0, count);
        out.write(buffer, 0, count);
        at += count;
      }
    }
    out.writeUTF("");
  }

  private static void head(DataOutput out, String path, Node n, int length) throws IOException {
    out.writeUTF(path);
    boolean attrs = n.xattrs != null && !n.xattrs.isEmpty();
    out.writeInt(attrs ? n.mode | WITH_XATTRS : n.mode);
    out.writeLong(n.created);
    out.writeLong(n.modified);
    out.writeInt(length);
    if (attrs) {
      out.writeInt(n.xattrs.size());
      for (var attr : n.xattrs.entrySet()) {
        out.writeUTF(attr.getKey());
        out.writeInt(attr.getValue().length);
        out.write(attr.getValue());
      }
    }
  }

  /** The host files of the app's databases. */
  synchronized List<java.nio.file.Path> databaseFiles() {
    return tree.values().stream().map(n -> n.host).filter(Objects::nonNull).distinct().toList();
  }

  /** Copies a database's file by the channel that is open on it: closing another one would drop SQLite's locks. */
  synchronized void copyDatabase(java.nio.file.Path host, java.nio.file.Path to) throws IOException {
    for (Node n : tree.values()) if (host.equals(n.host)) {
      byte[] buffer = new byte[64 * 1024];
      long length = n.spill.size();
      try (OutputStream out = java.nio.file.Files.newOutputStream(to)) {
        for (long at = 0; at < length;) {
          int count = (int) Math.min(buffer.length, length - at);
          n.read(at, buffer, 0, count);
          out.write(buffer, 0, count);
          at += count;
        }
      }
      return;
    }
    throw new IOException("a database went away while it was saved");
  }

  /** Passive snapshot of app-writable storage into a flight-recorder checkpoint data.zip (SlotPack layout). */
  synchronized void writeCheckpointZip(java.util.zip.ZipOutputStream zos, String pkg, Database database) throws IOException {
    zos.putNextEntry(new java.util.zip.ZipEntry("package"));
    zos.write(pkg.getBytes(java.nio.charset.StandardCharsets.UTF_8));
    zos.closeEntry();
    byte[] buffer = new byte[64 * 1024];
    for (var entry : tree.entrySet()) {
      String path = entry.getKey();
      Node n = entry.getValue();
      if (!writable(path) || n.fixed || n.folder() || n.target != null || n.fifo) continue;
      if (path.endsWith("-shm") || path.endsWith("-journal")) continue;
      if (n.host != null && database != null) database.flush(n.host, false);
      long length = n.host == null ? n.size : n.spill.size();
      if (length < 0 || length > LIMIT) continue;
      String rel = path.startsWith("/") ? path.substring(1) : path;
      zos.putNextEntry(new java.util.zip.ZipEntry("slot/" + rel));
      for (int at = 0; at < length;) {
        int count = Math.min(buffer.length, (int) length - at);
        n.read(at, buffer, 0, count);
        zos.write(buffer, 0, count);
        at += count;
      }
      zos.closeEntry();
    }
  }

  /** Whether PATH is a folder itself, where isDir would follow a link to one. */
  private boolean stored(String path) {
    Node n = tree.get(path);
    return n != null && n.folder();
  }

  synchronized void restore(DataInput in) throws IOException {
    byte[] buffer = new byte[64 * 1024];
    long total = 0;
    String previous = "";
    for (;;) {
      String path = in.readUTF();
      if (path.isEmpty()) return;
      // A TreeMap emits each directory before its children. The initial shared-storage
      // directories already exist, so restoring their metadata replaces these empty nodes.
      if (path.length() > MAX_DIRECTORY_KEY || path.indexOf(0) >= 0 || !path.equals(canonical(path)) || path.contains("//")
          || path.endsWith("/") || !writable(path) || path.compareTo(previous) <= 0 || !stored(parent(path))
          || tree.size() >= MAX_ENTRIES) throw new IOException("invalid path or entry count in ART data slot");
      previous = path;
      int mode = in.readInt();
      boolean attrs = (mode & WITH_XATTRS) != 0;
      mode &= ~WITH_XATTRS;
      long created = in.readLong(), modified = in.readLong();
      int size = in.readInt();
      if (size < SAVED_FIFO || size >= 0 && path.length() > MAX_PATH || (total += Math.max(0, size)) > LIMIT || (mode & ~07777) != 0)
        throw new IOException("invalid file in ART data slot");
      Node n = new Node(size == SAVED_FOLDER);
      n.mode = mode;
      n.id = ++nextId;
      n.created = created;
      n.modified = modified;
      if (attrs) {
        int count = in.readInt();
        if (count <= 0 || count > 1 + (MAX_XATTR_BYTES - attrBytes) / XATTR_OVERHEAD)
          throw new IOException("invalid ART slot attribute count");
        for (int i = 0; i < count; i++) {
          String name = in.readUTF();
          int length = in.readInt();
          if (length < 0 || length > MAX_XATTR_VALUE || !validAttr(name) || n.xattrs != null && n.xattrs.containsKey(name))
            throw new IOException("invalid ART slot attribute");
          byte[] value = new byte[length];
          in.readFully(value);
          if (!setAttr(n, name, value)) throw new IOException("ART slot attributes exceed guest quota");
        }
      }
      tree.put(path, n);
      if (size == SAVED_FOLDER) continue;
      tree.subMap(path + "/", path + "0").clear(); // initial shared-storage folders that the app had replaced
      if (size == SAVED_FIFO) { n.fifo = true; continue; }
      if (size == SAVED_LINK) {
        n.target = in.readUTF();
        n.size = n.target.getBytes(StandardCharsets.UTF_8).length;
        if (n.size >= MAX_PATH) throw new IOException("invalid link in ART data slot");
        continue;
      }
      n.grow(size);
      for (int at = 0; at < size;) {
        int count = Math.min(buffer.length, size - at);
        in.readFully(buffer, 0, count);
        n.write(at, buffer, 0, count);
        at += count;
      }
      n.size = size;
    }
  }

  synchronized byte[] read(String path) throws IOException {
    String key = canonical(name(path).path);
    if (away(key) != null) try (InputStream in = open(key)) { return in.readAllBytes(); }
    Node n = node(key);
    if (n == null || n.folder()) throw new FileNotFoundException(path);
    return n.all();
  }

  /** The host file behind a guest database, or null when there is none and none may be made. */
  synchronized java.nio.file.Path database(String raw, boolean create) {
    String path = canonical(name(raw).path);
    ProcessFiles there = away(path);
    if (there != null) return there.database(path, create);
    Node n = node(path);
    if (n == null && (!create || !make(path, false, false))) return null;
    n = tree.get(path);
    if (n.folder() || n.fixed || n.pins != 0) return null;
    if (n.host != null) return n.host;
    try {
      java.nio.file.Path host = vm.framework.database.file(vm.processes);
      java.nio.file.Files.write(host, n.all());
      if (n.spill != null) n.spill.close();
      n.spill = HostChannel.open(host, java.nio.file.StandardOpenOption.READ, java.nio.file.StandardOpenOption.WRITE);
      n.bytes = null;
      return n.host = host;
    } catch (IOException e) { throw new UncheckedIOException(e); }
  }


  /** What changes when a file does, or null without the file. */
  synchronized String stamp(String raw) {
    Node n = node(canonical(name(raw).path));
    return n == null || n.folder() ? null : n.id + ":" + n.size + ":" + n.modified;
  }

  /** A copy for the caller to read and remove, or null when there is no such guest file. */
  java.nio.file.Path archive(String raw) throws IOException {
    if (stamp(raw) == null) return null;
    java.nio.file.Path copy = java.nio.file.Files.createTempFile("apksim-art-", ".apk");
    try (InputStream in = contents(raw)) {
      java.nio.file.Files.copy(in, copy, java.nio.file.StandardCopyOption.REPLACE_EXISTING);
    } catch (IOException | RuntimeException e) {
      java.nio.file.Files.deleteIfExists(copy);
      throw e;
    }
    return copy;
  }

  synchronized String[] databases() {
    String[] names = list(data + "/databases");
    return names == null ? new String[0] : Arrays.stream(names)
        .filter(name -> !name.endsWith("-journal") && !name.endsWith("-shm") && !name.endsWith("-wal")).toArray(String[]::new);
  }

  record Entry(long id, String path, long size, long modified, long allocated) {}

  // Native fstat must follow an open cursor even after its pathname is removed or reused.
  synchronized Entry status(String path, Obj file) {
    Node n = file == null ? node(canonical(name(path).path)) :
        file.data instanceof Cursor c ? c.remote == 0 ? c.node : c.stat() : null;
    return n == null ? null : new Entry(n.id, path, n.size, n.modified, n.allocated());
  }

  synchronized List<Entry> sharedFiles() {
    return sharedFiles(false);
  }

  synchronized List<Entry> sharedFilesIncludingHidden() {
    return sharedFiles(true);
  }

  private List<Entry> sharedFiles(boolean includeHidden) {
    List<Entry> result = new ArrayList<>();
    tree.forEach((path, node) -> {
      if (node.folder() || !path.startsWith(EXTERNAL + "/") || path.startsWith(EXTERNAL + "/Android/data/")
          || path.startsWith(EXTERNAL + "/Android/obb/")) return;
      if (!includeHidden && path.contains("/.")) return;
      if (includeHidden) {
        String name = path.substring(path.lastIndexOf('/') + 1);
        String dirPart = path.substring(EXTERNAL.length() + 1, path.lastIndexOf('/') + 1);
        if (dirPart.contains("/.") || dirPart.startsWith(".")) return;
        if (name.startsWith(".") && !name.startsWith(".pending-") && !name.startsWith(".trashed-")) return;
      }
      for (String dir = parent(path); dir != null; dir = parent(dir))
        if (tree.containsKey(dir + "/.nomedia")) return;
      result.add(new Entry(node.id, path, node.size, node.modified, node.allocated()));
    });
    return result;
  }

  synchronized boolean removeFile(String path) {
    return delete(canonical(name(path).path));
  }

  synchronized boolean ensureDirs(String path) {
    String key = canonical(name(path).path);
    return isDir(key) || make(key, true, true);
  }

  synchronized String resolveRelativeCase(String relative) {
    String[] parts = relative.split("/");
    String cur = EXTERNAL;
    StringBuilder out = new StringBuilder();
    for (String part : parts) {
      if (part.isEmpty()) continue;
      String matched = part;
      String[] existing = list(cur);
      if (existing != null) {
        for (String name : existing) {
          if (name.equalsIgnoreCase(part)) { matched = name; break; }
        }
      }
      cur = cur + "/" + matched;
      out.append(matched).append('/');
    }
    return out.toString();
  }

  synchronized byte[] readBytes(String path) throws IOException {
    Node n = node(canonical(name(path).path));
    if (n == null || n.folder()) throw new FileNotFoundException(path);
    return n.all();
  }

  // The process file protocol carries stat data only. Its temporary nodes cannot retain changes.
  synchronized boolean localAttributes(String path) { return path == null || away(path) == null; }

  synchronized byte[] getAttr(String path, String attr) {
    return getAttr(node(canonical(name(path).path)), attr);
  }

  synchronized byte[] getAttr(Node n, String attr) {
    if (n == null || n.xattrs == null) return null;
    byte[] v = n.xattrs.get(attr);
    return v == null ? null : v.clone();
  }

  synchronized boolean setAttr(String path, String attr, byte[] value) {
    return setAttr(node(canonical(name(path).path)), attr, value);
  }

  static boolean validAttr(String name) {
    // The user. namespace occupies five of Linux's 255 bytes.
    return !name.isEmpty() && name.indexOf(0) < 0 && name.getBytes(StandardCharsets.UTF_8).length <= 250;
  }

  // Count keys and map entries as well as values, so even empty attributes have a bound.
  private static int attrCost(String key, byte[] value) {
    // One byte of push provenance per file must still fit when the app filled the quota.
    if (value == null || key.equals("apksim.pushed") && value.length == 1) return 0;
    return XATTR_OVERHEAD + 2 * key.length() + value.length;
  }

  synchronized boolean setAttr(Node n, String attr, byte[] value) {
    if (n == null) return false;
    int delta = attrCost(attr, value) - attrCost(attr, n.xattrs == null ? null : n.xattrs.get(attr));
    if (delta > MAX_XATTR_BYTES - attrBytes) return false;
    attrBytes += delta;
    if (n.xattrs == null) n.xattrs = new HashMap<>();
    if (value == null) n.xattrs.remove(attr);
    else n.xattrs.put(attr, value.clone());
    return true;
  }

  private void releaseAttrs(Node n) {
    if (n.xattrs != null) {
      for (var attr : n.xattrs.entrySet()) attrBytes -= attrCost(attr.getKey(), attr.getValue());
      n.xattrs = null;
    }
  }

  synchronized List<String> listAttrs(String path) {
    return listAttrs(node(canonical(name(path).path)));
  }

  synchronized List<String> listAttrs(Node n) {
    if (n == null || n.xattrs == null) return List.of();
    return new ArrayList<>(n.xattrs.keySet());
  }

  private boolean isDir(String path) {
    if (path.length() > MAX_PATH) {
      Resolved r = resolveAt(path, true);
      return r.errno == 0 && r.node.folder();
    }
    String resolved = resolvePath(path);
    if (vm.framework != null && ArtProc.isDir(vm, resolved)) return true;
    install(resolved);
    cacerts(resolved);
    Node n = away(resolved) == null ? tree.get(resolved) : node(resolved);
    return n != null && n.folder();
  }

  private static String normalizeAliases(String raw) {
    String full = absolute(raw);
    if (full.startsWith("/data/data/")) full = "/data/user/0/" + full.substring("/data/data/".length());
    for (String alias : new String[]{"/sdcard", "/mnt/sdcard", "/storage/self/primary"}) {
      if (full.equals(alias) || full.startsWith(alias + "/")) full = EXTERNAL + full.substring(alias.length());
    }
    return full;
  }

  /**
   * Component-by-component path resolution matching POSIX/Linux errors:
   * empty -> ENOENT(2), component >255 -> ENAMETOOLONG(36), non-dir parent -> ENOTDIR(20), >40 symlink hops -> ELOOP(40).
   */
  synchronized Resolved resolvePath(String raw, boolean followLast) {
    if (raw != null && raw.length() > MAX_PATH) return new Resolved(raw, null, 36);
    return resolveAt(raw, followLast);
  }

  synchronized Resolved resolveAt(String raw, boolean followLast) {
    if (raw == null || raw.isEmpty()) return new Resolved("", null, 2);
    if (raw.length() > MAX_DIRECTORY_KEY || raw.indexOf('\0') >= 0) return new Resolved(raw, null, 36);
    String full = normalizeAliases(raw);
    // A split entry named in maps has offsets relative to the library. Open its existing
    // read-only view, and only for the exact entry selected by the loader.
    if (full.startsWith("/data/app/") && full.contains("!/")) {
      install(full);
      String file = full.substring(full.lastIndexOf('/') + 1);
      if (full.equals(splitLibraries.get(file))) full = libraryDir + "/" + file;
    }
    Deque<String> remaining = new ArrayDeque<>();
    for (String part : full.split("/")) if (!part.isEmpty()) remaining.addLast(part);
    String cur = "/";
    int hops = 0;
    while (!remaining.isEmpty()) {
      String part = remaining.removeFirst();
      if (part.length() > 255) return new Resolved(cur, null, 36);
      if (part.equals(".")) continue;
      if (part.equals("..")) {
        cur = parent(cur);
        if (cur == null) cur = "/";
        continue;
      }
      String next = cur.equals("/") ? "/" + part : cur + "/" + part;
      Node n = rawNode(next);
      boolean last = remaining.isEmpty();
      if (n == null) {
        if (last) return new Resolved(next, null, 2);
        return new Resolved("", null, 2);
      }
      if (n.target != null && (!last || followLast)) {
        if (n.target.startsWith("pipe:[") || n.target.startsWith("socket:[")) {
          if (last) return new Resolved(next, n, 0);
          return new Resolved(next, null, 20);
        }
        if (++hops > 40) return new Resolved(next, null, 40); // ELOOP
        String target = n.target;
        if (target.isEmpty()) return new Resolved(next, null, 2);
        Deque<String> expanded = new ArrayDeque<>();
        String base;
        if (target.startsWith("/")) {
          base = "/";
          target = normalizeAliases(target);
        } else {
          base = cur;
        }
        for (String tp : target.split("/")) if (!tp.isEmpty()) expanded.addLast(tp);
        while (!remaining.isEmpty()) expanded.addLast(remaining.removeFirst());
        remaining = expanded;
        cur = base;
        continue;
      }
      if (!last && !n.folder()) return new Resolved(next, null, 20); // ENOTDIR
      cur = next;
    }
    Node found = rawNode(cur);
    return new Resolved(cur, found, found == null ? 2 : 0);
  }

  synchronized WatchTarget resolveForWatch(String raw) {
    Resolved r = resolvePath(raw, true);
    if (r.errno != 0 || r.node == null) return new WatchTarget(0, null, false, r.errno != 0 ? r.errno : 2);
    if (r.node.id == 0) r.node.id = ++nextId;
    if (r.node.currentPath == null) r.node.currentPath = r.path;
    return new WatchTarget(r.node.id, r.path, r.node.folder(), 0);
  }

  synchronized int symlink(String target, String linkPath) {
    if (target == null || linkPath == null || linkPath.isEmpty()) return -2;
    if (target.getBytes(StandardCharsets.UTF_8).length >= MAX_PATH) return -36; // ENAMETOOLONG
    Resolved r = resolvePath(linkPath, false);
    if (r.errno == 0 && r.node != null) return -17; // EEXIST
    if (r.errno != 0 && r.errno != 2) return -r.errno;
    String key = r.path;
    String dir = parent(key);
    if (dir == null || !isDir(dir)) return -2;
    if (!writable(key)) return -13; // EACCES
    if (tree.size() + unlinked.size() >= MAX_ENTRIES) return -28; // ENOSPC
    Node n = new Node(false);
    n.target = target;
    n.mode = 0777;
    n.size = target.getBytes(StandardCharsets.UTF_8).length;
    n.id = ++nextId;
    n.currentPath = key;
    tree.put(key, n);
    tell(FileWatch.CREATE, key);
    notifyInotify(ArmInotify.IN_CREATE, n, key);
    return 0;
  }

  synchronized int mkfifo(String path, int mode) {
    if (path == null || path.isEmpty()) return -2;
    Resolved r = resolvePath(path, false);
    if (r.errno == 0 && r.node != null) return -17; // EEXIST
    if (r.errno != 0 && r.errno != 2) return -r.errno;
    String key = r.path;
    String dir = parent(key);
    if (dir == null || !isDir(dir)) return -2;
    if (!writable(key)) return -13;
    if (tree.size() + unlinked.size() >= MAX_ENTRIES) return -28;
    Node n = new Node(false);
    n.fifo = true;
    n.mode = mode & 07777;
    n.id = ++nextId;
    n.currentPath = key;
    tree.put(key, n);
    tell(FileWatch.CREATE, key);
    notifyInotify(ArmInotify.IN_CREATE, n, key);
    return 0;
  }

  synchronized String readlink(String raw) {
    Resolved r = resolvePath(raw, false);
    return r.errno == 0 && r.node != null ? r.node.target : null;
  }

  private String resolveForMutation(String path) {
    if (path == null || path.isEmpty() || path.equals("/")) return path;
    Resolved r = resolvePath(path, false);
    if (r.errno == 0 || (r.errno == 2 && !r.path.isEmpty())) return r.path;
    String p = parent(path);
    if (p == null) return normalizeAliases(path);
    String resolvedParent = resolveForMutation(p);
    String name = path.substring(path.lastIndexOf('/') + 1);
    return resolvedParent.equals("/") ? "/" + name : resolvedParent + "/" + name;
  }

  synchronized boolean mkdirAt(String path) {
    Resolved r = resolveAt(path, false);
    return r.errno == 2 && !r.path.isEmpty() && make(path, true, false, r.path, MAX_DIRECTORY_KEY);
  }

  private boolean make(String path, boolean folder, boolean parents) {
    return make(path, folder, parents, resolveForMutation(path), MAX_PATH);
  }

  private boolean make(String path, boolean folder, boolean parents, String key, int limit) {
    if (!writable(key) || has(key) || key.length() > limit) return false;
    ProcessFiles there = away(key);
    if (there != null) {
      if (!there.make(key, folder, parents)) return false;
      tell(FileWatch.CREATE, key);
      return true;
    }
    String dir = parent(key);
    if (!isDir(dir) && !(parents && make(dir, true, true))) return false;
    // Re-resolve after parents may have been created or resolved through a symlink.
    if (parents) {
      key = resolveForMutation(key);
      if (!writable(key) || has(key) || key.length() > MAX_PATH) return false;
    }
    if (tree.size() + unlinked.size() >= MAX_ENTRIES) return false;
    Node node = new Node(folder);
    node.id = ++nextId;
    node.currentPath = key;
    tree.put(key, node);
    tell(FileWatch.CREATE, key);
    notifyInotify(ArmInotify.IN_CREATE, node, key);
    return true;
  }

  synchronized Obj directory(String path) {
    String key = canonical(name(path).path);
    boolean fresh = !isDir(key);
    if (fresh && make(key, true, true)) mode(key, 0771); // as the system makes an app's folders
    else if (fresh) throw new Vm.Thrown(new IOException("Cannot create " + path));
    return file(path);
  }

  String tempDir() { return pathOf(directory(data + "/cache")); }

  // Reading a directory must not extract a library from the APK or follow a symbolic link.
  // Entries synthesized outside the tree may have no metadata here (DT_UNKNOWN).
  synchronized Info directoryEntry(String path) {
    Node n = tree.get(path);
    return n == null ? null : describe(path, n);
  }

  synchronized String[] walkChildren(String path) {
    Resolved r = resolveAt(path, true);
    if (r.errno != 0 || !r.node.folder() || !may(r.path, r.node, 4)) return null;
    return r.path.equals("/system/fonts") ? ArmFonts.bundledNames() : listResolved(r.path);
  }

  String[] list(String path) { return listResolved(resolvePath(path)); }

  private String[] listResolved(String resolved) {
    if (vm.framework != null) {
      String[] virt = ArtProc.list(vm, resolved);
      if (virt != null) return virt;
    }
    install(resolved + "/");
    if (resolved.equals("/system")) installSystemLibraries();
    cacerts(resolved + "/");
    if (!zonesLoaded && (resolved.equals("/system") || resolved.equals("/apex"))) installZones();
    if (!isDir(resolved)) return null;
    ProcessFiles there = away(resolved);
    if (there != null) return there.list(resolved);
    List<String> names = new ArrayList<>();
    String prefix = resolved.equals("/") ? "/" : resolved + "/";
    for (String key = tree.higherKey(prefix); key != null && key.startsWith(prefix);) {
      int end = key.indexOf('/', prefix.length());
      if (end < 0) names.add(key.substring(prefix.length()));
      // Skip everything below a child folder: '0' follows '/'.
      key = end < 0 ? tree.higherKey(key) : tree.ceilingKey(key.substring(0, end) + "0");
    }
    return names.toArray(String[]::new);
  }

  private boolean delete(String path) { return delete(path, true); }

  synchronized boolean removeAt(String path) {
    Resolved r = resolveAt(path, false);
    return r.errno == 0 && deleteResolved(r.path, true);
  }

  private boolean delete(String path, boolean notify) { return deleteResolved(resolveForMutation(path), notify); }

  private boolean deleteResolved(String key, boolean notify) {
    ProcessFiles there = away(key);
    if (there != null) {
      if (!there.delete(key)) return false;
      if (notify) tell(FileWatch.DELETE, key);
      return true;
    }
    Node n = tree.get(key);
    if (!writable(key) || n == null || n.folder() && listResolved(key).length > 0) return false;
    tree.remove(key);
    if (n.handles == 0) releaseAttrs(n);
    n.links = 0;
    if (n.handles > 0) unlinked.put(n, true);
    n.release();
    if (notify) {
      tell(FileWatch.DELETE, key);
      notifyInotify(ArmInotify.IN_DELETE, n, key);
    }
    return true;
  }

  private boolean rename(String src, String dst) {
    String from = resolveForMutation(src);
    String to = resolveForMutation(dst);
    ProcessFiles there = away(from);
    if (there != null) {
      if (!writable(to) || !there.rename(from, to)) return false;
      tell(FileWatch.MOVED_FROM, from);
      tell(FileWatch.MOVED_TO, to);
      return true;
    }
    Node n = tree.get(from), old = tree.get(to);
    if (n == null || !writable(from) || !writable(to) || !isDir(parent(to)) || to.startsWith(from + "/")) return false;
    if (from.equals(to)) return true;
    if (old != null && (old.folder() != n.folder() || old.folder() && list(to).length > 0)) return false;
    Map<String, Node> moved = new LinkedHashMap<>();
    String prefix = from + "/";
    for (String key : tree.tailMap(from, true).keySet()) {
      if (!key.startsWith(from)) break;
      if (!key.equals(from) && !key.startsWith(prefix)) continue;
      String newName = to + key.substring(from.length());
      if (newName.length() > MAX_PATH) return false;
      moved.put(newName, tree.get(key));
    }
    InotifyHook hook = inotify;
    if (old != null) {
      delete(to, false);
      if (hook != null && old.id != 0) hook.onDeleteSelf(old.id);
    }
    tree.keySet().removeIf(key -> key.equals(from) || key.startsWith(prefix));
    for (var e : moved.entrySet()) {
      e.getValue().currentPath = e.getKey();
      tree.put(e.getKey(), e.getValue());
    }
    tell(FileWatch.MOVED_FROM, from);
    tell(FileWatch.MOVED_TO, to);
    if (hook != null && n.id != 0) hook.onMove(from, to, n.id, n.folder());
    return true;
  }

  private Object[] asFiles(String prefix, String[] names) {
    if (names == null) return null;
    Object[] result = new Object[names.length];
    for (int i = 0; i < names.length; i++) result[i] = file(child(prefix, names[i]));
    vm.registerArray(result, "[" + FILE);
    return result;
  }

  private Object fileMethod(String key, Object receiver, Object[] args) throws IOException {
    switch (key) {
      case "<init>(Ljava/lang/String;)V" -> { ((Obj) receiver).data = name((String) args[0]); return null; }
      case "<init>(Ljava/net/URI;)V" -> {
        java.net.URI uri = (java.net.URI) vm.bridge.toHost(args[0], java.net.URI.class);
        if (!"file".equalsIgnoreCase(uri.getScheme()) || uri.getPath() == null) throw new IllegalArgumentException("URI scheme is not \"file\"");
        ((Obj) receiver).data = name(uri.getPath());
        return null;
      }
      case "listRoots()[Ljava/io/File;" -> { return asFiles(null, new String[]{"/"}); }
      case "<init>(Ljava/io/File;Ljava/lang/String;)V", "<init>(Ljava/lang/String;Ljava/lang/String;)V" -> {
        String dir = args[0] instanceof Obj ? pathOf(args[0]) : (String) args[0];
        ((Obj) receiver).data = name(child(dir, (String) args[1]));
        return null;
      }
      case "createTempFile(Ljava/lang/String;Ljava/lang/String;)Ljava/io/File;",
           "createTempFile(Ljava/lang/String;Ljava/lang/String;Ljava/io/File;)Ljava/io/File;" -> {
        String prefix = (String) args[0], suffix = args[1] == null ? ".tmp" : (String) args[1];
        if (prefix.length() < 3 || prefix.contains("/") || suffix.contains("/")) throw new Vm.Thrown(new IllegalArgumentException("temp file name"));
        String dir = args.length == 3 && args[2] != null ? pathOf(args[2]) : tempDir();
        String path = canonical(dir);
        if (!isDir(path)) throw new IOException("No such file or directory: " + dir);
        do { path = canonical(name(child(dir, prefix + (++serial) + suffix)).path); } while (has(path));
        if (!make(path, false, false)) throw new IOException("Cannot create temporary file");
        return file(path);
      }
    }
    if (receiver == null) throw new UnsupportedOperationException(FILE + "." + key);
    String p = pathOf(receiver);
    String path = p.isEmpty() ? "" : canonical(p);
    Node n = node(path);
    // The APK still exists for a guest launched from DEX files alone.
    if (n == null && (key.equals("exists()Z") || key.equals("isFile()Z"))
        && path.equals(vm.framework.context.sourceDir())) return 1;
    return switch (key) {
      case "getPath()Ljava/lang/String;", "toString()Ljava/lang/String;" -> p;
      case "getName()Ljava/lang/String;" -> p.substring(p.lastIndexOf('/') + 1);
      case "getParent()Ljava/lang/String;" -> parent(p);
      case "getParentFile()Ljava/io/File;" -> parent(p) == null ? null : file(parent(p));
      case "getAbsolutePath()Ljava/lang/String;" -> absolute(p);
      case "getAbsoluteFile()Ljava/io/File;" -> file(absolute(p));
      case "getCanonicalPath()Ljava/lang/String;" -> resolvePath(p);
      case "getCanonicalFile()Ljava/io/File;" -> file(resolvePath(p));
      case "isAbsolute()Z" -> bit(p.startsWith("/"));
      case "isHidden()Z" -> bit(p.startsWith(".", p.lastIndexOf('/') + 1));
      case "equals(Ljava/lang/Object;)Z" -> bit(args[0] instanceof Obj o && o.data instanceof Name other && p.equals(other.path));
      case "hashCode()I" -> p.hashCode() ^ 1234321;
      case "compareTo(Ljava/io/File;)I", "compareTo(Ljava/lang/Object;)I" -> p.compareTo(pathOf(args[0]));
      case "exists()Z" -> bit(n != null);
      case "canRead()Z" -> bit(n != null && may(path, n, 4));
      case "canWrite()Z" -> bit(n != null && may(path, n, 2));
      case "isDirectory()Z" -> bit(n != null && n.folder());
      case "isFile()Z" -> bit(n != null && !n.folder());
      case "length()J" -> n == null ? 0L : n.size;
      case "lastModified()J" -> n == null ? 0L : n.modified;
      case "setLastModified(J)Z" -> {
        long time = (long) args[0];
        if (time < 0) throw new Vm.Thrown(new IllegalArgumentException("Negative time"));
        yield bit(modified(path, time));
      }
      case "mkdir()Z", "mkdirs()Z" -> bit(make(path, true, key.equals("mkdirs()Z")));
      case "createNewFile()Z" -> {
        if (n != null) yield 0;
        if (!make(path, false, false)) throw new IOException("Cannot create " + path);
        yield 1;
      }
      case "delete()Z" -> bit(delete(path));
      case "renameTo(Ljava/io/File;)Z" -> bit(rename(path, canonical(pathOf(args[0]))));
      case "list()[Ljava/lang/String;" -> list(path);
      case "listFiles()[Ljava/io/File;" -> asFiles(p, list(path));
      case "deleteOnExit()V" -> null; // Every file of this file system goes with the process.
      case "canExecute()Z" -> bit(n != null && may(path, n, 1));
      case "setReadable(Z)Z", "setReadable(ZZ)Z" -> rights(path, n, 0444, args);
      case "setWritable(Z)Z", "setWritable(ZZ)Z" -> rights(path, n, 0222, args);
      case "setExecutable(Z)Z", "setExecutable(ZZ)Z" -> rights(path, n, 0111, args);
      case "setReadOnly()Z" -> rights(path, n, 0222, 0, 0);
      case "getTotalSpace()J" -> n == null ? 0L : DeviceStorage.BLOCKS * DeviceStorage.BLOCK;
      case "getFreeSpace()J", "getUsableSpace()J" -> n == null ? 0L : freeBlocks() * DeviceStorage.BLOCK;
      case "toURI()Ljava/net/URI;" -> uri(absolute(p), n);
      case "toURL()Ljava/net/URL;" -> GuestNet.url(vm, null, uri(absolute(p), n).toString());
      case "toPath()Ljava/nio/file/Path;" -> vm.nio.path(p);
      default -> throw new UnsupportedOperationException(FILE + "." + key);
    };
  }

  private int rights(String path, Node n, int bits, Object... args) {
    if (n == null || !writable(path)) return 0;
    if (args.length < 2 || (int) args[1] != 0) bits &= 0700; // for the owner only
    return bit(mode(path, (int) args[0] != 0 ? n.mode | bits : n.mode & ~bits));
  }

  private static java.net.URI uri(String path, Node n) {
    try { return new java.net.URI("file", null, n != null && n.folder() && !path.endsWith("/") ? path + "/" : path, null); }
    catch (java.net.URISyntaxException e) { throw new IllegalArgumentException(e); }
  }

  // The system occupies the rest of the simulated volume. Only the guest quota is writable.
  synchronized long freeBlocks() { return (LIMIT - used(null)) / DeviceStorage.BLOCK; }

  private long used(Node except) {
    long used = 0;
    for (Node other : tree.values()) if (other != except && !other.fixed) used += other.allocated();
    for (Node other : unlinked.keySet()) if (other != except) used += other.allocated();
    return used;
  }

  // The filters are guest code. They run without the file system's lock.
  private Object filtered(String key, Object self, Object filter) {
    String path = pathOf(self);
    String[] names;
    synchronized (this) { names = path.isEmpty() ? null : list(canonical(path)); }
    if (names == null) return null;
    List<String> kept = new ArrayList<>();
    for (String name : names) {
      if (filter == null || (key.contains("FilenameFilter")
          ? (int) vm.call(filter, "accept", "(Ljava/io/File;Ljava/lang/String;)Z", self, name) != 0
          : (int) vm.call(filter, "accept", "(Ljava/io/File;)Z", file(child(path, name))) != 0)) kept.add(name);
    }
    String[] result = kept.toArray(String[]::new);
    return key.startsWith("listFiles") ? asFiles(path, result) : result;
  }

  // ---- java.nio.file (GuestNio) ----

  record Info(boolean folder, long size, long modified, long created, long id, int mode, boolean own, int kind, int links) {
    Info(boolean folder, long size, long modified, long created, long id, int mode, boolean own) {
      this(folder, size, modified, created, id, mode, own, folder ? 0040000 : 0100000, folder ? 2 : 1);
    }
    boolean symlink() { return kind == 0120000; }
  }

  synchronized Info info(String path) { return info(path, true); }

  synchronized Info lstatInfo(String path) { return info(path, false); }

  synchronized Info info(String path, boolean follow) {
    Resolved r = resolvePath(path, follow);
    return r.errno != 0 || r.node == null ? null : describe(r.path, r.node);
  }

  synchronized Info describe(String path, Node n) {
    boolean own = path == null || writable(path) || path.equals(data)
        || path.equals("/proc/self") || path.startsWith("/proc/self/")
        || path.equals("/proc/" + Processes.pid()) || path.startsWith("/proc/" + Processes.pid() + "/");
    boolean shared = path != null && (path.equals(EXTERNAL) || path.startsWith(EXTERNAL + "/"));
    int mode = shared ? n.folder() ? 0770 : 0660
        : own || ArtProc.EXECUTABLE.equals(path) ? n.mode
        : n.folder() || path.endsWith(".so") ? 0755 : 0644;
    int kind = n.target != null ? 0120000 : n.fifo ? 0010000 : n.folder() ? 0040000
        : path != null && path.startsWith("/dev/") ? 0020000 : 0100000;
    int links = n.links == 0 ? 0 : n.folder() ? 2 : n.links;
    return new Info(n.folder(), n.size, n.modified, n.created, n.id, mode, own, kind, links);
  }
  /** Changes the owner's and others' rights. Shared storage keeps its own, whatever is asked. */
  synchronized boolean mode(String path, int mode) {
    Resolved r = resolvePath(path, true);
    if (r.errno != 0 || r.node == null) return false;
    String key = r.path;
    Node n = r.node;
    if (!writable(key) && !key.equals(data)) return false;
    ProcessFiles there = away(key);
    if (there != null) return there.mode(key, mode);
    n.mode = mode & 07777;
    notifyInotify(ArmInotify.IN_ATTRIB, n, key);
    return true;
  }
  synchronized boolean may(String path, Node n, int bits) {
    Info i = describe(path, n);
    int mask = i.own || path.equals(EXTERNAL) ? bits << 6 : bits;
    return (i.mode & mask) == mask;
  }
  synchronized String[] children(String path) { return list(canonical(name(path).path)); }
  synchronized boolean create(String path, boolean folder) { return create(path, folder, false); }
  synchronized boolean create(String path, boolean folder, boolean parents) { return make(canonical(name(path).path), folder, parents); }
  synchronized boolean remove(String path) { return delete(canonical(name(path).path)); }
  synchronized boolean move(String from, String to) { return rename(canonical(name(from).path), canonical(name(to).path)); }
  synchronized boolean modified(String path, long time) {
    Resolved r = resolvePath(path, true);
    if (r.errno != 0 || r.node == null) return false;
    String key = r.path;
    Node n = r.node;
    if (!writable(key)) return false;
    ProcessFiles there = away(key);
    if (there == null) n.modified = time;
    else if (!there.modified(key, time)) return false;
    tell(FileWatch.ATTRIB, key);
    notifyInotify(ArmInotify.IN_ATTRIB, n, key);
    return true;
  }
  synchronized boolean mayWrite(String path) { return writable(canonical(name(path).path)); }
  static String real(String path) { return canonical(name(path).path); }
  /** What a java.io.File, or the path a guest gave as text, holds. */
  InputStream contents(Object file) throws IOException { return open(canonical(name(file instanceof String s ? s : pathOf(Objects.requireNonNull(file))).path)); }
  synchronized InputStream open(String path) throws IOException { return new Cursor(path, false, false, false).input; }
  synchronized OutputStream create(String path) throws IOException { return new Cursor(path, true, false, true).output; }
  synchronized GuestChannel open(String path, boolean read, boolean write, boolean append, boolean truncate) throws IOException {
    Cursor c = new Cursor(path, write, append, truncate);
    return c.channel(read);
  }

  private static String simple(Object value) {
    String name = Objects.requireNonNull((String) value);
    if (name.contains("/") || name.equals(".") || name.equals(".."))
      throw new Vm.Thrown(new IllegalArgumentException("Expected a file name"));
    return name;
  }

  static boolean contextMethod(String key) {
    return switch (key) {
      case "getDataDir()Ljava/io/File;", "getFilesDir()Ljava/io/File;", "getCacheDir()Ljava/io/File;",
           "getDatabasePath(Ljava/lang/String;)Ljava/io/File;", "getCodeCacheDir()Ljava/io/File;", "getNoBackupFilesDir()Ljava/io/File;",
           "getDir(Ljava/lang/String;I)Ljava/io/File;", "getExternalFilesDir(Ljava/lang/String;)Ljava/io/File;",
           "getExternalCacheDir()Ljava/io/File;", "getExternalFilesDirs(Ljava/lang/String;)[Ljava/io/File;",
           "getExternalMediaDirs()[Ljava/io/File;", "getObbDir()Ljava/io/File;", "getObbDirs()[Ljava/io/File;",
           "getExternalCacheDirs()[Ljava/io/File;", "getFileStreamPath(Ljava/lang/String;)Ljava/io/File;",
           "fileList()[Ljava/lang/String;", "deleteFile(Ljava/lang/String;)Z",
           "openFileInput(Ljava/lang/String;)Ljava/io/FileInputStream;",
           "openFileOutput(Ljava/lang/String;I)Ljava/io/FileOutputStream;" -> true;
      default -> false;
    };
  }

  synchronized Object context(String key, Object[] args) {
    if (key.startsWith("getExternal") || key.startsWith("getObb")) {
      String shared = key.contains("Media") ? external.replace("/Android/data/", "/Android/media/") : key.contains("Obb") ? external.replace("/Android/data/", "/Android/obb/") : null;
      String subdir = shared != null ? null : key.contains("Cache") ? "cache" : args[0] == null ? "files" : "files/" + simple(args[0]);
      Obj dir = directory(shared != null ? shared : external + "/" + subdir);
      if (!key.contains("Dirs(")) return dir;
      Obj[] dirs = {dir};
      vm.registerArray(dirs, "[" + FILE);
      return dirs;
    }
    switch (key) {
      case "getDataDir()Ljava/io/File;": return directory(data);
      case "getDatabasePath(Ljava/lang/String;)Ljava/io/File;":
        String path = (String) args[0];
        if (path.startsWith("/")) return file(path);
        directory(data + "/databases");
        return file(data + "/databases/" + simple(path));
      case "getCacheDir()Ljava/io/File;": return directory(data + "/cache");
      case "getCodeCacheDir()Ljava/io/File;": return directory(data + "/code_cache");
      case "getNoBackupFilesDir()Ljava/io/File;": return directory(data + "/no_backup");
      case "getDir(Ljava/lang/String;I)Ljava/io/File;": return directory(data + "/app_" + simple(args[0]));
    }
    Obj dir = directory(files);
    if (key.startsWith("getFilesDir(")) return dir;
    if (key.startsWith("fileList(")) return list(files);
    String path = child(files, simple(args[0]));
    if (key.startsWith("getFileStreamPath(")) return file(path);
    if (key.startsWith("deleteFile(")) return bit(delete(path));
    if (key.startsWith("openFileInput(")) {
      Obj in = new Obj(IN);
      vm.call(in, "<init>", "(Ljava/lang/String;)V", path);
      return in;
    }
    int mode = (int) args[1];
    if ((mode & ~0x8000) != 0) throw new Vm.Thrown(new SecurityException("Only private and append modes are supported"));
    Obj out = new Obj(OUT);
    vm.call(out, "<init>", "(Ljava/lang/String;Z)V", path, bit(mode != 0));
    return out;
  }

  /** The host stream of a random access file, sharing its position. */
  Object stream(Obj file, boolean write) {
    Cursor cursor = (Cursor) file.data;
    if (write && !cursor.write) throw new Vm.Thrown(new IOException("Read only"));
    return write ? cursor.output : cursor.input;
  }

  // A translated mapping owns a pin even after close(fd). Reserve the usual doubling
  // space for a small file's next extension before publishing any array to the guest.
  synchronized Node pin(Obj file, int size) {
    Node n = backing(file, size, true);
    if (n != null) n.pin();
    return n;
  }

  // The host bridge requires an array of exactly the requested length.
  synchronized byte[] sharedBytes(Obj file, int size) {
    Node n = backing(file, size, false);
    return n == null ? null : n.bytes;
  }

  private Node backing(Obj file, int size, boolean translated) {
    if (file == null || !(file.data instanceof Cursor c) || !c.write || c.node == null || c.remote != 0
        || size <= 0 || size != c.node.size || c.node.host != null) return null;
    Node n = c.node;
    if (n.pins != 0) return translated ? n : null;
    int capacity = translated && size < SPILL ? Math.min(SPILL, 2 * size) : size;
    if (n.spill != null || n.bytes.length != capacity) {
      byte[] all = new byte[capacity];
      try { n.read(0, all, 0, size); } catch (IOException e) { return null; }
      if (n.spill != null) try { n.spill.close(); } catch (IOException ignored) {} // now in memory
      n.spill = null;
      n.bytes = all;
    }
    return n;
  }

  /** F_SETFL changes the status of the open file, including all its duplicates. */
  static final class Append { volatile boolean enabled; }

  /** One open file: the position shared by its stream, its channel and its descriptor. */
  final class Cursor implements Closeable, Bridge.Internal {
    private Node node;
    final long[] place; // the position, shared by duplicates of the descriptor
    final String path;
    private int remote; // the default process's number for it, when that keeps the file
    private int[] uses; // of that number, by duplicates
    final boolean write;
    final Append status;
    boolean read = true;
    private GuestChannel channel;
    private Closeable stream; // only for a channel borrowing a parcel stream's descriptor
    private Set<Cursor> views; // such channels on this open file, possibly through different duplicates
    Runnable onClose;

    Cursor(String raw, boolean write, boolean append, boolean truncate) throws IOException {
      Resolved resolved = resolvePath(raw, true);
      if (resolved.errno == 20) throw new FileNotFoundException(raw + ": open failed: ENOTDIR (Not a directory)");
      if (resolved.errno == 40) throw new FileNotFoundException(raw + ": open failed: ELOOP (Too many symbolic links encountered)");
      if (resolved.errno == 36) throw new FileNotFoundException(raw + ": open failed: ENAMETOOLONG (File name too long)");
      path = resolved.path.isEmpty() ? canonical(name(raw).path) : resolved.path;
      status = new Append();
      status.enabled = append;
      ProcessFiles there = away(path);
      if (there != null) {
        this.write = write;
        place = new long[1];
        remote = there.open(path, write, truncate);
        uses = new int[]{1};
        node = new Node(false); // only its locks count
        tell(FileWatch.OPEN, path);
        return;
      }
      if (write && !tree.containsKey(path)) make(path, false, false);
      Node n = GuestFiles.this.node(path);
      if (n == null || n.folder() || write && !writable(path))
        throw new FileNotFoundException(raw + ": open failed: " + (n == null ? "ENOENT (No such file or directory)"
            : n.folder() ? "EISDIR (Is a directory)" : "EACCES (Permission denied)"));
      if (((write ? 0200 : 0400) & n.mode) == 0 && writable(path) && !path.startsWith(EXTERNAL + "/"))
        throw new FileNotFoundException(raw + ": open failed: EACCES (Permission denied)");
      node = n;
      place = new long[1];
      this.write = write;
      if (truncate) resize(0);
      n.handles++;
      tell(FileWatch.OPEN, path);
      notifyInotify(ArmInotify.IN_OPEN, n, path);
    }

    /** Another descriptor of the same open file. */
    Cursor(Cursor from) throws IOException { this(from, true); }

    /** A positional writer may keep a private offset, even when resize clamps the cursor. */
    Cursor(Cursor from, boolean sharePosition) throws IOException { this(from, sharePosition, from.write); }

    /** A service may hand out a read-only view of its anonymous file. Never upgrade access. */
    Cursor(Cursor from, boolean sharePosition, boolean writable) throws IOException {
      node = from.current();
      place = sharePosition ? from.place : new long[1];
      path = from.path;
      write = from.write && writable;
      status = from.status;
      read = from.read;
      node.handles++;
      if ((remote = from.remote) != 0) (uses = from.uses)[0]++;
    }

    /** Borrow the file without acquiring another handle. The stream owns a single descriptor,
     * while its duplicates share the position and status, including changes made after getChannel. */
    private Cursor(Cursor from, Closeable stream, boolean input) {
      this.stream = stream;
      node = from.node;
      remote = from.remote;
      path = from.path;
      place = from.place;
      status = from.status;
      read = input && from.read;
      write = !input && from.write;
      channel = new GuestChannel(this, read);
    }

    /** A file without a name. */
    Cursor() {
      node = new Node(false);
      node.id = ++nextId;
      node.handles = 1;
      unlinked.put(node, true);
      place = new long[1];
      path = null;
      write = true;
      status = new Append();
    }

    private Node current() throws IOException {
      if (node == null) throw new IOException("Stream Closed");
      return node;
    }
    Node node() { return node; }
    boolean open() { return node != null; }
    private Node stat() {
      if (node == null) return null;
      Info i;
      try { i = vm.processes.files.stat(remote); } catch (IOException e) { throw new UncheckedIOException(e); }
      Node n = new Node(false);
      n.size = i.size;
      n.modified = i.modified;
      n.created = i.created;
      n.id = i.id;
      n.mode = i.mode;
      return n;
    }

    GuestChannel channel(boolean read) {
      synchronized (GuestFiles.this) { return channel == null ? channel = new GuestChannel(this, read) : channel; }
    }

    private GuestChannel streamChannel(Obj stream, Descriptors.Fd fd, boolean input) throws IOException {
      synchronized (GuestFiles.this) {
        if (Beans.value(stream, "@channel", CHANNEL) instanceof GuestChannel cached) return cached;
        Cursor view = new Cursor(this, (Closeable) stream.data, input);
        if (fd.closed) view.channel.close();
        else {
          // A registered descriptor must not keep an abandoned adopting parcel alive through its stream.
          if (views == null) views = Collections.newSetFromMap(new WeakHashMap<>());
          views.add(view);
        }
        Beans.set(stream, "@channel", view.channel);
        return view.channel;
      }
    }

    List<GuestChannel.Lock> locks() { return node == null ? List.of() : node.locks; }
    Object lock() { return GuestFiles.this; }

    @Override public void close() {
      if (stream != null) {
        synchronized (GuestFiles.this) {
          if (node != null) node.locks.removeIf(lock -> lock.channel() == channel);
          node = null;
        }
        Descriptors.Fd fd = Descriptors.descriptor(stream);
        if (!fd.closed) Descriptors.close(vm, fd);
        return;
      }
      Runnable hook;
      synchronized (GuestFiles.this) {
        if (node == null) return;
        Node closing = node;
        node.locks.removeIf(lock -> lock.channel() == channel);
        node.handles--;
        if (remote != 0 && --uses[0] == 0) vm.processes.files.close(remote);
        if (unlinked.containsKey(node) && node.handles == 0) {
          unlinked.remove(node);
          releaseAttrs(node);
          node.release();
        }
        node = null;
        hook = onClose;
        onClose = null;
        String current = closing.currentPath != null ? closing.currentPath : path;
        tell(write ? FileWatch.CLOSE_WRITE : FileWatch.CLOSE_NOWRITE, current);
        notifyInotify(write ? ArmInotify.IN_CLOSE_WRITE : ArmInotify.IN_CLOSE_NOWRITE, closing, current);
      }
      if (hook != null) hook.run();
    }

    long size() throws IOException { synchronized (GuestFiles.this) { return remote == 0 ? current().size : Objects.requireNonNullElse(stat(), current()).size; } }

    // Check EOF and enlarge the file under the same lock as writes. A racing write past the
    // requested end must survive. KEEP_SIZE charges guest quota without growing the backing file.
    int allocate(long end, boolean keepSize) {
      synchronized (GuestFiles.this) {
        if (node == null || !write) return 9;
        if (node.fifo) return 29;
        if (keepSize && remote != 0) return 95;
        try {
          if (end <= size()) return 0;
          if (keepSize) {
            if (end > LIMIT - used(node)) return 28;
            node.reserved = Math.max(node.reserved, (int) end);
          } else {
            long position = place[0];
            resize(end);
            place[0] = position;
          }
          return 0;
        } catch (IOException e) { return 28; }
      }
    }

    void resize(long requested) throws IOException { resize(requested, true); }

    private void resize(long requested, boolean clampPosition) throws IOException {
      synchronized (GuestFiles.this) {
        Node n = current();
        if (!write) throw new IOException("Read only");
        if (requested < 0) throw new IOException("Invalid length");
        if (remote != 0) {
          vm.processes.files.resize(remote, requested);
          tell(FileWatch.MODIFY, path);
          if (clampPosition && place[0] > requested) place[0] = requested;
          return;
        }
        if (requested > n.size && requested > LIMIT - used(n)) throw new IOException("write failed: ENOSPC (No space left on device)");
        int size = (int) requested;
        if (size > n.size) n.grow(size);
        n.truncate(size);
        if (size <= n.size || size >= n.reserved) n.reserved = 0;
        n.size = size;
        n.modified = System.currentTimeMillis();
        if (clampPosition) {
          String current = n.currentPath != null ? n.currentPath : path;
          tell(FileWatch.MODIFY, current);
          notifyInotify(ArmInotify.IN_MODIFY, n, current);
          if (place[0] > size) place[0] = size;
        }
      }
    }

    /** Reads at a place without moving the place[0]. -1 at the end of the file. */
    int read(long at, byte[] buf, int off, int len) throws IOException {
      synchronized (GuestFiles.this) {
        Objects.checkFromIndexSize(off, len, buf.length);
        if (!read) throw new IOException("Write only");
        if (remote != 0) {
          current();
          return len == 0 ? 0 : vm.processes.files.read(remote, at, buf, off, len);
        }
        long left = current().size - at;
        if (len == 0) return 0;
        if (left <= 0) return -1;
        int count = (int) Math.min(len, left);
        node.read(at, buf, off, count);
        tell(FileWatch.ACCESS, path);
        return count;
      }
    }

    // Return the end chosen by the file owner. Only sequential callers advance
    // the shared position. An append may race other processes before this write.
    long write(long at, byte[] buf, int off, int len) throws IOException {
      synchronized (GuestFiles.this) {
        Objects.checkFromIndexSize(off, len, buf.length);
        Node n = current();
        if (!write) throw new IOException("Read only");
        if (len == 0) return at;
        if (remote != 0) {
          long end = vm.processes.files.write(remote, at, buf, off, len, status.enabled);
          tell(FileWatch.MODIFY, path);
          return end;
        }
        if (status.enabled) at = n.size;
        long end = Math.max(at, at + len); // past the quota in any case when the sum overflows
        if (end > n.size) resize(end, false);
        n.write(at, buf, off, len);
        n.modified = System.currentTimeMillis();
        String current = n.currentPath != null ? n.currentPath : path;
        tell(FileWatch.MODIFY, current);
        notifyInotify(ArmInotify.IN_MODIFY, n, current);
        return end;
      }
    }

    final InputStream input = new FileInput();
    final class FileInput extends InputStream {
      private final byte[] one = new byte[1];
      Cursor cursor() { return Cursor.this; }
      @Override public int available() throws IOException { return (int) Math.max(0, Math.min(Integer.MAX_VALUE, size() - place[0])); }
      @Override public int read() throws IOException {
        synchronized (GuestFiles.this) { return read(one, 0, 1) < 0 ? -1 : one[0] & 255; }
      }
      @Override public int read(byte[] buf, int off, int len) throws IOException {
        synchronized (GuestFiles.this) {
          int count = Cursor.this.read(place[0], buf, off, len);
          if (count > 0) place[0] += count;
          return count;
        }
      }
      // Android seeks: a skip may pass the end of the file and the next read answers -1.
      @Override public long skip(long n) throws IOException {
        synchronized (GuestFiles.this) {
          current();
          long next = Math.max(0, place[0] + Math.min(n, Long.MAX_VALUE - place[0])), moved = next - place[0];
          place[0] = next;
          return moved;
        }
      }
      @Override public void close() { Cursor.this.close(); }
    }

    final OutputStream output = new FileOutput();
    final class FileOutput extends OutputStream {
      Cursor cursor() { return Cursor.this; }
      @Override public void write(int value) throws IOException { write(new byte[]{(byte) value}, 0, 1); }
      @Override public void write(byte[] buf, int off, int len) throws IOException {
        synchronized (GuestFiles.this) {
          place[0] = Cursor.this.write(place[0], buf, off, len);
        }
      }
      @Override public void close() { Cursor.this.close(); }
    }
  }

  private Object random(Cursor c, Obj self, String name, String desc, String[] params, Object[] a) throws IOException {
    switch (name + desc) {
      case "close()V": c.close(); return null;
      case "length()J": return c.size();
      case "setLength(J)V": c.resize((long) a[0]); return null;
      case "getFilePointer()J": c.size(); return c.place[0];
      case "seek(J)V":
        c.size();
        long next = (long) a[0];
        if (next < 0) throw new IOException("Invalid seek");
        c.place[0] = next;
        return null;
    }
    if (name.equals("read")) return Core.invoke(vm, base(IN), name, desc, params, c.input, a);
    if (name.startsWith("read") || name.equals("skipBytes"))
      return Core.invoke(vm, "Ljava/io/DataInput;", name, desc, params, new DataInputStream(c.input), a);
    if (desc.equals("([B)V") && name.equals("write") || desc.equals("([BII)V") || desc.equals("(I)V") && name.equals("write"))
      return Core.invoke(vm, base(OUT), name, desc, params, c.output, a);
    if (name.startsWith("write"))
      return Core.invoke(vm, "Ljava/io/DataOutput;", name, desc, params, new DataOutputStream(c.output), a);
    throw new UnsupportedOperationException(RANDOM + "." + name + desc);
  }

  /** An unnamed file, open for reading and writing. */
  synchronized Cursor unnamed() { return new Cursor(); }
  synchronized Cursor cursor(String path, boolean write, boolean append, boolean truncate) throws IOException { return new Cursor(path, write, append, truncate); }
  synchronized Cursor cursor(Cursor from) throws IOException { return new Cursor(from); }

  /** Each write sends the current append flag so the hub can choose EOF under its file lock. */
  synchronized Cursor descriptor(String path, boolean read, boolean write, boolean append, boolean truncate, long offset)
      throws IOException {
    Cursor c = new Cursor(path, write, append, truncate);
    try {
      c.read = read;
      c.place[0] = offset >= 0 ? offset : append ? c.size() : 0;
      return c;
    } catch (Throwable failure) {
      c.close();
      throw failure;
    }
  }

  synchronized Info info(Cursor c) { return c.node == null ? null : describe(c.path, c.remote == 0 ? c.node : c.stat()); }
  synchronized boolean mode(Cursor c, int mode) {
    if (c.node == null || c.node.fixed) return false;
    c.node.mode = mode & 07777;
    return true;
  }

  /** Called after close or detach, outside the descriptor table lock. Never take the channel's
   * close lock under the filesystem lock: a concurrent channel.close() takes them in reverse. */
  static void invalidateChannels(Descriptors.Fd fd) {
    if (fd.host != null) {
      List<TestFileChannel> closing;
      synchronized (fd) {
        if (fd.testViews == null) return;
        closing = new ArrayList<>(fd.testViews);
        fd.testViews = null;
      }
      for (TestFileChannel channel : closing) {
        try { channel.close(); } catch (IOException e) { throw new UncheckedIOException(e); }
      }
      return;
    }
    if (fd.file == null) return;
    Cursor c = (Cursor) fd.file.data;
    List<GuestChannel> closing;
    synchronized (c.lock()) {
      if (c.views == null) return;
      closing = new ArrayList<>();
      c.views.removeIf(view -> {
        if (Descriptors.descriptor(view.stream) != fd) return false;
        closing.add(view.channel);
        return true;
      });
    }
    for (GuestChannel channel : closing) {
      try { channel.close(); } catch (IOException e) { throw new UncheckedIOException(e); }
    }
  }

  private static Cursor cursor(Object data) {
    return data instanceof Cursor c ? c : data instanceof Cursor.FileInput in ? in.cursor() : data instanceof Cursor.FileOutput out ? out.cursor() : null;
  }

  private Object descriptor(Obj self, String key) throws IOException {
    switch (key) {
      case "<init>()V": self.data = ""; return null;
      case "valid()Z":
        if (self.data instanceof Descriptors.Fd fd) return bit(!fd.closed);
        return self.data instanceof Cursor c ? bit(c.open()) : self.data instanceof Descriptors.End e ? bit(e.open()) : bit(!self.data.equals(""));
      // Contents are in this process already, so there is no later write to wait for.
      case "sync()V":
        if (self.data instanceof Descriptors.Fd fd && !fd.closed && fd.host != null) { fd.host.force(true); return null; }
        if (self.data instanceof Cursor c && c.open()) return null;
        throw new SyncFailedException("sync failed");
      default: throw new UnsupportedOperationException(DESCRIPTOR + "." + key);
    }
  }

  Object invoke(String owner, String name, String desc, String[] params, Object receiver, Object[] args) throws IOException {
    Obj self = (Obj) receiver;
    if (owner.equals(DESCRIPTOR)) return descriptor(self, name + desc);
    if (name.equals("getChannel")) {
      boolean input = !owner.equals(OUT);
      Descriptors.Fd fd = Descriptors.descriptor(self.data);
      if (fd != null && fd.file != null) return ((Cursor) fd.file.data).streamChannel(self, fd, input);
      if (fd != null && fd.host != null) synchronized (fd) {
        if (Beans.value(self, "@channel", CHANNEL) instanceof TestFileChannel cached) return cached;
        TestFileChannel view = new TestFileChannel(fd, (Closeable) self.data, input);
        if (fd.closed) view.close();
        else {
          if (fd.testViews == null) fd.testViews = Collections.newSetFromMap(new WeakHashMap<>());
          fd.testViews.add(view);
        }
        Beans.set(self, "@channel", view);
        return view;
      }
      Cursor c = cursor(self.data);
      if (c == null) throw new UnsupportedOperationException("getChannel on a stream without a guest file");
      return c.channel(input);
    }
    if (name.equals("getFD")) {
      Descriptors.Fd parcel = Descriptors.descriptor(self.data);
      if (parcel != null) return parcel.handle();
      Obj fd = new Obj(DESCRIPTOR);
      Cursor c = cursor(self.data);
      fd.data = c != null ? c : self.data instanceof Descriptors.End end ? end : Objects.requireNonNull(c);
      return fd;
    }
    if (owner.equals(FILE)) {
      if (params.length == 1 && name.startsWith("list")) return filtered(name + desc, self, args[0]);
      synchronized (this) { return fileMethod(name + desc, receiver, args); }
    }
    if (name.equals("<init>")) { open(owner, self, params, args); return null; }
    if (owner.equals(RANDOM)) return random((Cursor) self.data, self, name, desc, params, args);
    // Buffered readers and writers can acquire their own locks before reaching a Cursor.
    // Do not hold the guest filesystem lock while invoking them.
    Object result = Core.invoke(vm, base(owner), name, desc, params, self.data, args);
    return result == self.data ? self : result;
  }

  /** FileInputStream.getFD and fstat refer to the same simulated device even though its bytes have no cursor. */
  static final class DeviceInput extends FilterInputStream implements Descriptors.End {
    final String path;
    private volatile boolean open = true;
    DeviceInput(String path) { super(device(path)); this.path = path; }
    @Override public boolean open() { return open; }
    @Override public int available() { return 0; }
    @Override public DeviceInput copy() { return new DeviceInput(path); }
    @Override public void close() throws IOException { open = false; super.close(); }
  }

  /** What reading one of the kernel's character devices gives. */
  private static InputStream device(String path) {
    if (path.equals("/dev/null")) return InputStream.nullInputStream();
    java.security.SecureRandom random = path.equals("/dev/zero") ? null : new java.security.SecureRandom();
    return new InputStream() {
      @Override public int read() { return random == null ? 0 : random.nextInt(256); }
      @Override public int read(byte[] b, int at, int n) {
        byte[] made = new byte[n];
        if (random != null) random.nextBytes(made);
        System.arraycopy(made, 0, b, at, n);
        return n;
      }
    };
  }

  private void open(String owner, Obj stream, String[] params, Object[] args) throws IOException {
    boolean write = owner.equals(OUT) || owner.equals(WRITER);
    if (params.length == 0) throw new UnsupportedOperationException(owner + ".<init>()V");
    java.nio.charset.Charset charset = StandardCharsets.UTF_8;
    boolean append = false;
    for (int i = 1; i < params.length; i++) {
      if (params[i].equals("Z")) append = (int) args[i] != 0;
      else if (params[i].equals("Ljava/nio/charset/Charset;")) charset = (java.nio.charset.Charset) vm.bridge.toHost(args[i], java.nio.charset.Charset.class);
      else if (!owner.equals(RANDOM)) throw new UnsupportedOperationException(owner + ".<init>(" + String.join("", params) + ")V");
    }
    Object in = null, out = null;
    // Only opening a path needs the filesystem lock. A descriptor may be a socket,
    // whose looper can itself close a file under this lock during dup2.
    if (params[0].equals(DESCRIPTOR)) {
      Object fd = ((Obj) Objects.requireNonNull(args[0])).data;
      if (args[0] instanceof Descriptors.Handle handle && !handle.owner.closed) fd = handle.owner;
      if (fd instanceof Descriptors.Fd ownerFd) {
        if (write) out = Descriptors.hostStream(vm, ownerFd, true);
        else in = Descriptors.hostStream(vm, ownerFd, false);
      } else if (fd instanceof Cursor c) { in = c.input; out = c.output; }
      else if (fd instanceof InputStream end) in = end; // a pipe's
      else if (fd instanceof OutputStream end) out = end;
      else if (fd.equals("out")) out = vm.system.out;
      else if (fd.equals("err")) out = vm.system.err;
      else if (fd.equals("in")) in = vm.system.in;
      if (write ? out == null : in == null) throw new UnsupportedOperationException("file stream over an unknown descriptor");
    } else synchronized (this) {
      String path = params[0].equals(FILE) ? pathOf(Objects.requireNonNull(args[0])) : (String) Objects.requireNonNull(args[0]);
      if (owner.equals(RANDOM)) {
        String mode = (String) args[1];
        if (!Set.of("r", "rw", "rwd", "rws").contains(mode)) throw new IllegalArgumentException("Invalid mode: " + mode);
        stream.data = new Cursor(path, !mode.equals("r"), false, false);
        return;
      }
      if (path.startsWith("/dev/") && tree.containsKey(path) && !isDir(path)) {
        in = new DeviceInput(path);
        out = OutputStream.nullOutputStream(); // seeding or discarding
      } else {
        Resolved resolved = resolvePath(path, true);
        if (resolved.errno == 0 && resolved.node != null && resolved.node.fifo) {
          Descriptors.Pipe pipe = resolved.node.fifoPipe();
          if (write) out = new Descriptors.Sink(pipe);
          else in = new Descriptors.Source(pipe);
        } else {
          Cursor c = new Cursor(path, write, append, write && !append);
          c.read = !write;
          in = c.input;
          out = c.output;
        }
      }
    }
    stream.data = switch (owner) {
      case IN -> in;
      case OUT -> out;
      case READER -> new InputStreamReader((InputStream) in, charset);
      default -> new OutputStreamWriter((OutputStream) out, charset);
    };
  }
}
