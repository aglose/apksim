package dev.apksim.art;

import java.awt.*;
import java.awt.image.BufferedImage;
import java.util.Locale;

/** An upright scene. Sensor buffers rotate away from the display, previews are composed back into it. */
record CameraFrames(String source, BufferedImage image, Color solid) {
  static final CameraFrames PATTERN = new CameraFrames("pattern", null, null);
  private static final int[] BARS = {0xc0c0c0, 0xc0c000, 0x00c0c0, 0x00c000, 0xc000c0, 0xc00000, 0x0000c0};

  Bitmaps.Pixels render(int width, int height, int turn, boolean mirror, long frame) {
    Bitmaps.Pixels picture = new Bitmaps.Pixels(width, height);
    Graphics2D g = picture.createGraphics();
    try {
      if (mirror) { g.translate(width, 0); g.scale(-1, 1); }
      switch (turn) {
        case 90 -> g.translate(width, 0);
        case 180 -> g.translate(width, height);
        case 270 -> g.translate(0, height);
      }
      g.rotate(Math.toRadians(turn));
      boolean side = turn % 180 != 0;
      int w = side ? height : width, h = side ? width : height;
      g.setColor(solid == null ? Color.BLACK : solid);
      g.fillRect(0, 0, w, h);
      if (image != null) {
        double scale = Math.max((double) w / image.getWidth(), (double) h / image.getHeight());
        int dw = (int) Math.ceil(scale * image.getWidth()), dh = (int) Math.ceil(scale * image.getHeight());
        g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
        g.drawImage(image, (w - dw) / 2, (h - dh) / 2, dw, dh, null);
      } else if (solid == null) pattern(g, w, h, frame);
      return picture;
    } finally { g.dispose(); }
  }

  private static void pattern(Graphics2D g, int w, int h, long frame) {
    int bar = (w + BARS.length - 1) / BARS.length;
    for (int i = 0; i < BARS.length; i++) {
      g.setColor(new Color(BARS[i]));
      g.fillRect(i * bar, 0, bar, h);
    }
    int sweep = Math.max(8, w / 16);
    g.setColor(Color.WHITE);
    g.fillRect((int) (frame * (w + sweep) / 60 % (w + sweep)) - sweep, 0, sweep, h);
    int u = Math.min(w, h) / 12;
    g.setColor(new Color(0xc0000000, true));
    g.fillRect((w - 9 * u) / 2, h / 2 - 2 * u, 9 * u, 4 * u);
    g.setColor(Color.WHITE);
    g.setFont(new Font(Font.MONOSPACED, Font.PLAIN, Math.max(1, u * 4 / 5)));
    int y = h / 2 - 2 * u / 3;
    for (String text : new String[]{"apksim camera", "frame " + frame, String.format(Locale.ROOT, "%1$tT.%1$tL", System.currentTimeMillis())}) {
      g.drawString(text, (w - g.getFontMetrics().stringWidth(text)) / 2, y);
      y += u;
    }
    g.setColor(Color.BLACK);
    g.fillPolygon(new int[]{w / 2, w / 2 - u, w / 2 + u}, new int[]{u * 3 / 10, u * 13 / 10, u * 13 / 10}, 3);
  }

  /** Limited-range BT.601, Y followed by interleaved VU. Round odd sizes up for the chroma row. */
  static byte[] yuv(BufferedImage frame) {
    byte[] bytes = new byte[yuvSize(frame.getWidth(), frame.getHeight())];
    yuv(frame, bytes);
    return bytes;
  }

  static int yuvSize(int w, int h) { return w * h + ((w + 1) & ~1) * ((h + 1) / 2); }

  static void yuv(BufferedImage frame, byte[] bytes) {
    int[] pixels = Bitmaps.pixels(frame);
    int w = frame.getWidth(), h = frame.getHeight(), uv = w * h;
    for (int y = 0, i = 0; y < h; y++) for (int x = 0; x < w; x++, i++) {
      int p = pixels[i], r = p >>> 16 & 255, g = p >>> 8 & 255, b = p & 255;
      bytes[i] = (byte) (16 + ((66 * r + 129 * g + 25 * b + 128) >> 8));
      if (((x | y) & 1) == 0) {
        bytes[uv++] = (byte) (128 + ((112 * r - 94 * g - 18 * b + 128) >> 8));
        bytes[uv++] = (byte) (128 + ((-38 * r - 74 * g + 112 * b + 128) >> 8));
      }
    }
  }

  static byte[] jpeg(Bitmaps.Pixels frame, int quality, int degrees) {
    byte[] jpeg = Images.encode(frame, "JPEG", Math.max(1, Math.min(quality, 100)));
    int tag = switch (Math.floorMod(degrees, 360)) {
      case 90 -> 6;
      case 180 -> 3;
      case 270 -> 8;
      default -> 1;
    };
    // EXIF APP1 after SOI, containing one big-endian Orientation SHORT in IFD0.
    byte[] app1 = {(byte) 0xff, (byte) 0xe1, 0, 34, 'E', 'x', 'i', 'f', 0, 0,
        'M', 'M', 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, (byte) tag, 0, 0, 0, 0, 0, 0};
    byte[] out = new byte[jpeg.length + app1.length];
    System.arraycopy(jpeg, 0, out, 0, 2);
    System.arraycopy(app1, 0, out, 2, app1.length);
    System.arraycopy(jpeg, 2, out, 2 + app1.length, jpeg.length - 2);
    return out;
  }

  static int sensorTurn(boolean front, int rotation) {
    return Math.floorMod(front ? -270 - rotation * 90 : rotation * 90 - 90, 360);
  }

  boolean deliver(GuestSurface surface, CameraMetadata request, boolean front, int rotation, long frame, long time) {
    int w = surface.width(), h = surface.height();
    if (!surface.valid() || w <= 0 || h <= 0 || (long) w * h > 8192 * 8192) return false;
    int turn = sensorTurn(front, rotation);
    boolean preview = surface.watched || surface.standaloneTexture;
    if (preview) {
      turn = surface.textureView() || surface.standaloneTexture ? Math.floorMod((front ? -1 : 1) * rotation * 90, 360) : 0;
      if (surface.standaloneTexture && w == 1 && h == 1) { w = 1280; h = 720; }
    }
    Bitmaps.Pixels pixels = render(w, h, turn, preview && front, frame);
    if (surface.reader != null) {
      byte[] bytes = switch (surface.readerFormat) {
        case 35 -> yuv(pixels);
        case 256 -> jpeg(pixels, request.number("JPEG_QUALITY", 95), request.number("JPEG_ORIENTATION", 0));
        default -> Textures.bytes(pixels, surface.readerFormat);
      };
      return (int) surface.vm.call(surface.reader, "cameraFrame", "([BJ)Z", bytes, time) != 0;
    }
    surface.cameraFrame = true;
    surface.post(Bitmaps.pixels(pixels), w, h, w, preview ? time : System.nanoTime());
    return true;
  }
}
