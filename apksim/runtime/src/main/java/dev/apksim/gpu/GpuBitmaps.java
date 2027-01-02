package dev.apksim.gpu;

import android.graphics.Bitmap;
import android.graphics.Rect;
import dev.apksim.gpu.GpuFallbacks.Reason;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;

/**
 * Scaled bitmap draws cached at their destination size via native CPU bilinear resampling ({@link GpuNative#resampleCpu},
 * avoiding Metal initialization for bitmap-only screens). HWUI here samples a scaled bitmap with Skia's CPU pipeline,
 * about 10 ns a pixel: map and photo tiles drawn scaled took most of a frame (a map screen, ~9 ms per full-screen
 * layer), and a full-screen ImageView or BitmapDrawable background on a 2560x1600 tablet ~20 ms. Here a draw of a
 * bitmap scaled to w x h device pixels gets a copy already that size, made once with matching bilinear sampling, which
 * HWUI then draws 1:1 as a plain blit. Every recorded drawBitmap reaches it ({@link ShadowGpuRecordingCanvas}: framework
 * Views and app code alike). Copies are kept while they are drawn. They are made for every size asked for in the
 * frame a bitmap is first drawn (a View records its background once and HWUI redraws that recording every frame, so
 * there is no second ask), and after that only for a size and content asked for again within a few frames, so a zoom
 * (a new size every frame) or video (new pixels) stays on the CPU after its first frame. (Tiles placed on rounded
 * edges alternate between two widths as they move, so "again" cannot mean the very next frame.) Only sRGB
 * ARGB_8888 bitmaps: the copy is sRGB.
 *
 * <p>Main thread only (where Views and Compose record). A node scaled again by HWUI (a graphicsLayer scale) samples
 * the copy a second time, slightly softer than one pass from the original. `-Dapksim.gpuBitmaps=false` turns it off.
 */
public final class GpuBitmaps {
  /**
   * Not in test runs: their recordings are dropped, never rasterized, and no frame ticks, so copies would be made for
   * nothing and never freed.
   */
  static final boolean ENABLED = !"false".equals(System.getProperty("apksim.gpuBitmaps"))
      && !Boolean.getBoolean("apksim.noGpu") && !dev.apksim.Snapshot.ON && dev.apksim.HostOs.MAC
      && System.getProperty("apksim.instrument") == null;
  private static final int MIN_PIXELS = 64 * 64;
  private static final long BUDGET_BYTES = 32L << 20;
  /** Frames a reused copy or an uploaded source survives without being drawn. */
  private static final int KEEP_FRAMES = 120;
  // A recording holds its own reference to the pixels. Keep a first copy only long enough for adjacent
  // recordings (including a tile alternating between two rounded widths) to show that it is worth caching.
  private static final int FIRST_FRAMES = 2;
  /** A size asked for again within this many frames gets a copy. */
  private static final int REPEAT_FRAMES = 8;

  /**
   * Skia's generation IDs come from one process-wide counter, so a generation names one bitmap's pixels: none of the
   * tables here holds the Bitmap itself (an app streaming a new full-screen bitmap every frame would otherwise keep
   * 120 frames of them alive). Bitmaps are told apart by identity hash, checked against the generation.
   */
  private record Key(int generation, int sl, int st, int sr, int sb, int w, int h) {}

  private static final class Entry {
    final Bitmap scaled;
    long used;
    boolean reused;

    Entry(Bitmap scaled) {
      this.scaled = scaled;
    }
  }

  private static final class Source {
    final long texture;
    final int generation;
    final long bytes;
    long used;

    Source(long texture, int generation, long bytes) {
      this.texture = texture;
      this.generation = generation;
      this.bytes = bytes;
    }
  }

