package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

/** Fonts built from files, grouped into a family, and the typeface that falls back from one to the next. */
public final class FontsTest {
  private static final String FONT = Fonts.FONT, FONTS = "Landroid/graphics/fonts/Font$Builder;";

  private static void expect(Object expected, Object actual) {
    if (!expected.equals(actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static Obj font(Vm vm, byte[] bytes, int weight) {
    Obj builder = vm.construct(FONTS, "(Ljava/nio/ByteBuffer;)V", ByteBuffer.wrap(bytes));
    vm.call(builder, "setWeight", "(I)" + FONTS, weight);
    return (Obj) vm.call(builder, "build", "()" + FONT);
  }

  private static Obj family(Vm vm, Obj... fonts) {
    String builder = "Landroid/graphics/fonts/FontFamily$Builder;";
    Obj made = vm.construct(builder, "(" + FONT + ")V", fonts[0]);
    for (int i = 1; i < fonts.length; i++) vm.call(made, "addFont", "(" + FONT + ")" + builder, fonts[i]);
    return (Obj) vm.call(made, "build", "()" + Fonts.FAMILY);
  }

  public static void main(String[] args) throws Exception {
    Path fonts = Path.of("testapks/composeapp/app/src/androidTest/res/font");
    byte[] regular = Files.readAllBytes(fonts.resolve("upg_blocks_regular.ttf")), bold = Files.readAllBytes(fonts.resolve("upg_blocks_bold.ttf"));
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    Obj family = family(vm, font(vm, regular, 400), font(vm, bold, 700));
    expect(2, vm.call(family, "getSize", "()I"));
    Obj style = (Obj) vm.call(vm.call(family, "getFont", "(I)" + FONT, 1), "getStyle", "()" + Fonts.STYLE);
    expect(700, vm.call(style, "getWeight", "()I"));

    Obj builder = vm.construct(Fonts.FALLBACK, "(" + Fonts.FAMILY + ")V", family);
    vm.call(builder, "setStyle", "(" + Fonts.STYLE + ")" + Fonts.FALLBACK, style);
    Obj heavy = (Obj) vm.call(builder, "build", "()" + Typefaces.TYPE);
    expect(700, Typefaces.face(heavy).fileWeight());
    // Another style of the typeface comes from the family's own file for it, not from slanting or thickening this one.
    String create = "(" + Typefaces.TYPE + "IZ)" + Typefaces.TYPE;
    expect(400, Typefaces.face(vm.callStatic(Typefaces.TYPE, "create", create, heavy, 300, 0)).fileWeight());
    expect(300, Typefaces.face(vm.callStatic(Typefaces.TYPE, "create", create, heavy, 300, 0)).weight());

    Obj axes = vm.construct(FONTS, "(Ljava/nio/ByteBuffer;)V", ByteBuffer.wrap(regular));
    vm.call(axes, "setFontVariationSettings", "(Ljava/lang/String;)" + FONTS, "'wght' 650, 'opsz' 14.5");
    Object axis = vm.call(vm.call(axes, "build", "()" + FONT), "getAxes", "()[" + Typefaces.AXIS);
    expect("'wght' 650.0,'opsz' 14.5", vm.callStatic(Typefaces.AXIS, "toFontVariationSettings", "([" + Typefaces.AXIS + ")Ljava/lang/String;", axis));
    try {
      font(vm, new byte[100], 400);
      throw new AssertionError("a file that is no font was accepted");
    } catch (Vm.Thrown expected) { }
    // The phone's families are the engine's own files, so a text has one width on every host.
    for (String[] want : new String[][]{{"sans-serif", "400", "Roboto"}, {"sans-serif", "500", "Roboto Medium"}, {"monospace", "400", "Droid Sans Mono"},
        {"serif", "700", "Noto Serif"}, {"sans-serif-condensed", "400", "Roboto Condensed"}}) {
      String found = SystemFonts.find(want[0], Integer.parseInt(want[1]), false).getFamily(java.util.Locale.ROOT);
      if (!found.startsWith(want[2])) throw new AssertionError(want[0] + " " + want[1] + " is " + found);
    }
    Obj paint = vm.construct("Landroid/graphics/Paint;");
    vm.call(paint, "setTextSize", "(F)V", Float.floatToRawIntBits(100));
    float width = Float.intBitsToFloat((int) vm.call(paint, "measureText", "(Ljava/lang/String;)F", "Hello"));
    if (width != 229) throw new AssertionError("Hello is " + width);
    glyphs(vm);
    axes(vm, regular);
    files(vm, regular);
    // Native text engines read the same files by the phone's names.
    ArmFonts files = new ArmFonts();
    ArmFiles.Source list = files.open("/system/etc/fonts.xml"), file = files.open("/system/fonts/Roboto-Regular.ttf");
    byte[] text = new byte[(int) list.length()], data = new byte[(int) file.length() + 9];
    expect(text.length, list.read(0, text, 0, text.length));
    if (!new String(text, "UTF-8").contains("<font weight=\"400\" style=\"normal\">Roboto-Regular.ttf</font>")) throw new AssertionError(new String(text, "UTF-8"));
    expect((int) file.length() - 5, file.read(5, data, 5, data.length - 5));
    expect(0, file.read(file.length() + 3, data, 0, 4));
    expect("Roboto-Regular", Typefaces.read(read(file), 0).name());
    colors();
    System.out.println("font checks passed");
  }

  /** Symbols and emoji are a phone's own on every host, and using them does not load the host's fonts. */
  private static void colors() throws Exception {
    GuestCanvas.Ink ink = new GuestCanvas.Ink();
    ink.textSize = 109;
    for (String text : new String[]{"\u25b8", "\u25be", "\u2190", "\u279c", "\u270e", "\u2713", "\u232b", "\u25b6", "\u2764\ufe0e"}) {
      String family = Shaping.glyphs(text, 0, text.length(), ink).get(0).vector().getFont().getFamily(java.util.Locale.ROOT);
      if (!family.startsWith("Noto Sans Symbols")) throw new AssertionError(String.format("U+%04X is from %s", text.codePointAt(0), family));
    }
    String joined = "\ud83d\udc68\u200d\ud83d\udc69\u200d\ud83d\udc67";
    for (String text : new String[]{"\u2665\ufe0f", "\u2764", "\u2764\ufe0f", "\u25b6\ufe0f", "\u231a", "\ud83d\udd0d", "\ud83d\udc4d\ud83c\udffd", "\ud83c\uddeb\ud83c\uddf7", "1\ufe0f\u20e3", joined}) {
      var run = Shaping.glyphs(text, 0, text.length(), ink);
      if (run.size() != 1 || !(run.get(0).vector() instanceof Emoji.Run pictures) || pictures.getNumGlyphs() != 1) throw new AssertionError(text.codePoints().mapToObj(Integer::toHexString).toList() + " is not one picture");
      if (Math.abs(Shaping.width(text, 0, text.length(), ink) - 109 * 2550 / 2048f) > .01) throw new AssertionError(text + " is " + Shaping.width(text, 0, text.length(), ink));
    }
    // A phone has these in its Chinese font: as wide as an ideograph, and drawn to fill it.
    for (String text : new String[]{"\u2665", "\u2660", "\u2663", "\u2666", "\u2600", "\u2601", "\u260e", "\u261d", "\u23c0"}) {
      var sign = Shaping.glyphs(text, 0, 1, ink).get(0).vector();
      if (!sign.getFont().getFamily(java.util.Locale.ROOT).equals("Noto Sans CJK Signs")) throw new AssertionError(String.format("U+%04X is from %s", text.codePointAt(0), sign.getFont()));
      if (Shaping.width(text, 0, 1, ink) != 109) throw new AssertionError(String.format("U+%04X is %s wide", text.codePointAt(0), Shaping.width(text, 0, 1, ink)));
    }
    var heart = Shaping.glyphs("\u2665", 0, 1, ink).get(0).vector().getVisualBounds();
    if (Math.abs(heart.getWidth() - .842 * 109) > 1 || Math.abs(heart.getHeight() - .835 * 109) > 1 || heart.getMaxY() < 2) throw new AssertionError("a heart is " + heart);
    // A heart's middle is red, also in a small size, and only its corners are empty.
    for (int size : new int[]{109, 28, 200}) {
      var image = GuestCanvas.buffer(2 * size, 2 * size);
      ink.textSize = size;
      new GuestCanvas(GuestCanvas.graphics(image), 2 * size, 2 * size, null).glyphs(Shaping.glyphs("\u2764", 0, 1, ink).get(0).vector(), java.awt.geom.AffineTransform.getTranslateInstance(0, size), ink);
      int middle = image.getRGB(size * 62 / 100, size * 65 / 100), corner = image.getRGB(size * 15 / 100, size * 115 / 100);
      if (middle >>> 24 != 255 || (middle >> 16 & 255) < 180 || (middle & 255) > 90 || corner >>> 24 != 0) throw new AssertionError(size + ": " + Integer.toHexString(middle) + " " + Integer.toHexString(corner));
    }
    // From right to left, the first of two is on the right.
    ink.textSize = 40;
    String two = "\ud83d\ude00\ud83c\udf89";
    var left = Shaping.glyphs(two, 0, 4, ink, false, 0).get(0).vector();
    var right = Shaping.glyphs(two, 0, 4, ink, true, 0).get(0).vector();
    if (left.getGlyphCode(0) != right.getGlyphCode(1) || left.getGlyphCode(1) != right.getGlyphCode(0)) throw new AssertionError("emoji from right to left");
    // Spaced pictures keep their places in the text that has no spacing.
    ink.letterSpacing = .5f;
    if (Shaping.glyphs(two, 0, 4, ink).get(0).vector().getGlyphPosition(1).getX() <= left.getGlyphPosition(1).getX() || left.getGlyphPosition(1).getX() > 50) throw new AssertionError("spaced emoji");
    byte[] all;
    try (var in = Emoji.open(0)) { all = in.readAllBytes(); }
    ArmFiles.Source file = new ArmFonts().open("/system/fonts/NotoColorEmoji.ttf");
    expect((long) all.length, file.length());
    byte[] part = new byte[50];
    expect(40, file.read(all.length - 40, part, 5, 45));
    if (!java.util.Arrays.equals(java.util.Arrays.copyOfRange(all, all.length - 40, all.length), java.util.Arrays.copyOfRange(part, 5, 45))) throw new AssertionError("the end of the emoji font");
    expect(0, file.read(all.length, part, 0, 9));
  }

  /** Every script shows real glyphs with some font of the host, and joined emoji are one picture. */
  private static void glyphs(Vm vm) {
    GuestCanvas.Ink ink = new GuestCanvas.Ink();
    ink.textSize = 40;
    for (String text : new String[]{"\u0416\u03a9\u0142", "\u05e9\u05dc\u05d5\u05dd", "\u0645\u0631\u062d\u0628\u0627", "\u0928\u092e\u0938\u094d\u0924\u0947", "\u0e2a\u0e27\u0e31\u0e2a\u0e14\u0e35", "\u65e5\u672c\u8a9e",
        "\u3042\u30a2", "\ud55c\uad6d", "\u2713\u2192\u2605\u25cf\u2022\u2026\u20ac\u2122", "\ud83d\ude00\ud83c\udf89", "\u2764\ufe0f", "e\u0301"}) {
      int count = 0;
      for (var run : Shaping.glyphs(text, 0, text.length(), ink)) for (int i = 0; i < run.vector().getNumGlyphs(); i++, count++)
        if ((run.vector().getGlyphCode(i) & 0xffffff) == run.vector().getFont().getMissingGlyphCode()) throw new AssertionError(text + " has a box at " + i);
      if (count == 0 || Shaping.width(text, 0, text.length(), ink) < 10) throw new AssertionError(text + " shows nothing");
    }
    // Hidden characters draw nothing, and letters that no font has draw the box of the font.
    if (Shaping.width("\u200b\u2060\ufe0f\u00ad", 0, 4, ink) != 0) throw new AssertionError("hidden characters are wide");
    Object paint = vm.construct("Landroid/graphics/Paint;");
    for (Object[] want : new Object[][]{{"A", 1}, {"\ue123", 0}, {"\udb80\udc00", 0}, {"\ud83d\ude00", 1}, {"\u65e5", 1}, {"AB", 0}, {"\udbff\udffd", 0}})
      if (!want[1].equals(vm.call(paint, "hasGlyph", "(Ljava/lang/String;)Z", want[0]))) throw new AssertionError("hasGlyph " + ((String) want[0]).codePoints().mapToObj(cp -> String.format("U+%04X", cp)).toList());
    // A mixed text is seen in its own order: the first word on the left, the letters of the second from right to left.
    var runs = Shaping.runs("ab \u05d0\u05d1 12", 0, 8);
    if (runs.size() != 3 || runs.get(0).rtl() || runs.get(1).start() != 6 || !runs.get(2).rtl()) throw new AssertionError(runs.toString());
    String family = "\ud83d\udc68\u200d\ud83d\udc69\u200d\ud83d\udc67";
    if (Shaping.cluster(family, 0, family.length()) != family.length() || Shaping.cluster("\ud83c\uddeb\ud83c\uddf7\ud83c\uddeb", 0, 6) != 4) throw new AssertionError("clusters");
    String features = "smcp";
    ink.features = features;
    float small = Shaping.width("small", 0, 5, ink);
    ink.features = null;
    if (small == Shaping.width("small", 0, 5, ink)) throw new AssertionError("small capitals are as wide as small letters");
  }

  /** A font the app downloaded or unpacked is in its own files, which are not files of this computer. */
  private static void files(Vm vm, byte[] regular) throws Exception {
    String path = vm.storage.tempDir() + "/own.ttf", type = Typefaces.TYPE, builder = type.replace(";", "$Builder;");
    try (var out = vm.storage.create(path)) { out.write(regular); }
    Obj file = vm.storage.file(path), missing = vm.storage.file(path + "x");
    Object[] made = {vm.callStatic(type, "createFromFile", "(Ljava/lang/String;)" + type, path), vm.callStatic(type, "createFromFile", "(Ljava/io/File;)" + type, file),
        vm.call(vm.construct(builder, "(Ljava/io/File;)V", file), "build", "()" + type)};
    for (Object face : made) expect(regular.length, Typefaces.tables(Typefaces.face(face).file()) == null ? 0 : regular.length);
    Obj font = (Obj) vm.call(vm.construct("Landroid/graphics/fonts/Font$Builder;", "(Ljava/io/File;)V", file), "build", "()Landroid/graphics/fonts/Font;");
    if (vm.call(font, "getFile", "()Ljava/io/File;") != file) throw new AssertionError("a font's file");
    try { vm.callStatic(type, "createFromFile", "(Ljava/io/File;)" + type, missing); throw new AssertionError("a missing font was read"); }
    catch (Vm.Thrown e) { if (!(e.value instanceof RuntimeException)) throw e; }
  }

  private static byte[] read(ArmFiles.Source file) throws Exception {
    byte[] all = new byte[(int) file.length()];
    expect(all.length, file.read(0, all, 0, all.length));
    return all;
  }

  /** A font with a weight axis is shown at the weight asked for: here one that doubles the width of its only letter. */
  private static void axes(Vm vm, byte[] regular) throws Exception {
    byte[] file = variable(regular);
    Obj paint = vm.construct("Landroid/graphics/Paint;"), font = font(vm, file, 400);
    Obj plain = (Obj) vm.call(vm.construct(Typefaces.TYPE.replace(";", "$CustomFallbackBuilder;"), "(" + Fonts.FAMILY + ")V", family(vm, font)), "build", "()" + Typefaces.TYPE);
    vm.call(paint, "setTypeface", "(" + Typefaces.TYPE + ")" + Typefaces.TYPE, plain);
    vm.call(paint, "setTextSize", "(F)V", Float.floatToRawIntBits(100));
    String letter = null;
    for (char c = 'A'; letter == null; c++) if (vm.call(paint, "hasGlyph", "(Ljava/lang/String;)Z", "" + c).equals(1) && Typefaces.tables(Typefaces.face(plain).file()).glyph(c) == 1) letter = "" + c;
    int[][] want = {{400, 50}, {900, 100}, {650, 75}, {2000, 100}, {100, 50}};
    for (int[] each : want) {
      expect(1, vm.call(paint, "setFontVariationSettings", "(Ljava/lang/String;)Z", "'wght' " + each[0]));
      expect((float) each[1], Float.intBitsToFloat((int) vm.call(paint, "measureText", "(Ljava/lang/String;)F", letter)));
      Obj path = vm.construct("Landroid/graphics/Path;"), box = vm.construct("Landroid/graphics/RectF;");
      vm.call(paint, "getTextPath", "(Ljava/lang/String;IIFFLandroid/graphics/Path;)V", letter, 0, 1, 0, 0, path);
      vm.call(path, "computeBounds", "(Landroid/graphics/RectF;Z)V", box, 1);
      expect((float) each[1], Float.intBitsToFloat((int) vm.call(box, "width", "()F")));
    }
    if (Typefaces.read(file, 0) != Typefaces.read(file.clone(), 0)) throw new AssertionError("one file was read twice");
    // An axis the font lacks changes nothing, and no settings bring the font's own shapes back.
    expect(0, vm.call(paint, "setFontVariationSettings", "(Ljava/lang/String;)Z", "'slnt' 5"));
    expect("'wght' 100", vm.call(paint, "getFontVariationSettings", "()Ljava/lang/String;"));
    vm.call(paint, "setFontVariationSettings", "(Ljava/lang/String;)Z", "'wght' 900");
    expect(1, vm.call(paint, "setFontVariationSettings", "(Ljava/lang/String;)Z", (Object) null));
    expect(50f, Float.intBitsToFloat((int) vm.call(paint, "measureText", "(Ljava/lang/String;)F", letter)));
  }

  /** The font with two more tables: a weight from 400 to 900, which moves the right side of letter 1 and its width. */
  private static byte[] variable(byte[] font) throws Exception {
    java.util.TreeMap<String, byte[]> tables = new java.util.TreeMap<>();
    ByteBuffer in = ByteBuffer.wrap(font);
    for (int i = 0, at = 12; i < in.getShort(4); i++, at += 16)
      tables.put(new String(font, at, 4, "ISO-8859-1"), java.util.Arrays.copyOfRange(font, in.getInt(at + 8), in.getInt(at + 8) + in.getInt(at + 12)));
    tables.put("fvar", ByteBuffer.allocate(36).putInt(0x10000).putShort((short) 16).putShort((short) 2).putShort((short) 1).putShort((short) 20).putInt(8)
      .put("wght".getBytes("ISO-8859-1")).putInt(400 << 16).putInt(400 << 16).putInt(900 << 16).putInt(0).array());
    ByteBuffer change = ByteBuffer.allocate(28 + 28);
    change.putInt(0x10000).putShort((short) 1).putShort((short) 0).putInt(28).putShort((short) 3).putShort((short) 0).putInt(28);
    change.putShort((short) 0).putShort((short) 0).putShort((short) 14).putShort((short) 14);
    change.putShort((short) 1).putShort((short) 10).putShort((short) 16).putShort((short) 0xa000).putShort((short) 0x4000);
    change.put(new byte[]{5, 4, 0, 1, 1, 1, 2, (byte) 0x81, 0x42, 1, (byte) 0xf4, 1, (byte) 0xf4, 1, (byte) 0xf4, (byte) 0x84});
    tables.put("gvar", change.array());
    ByteBuffer out = ByteBuffer.allocate(4096).put(font, 0, 4).putShort((short) tables.size()).putShort((short) 0).putInt(0);
    int at = 12 + 16 * tables.size();
    for (var table : tables.entrySet()) {
      out.put(table.getKey().getBytes("ISO-8859-1")).putInt(0).putInt(at).putInt(table.getValue().length);
      ByteBuffer.wrap(out.array()).position(at).put(table.getValue());
      at += table.getValue().length + 3 & ~3;
    }
    return java.util.Arrays.copyOf(out.array(), at);
  }
}
