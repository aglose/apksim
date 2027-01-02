package android.graphics.pdf;

import android.graphics.Bitmap;
import android.graphics.Matrix;
import android.graphics.Rect;
import android.os.ParcelFileDescriptor;
import java.io.IOException;

/** Shows the pages of a PDF file. */
public final class PdfRenderer implements AutoCloseable {
  public static final int DOCUMENT_LINEARIZED_TYPE_NON_LINEARIZED = 0, DOCUMENT_LINEARIZED_TYPE_LINEARIZED = 1;
  public static final int PDF_FORM_TYPE_NONE = 0, PDF_FORM_TYPE_ACRO_FORM = 1, PDF_FORM_TYPE_XFA_FULL = 2, PDF_FORM_TYPE_XFA_FOREGROUND = 3;

  private final PdfFile file;

  public PdfRenderer(ParcelFileDescriptor fileDescriptor) throws IOException {
    if (fileDescriptor == null) throw new NullPointerException("File descriptor cannot be null!");
    file = new PdfFile(fileDescriptor, null);
  }
  public PdfRenderer(ParcelFileDescriptor fileDescriptor, LoadParams params) throws IOException {
    if (fileDescriptor == null) throw new NullPointerException("input cannot be null");
    if (params == null) throw new NullPointerException("Load params cannot be null");
    file = new PdfFile(fileDescriptor, params);
  }

  public void close() {
    file.check();
    file.end();
  }
  public int getPageCount() { file.check(); return file.pages(); }
  public boolean shouldScaleForPrinting() { file.check(); return file.scaleForPrinting(); }
  public int getDocumentLinearizationType() { file.check(); return file.linearized() ? DOCUMENT_LINEARIZED_TYPE_LINEARIZED : DOCUMENT_LINEARIZED_TYPE_NON_LINEARIZED; }
  public int getPdfFormType() { file.check(); return file.formType(); }
  public void write(ParcelFileDescriptor destination, boolean removePasswordProtection) throws IOException { file.write(destination, removePasswordProtection); }

  public Page openPage(int index) {
    file.check(index);
    return new Page(index);
  }

  public final class Page implements AutoCloseable {
    public static final int RENDER_MODE_FOR_DISPLAY = 1, RENDER_MODE_FOR_PRINT = 2;
    private final int index, width, height;
    private boolean closed;

    private Page(int index) {
      this.index = index;
      long size = file.size(index);
      width = (int) (size >> 32);
      height = (int) size;
    }
    public int getIndex() { return index; }
    public int getWidth() { return width; }
    public int getHeight() { return height; }

    public void render(Bitmap destination, Rect destClip, Matrix transform, RenderParams params) {
      check();
      file.draw(index, width, height, destination, destClip, transform, params);
    }
    public void render(Bitmap destination, Rect destClip, Matrix transform, int renderMode) {
      render(destination, destClip, transform, new RenderParams.Builder(renderMode).build());
    }
    public void close() {
      check();
      closed = true;
    }
    private void check() {
      file.check();
      if (closed) throw new IllegalStateException("Page already closed");
    }
  }
}
