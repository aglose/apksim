package com.google.wear.services.ambient;

/** Whether an ambient component is in a state the system may take into ambient. */
public final class AmbientComponentState {
  private AmbientComponentState() {}

  public static ActivityStateRegistry makeActivityStateRegistry() {
    return new ActivityStateRegistry();
  }

  public static WatchFaceStateRegistry makeWatchFaceStateRegistry() {
    return new WatchFaceStateRegistry();
  }

  public static final class ActivityStateRegistry {
    boolean resumed = true;

    ActivityStateRegistry() {}

    public void onResume() {
      resumed = true;
    }

    public void onPause() {
      resumed = false;
    }
  }

  public static final class WatchFaceStateRegistry {
    boolean visible = true;

    WatchFaceStateRegistry() {}

    public void onVisibilityChanged(boolean visible) {
      this.visible = visible;
    }
  }
}
