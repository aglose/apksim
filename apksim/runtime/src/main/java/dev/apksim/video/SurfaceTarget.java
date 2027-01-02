package dev.apksim.video;

import android.graphics.Bitmap;
import android.graphics.SurfaceTexture;
import android.hardware.HardwareBuffer;
import android.media.ImageReader;
import android.view.Surface;
import android.view.SurfaceView;
import android.view.View;
import dev.apksim.camera.ShadowSimImageReader;
import java.lang.ref.WeakReference;
import java.nio.ByteBuffer;

/**
 * The consumer at the other end of a Surface, whoever draws into it (a Canvas, HWUI, native EGL, a codec, the camera):
 * an app's ImageReader, or a SurfaceTexture, which a TextureView, a SurfaceView or a window shows ({@link VideoSurfaces}), an encoder
 * takes ({@link InputSurface}) or the app reads itself (updateTexImage). Exactly one of the two is set.
 */
public record SurfaceTarget(ImageReader reader, SurfaceTexture texture) {

  /** [surface]'s consumer, or null for a Surface of another kind or one released. */
  public static SurfaceTarget of(Surface surface) {
    if (surface == null) return null;
    ImageReader reader = ShadowSimImageReader.readerOf(surface);
    if (reader != null) return new SurfaceTarget(reader, null);
    if (surface instanceof ShadowSimMediaSync.Input) return null;
    SurfaceTexture texture = ShadowSimSurface.textureOf(surface);
    if (texture == null) texture = VideoSurfaces.textureOf(surface);
    return texture == null ? null : new SurfaceTarget(null, texture);
  }

  /**
   * What a codec, a MediaSync or a camera keeps of the Surface it was given. The app may release that, or return it through a
   * Parcel, and on a device they draw on, with a reference of their own to the buffer queue. It is none to the consumer, which
   * ends the queue when it is closed or garbage.
   */
  public static final class Producer {
    private final Surface surface;
    private WeakReference<ImageReader> reader;
    private WeakReference<SurfaceTexture> texture;

    /** [surface] may have no consumer yet, such as a SurfaceView's before it is laid out: it has the first one found. */
    public Producer(Surface surface) {
      this.surface = surface;
      target();
    }

    /** The consumer, or null while there is none and when it is garbage. */
    public synchronized SurfaceTarget target() {
      if (reader != null) return reader.get() instanceof ImageReader r ? new SurfaceTarget(r, null) : null;
      if (texture != null) return texture.get() instanceof SurfaceTexture t ? new SurfaceTarget(null, t) : null;
      SurfaceTarget found = of(surface);
      if (found == null) return null;
      if (found.reader != null) reader = new WeakReference<>(found.reader);
      else texture = new WeakReference<>(found.texture);
      return found;
    }
  }

  /** The view that shows what is drawn, or null. */
  public View view() {
    return VideoSurfaces.viewOf(texture);
  }

  /**
   * The size of the buffers a producer draws, {width, height}: the ImageReader's, or what the app fixed
   * (SurfaceTexture.setDefaultBufferSize, SurfaceHolder.setFixedSize), else the size of the view showing it; 1x1 with
   * neither, as a SurfaceTexture's default.
   */
  public int[] size() {
    if (reader != null) return new int[] {reader.getWidth(), reader.getHeight()};
    int[] size = VideoSurfaces.bufferSize(texture);
    if (size == null) size = VideoSurfaces.viewSize(texture);
    if (size == null) size = ShadowSimSurfaceTexture.defaultSize(texture);
    return size == null ? new int[] {1, 1} : size;
  }

  /** Whether anything still takes frames. */
  public boolean open() {
    return reader != null ? ShadowSimImageReader.open(reader) : view() != null || ShadowSimSurfaceTexture.open(texture);
  }

  /** A detached taken window must never acquire a standalone SurfaceTexture's default buffer. */
  public boolean disconnectedWindow() {
    return ShadowSimSurfaceTexture.isWindow(texture) && view() == null;
  }

  /** Whether a Canvas can draw into its buffers: not into a reader's YUV or JPEG ones. */
  boolean drawable() {
    return reader == null || ShadowSimImageReader.drawable(reader);
  }

  /** Whether the buffers have no alpha: an opaque SurfaceView's (RGBX_8888) or window's ({@link TakenSurface}). */
  public boolean opaque() {
    View view = view();
    if (view instanceof SurfaceView v) return !ShadowSimSurfaceView.translucent(v);
    TakenSurface window = VideoSurfaces.windowOf(texture);
    return window != null && window.opaque();
  }

  /**
   * One frame, the size of the buffers or not. The Bitmap is the target's to keep only if a view shows it
   * ({@link #keeps}); the others get a copy. [timestamp]: nanoseconds, or {@link InputSurface#NOW}.
   */
  public void post(Bitmap picture, long timestamp) {
    if (reader != null) {
      ShadowSimImageReader.offer(reader, picture, timestamp == InputSurface.NOW ? System.nanoTime() : timestamp);
      return;
    }
    if (keeps() && picture.hasAlpha() == opaque()) picture.setHasAlpha(!opaque());
    VideoSurfaces.publish(texture, picture, timestamp);
  }

  /** A copy of [width] x [height] pixels in a Bitmap's byte order as one frame, for a target that is no view's. */
  public void post(ByteBuffer pixels, int width, int height, long timestamp) {
    InputSurface input = InputSurface.of(texture);
    if (input != null) {
      Bitmap picture = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
      picture.copyPixelsFromBuffer(pixels.duplicate());
      input.picture(picture, timestamp);
      picture.recycle();
      return;
    }
    post(frame(pixels, width, height), timestamp);
  }

  /** Copies [width] x [height] pixels in a Bitmap's byte order into a GraphicFrame with this target's usage flags. */
  GraphicFrame frame(ByteBuffer pixels, int width, int height) {
    return GraphicFrame.of(pixels, width, height,
        reader != null ? ShadowSimImageReader.usage(reader) : HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE);
  }

  /** Delivers an already-copied [frame] to this non-view, non-encoder target and notifies its listener. */
  void post(GraphicFrame frame, long timestamp) {
    if (timestamp == InputSurface.NOW) timestamp = System.nanoTime();
    if (reader != null) ShadowSimImageReader.offer(reader, frame, timestamp);
    else VideoSurfaces.queue(texture, frame, timestamp);
  }

  /** Whether {@link #post} keeps the Bitmap it is given, so the next frame needs another. */
  public boolean keeps() {
    return view() != null;
  }
}
