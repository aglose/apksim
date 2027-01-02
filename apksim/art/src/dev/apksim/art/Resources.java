package dev.apksim.art;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.*;
import java.util.zip.ZipFile;

/** Scalar resources. Resolve individual entries in the APK's table without expanding its string pool. */
final class Resources {
  private final Vm vm;
  static final String ASSETS = "Landroid/content/res/AssetManager;", APK = "Landroid/content/res/ApkAssets;";
  private Table platform;
  private Source own = new Source(null, null, 0);
  // The low 30 bits below PLATFORM hold up to 256 installed string pools of 2^22 strings.
  private static final int POOL_BITS = 22;
  private List<Source> installed = List.of(own);
  private String[] splitNames = new String[0];

  List<Source> installed() { return installed; }
  String[] splitNames() { return splitNames.clone(); }
  String[] splitPaths() { return installed.stream().skip(1).map(Source::path).toArray(String[]::new); }

  void install(InstalledApks apks, String tag) {
    configure(apks.base().path(), apks.base().index(), tag);
    if (apks.parts.size() == 1) return;
    List<Source> sources = new ArrayList<>(installed);
    splitNames = new String[apks.parts.size() - 1];
    for (int i = 1; i < apks.parts.size(); i++) {
      var part = apks.parts.get(i);
      splitNames[i - 1] = part.name();
      Source source = new Source(part.path(), part.index(), i << POOL_BITS);
      String file = "split_" + part.name().replaceAll("[^A-Za-z0-9._-]", "_") + ".apk";
      source.name = own.path().substring(0, own.path().lastIndexOf('/') + 1) + file;
      for (Source previous : sources) if (source.name.equals(previous.path()))
        throw new IllegalArgumentException("duplicate installed APK path " + file);
      sources.add(source);
    }
    installed = List.copyOf(sources);
  }

  /** What apps added, in the order of the bases of their string indexes. */
  private final List<Source> added = new java.util.concurrent.CopyOnWriteArrayList<>();
  private final Map<String, Source> named = new HashMap<>(); // by path: what the file there last was
  /** The name the app knows the APK by, when that is not the installed app's. */
  String path;
  private final Vm.Obj assets = new Vm.Obj(ASSETS);
  private volatile Locale locale = Locale.US, system = locale;

  Resources(Vm vm) { this.vm = vm; assets.data = this; }

  void configure(Path apk, String tag) { configure(apk, null, tag); }

  void configure(Path apk, ApkIndex index, String tag) {
    own = new Source(apk, apk == null ? null : index != null ? index : new ApkIndex(apk), 0);
    installed = List.of(own);
    splitNames = new String[0];
    try {
      system = locale = new Locale.Builder().setLanguageTag(tag.replace('_', '-')).build();
    } catch (IllformedLocaleException e) {
      throw new IllegalArgumentException("invalid --locale " + tag);
    }
    system = locale;
    if (locale.getLanguage().isEmpty()) throw new IllegalArgumentException("invalid --locale " + tag);
  }

  /** The language the app shows, which it can change itself. */
  Locale locale() { return locale; }
  void locale(Locale chosen) { locale = chosen; }
  /** The device's language. */
  void system(Locale chosen) { system = chosen; }
  Locale system() { return system; }
  Path apk() { return own.apk; }
  ApkIndex files() { return own.files; }

  /** An APK: the installed one, or one that the app gave an AssetManager of its own. */
  final class Source {
    final Path apk;
    final ApkIndex files;
    private final int base;
    private Table table;
    private boolean read;
    String name, stamp; // null: the installed app's
    private long content; // a checksum: a file that is written again with the same bytes is the same APK
    private Source same; // under another name or stamp, whose table this one shares

    Source(Path apk, ApkIndex files, int base) {
      this.apk = apk;
      this.files = files;
      this.base = base;
    }

    String path() { return name != null ? name : path != null ? path : vm.framework.context.sourceDir(); }

    synchronized Table table() {
      if (same != null) return same.table();
      if (read || files == null) return table;
      try {
        ApkIndex.Entry entry = files.entry("resources.arsc");
        if (entry != null) {
          if (entry.size() < 12 || entry.size() > 256L << 20) throw new IOException("invalid resources.arsc size");
          table = new Table(files.mapEntry(entry, entry.size()), base, Resources.this::wanted);
          if (installed.size() > 1 && base < Table.PLATFORM && table.stringCount() > 1 << POOL_BITS)
            throw new IllegalArgumentException("split resource string pool too large");
        }
        read = true;
        return table;
      } catch (IOException e) {
        throw new IllegalArgumentException(e.getMessage(), e);
      }
    }
  }

  /** An AssetManager that the app made, with the APKs it added: how apps load a skin's or a plug-in's resources. */
  static final class Assets {
    final Vm.Obj manager;
    volatile Scope configured;
    final List<Source> sources = new java.util.concurrent.CopyOnWriteArrayList<>();
    Assets(Vm.Obj manager) { this.manager = manager; }
  }

  /** {@code addAssetPath}: the cookie of the APK, or 0 when there is none. */
  private int add(Assets to, String name) {
    if (name == null) throw new Vm.Thrown(new NullPointerException("path"));
    synchronized (added) { return addOnly(to, name); } // a table's base is its place in the list
  }

