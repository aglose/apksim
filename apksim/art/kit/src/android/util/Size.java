package android.util;

public final class Size {
  private final int width, height;
  public Size(int width, int height) { this.width = width; this.height = height; }
  public int getWidth() { return width; }
  public int getHeight() { return height; }
  public static Size parseSize(String text) {
    if (text == null) throw new NullPointerException("string must not be null");
    int at = text.indexOf('*');
    if (at < 0) at = text.indexOf('x');
    try {
      if (at >= 0) return new Size(Integer.parseInt(text.substring(0, at)), Integer.parseInt(text.substring(at + 1)));
    } catch (NumberFormatException e) { /* reported below */ }
    throw new NumberFormatException("Invalid Size: \"" + text + "\"");
  }
  @Override public boolean equals(Object o) { return o instanceof Size s && s.width == width && s.height == height; }
  @Override public int hashCode() { return height ^ (width << 16 | width >>> 16); }
  @Override public String toString() { return width + "x" + height; }
}
