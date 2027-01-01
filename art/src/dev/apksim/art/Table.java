package dev.apksim.art;

import dev.apksim.art.Resources.Value;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.function.Supplier;

/**
 * One compiled resource table. Entries are found in place: only the chunk offsets of the types an app asks for
 * are kept. Of the variants that suit the device, the best is chosen by Android's rules (ResConfig.better).
 */
final class Table {
  /** The platform table's base. Those of the APKs an app adds follow it (Resources.Source). */
  static final int PLATFORM = 0x40000000;
  final ByteBuffer b;
  /** What its string indexes start from, so that an index names its table too: 0 for the app's own. */
  private final int base;
  private final int strings;
  private final Map<Integer, Integer> packages = new HashMap<>();
  /** The chunks of a type that suit the device, in the table's order, and which of them is better than which. */
  private record Variants(int[] at, boolean[][] better) {}
  private final Map<ResConfig, Map<Integer, Variants>> variants = new HashMap<>();
  private final Supplier<ResConfig> wanted;
  private Map<String, Map<String, Integer>> namesByType;

  Table(ByteBuffer data, int base, Supplier<ResConfig> wanted) {
    b = data;
    this.wanted = wanted;
    this.base = base;
    if (u16(0) != 2) throw new IllegalArgumentException("invalid resources.arsc");
    strings = u16(2);
    if (u16(strings) != 1) throw new IllegalArgumentException("missing resource string pool");
    for (int p = u16(2); p < end(0); p = end(p)) if (u16(p) == 0x200) packages.putIfAbsent(b.getInt(p + 8), p);
  }

  static boolean rtl(Locale locale) {
    return switch (locale.getLanguage()) { case "ar", "fa", "he", "iw", "ur", "yi", "ji", "ps", "dv", "ckb" -> true; default -> false; };
  }

  int u16(int p) { return Short.toUnsignedInt(b.getShort(p)); }
  int u8(int p) { return Byte.toUnsignedInt(b.get(p)); }
  private int end(int p) {
    int size = b.getInt(p + 4);
    if (size < 8 || size > b.limit() - p) throw new IllegalArgumentException("invalid resource chunk");
    return p + size;
  }

  boolean has(int pkg) { return packages.containsKey(pkg); }
  java.util.Set<Integer> packageIds() { return packages.keySet(); }
  int stringCount() { return b.getInt(strings + 8); }
  String string(int index) { return Resources.string(b, strings, index - base); }

  /** Style runs of a pool string as (tag, first, last) triples. */
  List<Object[]> runs(int index) {
    index -= base;
    int count = b.getInt(strings + 12);
    if (index >= count) return List.of();
    int at = strings + b.getInt(strings + 24) + b.getInt(strings + u16(strings + 2) + 4 * (b.getInt(strings + 8) + index));
    List<Object[]> out = new ArrayList<>();
    for (; b.getInt(at) != -1; at += 12)
      out.add(new Object[]{Resources.string(b, strings, b.getInt(at)), b.getInt(at + 4), b.getInt(at + 8)});
    return out;
  }

  /** The density that the variant supplying an entry names, 0 for none. */
  synchronized int folder(int id) {
    int t = chunk(id);
    return t < 0 ? 0 : u16(t + 20 + 14);
  }

  /** The same, but 160 when it names none and -1 for nodpi and anydpi. */
  synchronized int density(int id) {
    int dpi = folder(id);
    return dpi >= 65534 ? -1 : dpi == 0 ? 160 : dpi;
  }

  // ActivityInfo's bits for the table's, which count from mcc and mnc up to color mode.
  private static final int[] CHANGES = {1, 2, 4, 8, 0x10, 0x20, 0x40, 0x80, 0x1000, 0x400, 0, 0x100, 0x200, 0x800, 0x2000, 0, 0x4000};
  int changing(int id) {
    int t = specs().getOrDefault(id >>> 16, -1), index = id & 65535, out = 0;
    if (t < 0 || index >= b.getInt(t + 12)) return 0;
    int flags = b.getInt(t + u16(t + 2) + 4 * index);
    if (flags != 0) for (int i = 0; i < CHANGES.length; i++) if ((flags >> i & 1) != 0) out |= CHANGES[i];
    return out;
  }

