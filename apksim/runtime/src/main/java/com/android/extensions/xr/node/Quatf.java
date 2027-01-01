package com.android.extensions.xr.node;

/** A rotation. */
public final class Quatf {
  public final float x;
  public final float y;
  public final float z;
  public final float w;

  public Quatf(float x, float y, float z, float w) {
    this.x = x;
    this.y = y;
    this.z = z;
    this.w = w;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof Quatf o && o.x == x && o.y == y && o.z == z && o.w == w;
  }

  @Override
  public int hashCode() {
    return java.util.Objects.hash(x, y, z, w);
  }

  @Override
  public String toString() {
    return "(" + x + ", " + y + ", " + z + ", " + w + ")";
  }
}
