package com.android.extensions.xr.environment;

/** Whose environment is drawn round the panels. */
public final class EnvironmentVisibilityState {
  public static final int INVISIBLE = 0;
  public static final int HOME_VISIBLE = 1;
  public static final int APP_VISIBLE = 2;

  private final int state;

  public EnvironmentVisibilityState(int state) {
    this.state = state;
  }

  public int getCurrentState() {
    return state;
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof EnvironmentVisibilityState o && o.state == state;
  }

  @Override
  public int hashCode() {
    return state;
  }
}
