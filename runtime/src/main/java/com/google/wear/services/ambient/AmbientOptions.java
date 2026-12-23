package com.google.wear.services.ambient;

import android.app.Activity;
import com.google.wear.services.ambient.AmbientComponentState.ActivityStateRegistry;
import com.google.wear.services.ambient.AmbientManager.AmbientComponentListener;
import com.google.wear.services.ambient.AmbientManager.AmbientTransitionListener;

public final class AmbientOptions {
  final Activity activity;
  final ActivityStateRegistry registry;
  final AmbientComponentListener listener;

  private AmbientOptions(Activity activity, ActivityStateRegistry registry, AmbientComponentListener listener) {
    this.activity = activity;
    this.registry = registry;
    this.listener = listener;
  }

  public static AmbientOptions makeActivityOptions(Activity activity, ActivityStateRegistry registry,
      AmbientComponentListener listener, AmbientTransitionListener transitions) {
    return new AmbientOptions(activity, registry, listener);
  }
}
