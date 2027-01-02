package android.widget;

import android.content.Context;
import android.util.AttributeSet;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.View.OnLongClickListener;

/** A button that clicks on and on while it is held. */
@Deprecated public class ZoomButton extends ImageButton implements OnLongClickListener {
  private long speed = 1000;
  private boolean held;
  private final Runnable again = new Runnable() {
    @Override public void run() {
      if (!held || !isEnabled()) return;
      callOnClick();
      postDelayed(this, speed);
    }
  };
  public ZoomButton(Context context) { this(context, null); }
  public ZoomButton(Context context, AttributeSet attrs) { this(context, attrs, 0); }
  public ZoomButton(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public ZoomButton(Context context, AttributeSet attrs, int style, int res) { super(context, attrs, style, res); setOnLongClickListener(this); }
  @Override public boolean onTouchEvent(MotionEvent e) {
    if (e.getAction() == MotionEvent.ACTION_CANCEL || e.getAction() == MotionEvent.ACTION_UP) held = false;
    return super.onTouchEvent(e);
  }
  public void setZoomSpeed(long v) { speed = v; }
  @Override public boolean onLongClick(View v) { held = true; post(again); return true; }
  @Override public boolean onKeyUp(int code, KeyEvent e) { held = false; return super.onKeyUp(code, e); }
  @Override public void setEnabled(boolean on) { if (!on) setPressed(false); super.setEnabled(on); }
  @Override public boolean dispatchUnhandledMove(View focused, int direction) { clearFocus(); return super.dispatchUnhandledMove(focused, direction); }
  @Override public CharSequence getAccessibilityClassName() { return ZoomButton.class.getName(); }
}