  private int addOnly(Assets to, String name) {
    for (Source s : to.sources) if (s.path().equals(name)) return 2 + to.sources.indexOf(s);
    Source found = null;
    for (Source s : installed) if (name.equals(s.path())) found = s;
    String stamp = vm.storage.stamp(name);
    Source last = named.get(name);
    if (found == null && last != null && java.util.Objects.equals(last.stamp, stamp)) found = last;
    if (found == null) {
      Resources test = vm.instrumentation == null ? null : vm.instrumentation.test;
      try {
        if (test != null && name.equals(test.own.path())) added.add(found = new Source(test.own.apk, test.own.files, nextBase()));
        else {
          Path copy = vm.storage.archive(name);
          if (copy == null) return 0;
          // An added APK lives with the guest. Ordinary ZipFiles use OPEN_DELETE and need no JVM-lifetime record.
          copy.toFile().deleteOnExit();
          long content = checksum(copy);
          Source had = null;
          for (Source s : added) if (s.content == content && content != 0) had = s;
          if (had != null) {
            java.nio.file.Files.deleteIfExists(copy);
            found = new Source(had.apk, had.files, had.base);
            found.same = had;
          } else {
            ApkIndex index;
            try {
              index = new ApkIndex(copy);
              index.entry("resources.arsc"); // fails when it is no APK
            } catch (IOException notAnApk) {
              java.nio.file.Files.deleteIfExists(copy);
              throw notAnApk;
            }
            added.add(found = new Source(copy, index, nextBase()));
            found.content = content;
          }
        }
      } catch (IOException notAnApk) { return 0; }
      found.name = name;
      found.stamp = stamp;
      named.put(name, found);
    }
    to.sources.add(found);
    return 1 + to.sources.size(); // the first is the platform's
  }

  private int nextBase() {
    int base = Table.PLATFORM + (added.size() + 1 << 24);
    if (base < 0) throw new UnsupportedOperationException("more than 62 different APKs with resources");
    return base;
  }

  private static long checksum(Path file) throws IOException {
    var sum = new java.util.zip.CRC32();
    try (var in = java.nio.file.Files.newInputStream(file)) {
      byte[] part = new byte[1 << 16];
      for (int n; (n = in.read(part)) > 0; ) sum.update(part, 0, n);
    }
    return java.nio.file.Files.size(file) << 32 | sum.getValue();
  }

  private Table app() { return own.table(); }

  static Table readTable(ZipFile zip, java.util.function.Supplier<ResConfig> wanted) throws IOException {
    var entry = zip.getEntry("resources.arsc");
    if (entry == null) return null;
    if (entry.getSize() < 12 || entry.getSize() > 256L << 20) throw new IOException("invalid resources.arsc size");
    try (var in = zip.getInputStream(entry)) {
      return new Table(Apk.readEntry(in, (int) entry.getSize(), entry.getSize()).order(ByteOrder.LITTLE_ENDIAN), 0, wanted);
    }
  }

  // The platform's own theme data, built into the engine (scripts/art-framework-table.py). Files stay compressed.
  // The build unpacks framework.zip, so each is a file of art.jar that is read when it is asked for.
  private static byte[] platformFile(String name) {
    try (var in = Resources.class.getResourceAsStream("framework/" + name)) {
      return in == null ? null : in.readAllBytes();
    } catch (IOException e) { throw new UncheckedIOException(e); }
  }

  /** The ActivityInfo.CONFIG_ changes that can give a resource another value. */
  int changing(int id) { Table t = table(id); return t == null ? 0 : t.changing(id); }

  /** The table that defines an ID, set up for the current device, or null. */
  private Table table(int id) {
    if (id >>> 24 == 1) return platform();
    Assets set = set();
    if (set == null) {
      if (installed.size() == 1) return app();
      Table best = null;
      ResConfig selected = null, device = wanted();
      for (Source s : installed) {
        Table t = s.table();
        if (t == null || !t.has(id >>> 24)) continue;
        ResConfig variant = t.variant(id);
        if (variant != null && (selected == null || variant.better(selected, device))) {
          best = t;
          selected = variant;
        } else if (best == null) best = t;
      }
      return best;
    }
    // As Android: of two APKs that have an entry, the one that was added first.
    Table first = null;
    for (Source s : set.sources) {
      Table t = s.table();
      if (t == null || !t.has(id >>> 24)) continue;
      if (t.find(id) >= 0) return t;
      if (first == null) first = t;
    }
    return first;
  }

  private synchronized Table platform() {
    if (platform != null) return platform;
    ByteBuffer built = JarFiles.resources();
    if (built == null) throw new IllegalStateException("art.jar lacks framework/resources.arsc, run scripts/build-art.sh");
    return platform = new Table(built.order(ByteOrder.LITTLE_ENDIAN), Table.PLATFORM, this::wanted);
  }

  /** The APK that a string index is from, or null for the platform's. */
  private Source source(int index) {
    if (index < Table.PLATFORM) return installed.size() == 1 ? own : installed.get(index >>> POOL_BITS);
    return index >>> 24 == Table.PLATFORM >>> 24 ? null : added.get((index - Table.PLATFORM >>> 24) - 1);
  }

  private Table stringTable(int index) {
    Source s = source(index);
    return s == null ? platform() : s.table();
  }

  String string(int index) { return index < 0 ? SystemText.at(index) : stringTable(index).string(index); }

  /** A string with its inline styles, as Android's getText returns it. */
  Object styled(int index) {
    Table t = stringTable(index);
    var runs = t.runs(index);
    return runs.isEmpty() ? t.string(index) : StyledText.styled(vm, t.string(index), runs);
  }

