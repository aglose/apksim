package dev.apksim.art;

import java.awt.Font;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.Shape;
import java.awt.font.FontRenderContext;
import java.awt.font.GlyphJustificationInfo;
import java.awt.font.GlyphMetrics;
import java.awt.font.GlyphVector;
import java.awt.geom.AffineTransform;
import java.awt.geom.Path2D;
import java.awt.geom.Point2D;
import java.awt.geom.Rectangle2D;
import java.awt.image.BufferedImage;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * A phone's color emoji: PNG pictures in a font file (CBDT and CBLC tables), which Java2D cannot draw. Only the tables
 * that find a picture stay in memory. The pictures themselves are most of the file's 9 MB and are read one at a time.
 */
final class Emoji {
  static final String FILE = "NotoColorEmoji.ttf";
  private record Table(String tag, int at, int length) {}

  private static volatile Emoji loaded;

  final long length; // of the file
  private final OpenType tables;
  private final int joiner, pictures; // the glyph of a zero width joiner, and where the table of pictures starts
  private final ByteBuffer index;     // CBLC
  private final int ppem;
  /** Pictures at a size near the one drawn, by glyph and halvings. */
  private final Map<Integer, BufferedImage> kept = new LinkedHashMap<>(64, .75f, true) {
    @Override protected boolean removeEldestEntry(Map.Entry<Integer, BufferedImage> eldest) { return size() > 96; }
  };

  static Emoji get() {
    Emoji one = loaded;
    if (one == null) synchronized (Emoji.class) {
      if ((one = loaded) == null) {
        try { loaded = one = new Emoji(); }
        catch (IOException e) { throw new UncheckedIOException("system font " + FILE, e); }
      }
    }
    return one;
  }

  /** The font file from a position on. The build stores it uncompressed, so that nothing before that is read. */
  static InputStream open(long position) throws IOException {
    InputStream in = Emoji.class.getResourceAsStream("fonts/" + FILE);
    if (in == null) throw new java.io.FileNotFoundException(FILE);
    try { in.skipNBytes(position); }
    catch (IOException | RuntimeException e) { in.close(); throw e; }
    return in;
  }

  private Emoji() throws IOException {
    List<Table> all = new ArrayList<>();
    try (DataInputStream in = new DataInputStream(open(0))) {
      in.readInt();
      int count = in.readUnsignedShort();
      in.skipNBytes(6);
      for (int i = 0; i < count; i++) {
        String tag = new String(in.readNBytes(4), java.nio.charset.StandardCharsets.US_ASCII);
        in.readInt();
        all.add(new Table(tag, in.readInt(), in.readInt()));
      }
    }
    length = all.stream().mapToLong(t -> (long) t.at + t.length).max().orElse(0);
    // The same font without its pictures.
    int start = 0;
    byte[] cblc = null;
    List<Table> some = new ArrayList<>();
    for (Table t : all) {
      if (t.tag.equals("CBDT")) start = t.at;
      else if (t.tag.equals("CBLC")) cblc = read(t.at, t.length);
      else if (List.of("head", "hhea", "maxp", "hmtx", "cmap", "GSUB").contains(t.tag)) some.add(t);
    }
    if (start == 0 || cblc == null) throw new IOException("no color bitmaps");
    int at = 12 + 16 * some.size();
    ByteBuffer small = ByteBuffer.allocate(at + some.stream().mapToInt(t -> t.length).sum());
    small.putInt(0x10000).putShort((short) some.size()).position(12);
    for (Table t : some) {
      small.put(t.tag.getBytes(java.nio.charset.StandardCharsets.US_ASCII)).putInt(0).putInt(at).putInt(t.length);
      System.arraycopy(read(t.at, t.length), 0, small.array(), at, t.length);
      at += t.length;
    }
    tables = new OpenType(small.array(), 0);
    joiner = tables.glyph(0x200d);
    pictures = start;
    index = ByteBuffer.wrap(cblc);
    ppem = index.get(8 + 45) & 255;
  }

  private static byte[] read(long at, int length) throws IOException {
    try (InputStream in = open(at)) {
      byte[] bytes = in.readNBytes(length);
      if (bytes.length != length) throw new java.io.EOFException(FILE);
      return bytes;
    }
  }

