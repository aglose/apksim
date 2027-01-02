package dev.apksim;

import android.graphics.Bitmap;
import dev.apksim.video.H264Encoder;
import dev.apksim.video.VideoEncoder;
import dev.apksim.video.Vp9Encoder;
import java.io.OutputStream;
import java.nio.ByteBuffer;

/** What {@link FrameStream} needs of the default engine: Android's own JPEG and PNG encoders, the Host and its window. */
final class StreamEngine implements FrameStream.Engine {
  static void install() {
    if (FrameStream.engine == null) FrameStream.engine = new StreamEngine();
  }

  @Override
  public boolean works(String codec) {
    return codec.equals("vp9") ? Vp9Encoder.works() : H264Encoder.works();
  }

  @Override
  public VideoEncoder open(String codec, int w, int h, int kbps) {
    return codec.equals("vp9") ? Vp9Encoder.open(w, h, kbps) : H264Encoder.open(w, h, kbps);
  }

  @Override
  public FrameStream.Pictures pictures() {
    return new FrameStream.Pictures() {
      private Bitmap bitmap;

      @Override
      public void jpeg(byte[] bgra, int w, int h, int quality, OutputStream out) {
        if (bitmap == null || bitmap.getWidth() != w || bitmap.getHeight() != h) {
          close();
          bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        }
        bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(bgra, 0, w * h * 4));
        bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out);
      }

      @Override
      public void close() {
        if (bitmap != null) bitmap.recycle();
        bitmap = null;
      }
    };
  }

  /** A bitmap for each still (they are seconds apart): its native pixels go at once, not when HotSpot collects. */
  @Override
  public void png(byte[] bgra, int w, int h, OutputStream out) {
    Bitmap bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
    try {
      bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(bgra, 0, w * h * 4));
      bitmap.setHasAlpha(false);
      bitmap.compress(Bitmap.CompressFormat.PNG, 100, out);
    } finally {
      bitmap.recycle();
    }
  }

  @Override
  public boolean round() {
    return Device.peek().watch();
  }

  @Override
  public void redraw() {
    Control.submit(new Control.Pending(new String[] {"redraw"}));
  }

  @Override
  public void streaming(boolean now) {
    SimWindow.closeHides(now);
  }

  @Override
  public void barsWanted() {
    StreamBars.invalidate();
  }

  /**
   * Linux: this thread's nice value raised to 10, so that on a container's one or two cores a still being encoded
   * (~30-45 ms of CPU) gives way to the next motion frame rather than sharing the core with it. With one core and a
   * tap just as a still's encode starts, the slowest tap-to-frame of 60 was 50 ms with stills at the default
   * priority (16 ms without stills), 15 ms with this. On Linux the nice value is a thread's own (setpriority on the
   * calling thread); the Mac's would be the whole process's, and there the threads a person waits for are raised
   * instead (ThreadQos).
   */
  @Override
  public void lowerPriority() {
    if (HostOs.MAC) return;
    try {
      java.lang.foreign.Linker l = java.lang.foreign.Linker.nativeLinker();
      java.lang.invoke.MethodHandle set = l.downcallHandle(l.defaultLookup().find("setpriority").orElseThrow(),
          java.lang.foreign.FunctionDescriptor.of(java.lang.foreign.ValueLayout.JAVA_INT,
              java.lang.foreign.ValueLayout.JAVA_INT, java.lang.foreign.ValueLayout.JAVA_INT,
              java.lang.foreign.ValueLayout.JAVA_INT));
      int unused = (int) set.invokeExact(0, 0, 10);  // PRIO_PROCESS, the calling thread
    } catch (Throwable e) {
      // left at the default priority
    }
  }
}
