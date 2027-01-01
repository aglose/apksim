package dev.apksim.art;

import static dev.apksim.art.Gfx.data;
import static dev.apksim.art.Gfx.f;

import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.awt.Font;
import java.awt.font.FontRenderContext;
import java.awt.font.TextAttribute;
import java.awt.geom.AffineTransform;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/** Typeface objects, and the fonts, advances and glyph runs that text layout and drawing share. */
final class Typefaces {
  static final String TYPE = "Landroid/graphics/Typeface;";
  static final String BUILDER = "Landroid/graphics/Typeface$Builder;";
  static final String AXIS = "Landroid/graphics/fonts/FontVariationAxis;";
  static final FontRenderContext CONTEXT = new FontRenderContext(null, true, true);

  /** A family with a weight and slant. The file is null for the families of the system. */
  record Face(String name, int weight, boolean italic, Font file, int fileWeight, Family family) {
    Face(String name, int weight, boolean italic, Font file, int fileWeight) { this(name, weight, italic, file, fileWeight, null); }
    int style() { return (weight >= 600 ? Font.BOLD : 0) | (italic ? Font.ITALIC : 0); }
  }

  /** The other styles a typeface can switch to, and the fonts for characters that it lacks. */
  static final class Family {
    final List<Face> faces;
    final List<List<Face>> rest;
    Family(List<Face> faces, List<List<Face>> rest) { this.faces = faces; this.rest = rest; }
  }

  /** The font of a family closest to a style, asked to show that style. */
  static Face pick(List<Face> faces, List<List<Face>> rest, int weight, boolean italic) {
    Face best = null;
    int least = Integer.MAX_VALUE;
    for (Face face : faces) {
      int off = Math.abs(face.weight - weight) / 100 + (face.italic == italic ? 0 : 2);
      if (off < least) { best = face; least = off; }
    }
    return new Face(best.name, weight, italic, best.file, best.weight, new Family(faces, rest));
  }

  /** The same typeface in another style. */
  static Face styled(Face base, int weight, boolean italic) {
    return base.family == null ? new Face(base.name, weight, italic, base.file, base.fileWeight)
        : pick(base.family.faces, base.family.rest, weight, italic);
  }

  /** The face at some values of its axes, with the same style. The same face when its font has none of these axes. */
  static Face vary(Face old, Object[] axes) {
    OpenType tables = old.file == null ? null : tables(old.file);
    if (tables == null) return old;
    Face origin = tables.origin == null ? old : tables.origin; // values do not add up
    byte[] font = tables(origin.file).variable;
    Map<String, float[]> known = font == null ? Map.of() : VariableFont.axes(font);
    Map<String, Float> values = new java.util.TreeMap<>();
    if (axes != null) for (Object axis : axes) {
      Object[] pair = (Object[]) data(axis);
      if (known.containsKey(pair[0])) values.put((String) pair[0], f(pair[1]));
    }
    if (values.isEmpty()) return axes == null ? origin : old;
    Face made = tables(origin.file).variants.computeIfAbsent(values, v -> {
      try {
        Face face = read(named(VariableFont.at(font, v)), 0);
        if (face == null) throw new IllegalStateException("font at " + v);
        tables(face.file).origin = origin;
        return face;
      } catch (IOException e) { throw new java.io.UncheckedIOException(e); }
    });
    int weight = values.containsKey("wght") ? Math.round(values.get("wght")) : old.weight;
    return new Face(old.name, weight, old.italic || values.getOrDefault("ital", 0f) != 0, made.file, weight);
  }

  private static final Face DEFAULT = new Face("sans-serif", 400, false, null, 400);

  static boolean handles(String owner) { return owner.equals(TYPE) || owner.equals(BUILDER) || owner.equals(AXIS); }

  static Face face(Object typeface) {
    if (!(typeface instanceof Obj o)) return DEFAULT;
    if (o.data instanceof Face face) return face;
    return named(o.data instanceof String s ? s : null, 0);
  }

  // Typeface.create(String, int): a missing family falls back to the default one.
  private static Face named(String family, int style) {
    String name = family == null ? "sans-serif" : family.toLowerCase(Locale.ROOT);
    int weight = 400;
    boolean italic = (style & 2) != 0;
    switch (name) {
      case "default" -> name = "sans-serif";
      case "default_bold" -> { name = "sans-serif"; weight = 700; }
      case "sans_serif", "roboto", "arial", "helvetica", "tahoma", "verdana" -> name = "sans-serif";
      case "sans-serif-thin" -> { name = "sans-serif"; weight = 100; }
      case "sans-serif-light" -> { name = "sans-serif"; weight = 300; }
      case "sans-serif-medium" -> { name = "sans-serif"; weight = 500; }
      case "sans-serif-black" -> { name = "sans-serif"; weight = 900; }
      default -> {}
    }
    if ((style & 1) != 0) weight = Math.min(1000, weight + 300);
    return new Face(name, weight, italic, null, weight);
  }

