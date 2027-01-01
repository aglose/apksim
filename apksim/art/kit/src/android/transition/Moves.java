package android.transition;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ObjectAnimator;
import android.animation.TimeInterpolator;
import android.graphics.Path;
import android.view.View;

/** A view slid to where it appears, or away from where it was. It stays at the end of its way until the whole transition is over. */
final class Moves {
  private static final java.util.WeakHashMap<View, int[]> LEFT = new java.util.WeakHashMap<>();
  private Moves() {}
  static Animator move(View v, TransitionValues values, int viewX, int viewY, float x1, float y1, float x2, float y2, TimeInterpolator curve, Transition t) {
    float wasX = v.getTranslationX(), wasY = v.getTranslationY();
    int[] left = LEFT.remove(values.view); // where one cut short left it
    if (left != null) { x1 = left[0] - viewX + wasX; y1 = left[1] - viewY + wasY; }
    v.setTranslationX(x1);
    v.setTranslationY(y1);
    if (x1 == x2 && y1 == y2) return null;
    Path p = new Path();
    p.moveTo(x1, y1);
    p.lineTo(x2, y2);
    ObjectAnimator a = ObjectAnimator.ofFloat(v, View.TRANSLATION_X, View.TRANSLATION_Y, p);
    class Keep extends AnimatorListenerAdapter implements Transition.TransitionListener {
      private float x, y;
      @Override public void onAnimationCancel(Animator x) { LEFT.put(values.view, new int[] {Math.round(viewX + v.getTranslationX() - wasX), Math.round(viewY + v.getTranslationY() - wasY)}); }
      @Override public void onAnimationPause(Animator a) { x = v.getTranslationX(); y = v.getTranslationY(); v.setTranslationX(wasX); v.setTranslationY(wasY); }
      @Override public void onAnimationResume(Animator a) { v.setTranslationX(x); v.setTranslationY(y); }
      @Override public void onTransitionStart(Transition x) {}
      @Override public void onTransitionEnd(Transition x) { v.setTranslationX(wasX); v.setTranslationY(wasY); x.removeListener(this); }
      @Override public void onTransitionCancel(Transition x) {}
      @Override public void onTransitionPause(Transition x) {}
      @Override public void onTransitionResume(Transition x) {}
    }
    Keep keep = new Keep();
    t.addListener(keep);
    a.addListener(keep);
    a.addPauseListener(keep);
    a.setInterpolator(curve);
    return a;
  }
}
