package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.dex.DexFile;
import java.io.*;
import java.nio.*;
import java.nio.channels.*;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.zip.*;
import static java.nio.file.StandardOpenOption.*;

/** A read-only APK. Keep large DEX files out of the managed heap even when compressed. */
record Apk(ArtManifest manifest, List<DexFile> files, InstalledApks installed) {
  Apk(ArtManifest manifest, List<DexFile> files) { this(manifest, files, null); }
  ApkIndex index() { return installed == null ? null : installed.base().index(); }
  /** Read just the package for the Mac data slot rule, with the same limits as the launch. */
  public static void main(String[] args) throws IOException {
    System.out.println(manifest(new InstalledApks(Path.of(args[0]).toAbsolutePath()).base().index()).packageName());
  }

  static Apk read(Path path) throws IOException {
    return read(new InstalledApks(path));
  }

  static Apk read(InstalledApks installed) throws IOException {
    ApkIndex index = installed.base().index();
    ArtManifest manifest = manifest(index);
    record Dex(ApkIndex source, ApkIndex.Entry entry) {}
    List<Dex> entries = new ArrayList<>();
    int large = 0;
    long total = 0;
    for (var part : installed.parts) for (int i = 1; ; i++) {
      String name = i == 1 ? "classes.dex" : "classes" + i + ".dex";
      ApkIndex.Entry entry = part.index().entry(name);
      if (entry == null) break;
      if (entry.size() < 112 || (total += entry.size()) > (1L << 30))
        throw new IOException("invalid or oversized " + name);
      entries.add(new Dex(part.index(), entry));
      if (entry.size() >= 512 * 1024 && entry.method() == ZipEntry.DEFLATED) large++;
    }
    List<DexFile> files = new ArrayList<>();
    int workers = Math.min(large, Math.min(8, Runtime.getRuntime().availableProcessors()));
    if (workers < 2) {
      total = 0;
      for (Dex dex : entries) readDex(dex.source, dex.entry, total += dex.entry.size(), files);
      if (total >= 512 * 1024) new Thread(() -> files.forEach(DexFile::indexClasses), "apksim-dex-reader").start();
    } else {
      // Inflation dominates opening a large multidex APK. Each worker reads its own compressed entry
      // via lock-free FileChannel.read and inflates directly into its file-backed mapping.
      // Keep both the small-entry heap budget and class lookup order in APK order, not completion order.
      ExecutorService pool = Executors.newFixedThreadPool(workers, r -> new Thread(r, "apksim-dex-reader"));
      try {
        List<Future<List<DexFile>>> futures = new ArrayList<>(entries.size());
        total = 0;
        for (Dex dex : entries) {
          long end = total += dex.entry.size();
          futures.add(pool.submit(() -> {
            List<DexFile> part = new ArrayList<>();
            readDex(dex.source, dex.entry, end, part);
            return part;
          }));
        }
        // Overlap static table initialization (Kit DEX, SDK hierarchy, boot class list) with parallel DEX inflation.
        Kit.has("");
        Hierarchy.known("");
        HostApi.onAndroid("");
        for (Future<List<DexFile>> result : futures) files.addAll(result.get());
        // The launch goes on meanwhile: until a file has its table, looking for a class there only takes longer.
        for (DexFile file : files) pool.submit(file::indexClasses);
        pool.shutdown();
      } catch (ExecutionException e) {
        if (e.getCause() instanceof IOException io) throw io;
        if (e.getCause() instanceof RuntimeException ex) throw ex;
        if (e.getCause() instanceof Error error) throw error;
        throw new IOException(e.getCause());
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new InterruptedIOException("reading DEX files");
      } finally {
        if (!pool.isShutdown()) pool.shutdownNow();
      }
    }
    if (files.isEmpty() && ((manifest.appFlags() & 4) != 0 || manifest.components(ArtManifest.Kind.ACTIVITY).stream()
        .noneMatch(info -> frameworkActivity(manifest.activityTarget(info.name()))))) {
      String launcher = manifest.launcherName();
      throw new IOException("no classes.dex in " + installed.base().path() + (launcher == null ? "" : " (launcher " + launcher + ")"));
    }
    return new Apk(manifest, files, installed);
  }

  private static void readDex(ApkIndex index, ApkIndex.Entry entry, long total, List<DexFile> files) throws IOException {
    ByteBuffer bytes = index.mapEntry(entry, total);
    for (int offset = 0; offset < bytes.limit();) {
      int length = validate(bytes, offset, entry.name());
      files.add(new DexFile(bytes.duplicate().position(offset)));
      offset += length;
    }
  }

  private static boolean frameworkActivity(String descriptor) {
    return descriptor.equals(Framework.ACTIVITY) || descriptor.equals(NativeActivity.TYPE);
  }

  /** Check the selected class, but keep the alias as the Intent component and metadata source. */
  String launchTarget(String requested) {
    String name = manifest.activityName(requested);
    if (files.isEmpty()) {
      String type = manifest.activityTarget(name);
      if (!frameworkActivity(type))
        throw new IllegalArgumentException("no classes.dex for activity " + type.substring(1, type.length() - 1).replace('/', '.'));
    }
    return "L" + name.replace('.', '/') + ";";
  }

  /** Resolve manifest integers before a device is configured, opening the table only on a reference. */
  static ArtManifest manifest(ApkIndex index) throws IOException {
    ArtManifest manifest = anyManifest(index);
    if (manifest.appInfo() != null && "false".equals(manifest.appInfo().attribute("enabled"))) throw new IllegalArgumentException("application disabled");
    return manifest;
  }