  private static final Map<Key, Entry> SCALED = new HashMap<>();
  /** Last frame in which another request for this size and content qualifies for a cached copy. */
  private static final Map<Key, Long> SEEN = new HashMap<>();
  /**
   * Every bitmap asked for: {the frame it was first asked for, the frame it was last asked for} (at any size or
   * content), kept as long as copies. A player's pool of pictures each drawn every few frames with new pixels must
   * not count as new bitmaps; but every size asked for in a bitmap's first frame gets a copy, since two static Views
   * sharing one bitmap at different sizes are each recorded only once.
   */
  private static final Map<Integer, long[]> DRAWN = new HashMap<>();
  /** Uploaded originals by identity hash, within their own budget of SOURCE_BUDGET_BYTES. */
  private static final Map<Integer, Source> SOURCES = new HashMap<>();
  private static final long SOURCE_BUDGET_BYTES = 32L << 20;
  private static long sourceBytes;
  private static final android.graphics.ColorSpace SRGB = android.graphics.ColorSpace.get(android.graphics.ColorSpace.Named.SRGB);
  private static ByteBuffer scratch;
  private static ByteBuffer srcScratch;
  private static long lastScratchFrame;
  private static long frame;
  private static long bytes;

  static long made;
  static long hits;
  /** Draws left to HWUI because of the bitmap's config, by config. */
  private static final Map<String, Long> CONFIGS = new java.util.TreeMap<>();
  /** True while a self-test draws HWUI's own result to compare with. */
  static boolean suspended;

  private GpuBitmaps() {}

  /** The bitmap to draw in place of [b] scaled from [src] (null: all of it) to w x h device pixels, or null. */
  static Bitmap scaled(Bitmap b, Rect src, int w, int h) {
    if (!ENABLED || b.isRecycled()) return null;
    if ((long) w * h < MIN_PIXELS) {
      return Reason.bitmapSmall.reject();
    }
    if (b.getConfig() != Bitmap.Config.ARGB_8888) {
      Reason.bitmapConfig.hit();
      CONFIGS.merge(String.valueOf(b.getConfig()), 1L, Long::sum);
      return null;
    }
    // The copy is sRGB: a Display P3 (or any other) image would lose its colours. Left to HWUI.
    android.graphics.ColorSpace cs = b.getColorSpace();
    if (cs != null && cs != SRGB && !SRGB.equals(cs)) {
      Reason.bitmapConfig.hit();
      CONFIGS.merge("ARGB_8888/" + cs.getName().replace(' ', '_'), 1L, Long::sum);
      return null;
    }
    int sl = src == null ? 0 : src.left;
    int st = src == null ? 0 : src.top;
    int sr = src == null ? b.getWidth() : src.right;
    int sb = src == null ? b.getHeight() : src.bottom;
    if (sr - sl == w && sb - st == h || sr <= sl || sb <= st || w <= 0 || h <= 0) return null;
    Key key = new Key(b.getGenerationId(), sl, st, sr, sb, w, h);
    Integer id = System.identityHashCode(b);
    long[] drawn = DRAWN.get(id);
    if (drawn == null) DRAWN.put(id, drawn = new long[] {frame, frame});
    drawn[1] = frame;
    Entry e = SCALED.get(key);
    if (e != null) {
      e.used = frame;
      e.reused = true;
      hits++;
      return e.scaled;
    }
    boolean firstOfBitmap = drawn[0] == frame;
    Long until = SEEN.put(key, frame + REPEAT_FRAMES);
    boolean repeated = until != null && until >= frame;
    if (!firstOfBitmap && !repeated) {
      return Reason.bitmapNew.reject();
    }
    if (bytes + (long) w * h * 4 > BUDGET_BYTES && !makeRoom((long) w * h * 4)) {
      return Reason.bitmapBudget.reject();
    }
    GpuNative.ensureLoaded();
    Bitmap scaled = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
    boolean ok;
    synchronized (SCRATCH_LOCK) {
      ByteBuffer srcPixels = srcScratchFor(b.getByteCount());
      b.copyPixelsToBuffer(srcPixels);
      ByteBuffer out = scratchFor(w * h * 4);
      ok = GpuNative.resampleCpu(srcPixels, b.getWidth(), b.getHeight(), b.getRowBytes(),
          sl, st, (sr - sl) / (float) w, (sb - st) / (float) h, w, h, out);
      srcPixels.clear();
      if (ok) {
        out.position(0).limit(w * h * 4);
        scaled.copyPixelsFromBuffer(out);
      }
      out.clear();
    }
    if (!ok) {
      scaled.recycle();
      return Reason.bitmapResample.reject();
    }
    // An opaque source stays opaque, which keeps HWUI on its faster opaque blit.
    scaled.setHasAlpha(b.hasAlpha());
    e = new Entry(scaled);
    e.used = frame;
    e.reused = repeated;
    SCALED.put(key, e);
    SEEN.remove(key);
    bytes += (long) w * h * 4;
    made++;
    return scaled;
  }

