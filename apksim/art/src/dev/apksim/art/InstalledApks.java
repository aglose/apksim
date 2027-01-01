package dev.apksim.art;

import dev.apksim.Splits;
import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;

/** One installed package. Only the guest names are visible to the app. */
final class InstalledApks {
  record Part(String name, Path path, ApkIndex index) {
    Part(String name, Path path) { this(name, path, new ApkIndex(path)); }
  }

  final List<Part> parts = new ArrayList<>();
  private Path libraries;

  InstalledApks(Path target) throws IOException {
    if (!Splits.isSet(target)) {
      parts.add(new Part("", target));
      return;
    }
    Path scratch = null;
    if (!Files.isDirectory(target)) {
      scratch = Files.createTempDirectory("apksim-art-splits-");
      scratch.toFile().deleteOnExit();
    }
    Splits.Apks set;
    try {
      set = Splits.open(target, scratch, "config.arm64_v8a");
    } finally {
      if (scratch != null) try (var paths = Files.walk(scratch)) {
        paths.skip(1).forEach(p -> p.toFile().deleteOnExit());
      }
    }
    parts.add(new Part("", set.base()));
    for (int i = 0; i < set.names().size(); i++)
      parts.add(new Part(set.names().get(i), set.splits().get(i)));
  }

  Part base() { return parts.get(0); }

  boolean hasArm64() throws IOException {
    for (Part part : parts)
      for (String file : part.index.list("lib/arm64-v8a/")) if (file.endsWith(".so")) return true;
    return false;
  }

  /** Both ELF backends resolve dependencies in one ZIP. Usually the ABI split alone supplies it. */
  synchronized Path libraries() throws IOException {
    if (parts.size() == 1) return base().path;
    if (libraries != null) return libraries;
    List<Path> sources = new ArrayList<>();
    for (Part part : parts)
      if (part.index.list("lib/").length != 0 || part.index.list("assets/apksim/jni/").length != 0)
        sources.add(part.path);
    if (sources.size() <= 1) return libraries = sources.isEmpty() ? base().path : sources.get(0);
    Path file = Files.createTempFile("apksim-art-libs-", ".apk");
    file.toFile().deleteOnExit();
    Set<String> seen = new HashSet<>();
    long total = 0;
    try (ZipOutputStream out = new ZipOutputStream(Files.newOutputStream(file))) {
      out.setLevel(Deflater.NO_COMPRESSION);
      for (Path source : sources) try (ZipFile zip = new ZipFile(source.toFile())) {
        for (var entries = zip.entries(); entries.hasMoreElements();) {
          ZipEntry e = entries.nextElement();
          String name = e.getName();
          if (e.isDirectory() || !(name.startsWith("lib/") || name.startsWith("assets/apksim/jni/")) || !seen.add(name)) continue;
          if (e.getSize() < 0 || e.getSize() > 512L << 20 || (total += e.getSize()) > 1L << 30)
            throw new IOException("oversized split library " + name);
          out.putNextEntry(new ZipEntry(name));
          try (InputStream in = zip.getInputStream(e)) { in.transferTo(out); }
          out.closeEntry();
        }
      }
    }
    return libraries = file;
  }
}
