package com.android.extensions.xr.space;

/** What an app may do in the space it has now: everything in Full Space, nothing spatial in Home Space. */
public final class SpatialCapabilities {
  public static final int SPATIAL_UI_CAPABLE = 0;
  public static final int SPATIAL_3D_CONTENTS_CAPABLE = 1;
  public static final int PASSTHROUGH_CONTROL_CAPABLE = 2;
  public static final int APP_ENVIRONMENTS_CAPABLE = 3;
  public static final int SPATIAL_AUDIO_CAPABLE = 4;
  public static final int SPATIAL_ACTIVITY_EMBEDDING_CAPABLE = 5;

  private final boolean all;

  public SpatialCapabilities() {
    this(true);
  }

  public SpatialCapabilities(boolean all) {
    this.all = all;
  }

  public boolean get(int capability) {
    if (capability < SPATIAL_UI_CAPABLE || capability > SPATIAL_ACTIVITY_EMBEDDING_CAPABLE) {
      throw new IllegalArgumentException("Invalid capability: " + capability);
    }
    return all;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof SpatialCapabilities o && o.all == all;
  }

  @Override
  public int hashCode() {
    return Boolean.hashCode(all);
  }
}
