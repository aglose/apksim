package com.google.wear.services.ambient;

import com.google.android.wearable.compat.WearableActivityController;
import java.util.concurrent.CopyOnWriteArrayList;

/** A component creates its registry before its controller, and reports its state through it. */
public final class AmbientComponentState {
  private AmbientComponentState() {}

  public static ActivityStateRegistry makeActivityStateRegistry() {
    return new ActivityStateRegistry();
  }

  public static WatchFaceStateRegistry makeWatchFaceStateRegistry() {
    return new WatchFaceStateRegistry();
  }

  public static final class ActivityStateRegistry extends Registry {
    private ActivityStateRegistry() {}

    @Override public void onResume() { super.onResume(); }
    @Override public void onPause() { super.onPause(); }
  }

  public static final class WatchFaceStateRegistry extends Registry {
    private WatchFaceStateRegistry() {}

    public void onVisibilityChanged(boolean visible) {
      if (visible) onResume();
      else onPause();
    }
  }

  abstract static class Registry {
    final CopyOnWriteArrayList<WearableActivityController> controllers = new CopyOnWriteArrayList<>();
    boolean resumed;

    void onResume() {
      resumed = true;
      for (WearableActivityController controller : controllers) controller.onResume();
    }

    void onPause() {
      resumed = false;
      for (WearableActivityController controller : controllers) controller.onPause();
    }
  }
}
