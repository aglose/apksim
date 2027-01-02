package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile;
import java.io.*;
import java.net.URL;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.*;
import java.util.zip.Adler32;
import java.util.zip.ZipInputStream;

/** One child loader's own code. The bytes enter the same DEX reader and interpreter as the APK.
 * A private prefix in type descriptors distinguishes equal binary names defined by different loaders.
 * No guest file name is ever opened by a host loader. */
final class GuestDex {
  static final String PREFIX = "L\1";
  private static final int LIMIT = 64 << 20;
  final Obj loader;
  final Input input;
  final boolean delegateLast;
  private final Map<String, DexLinks> sources = new HashMap<>();
  private final Set<String> classes = new HashSet<>();
  private final String prefix, description;

  /** The same validation and ordered input for DexFile and for a whole loader's path. */
  static final class Input {
    final List<DexFile> files = new ArrayList<>();
    final Map<String, List<String>> resources = new LinkedHashMap<>();
    private int remaining = LIMIT;
    final String description;

    Input(Vm vm, Object input, boolean strict) throws IOException { this(vm, input, strict, false); }

    /** The runtime itself, asked by an agent to add to the boot class path, reads a writable file too. */
    Input(Vm vm, Object input, boolean strict, boolean boot) throws IOException {
      description = "DexPathList[" + (input instanceof String path ? path : "in-memory DEX") + "]";
      if (input instanceof String path) {
        for (String file : path.split(":")) {
          if (file.isEmpty()) continue;
          GuestFiles.Info info = vm.storage.info(file);
          if (info == null || info.folder() || info.size() > LIMIT) {
            if (strict) throw new IOException("unreadable or oversized DEX file " + file);
            continue;
          }
          // The installed APK is 0644 and owned by the installer. Test guest access, not its owner's.
          if (!boot && vm.framework.targetSdk() >= 34 && (info.mode() & (info.own() ? 0200 : 0002)) != 0)
            throw new Vm.Thrown(new SecurityException("Writable dex file '" + file + "' is not allowed."));
          try (InputStream in = new BufferedInputStream(vm.storage.open(file))) {
            in.mark(4);
            int first = in.read();
            in.reset();
            if (first == 'P') {
              readArchive(file, in, files);
            } else {
              add(ByteBuffer.wrap(bytes(in)), files);
            }
          } catch (IOException failure) {
            if (strict) throw failure;
            // DexPathList passes over a damaged path element.
          }
        }
      } else {
        Object[] buffers = input instanceof Object[] all ? all : new Object[]{input};
        for (Object item : buffers) {
          ByteBuffer in = ((ByteBuffer) Objects.requireNonNull(item)).duplicate();
          if (in.remaining() > remaining) continue;
          byte[] copy = new byte[in.remaining()];
          in.get(copy);
          remaining -= copy.length;
          try { add(ByteBuffer.wrap(copy), files); } catch (IOException ignored) {}
        }
      }
      if (strict && files.isEmpty()) throw new IOException("no DEX code in " + input);
    }

    private byte[] bytes(InputStream in) throws IOException {
      byte[] bytes = in.readNBytes(remaining + 1);
      if (bytes.length > remaining) throw new IOException("oversized DEX path");
      remaining -= bytes.length;
      return bytes;
    }

    private void readArchive(String path, InputStream in, List<DexFile> files) throws IOException {
      Map<String, byte[]> parts = new HashMap<>();
      Set<String> names = new HashSet<>();
      long skipped = 0;
      try (ZipInputStream zip = new ZipInputStream(in)) {
        for (var e = zip.getNextEntry(); e != null; e = zip.getNextEntry()) {
          if (names.size() >= 100_000) throw new IOException("too many archive entries");
          names.add(e.getName());
          if (e.getName().matches("classes[0-9]*[.]dex")) parts.put(e.getName(), bytes(zip));
          else if ((skipped += zip.skip(LIMIT + 1L - skipped)) > LIMIT) throw new IOException("oversized archive resources");
        }
      }
      for (String name : names) resources.computeIfAbsent(name, key -> new ArrayList<>()).add(path);
      for (int n = 1; ; n++) {
        byte[] part = parts.remove(n == 1 ? "classes.dex" : "classes" + n + ".dex");
        if (part == null) return;
        add(ByteBuffer.wrap(part), files);
      }
    }

    private static void add(ByteBuffer data, List<DexFile> files) throws IOException {
      data.order(ByteOrder.LITTLE_ENDIAN);
      List<DexFile> checked = new ArrayList<>();
      for (int offset = 0; offset < data.limit();) {
        int size = Apk.validate(data, offset, "guest code");
        Adler32 checksum = new Adler32();
        checksum.update(data.duplicate().position(offset + 12).limit(offset + size));
        if ((int) checksum.getValue() != data.getInt(offset + 8)) throw new IOException("Bad checksum in DEX file");
        checked.add(new DexFile(data.duplicate().position(offset)));
        offset += size;
      }
      files.addAll(checked);
    }
  }

  GuestDex(Vm vm, Obj loader, Object parent, Input input, boolean delegateLast, int id) {
    this.loader = loader;
    this.input = input;
    this.delegateLast = delegateLast;
    this.prefix = PREFIX + id + "/";
    this.description = input.description;
    List<DexFile> files = input.files;
    for (DexFile file : files) for (int i = 0; i < file.classDefsSize; i++) classes.add(file.className(i));
    for (DexFile file : files) {
      DexFile scoped = file.withTypeNames(type -> descriptor(vm, parent, type));
      DexLinks links = new DexLinks(vm, scoped);
      for (int i = 0; i < scoped.classDefsSize; i++) {
        String name = scoped.className(i);
        if (name.startsWith(prefix)) sources.putIfAbsent(name, links);
      }
    }
  }

  @Override public String toString() { return description; }

  static String original(String type) {
    int marker = type.indexOf('\1');
    return marker < 0 ? type : type.substring(0, marker) + type.substring(type.indexOf('/', marker) + 1);
  }

  /** Parent references keep the parent's identity. A boot-only parent must never leak app classes. */
  private String descriptor(Vm vm, Object parent, String type) {
    if (type.startsWith("[")) {
      int n = type.lastIndexOf('[') + 1;
      return type.substring(0, n) + descriptor(vm, parent, type.substring(n));
    }
    if (!type.startsWith("L") || HostApi.boot(type) || Kit.has(type) || GuestLoaders.handles(type)) return type;
    if (vm.framework.guestPlugins != null && vm.framework.guestPlugins.shared(type)) return type;
    boolean own = classes.contains(type);
    // Dexmaker puts the class it derives from one of the platform's in the same package.
    if (Vm.platform(type) && !(own && !Hierarchy.known(type))) return type;
    if (!delegateLast || !own) {
      String inherited = vm.loaders.inherited(parent, type);
      if (inherited != null) return inherited;
    }
    return own || vm.inApk(type) ? prefix + type.substring(1) : type;
  }

  String local(String descriptor) {
    if (!classes.contains(descriptor)) return null;
    String type = prefix + descriptor.substring(1);
    return sources.containsKey(type) ? type : null;
  }

  DexLinks source(String type) { return sources.get(type); }

  private static String escaped(String path) {
    return java.net.URLEncoder.encode(path, java.nio.charset.StandardCharsets.UTF_8).replace("%2F", "/").replace("+", "%20");
  }

  void resources(Vm vm, String entry, List<URL> out) throws IOException {
    for (String path : input.resources.getOrDefault(entry, List.of()))
      out.add(GuestNet.url(vm, null, "jar:file:" + escaped(path) + "!/" + escaped(entry)));
  }
}
