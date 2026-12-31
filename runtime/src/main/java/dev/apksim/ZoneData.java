package dev.apksim;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;

/** Both engines expose the host's TZif files in Android's indexed tzdata format. */
public record ZoneData(Path zones, String version, long time) {
  /** Read just the metadata before looking for a cached copy. */
  public static ZoneData system() throws IOException {
    Path zones = Path.of("/usr/share/zoneinfo").toRealPath();
    Path said = zones.resolve("+VERSION");  // a Mac's; else the first line of tzdata.zi, "# version 2025b"
    if (!Files.isRegularFile(said)) said = zones.resolve("tzdata.zi");
    String version = "";
    long time = Files.getLastModifiedTime(zones).toMillis();
    if (Files.isRegularFile(said)) {
      time = Files.getLastModifiedTime(said).toMillis();
      try (java.io.BufferedReader in = Files.newBufferedReader(said, java.nio.charset.StandardCharsets.ISO_8859_1)) {
        String line = in.readLine();
        if (line != null) version = line.replace("# version", "").strip();
      }
    }
    // The header has room for just this; a host that does not say has the zones of about the JVM's version.
    if (!version.matches("[0-9]{4}[a-z]")) version = java.time.zone.ZoneRulesProvider.getVersions("UTC").lastKey();
    if (!version.matches("[0-9]{4}[a-z]")) version = "2000a";
    return new ZoneData(zones, version, time);
  }

  /**
   * The zone files under [zones] as Android's tzdata (bionic's libc/tzcode/bionic.cpp): "tzdata2025b" and a NUL, where the
   * index, the data and the end are, then for each zone, by name, its name in 40 bytes, where its data starts in the
   * data, its length and a 0, then the data. Numbers are big-endian. Null when there are no zones.
   */
  public byte[] bytes() throws IOException {
    java.util.TreeMap<String, byte[]> files = new java.util.TreeMap<>();
    try (java.util.stream.Stream<Path> walk = Files.walk(zones)) {
      for (Path f : (Iterable<Path>) walk::iterator) {
        String id = zones.relativize(f).toString();
        // Links to the host's own zone, and the zones once more, in POSIX's time and with leap seconds, in a folder each.
        if (id.equals("localtime") || id.equals("posixrules") || id.startsWith("posix/") || id.startsWith("right/")) continue;
        if (id.length() >= 40 || !Files.isRegularFile(f)) continue;
        byte[] b = Files.readAllBytes(f);
        if (b.length > 44 && b[0] == 'T' && b[1] == 'Z' && b[2] == 'i' && b[3] == 'f') files.put(id, b);
      }
    }
    return pack(version, files);
  }

  /** The same Android index for ART's JDK-generated TZif files on Windows. */
  public static byte[] pack(String version, java.util.TreeMap<String, byte[]> files) {
    if (files.isEmpty()) return null;
    int index = 24, data = index + 52 * files.size(), end = data;
    for (byte[] b : files.values()) end += b.length;
    java.nio.ByteBuffer out = java.nio.ByteBuffer.allocate(end);
    out.put(("tzdata" + version + "\0").getBytes(java.nio.charset.StandardCharsets.US_ASCII)).putInt(index).putInt(data).putInt(end);
    int at = 0;
    for (java.util.Map.Entry<String, byte[]> e : files.entrySet()) {
      out.put(java.util.Arrays.copyOf(e.getKey().getBytes(java.nio.charset.StandardCharsets.US_ASCII), 40)).putInt(at).putInt(e.getValue().length).putInt(0);
      at += e.getValue().length;
    }
    for (byte[] b : files.values()) out.put(b);
    return out.array();
  }
}
