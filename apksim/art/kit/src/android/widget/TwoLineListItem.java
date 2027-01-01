package android.widget;

import android.content.Context;
import android.util.AttributeSet;

@Deprecated public class TwoLineListItem extends RelativeLayout {
  private TextView first, second;
  public TwoLineListItem(Context context) { this(context, null, 0); }
  public TwoLineListItem(Context context, AttributeSet attrs) { this(context, attrs, 0); }
  public TwoLineListItem(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public TwoLineListItem(Context context, AttributeSet attrs, int style, int res) { super(context, attrs, style, res); }
  @Override protected void onFinishInflate() {
    super.onFinishInflate();
    first = findViewById(android.R.id.text1);
    second = findViewById(android.R.id.text2);
  }
  public TextView getText1() { return first; }
  public TextView getText2() { return second; }
  @Override public CharSequence getAccessibilityClassName() { return TwoLineListItem.class.getName(); }
}