  /** Whether the font has a picture for a character by itself. */
  boolean shows(int cp) { return tables.glyph(cp) != 0; }

  /** The pictures for a text: one for a joined family, a flag or a hand with a skin color. */
  Run shape(char[] text, int start, int end, float size, boolean rtl) {
    char[] asked = new char[end - start];
    int[] from = new int[asked.length];
    int count = 0;
    for (int i = start; i < end; i++) if (text[i] != 0xfe0f && text[i] != 0xfe0e) { from[count] = i - start; asked[count++] = text[i]; } // the choice is made
    OpenType.Shaped shaped = tables.shape(asked, 0, count, OpenType.features(null));
    Run run = new Run();
    run.size = size;
    run.glyph = new int[shaped.count];
    run.from = new int[shaped.count];
    for (int j = 0; j < shaped.count; j++) {
      int i = rtl ? shaped.count - 1 - j : j;
      if (shaped.glyph[i] == joiner) continue; // one between pictures that do not join is not seen
      run.glyph[run.count] = shaped.glyph[i];
      run.from[run.count++] = from[shaped.from[i]];
    }
    run.at = new float[2 * run.count + 2];
    for (int i = 0; i < run.count; i++) run.at[2 * i + 2] = run.at[2 * i] + advance(run.glyph[i]) * size;
    return run;
  }

  private float advance(int glyph) { return tables.advance(glyph) / (float) tables.units; }

  // ---- Pictures ----

  /** Where a glyph's data starts within the table of pictures, with its length and format, or null when it has none. */
  private int[] find(int glyph) {
    int list = index.getInt(8), count = index.getInt(16);
    for (int i = 0; i < count; i++) {
      int first = index.getShort(list + 8 * i) & 0xffff, last = index.getShort(list + 8 * i + 2) & 0xffff;
      if (glyph < first || glyph > last) continue;
      int sub = list + index.getInt(list + 8 * i + 4), kind = index.getShort(sub), entry = sub + 8 + 4 * (glyph - first);
      if (kind != 1) throw new IllegalStateException(FILE + " index format " + kind);
      int from = index.getInt(entry), to = index.getInt(entry + 4);
      return to == from ? null : new int[]{index.getInt(sub + 4) + from, to - from, index.getShort(sub + 2)};
    }
    return null;
  }

  /** A picture with its place, all for a size of one. */
  private record Picture(BufferedImage image, float x, float y, float width, float height) {}
  private final Map<Integer, float[]> places = new java.util.HashMap<>();

  /** The picture halved until it is less than twice as large as it will be seen, as a phone's renderer does. */
  private synchronized Picture picture(int glyph, float pixels) {
    int halvings = pixels <= 0 ? 0 : Math.max(0, Math.min(5, (int) Math.round(Math.log(ppem / pixels) / Math.log(2)))), key = glyph << 3 | halvings;
    BufferedImage image = kept.get(key);
    if (image == null) {
      int[] found = find(glyph);
      if (found == null) return null;
      try {
        ByteBuffer data = ByteBuffer.wrap(read((long) pictures + found[0], found[1]));
        if (found[2] != 17) throw new IllegalStateException(FILE + " image format " + found[2]);
        int height = data.get(0) & 255, width = data.get(1) & 255;
        places.put(glyph, new float[]{data.get(2) / (float) ppem, -data.get(3) / (float) ppem, width / (float) ppem, height / (float) ppem});
        image = Images.decode(Arrays.copyOfRange(data.array(), 9, 9 + data.getInt(5))).pixels();
      } catch (IOException e) { throw new UncheckedIOException(e); }
      for (int i = 0; i < halvings; i++) image = half(image);
      kept.put(key, image);
    }
    float[] p = places.get(glyph);
    return new Picture(image, p[0], p[1], p[2], p[3]);
  }

