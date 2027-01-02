package dev.apksim.gpu;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.graphics.BaseRecordingCanvas;
import android.graphics.Bitmap;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.os.Looper;
import dev.apksim.gpu.GpuFallbacks.Reason;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowNativeBaseRecordingCanvas;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;

/**
 * Every bitmap drawn into a RenderNode recording (View drawing in the framework: ImageView, BitmapDrawable
 * backgrounds, and app code's own Canvas calls) goes through {@link GpuBitmaps}: a filtered draw that scales it onto
 * whole device pixels draws a copy made at that size on Metal instead, which HWUI then blits 1:1. Robolectric's own
 * shadow of the class stays underneath (its natives are the real HWUI ones). An object has the shadow of its own
 * class, which must extend the one of the class declaring the method, so RecordingCanvas (the only concrete
 * subclass) gets {@link Recording} in place of Robolectric's ShadowNativeRecordingCanvas, whose methods all stop at
 * API 34 (the natives are called as they are).
 */
@Implements(value = BaseRecordingCanvas.class, callNativeMethodsByDefault = true, isInAndroidSdk = false)
public class ShadowGpuRecordingCanvas extends ShadowNativeBaseRecordingCanvas {
  private static final Matrix MATRIX = new Matrix();
  private static final float[] M = new float[9];
  private static final RectF DST = new RectF();
  /** Draws of at least this many device pixels are snapped to whole pixels when off them (see scaledFor). */
  private static final int SNAP_MIN_PIXELS = 256 * 1024;
  private static final boolean SNAP = !"false".equals(System.getProperty("apksim.gpuBitmapsSnap"));

  @RealObject private BaseRecordingCanvas real;

  @Implementation
  protected void drawBitmap(Bitmap b, Rect src, Rect dst, Paint p) {
    Bitmap scaled = dst == null ? null : scaledFor(b, src, dst.left, dst.top, dst.right, dst.bottom, DST, p);
    if (scaled == null) direct().drawBitmap(b, src, dst, p);
    else drawCopy(scaled, DST.left, DST.top, DST.right, DST.bottom, p);
  }

  @Implementation
  protected void drawBitmap(Bitmap b, Rect src, RectF dst, Paint p) {
    Bitmap scaled = dst == null ? null : scaledFor(b, src, dst.left, dst.top, dst.right, dst.bottom, DST, p);
    if (scaled == null) direct().drawBitmap(b, src, dst, p);
    else drawCopy(scaled, DST.left, DST.top, DST.right, DST.bottom, p);
  }

  /**
   * This overload scales by the canvas's density over the bitmap's when both are set and differ; those draws stay
   * HWUI's (a RecordingCanvas has no density, so Views never take that path).
   */
  @Implementation
  protected void drawBitmap(Bitmap b, float left, float top, Paint p) {
    int canvasDensity = real.getDensity();
    int bitmapDensity = b == null ? Bitmap.DENSITY_NONE : b.getDensity();
    boolean densityScaled = canvasDensity != Bitmap.DENSITY_NONE && bitmapDensity != Bitmap.DENSITY_NONE
        && canvasDensity != bitmapDensity;
    if (densityScaled && wanted(b, p)) Reason.bitmapDensity.hit();
    Bitmap scaled = densityScaled ? null : scaledFor(b, null, left, top, left + b.getWidth(), top + b.getHeight(), DST, p);
    if (scaled == null) direct().drawBitmap(b, left, top, p);
    else drawCopy(scaled, DST.left, DST.top, DST.right, DST.bottom, p);
  }

  /** A matrix that only scales (positively) and translates is a draw into the rectangle it maps the bitmap to. */
  @Implementation
  protected void drawBitmap(Bitmap b, Matrix matrix, Paint p) {
    Bitmap scaled = null;
    // Main thread only before touching M: a worker recording another node would share it.
    if (matrix != null && wanted(b, p)) {
      matrix.getValues(M);
      if (M[1] == 0 && M[3] == 0 && M[6] == 0 && M[7] == 0 && M[8] == 1 && M[0] > 0 && M[4] > 0) {
        float l = M[2];
        float t = M[5];
        float r = M[0] * b.getWidth() + M[2];
        float bottom = M[4] * b.getHeight() + M[5];
        scaled = scaledFor(b, null, l, t, r, bottom, DST, p);
      } else {
        Reason.bitmapUnaligned.hit();
      }
    }
    if (scaled == null) direct().drawBitmap(b, matrix, p);
    else drawCopy(scaled, DST.left, DST.top, DST.right, DST.bottom, p);
  }

