package com.android.extensions.xr.space;

/** How many of the display's pixels a panel takes. */
public final class PerceivedResolution {
  private final int width;
  private final int height;

  public PerceivedResolution(int width, int height) {
    this.width = width;
    this.height = height;
  }

  public int getWidth() {
    return width;
  }

  public int getHeight() {
    return height;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof PerceivedResolution o && o.width == width && o.height == height;
  }

  @Override
  public int hashCode() {
    return java.util.Objects.hash(width, height);
  }
}
