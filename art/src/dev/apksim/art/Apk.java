package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.dex.DexFile;
import java.io.*;
import java.nio.*;
import java.nio.channels.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;
import static java.nio.file.StandardOpenOption.*;

/** A read-only APK. Keep large DEX files out of the managed heap even when compressed. */
record Apk(ArtManifest manifest, List<DexFile> files) {
  /** Read just the package for the Mac data slot rule, with the same limits as the launch. */
  public static void main(String[] args) throws IOException {
    try (ZipFile zip = new ZipFile(Path.of(args[0]).toAbsolutePath().toFile())) {
      System.out.println(manifest(zip).packageName());
    }
  }

  static Apk read(Path path) throws IOException {
    try (ZipFile zip = new ZipFile(path.toFile())) {
      ArtManifest manifest = manifest(zip);
      List<DexFile> files = new ArrayList<>();
      long total = 0;
      for (int i = 1; ; i++) {
        ZipEntry entry = zip.getEntry(i == 1 ? "classes.dex" : "classes" + i + ".dex");
        if (entry == null) break;
        if (entry.getSize() < 112 || (total += entry.getSize()) > (1L << 30))
          throw new IOException("invalid or oversized " + entry.getName());
        try (InputStream in = zip.getInputStream(entry)) {
          ByteBuffer bytes = readEntry(in, (int) entry.getSize(), total).order(ByteOrder.LITTLE_ENDIAN);
          for (int offset = 0; offset < bytes.limit();) {
            int length = validate(bytes, offset, entry.getName());
            files.add(new DexFile(bytes.duplicate().position(offset)));
            offset += length;
          }
        }
      }
      if (files.isEmpty() && ((manifest.appFlags() & 4) != 0 || manifest.components(ArtManifest.Kind.ACTIVITY).stream()
          .noneMatch(info -> frameworkActivity(manifest.activityTarget(info.name()))))) {
        String launcher = manifest.launcherName();
        throw new IOException("no classes.dex in " + path + (launcher == null ? "" : " (launcher " + launcher + ")"));
      }
      return new Apk(manifest, files);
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
              table = Resources.readTable(zip, () -> ResConfig.of(Locale.ROOT, 0, 0, 160, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0));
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
      byte[] buffer = new byte[64 * 1024];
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
