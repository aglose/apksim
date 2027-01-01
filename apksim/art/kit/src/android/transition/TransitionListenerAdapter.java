package android.transition;

public abstract class TransitionListenerAdapter implements Transition.TransitionListener {
  @Override public void onTransitionStart(Transition t) {}
  @Override public void onTransitionEnd(Transition t) {}
  @Override public void onTransitionCancel(Transition t) {}
  @Override public void onTransitionPause(Transition t) {}
  @Override public void onTransitionResume(Transition t) {}
}
