package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.zip.ZipEntry;

/**
 * Large files of art.jar that every app reads. The build stores them uncompressed, so they are mapped: the system can drop
 * their pages and shares them between instances, where an array is 2.5 MB of each one's own memory.
 */
final class JarFiles {
  private static final String FOLDER = "dev/apksim/art/";
  private static ByteBuffer kit, resources, platform;

  private JarFiles() {}

  static synchronized ByteBuffer kit() {
    map();
    return (kit != null ? kit : (kit = read("kit.dex"))).duplicate();
  }

  /** Null when the jar has none. */
  static synchronized ByteBuffer resources() {
    map();
    return resources == null && (resources = read("framework/resources.arsc")) == null ? null : resources.duplicate();
  }

  static synchronized ByteBuffer platform() {
    map();
    return platform != null ? platform : (platform = read("platform.txt"));
  }

  /** The guest half of plugins that run there, which only a launch with one reads. */
  static ByteBuffer plugin() { return read("plugin.dex"); }

  private static boolean mapped;

  /** All with one reading of the jar's directory, which is half a megabyte. */
  private static void map() {
    if (mapped) return;
    mapped = true;
    if (System.getProperty("os.name", "").startsWith("Windows")) return; // it would copy each to a file first (ApkIndex.mapEntry)
    try {
      Path jar = Path.of(JarFiles.class.getProtectionDomain().getCodeSource().getLocation().toURI());
      if (!Files.isRegularFile(jar)) return;
      ApkIndex index = new ApkIndex(jar);
      kit = stored(index, "kit.dex");
      resources = stored(index, "framework/resources.arsc");
      platform = stored(index, "platform.txt");
    } catch (Exception e) {
      // Read below, as from a folder of classes.
    }
  }

  private static ByteBuffer stored(ApkIndex index, String name) throws IOException {
    ApkIndex.Entry entry = index.entry(FOLDER + name);
    return entry == null || entry.method() != ZipEntry.STORED ? null : index.mapEntry(entry, entry.size());
  }

  private static ByteBuffer read(String name) {
    try (InputStream in = JarFiles.class.getResourceAsStream(name)) {
      return in == null ? null : ByteBuffer.wrap(in.readAllBytes());
    } catch (IOException e) { throw new UncheckedIOException(e); }
  }
}
