package dev.apksim.art;

import dev.apksim.video.MacLibrary;
import java.awt.image.BufferedImage;
import java.lang.ref.Cleaner;

/** The documents of android.graphics.pdf.PdfRenderer, drawn by PDFKit on macOS or Windows.Data.Pdf on Windows. */
final class PdfPages {
  static final String TYPE = "Landroid/graphics/pdf/PdfFile;";
  private static final int LOADED = 2, FILE_ERROR = 4; // PdfStatus

  interface Backend {
    int open(byte[] file, String password, long[] facts);
    void close(long document);
    long pageSize(long document, int page);
    boolean render(long document, int page, int[] pixels, int width, int height, int left, int top,
        int right, int bottom, float[] matrix, int mode, int annotations, boolean fields);
    boolean scaleForPrinting(long document);
    int formType(long document);
  }

  private static final class Mac implements Backend {
    public int open(byte[] file, String password, long[] facts) { return nativeOpen(file, password, facts); }
    public void close(long document) { nativeClose(document); }
    public long pageSize(long document, int page) { return nativePageSize(document, page); }
    public boolean render(long document, int page, int[] pixels, int width, int height, int left, int top,
        int right, int bottom, float[] matrix, int mode, int annotations, boolean fields) {
      return nativeRender(document, page, pixels, width, height, left, top, right, bottom, matrix, mode, annotations, fields);
    }
    public boolean scaleForPrinting(long document) { return nativeScaleForPrinting(document); }
    public int formType(long document) { return nativeFormType(document); }
  }

  /** Resolve at the first document. A Java 17 build has no foreign function classes. */
  private static final Backend BACKEND = load();

  private static Backend load() {
    if (MacLibrary.load("libpdf.dylib")) return new Mac();
    if (java.io.File.separatorChar != '\\' || Runtime.version().feature() < 22) return null;
    try {
      return (Backend) Class.forName("dev.apksim.art.WindowsPdf").getDeclaredConstructor().newInstance();
    } catch (ReflectiveOperationException | LinkageError | RuntimeException unavailable) {
      return null;
    }
  }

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

  private static synchronized void close(long handle) { BACKEND.close(handle); }

  /** Serialize drawing and closing, including documents released by the cleaner. */
  static synchronized Object call(Vm vm, String key, Object[] a) {
    Vm.Obj self = (Vm.Obj) a[0];
    String name = key.substring(0, key.indexOf('('));
    if (name.equals("open")) {
      if (BACKEND == null) {
        System.err.println("W/apksim: No system PDF renderer available");
        return FILE_ERROR;
      }
      long[] facts = new long[4];
      int status = BACKEND.open((byte[]) a[1], (String) Interpreter.identity(a[2]), facts);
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
      case "size" -> { return BACKEND.pageSize(file.handle, (int) a[1]); }
      case "scaleForPrinting" -> { return BACKEND.scaleForPrinting(file.handle) ? 1 : 0; }
      case "formType" -> { return BACKEND.formType(file.handle); }
      case "render" -> {
        BufferedImage image = Bitmaps.image(a[2]);
        BACKEND.render(file.handle, (int) a[1], Bitmaps.pixels(image), image.getWidth(), image.getHeight(),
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
