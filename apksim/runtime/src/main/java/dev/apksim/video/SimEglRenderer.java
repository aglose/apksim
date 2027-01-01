package dev.apksim.video;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.SurfaceTexture;
import android.view.Surface;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;
import org.webrtc.EglBase;
import org.webrtc.EglRenderer;
import org.webrtc.EglThread;
import org.webrtc.RendererCommon;
import org.webrtc.VideoFrame;
import org.webrtc.VideoFrameDrawer;

/**
 * libwebrtc's renderer without GLES: each frame becomes a Bitmap for its {@link SurfaceTarget}: a TextureView, a SurfaceView
 * (libwebrtc's own SurfaceViewRenderer), an encoder, or an ImageReader or SurfaceTexture the app reads itself (Flutter's
 * flutter_webrtc). As the GL renderer does, for every
 * target: a frame is turned clockwise by its rotation, cut around its middle to the layout's aspect ratio if one was
 * set, mirrored as it is then seen, and stretched to the target. Apps get this class wherever they create or extend an
 * EglRenderer (see MethodTranslator).
 */
public class SimEglRenderer extends EglRenderer {
  /** Pictures in rotation: one being filled, one published, and one the render thread may still be reading. */
  private static final int POOL = 3;
  private static final Paint FILTER = new Paint(Paint.FILTER_BITMAP_FLAG);

  private final Object lock = new Object();
  private final Bitmap[] pool = new Bitmap[POOL];
  private int next;
  /** Held while a frame is drawn. What it guards: the two below and the pool. */
  private final Object drawing = new Object();
  private ByteBuffer rgba;
  /** A picture before it is turned, mirrored or scaled. */
  private Bitmap unturned;
  /** A frame of ours is on the view (decode thread only): `video blank` takes it off. */
  private boolean shown;
  private SurfaceTarget surface;
  private boolean mirror;
  private boolean mirrorVertically;
  /** Width over height of what the target shows, or 0: the frame's own. */
  private float layoutAspectRatio;
  private volatile boolean usePresentationTimeStamp;
  private final List<Object[]> listeners = new ArrayList<>();

  public SimEglRenderer(String name) {
    super(name);
  }

  public SimEglRenderer(String name, VideoFrameDrawer videoFrameDrawer) {
    super(name, videoFrameDrawer);
  }

  @Override
  public void init(EglBase.Context sharedContext, int[] configAttributes, RendererCommon.GlDrawer drawer) {}

  @Override
  public void init(EglBase.Context sharedContext, int[] configAttributes, RendererCommon.GlDrawer drawer, boolean usePresentationTimeStamp) {
    this.usePresentationTimeStamp = usePresentationTimeStamp;
  }

  @Override
  public void init(EglThread eglThread, RendererCommon.GlDrawer drawer, boolean usePresentationTimeStamp) {
    this.usePresentationTimeStamp = usePresentationTimeStamp;
  }

  @Override
  public void createEglSurface(SurfaceTexture surfaceTexture) {
    drawInto(surfaceTexture == null ? null : new SurfaceTarget(null, surfaceTexture));
  }

  /** A SurfaceView's (SurfaceViewRenderer), one an app made from a SurfaceTexture, an ImageReader's or an encoder's. */
  @Override
  public void createEglSurface(Surface s) {
    drawInto(SurfaceTarget.of(s));
  }

  /** Not by way of the other overload, which an app's subclass may have overridden to call this one: the original's do not meet. */
  private void drawInto(SurfaceTarget target) {
    synchronized (lock) {
      surface = target;
    }
  }

  @Override
  public void releaseEglSurface(Runnable completionCallback) {
    synchronized (lock) {
      surface = null;
    }
    synchronized (drawing) {}  // as on the original's render thread: a frame being drawn is on the Surface first, then it is the app's
    if (completionCallback != null) completionCallback.run();
  }

  @Override
  public void release() {
    synchronized (lock) {
      surface = null;
      listeners.clear();
    }
    synchronized (drawing) {
      if (unturned != null) unturned.recycle();
      unturned = null;
    }
  }

  @Override
  public void printStackTrace() {}

  @Override
  public void setMirror(boolean mirror) {
    synchronized (lock) {
      this.mirror = mirror;
    }
  }

  @Override
  public void setMirrorVertically(boolean mirrorVertically) {
    synchronized (lock) {
      this.mirrorVertically = mirrorVertically;
    }
  }

  @Override
  public void setLayoutAspectRatio(float layoutAspectRatio) {
    synchronized (lock) {
      this.layoutAspectRatio = layoutAspectRatio;
    }
  }

  @Override
  public void setFpsReduction(float fps) {}

  @Override
  public void disableFpsReduction() {}

