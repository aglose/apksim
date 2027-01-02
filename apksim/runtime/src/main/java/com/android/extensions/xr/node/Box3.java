package com.android.extensions.xr.node;

/** A box, by its corners. */
public final class Box3 {
  private final Vec3 min;
  private final Vec3 max;

  public Box3(float minX, float minY, float minZ, float maxX, float maxY, float maxZ) {
    min = new Vec3(minX, minY, minZ);
    max = new Vec3(maxX, maxY, maxZ);
  }

  public Vec3 getMin() {
    return min;
  }

  public Vec3 getMax() {
    return max;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof Box3 o && o.min.equals(min) && o.max.equals(max);
  }

  @Override
  public int hashCode() {
    return 31 * min.hashCode() + max.hashCode();
  }
}
