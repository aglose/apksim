package android.transition;

import android.animation.Animator;
import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Matrix;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageView;

/** The picture in an ImageView goes from its old place and scale in the view to the new ones. */
public class ChangeImageTransform extends Transition {
  private static final String MATRIX = "android:changeImageTransform:matrix", BOUNDS = "android:changeImageTransform:bounds";
  public ChangeImageTransform() {}
  public ChangeImageTransform(Context context, AttributeSet attrs) { super(context, attrs); }
  @Override public String[] getTransitionProperties() { return new String[] {MATRIX, BOUNDS}; }
  private static void note(TransitionValues v) {
    if (!(v.view instanceof ImageView) || v.view.getVisibility() != View.VISIBLE) return;
    ImageView i = (ImageView) v.view;
    Drawable d = i.getDrawable();
    if (d == null) return;
    v.values.put(BOUNDS, new Rect(i.getLeft(), i.getTop(), i.getRight(), i.getBottom()));
    Matrix m;
    if (i.getScaleType() == ImageView.ScaleType.FIT_XY) {
      m = new Matrix(i.getImageMatrix());
      if (m.isIdentity() && d.getIntrinsicWidth() > 0 && d.getIntrinsicHeight() > 0) m.setScale((float) i.getWidth() / d.getIntrinsicWidth(), (float) i.getHeight() / d.getIntrinsicHeight());
    } else m = new Matrix(i.getImageMatrix());
    v.values.put(MATRIX, m);
  }
  @Override public void captureStartValues(TransitionValues v) { note(v); }
  @Override public void captureEndValues(TransitionValues v) { note(v); }
  @Override public Animator createAnimator(ViewGroup root, TransitionValues start, TransitionValues end) {
    if (start == null || end == null || start.values.get(BOUNDS) == null || end.values.get(BOUNDS) == null) return null;
    Matrix a = (Matrix) start.values.get(MATRIX), b = (Matrix) end.values.get(MATRIX);
    if (a.equals(b) && start.values.get(BOUNDS).equals(end.values.get(BOUNDS))) return null;
    ImageView view = (ImageView) end.view;
    float[] from = new float[9], to = new float[9], now = new float[9];
    a.getValues(from);
    b.getValues(to);
    view.animateTransform(a);
    ValueAnimator run = ValueAnimator.ofFloat(0, 1);
    run.addUpdateListener(x -> {
      float f = x.getAnimatedFraction();
      for (int i = 0; i < 9; i++) now[i] = from[i] + (to[i] - from[i]) * f;
      Matrix m = new Matrix();
      m.setValues(now);
      view.animateTransform(m);
    });
    run.addListener(new android.animation.AnimatorListenerAdapter() { @Override public void onAnimationEnd(Animator x) { view.animateTransform(null); } });
    return run;
  }
}
