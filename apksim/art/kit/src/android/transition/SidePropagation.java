package android.transition;

import android.graphics.Rect;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;

/** What is nearer a side moves first when it leaves by it. */
public class SidePropagation extends VisibilityPropagation {
  private float speed = 3;
  private int side = Gravity.BOTTOM;
  public void setSide(int v) { side = v; }
  public void setPropagationSpeed(float v) {
    if (v == 0) throw new IllegalArgumentException("propagationSpeed may not be 0");
    speed = v;
  }
  @Override public long getStartDelay(ViewGroup root, Transition t, TransitionValues start, TransitionValues end) {
    if (start == null && end == null) return 0;
    int way = 1;
    Rect from = t.getEpicenter();
    TransitionValues where = end;
    if (end == null || getViewVisibility(start) == View.VISIBLE) { where = start; way = -1; }
    int x = getViewX(where), y = getViewY(where);
    int[] at = new int[2];
    root.getLocationOnScreen(at);
    int l = at[0] + Math.round(root.getTranslationX()), top = at[1] + Math.round(root.getTranslationY()), r = l + root.getWidth(), b = top + root.getHeight();
    int cx = from != null ? from.centerX() : (l + r) / 2, cy = from != null ? from.centerY() : (top + b) / 2;
    boolean rtl = root.getLayoutDirection() == View.LAYOUT_DIRECTION_RTL;
    int s = side == Gravity.START ? rtl ? Gravity.RIGHT : Gravity.LEFT : side == Gravity.END ? rtl ? Gravity.LEFT : Gravity.RIGHT : side;
    float far = 0;
    if (s == Gravity.LEFT) far = r - x + Math.abs(cy - y);
    else if (s == Gravity.TOP) far = b - y + Math.abs(cx - x);
    else if (s == Gravity.RIGHT) far = x - l + Math.abs(cy - y);
    else if (s == Gravity.BOTTOM) far = y - top + Math.abs(cx - x);
    int most = s == Gravity.LEFT || s == Gravity.RIGHT ? root.getWidth() : root.getHeight();
    long time = t.getDuration() < 0 ? 300 : t.getDuration();
    return Math.round(time * way / speed * (far / most));
  }
}
