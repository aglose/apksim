package android.graphics.pdf;

import android.app.ActivityThread;
import android.graphics.Bitmap;
import android.graphics.Matrix;
import android.graphics.Rect;
import android.os.ParcelFileDescriptor;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;

/** An open document, behind PdfRenderer and PdfRendererPreV. The engine draws the pages. */
final class PdfFile {
  private static final int REQUIRES_PASSWORD = 1, LOADED = 2;
  private final byte[] bytes;
  private final boolean locked;
  private final int[] facts = new int[2]; // pages, whether it is linearized
  private boolean closed;

  /** Takes the descriptor, whether it opens or not. */
  PdfFile(ParcelFileDescriptor input, LoadParams params) throws IOException {
    try {
      try { Os.lseek(input.getFileDescriptor(), 0, OsConstants.SEEK_SET); }
      catch (ErrnoException e) { throw new IllegalArgumentException("File descriptor not seekable"); }
      ByteArrayOutputStream all = new ByteArrayOutputStream();
      FileInputStream in = new FileInputStream(input.getFileDescriptor());
      byte[] part = new byte[1 << 16];
      for (int n; (n = in.read(part)) > 0; ) all.write(part, 0, n);
      bytes = all.toByteArray();
      String password = params == null ? null : params.getPassword();
      int status = open(bytes, password, facts);
      if (status == REQUIRES_PASSWORD) throw new SecurityException("Password required to access document");
      if (status != LOADED) throw new IOException("Unable to load the document!");
      locked = password != null;
    } finally { input.close(); }
  }

  int pages() { return facts[0]; }
  boolean linearized() { return facts[1] != 0; }

  void check() {
    if (closed) throw new IllegalStateException("Document already closed");
  }

  void check(int page) {
    check();
    if (page < 0 || page >= facts[0]) throw new IllegalArgumentException("Invalid page index");
  }

  void end() {
    if (closed) return;
    closed = true;
    close();
  }

  /** A form's fields are drawn when asked for, and for apps that target 35 also when nothing is said. */
  static boolean fields(int form) {
    return form == RenderParams.RENDER_FORM_CONTENT_ENABLED || form == RenderParams.RENDER_FORM_CONTENT_DEFAULT
        && ActivityThread.currentApplication().getApplicationInfo().targetSdkVersion >= 35;
  }

  void draw(int page, int width, int height, Bitmap to, Rect clip, Matrix transform, RenderParams params) {
    if (to == null) throw new NullPointerException("Destination bitmap cannot be null");
    if (params == null) throw new NullPointerException("RenderParams cannot be null");
    if (to.getConfig() != Bitmap.Config.ARGB_8888) throw new IllegalArgumentException("Unsupported pixel format");
    if (transform != null && !transform.isAffine()) throw new IllegalArgumentException("Transform not affine");
    int mode = params.getRenderMode();
    if (mode != RenderParams.RENDER_MODE_FOR_DISPLAY && mode != RenderParams.RENDER_MODE_FOR_PRINT) throw new IllegalArgumentException("Unsupported render mode");
    if (clip == null) clip = new Rect(0, 0, to.getWidth(), to.getHeight());
    else if (clip.left < 0 || clip.top < 0 || clip.right > to.getWidth() || clip.bottom > to.getHeight()) throw new IllegalArgumentException("destClip not in bounds");
    if (transform == null) {
      transform = new Matrix();
      transform.setScale((float) clip.width() / width, (float) clip.height() / height);
      transform.postTranslate(clip.left, clip.top);
    }
    float[] matrix = new float[9];
    transform.getValues(matrix);
    render(page, to, clip.left, clip.top, clip.right, clip.bottom, matrix, mode, params.getRenderFlags(), fields(params.getRenderFormContentMode()));
  }

  void write(ParcelFileDescriptor to, boolean unlock) throws IOException {
    check();
    if (unlock && locked) throw new UnsupportedOperationException("PdfRenderer.write without the document's password");
    try (FileOutputStream out = new FileOutputStream(to.getFileDescriptor())) { out.write(bytes); }
    finally { to.close(); }
  }

  private native int open(byte[] file, String password, int[] facts);
  native long size(int page);
  native boolean scaleForPrinting();
  native int formType();
  private native void render(int page, Bitmap to, int left, int top, int right, int bottom, float[] matrix, int mode, int flags, boolean fields);
  private native void close();
}