  private void drawCopy(Bitmap scaled, float l, float t, float r, float b, Paint p) {
    DST.set(l, t, r, b);
    // Dithering only hides banding in gradients; on a 1:1 image it just forces a slower blit.
    boolean dither = p.isDither();
    if (dither) p.setDither(false);
    direct().drawBitmap(scaled, null, DST, p);
    if (dither) p.setDither(true);
  }

  private BaseRecordingCanvasReflector direct() {
    return reflector(BaseRecordingCanvasReflector.class, real);
  }

  private static boolean wanted(Bitmap b, Paint p) {
    return GpuBitmaps.ENABLED && !GpuBitmaps.suspended && b != null && p != null && p.isFilterBitmap()
        && Looper.myLooper() == Looper.getMainLooper();
  }

  /**
   * A GPU-scaled copy of [b] for a filtered draw that scales it onto whole device pixels of this recording (scale
   * and translation only), or null to draw it as it is. [keep], if given, gets the local rectangle.
   */
  @SuppressWarnings("deprecation")
  private Bitmap scaledFor(Bitmap b, Rect src, float l, float t, float r, float bottom, RectF keep, Paint p) {
    if (!wanted(b, p)) return null;
    real.getMatrix(MATRIX);
    MATRIX.getValues(M);
    if (M[1] != 0 || M[3] != 0 || M[6] != 0 || M[7] != 0 || M[8] != 1 || M[0] <= 0 || M[4] <= 0) {
      Reason.bitmapUnaligned.hit();
      return null;
    }
    float dl = M[0] * l + M[2];
    float dt = M[4] * t + M[5];
    float dr = M[0] * r + M[2];
    float db = M[4] * bottom + M[5];
    int il = Math.round(dl);
    int it = Math.round(dt);
    int ir = Math.round(dr);
    int ib = Math.round(db);
    int sw = src == null ? b.getWidth() : src.width();
    int sh = src == null ? b.getHeight() : src.height();
    if (ir - il == sw && ib - it == sh) return null;
    // An empty or inverted destination draws nothing: HWUI's to skip.
    if (ir <= il || ib <= it) return null;
    boolean aligned = Math.abs(dl - il) <= 1e-3f && Math.abs(dt - it) <= 1e-3f && Math.abs(dr - ir) <= 1e-3f
        && Math.abs(db - ib) <= 1e-3f;
    if (!aligned) {
      // Off whole pixels the copy would be sampled again, half a pixel off, which is left to HWUI for a draw whose
      // CPU cost is small. A big one (a full-width CENTER_CROP header, 1782 x 1002.4 pixels: issue 491) is snapped
      // to the pixel grid instead: its edges move by at most half a pixel and its scale by less than 0.2% (checked), and HWUI's
      // CPU sampling of it was ~15 ms a frame.
      if (!SNAP || (long) (ir - il) * (ib - it) < SNAP_MIN_PIXELS || Math.abs((ir - il) - (dr - dl)) > 0.002f * (dr - dl)
          || Math.abs((ib - it) - (db - dt)) > 0.002f * (db - dt)) {
        Reason.bitmapUnaligned.hit();
        return null;
      }
      l = (il - M[2]) / M[0];
      t = (it - M[5]) / M[4];
      r = (ir - M[2]) / M[0];
      bottom = (ib - M[5]) / M[4];
    }
    if (keep != null) keep.set(l, t, r, bottom);
    return GpuBitmaps.scaled(b, src, ir - il, ib - it);
  }

  @Implements(value = android.graphics.RecordingCanvas.class, callNativeMethodsByDefault = true, isInAndroidSdk = false)
  public static class Recording extends ShadowGpuRecordingCanvas {}

  @ForType(BaseRecordingCanvas.class)
  interface BaseRecordingCanvasReflector {
    @Direct
    void drawBitmap(Bitmap b, Rect src, Rect dst, Paint p);

    @Direct
    void drawBitmap(Bitmap b, Rect src, RectF dst, Paint p);

    @Direct
    void drawBitmap(Bitmap b, float left, float top, Paint p);

    @Direct
    void drawBitmap(Bitmap b, Matrix matrix, Paint p);
  }
}