  static Obj typeface(Vm vm, Face face) {
    Obj result = vm.allocate(TYPE);
    result.data = face;
    return result;
  }

  private static Obj load(Vm vm, InputStream in) throws IOException {
    Face face = read(in.readAllBytes(), 0);
    return face == null ? null : typeface(vm, face); // Builder.build reports an unreadable font as null.
  }

  /** The face in a font file, or null when it is not a font. */
  static Face read(byte[] bytes, int index) {
    String key;
    try { key = index + ":" + new java.math.BigInteger(1, java.security.MessageDigest.getInstance("SHA-256").digest(bytes)).toString(16); }
    catch (java.security.NoSuchAlgorithmException e) { throw new IllegalStateException(e); }
    var kept = READ.get(key);
    Face face = kept == null ? null : kept.get();
    if (face == null && (face = parse(bytes, index)) != null) READ.put(key, new java.lang.ref.WeakReference<>(face));
    return face;
  }

  /** The faces in use by the bytes of their files: apps load one font again and again. */
  private static final Map<String, java.lang.ref.WeakReference<Face>> READ = new ConcurrentHashMap<>();

  private static Face parse(byte[] bytes, int index) {
    try {
      Font[] fonts;
      try { fonts = Font.createFonts(new ByteArrayInputStream(bytes)); }
      catch (java.awt.FontFormatException unnamed) {
        if (table(bytes, "glyf") < 0 && table(bytes, "CFF ") < 0) throw unnamed;
        fonts = Font.createFonts(new ByteArrayInputStream(named(bytes))); // Android does not ask a font for its name
      }
      if (index < 0 || index >= fonts.length) return null;
      int weight = weight(bytes);
      return new Face(fonts[index].getPSName(), weight, italic(bytes), file(fonts[index], bytes, index), weight);
    } catch (java.awt.FontFormatException | IOException e) { return null; }
  }

  static Obj load(Vm vm, byte[] bytes) {
    try { return load(vm, new ByteArrayInputStream(bytes)); }
    catch (IOException e) { return null; }
  }

  /** The font with a new table of names, for a font whose own is missing or has none the host reads. */
  private static byte[] named(byte[] font) throws IOException {
    int count = word(font, 4), more = table(font, "name") < 0 ? 1 : 0;
    int[] ids = {1, 2, 4, 6};
    String[] names = {"App font", "Regular", "App font", "AppFont" + Integer.toHexString(Arrays.hashCode(font))};
    var text = new java.io.ByteArrayOutputStream();
    var table = new java.io.ByteArrayOutputStream();
    var t = new java.io.DataOutputStream(table);
    t.writeShort(0);
    t.writeShort(ids.length);
    t.writeShort(6 + 12 * ids.length);
    for (int i = 0; i < ids.length; i++) {
      byte[] utf = names[i].getBytes(java.nio.charset.StandardCharsets.UTF_16BE);
      for (int field : new int[]{3, 1, 0x409, ids[i], utf.length, text.size()}) t.writeShort(field);
      text.write(utf);
    }
    t.write(text.toByteArray());
    int shift = 16 * more, body = font.length + shift, pad = -body & 3;
    var out = new java.io.ByteArrayOutputStream();
    var o = new java.io.DataOutputStream(out);
    o.write(font, 0, 4);
    o.writeShort(count + more);
    o.write(font, 6, 6);
    boolean added = false;
    for (int i = 0; i <= count; i++) {
      int at = 12 + 16 * i;
      String tag = i == count ? "~" : new String(font, at, 4, java.nio.charset.StandardCharsets.ISO_8859_1);
      if (!added && tag.compareTo("name") >= 0) {
        added = true;
        o.writeBytes("name");
        o.writeInt(0);
        o.writeInt(body + pad);
        o.writeInt(table.size());
      }
      if (i == count) break;
      if (tag.equals("name")) continue;
      o.write(font, at, 8);
      o.writeInt((word(font, at + 8) << 16 | word(font, at + 10)) + shift);
      o.write(font, at + 12, 4);
    }
    o.write(font, 12 + 16 * count, font.length - 12 - 16 * count);
    o.write(new byte[pad]);
    o.write(table.toByteArray());
    return out.toByteArray();
  }

  private static int table(byte[] font, String tag) {
    int start = 0;
    if (font.length > 16 && font[0] == 't' && font[1] == 't' && font[2] == 'c') start = word(font, 12) << 16 | word(font, 14);
    int count = word(font, start + 4);
    for (int i = 0, at = start + 12; i < count && at + 16 <= font.length; i++, at += 16) {
      if (font[at] == tag.charAt(0) && font[at + 1] == tag.charAt(1) && font[at + 2] == tag.charAt(2) && font[at + 3] == tag.charAt(3))
        return word(font, at + 8) << 16 | word(font, at + 10);
    }
    return -1;
  }

