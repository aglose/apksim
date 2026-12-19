package dev.apksim.video;

import android.graphics.Bitmap;
import android.graphics.Matrix;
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
    try {
      if (kind != VideoToolbox.CODEC_VP9) {
        for (byte[] csd : t.csd) feed(decoder, csd, Long.MIN_VALUE);
      }
      long[] id = new long[1];
      for (int i = from; i <= index; i++) {
        int r = feed(decoder, file.sample(t, i), i);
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

  private static int feed(long decoder, byte[] data, long pts) {
    ByteBuffer b = ByteBuffer.allocateDirect(data.length);
    b.put(data).flip();
    return VideoToolbox.REORDERS ? VideoToolbox.nativeSend(decoder, b, 0, data.length, pts)
        : VideoToolbox.nativeDecode(decoder, b, 0, data.length, new int[2]);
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
    if (!VideoToolbox.nativePictureToRgba(picture, w, h, rgba, VideoToolbox.BITMAP_BGRA)) return null;
    rgba.position(0).limit(w * h * 4);
    Bitmap b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
    b.copyPixelsFromBuffer(rgba);
    if (rotation == 0) return b;
    Matrix m = new Matrix();
    m.postRotate(rotation);
    return Bitmap.createBitmap(b, 0, 0, w, h, m, true);
  }
}
