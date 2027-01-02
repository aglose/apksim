package dev.apksim;

import android.graphics.Bitmap;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;

/** Copy just the crop under the frame lock. Scale and encode after releasing it. */
final class WebpShot {
  final WebpRegion region;
  byte[] pixels;

  WebpShot(String[] args) {
    region = WebpRegion.parse(args);
  }

  /** Called under the renderer's frame lock. Absolute reads leave the shared plane's cursor alone. */
  void copy(ByteBuffer frame, int w, int h) {
    region.checkBounds(w, h);
    if (frame.limit() != (long) w * h * 4) return;
    int row = region.width() * 4;
    pixels = new byte[row * region.height()];
    int offset = (region.y() * w + region.x()) * 4;
    if (w == region.width()) {
      frame.get(offset, pixels, 0, pixels.length);
    } else {
      for (int i = 0; i < region.height(); i++) {
        frame.get(offset + i * w * 4, pixels, i * row, row);
      }
    }
  }

  /** Same native pixel order and premultiplied alpha as Host.saveFrame. */
  private byte[] encode() {
    Bitmap crop = Bitmap.createBitmap(region.width(), region.height(), Bitmap.Config.ARGB_8888);
    Bitmap scaled = crop;
    try {
      crop.copyPixelsFromBuffer(ByteBuffer.wrap(pixels));
      pixels = null;
      if (region.outWidth() != region.width()) {
        scaled = Bitmap.createScaledBitmap(crop, region.outWidth(), region.outHeight(), true);
      }
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      if (!scaled.compress(Bitmap.CompressFormat.WEBP_LOSSY, region.quality(), out)) return null;
      return out.toByteArray();
    } finally {
      if (scaled != crop) scaled.recycle();
      crop.recycle();
    }
  }

  String answer() {
    if (pixels == null) return Answers.failed("error: no readable frame");
    return region.answer(encode());
  }
}
