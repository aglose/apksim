package dev.apksim.video;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.graphics.Bitmap;
import android.graphics.ColorSpace;
import android.hardware.HardwareBuffer;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowNativeBitmap;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;

/**
 * Bitmaps made of a HardwareBuffer and back ({@link ShadowSimHardwareBuffer}), which Robolectric's native runtime
 * answers with null. Both ways copy, where a device's share the buffer: a buffer drawn into after the Bitmap was made
 * of it does not change the Bitmap. There is no Config.HARDWARE in that runtime (a copy asked for in it is an immutable
 * ARGB_8888 one), so neither is one here, and any immutable Bitmap has a HardwareBuffer.
 */
@Implements(value = Bitmap.class, minSdk = 26, isInAndroidSdk = false, callNativeMethodsByDefault = true)
public class ShadowSimBitmap extends ShadowNativeBitmap {
  @RealObject private Bitmap real;

  @Implementation
  protected static Bitmap wrapHardwareBuffer(HardwareBuffer buffer, ColorSpace colorSpace) {
    long usage = buffer.getUsage();
    if ((usage & HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE) == 0) {
      throw new IllegalArgumentException("usage flags must contain USAGE_GPU_SAMPLED_IMAGE.");
    }
    if ((usage & HardwareBuffer.USAGE_PROTECTED_CONTENT) != 0) {
      throw new IllegalArgumentException("Bitmap is not compatible with protected buffers");
    }
    GraphicFrame frame = ShadowSimHardwareBuffer.frame(buffer);
    Bitmap copy = frame == null ? null : frame.bitmap();
    if (copy == null) return null;
    if (colorSpace != null && copy.getConfig() != Bitmap.Config.RGBA_F16) copy.setColorSpace(colorSpace);
    reflector(BitmapReflector.class, copy).setImmutable();
    return copy;
  }

  @Implementation
  protected HardwareBuffer getHardwareBuffer() {
    if (real.isRecycled() || real.isMutable()) {
      return reflector(BitmapReflector.class, real).getHardwareBuffer();
    }
    GraphicFrame frame = GraphicFrame.of(real, HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE);
    try {
      return frame.toHardwareBuffer();
    } finally {
      frame.release();
    }
  }

  @ForType(Bitmap.class)
  interface BitmapReflector {
    @Direct
    HardwareBuffer getHardwareBuffer();

    void setImmutable();
  }
}
