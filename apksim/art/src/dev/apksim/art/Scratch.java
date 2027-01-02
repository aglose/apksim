package dev.apksim.art;

import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.awt.image.Raster;
import java.awt.image.WritableRaster;
import java.lang.ref.SoftReference;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * Large buffers that drawing needs for a moment: frames, layers and masks. The JVM puts arrays of this size straight
 * into its old generation, so without reuse an animation grows the heap by several megabytes a frame. The references
 * are soft, and the engine's flags let every full collection clear those: a quiet app keeps none of this.
 */
final class Scratch {
  private static final int WORTH = 16_384, KEPT = 6;
  private static final List<SoftReference<int[]>> ARRAYS = new ArrayList<>();
  private static final List<SoftReference<Bitmaps.Pixels>> IMAGES = new ArrayList<>();

  private Scratch() {}

  /** At least {@code length} ints, zero up to there. The array can be longer. */
  static int[] take(int length) {
    int[] found = null;
    if (length >= WORTH) synchronized (ARRAYS) {
      int best = -1;
      for (int i = ARRAYS.size() - 1; i >= 0; i--) {
        int[] a = ARRAYS.get(i).get();
        if (a == null) { ARRAYS.remove(i); if (best > i) best--; }
        else if (a.length >= length && (found == null || a.length < found.length)) { found = a; best = i; }
      }
      if (found != null) ARRAYS.remove(best);
    }
    if (found == null) return new int[length];
    Arrays.fill(found, 0, length, 0);
    return found;
  }

  /** The caller, and all it handed the array to, are done with it. */
  static void give(int[] array) {
    if (array == null || array.length < WORTH) return;
    synchronized (ARRAYS) {
      if (ARRAYS.size() >= KEPT) ARRAYS.remove(0);
      ARRAYS.add(new SoftReference<>(array));
    }
  }

  private static final BufferedImage MODEL = new BufferedImage(1, 1, BufferedImage.TYPE_INT_ARGB_PRE);
  private static final int[] CHANNELS = {0xff0000, 0xff00, 0xff, 0xff000000};

  /** A premultiplied image over the start of an array. */
  static BufferedImage over(int[] pixels, int width, int height) {
    WritableRaster raster = Raster.createPackedRaster(new DataBufferInt(pixels, width * height), width, height, width, CHANNELS, null);
    return new BufferedImage(MODEL.getColorModel(), raster, true, null);
  }

  /** A transparent image of exactly this size. */
  static BufferedImage image(int width, int height) {
    if ((long) width * height >= WORTH) synchronized (IMAGES) {
      for (int i = IMAGES.size() - 1; i >= 0; i--) {
        Bitmaps.Pixels p = IMAGES.get(i).get();
        if (p != null && (p.getWidth() != width || p.getHeight() != height)) continue;
        IMAGES.remove(i);
        if (p == null) continue;
        Arrays.fill(Bitmaps.pixels(p), 0);
        return p;
      }
    }
    return GuestCanvas.buffer(width, height);
  }

  /** Forget them all. A soft reference that was used since the last collection survives the next one. */
  static void clear() {
    synchronized (ARRAYS) { ARRAYS.clear(); }
    synchronized (IMAGES) { IMAGES.clear(); }
  }

  static void done(BufferedImage image) {
    if (!(image instanceof Bitmaps.Pixels) || image.getWidth() * image.getHeight() < WORTH) return;
    synchronized (IMAGES) {
      if (IMAGES.size() >= KEPT) IMAGES.remove(0);
      IMAGES.add(new SoftReference<>((Bitmaps.Pixels) image));
    }
  }
}
