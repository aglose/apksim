package com.android.extensions.xr.passthrough;

/** The passthrough modes of {@link com.android.extensions.xr.node.NodeTransaction#setPassthroughState}. */
public final class PassthroughState {
  public static final int PASSTHROUGH_MODE_OFF = 0;
  public static final int PASSTHROUGH_MODE_MAX = 1;
  public static final int PASSTHROUGH_MODE_MIN = 2;

  private PassthroughState() {}
}
