package android.widget;

import android.content.Context;
import android.text.format.DateFormat;
import android.util.AttributeSet;
import java.util.Calendar;

@Deprecated public class DigitalClock extends TextView {
  private boolean stopped;
  private final Runnable tick = new Runnable() {
    @Override public void run() {
      if (stopped) return;
      Calendar now = Calendar.getInstance();
      setText(DateFormat.getTimeFormat(getContext()).format(now.getTime()));
      invalidate();
      postDelayed(this, 1000 - now.get(Calendar.MILLISECOND));
    }
  };
  public DigitalClock(Context context) { super(context); }
  public DigitalClock(Context context, AttributeSet attrs) { super(context, attrs); }
  @Override protected void onAttachedToWindow() { stopped = false; super.onAttachedToWindow(); tick.run(); }
  @Override protected void onDetachedFromWindow() { super.onDetachedFromWindow(); stopped = true; }
  @Override public CharSequence getAccessibilityClassName() { return DigitalClock.class.getName(); }
}