  private volatile Map<Integer, Integer> specs;
  /** Where each type says what its entries vary by. A table has hundreds of chunks, and a theme asks for every value. */
  private Map<Integer, Integer> specs() {
    Map<Integer, Integer> known = specs;
    if (known != null) return known;
    known = new HashMap<>();
    for (var p : packages.entrySet())
      for (int at = p.getValue(), t = at + u16(at + 2); t < end(at); t = end(t))
        if (u16(t) == 0x202) known.putIfAbsent(p.getKey() << 8 | u8(t + 8), t);
    return specs = known;
  }

  private int offset(int t, int index) {
    int flags = u8(t + 9), count = b.getInt(t + 12), offsets = t + u16(t + 2);
    if ((flags & 1) != 0) { // Sparse index and offset pairs, in index order.
      int low = 0, high = count - 1;
      while (low <= high) {
        int mid = (low + high) >>> 1, at = u16(offsets + 4 * mid);
        if (at == index) return 4 * u16(offsets + 4 * mid + 2);
        if (at < index) low = mid + 1;
        else high = mid - 1;
      }
      return -1;
    }
    if (index >= count) return -1;
    if ((flags & 2) == 0) return b.getInt(offsets + 4 * index);
    int units = u16(offsets + 2 * index);
    return units == 65535 ? -1 : 4 * units;
  }

  /** The chunk of the variant that the device gets, or -1. As AOSP's FindEntryInternal: each against the best so far. */
  private int chunk(int id) {
    Variants v = variants(id);
    int best = -1;
    for (int i = 0; i < v.at.length; i++) if ((best < 0 || v.better[i][best]) && offset(v.at[i], id & 65535) >= 0) best = i;
    return best < 0 ? -1 : v.at[best];
  }

  private synchronized Variants variants(int id) {
    ResConfig device = wanted.get();
    Map<Integer, Variants> own = variants.get(device);
    if (own == null) {
      if (variants.size() > 8) variants.clear();
      variants.put(device, own = new HashMap<>());
    }
    int key = id >>> 16;
    Variants cached = own.get(key);
    if (cached != null) return cached;
    Integer p = packages.get(id >>> 24);
    if (p == null) return new Variants(new int[0], null);
    record Chunk(int at, ResConfig config) {}
    List<Chunk> types = new ArrayList<>();
    for (int t = p + u16(p + 2); t < end(p); t = end(t)) {
      if (u16(t) != 0x201 || u8(t + 8) != (key & 255)) continue;
      ResConfig config = ResConfig.read(b, t + 20);
      if (config.matches(device)) types.add(new Chunk(t, config));
    }
    boolean[][] better = new boolean[types.size()][types.size()];
    for (int i = 0; i < better.length; i++) for (int j = 0; j < i; j++) better[i][j] = types.get(i).config.better(types.get(j).config, device);
    Variants result = new Variants(types.stream().mapToInt(Chunk::at).toArray(), better);
    own.put(key, result);
    return result;
  }

  /** The languages with resources of their own, in the order of the table. */
  synchronized java.util.Set<String> languages() {
    java.util.Set<String> all = new java.util.LinkedHashSet<>();
    for (int p : packages.values()) for (int t = p + u16(p + 2); t < end(p); t = end(t)) {
      if (u16(t) != 0x201) continue;
      ResConfig c = ResConfig.read(b, t + 20);
      if (!c.language().isEmpty()) all.add(c.language() + (c.script().isEmpty() ? "" : "-" + c.script()) + (c.region().isEmpty() ? "" : "-" + c.region()));
    }
    return all;
  }

  /** The best matching variant in this APK, to compare with the same ID in another split. */
  ResConfig variant(int id) {
    int t = chunk(id);
    return t < 0 ? null : ResConfig.read(b, t + 20);
  }

  int find(int id) {
    int t = chunk(id);
    return t < 0 ? -1 : t + b.getInt(t + 16) + offset(t, id & 65535);
  }

