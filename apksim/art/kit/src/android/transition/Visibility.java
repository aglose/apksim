package android.transition;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.RectF;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageView;

/** Transitions of views that appear or disappear. */
public abstract class Visibility extends Transition {
  public static final int MODE_IN = 1, MODE_OUT = 2;
  static final String SEEN = "android:visibility:visibility", PARENT = "android:visibility:parent", PLACE = "android:visibility:screenLocation";
  private int mode = MODE_IN | MODE_OUT;

  public Visibility() {}
  public Visibility(Context context, AttributeSet attrs) {
    super(context, attrs);
    TypedArray a = context.obtainStyledAttributes(attrs, new int[] {android.R.attr.transitionVisibilityMode});
    int v = a.getInt(0, 0);
    a.recycle();
    if (v != 0) setMode(v);
  }
  public void setMode(int v) {
    if ((v & ~(MODE_IN | MODE_OUT)) != 0) throw new IllegalArgumentException("Only MODE_IN and MODE_OUT flags are allowed");
    mode = v;
  }
  public int getMode() { return mode; }
  @Override public String[] getTransitionProperties() { return new String[] {SEEN, PARENT}; }

  private static void note(TransitionValues v) {
    v.values.put(SEEN, v.view.getVisibility());
    v.values.put(PARENT, v.view.getParent());
    int[] at = new int[2];
    v.view.getLocationOnScreen(at);
    v.values.put(PLACE, at);
  }
  @Override public void captureStartValues(TransitionValues v) { note(v); }
  @Override public void captureEndValues(TransitionValues v) { note(v); }
  public boolean isVisible(TransitionValues v) { return v != null && (Integer) v.values.get(SEEN) == View.VISIBLE && v.values.get(PARENT) != null; }

  private static final class Change { boolean any, in; int start = -1, end = -1; Object startParent, endParent; }
  private static Change change(TransitionValues start, TransitionValues end) {
    Change c = new Change();
    if (start != null && start.values.containsKey(SEEN)) { c.start = (Integer) start.values.get(SEEN); c.startParent = start.values.get(PARENT); }
    if (end != null && end.values.containsKey(SEEN)) { c.end = (Integer) end.values.get(SEEN); c.endParent = end.values.get(PARENT); }
    if (start != null && end != null) {
      if (c.start == c.end && c.startParent == c.endParent) return c;
      if (c.start != c.end) {
        if (c.start == View.VISIBLE) c.any = true; else if (c.end == View.VISIBLE) c.any = c.in = true;
      } else if (c.endParent == null) c.any = true;
      else if (c.startParent == null) c.any = c.in = true;
    } else if (start == null && c.end == View.VISIBLE) c.any = c.in = true;
    else if (end == null && c.start == View.VISIBLE) c.any = true;
    return c;
  }
  @Override public boolean isTransitionRequired(TransitionValues start, TransitionValues end) {
    if (start == null && end == null || start != null && end != null && end.values.containsKey(SEEN) != start.values.containsKey(SEEN)) return false;
    Change c = change(start, end);
    return c.any && (c.start == View.VISIBLE || c.end == View.VISIBLE);
  }
  @Override public Animator createAnimator(ViewGroup root, TransitionValues start, TransitionValues end) {
    Change c = change(start, end);
    if (!c.any || c.startParent == null && c.endParent == null) return null;
    return c.in ? onAppear(root, start, c.start, end, c.end) : onDisappear(root, start, c.start, end, c.end);
  }
  public Animator onAppear(ViewGroup root, TransitionValues start, int startVisibility, TransitionValues end, int endVisibility) {
    if ((mode & MODE_IN) == 0 || end == null) return null;
    if (start == null) { // new with its parent: the parent's own change is enough
      View above = (View) end.view.getParent();
      if (change(matched(above, false), getTransitionValues(above, false)).any) return null;
    }
    return onAppear(root, end.view, start, end);
  }
  public Animator onAppear(ViewGroup root, View view, TransitionValues start, TransitionValues end) { return null; }
  public Animator onDisappear(ViewGroup root, View view, TransitionValues start, TransitionValues end) { return null; }

  /** What is out of the tree is drawn over the scene while it goes, and what is only hidden is shown until it has gone. */
  public Animator onDisappear(ViewGroup root, TransitionValues start, int startVisibility, TransitionValues end, int endVisibility) {
    if ((mode & MODE_OUT) == 0 || start == null) return null;
    View from = start.view, to = end == null ? null : end.view, over = null, keep = null;
    if (to == null || to.getParent() == null) {
      if (to != null) over = to;
      else if (from.getParent() == null) over = from;
      else if (from.getParent() instanceof View) {
        View above = (View) from.getParent();
        if (!change(getTransitionValues(above, true), matched(above, true)).any) over = picture(root, from, above);
        else if (above.getParent() == null && above.getId() != View.NO_ID && root.findViewById(above.getId()) != null && canRemoveViews) over = from;
      }
    } else if (endVisibility == View.INVISIBLE || from == to) keep = to;
    else if (canRemoveViews) over = from;
    else over = picture(root, from, (View) from.getParent());

    if (over != null) {
      View shown = over;
      if (over.getParent() instanceof ViewGroup) ((ViewGroup) over.getParent()).removeView(over);
      int[] at = (int[]) start.values.get(PLACE), base = new int[2];
      root.getLocationOnScreen(base);
      over.offsetLeftAndRight(at[0] - base[0] - over.getLeft());
      over.offsetTopAndBottom(at[1] - base[1] - over.getTop());
      root.getOverlay().add(over);
      Animator a = onDisappear(root, over, start, end);
      if (a == null) { root.getOverlay().remove(over); return null; }
      addListener(new TransitionListenerAdapter() {
        @Override public void onTransitionPause(Transition t) { root.getOverlay().remove(shown); }
        @Override public void onTransitionResume(Transition t) { if (shown.getParent() == null) root.getOverlay().add(shown); }
        @Override public void onTransitionEnd(Transition t) { root.getOverlay().remove(shown); t.removeListener(this); }
      });
      return a;
    }
    if (keep == null) return null;
    View kept = keep;
    int was = keep.getVisibility();
    keep.setTransitionVisibility(View.VISIBLE);
    Animator a = onDisappear(root, keep, start, end);
    if (a == null) { keep.setTransitionVisibility(was); return null; }
    a.addListener(new AnimatorListenerAdapter() {
      private boolean cancelled;
      @Override public void onAnimationCancel(Animator x) { cancelled = true; }
      @Override public void onAnimationEnd(Animator x) { if (!cancelled) kept.setTransitionVisibility(endVisibility); }
    });
    return a;
  }
  /** A picture of a view that stays elsewhere in the tree. */
  private static View picture(ViewGroup root, View v, View parent) {
    Matrix m = new Matrix();
    m.setTranslate(-parent.getScrollX(), -parent.getScrollY());
    v.transformMatrixToGlobal(m);
    root.transformMatrixToLocal(m);
    RectF at = new RectF(0, 0, v.getWidth(), v.getHeight());
    m.mapRect(at);
    int w = Math.round(at.width()), h = Math.round(at.height());
    ImageView image = new ImageView(v.getContext());
    image.setScaleType(ImageView.ScaleType.CENTER_CROP);
    if (w > 0 && h > 0) {
      Bitmap b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
      Canvas c = new Canvas(b);
      m.postTranslate(-at.left, -at.top);
      c.concat(m);
      v.draw(c);
      image.setImageBitmap(b);
    }
    image.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY));
    image.layout(Math.round(at.left), Math.round(at.top), Math.round(at.right), Math.round(at.bottom));
    return image;
  }
}
