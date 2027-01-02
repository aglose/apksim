package android.widget;

import android.content.Context;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;

/** One row or column. Distribute the remaining main-axis space among weighted children. */
public class LinearLayout extends ViewGroup {
  public static final int HORIZONTAL = 0, VERTICAL = 1;
  public static class LayoutParams extends MarginLayoutParams {
    public float weight;
    public int gravity = -1;
    public LayoutParams(int width, int height) { this(width, height, 0); }
    public LayoutParams(int width, int height, float weight) { super(width, height); this.weight = weight; }
  }

  private boolean vertical;
  private int gravity = Gravity.START | Gravity.TOP;
  private int length;
  public LinearLayout(Context context) { super(context); }
  public void setOrientation(int orientation) { vertical = orientation == VERTICAL; requestLayout(); }
  public int getOrientation() { return vertical ? VERTICAL : HORIZONTAL; }
  public void setGravity(int value) { gravity = value; requestLayout(); }
  @Override protected ViewGroup.LayoutParams generateDefaultLayoutParams() {
    return new LayoutParams(vertical ? LayoutParams.MATCH_PARENT : LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT);
  }

  @Override protected void onMeasure(int w, int h) {
    int horizontal = getPaddingLeft() + getPaddingRight(), pad = getPaddingTop() + getPaddingBottom();
    length = vertical ? pad : horizontal;
    int cross = 0;
    float total = 0;
    for (int i = 0; i < getChildCount(); i++) {
      View child = getChildAt(i);
      if (child.getVisibility() == GONE) continue;
      measureChild(child, w, h);
      var p = margins(child);
      if (p instanceof LayoutParams lp && lp.weight > 0) total += lp.weight;
      int width = child.getMeasuredWidth() + p.leftMargin + p.rightMargin;
      int height = child.getMeasuredHeight() + p.topMargin + p.bottomMargin;
      length += vertical ? height : width;
      cross = Math.max(cross, vertical ? width : height);
    }
    setMeasuredDimension(resolveSize(vertical ? cross + horizontal : length, w),
        resolveSize(vertical ? length : cross + pad, h));
    int remaining = (vertical ? getMeasuredHeight() : getMeasuredWidth()) - length;
    for (int i = 0; i < getChildCount() && total > 0 && remaining != 0; i++) {
      View child = getChildAt(i);
      if (child.getVisibility() == GONE || !(child.getLayoutParams() instanceof LayoutParams lp) || lp.weight <= 0) continue;
      int width = child.getMeasuredWidth(), height = child.getMeasuredHeight();
      int share = Math.max(-(vertical ? height : width), (int) (remaining * lp.weight / total));
      total -= lp.weight;
      remaining -= share;
      length += share;
      child.measure(MeasureSpec.EXACTLY | (vertical ? width : width + share),
          MeasureSpec.EXACTLY | (vertical ? height + share : height));
    }
  }

  @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
    int cursor = vertical ? getPaddingTop() + offset(gravity >> 4, getHeight() - length)
        : getPaddingLeft() + offset(gravity, getWidth() - length);
    for (int i = 0; i < getChildCount(); i++) {
      View child = getChildAt(i);
      if (child.getVisibility() == GONE) continue;
      var p = margins(child);
      int align = p instanceof LayoutParams lp && lp.gravity >= 0 ? lp.gravity : gravity;
      int w = child.getMeasuredWidth(), h = child.getMeasuredHeight();
      int x = (vertical ? getPaddingLeft() : cursor) + p.leftMargin;
      int y = (vertical ? cursor : getPaddingTop()) + p.topMargin;
      if (vertical) {
        x += offset(align, getWidth() - x - getPaddingRight() - p.rightMargin - w);
        cursor = y + h + p.bottomMargin;
      } else {
        y += offset(align >> 4, getHeight() - y - getPaddingBottom() - p.bottomMargin - h);
        cursor = x + w + p.rightMargin;
      }
      child.layout(x, y, x + w, y + h);
    }
  }
}
