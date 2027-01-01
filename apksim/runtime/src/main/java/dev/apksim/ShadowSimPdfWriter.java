package dev.apksim;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Picture;
import android.graphics.Rect;
import android.graphics.pdf.PdfDocument;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import java.util.zip.DeflaterOutputStream;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * PdfDocument's natives: a page is recorded as a Picture, as a device's is, and written as one image at {@link #SCALE}
 * pixels to a point, because Robolectric's Skia has no PDF backend (docs/internals/rendering.md "Writing a PDF"). The
 * file has the form of the one ART's PdfDocument writes (art/kit). Uncovered, startPage threw "document is closed!"
 * (issue 1708).
 */
@Implements(value = PdfDocument.class)
public class ShadowSimPdfWriter {
  private static final int SCALE = 2;
  private static final int BAND = 512;  // rows drawn at a time: a page can be far taller than a sheet of paper

  private record Page(Picture picture, int width, int height, Rect content) {}

  private static final Map<Long, List<Page>> documents = new ConcurrentHashMap<>();
  private static final AtomicLong last = new AtomicLong();

  @Implementation
  protected long nativeCreateDocument() {
    long document = last.incrementAndGet();
    documents.put(document, new ArrayList<>());
    return document;
  }

  @Implementation
  protected void nativeClose(long document) {
    documents.remove(document);
  }

  /** The canvas is the framework's PdfCanvas's to free, so it is made below Picture.beginRecording, which would free it too. */
  @Implementation
  protected static long nativeStartPage(long document, int width, int height, int left, int top, int right, int bottom) {
    Page page = new Page(new Picture(), width, height, new Rect(left, top, right, bottom));
    documents.get(document).add(page);
    return ReflectionHelpers.callStaticMethod(Picture.class, "nativeBeginRecording", ClassParameter.from(long.class, handle(page.picture)),
        ClassParameter.from(int.class, right - left), ClassParameter.from(int.class, bottom - top));
  }

  @Implementation
  protected void nativeFinishPage(long document) {
    List<Page> pages = documents.get(document);
    ReflectionHelpers.callStaticMethod(Picture.class, "nativeEndRecording",
        ClassParameter.from(long.class, handle(pages.get(pages.size() - 1).picture)));
  }

  /**
   * finish() leaves the canvas with native canvas 0, and a draw on one the app has kept would end the process with a
   * SIGSEGV, as on a device. It goes to a canvas without a bitmap instead, and is ignored as in ART.
   */
  @Implements(value = PdfDocument.Page.class)
  public static class ShadowSimPage {
    private static final Canvas NOWHERE = new Canvas();

    @RealObject private PdfDocument.Page page;

    @Implementation
    protected void finish() {
      Canvas canvas = page.getCanvas();
      Shadow.directlyOn(page, PdfDocument.Page.class, "finish");
      ReflectionHelpers.setField(canvas, "mNativeCanvasWrapper", NOWHERE.getNativeCanvasWrapper());
    }
  }

  private static long handle(Picture picture) {
    return ReflectionHelpers.getField(picture, "mNativePicture");
  }

  /** The stream's IOException reaches the app, as writeTo declares. */
  @Implementation
  protected void nativeWriteTo(long document, OutputStream to, byte[] chunk) throws IOException {
    List<Page> pages = documents.get(document);
    File file = new File(to);
    file.write("%PDF-1.4\n%\u00e2\u00e3\u00cf\u00d3\n");
    file.object("<</Type/Catalog/Pages 2 0 R>>");
    StringBuilder kids = new StringBuilder();
    for (int i = 0; i < pages.size(); i++) kids.append(3 + i * 3).append(" 0 R ");
    file.object("<</Type/Pages/Count " + pages.size() + "/Kids[" + kids + "]>>");
    for (int i = 0; i < pages.size(); i++) {
      Page p = pages.get(i);
      int id = 3 + i * 3;
      byte[] image = image(p);
      file.object("<</Type/Page/Parent 2 0 R/MediaBox[0 0 " + p.width + " " + p.height + "]/Resources<</XObject<</P "
          + (id + 2) + " 0 R>>>>/Contents " + (id + 1) + " 0 R>>");
      String draw = "q " + p.width + " 0 0 " + p.height + " 0 0 cm /P Do Q";
      file.object("<</Length " + draw.length() + ">>stream\n" + draw + "\nendstream");
      file.begin();
      file.write("<</Type/XObject/Subtype/Image/Width " + p.width * SCALE + "/Height " + p.height * SCALE
          + "/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/FlateDecode/Length " + image.length + ">>stream\n");
      file.write(image);
      file.write("\nendstream\nendobj\n");
    }
    long table = file.at;
    file.write("xref\n0 " + (file.starts.size() + 1) + "\n0000000000 65535 f \n");
    for (long start : file.starts) file.write(String.format(Locale.ROOT, "%010d 00000 n \n", start));
    file.write("trailer\n<</Size " + (file.starts.size() + 1) + "/Root 1 0 R>>\nstartxref\n" + table + "\n%%EOF\n");
  }

  /** The page on white paper: its rows of R, G, B, deflated. */
  private static byte[] image(Page page) throws IOException {
    int width = page.width * SCALE, height = page.height * SCALE;
    Bitmap band = Bitmap.createBitmap(width, Math.min(BAND, height), Bitmap.Config.ARGB_8888);
    int[] argb = new int[width];
    byte[] rgb = new byte[width * 3];
    ByteArrayOutputStream packed = new ByteArrayOutputStream();
    try (DeflaterOutputStream out = new DeflaterOutputStream(packed)) {
      for (int top = 0; top < height; top += BAND) {
        band.eraseColor(Color.WHITE);
        Canvas canvas = new Canvas(band);
        canvas.translate(0, -top);
        canvas.scale(SCALE, SCALE);
        canvas.clipRect(page.content);
        canvas.translate(page.content.left, page.content.top);
        canvas.drawPicture(page.picture);
        for (int y = 0; y < Math.min(BAND, height - top); y++) {
          band.getPixels(argb, 0, width, 0, y, width, 1);
          for (int x = 0, i = 0; x < width; x++) {
            rgb[i++] = (byte) (argb[x] >> 16);
            rgb[i++] = (byte) (argb[x] >> 8);
            rgb[i++] = (byte) argb[x];
          }
          out.write(rgb);
        }
      }
    } finally {
      band.recycle();
    }
    return packed.toByteArray();
  }

  /** Counts what it writes, for the table of where each object starts. */
  private static final class File {
    private final OutputStream out;
    private final List<Long> starts = new ArrayList<>();
    private long at;

    File(OutputStream out) {
      this.out = out;
    }

    void write(byte[] b) throws IOException {
      out.write(b);
      at += b.length;
    }

    void write(String s) throws IOException {
      write(s.getBytes(StandardCharsets.ISO_8859_1));
    }

    void begin() throws IOException {
      starts.add(at);
      write(starts.size() + " 0 obj\n");
    }

    void object(String body) throws IOException {
      begin();
      write(body + "\nendobj\n");
    }
  }
}
