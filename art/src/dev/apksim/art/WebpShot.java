package dev.apksim.art;

import dev.apksim.WebpRegion;
import java.awt.AlphaComposite;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.image.BufferedImage;

/** Release the rendered frame before encoding the private crop. */
final class WebpShot {
  private final WebpRegion region;
  private int[] argb;

  WebpShot(WebpRegion region) { this.region = region; }

  static String capture(Framework app, String line) {
    WebpRegion region;
    try { region = WebpRegion.parse(line.strip().split("\\s+", 8)); }
    catch (IllegalArgumentException bad) { return "error: " + bad.getMessage(); }
    // The lossless encoder holds several arrays per output pixel.
    if (region.outWidth() * region.outHeight() > 8 * 1024 * 1024) return "error: shot-webp output too large for ART";
    WebpShot shot = new WebpShot(region);
    BufferedImage frame = app.render();
    try {
      String result = shot.crop(frame);
      if (!result.equals("ok")) return result;
    } finally { Scratch.done(frame); }
    try { return region.answer(shot.encode()); }
    catch (RuntimeException bad) { return "error: WebP encoding failed"; }
  }

  String crop(BufferedImage frame) {
    try { region.checkBounds(frame.getWidth(), frame.getHeight()); }
    catch (IllegalArgumentException bad) { return "error: " + bad.getMessage(); }
    int w = region.outWidth(), h = region.outHeight();
    if (w == region.width() && h == region.height()) {
      argb = frame.getRGB(region.x(), region.y(), w, h, null, 0, w);
    } else {
      // Bound interpolation to the crop. No neighbouring pixels may enter the result.
      BufferedImage part = frame.getSubimage(region.x(), region.y(), region.width(), region.height());
      BufferedImage scaled = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB);
      Graphics2D g = scaled.createGraphics();
      try {
        g.setComposite(AlphaComposite.Src);
        g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
        g.drawImage(part, 0, 0, w, h, null);
      } finally { g.dispose(); }
      argb = Bitmaps.pixels(scaled);
    }
    return "ok";
  }

  // As with Bitmap.compress, ART writes lossless WebP for every quality.
  byte[] encode() {
    int[] pixels = argb;
    argb = null;
    return WebPLossless.encode(pixels, region.outWidth(), region.outHeight(), true);
  }
}