  /** The same of an app that cannot start too, as it is turned off. */
  static ArtManifest anyManifest(ApkIndex index) throws IOException {
    ApkIndex.Entry entry = index.entry("AndroidManifest.xml");
    if (entry == null || entry.size() < 8 || entry.size() > (8 << 20)) throw new IOException("missing or oversized manifest");
    byte[] xml = index.read("AndroidManifest.xml");
    try {
      return new ArtManifest(xml, new java.util.function.IntUnaryOperator() {
        private Table table;
        private boolean read;
        public int applyAsInt(int id) {
          if (!read) {
            read = true;
            try {
              ApkIndex.Entry arsc = index.entry("resources.arsc");
              if (arsc != null) {
                if (arsc.size() < 12 || arsc.size() > 256L << 20) throw new IOException("invalid resources.arsc size");
                table = new Table(index.mapEntry(arsc, arsc.size()), 0,
                    () -> ResConfig.of(Locale.ROOT, 0, 0, 160, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0));
              }
            } catch (IOException e) { throw new UncheckedIOException(e); }
          }
          for (int depth = 0; table != null && depth < 16; depth++) {
            int at = table.find(id);
            if (at < 0) break;
            Resources.Value v = table.raw(at);
            if (v == null) break;
            if (v.type() >= 16 && v.type() <= 18) return v.data();
            if (v.type() != 1) break;
            id = v.data();
          }
          return 0;
        }
      });
    } catch (UncheckedIOException e) { throw e.getCause(); }
  }

  static ArtManifest manifest(ZipFile zip) throws IOException {
    ZipEntry entry = zip.getEntry("AndroidManifest.xml");
    if (entry == null || entry.getSize() < 8 || entry.getSize() > (8 << 20)) throw new IOException("missing or oversized manifest");
    try (InputStream in = zip.getInputStream(entry)) {
      return new ArtManifest(in.readNBytes((int) entry.getSize()), new java.util.function.IntUnaryOperator() {
        private Table table;
        private boolean read;
        public int applyAsInt(int id) {
          if (!read) {
            read = true;
            try {
              table = Resources.readTable(zip, () -> ResConfig.of(Locale.ROOT, 0, 0, 160, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0));
            } catch (IOException e) { throw new UncheckedIOException(e); }
          }
          for (int depth = 0; table != null && depth < 16; depth++) {
            int at = table.find(id);
            if (at < 0) break;
            Resources.Value v = table.raw(at);
            if (v == null) break;
            if (v.type() >= 16 && v.type() <= 18) return v.data();
            if (v.type() != 1) break;
            id = v.data();
          }
          return 0;
        }
      });
    } catch (UncheckedIOException e) { throw e.getCause(); }
  }

  // Check the indexes used by DexFile before allocating any of its per-index caches. This is
  // deliberately limited to container structure, not a verifier for untrusted DEX bytecode.
  static int validate(ByteBuffer b, int base, String entry) throws IOException {
    IOException invalid = new IOException("bad DEX header in " + entry + " at " + base);
    int remaining = b.limit() - base;
    if (remaining < 112 || b.getInt(base) != 0x0a786564) throw invalid;
    int header = switch (b.getInt(base + 4)) {
      case 0x00353330, 0x00373330, 0x00383330, 0x00393330, 0x00303430 -> 112; // 035, 037-040
      case 0x00313430 -> 120; // 041 container, all indexes relative to the start of the container
      default -> throw invalid;
    };
    int length = b.getInt(base + 32);
    if (length < header || length > remaining || b.getInt(base + 36) != header
        || b.getInt(base + 40) != 0x12345678) throw invalid;
    if (header == 112) {
      if (base != 0 || length != remaining) throw invalid;
    } else if (b.getInt(base + 112) != b.limit() || b.getInt(base + 116) != base) throw invalid;
    int map = b.getInt(base + 52);
    if (map < base + header || map > b.limit() - 4 || b.getInt(map) < 1
        || b.getInt(map) > (b.limit() - map - 4) / 12) throw invalid;
    int at = base + 56;
    for (int width : new int[]{4, 4, 12, 8, 8, 32}) {
      int count = b.getInt(at), start = b.getInt(at + 4);
      if (count < 0 || (count == 0 ? start != 0 :
          start < base + header || start > b.limit() || (start & 3) != 0
          || count > (b.limit() - start) / width)) throw invalid;
      at += 8;
    }
    return length;
  }

  static ByteBuffer readEntry(InputStream in, int size, long total) throws IOException {
    if (size <= 256 * 1024 && total <= 4 * 1024 * 1024) {
      byte[] bytes = new byte[size];
      new DataInputStream(in).readFully(bytes);
      return ByteBuffer.wrap(bytes);
    }
    Path file = Files.createTempFile("apksim-art-", ".bin");
    try (FileChannel out = FileChannel.open(file, READ, WRITE, DELETE_ON_CLOSE)) {
      byte[] buffer = new byte[256 * 1024];
      while (out.position() < size) {
        int n = in.read(buffer, 0, (int) Math.min(buffer.length, size - out.position()));
        if (n == -1) throw new EOFException("truncated DEX");
        ByteBuffer chunk = ByteBuffer.wrap(buffer, 0, n);
        while (chunk.hasRemaining()) out.write(chunk);
      }
      return out.map(FileChannel.MapMode.READ_ONLY, 0, size);
    }
  }
}
