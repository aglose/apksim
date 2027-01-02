package com.android.extensions.xr.space;

/** How much of the scene the user sees. */
public final class VisibilityState {
  public static final int UNKNOWN = 0;
  public static final int NOT_VISIBLE = 1;
  public static final int PARTIALLY_VISIBLE = 2;
  public static final int FULLY_VISIBLE = 3;

  private final int visibility;
  private final PerceivedResolution perceivedResolution;

  public VisibilityState(int visibility, PerceivedResolution perceivedResolution) {
    this.visibility = visibility;
    this.perceivedResolution = perceivedResolution;
  }

  public int getVisibility() {
    return visibility;
  }

  public PerceivedResolution getPerceivedResolution() {
    return perceivedResolution;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof VisibilityState o && o.visibility == visibility && java.util.Objects.equals(o.perceivedResolution, perceivedResolution);
  }

  @Override
  public int hashCode() {
    return java.util.Objects.hash(visibility, perceivedResolution);
  }
}