  @Override
  public void pauseVideo() {}

  @Override
  public void addFrameListener(FrameListener listener, float scale) {
    addFrameListener(listener, scale, null, false);
  }

  @Override
  public void addFrameListener(FrameListener listener, float scale, RendererCommon.GlDrawer drawerParam) {
    addFrameListener(listener, scale, drawerParam, false);
  }

  @Override
  public void addFrameListener(FrameListener listener, float scale, RendererCommon.GlDrawer drawerParam, boolean applyFpsReduction) {
    synchronized (lock) {
      listeners.add(new Object[] {listener, scale});
    }
  }

  @Override
  public void removeFrameListener(FrameListener listener) {
    synchronized (lock) {
      listeners.removeIf(l -> l[0] == listener);
    }
  }

  @Override
  public void onFrame(VideoFrame frame) {
    SurfaceTarget target;
    List<Object[]> waiting;
    boolean mirrored;
    boolean flipped;
    float aspect;
    synchronized (lock) {
      mirrored = mirror;
      flipped = mirrorVertically;
      aspect = layoutAspectRatio;
      target = surface;
      waiting = listeners.isEmpty() ? List.of() : new ArrayList<>(listeners);
      listeners.clear();
    }
    if (target == null && waiting.isEmpty()) return;  // No surface: dropped, as the GL renderer does.
    // --video blank (Features): nothing drawn, so no conversion either. A frame the app asked for (a listener) is
    // still converted for it, but not drawn: the view stays empty.
    if (dev.apksim.Features.video() == dev.apksim.Features.Video.BLANK) {
      VideoSurfaces.webrtcBlank.incrementAndGet();
      // Switched to blank while frames were drawn (`video blank`): the last one comes off the view, once.
      if (target != null && shown) {
        shown = false;
        if (target.keeps()) VideoSurfaces.publish(target.texture(), null);
      }
      if (waiting.isEmpty()) return;
      target = null;
    }
    int rotation = Math.floorMod(frame.getRotation(), 360);
    for (Object[] l : waiting) ((FrameListener) l[0]).onFrame(whole(frame.getBuffer(), rotation, (Float) l[1], mirrored, flipped));
    if (target == null) return;
    synchronized (drawing) {
      synchronized (lock) {
        if (surface != target) return;  // released since
      }
      InputSurface encoder = target.texture() == null ? null : InputSurface.of(target.texture());
      if (encoder != null && !encoder.room()) return;  // nobody takes its packets: the original waits in its swap, and drops what comes meanwhile
      boolean exact = readByApp(target);
      int[] size = exact ? target.size() : VideoSurfaces.viewSize(target.texture());
      Bitmap picture = picture(frame.getBuffer(), rotation, mirrored, flipped, aspect, size, exact);
      target.post(picture, usePresentationTimeStamp ? frame.getTimestampNs() : InputSurface.NOW);
      shown = true;
    }
  }

  /** Whether the app itself takes the frames, which then have the size of the target's buffers: no view or encoder scales them. */
  private static boolean readByApp(SurfaceTarget target) {
    return target.reader() != null || target.view() == null && InputSurface.of(target.texture()) == null;
  }

  /**
   * What a target of [view] (null: not known) shows of [source], in a pooled Bitmap. No larger than the view: scaled down
   * before converting, with libyuv on this (the decode) thread, as drawing a 4K picture into a phone-sized view cost
   * the raster thread ~50 ms a frame. A smaller one the view scales up, or this does if the Bitmap must be [exact]ly as large.
   */
  private Bitmap picture(VideoFrame.Buffer source, int rotation, boolean mirrored, boolean flipped, float aspect, int[] view, boolean exact) {
    boolean onItsSide = rotation % 180 != 0;
    int w = source.getWidth();
    int h = source.getHeight();
    // The part that has the layout's shape, in the buffer's own directions, at even places as its colours are.
    int partW = w;
    int partH = h;
    if (aspect > 0) {
      float across = onItsSide ? 1 / aspect : aspect;
      if (w > h * across) partW = Math.min(w, Math.max(2, Math.round(h * across / 2) * 2));
      else partH = Math.min(h, Math.max(2, Math.round(w / across / 2) * 2));
    }
    int mostW = view == null ? partW : onItsSide ? view[1] : view[0];
    int mostH = view == null ? partH : onItsSide ? view[0] : view[1];
    int toW = partW;
    int toH = partH;
    if (partW > mostW || partH > mostH) {
      toW = Math.max(2, Math.min(partW, mostW) & ~1);
      toH = Math.max(2, Math.min(partH, mostH) & ~1);
    }
    boolean asItIs = partW == w && partH == h && toW == w && toH == h;
    VideoFrame.Buffer part = asItIs ? null
        : source.cropAndScale((w - partW) / 2 & ~1, (h - partH) / 2 & ~1, partW, partH, toW, toH);
    try {
      convert(part != null ? part : source);
    } finally {
      if (part != null) part.release();
    }
    Bitmap picture = exact ? nextPicture(view[0], view[1]) : onItsSide ? nextPicture(toH, toW) : nextPicture(toW, toH);
    if (rotation == 0 && !mirrored && !flipped && picture.getWidth() == toW && picture.getHeight() == toH) picture.copyPixelsFromBuffer(rgba);
    else turn(toW, toH, rotation, mirrored, flipped, picture);
    return picture;
  }