  static String string(ByteBuffer table, int strings, int index) {
    if (index < 0 || index >= table.getInt(strings + 8)) throw new IllegalArgumentException("bad resource string index");
    int at = strings + table.getInt(strings + 20) + table.getInt(strings + Short.toUnsignedInt(table.getShort(strings + 2)) + index * 4);
    boolean utf8 = (table.getInt(strings + 16) & 256) != 0;
    int size;
    if (utf8) {
      at += Byte.toUnsignedInt(table.get(at)) > 127 ? 2 : 1; // skip character count, use byte count
      size = Byte.toUnsignedInt(table.get(at++));
      if (size > 127) size = (size & 127) * 256 + Byte.toUnsignedInt(table.get(at++));
    } else {
      size = Short.toUnsignedInt(table.getShort(at));
      at += 2;
      if (size > 32767) {
        size = (size & 32767) * 65536 + Short.toUnsignedInt(table.getShort(at));
        at += 2;
      }
      size = Math.multiplyExact(size, 2);
    }
    if (at < strings || at > table.limit() - size || size > table.getInt(strings + 4) - (at - strings)) throw new IllegalArgumentException("bad resource string size");
    return (utf8 ? StandardCharsets.UTF_8 : StandardCharsets.UTF_16LE).decode(table.slice(at, size)).toString();
  }

  /** What the calling thread's resources are for, when not the app's own configuration. */
  private final ThreadLocal<ResConfig> scope = new ThreadLocal<>();
  volatile boolean scoped; // whether the app made resources for another configuration at all

  /** What a dp and an sp are in pixels. An app can ask for resources of another density or font size. */
  record Units(int dpi, float dp, float sp) {
    static final Units DEVICE = new Units(Configs.DPI, Configs.DPI / 160f, Configs.DPI / 160f);

    // Android's FontScaleConverter control points. The intermediate tables through 1.5 are
    // linear blends of 1 and 1.5, and 1.8 is a blend of 1.5 and 2. Small text scales in full.
    private static final float[] SP = {0, 12, 14, 18, 20, 24, 30, 100};
    private static final float[] LARGE = {0, 18, 22, 24, 26, 28, 30, 100};
    private static final float[] LARGEST = {0, 24, 26, 30, 34, 36, 38, 100};

    /** Map sp to pixels, or invert the same piecewise linear curve for TypedValue. */
    static float font(float value, float density, float scaled, boolean inverse) {
      float scale = scaled / density;
      if (!(scale >= 1.05f && scale <= 2f)) return inverse ? (scaled == 0 ? 0 : value / scaled) : value * scaled;
      float[] from = scale <= 1.5f ? SP : LARGE, to = scale <= 1.5f ? LARGE : LARGEST;
      float fraction = (scale - (scale <= 1.5f ? 1 : 1.5f)) * 2;
      float n = Math.abs(value) / (inverse ? density : 1), previous = 0;
      for (int i = 1; i < SP.length; i++) {
        float dp = from[i] + (to[i] - from[i]) * fraction;
        if (n <= (inverse ? dp : SP[i])) {
          float step = SP[i] - SP[i - 1];
          float result = inverse ? SP[i - 1] + (n - previous) * step / (dp - previous)
              : previous + (n - SP[i - 1]) * (dp - previous) / step;
          return Math.copySign(result * (inverse ? 1 : density), value);
        }
        previous = dp;
      }
      return inverse ? value / density : value * density;
    }

    float pixels(int unit, float n) {
      return switch (unit) {
        case 0 -> n;
        case 1 -> n * dp;
        case 2 -> font(n, dp, sp, false);
        case 3 -> n * dpi * (1f / 72);
        case 4 -> n * dpi;
        case 5 -> n * dpi * (1f / 25.4f);
        default -> throw new IllegalArgumentException("invalid dimension");
      };
    }
    static Units of(int dpi, float fontScale) {
      return dpi == Configs.DPI && fontScale == 1 ? DEVICE : new Units(dpi, dpi / 160f, dpi / 160f * fontScale);
    }
  }
  private static volatile Units shared = Units.DEVICE;
  private static volatile boolean mixed;
  private static final ThreadLocal<Units> UNITS = new ThreadLocal<>();
  static Units units() {
    Units own = mixed ? UNITS.get() : null;
    return own != null ? own : shared;
  }
  /** The app changed its own configuration in place. */
  static void units(Units all) { shared = all; }

  private final ThreadLocal<Scope> current = new ThreadLocal<>();
  private Assets set() {
    Scope active = scoped ? current.get() : null;
    return active == null ? null : active.set;
  }

  record Entered(ResConfig wanted, Units units, Scope active) {}
  Entered enter(Scope to) {
    Entered before = new Entered(scope.get(), UNITS.get(), current.get());
    to.enter();
    return before;
  }

  /** Whether the calling thread is about resources other than the app's own. */
  boolean entered() { return scope.get() != null; }

  /** The app's own resources, whatever is in force. */
  Entered enterOwn() {
    Entered before = new Entered(scope.get(), UNITS.get(), current.get());
    leave(new Entered(null, null, null));
    return before;
  }

  void leave(Entered before) {
    if (before.wanted == null) scope.remove(); else scope.set(before.wanted);
    if (before.units == null) UNITS.remove(); else UNITS.set(before.units);
    if (before.active == null) current.remove(); else current.set(before.active);
  }

  private ResConfig wanted() {
    ResConfig own = scoped ? scope.get() : null;
    return own != null ? own : Configs.of(vm).wanted();
  }

  record Value(int type, int data) {}

  private int find(int id) {
    Table t = table(id);
    return t == null ? -1 : t.find(id);
  }

  String name(int id, String method) {
    Table t = table(id);
    String key = t == null ? null : t.entryName(id);
    if (key == null) throw missing("Unable to find resource", id);
    if (method.startsWith("getResourcePackageName")) return t.packageName(id);
    if (method.startsWith("getResourceEntryName")) return key;
    return method.startsWith("getResourceTypeName") ? t.typeName(id) : t.packageName(id) + ":" + t.typeName(id) + "/" + key;
  }

