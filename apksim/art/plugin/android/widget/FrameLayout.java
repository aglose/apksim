package android.widget;

import android.content.Context;
import android.view.View;
import android.view.ViewGroup;

public class FrameLayout extends ViewGroup {
  public static class LayoutParams extends MarginLayoutParams {
    public int gravity;
    public LayoutParams(int width, int height) { this(width, height, -1); }
    public LayoutParams(int width, int height, int gravity) { super(width, height); this.gravity = gravity; }
  }

  public FrameLayout(Context context) { super(context); }
  @Override protected ViewGroup.LayoutParams generateDefaultLayoutParams() { return new LayoutParams(-1, -1); }
  @Override protected void onMeasure(int w, int h) {
    int width = 0, height = 0;
    for (int i = 0; i < getChildCount(); i++) {
      View v = getChildAt(i);
      if (v.getVisibility() == GONE) continue;
      measureChild(v, w, h);
      var p = margins(v);
      width = Math.max(width, v.getMeasuredWidth() + p.leftMargin + p.rightMargin);
      height = Math.max(height, v.getMeasuredHeight() + p.topMargin + p.bottomMargin);
    }
    setMeasuredDimension(resolveSize(width + getPaddingLeft() + getPaddingRight(), w),
        resolveSize(height + getPaddingTop() + getPaddingBottom(), h));
  }
  @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
    for (int i = 0; i < getChildCount(); i++) {
      View v = getChildAt(i);
      if (v.getVisibility() == GONE) continue;
      var p = margins(v);
      int gravity = p instanceof LayoutParams params ? params.gravity : 0;
      int x = getPaddingLeft() + p.leftMargin, y = getPaddingTop() + p.topMargin;
      x += offset(gravity, getWidth() - x - getPaddingRight() - p.rightMargin - v.getMeasuredWidth());
      y += offset(gravity >> 4, getHeight() - y - getPaddingBottom() - p.bottomMargin - v.getMeasuredHeight());
      v.layout(x, y, x + v.getMeasuredWidth(), y + v.getMeasuredHeight());
    }
  }
}
