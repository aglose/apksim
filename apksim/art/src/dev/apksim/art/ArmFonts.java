package dev.apksim.art;

import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * /system/fonts and its fonts.xml for native text engines: the engine's own copies of the phone's fonts, which Java
 * text uses too, with its symbols and emoji, and a font of the host for Chinese, Japanese and Korean.
 */
final class ArmFonts {
  private static final String DIR = "/system/fonts/";
  private record Font(String family, int weight, boolean italic, String file, Path host) {} // no host file: the engine's own
  private Map<String, Font> fonts;

  private static Path first(String... names) {
    String windows = System.getenv("SystemRoot");
    String[] folders = System.getProperty("os.name").startsWith("Windows")
        ? new String[]{(windows == null ? "C:\\Windows" : windows) + "\\Fonts"}
        : new String[]{"/System/Library/Fonts/Supplemental", "/System/Library/Fonts", "/Library/Fonts", "/usr/share/fonts/truetype/roboto/unhinted/RobotoTTF",
            "/usr/share/fonts/truetype/dejavu", "/usr/share/fonts/truetype/liberation", "/usr/share/fonts/truetype/noto", "/usr/share/fonts/TTF",
            "/usr/share/fonts/dejavu", "/usr/share/fonts/liberation-sans", "/usr/share/fonts/truetype"};
    for (String name : names) for (String folder : folders) {
      Path path = Path.of(folder, name);
      if (Files.isRegularFile(path)) return path;
    }
    return null;
  }

  private void add(String family, int weight, boolean italic, String file, String... names) {
    Path host = first(names);
    if (host != null) fonts.put(file, new Font(family, weight, italic, file, host));
  }

  private void own(String family, String file) { fonts.put(file, new Font(family, 400, false, file, null)); }

  private synchronized Map<String, Font> fonts() {
    if (fonts == null) populate(true);
    return fonts;
  }

  private void populate(boolean fallback) {
    fonts = new LinkedHashMap<>();
    for (String own : new String[]{"sans-serif 100 Roboto-Thin", "sans-serif 300 Roboto-Light", "sans-serif 400 Roboto-Regular", "sans-serif 500 Roboto-Medium",
        "sans-serif 700 Roboto-Bold", "sans-serif 900 Roboto-Black", "sans-serif 400 Roboto-Italic", "sans-serif 500 Roboto-MediumItalic", "sans-serif 700 Roboto-BoldItalic",
        "sans-serif-condensed 400 RobotoCondensed-Regular", "sans-serif-condensed 700 RobotoCondensed-Bold", "serif 400 NotoSerif-Regular", "serif 700 NotoSerif-Bold",
        "serif 400 NotoSerif-Italic", "monospace 400 DroidSansMono"}) {
      String[] part = own.split(" ");
      fonts.put(part[2] + ".ttf", new Font(part[0], Integer.parseInt(part[1]), part[2].endsWith("Italic"), part[2] + ".ttf", null));
    }
    // Each more a family without a name: the text engine looks for missing characters there, in this order.
    own(".symbols", "NotoSansSymbols-Regular-Subsetted.ttf");
    own(".signs", "NotoSansCJK-Signs.ttf");
    if (fallback) add(".cjk", 400, false, "NotoSansCJK-Regular.ttc", "Arial Unicode.ttf", "msyh.ttc", "NotoSansCJK-Regular.ttc", "DejaVuSans.ttf");
    own(".emoji", Emoji.FILE);
    own(".symbols2", "NotoSansSymbols-Regular-Subsetted2.ttf");
  }

  // Enumerate the bundled Android fonts without probing the host for rendering fallbacks.
  static String[] bundledNames() {
    ArmFonts bundled = new ArmFonts();
    bundled.populate(false);
    return bundled.fonts.keySet().toArray(String[]::new);
  }

  private String xml() {
    StringBuilder out = new StringBuilder("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<familyset version=\"23\">\n");
    String family = null;
    for (Font f : fonts().values()) {
      if (!f.family.equals(family)) {
        if (family != null) out.append("  </family>\n");
        out.append(f.family.startsWith(".") ? "  <family>\n" : "  <family name=\"" + f.family + "\">\n");
        family = f.family;
      }
      out.append("    <font weight=\"").append(f.weight).append("\" style=\"").append(f.italic ? "italic" : "normal").append("\">")
          .append(f.file).append("</font>\n");
    }
    if (family != null) out.append("  </family>\n");
    out.append("  <alias name=\"sans-serif-thin\" to=\"sans-serif\" weight=\"100\" />\n  <alias name=\"sans-serif-light\" to=\"sans-serif\" weight=\"300\" />\n"
        + "  <alias name=\"sans-serif-medium\" to=\"sans-serif\" weight=\"500\" />\n  <alias name=\"sans-serif-black\" to=\"sans-serif\" weight=\"900\" />\n"
        + "  <alias name=\"arial\" to=\"sans-serif\" />\n  <alias name=\"helvetica\" to=\"sans-serif\" />\n  <alias name=\"roboto\" to=\"sans-serif\" />\n"
        + "  <alias name=\"times\" to=\"serif\" />\n");
    return out.append("</familyset>\n").toString();
  }

  ArmFiles.Source open(String path) {
    if (path.equals("/system/etc/fonts.xml")) return bytes(xml().getBytes(StandardCharsets.UTF_8));
    Font font = path.startsWith(DIR) ? fonts().get(path.substring(DIR.length())) : null;
    if (font == null) return null;
    if (font.file.equals(Emoji.FILE)) return pictures();
    if (font.host == null) {
      byte[] bytes;
      try (var in = ArmFonts.class.getResourceAsStream("fonts/" + font.file)) { bytes = in.readAllBytes(); }
      catch (IOException e) { throw new java.io.UncheckedIOException(e); }
      return bytes(bytes);
    }
    return new ArmFiles.Source() {
      public long length() { return font.host.toFile().length(); }
      public int read(long position, byte[] into, int offset, int count) throws IOException {
        try (RandomAccessFile file = new RandomAccessFile(font.host.toFile(), "r")) {
          file.seek(position);
          return file.read(into, offset, count);
        }
      }
    };
  }

  /** Text engines map this file and draw few of its pictures, so it is read where they look. */
  private static ArmFiles.Source pictures() {
    long length = Emoji.get().length;
    return new ArmFiles.Source() {
      public long length() { return length; }
      public int read(long position, byte[] into, int offset, int count) throws IOException {
        if (position >= length) return 0;
        try (var in = Emoji.open(position)) { return in.readNBytes(into, offset, count); }
      }
    };
  }

  private static ArmFiles.Source bytes(byte[] all) {
    return new ArmFiles.Source() {
      public long length() { return all.length; }
      public int read(long position, byte[] into, int offset, int count) {
        int n = (int) Math.max(0, Math.min(count, all.length - position));
        System.arraycopy(all, (int) Math.min(position, all.length), into, offset, n);
        return n;
      }
    };
  }
}
