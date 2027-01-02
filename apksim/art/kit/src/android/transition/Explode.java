package android.transition;

import android.animation.Animator;
import android.animation.TimeInterpolator;
import android.content.Context;
import android.graphics.Rect;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;
import android.view.animation.AccelerateInterpolator;
import android.view.animation.DecelerateInterpolator;

/** Away from the epicentre, or from the middle of the scene, and back. */
public class Explode extends Visibility {
  private static final TimeInterpolator IN = new DecelerateInterpolator(), OUT = new AccelerateInterpolator();
  public Explode() { setPropagation(new CircularPropagation()); }
  public Explode(Context context, AttributeSet attrs) { super(context, attrs); setPropagation(new CircularPropagation()); }

  private float[] out(ViewGroup root, int[] at, View v) {
    int[] base = new int[2];
    root.getLocationOnScreen(base);
    Rect from = getEpicenter();
    float fx = from != null ? from.centerX() : base[0] + root.getWidth() / 2 + root.getTranslationX(), fy = from != null ? from.centerY() : base[1] + root.getHeight() / 2 + root.getTranslationY();
    float dx = at[0] + v.getWidth() / 2 - fx, dy = at[1] + v.getHeight() / 2 - fy;
    if (dx == 0 && dy == 0) { dx = (float) Math.random() * 2 - 1; dy = (float) Math.random() * 2 - 1; }
    float far = (float) Math.hypot(dx, dy), px = fx - base[0], py = fy - base[1];
    float reach = (float) Math.hypot(Math.max(px, root.getWidth() - px), Math.max(py, root.getHeight() - py));
    return new float[] {reach * dx / far, reach * dy / far};
  }
  @Override public Animator onAppear(ViewGroup root, View v, TransitionValues start, TransitionValues end) {
    if (end == null) return null;
    int[] at = (int[]) end.values.get(PLACE);
    float[] by = out(root, at, v);
    float x = v.getTranslationX(), y = v.getTranslationY();
    return Moves.move(v, end, at[0], at[1], x + by[0], y + by[1], x, y, IN, this);
  }
  @Override public Animator onDisappear(ViewGroup root, View v, TransitionValues start, TransitionValues end) {
    if (start == null) return null;
    int[] at = (int[]) start.values.get(PLACE);
    float[] by = out(root, at, v);
    float x = v.getTranslationX(), y = v.getTranslationY();
    return Moves.move(v, start, at[0], at[1], x, y, x + by[0], y + by[1], OUT, this);
  }
}
