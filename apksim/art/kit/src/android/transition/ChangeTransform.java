package android.transition;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ObjectAnimator;
import android.animation.PropertyValuesHolder;
import android.content.Context;
import android.content.res.TypedArray;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;

/** A view goes from its old scale, turn and shift to the new ones. */
public class ChangeTransform extends Transition {
  private static final String ALL = "android:changeTransform:transforms", PARENT = "android:changeTransform:parent";
  private static final String[] NAMES = {"translationX", "translationY", "translationZ", "scaleX", "scaleY", "rotationX", "rotationY", "rotation"};
  private boolean reparent = true, overlay = true;

  public ChangeTransform() {}
  public ChangeTransform(Context context, AttributeSet attrs) {
    super(context, attrs);
    int[] in = ArcMotion.sorted(new int[] {android.R.attr.reparent, android.R.attr.reparentWithOverlay});
    TypedArray a = context.obtainStyledAttributes(attrs, in);
    reparent = a.getBoolean(java.util.Arrays.binarySearch(in, android.R.attr.reparent), true);
    overlay = a.getBoolean(java.util.Arrays.binarySearch(in, android.R.attr.reparentWithOverlay), true);
    a.recycle();
  }
  public boolean getReparentWithOverlay() { return overlay; }
  public void setReparentWithOverlay(boolean v) { overlay = v; }
  public boolean getReparent() { return reparent; }
  public void setReparent(boolean v) { reparent = v; }
  @Override public String[] getTransitionProperties() { return new String[] {ALL, PARENT}; }
  private static void note(TransitionValues t) {
    View v = t.view;
    if (v.getVisibility() == View.GONE) return;
    t.values.put(ALL, java.util.Arrays.asList(v.getTranslationX(), v.getTranslationY(), v.getTranslationZ(), v.getScaleX(), v.getScaleY(), v.getRotationX(), v.getRotationY(), v.getRotation()));
    t.values.put(PARENT, v.getParent());
  }
  @Override public void captureStartValues(TransitionValues v) { note(v); }
  @Override public void captureEndValues(TransitionValues v) { note(v); }
  @SuppressWarnings("unchecked") @Override public Animator createAnimator(ViewGroup root, TransitionValues start, TransitionValues end) {
    if (start == null || end == null || start.values.get(PARENT) == null || end.values.get(PARENT) == null) return null;
    if (start.values.get(PARENT) != end.values.get(PARENT) && !reparent) return null;
    java.util.List<Float> a = (java.util.List<Float>) start.values.get(ALL), b = (java.util.List<Float>) end.values.get(ALL);
    if (a.equals(b)) return null;
    PropertyValuesHolder[] each = new PropertyValuesHolder[NAMES.length];
    for (int i = 0; i < NAMES.length; i++) each[i] = PropertyValuesHolder.ofFloat(NAMES[i], a.get(i), b.get(i));
    ObjectAnimator run = ObjectAnimator.ofPropertyValuesHolder(end.view, each);
    set(end.view, a);
    run.addListener(new AnimatorListenerAdapter() { @Override public void onAnimationEnd(Animator x) { set(end.view, b); } });
    return run;
  }
  private static void set(View v, java.util.List<Float> to) {
    v.setTranslationX(to.get(0));
    v.setTranslationY(to.get(1));
    v.setTranslationZ(to.get(2));
    v.setScaleX(to.get(3));
    v.setScaleY(to.get(4));
    v.setRotationX(to.get(5));
    v.setRotationY(to.get(6));
    v.setRotation(to.get(7));
  }
}
