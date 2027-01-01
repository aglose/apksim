package android.transition;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ValueAnimator;
import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.Path;
import android.graphics.PathMeasure;
import android.graphics.Rect;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;

/** A view goes from its old place and size to the new ones. */
public class ChangeBounds extends Transition {
  private static final String BOUNDS = "android:changeBounds:bounds", CLIP = "android:changeBounds:clip", PARENT = "android:changeBounds:parent";
  private boolean clip;

  public ChangeBounds() {}
  public ChangeBounds(Context context, AttributeSet attrs) {
    super(context, attrs);
    TypedArray a = context.obtainStyledAttributes(attrs, new int[] {android.R.attr.resizeClip});
    setResizeClip(a.getBoolean(0, false));
    a.recycle();
  }
  public void setResizeClip(boolean v) { clip = v; }
  public boolean getResizeClip() { return clip; }
  @Deprecated public void setReparent(boolean v) { throw new UnsupportedOperationException("ChangeBounds.setReparent"); }
  @Override public String[] getTransitionProperties() { return new String[] {BOUNDS, CLIP, PARENT}; }
  private void note(TransitionValues v) {
    View w = v.view;
    if (!w.isLaidOut() && w.getWidth() == 0 && w.getHeight() == 0) return;
    v.values.put(BOUNDS, new Rect(w.getLeft(), w.getTop(), w.getRight(), w.getBottom()));
    v.values.put(PARENT, w.getParent());
    if (clip) v.values.put(CLIP, w.getClipBounds());
  }
  @Override public void captureStartValues(TransitionValues v) { note(v); }
  @Override public void captureEndValues(TransitionValues v) { note(v); }

  @Override public Animator createAnimator(ViewGroup root, TransitionValues start, TransitionValues end) {
    if (start == null || end == null || start.values.get(PARENT) == null || end.values.get(PARENT) == null) return null;
    Rect a = (Rect) start.values.get(BOUNDS), b = (Rect) end.values.get(BOUNDS), ca = (Rect) start.values.get(CLIP), cb = (Rect) end.values.get(CLIP);
    if (a == null || b == null || a.equals(b) && java.util.Objects.equals(ca, cb)) return null;
    View view = end.view;
    int w1 = a.width(), h1 = a.height(), w2 = b.width(), h2 = b.height();
    boolean sizes = clip && (w1 != w2 || h1 != h2);
    if (sizes) view.setLeftTopRightBottom(a.left, a.top, a.left + Math.max(w1, w2), a.top + Math.max(h1, h2)); else view.setLeftTopRightBottom(a.left, a.top, a.right, a.bottom);
    Way corner = new Way(getPathMotion().getPath(a.left, a.top, b.left, b.top)), other = new Way(getPathMotion().getPath(a.right, a.bottom, b.right, b.bottom));
    Rect from = ca != null ? ca : new Rect(0, 0, w1, h1), to = cb != null ? cb : new Rect(0, 0, w2, h2);
    if (sizes) view.setClipBounds(from);
    ValueAnimator run = ValueAnimator.ofFloat(0, 1);
    run.addUpdateListener(x -> {
      float f = x.getAnimatedFraction();
      float[] p = corner.at(f), q = other.at(f);
      int l = Math.round(p[0]), t = Math.round(p[1]);
      if (sizes) {
        view.setLeftTopRightBottom(l, t, l + Math.max(w1, w2), t + Math.max(h1, h2));
        view.setClipBounds(new Rect(mix(from.left, to.left, f), mix(from.top, to.top, f), mix(from.right, to.right, f), mix(from.bottom, to.bottom, f)));
      } else view.setLeftTopRightBottom(l, t, Math.round(q[0]), Math.round(q[1]));
    });
    if (sizes) run.addListener(new AnimatorListenerAdapter() {
      private boolean cancelled;
      @Override public void onAnimationCancel(Animator x) { cancelled = true; }
      @Override public void onAnimationEnd(Animator x) { if (!cancelled) { view.setClipBounds(cb); view.setLeftTopRightBottom(b.left, b.top, b.right, b.bottom); } }
    });
    if (view.getParent() instanceof ViewGroup) { // a layout meanwhile would put it at the end at once
      ViewGroup parent = (ViewGroup) view.getParent();
      parent.suppressLayout(true);
      addListener(new TransitionListenerAdapter() {
        private boolean cancelled;
        @Override public void onTransitionCancel(Transition t) { parent.suppressLayout(false); cancelled = true; }
        @Override public void onTransitionEnd(Transition t) { if (!cancelled) parent.suppressLayout(false); t.removeListener(this); }
        @Override public void onTransitionPause(Transition t) { parent.suppressLayout(false); }
        @Override public void onTransitionResume(Transition t) { parent.suppressLayout(true); }
      });
    }
    return run;
  }
  private static int mix(int a, int b, float f) { return Math.round(a + (b - a) * f); }
  /** A place along a path by the part of the way gone. */
  static final class Way {
    private final PathMeasure m;
    private final float[] at = new float[2], end = new float[2];
    private final float length;
    Way(Path p) {
      m = new PathMeasure(p, false);
      length = m.getLength();
      m.getPosTan(length, end, null);
      if (length == 0) { android.graphics.RectF r = new android.graphics.RectF(); p.computeBounds(r, true); end[0] = r.left; end[1] = r.top; }
    }
    float[] at(float f) {
      if (length == 0 || f >= 1) return end;
      m.getPosTan(length * f, at, null);
      return at;
    }
  }
}
