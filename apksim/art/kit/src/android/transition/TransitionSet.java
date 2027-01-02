package android.transition;

import android.animation.Animator;
import android.animation.TimeInterpolator;
import android.content.Context;
import android.content.res.TypedArray;
import android.util.AndroidRuntimeException;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;
import java.util.ArrayList;

/** Transitions at once or one after the other. */
public class TransitionSet extends Transition {
  public static final int ORDERING_TOGETHER = 0, ORDERING_SEQUENTIAL = 1;
  ArrayList<Transition> all = new ArrayList<>();
  private boolean together = true, begun;
  private int left;

  public TransitionSet() {}
  public TransitionSet(Context context, AttributeSet attrs) {
    super(context, attrs);
    TypedArray a = context.obtainStyledAttributes(attrs, new int[] {android.R.attr.transitionOrdering});
    setOrdering(a.getInt(0, ORDERING_TOGETHER));
    a.recycle();
  }
  public TransitionSet setOrdering(int v) {
    if (v != ORDERING_TOGETHER && v != ORDERING_SEQUENTIAL) throw new AndroidRuntimeException("Invalid parameter for TransitionSet ordering: " + v);
    together = v == ORDERING_TOGETHER;
    return this;
  }
  public int getOrdering() { return together ? ORDERING_TOGETHER : ORDERING_SEQUENTIAL; }
  public TransitionSet addTransition(Transition t) {
    if (t == null) return this;
    all.add(t);
    t.parent = this;
    if (duration >= 0) t.setDuration(duration);
    if (interpolator != null) t.setInterpolator(interpolator);
    if (propagation != null) t.setPropagation(propagation);
    if (epicenter != null) t.setEpicenterCallback(epicenter);
    if (ownMotion != null) t.setPathMotion(ownMotion);
    return this;
  }
  public TransitionSet removeTransition(Transition t) { all.remove(t); t.parent = null; return this; }
  public int getTransitionCount() { return all.size(); }
  public Transition getTransitionAt(int i) { return i < 0 || i >= all.size() ? null : all.get(i); }

  // What is set on the set goes for each of it.
  private PathMotion ownMotion;
  @Override public TransitionSet setDuration(long v) { super.setDuration(v); if (v >= 0 && all != null) for (Transition t : all) t.setDuration(v); return this; }
  @Override public TransitionSet setStartDelay(long v) { return (TransitionSet) super.setStartDelay(v); }
  @Override public TransitionSet setInterpolator(TimeInterpolator v) { super.setInterpolator(v); if (all != null) for (Transition t : all) t.setInterpolator(v); return this; }
  @Override public void setPathMotion(PathMotion v) { super.setPathMotion(v); ownMotion = v; for (Transition t : all) t.setPathMotion(v); }
  @Override public void setPropagation(TransitionPropagation v) { super.setPropagation(v); for (Transition t : all) t.setPropagation(v); }
  @Override public void setEpicenterCallback(EpicenterCallback v) { super.setEpicenterCallback(v); for (Transition t : all) t.setEpicenterCallback(v); }
  @Override void setCanRemoveViews(boolean v) { super.setCanRemoveViews(v); for (Transition t : all) t.setCanRemoveViews(v); }
  @Override public TransitionSet addTarget(int v) { for (Transition t : all) t.addTarget(v); return (TransitionSet) super.addTarget(v); }
  @Override public TransitionSet addTarget(View v) { for (Transition t : all) t.addTarget(v); return (TransitionSet) super.addTarget(v); }
  @Override public TransitionSet addTarget(Class v) { for (Transition t : all) t.addTarget(v); return (TransitionSet) super.addTarget(v); }
  @Override public TransitionSet addTarget(String v) { for (Transition t : all) t.addTarget(v); return (TransitionSet) super.addTarget(v); }
  @Override public TransitionSet removeTarget(int v) { for (Transition t : all) t.removeTarget(v); return (TransitionSet) super.removeTarget(v); }
  @Override public TransitionSet removeTarget(View v) { for (Transition t : all) t.removeTarget(v); return (TransitionSet) super.removeTarget(v); }
  @Override public TransitionSet removeTarget(Class v) { for (Transition t : all) t.removeTarget(v); return (TransitionSet) super.removeTarget(v); }
  @Override public TransitionSet removeTarget(String v) { for (Transition t : all) t.removeTarget(v); return (TransitionSet) super.removeTarget(v); }
  @Override public Transition excludeTarget(View v, boolean on) { for (Transition t : all) t.excludeTarget(v, on); return super.excludeTarget(v, on); }
  @Override public Transition excludeTarget(String v, boolean on) { for (Transition t : all) t.excludeTarget(v, on); return super.excludeTarget(v, on); }
  @Override public Transition excludeTarget(int v, boolean on) { for (Transition t : all) t.excludeTarget(v, on); return super.excludeTarget(v, on); }
  @Override public Transition excludeTarget(Class v, boolean on) { for (Transition t : all) t.excludeTarget(v, on); return super.excludeTarget(v, on); }
  @Override public TransitionSet addListener(TransitionListener l) { return (TransitionSet) super.addListener(l); }
  @Override public TransitionSet removeListener(TransitionListener l) { return (TransitionSet) super.removeListener(l); }

