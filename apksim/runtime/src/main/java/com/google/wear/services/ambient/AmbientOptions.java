package com.google.wear.services.ambient;

import android.app.Activity;
import android.content.ComponentName;
import com.google.wear.services.ambient.AmbientComponentState.ActivityStateRegistry;
import com.google.wear.services.ambient.AmbientComponentState.WatchFaceStateRegistry;
import com.google.wear.services.ambient.AmbientManager.AmbientComponentListener;
import com.google.wear.services.ambient.AmbientManager.AmbientTransitionListener;

public final class AmbientOptions {
  /** Null for a watch face. */
  final Activity activity;
  final AmbientComponentState.Registry registry;
  final AmbientComponentListener listener;

  private AmbientOptions(Activity activity, AmbientComponentState.Registry registry, AmbientComponentListener listener) {
    this.activity = activity;
    this.registry = registry;
    this.listener = listener;
  }

  public static AmbientOptions makeActivityOptions(Activity activity, ActivityStateRegistry registry,
      AmbientComponentListener listener, AmbientTransitionListener transitions) {
    return new AmbientOptions(activity, registry, listener);
  }

  public static AmbientOptions makeWatchFaceOptions(ComponentName face, WatchFaceStateRegistry registry,
      AmbientComponentListener listener, AmbientTransitionListener transitions) {
    return new AmbientOptions(null, registry, listener);
  }
}