  private static int word(byte[] b, int at) { return at + 1 >= b.length || at < 0 ? 0 : (b[at] & 255) << 8 | b[at + 1] & 255; }

  private static int weight(byte[] font) {
    int os2 = table(font, "OS/2");
    int weight = os2 < 0 ? 0 : word(font, os2 + 4);
    return weight < 1 || weight > 1000 ? 400 : weight;
  }

  private static boolean italic(byte[] font) {
    int os2 = table(font, "OS/2");
    return os2 >= 0 && (word(font, os2 + 62) & 1) != 0;
  }

  static Object invoke(Vm vm, String owner, Obj self, String method, Object[] a) {
    if (owner.equals(AXIS)) {
      switch (method) {
        case "<init>(Ljava/lang/String;F)V" -> { self.data = a.clone(); return null; }
        case "getTag()Ljava/lang/String;" -> { return ((Object[]) self.data)[0]; }
        case "getStyleValue()F" -> { return ((Object[]) self.data)[1]; }
        case "toFontVariationSettings([" + AXIS + ")Ljava/lang/String;" -> {
          if (a[0] == null) return "";
          var out = new java.util.StringJoiner(",");
          for (Object axis : (Object[]) a[0]) out.add("'" + ((Object[]) data(axis))[0] + "' " + f(((Object[]) data(axis))[1]));
          return out.toString();
        }
        case "fromFontVariationSettings(Ljava/lang/String;)[" + AXIS -> {
          if (a[0] == null || ((String) a[0]).isBlank()) return null;
          String[] parts = ((String) a[0]).split(",");
          Object[] axes = (Object[]) Interpreter.newArray(vm, "[" + AXIS, parts.length);
          for (int i = 0; i < parts.length; i++) {
            var m = java.util.regex.Pattern.compile("\\s*['\"](.{4})['\"]\\s*(-?[0-9.]+(?:[eE][-+]?[0-9]+)?)\\s*").matcher(parts[i]);
            if (!m.matches()) throw new Vm.Thrown(new IllegalArgumentException("invalid font variation settings: " + a[0]));
            Obj axis = vm.allocate(AXIS);
            axis.data = new Object[]{m.group(1), Float.floatToRawIntBits(Float.parseFloat(m.group(2)))};
            axes[i] = axis;
          }
          return axes;
        }
      }
      throw new UnsupportedOperationException(owner + "." + method);
    }
    if (owner.equals(BUILDER)) {
      try {
        switch (method) {
          case "<init>(Landroid/content/res/AssetManager;Ljava/lang/String;)V" -> {
            Object stream = vm.call(a[0], "open", "(Ljava/lang/String;)Ljava/io/InputStream;", a[1]);
            try (InputStream in = (InputStream) stream) { self.data = new Object[]{load(vm, in), null}; }
          }
          case "<init>(Ljava/io/File;)V" -> {
            try (InputStream in = vm.storage.contents(a[0])) { self.data = new Object[]{load(vm, in), null}; }
          }
          case "setFontVariationSettings([Landroid/graphics/fonts/FontVariationAxis;)" + BUILDER -> {
            ((Object[]) self.data)[1] = a[0];
            return self;
          }
          case "setWeight(I)" + BUILDER, "setItalic(Z)" + BUILDER -> {
            Obj loaded = (Obj) ((Object[]) self.data)[0];
            if (loaded != null) {
              Face old = (Face) loaded.data;
              loaded.data = method.startsWith("setWeight") ? new Face(old.name, (int) a[0], old.italic, old.file, (int) a[0])
                  : new Face(old.name, old.weight, (int) a[0] != 0, old.file, old.fileWeight);
            }
            return self;
          }
          case "build()" + TYPE -> {
            Object[] state = (Object[]) self.data;
            Obj loaded = (Obj) state[0];
            if (loaded == null || !(state[1] instanceof Object[] axes)) return loaded;
            return typeface(vm, vary((Face) loaded.data, axes));
          }
          default -> throw new UnsupportedOperationException(owner + "." + method);
        }
      } catch (IOException e) {
        self.data = new Object[]{null, null};
      }
      return null;
    }
    switch (method) {
      case "create(Ljava/lang/String;I)" + TYPE -> { return typeface(vm, named((String) a[0], (int) a[1])); }
      case "defaultFromStyle(I)" + TYPE -> { return typeface(vm, named(null, (int) a[0])); }
      case "create(" + TYPE + "I)" + TYPE -> {
        Face base = face(a[0]);
        int style = (int) a[1];
        int weight = (style & 1) != 0 ? Math.max(700, base.weight) : base.weight >= 600 ? 400 : base.weight;
        return typeface(vm, styled(base, weight, (style & 2) != 0));
      }
      case "create(" + TYPE + "IZ)" + TYPE -> {
        Face base = face(a[0]);
        return typeface(vm, styled(base, (int) a[1], (int) a[2] != 0));
      }
      case "createFromAsset(Landroid/content/res/AssetManager;Ljava/lang/String;)" + TYPE -> {
        Object stream;
        try { stream = vm.call(a[0], "open", "(Ljava/lang/String;)Ljava/io/InputStream;", a[1]); }
        catch (Vm.Thrown e) {
          if (!(e.value instanceof IOException)) throw e;
          throw new Vm.Thrown(new RuntimeException("Font asset not found " + a[1])); // apps try the next file extension
        }
        try (InputStream in = (InputStream) stream) {
          Obj result = load(vm, in);
          if (result != null) return result;
        } catch (IOException e) { throw new Vm.Thrown(new RuntimeException("Font asset not found " + a[1])); }
        throw new Vm.Thrown(new RuntimeException("Font asset not found " + a[1]));
      }
      case "createFromFile(Ljava/lang/String;)" + TYPE, "createFromFile(Ljava/io/File;)" + TYPE -> {
        String file = a[0] instanceof String s ? s : vm.storage.pathOf(java.util.Objects.requireNonNull(a[0]));
        try (InputStream in = vm.storage.contents(file)) {
          Obj result = load(vm, in);
          if (result != null) return result;
        } catch (IOException e) { throw new Vm.Thrown(new RuntimeException("Font not found " + file)); }
        throw new Vm.Thrown(new RuntimeException("Font not found " + file));
      }
      case "getStyle()I" -> { return face(self).style(); }
      case "getWeight()I" -> { return face(self).weight; }
      case "isBold()Z" -> { return face(self).style() & 1; }
      case "isItalic()Z" -> { return face(self).italic ? 1 : 0; }
    }
    throw new UnsupportedOperationException(owner + "." + method);
  }

