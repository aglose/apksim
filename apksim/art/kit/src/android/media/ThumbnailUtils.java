package android.media;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.os.CancellationSignal;
import android.util.Size;
import java.io.File;
import java.io.IOException;

/** Small pictures of files. Images only: nothing here decodes a video or the picture in a sound file. */
public class ThumbnailUtils {
  public static final int OPTIONS_RECYCLE_INPUT = 2;
  public ThumbnailUtils() {}

  private static Size size(int kind) {
    switch (kind) {
      case 1: return new Size(512, 384);
      case 2: return new Size(1024, 786);
      case 3: return new Size(96, 96);
      default: throw new IllegalArgumentException("Unsupported kind: " + kind);
    }
  }
  public static Bitmap createImageThumbnail(String filePath, int kind) {
    try { return createImageThumbnail(new File(filePath), size(kind), null); } catch (IOException e) { return null; }
  }
  public static Bitmap createImageThumbnail(File file, Size size, CancellationSignal signal) throws IOException {
    if (signal != null) signal.throwIfCanceled();
    BitmapFactory.Options o = new BitmapFactory.Options();
    o.inJustDecodeBounds = true;
    BitmapFactory.decodeFile(file.getPath(), o);
    if (o.outWidth <= 0) throw new IOException("Failed to create thumbnail");
    int least = Math.min(o.outWidth / Math.max(1, size.getWidth()), o.outHeight / Math.max(1, size.getHeight()));
    o.inSampleSize = Math.max(1, least);
    o.inJustDecodeBounds = false;
    Bitmap b = BitmapFactory.decodeFile(file.getPath(), o);
    if (b == null) throw new IOException("Failed to create thumbnail");
    return b;
  }
  public static Bitmap createVideoThumbnail(String filePath, int kind) { size(kind); return null; }
  public static Bitmap createVideoThumbnail(File file, Size size, CancellationSignal signal) throws IOException { if (signal != null) signal.throwIfCanceled(); throw new IOException("Failed to create thumbnail"); }
  public static Bitmap createAudioThumbnail(String filePath, int kind) { size(kind); return null; }
  public static Bitmap createAudioThumbnail(File file, Size size, CancellationSignal signal) throws IOException { if (signal != null) signal.throwIfCanceled(); throw new IOException("No album art found"); }

  public static Bitmap extractThumbnail(Bitmap source, int width, int height) { return extractThumbnail(source, width, height, 0); }
  public static Bitmap extractThumbnail(Bitmap source, int width, int height, int options) {
    if (source == null) return null;
    // Scaled to cover the size and cut around the middle.
    float scale = Math.max(width / (float) source.getWidth(), height / (float) source.getHeight());
    Bitmap out = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
    Matrix m = new Matrix();
    m.setScale(scale, scale);
    m.postTranslate((width - source.getWidth() * scale) / 2, (height - source.getHeight() * scale) / 2);
    new Canvas(out).drawBitmap(source, m, new Paint(Paint.FILTER_BITMAP_FLAG));
    if ((options & OPTIONS_RECYCLE_INPUT) != 0) source.recycle();
    return out;
  }
}
