package com.android.extensions.xr.space;

import com.android.extensions.xr.node.Vec3;

/** What a ray met. */
public final class HitTestResult {
  public static final int SURFACE_UNKNOWN = 0;
  public static final int SURFACE_PANEL = 1;
  public static final int SURFACE_3D_OBJECT = 2;

  private final float distance;
  private final Vec3 hitPosition;
  private final Vec3 surfaceNormal;
  private final boolean virtualEnvironmentIsVisible;
  private final int surfaceType;

  private HitTestResult(Builder b) {
    distance = b.distance;
    hitPosition = b.hitPosition;
    surfaceNormal = b.surfaceNormal;
    virtualEnvironmentIsVisible = b.virtualEnvironmentIsVisible;
    surfaceType = b.surfaceType;
  }

  public float getDistance() {
    return distance;
  }

  public Vec3 getHitPosition() {
    return hitPosition;
  }

  public Vec3 getSurfaceNormal() {
    return surfaceNormal;
  }

  public int getSurfaceType() {
    return surfaceType;
  }

  public boolean getVirtualEnvironmentIsVisible() {
    return virtualEnvironmentIsVisible;
  }

  public static final class Builder {
    private final float distance;
    private final Vec3 hitPosition;
    private final boolean virtualEnvironmentIsVisible;
    private final int surfaceType;
    private Vec3 surfaceNormal;

    public Builder(float distance, Vec3 hitPosition, boolean virtualEnvironmentIsVisible, int surfaceType) {
      this.distance = distance;
      this.hitPosition = hitPosition;
      this.virtualEnvironmentIsVisible = virtualEnvironmentIsVisible;
      this.surfaceType = surfaceType;
    }

    public Builder setSurfaceNormal(Vec3 surfaceNormal) {
      this.surfaceNormal = surfaceNormal;
      return this;
    }

    public HitTestResult build() {
      return new HitTestResult(this);
    }
  }
}
