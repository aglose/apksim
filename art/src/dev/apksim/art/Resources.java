package dev.apksim.art;

import java.io.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.*;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/** Scalar resources. Resolve individual entries in the APK's table without expanding its string pool. */
final class Resources {
  private final Vm vm;
  private Table app, platform;
  private Path apk;
  private ApkIndex files;
  private boolean noTable;
  private final Vm.Obj assets = new Vm.Obj("Landroid/content/res/AssetManager;");
  private volatile Locale locale = Locale.US, system = locale;

  Resources(Vm vm) { this.vm = vm; assets.data = this; }

  void configure(Path apk, String tag) { configure(apk, null, tag); }

  void configure(Path apk, ApkIndex index, String tag) {
    this.apk = apk;
    files = apk == null ? null : index != null ? index : new ApkIndex(apk);
    app = null;
    noTable = false;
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
  Path apk() { return apk; }
  ApkIndex files() { return files; }

  private Table app() {
    if (app != null || apk == null || noTable) return app;
    try {
      if (files != null) {
        ApkIndex.Entry entry = files.entry("resources.arsc");
        if (entry == null) { noTable = true; return null; }
        if (entry.size() < 12 || entry.size() > 256L << 20) throw new IOException("invalid resources.arsc size");
        app = new Table(files.mapEntry(entry, entry.size()), false, this::wanted);
        return app;
      }
      try (ZipFile zip = new ZipFile(apk.toFile())) {
        app = readTable(zip, this::wanted);
        noTable = app == null;
        return app;
      }
    } catch (IOException e) {
      throw new IllegalArgumentException(e.getMessage(), e);
    }
  }

  static Table readTable(ZipFile zip, java.util.function.Supplier<ResConfig> wanted) throws IOException {
    var entry = zip.getEntry("resources.arsc");
    if (entry == null) return null;
    if (entry.getSize() < 12 || entry.getSize() > 256L << 20) throw new IOException("invalid resources.arsc size");
    try (var in = zip.getInputStream(entry)) {
      return new Table(Apk.readEntry(in, (int) entry.getSize(), entry.getSize()).order(ByteOrder.LITTLE_ENDIAN), false, wanted);
    }
  }

  // The platform's own theme data, built into the engine (scripts/art-framework-table.py). Files stay compressed.
  // The build unpacks framework.zip, so each is a file of art.jar that is read when it is asked for.
  private static byte[] platformFile(String name) {
    try (var in = Resources.class.getResourceAsStream("framework/" + name)) {
      return in == null ? null : in.readAllBytes();
    } catch (IOException e) { throw new UncheckedIOException(e); }
  }

  /** The table that defines an ID, set up for the current device, or null. */
  /** The ActivityInfo.CONFIG_ changes that can give a resource another value. */
  int changing(int id) { Table t = table(id); return t == null ? 0 : t.changing(id); }

  private synchronized Table table(int id) {
    Table t;
    if (id >>> 24 == 1) {
      byte[] built = platform == null ? platformFile("resources.arsc") : null;
      if (platform == null && built == null) throw new IllegalStateException("art.jar lacks framework/resources.arsc, run scripts/build-art.sh");
      if (platform == null) platform = new Table(ByteBuffer.wrap(built).order(ByteOrder.LITTLE_ENDIAN), true, this::wanted);
      t = platform;
    } else t = app();
    return t;
  }

  String string(int index) {
    if (index < 0) return SystemText.at(index);
    return index >= Table.PLATFORM ? table(0x01000000).string(index) : app().string(index);
  }

  /** A string with its inline styles, as Android's getText returns it. */
  Object styled(int index) {
    Table t = index >= Table.PLATFORM ? table(0x01000000) : app();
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

  record Entered(ResConfig wanted, Units units) {}
  Entered enter(Scope to) {
    Entered before = new Entered(scope.get(), UNITS.get());
    scope.set(to.wanted());
    if (to.units() != shared) mixed = true;
    UNITS.set(to.units());
    return before;
  }

  void leave(Entered before) {
    if (before.wanted == null) scope.remove(); else scope.set(before.wanted);
    if (before.units == null) UNITS.remove(); else UNITS.set(before.units);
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
    if (key == null) throw missing(id);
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
    Table t = table(0x7f000000);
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

  private final Map<Integer, Map<Integer, Value>> styles = new HashMap<>();
  private Object styleConfiguration;

  /** Changes whenever a different resource variant could be chosen. */
  Object configuration() { return wanted(); }

  /** A style's own and inherited attributes. Views ask for dozens at a time, so keep the merged styles in use. */
  synchronized Map<Integer, Value> style(int id) {
    Object now = configuration();
    if (!now.equals(styleConfiguration)) {
      styles.clear();
      styleConfiguration = now;
    }
    return styles.computeIfAbsent(id, this::merge);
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
    if ((complex & 15) == 3 || (complex & 15) == 5) return number * units().dpi * (1f / ((complex & 15) == 3 ? 72 : 25.4f));
    return number * switch (complex & 15) {
      case 0 -> 1f;
      case 1 -> units().dp;
      case 2 -> units().sp;
      case 4 -> units().dpi;
      default -> throw new IllegalArgumentException("invalid dimension");
    };
  }

  /** The items of an array resource, with references followed. */
  Value[] array(int id) {
    Table t = table(id);
    int entry = t == null ? -1 : t.find(id);
    for (int depth = 0; entry >= 0 && !t.bag(entry) && depth < 16; depth++) {
      Value v = t.raw(entry);
      if (v.type != 1) throw missing(id);
      t = table(v.data);
      entry = t == null ? -1 : t.find(v.data);
    }
    if (entry < 0) throw missing(id);
    Value[] values = new Value[t.count(entry)];
    for (int i = 0; i < values.length; i++) values[i] = t.item(entry, i);
    return values;
  }

  private Value follow(Value v) { return v != null && v.type == 1 ? resolve(v.data, 0) : v; }

  private String[] strings(int id) {
    Value[] values = array(id);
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
    if (entry < 0 || !t.bag(entry)) throw missing(id);
    int wanted = Plurals.key(locale, count);
    Value other = null;
    for (int i = 0, n = t.count(entry); i < n; i++) {
      if (t.key(entry, i) == wanted) return string(follow(t.item(entry, i)).data);
      if (t.key(entry, i) == 0x01000004) other = t.item(entry, i);
    }
    if (other == null) throw missing(id);
    return string(follow(other).data);
  }

  Vm.Thrown missing(int id) {
    Vm.Obj error = vm.allocate("Landroid/content/res/Resources$NotFoundException;");
    error.data = "resource 0x" + Integer.toHexString(id);
    return new Vm.Thrown(error);
  }

  private int data(int id, int first, int last) {
    Value v = resolve(id, 0);
    if (v == null || v.type < first || v.type > last) throw missing(id);
    return v.data;
  }

  String text(int id) {
    Value v = resolve(id, 0);
    String text = v == null ? null : v.type == 3 ? string(v.data) : coerce(v);
    if (text == null) throw missing(id);
    return text;
  }

  private Object chars(int id) {
    Value v = resolve(id, 0);
    return v != null && v.type == 3 ? styled(v.data) : text(id);
  }

  // Copy only a requested small asset. Neither the archive nor a host stream escapes into app code.
  private Object asset(String path, boolean list) {
    return entry("assets/", path, list);
  }

  // SoLoader enumerates the installed APK to find uncompressed ABI entries. The path
  // comes from ApplicationInfo. Never pass a guest-supplied filename to the host.
  /** The installed APK's entries, or null when the path is another file. */
  List<ZipEntry> archive(String path) throws IOException {
    if (apk == null || !vm.framework.context.sourceDir().equals(path)) return null;
    try (ZipFile zip = new ZipFile(apk.toFile())) { return zip.stream().map(ZipEntry::new).toList(); }
  }


  /** A compiled resource file: the platform's own for a platform ID, else the APK's. */
  InputStream file(int id, String path) {
    if (platformValue(id)) {
      byte[] data = platformFile(path);
      return data == null ? null : new ByteArrayInputStream(data);
    }
    return classResource(path);
  }

  private boolean platformValue(int id) {
    Value v = resolve(id, 0);
    return v != null && v.type == 3 && v.data >= Table.PLATFORM;
  }

  InputStream classResource(String path) {
    try { return (InputStream) entry("", path, false); }
    catch (Vm.Thrown e) {
      if (e.value instanceof FileNotFoundException) return null;
      throw e;
    }
  }

  private Object entry(String prefix, String path, boolean list) {
    String name = prefix + path;
    try {
      if (apk == null || path.startsWith("/") || Arrays.asList(path.split("/")).contains(".."))
        throw new FileNotFoundException(path);
      if (list) return files.list(name.endsWith("/") ? name : name + "/");
      byte[] data = files.read(name);
      if (data == null) throw new FileNotFoundException(path);
      return new ByteArrayInputStream(data);
    } catch (IOException error) {
      throw new Vm.Thrown(error);
    }
  }

  /** What a Resources object is for when it is not the app's own configuration. */
  record Scope(Vm.Obj config, ResConfig wanted, Units units) {}

  Vm.Obj scoped(Vm.Obj config) {
    scoped = true;
    Vm.Obj made = vm.allocate("Landroid/content/res/Resources;");
    made.data = new Scope(config, Configs.of(vm).settings(config), Configs.units(config));
    return made;
  }

  /** These resources as a screen of another density would see them. */
  Entered dense(Vm.Obj self, int dpi) {
    Vm.Obj config = vm.allocate(Configs.CONFIG);
    config.fields = new java.util.HashMap<>((self.data instanceof Scope own ? own.config : Configs.of(vm).shared()).fields);
    config.fields.put("densityDpi", dpi);
    return enter((Scope) scoped(config).data);
  }

  /** Resources an app makes for a configuration. With the app's own they stay the app's, and follow it. */
  void make(Vm.Obj self, Vm.Obj metrics, Vm.Obj config) {
    Vm.Obj own = vm.allocate(Configs.CONFIG);
    Configs all = Configs.of(vm);
    own.fields = new java.util.HashMap<>((config == null ? all.shared() : config).fields);
    if (metrics != null) own.fields.put("densityDpi", metrics.fields.get("densityDpi"));
    if (!all.settings(own).equals(all.wanted()) || !Configs.units(own).equals(shared)) self.data = scoped(own).data;
  }

  private String format(String text, Object[] given) {
    Object[] args = given.clone();
    for (int i = 0; i < args.length; i++) if (!(args[i] instanceof Integer)) args[i] = Interpreter.identity(args[i]);
    return String.format(locale, text, args);
  }

  Object lookup(Vm.Obj self, String method, Object[] a) {
    return switch (method) {
      case "getXml(I)" + Layouts.PARSER, "getLayout(I)" + Layouts.PARSER, "getAnimation(I)" + Layouts.PARSER ->
          Layouts.Pull.open(vm, (int) a[0]);
      case "parseBundleExtra(Ljava/lang/String;Landroid/util/AttributeSet;Landroid/os/Bundle;)V" ->
          vm.callStatic("Landroid/content/res/Tags;", "extra", "(Landroid/content/res/Resources;Ljava/lang/String;Landroid/util/AttributeSet;Landroid/os/Bundle;)V", self, a[0], a[1], a[2]);
      case "getIdentifier(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)I" ->
          identifier((String) a[0], (String) a[1], (String) a[2]);
      case "getResourcePackageName(I)Ljava/lang/String;", "getResourceEntryName(I)Ljava/lang/String;",
           "getResourceTypeName(I)Ljava/lang/String;", "getResourceName(I)Ljava/lang/String;" -> name((int) a[0], method);
      case "getAssets()Landroid/content/res/AssetManager;" -> assets;
      case "list(Ljava/lang/String;)[Ljava/lang/String;" -> asset((String) a[0], true);
      case "open(Ljava/lang/String;)Ljava/io/InputStream;", "open(Ljava/lang/String;I)Ljava/io/InputStream;" ->
          asset((String) a[0], false);
      case "getString(I[Ljava/lang/Object;)Ljava/lang/String;" -> {
        yield format(text((int) a[0]), (Object[]) a[1]);
      }
      case "updateConfiguration(Landroid/content/res/Configuration;Landroid/util/DisplayMetrics;)V" -> {
        if (!(self.data instanceof Scope)) Configs.of(vm).change((Vm.Obj) a[0]);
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
      case "getIntArray(I)[I" -> Arrays.stream(array((int) a[0])).mapToInt(v -> v.type == 1 ? resolve(v.data, 0).data : v.data).toArray();
      case "getFraction(III)F" -> {
        int bits = data((int) a[0], 6, 6);
        float n = Math.scalb((float) (bits >> 8), -switch (bits >> 4 & 3) { case 0 -> 0; case 1 -> 7; case 2 -> 15; default -> 23; });
        yield Float.floatToRawIntBits(n * (int) a[(bits & 15) == 0 ? 1 : 2]);
      }
      case "getFloat(I)F" -> data((int) a[0], 4, 4);
      case "getBoolean(I)Z" -> data((int) a[0], 16, 18) == 0 ? 0 : 1;
      case "getStringArray(I)[Ljava/lang/String;", "getTextArray(I)[Ljava/lang/CharSequence;" -> strings((int) a[0]);
      case "getDimension(I)F" -> Float.floatToRawIntBits(pixels(data((int) a[0], 5, 5)));
      case "getDimensionPixelOffset(I)I" -> (int) pixels(data((int) a[0], 5, 5));
      case "getDimensionPixelSize(I)I" -> {
        float n = pixels(data((int) a[0], 5, 5));
        int size = (int) (n + Math.copySign(.5f, n));
        yield size == 0 && n != 0 ? (int) Math.signum(n) : size;
      }
      case "getLocales()[Ljava/lang/String;", "getNonSystemLocales()[Ljava/lang/String;" -> {
        java.util.Set<String> all = new java.util.TreeSet<>();
        if (app() != null) all.addAll(app().languages());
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
    if (self == assets || self != null && self.data instanceof Resources) return true;
    if (owner.equals("Landroid/content/res/Resources;")) return true;
    if (self == null || !method.startsWith("get")) return false;
    boolean match = method.startsWith("getAssets(") || method.startsWith("getString(") || method.startsWith("getText(") || method.startsWith("getColor(");
    return match && vm.isInstance(self, "Landroid/content/Context;");
  }
}
