package dev.apksim.art;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.time.ZoneId;
import java.util.Arrays;
import java.util.List;
import java.util.TreeSet;

public final class JdkZonesTest {
  private static byte[] guest(String path) throws IOException {
    // Either path must work as the first lookup in a new guest.
    GuestFiles files = new Vm(List.of(), "guest").storage;
    byte[] bytes = files.read(path);
    try {
      files.create(path).close();
      throw new AssertionError("opened for writing: " + path);
    } catch (FileNotFoundException expected) {}
    if (files.remove(path) || !Arrays.equals(bytes, files.read(path))) throw new AssertionError(path);
    return bytes;
  }

  private static final List<Instant> DATES = List.of(
      Instant.parse("1880-01-01T00:00:00Z"), Instant.parse("1902-01-01T00:00:00Z"),
      Instant.parse("1960-01-01T00:00:00Z"), Instant.parse("1960-07-01T00:00:00Z"),
      Instant.parse("1992-10-01T00:00:00Z"), Instant.parse("2000-11-01T00:00:00Z"), // Lisbon and Cambridge Bay
      Instant.parse("2024-03-10T06:59:59Z"), Instant.parse("2024-03-10T07:00:00Z"), // New York spring gap
      Instant.parse("2024-11-03T05:59:59Z"), Instant.parse("2024-11-03T06:00:00Z"), // and autumn overlap
      Instant.parse("2050-01-01T00:00:00Z"), Instant.parse("2050-07-01T00:00:00Z"),
      Instant.parse("2100-07-01T00:00:00Z"));

  /** Resolve each instant from the transition table, including the type before its first entry. */
  private static void block(String id, ByteBuffer b, int width) {
    int start = b.position();
    if (b.getInt() != 0x545a6966 || b.get() != '2') throw new AssertionError(id);
    b.position(start + 32);
    int count = b.getInt(), types = b.getInt(), chars = b.getInt();
    long[] times = new long[count];
    for (int i = 0; i < count; i++) {
      times[i] = width == 4 ? b.getInt() : b.getLong();
      if (i > 0 && times[i] <= times[i - 1]) throw new AssertionError(id);
    }
    int indices = b.position(), table = indices + count;
    var rules = ZoneId.of(id).getRules();
    for (Instant date : DATES) {
      long seconds = date.getEpochSecond();
      if (width == 4 && seconds != (int) seconds) continue;
      int i = Arrays.binarySearch(times, seconds);
      if (i < 0) i = -i - 2;
      int type = i < 0 ? 0 : Byte.toUnsignedInt(b.get(indices + i));
      int at = table + 6 * type;
      if (type >= types || b.getInt(at) != rules.getOffset(date).getTotalSeconds()
          || b.get(at + 4) != (rules.isDaylightSavings(date) ? 1 : 0))
        throw new AssertionError(id + " at " + date + " in " + width * 8 + "-bit table");
    }
    b.position(table + types * 6 + chars);
  }

  public static void main(String[] args) throws Exception {
    byte[] bytes;
    if (File.separatorChar == '\\') {
      bytes = guest("/apex/com.android.tzdata/etc/tz/tzdata");
      if (!Arrays.equals(bytes, guest("/system/usr/share/zoneinfo/tzdata"))) throw new AssertionError("different tzdata");
    } else bytes = JdkZones.bytes(); // Exercise the Windows writer on Unix too.
    ByteBuffer b = ByteBuffer.wrap(bytes);
    if (!new String(bytes, 0, 12, StandardCharsets.US_ASCII).matches("tzdata[0-9]{4}[a-z]\0")
        || b.getInt(12) != 24 || b.getInt(20) != bytes.length) throw new AssertionError("tzdata header");
    int data = b.getInt(16), at = 24;
    var ids = new TreeSet<>(ZoneId.getAvailableZoneIds());
    ids.removeIf(id -> id.length() >= 40);
    if (data != at + 52 * ids.size() || !ids.containsAll(List.of("US/Pacific", "Asia/Calcutta")))
      throw new AssertionError("zone index");
    for (String id : ids) {
      if (!id.equals(new String(bytes, at, 40, StandardCharsets.US_ASCII).trim())) throw new AssertionError(id);
      ByteBuffer zone = b.slice(data + b.getInt(at + 40), b.getInt(at + 44));
      block(id, zone, 4);
      block(id, zone, 8);
      if (zone.remaining() != 2 || zone.get() != '\n' || zone.get() != '\n') throw new AssertionError(id);
      at += 52;
    }
    System.out.println("JDK timezone checks passed for " + ids.size() + " zones");
  }
}
