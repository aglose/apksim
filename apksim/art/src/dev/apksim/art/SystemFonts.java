package dev.apksim.art;

import java.awt.Font;
import java.awt.font.TextAttribute;
import java.awt.geom.AffineTransform;
import java.io.IOException;
import java.io.InputStream;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The families a phone has, from the engine's own files: text then breaks at the same words on every host. Characters
 * that these files lack come from a phone's symbols and Emoji, and then from the host's fonts.
 */
final class SystemFonts {
  /** The host's own sans-serif, which has fallbacks for the scripts and symbols it can show. */
  static final String HOST = "\0host";
  /**
   * The families without a name where a phone looks for arrows, shapes and signs: before its emoji, and after. The
   * signs are those of its Chinese font, which comes before the emoji too: scripts/cjk-signs-font.py.
   */
  static final String SYMBOLS = "\0symbols", SIGNS = "\0signs", MORE_SYMBOLS = "\0symbols2";
  private static final Map<String, Font> FILES = new ConcurrentHashMap<>();

  private SystemFonts() {}

  /** The font of a system family at one pixel. */
  static Font find(String family, int weight, boolean italic) {
    if (family.equals(HOST)) return new Font(Font.SANS_SERIF, (weight >= 600 ? Font.BOLD : 0) | (italic ? Font.ITALIC : 0), 1);
    String name = name(family, weight, italic);
    return style(file(name), weight >= 600 && (name.equals("DroidSansMono") || name.startsWith("NotoSansSymbols") || name.equals("NotoSansCJK-Signs")), italic && !name.contains("Italic"));
  }

  /** The tables of a system family's file, or null for the host's font. */
  static OpenType tables(String family, int weight, boolean italic) {
    return family.equals(HOST) ? null : Typefaces.tables(file(name(family, weight, italic)));
  }

  private static String name(String family, int weight, boolean italic) {
    if (family.equals(SYMBOLS)) return "NotoSansSymbols-Regular-Subsetted";
    if (family.equals(SIGNS)) return "NotoSansCJK-Signs";
    if (family.equals(MORE_SYMBOLS)) return "NotoSansSymbols-Regular-Subsetted2";
    if (family.contains("mono") || family.contains("courier")) return "DroidSansMono";
    if (family.startsWith("serif") || family.equals("times") || family.equals("times new roman") || family.equals("georgia"))
      return "NotoSerif-" + (weight >= 600 ? "Bold" : italic ? "Italic" : "Regular");
    if (family.startsWith("sans-serif-condensed")) return "RobotoCondensed-" + (weight >= 600 ? "Bold" : "Regular");
    // The nearest weight that a phone has. Black, Light and Thin have no italic file here, so they are slanted.
    if (italic && weight >= 350 && weight < 800) return "Roboto-" + (weight < 450 ? "Italic" : weight <= 600 ? "MediumItalic" : "BoldItalic");
    return "Roboto-" + (weight <= 200 ? "Thin" : weight < 350 ? "Light" : weight < 450 ? "Regular" : weight <= 600 ? "Medium" : weight < 800 ? "Bold" : "Black");
  }

  private static Font style(Font font, boolean bold, boolean italic) {
    if (bold) font = font.deriveFont(Map.of(TextAttribute.WEIGHT, TextAttribute.WEIGHT_BOLD));
    return italic ? font.deriveFont(AffineTransform.getShearInstance(-.25, 0)) : font;
  }

  private static Font file(String name) {
    return FILES.computeIfAbsent(name, key -> {
      try (InputStream in = SystemFonts.class.getResourceAsStream("fonts/" + key + ".ttf")) {
        byte[] bytes = in.readAllBytes();
        return Typefaces.file(Font.createFonts(new java.io.ByteArrayInputStream(bytes))[0], bytes, 0);
      } catch (IOException | java.awt.FontFormatException e) { throw new IllegalStateException("system font " + key, e); }
    });
  }
}
