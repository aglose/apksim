package dev.apksim.video;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.graphics.Bitmap;
import android.graphics.FrameInfo;
import android.graphics.HardwareRenderer;
import android.media.Image;
import android.media.ImageReader;
import android.view.Surface;
import dev.apksim.camera.ShadowSimImageReader;
import java.nio.ByteBuffer;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowNativeHardwareRenderer;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;

/**
 * HWUI drawing into a Surface with a consumer ({@link SurfaceTarget}): an app's own HardwareRenderer, and
 * Surface.lockHardwareCanvas, which is one. HWUI here draws only into Robolectric's native ImageReader, which keeps
 * one picture and tells nobody, so such a renderer draws into one of those and every frame goes on to the consumer.
 * A view keeps the picture it shows, so its frames take turns in a {@link PicturePool}.
 * Any other Surface (what apksim draws its windows into) is the renderer's own, as before.
 */
@Implements(value = HardwareRenderer.class, minSdk = 29, isInAndroidSdk = false, callNativeMethodsByDefault = true)
public class ShadowSimHardwareRenderer extends ShadowNativeHardwareRenderer {
  private static final int NOT_DRAWN = HardwareRenderer.SYNC_LOST_SURFACE_REWARD_IF_FOUND
      | HardwareRenderer.SYNC_CONTEXT_IS_STOPPED | HardwareRenderer.SYNC_FRAME_DROPPED;

  @RealObject private HardwareRenderer real;
  private SurfaceTarget target;
  private ImageReader raster;
  private final PicturePool pictures = new PicturePool();

  @Implementation
  protected void setSurface(Surface surface, boolean discardBuffer) {
    SurfaceTarget t = surface == null || !surface.isValid() ? null : SurfaceTarget.of(surface);
    if (t == null) {
      reflector(HardwareRendererReflector.class, real).setSurface(surface, discardBuffer);
      close();
      return;
    }
    if (t.disconnectedWindow()) throw new IllegalArgumentException("HWUI on a disconnected window");
    if (!t.drawable()) throw new IllegalArgumentException("HWUI on an ImageReader's YUV or JPEG buffers");
    ImageReader old = raster;
    raster(t.size());
    if (!t.equals(target)) pictures.retire();
    target = t;
    if (old != null && old != raster) old.close();
  }

  /** The renderer draws into a picture of this size from now on. */
  private void raster(int[] size) {
    if (raster != null && raster.getWidth() == size[0] && raster.getHeight() == size[1]) return;
    raster = ShadowSimImageReader.raster(size[0], size[1], 2);
    reflector(HardwareRendererReflector.class, real).setSurface(raster.getSurface(), true);
  }

  private void close() {
    target = null;
    pictures.retire();
    if (raster != null) raster.close();
    raster = null;
  }

  @Override
  @Implementation
  protected int syncAndDrawFrame(FrameInfo frameInfo) {
    SurfaceTarget t = target;
    if (t == null) return super.syncAndDrawFrame(frameInfo);
    if (t.disconnectedWindow()) return HardwareRenderer.SYNC_LOST_SURFACE_REWARD_IF_FOUND;
    InputSurface input = InputSurface.of(t.texture());
    if (input != null) input.awaitRoom();
    ImageReader old = raster;
    raster(t.size());
    if (old != raster) old.close();
    int result = super.syncAndDrawFrame(frameInfo);
    if ((result & NOT_DRAWN) != 0) return result;
    Image image = raster.acquireNextImage();
    if (image == null) return result;
    try {
      int w = image.getWidth(), h = image.getHeight();
      Image.Plane plane = image.getPlanes()[0];
      ByteBuffer pixels = packed(plane.getBuffer(), plane.getRowStride(), w * 4, h);
      if (t.keeps()) {
        Bitmap picture = pictures.spare(w, h);
        picture.copyPixelsFromBuffer(pixels);
        t.post(picture, InputSurface.NOW);
      } else {
        t.post(pixels, w, h, InputSurface.NOW);
      }
    } finally {
      image.close();
    }
    return result;
  }

  private static ByteBuffer packed(ByteBuffer rows, int stride, int bytes, int h) {
    if (stride == bytes) return rows;
    ByteBuffer out = ByteBuffer.allocate(bytes * h);
    for (int y = 0; y < h; y++) out.put(rows.duplicate().position(y * stride).limit(y * stride + bytes));
    return out.flip();
  }

  @Implementation
  protected void destroy() {
    reflector(HardwareRendererReflector.class, real).destroy();
    if (target != null) close();
  }

  @ForType(HardwareRenderer.class)
  interface HardwareRendererReflector {
    @Direct
    void setSurface(Surface surface, boolean discardBuffer);

    @Direct
    void destroy();
  }
}
