package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Superclass, interfaces and kind of every public platform type, from the SDK's own signatures
 * (scripts/art-platform-table.py). The table says what exists, not what this engine can run.
 */
final class Hierarchy {
  private static final String[] NONE = {};
  /** Null superclass for an interface. */
  record Type(String parent, String[] interfaces, String flags, String[] constants) {
    boolean isInterface() { return flags.indexOf('i') >= 0; }
    int modifiers() {
      return 1 | (isInterface() ? 0x200 : 0) | (flags.indexOf('a') >= 0 ? 0x400 : 0)
          | (flags.indexOf('f') >= 0 ? 0x10 : 0) | (flags.indexOf('e') >= 0 ? 0x4000 : 0);
    }
  }

  private static final Map<String, Object> TYPES = new ConcurrentHashMap<>(8192);

  static {
    try (InputStream in = Hierarchy.class.getResourceAsStream("platform.txt")) {
      index(new String(in.readAllBytes(), StandardCharsets.ISO_8859_1), TYPES);
      Vibrations.register(TYPES);
      TYPES.put(Popups.DECOR, "|android/widget/FrameLayout||");
      TYPES.put(Compat.CHANGES, "|java/lang/Object||");
      TYPES.put(Compat.COMPAT, "|java/lang/Object||");
      SystemManagers.register(TYPES);
    } catch (IOException e) {
      throw new UncheckedIOException(e);
    }
  }

  private Hierarchy() {}

  static void index(String text, Map<String, Object> types) {
    for (int at = 0; at < text.length(); ) {
      int end = text.indexOf('\n', at), bar = text.indexOf('|', at);
      if (end < 0) end = text.length();
      // A Windows checkout can have CRLF. A stray CR in the empty last field makes a class look like an enum.
      int limit = end > at && text.charAt(end - 1) == '\r' ? end - 1 : end;
      types.put(descriptor(text.substring(at, bar)), text.substring(bar + 1, limit));
      at = end + 1;
    }
  }

  private static String descriptor(String name) { return "L" + name + ";"; }

  /** Parsed on first use. Two threads may parse the same line, with equal results. */
  static Type type(String type) {
    Object entry = TYPES.get(type);
    if (!(entry instanceof String line)) return (Type) entry;
    String[] part = line.split("\\|", -1);
    String[] faces = part[2].isEmpty() ? NONE : part[2].split(",");
    for (int i = 0; i < faces.length; i++) faces[i] = descriptor(faces[i]);
    Type parsed = new Type(part[0].indexOf('i') >= 0 ? null : descriptor(part[1]), faces, part[0],
        part[3].isEmpty() ? NONE : part[3].split(","));
    TYPES.put(type, parsed);
    return parsed;
  }

  static boolean known(String type) { return TYPES.containsKey(type); }

  static String[] interfaces(String type) {
    Type known = type(type);
    return known == null ? NONE : known.interfaces;
  }

  static String parent(String type) {
    Type known = type(type);
    if (known != null) return known.parent;
    return type.startsWith("Landroid/") ? "Ljava/lang/Object;" : null;
  }
}
