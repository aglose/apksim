package android.transition;

import android.graphics.Rect;
import android.view.View;
import android.view.ViewGroup;

/** What is nearer the epicentre moves first when it leaves, and last when it comes. */
public class CircularPropagation extends VisibilityPropagation {
  private float speed = 3;
  public void setPropagationSpeed(float v) {
    if (v == 0) throw new IllegalArgumentException("propagationSpeed may not be 0");
    speed = v;
  }
  @Override public long getStartDelay(ViewGroup root, Transition t, TransitionValues start, TransitionValues end) {
    if (start == null && end == null) return 0;
    int way = 1;
    TransitionValues where = end;
    if (end == null || getViewVisibility(start) == View.VISIBLE) { where = start; way = -1; }
    int x = getViewX(where), y = getViewY(where);
    Rect from = t.getEpicenter();
    int[] at = new int[2];
    root.getLocationOnScreen(at);
    float cx = from != null ? from.centerX() : at[0] + root.getWidth() / 2 + root.getTranslationX();
    float cy = from != null ? from.centerY() : at[1] + root.getHeight() / 2 + root.getTranslationY();
    double far = Math.hypot(cx - x, cy - y), most = Math.hypot(root.getWidth(), root.getHeight());
    long time = t.getDuration() < 0 ? 300 : t.getDuration();
    return Math.round(time * way / speed * (far / most));
  }
}
