package android.print.pdf;

import android.content.Context;
import android.graphics.Rect;
import android.graphics.pdf.PdfDocument;
import android.print.PrintAttributes;

/** A PDF whose pages have the size and margins of a print job. */
public class PrintedPdfDocument extends PdfDocument {
  private final int width, height;
  private final Rect content;

  public PrintedPdfDocument(Context context, PrintAttributes job) {
    PrintAttributes.MediaSize size = job.getMediaSize();
    PrintAttributes.Margins margins = job.getMinMargins();
    width = points(size.getWidthMils());
    height = points(size.getHeightMils());
    content = new Rect(points(margins.getLeftMils()), points(margins.getTopMils()), width - points(margins.getRightMils()), height - points(margins.getBottomMils()));
  }
  private static int points(int mils) { return (int) (mils / 1000f * 72); }

  public Page startPage(int number) { return startPage(new PageInfo.Builder(width, height, number).setContentRect(content).create()); }
  public int getPageWidth() { return width; }
  public int getPageHeight() { return height; }
  public Rect getPageContentRect() { return content; }
}
