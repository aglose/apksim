package dev.apksim.video;

/**
 * Real-time video encoder for `apksim serve`'s frame stream ({@link H264Encoder} or {@link Vp9Encoder}). Each
 * {@link #encode} call returns {@code [keyframe flag (1 or 0)] + encoded frame}, with no frame reordering.
 */
public interface VideoEncoder extends AutoCloseable {
  int width();

  int height();

  /** Updates the encoder's target bit rate in place (no keyframe), returning false if it must be reopened. */
  boolean setBitrate(int kbps);

  /**
   * Encodes a frame (Bitmap memory order, rows of stride bytes) presented at micros. An empty array when the encoder
   * skipped it to stay within its bit rate (VideoToolbox does): the stream goes on from the frame before, so the
   * encoder must be kept. A new one would start with a keyframe, which takes more of the bit rate still. Null on failure.
   */
  byte[] encode(byte[] pixels, int stride, long micros, boolean key);

  @Override
  void close();
}
