package dev.apksim.video;

import android.graphics.Bitmap;

/**
 * The pictures one producer publishes to a view, in rotation: one being filled, the one published, and the last two the
 * view recorded ({@link VideoSurfaces}). A new full-size Bitmap for each frame would outrun the garbage collector,
 * which does not count its pixels.
 */
public final class PicturePool {
  private static final int SIZE = 4;

  private final Bitmap[] pool = new Bitmap[SIZE];
  private int next;

  /** A picture of this size that nobody reads. One still read, or of another size, is retired when its place is needed. */
  public synchronized Bitmap spare(int width, int height) {
    int slot = next;
    for (int i = 0; i < SIZE && pool[slot] != null && VideoSurfaces.inUse(pool[slot]); i++) slot = (slot + 1) % SIZE;
    next = (slot + 1) % SIZE;
    Bitmap old = pool[slot];
    if (old != null && old.getWidth() == width && old.getHeight() == height && !VideoSurfaces.inUse(old)) return old;
    pool[slot] = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
    if (old != null) VideoSurfaces.retire(old);
    return pool[slot];
  }

  /** The producer is done: each picture goes with its last reader. */
  public synchronized void retire() {
    for (int i = 0; i < SIZE; i++) {
      if (pool[i] != null) VideoSurfaces.retire(pool[i]);
      pool[i] = null;
    }
  }
}
