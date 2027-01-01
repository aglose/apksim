package android.transition;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ObjectAnimator;
import android.content.Context;
import android.content.res.TypedArray;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;

public class Fade extends Visibility {
  public static final int IN = MODE_IN, OUT = MODE_OUT;
  private static final String ALPHA = "android:fade:transitionAlpha";

  public Fade() {}
  public Fade(int mode) { setMode(mode); }
  public Fade(Context context, AttributeSet attrs) {
    super(context, attrs);
    TypedArray a = context.obtainStyledAttributes(attrs, new int[] {android.R.attr.fadingMode});
    setMode(a.getInt(0, getMode()));
    a.recycle();
  }
  @Override public void captureStartValues(TransitionValues v) { super.captureStartValues(v); v.values.put(ALPHA, v.view.getTransitionAlpha()); }
  private Animator go(View v, float from, float to) {
    if (from == to) return null;
    v.setTransitionAlpha(from);
    ObjectAnimator a = ObjectAnimator.ofFloat(v, "transitionAlpha", from, to);
    a.addListener(new AnimatorListenerAdapter() {
      private boolean layer;
      @Override public void onAnimationStart(Animator x) { if (v.hasOverlappingRendering() && v.getLayerType() == View.LAYER_TYPE_NONE) { layer = true; v.setLayerType(View.LAYER_TYPE_HARDWARE, null); } }
      @Override public void onAnimationEnd(Animator x) { v.setTransitionAlpha(1); if (layer) v.setLayerType(View.LAYER_TYPE_NONE, null); }
    });
    return a;
  }
  private static float alpha(TransitionValues v, float or) { Float f = v == null ? null : (Float) v.values.get(ALPHA); return f == null ? or : f; }
  @Override public Animator onAppear(ViewGroup root, View v, TransitionValues start, TransitionValues end) { float from = alpha(start, 0); return go(v, from == 1 ? 0 : from, 1); }
  @Override public Animator onDisappear(ViewGroup root, View v, TransitionValues start, TransitionValues end) { return go(v, alpha(start, 1), 0); }
}
