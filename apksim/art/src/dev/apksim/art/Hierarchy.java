package dev.apksim.art;

import java.nio.ByteBuffer;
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

  /** Types that have been asked for, and those the engine adds. */
  private static final Map<String, Type> TYPES = new ConcurrentHashMap<>();
  private static final Lines PLATFORM = new Lines(JarFiles.platform());

  static {
    Vibrations.register(TYPES);
    TYPES.put(Popups.DECOR, parse("|android/widget/FrameLayout||"));
    TYPES.put(Compat.CHANGES, parse("|java/lang/Object||"));
    TYPES.put(Compat.COMPAT, parse("|java/lang/Object||"));
    SystemManagers.register(TYPES);
  }

  private Hierarchy() {}

  /** The lines of the file by their type, without a string for any of them. */
  static final class Lines {
    private final ByteBuffer text;
    private final int[] table; // 1 + where a line starts, at the hash of its type's descriptor

    Lines(ByteBuffer text) {
      this.text = text;
      int lines = 1, end = text.limit();
      for (int i = 0; i < end; i++) if (text.get(i) == '\n') lines++;
      table = new int[Integer.highestOneBit(lines) * 4];
      for (int at = 0; at < end; at++) {
        int hash = 'L', start = at;
        for (byte b; at < end && (b = text.get(at)) != '|' && b != '\n'; at++) hash = 31 * hash + b;
        if (at < end && text.get(at) == '|') {
          int slot = slot(31 * hash + ';');
          while (table[slot] != 0) slot = slot + 1 & table.length - 1;
          table[slot] = start + 1;
        }
        while (at < end && text.get(at) != '\n') at++;
      }
    }

    private int slot(int hash) { return (hash ^ hash >>> 15) & table.length - 1; }

    /** What follows a class's name, or null. */
    String line(String type) {
      if (!type.startsWith("L")) return null;
      for (int slot = slot(type.hashCode()), at; (at = table[slot]) != 0; slot = slot + 1 & table.length - 1) {
        int from = after(at - 1, type);
        if (from < 0) continue;
        int end = from;
        while (end < text.limit() && text.get(end) != '\n') end++;
        // A Windows checkout can have CRLF. A stray CR in the empty last field makes a class look like an enum.
        if (end > from && text.get(end - 1) == '\r') end--;
        byte[] line = new byte[end - from];
        text.get(from, line);
        return new String(line, StandardCharsets.ISO_8859_1);
      }
      return null;
    }

    private int after(int at, String type) {
      int n = type.length() - 2;
      if (at + n >= text.limit() || text.get(at + n) != '|') return -1;
      for (int i = 0; i < n; i++) if (text.get(at + i) != type.charAt(i + 1)) return -1;
      return at + n + 1;
    }
  }

  private static String descriptor(String name) { return "L" + name + ";"; }

  /** Parsed on first use. Two threads may parse the same line, with equal results. */
  static Type type(String type) {
    Type known = TYPES.get(type);
    if (known != null) return known;
    String line = PLATFORM.line(type);
    if (line == null) return null;
    TYPES.put(type, known = parse(line));
    return known;
  }

  static Type parse(String line) {
    String[] part = line.split("\\|", -1);
    String[] faces = part[2].isEmpty() ? NONE : part[2].split(",");
    for (int i = 0; i < faces.length; i++) faces[i] = descriptor(faces[i]);
    return new Type(part[0].indexOf('i') >= 0 ? null : descriptor(part[1]), faces, part[0], part[3].isEmpty() ? NONE : part[3].split(","));
  }

  static boolean known(String type) { return type(type) != null; }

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