  /** What a FrameListener gets: all of the frame, turned and mirrored but not cut, [scale] times its size (null: no pixel). */
  private Bitmap whole(VideoFrame.Buffer source, int rotation, float scale, boolean mirrored, boolean flipped) {
    int w = source.getWidth();
    int h = source.getHeight();
    boolean onItsSide = rotation % 180 != 0;
    int toW = (int) (scale * (onItsSide ? h : w));
    int toH = (int) (scale * (onItsSide ? w : h));
    if (toW <= 0 || toH <= 0) return null;
    Bitmap to = Bitmap.createBitmap(toW, toH, Bitmap.Config.ARGB_8888);
    synchronized (drawing) {
      convert(source);
      turn(w, h, rotation, mirrored, flipped, to);
    }
    return to;
  }

  /** [source]'s pixels into {@link #rgba}, at its size. Caller holds {@link #drawing}. */
  private void convert(VideoFrame.Buffer source) {
    VideoFrame.I420Buffer i420 = source.toI420();
    try {
      int w = i420.getWidth();
      int h = i420.getHeight();
      if (rgba == null || rgba.capacity() < w * h * 4) rgba = ByteBuffer.allocateDirect(w * h * 4);
      rgba.clear();
      VideoToolbox.i420ToRgba(i420.getDataY(), i420.getStrideY(), i420.getDataU(), i420.getStrideU(),
          i420.getDataV(), i420.getStrideV(), w, h, rgba, VideoToolbox.BITMAP_BGRA);
      rgba.limit(w * h * 4);
    } finally {
      i420.release();
    }
  }

  /**
   * {@link #rgba}, [w] x [h], into the whole of [to]: turned [rotation] degrees clockwise, then mirrored left to right
   * and [flipped] top to bottom as it is then seen. Caller holds {@link #drawing}.
   */
  private void turn(int w, int h, int rotation, boolean mirrored, boolean flipped, Bitmap to) {
    if (unturned == null || unturned.getWidth() != w || unturned.getHeight() != h) {
      if (unturned != null) unturned.recycle();
      unturned = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
      unturned.setHasAlpha(false);  // so that it replaces what [to] had, by Skia's fast way (ShadowSimMediaCodec's turn)
    }
    unturned.copyPixelsFromBuffer(rgba);
    boolean onItsSide = rotation % 180 != 0;
    float acrossX = to.getWidth() / (float) (onItsSide ? h : w);
    float acrossY = to.getHeight() / (float) (onItsSide ? w : h);
    Matrix m = new Matrix();
    m.postTranslate(-w / 2f, -h / 2f);
    m.postRotate(rotation);
    m.postScale(mirrored ? -acrossX : acrossX, flipped ? -acrossY : acrossY);
    m.postTranslate(to.getWidth() / 2f, to.getHeight() / 2f);
    new Canvas(to).drawBitmap(unturned, m, acrossX == 1 && acrossY == 1 ? null : FILTER);
  }

  private Bitmap nextPicture(int w, int h) {
    Bitmap b = pool[next];
    if (b == null || b.getWidth() != w || b.getHeight() != h) {
      b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
      pool[next] = b;
    }
    next = (next + 1) % POOL;
    return b;
  }

  @Override
  public void clearImage() {
    clearImage(0, 0, 0, 0);  // this way round, as the original: a subclass may override this one to clear to a colour
  }

  @Override
  public void clearImage(float r, float g, float b, float a) {
    SurfaceTarget target;
    synchronized (lock) {
      target = surface;
    }
    if (target == null) return;
    synchronized (drawing) {  // after a frame being drawn
      if (!readByApp(target)) {
        VideoSurfaces.publish(target.texture(), null);
        return;
      }
      int[] size = target.size();
      Bitmap clear = Bitmap.createBitmap(size[0], size[1], Bitmap.Config.ARGB_8888);
      clear.eraseColor(Color.argb(a, r, g, b));
      target.post(clear, InputSurface.NOW);
      clear.recycle();
    }
  }
}
