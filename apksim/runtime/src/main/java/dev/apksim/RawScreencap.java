package dev.apksim;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * An adb-only shot --display. Host can return the raw bytes with the command's answer instead of writing a PNG.
 * Only the requesting shell owns the copy once Pending.await returns, even if the display has changed size since.
 */
final class RawScreencap extends Control.Pending {
  byte[] bytes;

  RawScreencap(String path) {
    super(new String[] {"shot", "--display", path});
  }

  /** Width, height, format (RGBA_8888) and dataspace followed by tightly packed pixels. */
  static ByteBuffer buffer(int w, int h) {
    return ByteBuffer.allocate(16 + w * h * 4).order(ByteOrder.LITTLE_ENDIAN).putInt(w).putInt(h).putInt(1).putInt(0);
  }

  /** The renderer owns pixels. Leave its contents and position alone. */
  void copy(ByteBuffer pixels, int w, int h, boolean bgra) {
    if (pixels.limit() != w * h * 4) return;
    // The frame is premultiplied. Leave any unpremultiplication (and its rounding) to the usual PNG path.
    // Check before allocating so the fallback never needs an extra screen-sized array.
    for (int i = 3; i < pixels.limit(); i += 4) {
      if (pixels.get(i) != (byte) 255) return;
    }
    byte[] out = buffer(w, h).array();
    pixels.get(0, out, 16, out.length - 16);
    if (bgra) {
      for (int i = 16; i < out.length; i += 4) {
        byte b = out[i];
        out[i] = out[i + 2];
        out[i + 2] = b;
      }
    }
    bytes = out;
  }
}
