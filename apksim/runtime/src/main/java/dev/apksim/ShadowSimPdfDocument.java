package dev.apksim;

import android.graphics.Bitmap;
import android.graphics.pdf.PdfDocumentProxy;
import android.graphics.pdf.models.jni.LoadPdfResult;
import java.lang.foreign.Arena;
import java.nio.ByteBuffer;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * The documents behind PdfRenderer and PdfRendererPreV (both go through PdfProcessor to PdfDocumentProxy), read and drawn
 * by macOS's PDFKit (native/pdf.m), where a device has libpdfclient over pdfium. Uncovered, createFromFd answered null and
 * PdfRenderer's constructor ended in a NullPointerException (issue 1695). Registered on a Mac only: Linux has no PDF
 * library here, and keeps that failure. What a page's text, links, annotations and form fields are is not covered
 * (docs/internals/rendering.md "PDF pages"). Writing a document is {@link ShadowSimPdfWriter}'s.
 */
@Implements(value = PdfDocumentProxy.class, isInAndroidSdk = false)
public class ShadowSimPdfDocument {
  private static final int PDF_LOADED = 2;  // PdfStatus.LOADED

  @RealObject private PdfDocumentProxy real;
  private boolean linearized;

  /** The library, loaded at the first document. */
  private static final class Native {
    static {
      System.load(HostOs.runtimeLib("libpdf").toString());
    }

    static void load() {}
  }

  @Implementation
  protected static LoadPdfResult createFromFd(int fd, String password) {
    Native.load();
    long[] facts = new long[4];
    int status = nativeOpen(fd, password, facts);
    PdfDocumentProxy document = null;
    if (status == PDF_LOADED) {
      document = ReflectionHelpers.callConstructor(PdfDocumentProxy.class,
          ClassParameter.from(long.class, facts[0]), ClassParameter.from(int.class, (int) facts[1]));
      org.robolectric.shadow.api.Shadow.<ShadowSimPdfDocument>extract(document).linearized = facts[3] != 0;
    }
    return new LoadPdfResult(status, document, facts[2] / 1024f);
  }

  @Implementation
  protected void destroy() {
    nativeClose(real.getPdfDocPtr());
  }

  @Implementation
  protected int getPageWidth(int page) {
    return (int) (nativePageSize(real.getPdfDocPtr(), page) >> 32);
  }

  @Implementation
  protected int getPageHeight(int page) {
    return (int) nativePageSize(real.getPdfDocPtr(), page);
  }

  /** The bitmap's pixels go out and come back: Robolectric's Bitmap gives no address for them ({@link NativeBitmaps}). */
  @Implementation
  protected boolean render(int page, Bitmap bitmap, int left, int top, int right, int bottom, float[] matrix, int mode,
      int annotations, boolean fields) {
    int stride = bitmap.getRowBytes(), height = bitmap.getHeight();
    try (Arena arena = Arena.ofConfined()) {  // freed now, not when the collector comes by
      ByteBuffer pixels = arena.allocate((long) stride * height, 16).asByteBuffer();
      bitmap.copyPixelsToBuffer(pixels);
      if (!nativeRender(real.getPdfDocPtr(), page, pixels, bitmap.getWidth(), height, stride, NativeBitmaps.bgra(),
          left, top, right, bottom, matrix, mode, annotations, fields)) return false;
      pixels.rewind();
      bitmap.copyPixelsFromBuffer(pixels);
      return true;
    }
  }

  /** PDFKit keeps the pages it has read with their document. */
  @Implementation
  protected void retainPage(int page) {}

  @Implementation
  protected void releasePage(int page) {}

  @Implementation
  protected boolean isPdfLinearized() {
    return linearized;
  }

  @Implementation
  protected boolean scaleForPrinting() {
    return nativeScaleForPrinting(real.getPdfDocPtr());
  }

  @Implementation
  protected int getFormType() {
    return nativeFormType(real.getPdfDocPtr());
  }

  private static native int nativeOpen(int fd, String password, long[] facts);

  private static native void nativeClose(long document);

  private static native long nativePageSize(long document, int page);

  private static native boolean nativeRender(long document, int page, ByteBuffer pixels, int width, int height, int stride,
      boolean bgra, int left, int top, int right, int bottom, float[] matrix, int mode, int annotations, boolean fields);

  private static native boolean nativeScaleForPrinting(long document);

  private static native int nativeFormType(long document);
}
