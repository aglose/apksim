package android.hardware.camera2.params;

import android.graphics.ImageFormat;
import android.graphics.PixelFormat;
import android.graphics.SurfaceTexture;
import android.media.ImageReader;
import android.media.MediaCodec;
import android.media.MediaRecorder;
import android.util.Range;
import android.util.Size;
import android.view.Surface;
import android.view.SurfaceHolder;

/** All supported outputs can run at the sensor's nominal 30 Hz. No input or high-speed streams. */
public final class StreamConfigurationMap {
  private final Size[] sizes;

  StreamConfigurationMap(int[] dimensions) {
    sizes = new Size[dimensions.length / 2];
    for (int i = 0; i < sizes.length; i++) sizes[i] = new Size(dimensions[i * 2], dimensions[i * 2 + 1]);
  }
  public int[] getOutputFormats() { return new int[]{ImageFormat.PRIVATE, ImageFormat.YUV_420_888, ImageFormat.JPEG, PixelFormat.RGBA_8888}; }
  public boolean isOutputSupportedFor(int format) {
    for (int f : getOutputFormats()) if (f == format) return true;
    return false;
  }
  public static boolean isOutputSupportedFor(Class<?> c) {
    return c == SurfaceTexture.class || c == SurfaceHolder.class || c == ImageReader.class ||
        c == MediaCodec.class || c == MediaRecorder.class;
  }
  public boolean isOutputSupportedFor(Surface s) { return s.isValid(); }
  public Size[] getOutputSizes(int format) { return isOutputSupportedFor(format) ? sizes.clone() : null; }
  public Size[] getOutputSizes(Class<?> type) { return isOutputSupportedFor(type) ? sizes.clone() : null; }
  public Size[] getHighResolutionOutputSizes(int format) { return null; }
  public long getOutputMinFrameDuration(int format, Size size) { return 33_333_333L; }
  public long getOutputMinFrameDuration(Class<?> type, Size size) { return 33_333_333L; }
  public long getOutputStallDuration(int format, Size size) { return 0; }
  public long getOutputStallDuration(Class<?> type, Size size) { return 0; }
  public int[] getInputFormats() { return new int[0]; }
  public Size[] getInputSizes(int format) { return null; }
  public Size[] getHighSpeedVideoSizes() { return new Size[0]; }
  public Range[] getHighSpeedVideoFpsRanges() { return new Range[0]; }
}
