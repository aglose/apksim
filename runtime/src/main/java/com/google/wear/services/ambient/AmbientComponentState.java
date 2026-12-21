package com.google.wear.services.ambient;

import com.google.android.wearable.compat.WearableActivityController;
import java.util.concurrent.CopyOnWriteArrayList;

/** Wear Compose creates the registry before the controller and reports activity state through it. */
public final class AmbientComponentState {
  private AmbientComponentState() {}

  public static ActivityStateRegistry makeActivityStateRegistry() {
    return new ActivityStateRegistry();
  }

  public static final class ActivityStateRegistry {
    // A listener can destroy its controller during a lifecycle callback.
    final CopyOnWriteArrayList<WearableActivityController> controllers = new CopyOnWriteArrayList<>();
    boolean resumed;

    private ActivityStateRegistry() {}

    public void onResume() {
      resumed = true;
      for (WearableActivityController controller : controllers) controller.onResume();
    }

    public void onPause() {
      resumed = false;
      for (WearableActivityController controller : controllers) controller.onPause();
    }
  }
}