  @Override public void captureStartValues(TransitionValues v) {
    if (isValidTarget(v.view)) for (Transition t : all) if (t.isValidTarget(v.view)) { t.captureStartValues(v); v.takers.add(t); }
  }
  @Override public void captureEndValues(TransitionValues v) {
    if (isValidTarget(v.view)) for (Transition t : all) if (t.isValidTarget(v.view)) { t.captureEndValues(v); v.takers.add(t); }
  }
  @Override void capturePropagationValues(TransitionValues v) { super.capturePropagationValues(v); for (Transition t : all) t.capturePropagationValues(v); }
  @Override void createAnimators(ViewGroup root, ArrayList<TransitionValues> from, ArrayList<TransitionValues> to) {
    for (int i = 0; i < all.size(); i++) {
      Transition t = all.get(i);
      if (delay > 0 && (together || i == 0)) t.setStartDelay(delay + Math.max(0, t.getStartDelay()));
      t.createAnimators(root, from, to);
    }
  }
  @Override protected void runAnimators() {
    if (all.isEmpty()) { start(); end(); return; }
    left = all.size();
    TransitionListenerAdapter count = new TransitionListenerAdapter() {
      @Override public void onTransitionStart(Transition t) { if (!begun) { start(); begun = true; } }
      @Override public void onTransitionEnd(Transition t) {
        t.removeListener(this);
        if (--left == 0) { begun = false; end(); }
      }
    };
    for (Transition t : all) t.addListener(count);
    if (together) { for (Transition t : new ArrayList<>(all)) t.runAnimators(); return; }
    for (int i = 1; i < all.size(); i++) {
      Transition next = all.get(i);
      all.get(i - 1).addListener(new TransitionListenerAdapter() {
        @Override public void onTransitionEnd(Transition t) { next.runAnimators(); t.removeListener(this); }
      });
    }
    all.get(0).runAnimators();
  }
  @Override public Animator createAnimator(ViewGroup root, TransitionValues start, TransitionValues end) { return null; }
  @Override protected void cancel() { super.cancel(); for (Transition t : all) t.cancel(); }
  @Override void forceToEnd(ViewGroup root) { super.forceToEnd(root); for (Transition t : all) t.forceToEnd(root); }
  @Override void pause(View root) { super.pause(root); for (Transition t : all) t.pause(root); }
  @Override void resume(View root) { super.resume(root); for (Transition t : all) t.resume(root); }
  @Override public TransitionSet clone() {
    TransitionSet s = (TransitionSet) super.clone();
    s.all = new ArrayList<>();
    s.begun = false;
    for (Transition t : all) { Transition c = t.clone(); s.all.add(c); c.parent = s; }
    return s;
  }
}