  /** Drops the copies drawn longest ago, but none drawn this frame, until [need] more bytes fit. */
  private static boolean makeRoom(long need) {
    java.util.List<Map.Entry<Key, Entry>> old = new java.util.ArrayList<>();
    for (Map.Entry<Key, Entry> e : SCALED.entrySet()) {
      if (e.getValue().used < frame) old.add(e);
    }
    old.sort(java.util.Comparator.comparingLong(e -> e.getValue().used));
    for (Map.Entry<Key, Entry> e : old) {
      if (bytes + need <= BUDGET_BYTES) break;
      drop(e.getKey());
    }
    return bytes + need <= BUDGET_BYTES;
  }

  private static void drop(Key key) {
    Entry e = SCALED.remove(key);
    bytes -= e.scaled.getByteCount();
    // A display list still drawing it keeps its own reference to the pixels.
    e.scaled.recycle();
  }

  /** [b] as a Metal texture, uploaded again when its pixels change; 0 if it cannot be. Main thread. */
  static long texture(Bitmap b) {
    if (b.isRecycled() || b.getConfig() != Bitmap.Config.ARGB_8888) return 0;
    Source s = source(b, b.getGenerationId());
    return s == null ? 0 : s.texture;
  }

  private static Source source(Bitmap b, int generation) {
    Integer id = System.identityHashCode(b);
    Source s = SOURCES.get(id);
    if (s != null && s.generation == generation) {
      s.used = frame;
      return s;
    }
    if (s != null) releaseSource(id);
    long need = (long) b.getWidth() * b.getHeight() * 4;
    if (sourceBytes + need > SOURCE_BUDGET_BYTES && !makeSourceRoom(need)) return null;
    GpuNative.ensureLoaded();
    long texture = GpuNative.newInput(b.getWidth(), b.getHeight());
    if (texture == 0) return null;
    synchronized (SCRATCH_LOCK) {
      ByteBuffer pixels = scratchFor(b.getByteCount());
      b.copyPixelsToBuffer(pixels);
      GpuNative.upload(texture, pixels, b.getRowBytes());
      pixels.clear();
    }
    s = new Source(texture, generation, need);
    s.used = frame;
    SOURCES.put(id, s);
    sourceBytes += need;
    return s;
  }

  private static void releaseSource(Integer id) {
    Source s = SOURCES.remove(id);
    GpuNative.releaseInput(s.texture);
    sourceBytes -= s.bytes;
  }

  /**
   * Releases the uploaded originals used longest ago until [need] more bytes fit, but none used in the last two
   * frames (a shader input may still be on the GPU, one frame ahead).
   */
  private static boolean makeSourceRoom(long need) {
    java.util.List<Map.Entry<Integer, Source>> old = new java.util.ArrayList<>();
    for (Map.Entry<Integer, Source> e : SOURCES.entrySet()) {
      if (e.getValue().used < frame - 2) old.add(e);
    }
    old.sort(java.util.Comparator.comparingLong(e -> e.getValue().used));
    for (Map.Entry<Integer, Source> e : old) {
      if (sourceBytes + need <= SOURCE_BUDGET_BYTES) break;
      releaseSource(e.getKey());
    }
    return sourceBytes + need <= SOURCE_BUDGET_BYTES;
  }

