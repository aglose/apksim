package dev.apksim.video;

import android.graphics.Bitmap;
import android.graphics.Matrix;
import dev.apksim.DirectBuffers;
import java.io.IOException;
import java.nio.ByteBuffer;

/** Single pictures out of a file, for MediaMetadataRetriever and video thumbnails: decoded from the key frame before. */
final class Frames {
  private Frames() {}

  /** Sample [index] of [t] (its picture), at most [maxW]x[maxH] when they are positive, upright; null if it cannot be decoded. */
  static Bitmap at(Mp4 file, Mp4.Track t, int index, int maxW, int maxH, boolean fit) throws IOException {
    int kind = switch (String.valueOf(t.mime)) {
      case "video/avc" -> VideoToolbox.CODEC_AVC;
      case "video/hevc" -> VideoToolbox.CODEC_HEVC;
      case "video/x-vnd.on2.vp9" -> VideoToolbox.CODEC_VP9;
      default -> -1;
    };
    if (kind < 0 || index < 0 || index >= t.count || !VideoToolbox.available()) return null;
    int from = index;
    while (from > 0 && !t.sync[from]) from--;
    long decoder = VideoToolbox.create(kind);
    if (decoder == 0) return null;
    long picture = 0;
    Input in = new Input();
    try {
      if (kind != VideoToolbox.CODEC_VP9) {
        for (byte[] csd : t.csd) in.feed(decoder, csd, Long.MIN_VALUE);
      }
      long[] id = new long[1];
      for (int i = from; i <= index; i++) {
        int r = in.feed(decoder, file.sample(t, i), i);
        if (!VideoToolbox.REORDERS && i == index && r > 0) picture = VideoToolbox.nativeTakePicture(decoder);
        if (VideoToolbox.REORDERS) picture = wanted(decoder, index, id, picture);
      }
      if (VideoToolbox.REORDERS && picture == 0) {
        VideoToolbox.nativeSend(decoder, null, 0, 0, Long.MIN_VALUE);
        picture = wanted(decoder, index, id, 0);
      }
      return picture == 0 ? null : bitmap(picture, t.rotation, maxW, maxH, fit);
    } finally {
      if (picture != 0) VideoToolbox.nativeReleasePicture(picture);
      VideoToolbox.destroy(decoder);
      DirectBuffers.free(in.buffer);
    }
  }

  /** Linux: takes out what the decoder has finished, keeping the picture of sample [index]. */
  private static long wanted(long decoder, int index, long[] id, long have) {
    long p;
    while ((p = VideoToolbox.nativeReceive(decoder, id)) != 0) {
      if (id[0] == index && have == 0) have = p;
      else VideoToolbox.nativeReleasePicture(p);
    }
    return have;
  }

  /** One buffer for all the samples up to a picture: a garbage collection is too late to give back one for each. */
  private static final class Input {
    ByteBuffer buffer;

    int feed(long decoder, byte[] data, long pts) {
      if (buffer == null || buffer.capacity() < data.length) {
        DirectBuffers.free(buffer);
        buffer = ByteBuffer.allocateDirect(Math.max(data.length, 64 << 10));
      }
      buffer.clear();
      buffer.put(data).flip();
      return VideoToolbox.REORDERS ? VideoToolbox.nativeSend(decoder, buffer, 0, data.length, pts)
          : VideoToolbox.nativeDecode(decoder, buffer, 0, data.length, new int[2]);
    }
  }

  private static Bitmap bitmap(long picture, int rotation, int maxW, int maxH, boolean fit) {
    int w = VideoToolbox.nativePictureWidth(picture), h = VideoToolbox.nativePictureHeight(picture);
    boolean side = rotation == 90 || rotation == 270;
    if (maxW > 0 && maxH > 0) {
      int boxW = side ? maxH : maxW, boxH = side ? maxW : maxH;
      // Scaled to fill the box on its tighter side, as getScaledFrameAtTime documents; a thumbnail is never scaled up.
      double k = Math.min(boxW / (double) w, boxH / (double) h);
      if (fit) k = Math.min(1, k);
      w = Math.max(1, (int) Math.round(w * k));
      h = Math.max(1, (int) Math.round(h * k));
    }
    if (w <= 0 || h <= 0) return null;
    ByteBuffer rgba = ByteBuffer.allocateDirect(w * h * 4);
    Bitmap b;
    try {
      if (!VideoToolbox.nativePictureToRgba(picture, w, h, rgba, VideoToolbox.BITMAP_BGRA)) return null;
      rgba.position(0).limit(w * h * 4);
      b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
      b.copyPixelsFromBuffer(rgba);
    } finally {
      DirectBuffers.free(rgba);
    }
    if (rotation == 0) return b;
    Matrix m = new Matrix();
    m.postRotate(rotation);
    return Bitmap.createBitmap(b, 0, 0, w, h, m, true);
  }
}
