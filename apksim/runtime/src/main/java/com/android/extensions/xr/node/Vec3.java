package com.android.extensions.xr.node;

/** A vector or a point. */
public final class Vec3 {
  public final float x;
  public final float y;
  public final float z;

  public Vec3(float x, float y, float z) {
    this.x = x;
    this.y = y;
    this.z = z;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof Vec3 o && o.x == x && o.y == y && o.z == z;
  }

  @Override
  public int hashCode() {
    return java.util.Objects.hash(x, y, z);
  }

  @Override
  public String toString() {
    return "(" + x + ", " + y + ", " + z + ")";
  }
}
