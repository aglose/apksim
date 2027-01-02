package android.transition;

import android.animation.Animator;
import android.animation.AnimatorSet;
import android.animation.ObjectAnimator;
import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;

public class ChangeScroll extends Transition {
  private static final String X = "android:changeScroll:x", Y = "android:changeScroll:y";
  public ChangeScroll() {}
  public ChangeScroll(Context context, AttributeSet attrs) { super(context, attrs); }
  @Override public String[] getTransitionProperties() { return new String[] {X, Y}; }
  private static void note(TransitionValues v) { v.values.put(X, v.view.getScrollX()); v.values.put(Y, v.view.getScrollY()); }
  @Override public void captureStartValues(TransitionValues v) { note(v); }
  @Override public void captureEndValues(TransitionValues v) { note(v); }
  @Override public Animator createAnimator(ViewGroup root, TransitionValues start, TransitionValues end) {
    if (start == null || end == null) return null;
    int x1 = (Integer) start.values.get(X), x2 = (Integer) end.values.get(X), y1 = (Integer) start.values.get(Y), y2 = (Integer) end.values.get(Y);
    View v = end.view;
    ObjectAnimator x = null, y = null;
    if (x1 != x2) { v.setScrollX(x1); x = ObjectAnimator.ofInt(v, "scrollX", x1, x2); }
    if (y1 != y2) { v.setScrollY(y1); y = ObjectAnimator.ofInt(v, "scrollY", y1, y2); }
    if (x == null || y == null) return x == null ? y : x;
    AnimatorSet both = new AnimatorSet();
    both.playTogether(x, y);
    return both;
  }
}
