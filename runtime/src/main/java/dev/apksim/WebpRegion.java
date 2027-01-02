package dev.apksim;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Base64;

/** The app-pixel rectangle and single-line reply shared by both engines. */
public record WebpRegion(int x, int y, int width, int height, int maxWidth, int quality) {
  private static final String USAGE = "usage: shot-webp X Y WIDTH HEIGHT MAX_WIDTH QUALITY";

  public WebpRegion {
    if (x < 0 || y < 0 || width <= 0 || height <= 0 || maxWidth < 0 || quality < 0 || quality > 100) {
      throw new IllegalArgumentException(USAGE);
    }
    if (width > 16383 || height > 16383 || (long) width * height > 16 * 1024 * 1024) {
      throw new IllegalArgumentException("shot-webp region too large");
    }
  }

  public static WebpRegion parse(String[] args) {
    if (args.length != 7) throw new IllegalArgumentException(USAGE);
    try {
      return new WebpRegion(Integer.parseInt(args[1]), Integer.parseInt(args[2]), Integer.parseInt(args[3]),
          Integer.parseInt(args[4]), Integer.parseInt(args[5]), Integer.parseInt(args[6]));
    } catch (NumberFormatException e) {
      throw new IllegalArgumentException(USAGE);
    }
  }

  public void checkBounds(int frameWidth, int frameHeight) {
    if (frameWidth < width || frameHeight < height || x > frameWidth - width || y > frameHeight - height) {
      throw new IllegalArgumentException("shot-webp region outside frame");
    }
  }

  public int outWidth() {
    return maxWidth == 0 ? width : Math.min(maxWidth, width);
  }

  public int outHeight() {
    return Math.max(1, (height * outWidth() + width / 2) / width);
  }

  /** Use the basic encoder: even a large picture must fit on a single control line. */
  public String answer(byte[] webp) {
    if (webp == null) return Answers.failed("error: WebP encoding failed");
    if (webp.length < 20 || webp.length > 64 * 1024 * 1024
        || ByteBuffer.wrap(webp).order(ByteOrder.LITTLE_ENDIAN).getInt(4) != webp.length - 8
        || webp[0] != 'R' || webp[1] != 'I' || webp[2] != 'F' || webp[3] != 'F'
        || webp[8] != 'W' || webp[9] != 'E' || webp[10] != 'B' || webp[11] != 'P') {
      return Answers.failed("error: invalid WebP result");
    }
    return "ok webp " + outWidth() + " " + outHeight() + " " + Base64.getEncoder().encodeToString(webp);
  }
}