  /** The entry's name alone, or null when the table has none. */
  String entryName(int id) {
    Table t = id >>> 24 == 0 ? null : table(id);
    return t == null ? null : t.entryName(id);
  }

  /** A platform attribute that no app can name, which the platform's own styles set. */
  int hidden(String attribute) { return table(0x01000000).identifier("^attr-private", attribute); }
  int identifier(String name, String type, String pkg) {
    if (name.startsWith("@")) name = name.substring(1);
    int colon = name.indexOf(':');
    if (colon >= 0) {
      pkg = name.substring(0, colon);
      name = name.substring(colon + 1);
    }
    int slash = name.indexOf('/');
    if (slash >= 0) {
      type = name.substring(0, slash);
      name = name.substring(slash + 1);
    }
    if (type == null) return 0;
    if ("android".equals(pkg)) return table(0x01000000).identifier(type, name);
    Assets set = set();
    for (Source s : set == null ? installed : set.sources) {
      int id = identifier(s.table(), name, type, pkg);
      if (id != 0) return id;
    }
    return 0;
  }

  private int identifier(Table t, String name, String type, String pkg) {
    if (t == null) return 0;
    // The app's own table answers to its manifest package too, which a build variant may rename.
    String wanted = pkg;
    if (pkg != null && !pkg.equals(vm.framework.context.pkg)
        && t.packageIds().stream().noneMatch(id -> t.packageName(id << 24).equals(wanted))) return 0;
    return t.identifier(type, name);
  }

  // A style is a bag of values keyed by attribute ID. Return the original typed value so the theme can
  // distinguish a resource reference from a literal. App styles may continue in the platform's.
  Value style(int styleId, int attrId) {
    for (int depth = 0; depth < 64 && styleId != 0; depth++) {
      Table t = table(styleId);
      int entry = t == null ? -1 : t.find(styleId);
      if (entry < 0) break;
      if (!t.bag(entry)) {
        Value v = t.raw(entry);
        if (v.type != 1) break;
        styleId = v.data;
        continue;
      }
      // aapt sorts a bag's attributes, except that older builds append some.
      for (int i = 0, n = t.count(entry); i < n; i++) if (t.key(entry, i) == attrId) return t.item(entry, i);
      styleId = t.parent(entry);
    }
    return null;
  }

  /** What the styles come to in one configuration(). */
  private record Merged(Object configuration, Map<Integer, Map<Integer, Value>> styles, Map<Integer, Integer> changes) {}
  /** Those in use, the last one first: an app with a context for the night goes from one to another. */
  private final ArrayDeque<Merged> merged = new ArrayDeque<>();
  private record Choice(ResConfig wanted, Assets set, int size) {}

  private Merged merged() {
    Object now = configuration();
    Merged last = merged.peekFirst();
    if (last != null && last.configuration.equals(now)) return last;
    Merged found = null;
    for (Merged m : merged) if (m.configuration.equals(now)) found = m;
    if (found != null) merged.remove(found);
    else {
      if (merged.size() >= 3) merged.removeLast();
      found = new Merged(now, new HashMap<>(), new HashMap<>());
    }
    merged.addFirst(found);
    return found;
  }

  /** Changes whenever a different resource variant could be chosen. */
  Object configuration() {
    Assets set = set();
    return set == null ? wanted() : new Choice(wanted(), set, set.sources.size());
  }

  /** A style's own and inherited attributes. Views ask for dozens at a time, so keep the merged styles in use. */
  synchronized Map<Integer, Value> style(int id) { return merged().styles.computeIfAbsent(id, this::merge); }

  /** The style that sets an attribute: this one or one it inherits from. 0 when none does. */
  int origin(int styleId, int attr) {
    for (int depth = 0; depth < 64 && styleId != 0; depth++) {
      Table t = table(styleId);
      int entry = t == null ? -1 : t.find(styleId);
      if (entry < 0) break;
      if (t.bag(entry)) {
        for (int i = 0, n = t.count(entry); i < n; i++) if (t.key(entry, i) == attr) return styleId;
        styleId = t.parent(entry);
      } else styleId = t.raw(entry).type == 1 ? t.raw(entry).data : 0;
    }
    return 0;
  }

  /** The configuration changes that can give a style, or one it inherits from, other values. */
  synchronized int styleChanges(int styleId) {
    return merged().changes.computeIfAbsent(styleId, this::mergeChanges);
  }

  private int mergeChanges(int styleId) {
    int mask = 0;
    for (int depth = 0; depth < 64 && styleId != 0; depth++) {
      Table t = table(styleId);
      int entry = t == null ? -1 : t.find(styleId);
      if (entry < 0) break;
      mask |= t.changing(styleId);
      styleId = t.bag(entry) ? t.parent(entry) : t.raw(entry).type == 1 ? t.raw(entry).data : 0;
    }
    return mask;
  }

  private Map<Integer, Value> merge(int styleId) {
    Map<Integer, Value> out = new HashMap<>();
    for (int depth = 0; depth < 64 && styleId != 0; depth++) {
      Table t = table(styleId);
      int entry = t == null ? -1 : t.find(styleId);
      if (entry < 0) break;
      if (!t.bag(entry)) {
        Value v = t.raw(entry);
        if (v.type != 1) break;
        styleId = v.data;
        continue;
      }
      for (int i = 0, n = t.count(entry); i < n; i++) out.putIfAbsent(t.key(entry, i), t.item(entry, i));
      styleId = t.parent(entry);
    }
    return out;
  }