  private static final Object SCRATCH_LOCK = new Object();

  private static ByteBuffer scratchFor(int bytes) {
    lastScratchFrame = frame;
    if (scratch == null || scratch.capacity() < bytes) {
      ByteBuffer old = scratch;
      scratch = null;
      dev.apksim.DirectBuffers.free(old);
      scratch = ByteBuffer.allocateDirect(Math.max(bytes, 1 << 20)).order(ByteOrder.nativeOrder());
    }
    scratch.clear();
    return scratch;
  }

  private static ByteBuffer srcScratchFor(int bytes) {
    lastScratchFrame = frame;
    if (srcScratch == null || srcScratch.capacity() < bytes) {
      ByteBuffer old = srcScratch;
      srcScratch = null;
      dev.apksim.DirectBuffers.free(old);
      srcScratch = ByteBuffer.allocateDirect(Math.max(bytes, 1 << 20)).order(ByteOrder.nativeOrder());
    }
    srcScratch.clear();
    return srcScratch;
  }

  private static void freeScratch() {
    synchronized (SCRATCH_LOCK) {
      ByteBuffer oldScratch = scratch;
      scratch = null;
      dev.apksim.DirectBuffers.free(oldScratch);
      ByteBuffer oldSrc = srcScratch;
      srcScratch = null;
      dev.apksim.DirectBuffers.free(oldSrc);
    }
  }

  /** Once a frame, on the main thread: lets go of copies and sources no longer drawn. */
  static void tick() {
    frame++;
    if ((scratch != null || srcScratch != null) && frame - lastScratchFrame >= 2) freeScratch();
    release(frame - KEEP_FRAMES);
  }

  /** Lets go of copies and sources last drawn before frame {@code stale}. */
  private static void release(long stale) {
    if (SCALED.isEmpty() && SEEN.isEmpty() && DRAWN.isEmpty() && SOURCES.isEmpty()) return;
    for (Iterator<Map.Entry<Key, Entry>> i = SCALED.entrySet().iterator(); i.hasNext(); ) {
      Map.Entry<Key, Entry> copy = i.next();
      Entry e = copy.getValue();
      if (e.used >= stale) {
        if (e.reused || e.used >= frame - FIRST_FRAMES) continue;
        // Remember just the key until the old eviction deadline. Even a View invalidated infrequently
        // gets the fast blit again when it records the same pixels at the same size.
        SEEN.put(copy.getKey(), e.used + KEEP_FRAMES);
      }
      bytes -= e.scaled.getByteCount();
      e.scaled.recycle();
      i.remove();
    }
    SEEN.values().removeIf(until -> until < frame);
    DRAWN.values().removeIf(f -> f[1] < stale);
    for (Iterator<Source> i = SOURCES.values().iterator(); i.hasNext(); ) {
      Source s = i.next();
      if (s.used < stale) {
        GpuNative.releaseInput(s.texture);
        sourceBytes -= s.bytes;
        i.remove();
      }
    }
  }

  /**
   * The instance is idle or short of memory (Host): lets go of every copy and source not drawn in the current frame,
   * drops direct GPU scratch buffers, and drains pooled Metal render targets. Main thread only.
   */
  public static void trim() {
    TrackedRuntimeShader.trimIdle();
    release(frame);
    SEEN.clear();
    freeScratch();
    GpuNative.trimPools();
  }

  /** For the `shaders` command. */
  static String report() {
    return String.format("scaled bitmaps: cached=%d (%d MB) made=%d hits=%d sources=%d (%d MB); to HWUI: small=%d config=%s new=%d"
        + " budget=%d unaligned=%d", SCALED.size(), bytes >> 20, made, hits, SOURCES.size(), sourceBytes >> 20, Reason.bitmapSmall.count(),
        CONFIGS.isEmpty() ? "0" : CONFIGS.toString().replace(" ", ""), Reason.bitmapNew.count(),
        Reason.bitmapBudget.count() + Reason.bitmapSource.count(), Reason.bitmapUnaligned.count());
  }
}
