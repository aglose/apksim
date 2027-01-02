package com.android.extensions.xr.environment;

/** Whether the room is seen, and who decided. */
public final class PassthroughVisibilityState {
  public static final int DISABLED = 0;
  public static final int HOME = 1;
  public static final int APP = 2;
  public static final int SYSTEM = 3;

  private final int state;
  private final float opacity;

  public PassthroughVisibilityState(int state, float opacity) {
    this.state = state;
    this.opacity = opacity;
  }

  public int getCurrentState() {
    return state;
  }

  public float getOpacity() {
    return opacity;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof PassthroughVisibilityState o && o.state == state && o.opacity == opacity;
  }

  @Override
  public int hashCode() {
    return 31 * state + Float.hashCode(opacity);
  }
}