  Value rawValue(int id) {
    Table t = table(id);
    int entry = t == null ? -1 : t.find(id);
    if (entry < 0) return (id >>> 16) == 0x106 ? Colors.system(id) : (id >>> 16) == 0x104 ? SystemText.value(id) : null;
    return t.raw(entry);
  }

  Value resolve(int id, int depth) {
    if (depth > 16) return null;
    Value v = rawValue(id);
    return v != null && v.type == 1 ? resolve(v.data, depth + 1) : v;
  }

  /** Density of the configuration a file resource comes from: 160 (mdpi) when unspecified, -1 for nodpi and anydpi. */
  int density(int id) {
    for (int depth = 0; depth < 16; depth++) {
      Value v = rawValue(id);
      if (v == null) return 160;
      if (v.type != 1) return table(id).density(id);
      id = v.data;
    }
    return 160;
  }

  /** The density TypedValue reports for a file: 0 when its folder names none. */
  int folder(int id) {
    Value v = rawValue(id);
    for (int depth = 0; depth < 16 && v != null && v.type == 1; depth++) v = rawValue(id = v.data);
    return v == null || v.type != 3 ? 0 : table(id).folder(id);
  }

  static float pixels(int complex) {
    // The mantissa is a signed 24-bit integer, radix encodes the number of fractional bits.
    float number = Math.scalb((float) (complex >> 8), -switch ((complex >> 4) & 3) {
      case 0 -> 0; case 1 -> 7; case 2 -> 15; default -> 23;
    });
    return units().pixels(complex & 15, number);
  }

  /** The items of an array resource, with references followed. */
  Value[] array(int id) { return array("Array resource", id); }

  private Value[] array(String kind, int id) {
    Table t = table(id);
    int entry = t == null ? -1 : t.find(id);
    for (int depth = 0; entry >= 0 && !t.bag(entry) && depth < 16; depth++) {
      Value v = t.raw(entry);
      if (v.type != 1) throw missing(kind, id);
      t = table(v.data);
      entry = t == null ? -1 : t.find(v.data);
    }
    if (entry < 0) throw missing(kind, id);
    Value[] values = new Value[t.count(entry)];
    for (int i = 0; i < values.length; i++) values[i] = t.item(entry, i);
    return values;
  }

  private Value follow(Value v) { return v != null && v.type == 1 ? resolve(v.data, 0) : v; }

  private String[] strings(String kind, int id) {
    Value[] values = array(kind, id);
    String[] out = new String[values.length];
    for (int i = 0; i < out.length; i++) {
      Value v = follow(values[i]);
      if (v != null) out[i] = v.type == 3 ? string(v.data) : coerce(v);
    }
    return out;
  }

  /** The text of a non-string value, as TypedValue.coerceToString gives it. */
  static String coerce(Value v) {
    return switch (v.type) {
      case 4 -> Float.toString(Float.intBitsToFloat(v.data));
      case 5, 6 -> {
        float n = Math.scalb((float) (v.data >> 8), -switch (v.data >> 4 & 3) { case 0 -> 0; case 1 -> 7; case 2 -> 15; default -> 23; });
        if (v.type == 6) yield n * 100 + ((v.data & 15) == 0 ? "%" : "%p");
        yield n + switch (v.data & 15) { case 0 -> "px"; case 1 -> "dip"; case 2 -> "sp"; case 3 -> "pt"; case 4 -> "in"; default -> "mm"; };
      }
      case 17 -> "0x" + Integer.toHexString(v.data);
      case 18 -> v.data != 0 ? "true" : "false";
      default -> v.type >= 28 && v.type <= 31 ? "#" + Integer.toHexString(v.data) : v.type >= 16 && v.type <= 31 ? Integer.toString(v.data) : null;
    };
  }

  private String quantity(int id, int count) {
    Table t = table(id);
    int entry = t == null ? -1 : t.find(id);
    if (entry < 0 || !t.bag(entry)) throw missing("Plural resource", id);
    int wanted = Plurals.key(language(), count);
    Value other = null;
    for (int i = 0, n = t.count(entry); i < n; i++) {
      if (t.key(entry, i) == wanted) return string(follow(t.item(entry, i)).data);
      if (t.key(entry, i) == 0x01000004) other = t.item(entry, i);
    }
    if (other == null) throw missing("Plural resource", id);
    return string(follow(other).data);
  }

  Vm.Thrown missing(int id) { return missing("Resource", id); }

  /** What Android says about an ID that nothing has, by the kind of value that was asked for. */
  Vm.Thrown missing(String kind, int id) { return notFound(kind + " ID #0x" + Integer.toHexString(id)); }

  private Vm.Thrown notFound(String message) {
    Vm.Obj error = vm.allocate("Landroid/content/res/Resources$NotFoundException;");
    error.data = message;
    return new Vm.Thrown(error);
  }

  private int data(int id, int first, int last) {
    Value v = resolve(id, 0);
    if (v == null) throw missing(id);
    if (v.type < first || v.type > last)
      throw notFound("Resource ID #0x" + Integer.toHexString(id) + " type #0x" + Integer.toHexString(v.type) + " is not valid");
    return v.data;
  }

  String text(int id) {
    Value v = resolve(id, 0);
    String text = v == null ? null : v.type == 3 ? string(v.data) : coerce(v);
    if (text == null) throw missing("String resource", id);
    return text;
  }

  private Object chars(int id) {
    Value v = resolve(id, 0);
    return v != null && v.type == 3 ? styled(v.data) : text(id);
  }

