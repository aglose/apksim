package dev.apksim.art;

import dev.apksim.video.MacLibrary;
import java.awt.image.BufferedImage;
import java.lang.ref.Cleaner;

/** The documents of android.graphics.pdf.PdfRenderer, read and drawn by macOS's PDFKit (native/pdf.m). */
final class PdfPages {
  static final String TYPE = "Landroid/graphics/pdf/PdfFile;";
  private static final int LOADED = 2, FILE_ERROR = 4; // PdfStatus

  /** Loaded with the first document. */
  private static final class Library { static final boolean THERE = MacLibrary.load("libpdf.dylib"); }

  private static final class Cleaners {
    static final Cleaner ALL = Cleaner.create(r -> {
      Thread t = new Thread(r, "apksim-pdf-cleaner");
      t.setDaemon(true);
      return t;
    });
  }

  private long handle;
  private final Cleaner.Cleanable free;

  private PdfPages(long handle) {
    this.handle = handle;
    free = Cleaners.ALL.register(this, () -> close(handle));
  }

  private static synchronized void close(long handle) { nativeClose(handle); }

  /** PDFKit is called from one thread at a time, as pdfium is. */
  static synchronized Object call(Vm vm, String key, Object[] a) {
    Vm.Obj self = (Vm.Obj) a[0];
    String name = key.substring(0, key.indexOf('('));
    if (name.equals("open")) {
      if (!Library.THERE) {
        System.err.println("W/apksim: PdfRenderer reads documents on a Mac only");
        return FILE_ERROR;
      }
      long[] facts = new long[4];
      int status = nativeOpen((byte[]) a[1], (String) Interpreter.identity(a[2]), facts);
      if (status == LOADED) {
        self.data = new PdfPages(facts[0]);
        ((int[]) a[3])[0] = (int) facts[1];
        ((int[]) a[3])[1] = (int) facts[3];
      }
      return status;
    }
    PdfPages file = (PdfPages) self.data;
    if (file == null || file.handle == 0) throw new Vm.Thrown(new IllegalStateException("Document already closed"));
    switch (name) {
      case "size" -> { return nativePageSize(file.handle, (int) a[1]); }
      case "scaleForPrinting" -> { return nativeScaleForPrinting(file.handle) ? 1 : 0; }
      case "formType" -> { return nativeFormType(file.handle); }
      case "render" -> {
        BufferedImage image = Bitmaps.image(a[2]);
        nativeRender(file.handle, (int) a[1], Bitmaps.pixels(image), image.getWidth(), image.getHeight(),
            (int) a[3], (int) a[4], (int) a[5], (int) a[6], (float[]) a[7], (int) a[8], (int) a[9], (int) a[10] != 0);
        java.lang.ref.Reference.reachabilityFence(file);
        Bitmaps.changed(image);
      }
      case "close" -> {
        file.handle = 0;
        file.free.clean();
      }
      default -> throw new UnsupportedOperationException(TYPE + "." + key);
    }
    return null;
  }

  private static native int nativeOpen(byte[] file, String password, long[] facts);
  private static native void nativeClose(long document);
  private static native long nativePageSize(long document, int page);
  private static native boolean nativeRender(long document, int page, int[] pixels, int width, int height,
      int left, int top, int right, int bottom, float[] matrix, int mode, int annotations, boolean fields);
  private static native boolean nativeScaleForPrinting(long document);
  private static native int nativeFormType(long document);
}
