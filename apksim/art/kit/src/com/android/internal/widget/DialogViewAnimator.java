package com.android.internal.widget;

import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import android.widget.ViewAnimator;
import java.util.ArrayList;

/** An animator as large as its children that name a size. The ones that want to fill it do not make it larger. */
public class DialogViewAnimator extends ViewAnimator {
  public DialogViewAnimator(Context context) { super(context); }
  public DialogViewAnimator(Context context, AttributeSet attrs) { super(context, attrs); }

  @Override protected void onMeasure(int ws, int hs) {
    boolean loose = MeasureSpec.getMode(ws) != MeasureSpec.EXACTLY || MeasureSpec.getMode(hs) != MeasureSpec.EXACTLY;
    int w = 0, h = 0, state = 0;
    ArrayList<View> fill = new ArrayList<>();
    for (int i = 0; i < getChildCount(); i++) {
      View c = getChildAt(i);
      if (!getMeasureAllChildren() && c.getVisibility() == GONE) continue;
      LayoutParams lp = (LayoutParams) c.getLayoutParams();
      boolean wide = lp.width == LayoutParams.MATCH_PARENT, high = lp.height == LayoutParams.MATCH_PARENT;
      if (loose && (wide || high)) fill.add(c);
      measureChildWithMargins(c, ws, 0, hs, 0);
      if (loose && !wide) w = Math.max(w, c.getMeasuredWidth() + lp.leftMargin + lp.rightMargin);
      if (loose && !high) h = Math.max(h, c.getMeasuredHeight() + lp.topMargin + lp.bottomMargin);
      state = combineMeasuredStates(state, c.getMeasuredState());
    }
    w = Math.max(w + getPaddingLeft() + getPaddingRight(), getSuggestedMinimumWidth());
    h = Math.max(h + getPaddingTop() + getPaddingBottom(), getSuggestedMinimumHeight());
    setMeasuredDimension(resolveSizeAndState(w, ws, state), resolveSizeAndState(h, hs, state << MEASURED_HEIGHT_STATE_SHIFT));
    int in = MeasureSpec.makeMeasureSpec(getMeasuredWidth(), MeasureSpec.EXACTLY), on = MeasureSpec.makeMeasureSpec(getMeasuredHeight(), MeasureSpec.EXACTLY);
    for (View c : fill) {
      LayoutParams lp = (LayoutParams) c.getLayoutParams();
      int x = getPaddingLeft() + getPaddingRight() + lp.leftMargin + lp.rightMargin, y = getPaddingTop() + getPaddingBottom() + lp.topMargin + lp.bottomMargin;
      c.measure(getChildMeasureSpec(lp.width == LayoutParams.MATCH_PARENT ? in : ws, x, lp.width),
          getChildMeasureSpec(lp.height == LayoutParams.MATCH_PARENT ? on : hs, y, lp.height));
    }
  }
}