  // Copy only a requested small asset. Neither the archive nor a host stream escapes into app code.
  private Object asset(String path, boolean list) {
    try {
      if (!list) return entry(holder("assets/" + path), "assets/", path);
      Assets set = set();
      String folder = "assets/" + path + (path.isEmpty() || path.endsWith("/") ? "" : "/");
      if (set == null && installed.size() == 1) {
        check(own, path);
        return own.files.list(folder);
      }
      Set<String> all = new java.util.TreeSet<>();
      for (Source s : set == null ? installed : set.sources) {
        check(s, path);
        all.addAll(Arrays.asList((String[]) s.files.list(folder)));
      }
      return all.toArray(String[]::new);
    } catch (IOException error) {
      throw new Vm.Thrown(error);
    }
  }

  // SoLoader enumerates the installed APK to find uncompressed ABI entries. The path
  // comes from ApplicationInfo. Never pass a guest-supplied filename to the host.
  /** The installed APK on the host, or null when the path is another file. */
  Path archive(String path) {
    for (Source s : installed) if (s.apk != null && s.path().equals(path)) return s.apk;
    return null;
  }

  /** A resource's file, or null: the platform's own for a platform ID, else one of the APK that has the resource. */
  InputStream file(int id) {
    Value v = resolve(id, 0);
    return v == null || v.type != 3 || v.data < 0 ? null : content(v.data);
  }

  /** The file that a string of a table names. */
  InputStream content(int index) {
    Source from = source(index);
    if (from != null) return file(from, string(index));
    byte[] data = platformFile(string(index));
    return data == null ? null : new ByteArrayInputStream(data);
  }

  /** Where a resource's uncompressed file is in its APK, or null when that is compressed. */
  Vm.Obj place(int id) throws IOException {
    Value v = resolve(id, 0);
    return v == null || v.type != 3 || source(v.data) == null ? null : descriptor(source(v.data), string(v.data));
  }

  Vm.Obj placeOfAsset(String name) throws IOException { return descriptor(holder("assets/" + name), "assets/" + name); }

  private Vm.Obj descriptor(Source from, String name) throws IOException {
    long[] place = from.files == null ? null : from.files.place(name);
    if (place == null) return null;
    Object file = vm.construct("Ljava/io/File;", "(Ljava/lang/String;)V", from.path());
    return Descriptors.asset(Descriptors.open(vm, file, 0x10000000), place[0], place[1]);
  }

  /** The APK of the current set that has a file: of two, the one added last. */
  private Source holder(String name) throws IOException {
    Assets set = set();
    if (set == null && installed.size() == 1) return own;
    List<Source> sources = set == null ? installed : set.sources;
    for (int i = sources.size() - 1; i >= 0; i--) if (sources.get(i).files.entry(name) != null) return sources.get(i);
    return new Source(null, null, 0);
  }

  /** A file of the installed APK. */
  InputStream classResource(String path) {
    for (Source s : installed) {
      InputStream in = file(s, path);
      if (in != null) return in;
    }
    return null;
  }

  InputStream file(Source from, String path) {
    try { return (InputStream) entry(from, "", path); }
    catch (Vm.Thrown e) {
      if (e.value instanceof FileNotFoundException) return null;
      throw e;
    }
  }

  private static void check(Source from, String path) throws IOException {
    if (from.files == null || path.startsWith("/") || Arrays.asList(path.split("/")).contains("..")) throw new FileNotFoundException(path);
  }

  private Object entry(Source from, String prefix, String path) {
    try {
      check(from, path);
      byte[] data = from.files.read(prefix + path);
      if (data == null) throw new FileNotFoundException(path);
      return new ByteArrayInputStream(data);
    } catch (IOException error) {
      throw new Vm.Thrown(error);
    }
  }

  /** What a Resources object is for when it is not the app's own configuration. */
  final class Scope {
    private volatile Vm.Obj config;
    private Vm.Obj manager;
    private final Assets set;
    private ResConfig wanted, device;
    private Units units;

    Scope(Vm.Obj config, Assets set) {
      this.set = set;
      configure(config);
    }

    Vm.Obj config() { return config; }
    Assets set() { return set; }

    /** A configuration context shares APKs, but has its own manager for native resource queries. */
    synchronized Vm.Obj manager() {
      if (manager != null) return manager;
      if (config == Configs.of(vm).shared()) return set == null ? assets : set.manager;
      manager = new Vm.Obj(ASSETS);
      manager.data = this;
      return manager;
    }

    /** Its contexts and themes follow. */
    synchronized void configure(Vm.Obj to) {
      Configs all = Configs.of(vm);
      config = to;
      device = to == all.shared() ? all.wanted() : null;
      wanted = all.settings(to, set);
      units = Configs.units(to);
    }

    private synchronized void enter() {
      // The shared Configuration changes in place. Package resources and themes follow it,
      // while explicit configuration contexts retain their own snapshot.
      if (device != null && device != Configs.of(vm).wanted()) configure(config);
      scope.set(wanted);
      if (units != shared) mixed = true;
      UNITS.set(units);
      current.set(this);
    }
  }

  /** Whether two scopes read the same APKs. */
  static boolean same(Scope a, Scope b) {
    Assets one = a == null ? null : a.set, two = b == null ? null : b.set;
    return one == two || one != null && two != null && one.sources.equals(two.sources);
  }

  /** A package with its own ID space. Its nested XML, styles and strings must all see the same APK. */
  Scope packageScope(String path) {
    Assets set = new Assets(new Vm.Obj(ASSETS));
    set.manager.data = set;
    if (add(set, path) == 0) throw new IllegalArgumentException("No resources at " + path);
    scoped = true;
    return scope(set);
  }

