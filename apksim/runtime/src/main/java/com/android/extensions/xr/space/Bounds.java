package com.android.extensions.xr.space;

/** The room an app has, in metres. */
public final class Bounds {
  private final float width;
  private final float height;
  private final float depth;

  public Bounds(float width, float height, float depth) {
    this.width = width;
    this.height = height;
    this.depth = depth;
  }

  public float getWidth() {
    return width;
  }

  public float getHeight() {
    return height;
  }

  public float getDepth() {
    return depth;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof Bounds o && o.width == width && o.height == height && o.depth == depth;
  }

  @Override
  public int hashCode() {
    return java.util.Objects.hash(width, height, depth);
  }
}
