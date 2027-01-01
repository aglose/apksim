package android.transition;

import android.view.ViewGroup;

/** Delays each animator by where its view is. */
public abstract class TransitionPropagation {
  public abstract long getStartDelay(ViewGroup sceneRoot, Transition transition, TransitionValues startValues, TransitionValues endValues);
  public abstract void captureValues(TransitionValues transitionValues);
  public abstract String[] getPropagationProperties();
}
