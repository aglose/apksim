package android.transition;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ObjectAnimator;
import android.animation.RectEvaluator;
import android.content.Context;
import android.graphics.Rect;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;

public class ChangeClipBounds extends Transition {
  private static final String CLIP = "android:clipBounds:clip", WHOLE = "android:clipBounds:bounds";
  public ChangeClipBounds() {}
  public ChangeClipBounds(Context context, AttributeSet attrs) { super(context, attrs); }
  @Override public String[] getTransitionProperties() { return new String[] {CLIP}; }
  private static void note(TransitionValues v) {
    if (v.view.getVisibility() == View.GONE) return;
    Rect clip = v.view.getClipBounds();
    v.values.put(CLIP, clip);
    if (clip == null) v.values.put(WHOLE, new Rect(0, 0, v.view.getWidth(), v.view.getHeight()));
  }
  @Override public void captureStartValues(TransitionValues v) { note(v); }
  @Override public void captureEndValues(TransitionValues v) { note(v); }
  @Override public Animator createAnimator(ViewGroup root, TransitionValues start, TransitionValues end) {
    if (start == null || end == null || !start.values.containsKey(CLIP) || !end.values.containsKey(CLIP)) return null;
    Rect a = (Rect) start.values.get(CLIP), b = (Rect) end.values.get(CLIP);
    if (a == null && b == null) return null;
    boolean open = b == null;
    if (a == null) a = (Rect) start.values.get(WHOLE);
    if (b == null) b = (Rect) end.values.get(WHOLE);
    if (a.equals(b)) return null;
    end.view.setClipBounds(a);
    ObjectAnimator run = ObjectAnimator.ofObject(end.view, "clipBounds", new RectEvaluator(new Rect()), a, b);
    if (open) run.addListener(new AnimatorListenerAdapter() { @Override public void onAnimationEnd(Animator x) { end.view.setClipBounds(null); } });
    return run;
  }
}
