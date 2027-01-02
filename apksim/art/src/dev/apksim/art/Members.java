package dev.apksim.art;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.zip.CRC32;
import java.util.zip.GZIPInputStream;

/**
 * The public and protected members of the platform's classes, with the values of constants, as the SDK declares them
 * (scripts/art-platform-table.py). Reflection lists them. Whether the engine can run one is decided by the call.
 */
final class Members {
  record Member(int flags, String name, String type, String constant) {}

  private static final int BLOCKS = 64;
  private static final Map<Integer, Map<String, String>> LOADED = new HashMap<>();

  /** The classes whose names share a block with this one, unpacked once. All of them would take 15 MB to read. */
  private static synchronized Map<String, String> block(String name) {
    CRC32 crc = new CRC32();
    crc.update(name.getBytes(StandardCharsets.UTF_8));
    int block = (int) (crc.getValue() % BLOCKS);
    Map<String, String> known = LOADED.get(block);
    if (known != null) return known;
    known = new HashMap<>();
    try (DataInputStream in = new DataInputStream(Members.class.getResourceAsStream("members.bin"))) {
      int from = 0, size = 0;
      for (int i = 0; i < BLOCKS; i++) {
        int n = in.readInt();
        if (i < block) from += n;
        if (i == block) size = n;
      }
      in.skipNBytes(from);
      String all = new String(new GZIPInputStream(new ByteArrayInputStream(in.readNBytes(size))).readAllBytes(), StandardCharsets.UTF_8);
      for (int at = 0; at < all.length();) {
        int end = all.indexOf('\n', at) + 1, next = end;
        while (next < all.length() && all.charAt(next) == '\t') next = all.indexOf('\n', next) + 1;
        known.put(all.substring(at, end - 1), all.substring(end, next));
        at = next;
      }
    } catch (IOException e) { throw new UncheckedIOException(e); }
    LOADED.put(block, known);
    return known;
  }

  /** A quiet app: what was read can be read again. */
  static synchronized void trim() { LOADED.clear(); }

  private static String text(String descriptor) {
    if (!descriptor.startsWith("L")) return null;
    String name = descriptor.substring(1, descriptor.length() - 1);
    return block(name).get(name);
  }

  static List<Member> of(String descriptor) {
    String text = text(descriptor);
    if (text == null) return List.of();
    List<Member> out = new ArrayList<>();
    for (String line : text.split("\n")) {
      String[] parts = line.substring(1).split(" ", 4);
      out.add(new Member(Integer.parseInt(parts[0], 16), parts[1], parts[2], parts.length < 4 ? null : parts[3]));
    }
    return out;
  }

  /** A constant as interpreter words. */
  static Object value(Member m) {
    return switch (m.type) {
      case "J" -> Long.parseLong(m.constant);
      case "F" -> Float.floatToRawIntBits((float) number(m.constant));
      case "D" -> Double.doubleToRawLongBits(number(m.constant));
      case "Ljava/lang/String;" -> unescape(m.constant);
      default -> Integer.parseInt(m.constant);
    };
  }

  private static double number(String text) {
    return switch (text) {
      case "inf" -> Double.POSITIVE_INFINITY;
      case "-inf" -> Double.NEGATIVE_INFINITY;
      case "nan" -> Double.NaN;
      default -> Double.parseDouble(text);
    };
  }

  private static String unescape(String text) {
    if (text.indexOf('\\') < 0) return text.intern();
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < text.length(); i++) {
      char c = text.charAt(i);
      out.append(c != '\\' ? c : text.charAt(++i) == 'n' ? '\n' : '\\');
    }
    return out.toString().intern();
  }

  private Members() {}
}