  /** An android.content.res.Resources for it. */
  Vm.Obj packageResources(String path) {
    Scope scope = packageScope(path);
    return scoped(scope.config, scope.set);
  }

  /** The languages that the app's resources have, or those of a set. */
  Set<String> languages(Assets set) {
    Set<String> all = new java.util.TreeSet<>();
    for (Source s : set == null ? installed : set.sources) if (s.table() != null) all.addAll(s.table().languages());
    return all;
  }

  /** What the calls on an AssetManager of the app's are about. */
  Scope scope(Assets set) {
    Scope configured = set.configured;
    return configured == null ? new Scope(Configs.of(vm).shared(), set) : configured;
  }

  /** Native callers can query a manager on a different thread, outside the original context. */
  Vm.Obj assetConfiguration(Vm.Obj manager) {
    if (manager.data instanceof Scope own) return own.config;
    if (manager.data instanceof Assets made && made.configured != null) return made.configured.config;
    return Configs.of(vm).shared();
  }

  Vm.Obj scoped(Vm.Obj config, Assets set) {
    scoped = true;
    Vm.Obj made = vm.allocate("Landroid/content/res/Resources;");
    made.data = new Scope(config, set);
    return made;
  }

  /** These resources as a screen of another density would see them. */
  Entered dense(Vm.Obj self, int dpi) {
    Vm.Obj config = vm.allocate(Configs.CONFIG);
    config.fields = new java.util.HashMap<>((self.data instanceof Scope own ? own.config : Configs.of(vm).shared()).fields);
    config.fields.put("densityDpi", dpi);
    return enter((Scope) scoped(config, self.data instanceof Scope own ? own.set : null).data);
  }

  /** Resources an app makes for a configuration. With the app's own they stay the app's, and follow it. */
  void make(Vm.Obj self, Vm.Obj from, Vm.Obj metrics, Vm.Obj config) {
    Assets set = from == null ? null : from.data instanceof Assets given ? given
        : from.data instanceof Scope scope ? scope.set : null;
    Vm.Obj own = vm.allocate(Configs.CONFIG);
    Configs all = Configs.of(vm);
    own.fields = new java.util.HashMap<>((config == null ? all.shared() : config).fields);
    if (metrics != null && (int) own.fields.getOrDefault("densityDpi", 0) == 0) own.fields.put("densityDpi", metrics.fields.getOrDefault("densityDpi", 0));
    if (set != null || !all.settings(own, null).equals(all.wanted()) || !Configs.units(own).equals(shared)
        || Configs.grammaticalGender(own) != Configs.grammaticalGender(all.shared())) {
      scoped = true;
      Scope scope = new Scope(own, set);
      if (set != null && from == set.manager) {
        scope.manager = from;
        set.configured = scope;
      }
      self.data = scope;
    }
  }

  /** The language of the resources asked, whose rules their plurals and formats follow. */
  private Locale language() {
    ResConfig own = scoped ? scope.get() : null;
    return own == null || own.language().isEmpty() ? locale : new Locale.Builder().setLanguage(own.language()).setRegion(own.region()).setScript(own.script()).build();
  }

  private String format(String text, Object[] given) {
    Object[] args = given.clone();
    for (int i = 0; i < args.length; i++) if (!(args[i] instanceof Integer)) args[i] = Interpreter.identity(args[i]);
    return String.format(language(), text, args);
  }

  private Object manager(Vm.Obj self, String method, Object[] a) {
    return switch (method) {
      case "<init>()V" -> {
        self.data = new Assets(self);
        scoped = true;
        yield null;
      }
      case "addAssetPath(Ljava/lang/String;)I" -> {
        if (!(self.data instanceof Assets made)) throw new UnsupportedOperationException(ASSETS + ".addAssetPath of the app's own AssetManager");
        yield add(made, (String) a[0]);
      }
      case "getApkAssets()[" + APK -> {
        List<Object> all = new ArrayList<>();
        all.add("/system/framework/framework-res.apk");
        if (set() != null) for (Source s : set().sources) all.add(s.path());
        else for (Source s : installed) all.add(s.path());
        Object[] out = (Object[]) Interpreter.newArray(vm, "[" + APK, all.size());
        for (int i = 0; i < out.length; i++) ((Vm.Obj) (out[i] = vm.allocate(APK))).data = all.get(i);
        yield out;
      }
      case "close()V" -> null;
      default -> Platform.MISSING;
    };
  }

