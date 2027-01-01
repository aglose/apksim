package android.widget;

import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.util.AttributeSet;
import android.view.MotionEvent;
import android.view.PointerIcon;
import android.view.View;
import android.view.View.OnFocusChangeListener;
import com.android.internal.Res;

/** The row of labels of a TabHost. */
public class TabWidget extends LinearLayout implements OnFocusChangeListener {
  interface OnTabSelectionChanged { void onTabSelectionChanged(int index, boolean clicked); }
  private OnTabSelectionChanged listener;
  private int selected = -1;
  private Drawable left, right;
  private boolean strips;

  public TabWidget(Context context) { this(context, null); }
  public TabWidget(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.tabWidgetStyle); }
  public TabWidget(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public TabWidget(Context context, AttributeSet attrs, int style, int res) {
    super(context, attrs, style, res);
    int[] in = {android.R.attr.tabStripLeft, android.R.attr.tabStripRight, android.R.attr.tabStripEnabled};
    java.util.Arrays.sort(in);
    TypedArray a = context.obtainStyledAttributes(attrs, in, style, res);
    left = a.getDrawable(java.util.Arrays.binarySearch(in, android.R.attr.tabStripLeft));
    right = a.getDrawable(java.util.Arrays.binarySearch(in, android.R.attr.tabStripRight));
    strips = a.getBoolean(java.util.Arrays.binarySearch(in, android.R.attr.tabStripEnabled), true);
    a.recycle();
    setChildrenDrawingOrderEnabled(true);
  }
  void setTabSelectionListener(OnTabSelectionChanged l) { listener = l; }

  public View getChildTabViewAt(int index) { return getChildAt(index); }
  public int getTabCount() { return getChildCount(); }
  @Override public void setDividerDrawable(Drawable d) { super.setDividerDrawable(d); }
  public void setDividerDrawable(int id) { setDividerDrawable(getContext().getDrawable(id)); }
  public void setLeftStripDrawable(Drawable d) { left = d; requestLayout(); invalidate(); }
  public void setLeftStripDrawable(int id) { setLeftStripDrawable(getContext().getDrawable(id)); }
  public Drawable getLeftStripDrawable() { return left; }
  public void setRightStripDrawable(Drawable d) { right = d; requestLayout(); invalidate(); }
  public void setRightStripDrawable(int id) { setRightStripDrawable(getContext().getDrawable(id)); }
  public Drawable getRightStripDrawable() { return right; }
  public void setStripEnabled(boolean v) { strips = v; invalidate(); }
  public boolean isStripEnabled() { return strips; }

  @Override protected int getChildDrawingOrder(int count, int i) {
    if (selected == -1) return i;
    return i == count - 1 ? selected : i >= selected ? i + 1 : i;
  }
  @Override public void childDrawableStateChanged(View child) {
    if (getTabCount() > 0 && selected >= 0 && child == getChildTabViewAt(selected)) invalidate();
    super.childDrawableStateChanged(child);
  }
  @Override public void dispatchDraw(Canvas canvas) {
    super.dispatchDraw(canvas);
    if (getTabCount() == 0 || !strips || selected < 0) return;
    View on = getChildTabViewAt(selected);
    int bottom = getHeight();
    if (left != null) {
      left.setState(on.getDrawableState());
      left.setBounds(Math.min(0, on.getLeft() - left.getIntrinsicWidth()), bottom - left.getIntrinsicHeight(), on.getLeft(), bottom);
      left.draw(canvas);
    }
    if (right != null) {
      right.setState(on.getDrawableState());
      right.setBounds(on.getRight(), bottom - right.getIntrinsicHeight(), Math.max(getWidth(), on.getRight() + right.getIntrinsicWidth()), bottom);
      right.draw(canvas);
    }
  }
  public void setCurrentTab(int index) {
    if (index < 0 || index >= getTabCount() || index == selected) return;
    if (selected != -1) getChildTabViewAt(selected).setSelected(false);
    selected = index;
    getChildTabViewAt(selected).setSelected(true);
  }
  public void focusCurrentTab(int index) {
    int old = selected;
    setCurrentTab(index);
    if (old != index) getChildTabViewAt(index).requestFocus();
  }
  @Override public void setEnabled(boolean on) {
    super.setEnabled(on);
    for (int i = 0; i < getTabCount(); i++) getChildTabViewAt(i).setEnabled(on);
  }
  @Override public void addView(View child) {
    if (child.getLayoutParams() == null) {
      LayoutParams lp = new LayoutParams(0, LayoutParams.MATCH_PARENT, 1);
      lp.setMargins(0, 0, 0, 0);
      child.setLayoutParams(lp);
    }
    child.setFocusable(true);
    child.setClickable(true);
    super.addView(child);
    int index = getTabCount() - 1;
    child.setOnClickListener(v -> { if (listener != null) listener.onTabSelectionChanged(index, true); });
  }
  @Override public void removeAllViews() { super.removeAllViews(); selected = -1; }
  @Override protected void onSizeChanged(int w, int h, int oldW, int oldH) { super.onSizeChanged(w, h, oldW, oldH); invalidate(); }
  @Override public void onFocusChange(View v, boolean hasFocus) {} // moving the focus over the tabs does not choose one
  @Override public CharSequence getAccessibilityClassName() { return TabWidget.class.getName(); }
  @Override public PointerIcon onResolvePointerIcon(MotionEvent e, int index) { return isEnabled() ? super.onResolvePointerIcon(e, index) : null; }

  static int layout(Context context, AttributeSet attrs, int style, int res) {
    TypedArray a = context.obtainStyledAttributes(attrs, new int[] {Res.tabLayout}, style, res);
    int id = a.getResourceId(0, 0);
    a.recycle();
    return id != 0 ? id : Res.layout("tab_indicator_holo");
  }
}