  private static BufferedImage half(BufferedImage image) {
    int w = Math.max(1, image.getWidth() / 2), h = Math.max(1, image.getHeight() / 2);
    BufferedImage half = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB_PRE);
    Graphics2D g = half.createGraphics();
    // Bilinear at exactly half the size: each pixel is the mean of four.
    g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
    g.drawImage(image, 0, 0, w, h, null);
    g.dispose();
    return half;
  }

  /** Pictures in a row, in the place of glyphs with outlines. */
  final class Run extends GlyphVector {
    private float size;
    private int[] glyph, from;
    private int count;
    private float[] at; // x and y of each, and of the end

    /** The index of the char that a picture began at. */
    int from(int i) { return from[i]; }

    Run copy() {
      Run run = new Run();
      run.size = size;
      run.glyph = glyph;
      run.from = from;
      run.count = count;
      run.at = at.clone();
      return run;
    }

    void draw(Graphics2D g) {
      AffineTransform t = g.getTransform();
      float pixels = size * (float) Math.sqrt(Math.abs(t.getDeterminant()));
      g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
      for (int i = 0; i < count; i++) {
        Picture p = picture(glyph[i], pixels);
        if (p == null) continue;
        AffineTransform place = AffineTransform.getTranslateInstance(at[2 * i] + p.x * size, at[2 * i + 1] + p.y * size);
        place.scale(p.width * size / p.image.getWidth(), p.height * size / p.image.getHeight());
        g.drawImage(p.image, place, null);
      }
    }

    @Override public Font getFont() { return Typefaces.strand(Typefaces.face(null), size).font(); }
    @Override public FontRenderContext getFontRenderContext() { return Typefaces.CONTEXT; }
    @Override public void performDefaultLayout() { at[1] = 0; for (int i = 0; i < count; i++) { at[2 * i + 2] = at[2 * i] + advance(glyph[i]) * size; at[2 * i + 3] = 0; } }
    @Override public int getNumGlyphs() { return count; }
    @Override public int getGlyphCode(int i) { return glyph[i]; }
    @Override public int[] getGlyphCodes(int begin, int n, int[] into) {
      if (into == null) into = new int[n];
      System.arraycopy(glyph, begin, into, 0, n);
      return into;
    }
    @Override public Rectangle2D getLogicalBounds() { return new Rectangle2D.Float(at[0], -.928f * size, at[2 * count] - at[0], 1.178f * size); }
    @Override public Rectangle2D getVisualBounds() { return new Rectangle2D.Float(); } // no outline: the canvas asks for the pictures
    @Override public Shape getOutline() { return new Path2D.Float(); }
    @Override public Shape getOutline(float x, float y) { return new Path2D.Float(); }
    @Override public Shape getGlyphOutline(int i) { return new Path2D.Float(); }
    @Override public Point2D getGlyphPosition(int i) { return new Point2D.Float(at[2 * i], at[2 * i + 1]); }
    @Override public void setGlyphPosition(int i, Point2D p) { at[2 * i] = (float) p.getX(); at[2 * i + 1] = (float) p.getY(); }
    @Override public float[] getGlyphPositions(int begin, int n, float[] into) {
      if (into == null) into = new float[2 * n];
      System.arraycopy(at, 2 * begin, into, 0, 2 * n);
      return into;
    }
    @Override public AffineTransform getGlyphTransform(int i) { return null; }
    @Override public void setGlyphTransform(int i, AffineTransform t) { if (t != null && !t.isIdentity()) throw new UnsupportedOperationException("transform of one emoji"); }
    @Override public Shape getGlyphLogicalBounds(int i) { return new Rectangle2D.Float(at[2 * i], -.928f * size, at[2 * i + 2] - at[2 * i], 1.178f * size); }
    @Override public Shape getGlyphVisualBounds(int i) { return getGlyphLogicalBounds(i); }
    @Override public GlyphMetrics getGlyphMetrics(int i) {
      return new GlyphMetrics(advance(glyph[i]) * size, new Rectangle2D.Float(0, -.928f * size, advance(glyph[i]) * size, 1.178f * size), GlyphMetrics.STANDARD);
    }
    @Override public GlyphJustificationInfo getGlyphJustificationInfo(int i) { throw new UnsupportedOperationException("justification of emoji"); }
    @Override public boolean equals(GlyphVector other) {
      return other instanceof Run r && r.size == size && Arrays.equals(glyph, 0, count, r.glyph, 0, r.count) && Arrays.equals(at, r.at);
    }
  }
}
