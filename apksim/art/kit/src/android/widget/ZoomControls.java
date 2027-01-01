package android.widget;

import android.content.Context;
import android.util.AttributeSet;
import android.view.LayoutInflater;
import android.view.MotionEvent;
import android.view.View;
import android.view.animation.AlphaAnimation;
import com.android.internal.Res;

@Deprecated public class ZoomControls extends LinearLayout {
  private final ZoomButton in, out;
  public ZoomControls(Context context) { this(context, null); }
  public ZoomControls(Context context, AttributeSet attrs) {
    super(context, attrs);
    setFocusable(false);
    LayoutInflater.from(context).inflate(Res.layout("zoom_controls"), this, true);
    in = Res.find(this, "zoomIn");
    out = Res.find(this, "zoomOut");
  }
  public void setOnZoomInClickListener(View.OnClickListener l) { in.setOnClickListener(l); }
  public void setOnZoomOutClickListener(View.OnClickListener l) { out.setOnClickListener(l); }
  public void setZoomSpeed(long v) { in.setZoomSpeed(v); out.setZoomSpeed(v); }
  @Override public boolean onTouchEvent(MotionEvent e) { return true; }
  public void show() { fade(View.VISIBLE, 0, 1); }
  public void hide() { fade(View.GONE, 1, 0); }
  private void fade(int visibility, float from, float to) {
    AlphaAnimation a = new AlphaAnimation(from, to);
    a.setDuration(500);
    startAnimation(a);
    setVisibility(visibility);
  }
  public void setIsZoomInEnabled(boolean v) { in.setEnabled(v); }
  public void setIsZoomOutEnabled(boolean v) { out.setEnabled(v); }
  @Override public boolean hasFocus() { return in.hasFocus() || out.hasFocus(); }
  @Override public CharSequence getAccessibilityClassName() { return ZoomControls.class.getName(); }
}
