package com.google.wear.services.ambient;

import android.app.Activity;
import android.content.ComponentName;

/** Options for creating an {@link AmbientManager.Controller} for an activity or watch face. */
public final class AmbientOptions {
  final Activity activity;
  final AmbientComponentState.ActivityStateRegistry registry;
  final ComponentName watchFace;
  final AmbientComponentState.WatchFaceStateRegistry watchFaceRegistry;
  final AmbientManager.AmbientComponentListener listener;
  final AmbientManager.AmbientTransitionListener transitions;

  private AmbientOptions(
      Activity activity,
      AmbientComponentState.ActivityStateRegistry registry,
      ComponentName watchFace,
      AmbientComponentState.WatchFaceStateRegistry watchFaceRegistry,
      AmbientManager.AmbientComponentListener listener,
      AmbientManager.AmbientTransitionListener transitions) {
    this.activity = activity;
    this.registry = registry;
    this.watchFace = watchFace;
    this.watchFaceRegistry = watchFaceRegistry;
    this.listener = listener;
    this.transitions = transitions;
  }

  public static AmbientOptions makeWatchFaceOptions(
      ComponentName watchFace,
      AmbientComponentState.WatchFaceStateRegistry registry,
      AmbientManager.AmbientComponentListener listener,
      AmbientManager.AmbientTransitionListener transitions) {
    return new AmbientOptions(null, null, watchFace, registry, listener, transitions);
  }

  public static AmbientOptions makeActivityOptions(
      Activity activity,
      AmbientComponentState.ActivityStateRegistry registry,
      AmbientManager.AmbientComponentListener listener,
      AmbientManager.AmbientTransitionListener transitions) {
    return new AmbientOptions(activity, registry, null, null, listener, transitions);
  }
}
