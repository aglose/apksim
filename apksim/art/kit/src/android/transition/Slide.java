package android.transition;

import android.animation.Animator;
import android.animation.TimeInterpolator;
import android.content.Context;
import android.content.res.TypedArray;
import android.util.AttributeSet;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.animation.AccelerateInterpolator;
import android.view.animation.DecelerateInterpolator;

/** In from an edge of the scene and out over it. */
public class Slide extends Visibility {
  private static final TimeInterpolator IN = new DecelerateInterpolator(), OUT = new AccelerateInterpolator();
  private int edge = Gravity.BOTTOM;
  public Slide() { setSlideEdge(Gravity.BOTTOM); }
  public Slide(int slideEdge) { setSlideEdge(slideEdge); }
  public Slide(Context context, AttributeSet attrs) {
    super(context, attrs);
    TypedArray a = context.obtainStyledAttributes(attrs, new int[] {android.R.attr.slideEdge});
    setSlideEdge(a.getInt(0, Gravity.BOTTOM));
    a.recycle();
  }
  public void setSlideEdge(int v) {
    if (v != Gravity.LEFT && v != Gravity.TOP && v != Gravity.RIGHT && v != Gravity.BOTTOM && v != Gravity.START && v != Gravity.END) throw new IllegalArgumentException("Invalid slide direction");
    edge = v;
    SidePropagation p = new SidePropagation();
    p.setSide(v);
    setPropagation(p);
  }
  public int getSlideEdge() { return edge; }
  private int side(ViewGroup root) { return Gravity.getAbsoluteGravity(edge, root.getLayoutDirection()); }
  private float x(ViewGroup root, View v) { int s = side(root) & Gravity.HORIZONTAL_GRAVITY_MASK; return v.getTranslationX() + (s == Gravity.LEFT ? -root.getWidth() : s == Gravity.RIGHT ? root.getWidth() : 0); }
  private float y(ViewGroup root, View v) { int s = side(root) & Gravity.VERTICAL_GRAVITY_MASK; return v.getTranslationY() + (s == Gravity.TOP ? -root.getHeight() : s == Gravity.BOTTOM ? root.getHeight() : 0); }
  @Override public Animator onAppear(ViewGroup root, View v, TransitionValues start, TransitionValues end) {
    if (end == null) return null;
    int[] at = (int[]) end.values.get(PLACE);
    return Moves.move(v, end, at[0], at[1], x(root, v), y(root, v), v.getTranslationX(), v.getTranslationY(), IN, this);
  }
  @Override public Animator onDisappear(ViewGroup root, View v, TransitionValues start, TransitionValues end) {
    if (start == null) return null;
    int[] at = (int[]) start.values.get(PLACE);
    return Moves.move(v, start, at[0], at[1], v.getTranslationX(), v.getTranslationY(), x(root, v), y(root, v), OUT, this);
  }
}
