package android.view;

import android.content.Context;
import android.graphics.Canvas;
import java.util.ArrayList;
import java.util.List;

public abstract class ViewGroup extends View {
  public static class LayoutParams {
    public static final int MATCH_PARENT = -1, WRAP_CONTENT = -2;
    public int width, height;
    public LayoutParams(int width, int height) { this.width = width; this.height = height; }
  }
  public static class MarginLayoutParams extends LayoutParams {
    public int leftMargin, topMargin, rightMargin, bottomMargin;
    public MarginLayoutParams(int width, int height) { super(width, height); }
    public void setMargins(int l, int t, int r, int b) { leftMargin = l; topMargin = t; rightMargin = r; bottomMargin = b; }
  }

  private final List<View> children = new ArrayList<>();
  public ViewGroup(Context context) { super(context); }
  public int getChildCount() { return children.size(); }
  public View getChildAt(int i) { return i < 0 || i >= children.size() ? null : children.get(i); }
  protected LayoutParams generateDefaultLayoutParams() { return new LayoutParams(-2, -2); }
  public void addView(View v) { addView(v, -1); }
  public void addView(View v, int index) {
    addView(v, index, v.getLayoutParams() == null ? generateDefaultLayoutParams() : v.getLayoutParams());
  }
  public void addView(View v, int w, int h) { addView(v, new LayoutParams(w, h)); }
  public void addView(View v, LayoutParams params) { addView(v, -1, params); }
  public void addView(View v, int index, LayoutParams params) {
    if (v.parent != null) throw new IllegalStateException("child already has a parent");
    for (View ancestor = this; ancestor != null; ancestor = ancestor.parent)
      if (v == ancestor) throw new IllegalArgumentException("a view cannot contain itself");
    children.add(index < 0 ? children.size() : index, v);
    v.parent = this;
    v.setLayoutParams(params);
  }
  public void removeView(View v) { if (children.remove(v)) { v.parent = null; requestLayout(); } }
  public void removeViewAt(int index) { removeView(children.get(index)); }
  public void removeAllViews() { for (View v : children) v.parent = null; children.clear(); requestLayout(); }
  @Override public <T extends View> T findViewById(int id) {
    T found = super.findViewById(id);
    for (View child : children) if (found == null) found = child.findViewById(id);
    return found;
  }

  protected static MarginLayoutParams margins(View v) {
    LayoutParams p = v.getLayoutParams();
    return p instanceof MarginLayoutParams m ? m : new MarginLayoutParams(p.width, p.height);
  }
  private static int spec(int available, int size) {
    return MeasureSpec.makeMeasureSpec(size < 0 ? Math.max(0, available) : size,
        size == LayoutParams.WRAP_CONTENT ? MeasureSpec.AT_MOST : MeasureSpec.EXACTLY);
  }
  protected void measureChild(View child, int w, int h) {
    MarginLayoutParams p = margins(child);
    child.measure(spec(MeasureSpec.getSize(w) - getPaddingLeft() - getPaddingRight() - p.leftMargin - p.rightMargin, p.width),
        spec(MeasureSpec.getSize(h) - getPaddingTop() - getPaddingBottom() - p.topMargin - p.bottomMargin, p.height));
  }
  protected static int offset(int gravity, int free) {
    return switch (gravity & 7) { case Gravity.CENTER_HORIZONTAL -> free / 2; case Gravity.RIGHT -> free; default -> 0; };
  }
  @Override protected void dispatchDraw(Canvas canvas) {
    for (View v : List.copyOf(children)) if (v.getVisibility() == VISIBLE && v.getWidth() > 0 && v.getHeight() > 0) {
      try (Canvas child = canvas.child(v.getLeft(), v.getTop(), v.getWidth(), v.getHeight())) { v.draw(child); }
    }
  }
  @Override public boolean clickAt(int x, int y) {
    if (getVisibility() != VISIBLE || x < 0 || x >= getWidth() || y < 0 || y >= getHeight()) return false;
    for (int i = children.size() - 1; i >= 0; i--) {
      View child = children.get(i);
      if (child.clickAt(x - child.getLeft(), y - child.getTop())) return true;
    }
    return super.clickAt(x, y);
  }
}
