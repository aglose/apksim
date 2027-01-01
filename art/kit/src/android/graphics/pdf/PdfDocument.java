package android.graphics.pdf;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Rect;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.zip.DeflaterOutputStream;

/** Writes PDF files. Each page is one picture, at twice the resolution of its points: its text cannot be selected in a reader. */
public class PdfDocument {
  private static final int SCALE = 2;

  public static final class PageInfo {
    private int width, height, number;
    private Rect content;
    private PageInfo() {}
    public int getPageWidth() { return width; }
    public int getPageHeight() { return height; }
    public Rect getContentRect() { return content; }
    public int getPageNumber() { return number; }

    public static final class Builder {
      private final PageInfo made = new PageInfo();
      public Builder(int width, int height, int number) {
        if (width <= 0) throw new IllegalArgumentException("page width must be positive");
        if (height <= 0) throw new IllegalArgumentException("page width must be positive");
        if (number < 0) throw new IllegalArgumentException("pageNumber must be non negative");
        made.width = width;
        made.height = height;
        made.number = number;
      }
      public Builder setContentRect(Rect to) {
        if (to != null && (to.left < 0 || to.top < 0 || to.right > made.width || to.bottom > made.height)) throw new IllegalArgumentException("contentRect does not fit the page");
        made.content = to;
        return this;
      }
      public PageInfo create() {
        if (made.content == null) made.content = new Rect(0, 0, made.width, made.height);
        return made;
      }
    }
  }

  /** Draws into the bitmap at once: a bitmap or shader that the app changes later stays on the page as it was. */
  private static final class Sheet extends Canvas {
    Sheet(Bitmap on, PageInfo info) {
      super(on);
      scale(SCALE, SCALE);
      clipRect(info.content);
      translate(info.content.left, info.content.top);
      startHere(this, info.content.width(), info.content.height());
    }
    @Override public void setBitmap(Bitmap bitmap) { throw new UnsupportedOperationException(); }
  }

  /** Makes what the canvas's matrix is now its identity, and gives it a size in those units. */
  private static native void startHere(Canvas canvas, int width, int height);

  public static final class Page {
    private final PageInfo info;
    private final Bitmap picture;
    private Canvas canvas;
    private Page(PageInfo info) {
      this.info = info;
      picture = Bitmap.createBitmap(info.width * SCALE, info.height * SCALE, Bitmap.Config.ARGB_8888);
      picture.eraseColor(Color.WHITE);
      canvas = new Sheet(picture, info);
    }
    public Canvas getCanvas() { return canvas; }
    public PageInfo getInfo() { return info; }
  }

  private final List<PageInfo> pages = new ArrayList<>();
  private final List<byte[]> pictures = new ArrayList<>();
  private Page open;
  private boolean closed;

  public PdfDocument() {}
  private void live() { if (closed) throw new IllegalStateException("document is closed!"); }
  private void settled() { if (open != null) throw new IllegalStateException("Current page not finished!"); }

  public Page startPage(PageInfo info) {
    live();
    if (open != null) throw new IllegalStateException("Previous page not finished!");
    if (info == null) throw new IllegalArgumentException("page cannot be null");
    return open = new Page(info);
  }
  public void finishPage(Page page) {
    live();
    if (page == null) throw new IllegalArgumentException("page cannot be null");
    if (page != open) throw new IllegalStateException("invalid page");
    if (page.canvas == null) throw new IllegalStateException("page already finished");
    int w = page.picture.getWidth(), h = page.picture.getHeight();
    int[] row = new int[w];
    byte[] rgb = new byte[w * 3];
    ByteArrayOutputStream packed = new ByteArrayOutputStream();
    try (DeflaterOutputStream out = new DeflaterOutputStream(packed)) {
      for (int y = 0; y < h; y++) {
        page.picture.getPixels(row, 0, w, 0, y, w, 1);
        for (int x = 0, i = 0; x < w; x++) {
          rgb[i++] = (byte) (row[x] >> 16);
          rgb[i++] = (byte) (row[x] >> 8);
          rgb[i++] = (byte) row[x];
        }
        out.write(rgb);
      }
    } catch (IOException e) { throw new IllegalStateException(e); }
    pages.add(page.info);
    pictures.add(packed.toByteArray());
    page.canvas = null;
    page.picture.recycle();
    open = null;
  }
  public List<PageInfo> getPages() { return new ArrayList<>(pages); }

  public void writeTo(OutputStream to) throws IOException {
    live();
    settled();
    if (to == null) throw new IllegalArgumentException("out cannot be null!");
    File file = new File(to);
    file.write("%PDF-1.4\n%\u00e2\u00e3\u00cf\u00d3\n");
    file.object("<</Type/Catalog/Pages 2 0 R>>");
    StringBuilder kids = new StringBuilder();
    for (int i = 0; i < pages.size(); i++) kids.append(3 + i * 3).append(" 0 R ");
    file.object("<</Type/Pages/Count " + pages.size() + "/Kids[" + kids + "]>>");
    for (int i = 0; i < pages.size(); i++) {
      PageInfo p = pages.get(i);
      int id = 3 + i * 3;
      byte[] picture = pictures.get(i);
      file.object("<</Type/Page/Parent 2 0 R/MediaBox[0 0 " + p.width + " " + p.height + "]/Resources<</XObject<</P " + (id + 2) + " 0 R>>>>/Contents " + (id + 1) + " 0 R>>");
      String draw = "q " + p.width + " 0 0 " + p.height + " 0 0 cm /P Do Q";
      file.object("<</Length " + draw.length() + ">>stream\n" + draw + "\nendstream");
      file.begin();
      file.write("<</Type/XObject/Subtype/Image/Width " + p.width * SCALE + "/Height " + p.height * SCALE
          + "/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/FlateDecode/Length " + picture.length + ">>stream\n");
      file.write(picture);
      file.write("\nendstream\nendobj\n");
    }
    long table = file.at;
    file.write("xref\n0 " + (file.starts.size() + 1) + "\n0000000000 65535 f \n");
    for (long start : file.starts) file.write(String.format(java.util.Locale.ROOT, "%010d 00000 n \n", start));
    file.write("trailer\n<</Size " + (file.starts.size() + 1) + "/Root 1 0 R>>\nstartxref\n" + table + "\n%%EOF\n");
  }

  private static final class File {
    private final OutputStream out;
    private final List<Long> starts = new ArrayList<>();
    private long at;
    File(OutputStream out) { this.out = out; }
    void write(byte[] b) throws IOException { out.write(b); at += b.length; }
    void write(String s) throws IOException { write(s.getBytes(java.nio.charset.StandardCharsets.ISO_8859_1)); }
    void begin() throws IOException { starts.add(at); write(starts.size() + " 0 obj\n"); }
    void object(String body) throws IOException { begin(); write(body + "\nendobj\n"); }
  }

  public void close() {
    settled();
    closed = true;
    pictures.clear();
  }
}
