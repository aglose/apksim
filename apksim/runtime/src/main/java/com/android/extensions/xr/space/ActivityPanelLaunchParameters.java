package com.android.extensions.xr.space;

/** How large an activity panel starts. */
public final class ActivityPanelLaunchParameters {
  private final android.graphics.Rect windowBounds;

  public ActivityPanelLaunchParameters(android.graphics.Rect windowBounds) {
    this.windowBounds = windowBounds;
  }

  public android.graphics.Rect getWindowBounds() {
    return windowBounds;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof ActivityPanelLaunchParameters o && java.util.Objects.equals(o.windowBounds, windowBounds);
  }

  @Override
  public int hashCode() {
    return java.util.Objects.hash(windowBounds);
  }
}