  // ---- Fonts for a paint ----

  /** A font read from a file, with its tables. Java2D takes two fonts of one name for the same: here each is its own. */
  private static final class FileFont extends Font {
    private static final long serialVersionUID = 1;
    final transient OpenType tables;
    FileFont(Font font, OpenType tables) { super(font); this.tables = tables; }
    @Override public boolean equals(Object other) { return this == other; }
    @Override public int hashCode() { return System.identityHashCode(this); }
  }

  static Font file(Font font, byte[] bytes, int index) { return new FileFont(font, new OpenType(bytes, index)); }
  /** The tables of a font from a file, or null. */
  static OpenType tables(Font font) { return font instanceof FileFont f ? f.tables : null; }

  /** A font at a size with its tables, which are null for a font of the host. */
  record Strand(Font font, OpenType tables, boolean slanted) {
    Strand(Font font, OpenType tables) { this(font, tables, font.isTransformed()); }
    boolean shows(int cp) { return tables == null ? font.canDisplay(cp) : tables.glyph(cp) != 0; }
  }

  private record FontKey(Face face, float size) {}
  private static final Map<FontKey, Strand> FONTS = new ConcurrentHashMap<>();

  static Font font(Ink ink) { return strand(ink).font; }
  static Strand strand(Ink ink) { return strand(face(ink.typeface), ink.textSize); }

  static Strand strand(Face face, float size) {
    if (FONTS.size() > 512) FONTS.clear();
    return FONTS.computeIfAbsent(new FontKey(face, size), key -> {
      if (face.file != null) {
        Font font = face.file;
        if (face.weight >= 600 && face.fileWeight < 600)
          font = font.deriveFont(Map.of(TextAttribute.WEIGHT, TextAttribute.WEIGHT_BOLD));
        if (face.italic && !font.isItalic()) font = font.deriveFont(AffineTransform.getShearInstance(-.25, 0));
        return new Strand(font.deriveFont(size), tables(face.file));
      }
      return new Strand(SystemFonts.find(face.name, face.weight, face.italic).deriveFont(size), SystemFonts.tables(face.name, face.weight, face.italic));
    });
  }

  /** Ascent (negative), descent, top (negative), bottom and leading in pixels. */
  static float[] metrics(Ink ink) {
    OpenType tables = strand(ink).tables;
    if (tables == null) {
      var line = font(ink).getLineMetrics("Hg", CONTEXT);
      return new float[]{-line.getAscent(), line.getDescent(), -line.getAscent(), line.getDescent(), line.getLeading()};
    }
    float[] m = tables.metrics();
    for (int i = 0; i < m.length; i++) m[i] *= ink.textSize;
    return m;
  }
}
