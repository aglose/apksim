package dev.apksim.gpu;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;

/**
 * Opt-in, per APK. One Metal descriptor per translated AGSL source (fixed entry points, format and
 * compile options in gpushader.m). Re-translate with this build, never load cached native code.
 */
public final class ShaderProfile {
  private static final int LIMIT = 32;
  private static final int BYTES = 256 * 1024;
  private static Path recording;

  private ShaderProfile() {}

  public static void start(String mode) {
    if (!dev.apksim.HostOs.MAC || dev.apksim.Snapshot.ON || Boolean.getBoolean("apksim.noGpu")) return;
    try {
      String cache = System.getProperty("apksim.cache");
      if (cache == null || cache.isBlank()) return;
      Path file = Path.of(cache, "metal-shaders-v1");
      if ("record".equals(mode)) {
        recording = file;
        return;
      }
      if (!"true".equals(mode) || !Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) return;
      long start = System.nanoTime();
      int warmed = 0;
      for (String source : read(file)) {
        try {
          if (TrackedRuntimeShader.prewarm(source)) warmed++;
        } catch (RuntimeException invalid) {
          // A shader rejected by this framework need not prevent warming the rest.
        }
      }
      System.err.println("[apksim] prewarmed " + warmed + " Metal pipeline(s) in " + (System.nanoTime() - start) / 1_000_000 + " ms");
    } catch (IOException | RuntimeException | LinkageError e) {
      System.err.println("[apksim] skipping shader profile: " + e.getClass().getSimpleName());
    }
  }

  private static List<String> read(Path file) throws IOException {
    byte[] bytes;
    try (var stream = Files.newInputStream(file, LinkOption.NOFOLLOW_LINKS)) {
      bytes = stream.readNBytes(BYTES + 1);
    }
    if (bytes.length > BYTES) throw new IOException();
    DataInputStream in = new DataInputStream(new ByteArrayInputStream(bytes));
    int count = in.readUnsignedByte();
    if (count > LIMIT) throw new IOException();
    List<String> sources = new ArrayList<>(count);
    for (int i = 0; i < count; i++) sources.add(in.readUTF());
    if (in.available() != 0) throw new IOException();
    return sources;
  }

  /** A normal exit from a recording replaces the last flow, including when no programs were used. */
  public static void finish() {
    if (recording == null) return;
    try {
      ByteArrayOutputStream bytes = new ByteArrayOutputStream();
      DataOutputStream out = new DataOutputStream(bytes);
      int count = 0, length = 1;
      out.writeByte(0);
      for (String source : TrackedRuntimeShader.usedSources()) {
        if (source.length() > 65535) continue;
        try {
          out.writeUTF(source);
        } catch (java.io.UTFDataFormatException tooLong) {
          continue;
        }
        if (bytes.size() > BYTES) break;
        length = bytes.size();
        if (++count == LIMIT) break;
      }
      byte[] data = bytes.toByteArray();
      data[0] = (byte) count;
      Path tmp = Files.createTempFile(recording.getParent(), "metal-shaders-", ".tmp");
      try {
        // Only the complete entries within the size budget.
        try (var stream = Files.newOutputStream(tmp)) {
          stream.write(data, 0, length);
        }
        Files.move(tmp, recording, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
      } finally {
        Files.deleteIfExists(tmp);
      }
      System.err.println("[apksim] recorded " + count + " Metal pipeline(s)");
    } catch (IOException | RuntimeException e) {
      System.err.println("[apksim] could not save shader profile: " + e.getClass().getSimpleName());
    }
  }
}
