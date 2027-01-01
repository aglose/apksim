package android.graphics;

import java.awt.Color;
import java.awt.Graphics2D;
import java.awt.image.BufferedImage;

/** Each child owns its translated, clipped graphics context. */
public final class Canvas implements AutoCloseable {
  private final Graphics2D g;
  private final int width, height;
  public Canvas(BufferedImage image) { this(image.createGraphics(), image.getWidth(), image.getHeight()); }
  private Canvas(Graphics2D graphics, int w, int h) { g = graphics; width = w; height = h; }
  public Canvas child(int x, int y, int w, int h) { return new Canvas((Graphics2D) g.create(x, y, w, h), w, h); }
  public int getWidth() { return width; }
  public int getHeight() { return height; }
  public void drawColor(int color) {
    g.setColor(new Color(color, true));
    g.fillRect(0, 0, width, height);
  }
  public void post(BufferedImage image) { g.drawImage(image, 0, 0, null); }
  public void label(String text, int color, int gravity, float size) {
    g.setColor(new Color(color, true));
    g.setFont(g.getFont().deriveFont(size));
    var metrics = g.getFontMetrics();
    int x = (gravity & 7) == 1 ? (width - metrics.stringWidth(text)) / 2 : 0;
    int y = (gravity & 112) == 16 ? (height - metrics.getHeight()) / 2 : 0;
    g.drawString(text, x, y + metrics.getAscent());
  }
  @Override public void close() { g.dispose(); }
}
