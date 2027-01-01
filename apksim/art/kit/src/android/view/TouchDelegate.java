package android.view;

import android.graphics.Rect;
import android.graphics.Region;
import android.view.accessibility.AccessibilityNodeInfo$TouchDelegateInfo;
import java.util.Collections;

/** Gives a view touches on a larger area than its own. Its parent holds it and asks it. */
public class TouchDelegate {
  public static final int ABOVE = 1, BELOW = 2, TO_LEFT = 4, TO_RIGHT = 8;
  private final View view;
  private final Rect bounds, near;
  private final int slop;
  private boolean ours;

  public TouchDelegate(Rect bounds, View delegateView) {
    this.bounds = bounds;
    view = delegateView;
    slop = ViewConfiguration.get(delegateView.getContext()).getScaledTouchSlop();
    near = new Rect(bounds);
    near.inset(-slop, -slop);
  }
  public boolean onTouchEvent(MotionEvent e) {
    int x = (int) e.getX(), y = (int) e.getY();
    boolean send = false, in = true;
    switch (e.getActionMasked()) {
      case MotionEvent.ACTION_DOWN: send = ours = bounds.contains(x, y); break;
      case MotionEvent.ACTION_CANCEL: send = ours; ours = false; break;
      default: send = ours; if (send) in = near.contains(x, y);
    }
    if (!send) return false;
    if (in) e.setLocation(view.getWidth() / 2, view.getHeight() / 2); else e.setLocation(-(slop * 2), -(slop * 2));
    return view.dispatchTouchEvent(e);
  }
  public boolean onTouchExplorationHoverEvent(MotionEvent e) { return false; } // no screen reader explores by touch
  public AccessibilityNodeInfo$TouchDelegateInfo getTouchDelegateInfo() {
    return new AccessibilityNodeInfo$TouchDelegateInfo(Collections.singletonMap(new Region(bounds), view));
  }
}