  String packageName(int id) {
    int p = packages.get(id >>> 24), len = 0;
    while (len < 256 && u16(p + 12 + len) != 0) len += 2;
    return StandardCharsets.UTF_16LE.decode(b.slice(p + 12, len)).toString();
  }

  private String keyName(int p, int entry) {
    int index = (u16(entry + 2) & 8) == 0 ? b.getInt(entry + 4) : u16(entry);
    return Resources.string(b, p + b.getInt(p + 276), index);
  }

  String typeName(int id) {
    int p = packages.get(id >>> 24);
    return Resources.string(b, p + b.getInt(p + 268), (id >>> 16 & 255) - 1);
  }

  /** A name does not depend on the device: fall back to any variant that holds the entry. */
  String entryName(int id) {
    Integer p = packages.get(id >>> 24);
    if (p == null) return null;
    int entry = find(id);
    if (entry < 0) for (int t = p + u16(p + 2); t < end(p) && entry < 0; t = end(t)) {
      if (u16(t) != 0x201 || u8(t + 8) != (id >>> 16 & 255)) continue;
      int offset = offset(t, id & 65535);
      if (offset >= 0) entry = t + b.getInt(t + 16) + offset;
    }
    return entry < 0 ? null : keyName(p, entry);
  }

  synchronized int identifier(String type, String name) {
    if (namesByType == null) namesByType = new HashMap<>();
    Map<String, Integer> map = namesByType.get(type);
    if (map == null) {
      map = new HashMap<>();
      Map<String, Integer> out = map;
      packages.forEach((id, p) -> {
        int typePool = p + b.getInt(p + 268);
        int typeCount = b.getInt(typePool + 8);
        int wantedTypeId = 0;
        for (int i = 0; i < typeCount; i++) {
          if (type.equals(Resources.string(b, typePool, i))) {
            wantedTypeId = i + 1;
            break;
          }
        }
        if (wantedTypeId == 0) return;
        boolean[] seen = null;
        for (int t = p + u16(p + 2); t < end(p); t = end(t)) {
          if (u16(t) != 0x201 || u8(t + 8) != wantedTypeId) continue;
          int n = Math.min(65536, b.getInt(t + 12));
          boolean sparse = (u8(t + 9) & 1) != 0;
          int entriesOffset = t + b.getInt(t + 16);
          int offsetsBase = t + u16(t + 2);
          for (int pos = 0; pos < n; pos++) {
            int index = sparse ? u16(offsetsBase + 4 * pos) : pos;
            if (seen != null && index < seen.length && seen[index]) continue;
            int offset = sparse ? 4 * u16(offsetsBase + 4 * pos + 2) : offset(t, index);
            if (offset >= 0) {
              if (seen == null || index >= seen.length) {
                boolean[] grown = new boolean[Math.max(n, index + 1)];
                if (seen != null) System.arraycopy(seen, 0, grown, 0, seen.length);
                seen = grown;
              }
              seen[index] = true;
              out.putIfAbsent(keyName(p, entriesOffset + offset), id << 24 | wantedTypeId << 16 | index);
            }
          }
        }
      });
      namesByType.put(type, map);
    }
    return map.getOrDefault(name, 0);
  }

  boolean bag(int entry) { return (u16(entry + 2) & 1) != 0; }
  int parent(int entry) { return b.getInt(entry + 8); }

  int count(int entry) {
    int n = b.getInt(entry + 12);
    if (u16(entry) < 16 || n < 0 || n > (b.limit() - entry - u16(entry)) / 12)
      throw new IllegalArgumentException("bad resource bag size");
    return n;
  }

  Value value(int type, int data) { return new Value(type, type == 3 ? data + base : data); }

  int key(int entry, int i) { return b.getInt(entry + u16(entry) + 12 * i); }
  Value item(int entry, int i) {
    int at = entry + u16(entry) + 12 * i;
    return value(u8(at + 7), b.getInt(at + 8));
  }

  Value raw(int entry) {
    int flags = u16(entry + 2);
    if ((flags & 1) != 0) return null; // bag
    int at = (flags & 8) != 0 ? entry : entry + u16(entry);
    return value(u8(at + 3), b.getInt(at + 4));
  }
}
