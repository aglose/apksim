package android.widget;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.TypedArray;
import android.graphics.BlendMode;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import android.util.AttributeSet;
import android.view.View;
import com.android.internal.Res;
import java.time.LocalTime;
import java.time.ZoneId;

/** A dial with hands. */
@Deprecated public class AnalogClock extends View {
  private static final int DIAL = 0, HOUR = 1, MINUTE = 2, SECOND = 3;
  private final Drawable[] parts = new Drawable[4];
  private final ColorStateList[] tints = new ColorStateList[4];
  private final BlendMode[] modes = new BlendMode[4];
  private ZoneId zone;
  private boolean seen;
  private final Runnable tick = new Runnable() {
    @Override public void run() {
      if (!seen) return;
      invalidate();
      postDelayed(this, 1000 - System.currentTimeMillis() % 1000);
    }
  };
  public AnalogClock(Context context) { this(context, null); }
  public AnalogClock(Context context, AttributeSet attrs) { this(context, attrs, 0); }
  public AnalogClock(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public AnalogClock(Context context, AttributeSet attrs, int style, int res) {
    super(context, attrs, style, res);
    int[] in = {android.R.attr.dial, android.R.attr.hand_hour, android.R.attr.hand_minute, android.R.attr.hand_second}, order = in.clone();
    java.util.Arrays.sort(order);
    TypedArray a = context.obtainStyledAttributes(attrs, order, style, res);
    for (int i = 0; i < 4; i++) parts[i] = a.getDrawable(java.util.Arrays.binarySearch(order, in[i]));
    a.recycle();
    if (parts[DIAL] == null) parts[DIAL] = context.getDrawable(Res.drawable("clock_dial"));
    if (parts[HOUR] == null) parts[HOUR] = context.getDrawable(Res.drawable("clock_hand_hour"));
    if (parts[MINUTE] == null) parts[MINUTE] = context.getDrawable(Res.drawable("clock_hand_minute"));
  }
  private void part(int i, Drawable d) { parts[i] = d; tint(i); requestLayout(); }
  private void tint(int i) {
    if (parts[i] == null || tints[i] == null && modes[i] == null) return;
    parts[i] = parts[i].mutate();
    if (tints[i] != null) parts[i].setTintList(tints[i]);
    if (modes[i] != null) parts[i].setTintBlendMode(modes[i]);
    invalidate();
  }
  public void setDial(Icon v) { part(DIAL, v.loadDrawable(getContext())); }
  public void setHourHand(Icon v) { part(HOUR, v.loadDrawable(getContext())); }
  public void setMinuteHand(Icon v) { part(MINUTE, v.loadDrawable(getContext())); }
  public void setSecondHand(Icon v) { part(SECOND, v == null ? null : v.loadDrawable(getContext())); }
  public void setDialTintList(ColorStateList v) { tints[DIAL] = v; tint(DIAL); }
  public ColorStateList getDialTintList() { return tints[DIAL]; }
  public void setHourHandTintList(ColorStateList v) { tints[HOUR] = v; tint(HOUR); }
  public ColorStateList getHourHandTintList() { return tints[HOUR]; }
  public void setMinuteHandTintList(ColorStateList v) { tints[MINUTE] = v; tint(MINUTE); }
  public ColorStateList getMinuteHandTintList() { return tints[MINUTE]; }
  public void setSecondHandTintList(ColorStateList v) { tints[SECOND] = v; tint(SECOND); }
  public ColorStateList getSecondHandTintList() { return tints[SECOND]; }
  public void setDialTintBlendMode(BlendMode v) { modes[DIAL] = v; tint(DIAL); }
  public BlendMode getDialTintBlendMode() { return modes[DIAL]; }
  public void setHourHandTintBlendMode(BlendMode v) { modes[HOUR] = v; tint(HOUR); }
  public BlendMode getHourHandTintBlendMode() { return modes[HOUR]; }
  public void setMinuteHandTintBlendMode(BlendMode v) { modes[MINUTE] = v; tint(MINUTE); }
  public BlendMode getMinuteHandTintBlendMode() { return modes[MINUTE]; }
  public void setSecondHandTintBlendMode(BlendMode v) { modes[SECOND] = v; tint(SECOND); }
  public BlendMode getSecondHandTintBlendMode() { return modes[SECOND]; }
  public String getTimeZone() { return zone == null ? null : zone.getId(); }
  public void setTimeZone(String id) { zone = id == null ? null : ZoneId.of(id); invalidate(); }

  @Override public void onVisibilityAggregated(boolean on) {
    super.onVisibilityAggregated(on);
    removeCallbacks(tick);
    seen = on;
    if (on) tick.run();
  }
  @Override protected void onDetachedFromWindow() { super.onDetachedFromWindow(); seen = false; removeCallbacks(tick); }
  @Override protected void onMeasure(int ws, int hs) {
    int wm = MeasureSpec.getMode(ws), w = MeasureSpec.getSize(ws), hm = MeasureSpec.getMode(hs), h = MeasureSpec.getSize(hs), dw = parts[DIAL].getIntrinsicWidth(), dh = parts[DIAL].getIntrinsicHeight();
    float by = Math.min(wm != MeasureSpec.UNSPECIFIED && w < dw ? (float) w / dw : 1, hm != MeasureSpec.UNSPECIFIED && h < dh ? (float) h / dh : 1);
    setMeasuredDimension(resolveSizeAndState((int) (dw * by), ws, 0), resolveSizeAndState((int) (dh * by), hs, 0));
  }
  @Override protected void onDraw(Canvas canvas) {
    super.onDraw(canvas);
    LocalTime now = zone == null ? LocalTime.now() : LocalTime.now(zone);
    float minutes = now.getMinute() + now.getSecond() / 60f, hours = now.getHour() + minutes / 60;
    int w = getWidth(), h = getHeight(), x = w / 2, y = h / 2, dw = parts[DIAL].getIntrinsicWidth(), dh = parts[DIAL].getIntrinsicHeight();
    canvas.save();
    if (w < dw || h < dh) { float by = Math.min((float) w / dw, (float) h / dh); canvas.scale(by, by, x, y); }
    float[] turn = {0, hours / 12 * 360, minutes / 60 * 360, now.getSecond() * 6f};
    for (int i = 0; i < 4; i++) {
      Drawable d = parts[i];
      if (d == null) continue;
      int pw = d.getIntrinsicWidth(), ph = d.getIntrinsicHeight();
      canvas.save();
      canvas.rotate(turn[i], x, y);
      d.setBounds(x - pw / 2, y - ph / 2, x + pw / 2, y + ph / 2);
      d.draw(canvas);
      canvas.restore();
    }
    canvas.restore();
  }
}
