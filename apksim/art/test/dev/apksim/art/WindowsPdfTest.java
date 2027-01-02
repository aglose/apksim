package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Locale;
import java.util.concurrent.CompletionException;

/** The system PDF renderer, including the WinRT stream and page lifetimes. */
public final class WindowsPdfTest {
  private static final int WIDTH = 96, HEIGHT = 112, BACKGROUND = 0xff224466;

  /** Red at top left, blue at bottom right, the other two quarters transparent. */
  private static byte[] document() {
    String paint = "1 0 0 rg 0 30 48 30 re f\n0 0 1 rg 48 0 48 30 re f\n";
    String[] objects = {
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 96 60] /Resources << >> /Contents 4 0 R >>",
        "<< /Length " + paint.length() + " >>\nstream\n" + paint + "endstream"
    };
    StringBuilder pdf = new StringBuilder("%PDF-1.4\n");
    StringBuilder xref = new StringBuilder("xref\n0 5\n0000000000 65535 f \n");
    for (int i = 0; i < objects.length; i++) {
      xref.append(String.format(Locale.ROOT, "%010d 00000 n \n", pdf.length()));
      pdf.append(i + 1).append(" 0 obj\n").append(objects[i]).append("\nendobj\n");
    }
    int start = pdf.length();
    return pdf.append(xref).append("trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n").append(start)
        .append("\n%%EOF\n").toString().getBytes(StandardCharsets.US_ASCII);
  }

  private static void pixel(int[] pixels, int x, int y, int expected) {
    int actual = pixels[y * WIDTH + x];
    if (actual != expected) throw new AssertionError(x + "," + y + ": expected " + Integer.toHexString(expected)
        + ", got " + Integer.toHexString(actual));
  }

  private static void draw(PdfPages.Backend pdf, long handle) {
    long size = pdf.pageSize(handle, 0);
    if (size != (96L << 32 | 60L)) throw new AssertionError("page size " + (size >>> 32) + "x" + (int) size);
    int[] pixels = new int[WIDTH * HEIGHT];
    Arrays.fill(pixels, BACKGROUND);
    // Clockwise quarter turn followed by translation: (x, y) -> (84 - y, 8 + x).
    float[] matrix = {0, -1, 84, 1, 0, 8, 0, 0, 1};
    if (!pdf.render(handle, 0, pixels, WIDTH, HEIGHT, 34, 22, 74, 90, matrix, 1, 0, false))
      throw new AssertionError("page render failed");
    pixel(pixels, 69, 32, 0xffff0000);
    pixel(pixels, 39, 80, 0xff0000ff);
    pixel(pixels, 39, 32, BACKGROUND); // transparent inside the clip
    pixel(pixels, 79, 32, BACKGROUND); // red beyond the right and top edges
    pixel(pixels, 69, 16, BACKGROUND);
    pixel(pixels, 28, 80, BACKGROUND); // blue beyond the left and bottom edges
    pixel(pixels, 39, 96, BACKGROUND);
  }

  public static void main(String[] args) throws Exception {
    if (java.io.File.separatorChar != '\\' || Runtime.version().feature() < 22) {
      System.out.println("Windows PDF checks skipped (requires Windows and JDK 22+)");
      return;
    }
    var pdf = (PdfPages.Backend) Class.forName("dev.apksim.art.WindowsPdf").getDeclaredConstructor().newInstance();
    byte[] bytes = document();
    long[] facts = new long[4];
    int status = pdf.open(bytes, null, facts);
    if (status != 2 || facts[0] == 0) throw new AssertionError("open status " + status);
    long handle = facts[0];
    try {
      if (facts[1] != 1 || facts[2] != bytes.length || facts[3] != 0) throw new AssertionError(Arrays.toString(facts));
      draw(pdf, handle);
    } finally { pdf.close(handle); }
    try {
      pdf.pageSize(handle, 0);
      throw new AssertionError("closed document still accessible");
    } catch (CompletionException e) {
      if (!(e.getCause() instanceof IllegalStateException)) throw e;
    }
    status = pdf.open(new byte[]{1, 2, 3}, null, facts);
    if (status != 3 || facts[0] != 0) throw new AssertionError("invalid PDF status " + status + ", handle " + facts[0]);
    System.out.println("Windows PDF checks passed");
  }
}