  Object lookup(Vm.Obj self, String method, Object[] a) {
    if (self != null && self.type.equals(APK) && method.equals("getAssetPath()Ljava/lang/String;")) return self.data;
    if (self != null && self.type.equals(ASSETS)) {
      Object answer = manager(self, method, a);
      if (answer != Platform.MISSING) return answer;
    }
    return switch (method) {
      case "getXml(I)" + Layouts.PARSER, "getLayout(I)" + Layouts.PARSER, "getAnimation(I)" + Layouts.PARSER ->
          Layouts.Pull.open(vm, (int) a[0]);
      case "parseBundleExtra(Ljava/lang/String;Landroid/util/AttributeSet;Landroid/os/Bundle;)V" ->
          vm.callStatic("Landroid/content/res/Tags;", "extra", "(Landroid/content/res/Resources;Ljava/lang/String;Landroid/util/AttributeSet;Landroid/os/Bundle;)V", self, a[0], a[1], a[2]);
      case "getIdentifier(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)I" ->
          identifier((String) a[0], (String) a[1], (String) a[2]);
      case "getResourcePackageName(I)Ljava/lang/String;", "getResourceEntryName(I)Ljava/lang/String;",
           "getResourceTypeName(I)Ljava/lang/String;", "getResourceName(I)Ljava/lang/String;" -> name((int) a[0], method);
      case "getAssets()Landroid/content/res/AssetManager;" -> {
        Scope active = scoped ? current.get() : null;
        yield active == null ? assets : active.manager();
      }
      case "list(Ljava/lang/String;)[Ljava/lang/String;" -> asset((String) a[0], true);
      case "open(Ljava/lang/String;)Ljava/io/InputStream;", "open(Ljava/lang/String;I)Ljava/io/InputStream;" ->
          asset((String) a[0], false);
      case "getString(I[Ljava/lang/Object;)Ljava/lang/String;" -> {
        yield format(text((int) a[0]), (Object[]) a[1]);
      }
      case "updateConfiguration(Landroid/content/res/Configuration;Landroid/util/DisplayMetrics;)V" -> {
        if (!(self.data instanceof Scope to)) Configs.of(vm).change((Vm.Obj) a[0]);
        else if (a[0] != null) {
          to.configure(Configs.of(vm).overlay(to.config, (Vm.Obj) a[0]));
          to.enter(); // the caller's frame leaves it
        }
        yield null;
      }
      case "getConfiguration()" + Configs.CONFIG -> self.data instanceof Scope own ? own.config : Configs.of(vm).shared();
      case "getDisplayMetrics()" + Configs.METRICS -> self.data instanceof Scope own && own.units != shared ? Configs.of(vm).metrics(own.units) : Configs.of(vm).metrics();
      case "getString(I)Ljava/lang/String;", "getText(I)Ljava/lang/CharSequence;" ->
          method.startsWith("getText") ? chars((int) a[0]) : text((int) a[0]);
      case "getText(ILjava/lang/CharSequence;)Ljava/lang/CharSequence;" -> {
        Value v = (int) a[0] == 0 ? null : resolve((int) a[0], 0);
        yield v == null ? a[1] : chars((int) a[0]);
      }
      case "getQuantityText(II)Ljava/lang/CharSequence;", "getQuantityString(II)Ljava/lang/String;" -> quantity((int) a[0], (int) a[1]);
      case "getQuantityString(II[Ljava/lang/Object;)Ljava/lang/String;" -> format(quantity((int) a[0], (int) a[1]), (Object[]) a[2]);
      case "getIntArray(I)[I" -> Arrays.stream(array("Int array resource", (int) a[0])).mapToInt(v -> v.type == 1 ? resolve(v.data, 0).data : v.data).toArray();
      case "getFraction(III)F" -> {
        int bits = data((int) a[0], 6, 6);
        float n = Math.scalb((float) (bits >> 8), -switch (bits >> 4 & 3) { case 0 -> 0; case 1 -> 7; case 2 -> 15; default -> 23; });
        yield Float.floatToRawIntBits(n * (int) a[(bits & 15) == 0 ? 1 : 2]);
      }
      case "getFloat(I)F" -> data((int) a[0], 4, 4);
      case "getBoolean(I)Z" -> data((int) a[0], 16, 18) == 0 ? 0 : 1;
      case "getStringArray(I)[Ljava/lang/String;", "getTextArray(I)[Ljava/lang/CharSequence;" ->
          strings(method.startsWith("getS") ? "String array resource" : "Text array resource", (int) a[0]);
      case "getDimension(I)F" -> Float.floatToRawIntBits(pixels(data((int) a[0], 5, 5)));
      case "getDimensionPixelOffset(I)I" -> (int) pixels(data((int) a[0], 5, 5));
      case "getDimensionPixelSize(I)I" -> {
        float n = pixels(data((int) a[0], 5, 5));
        int size = (int) (n + Math.copySign(.5f, n));
        yield size == 0 && n != 0 ? (int) Math.signum(n) : size;
      }
      case "getLocales()[Ljava/lang/String;", "getNonSystemLocales()[Ljava/lang/String;" -> {
        Set<String> all = languages(set());
        if (method.startsWith("getL")) { all.add(""); all.add("en-US"); } // the platform's own
        yield all.toArray(String[]::new);
      }
      case "getInteger(I)I" -> data((int) a[0], 16, 18);
      case "getColor(I)I", "getColor(ILandroid/content/res/Resources$Theme;)I" -> {
        Value v = resolve((int) a[0], 0);
        if (v == null || v.type != 3) yield data((int) a[0], 16, 31);
        // A context reads a list of colours with its own theme, resources only with the one they are given.
        Object theme = a.length == 2 ? a[1] : self != null && vm.isInstance(self, "Landroid/content/Context;")
            ? vm.call(self, "getTheme", "()" + Themes.THEME) : null;
        yield Colors.defaultColor(Colors.load(vm, (int) a[0], (Vm.Obj) theme));
      }
      default -> {
        Object raw = RawResources.call(vm, method, self, a);
        if (raw == Platform.MISSING) throw new UnsupportedOperationException("resource call " + method);
        yield raw;
      }
    };
  }

  boolean handles(String owner, String method, Vm.Obj self, Object[] args) {
    if (self == assets || self != null && self.data instanceof Resources || owner.equals(ASSETS) || owner.equals(APK)) return true;
    if (owner.equals("Landroid/content/res/Resources;")) return true;
    if (self == null || !method.startsWith("get")) return false;
    boolean match = method.startsWith("getAssets(") || method.startsWith("getString(") || method.startsWith("getText(") || method.startsWith("getColor(");
    return match && vm.isInstance(self, "Landroid/content/Context;");
  }
}
