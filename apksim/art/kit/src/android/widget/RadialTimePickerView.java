package android.widget;

import android.animation.ObjectAnimator;
import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.Rect;
import android.graphics.Region;
import android.graphics.Typeface;
import android.os.Bundle;
import android.util.AttributeSet;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.View;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityNodeProvider;
import com.android.internal.Res;

/** A clock face with one hand, for the hour or the minute. A 24-hour face has an inner circle. */
public class RadialTimePickerView extends View {
  interface OnValueSelectedListener { void onValueSelected(int pickerType, int value, boolean autoAdvance); }
  static final int HOURS = 0, MINUTES = 1;

  private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG), line = new Paint(Paint.ANTI_ALIAS_FLAG);
  private final int radius, stroke, dot, center, size, innerSize, inset, innerInset;
  private final ColorStateList numbers, innerNumbers;
  private final int hand, handOn, face;
  private final Typeface plain = Typeface.create("sans-serif", Typeface.NORMAL);
  private int cx, cy, r, hour, minute;
  private float toMinutes; // 0 shows the hours, 1 the minutes
  private boolean minutes, is24, pm, moved, input = true;
  private OnValueSelectedListener listener;
  private Nodes nodes;

  public RadialTimePickerView(Context context) { this(context, null); }
  public RadialTimePickerView(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.timePickerStyle); }
  public RadialTimePickerView(Context context, AttributeSet attrs, int defStyleAttr) { this(context, attrs, defStyleAttr, 0); }
  public RadialTimePickerView(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
    super(context, attrs);
    int[] names = {android.R.attr.numbersTextColor, android.R.attr.numbersBackgroundColor, android.R.attr.numbersSelectorColor, android.R.attr.numbersInnerTextColor};
    TypedArray a = context.obtainStyledAttributes(attrs, names, defStyleAttr, defStyleRes);
    ColorStateList outer = a.getColorStateList(0), in = a.getColorStateList(3), on = a.getColorStateList(2);
    numbers = outer != null ? outer : ColorStateList.valueOf(0xffff00ff);
    innerNumbers = in != null ? in : ColorStateList.valueOf(0xffff00ff);
    hand = on != null ? on.getColorForState(new int[] {android.R.attr.state_enabled, android.R.attr.state_activated}, 0) : 0xffff00ff;
    handOn = numbers.getColorForState(new int[] {android.R.attr.state_enabled, android.R.attr.state_activated}, 0);
    face = a.getColor(1, 0xffaaaaaa);
    a.recycle();
    Resources res = getResources();
    radius = res.getDimensionPixelSize(Res.dimen("timepicker_selector_radius"));
    stroke = res.getDimensionPixelSize(Res.dimen("timepicker_selector_stroke"));
    dot = res.getDimensionPixelSize(Res.dimen("timepicker_selector_dot_radius"));
    center = res.getDimensionPixelSize(Res.dimen("timepicker_center_dot_radius"));
    size = res.getDimensionPixelSize(Res.dimen("timepicker_text_size_normal"));
    innerSize = res.getDimensionPixelSize(Res.dimen("timepicker_text_size_inner"));
    inset = res.getDimensionPixelSize(Res.dimen("timepicker_text_inset_normal"));
    innerInset = res.getDimensionPixelSize(Res.dimen("timepicker_text_inset_inner"));
    paint.setTextAlign(Paint.Align.CENTER);
    line.setStrokeWidth(stroke);
    if (getImportantForAccessibility() == IMPORTANT_FOR_ACCESSIBILITY_AUTO) setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
  }

  void initialize(int hour, int minute, boolean is24) {
    this.is24 = is24;
    this.hour = hour;
    this.minute = minute;
    pm = hour >= 12;
    invalidate();
  }
  void setOnValueSelectedListener(OnValueSelectedListener l) { listener = l; }
  void setCurrentHour(int v) { hour = v; pm = v >= 12; invalidate(); }
  int getCurrentHour() { return hour; }
  void setCurrentMinute(int v) { minute = v; invalidate(); }
  int getCurrentMinute() { return minute; }
  boolean setAmOrPm(boolean pm) {
    if (this.pm == pm || is24) return false;
    this.pm = pm;
    hour = hour % 12 + (pm ? 12 : 0);
    invalidate();
    if (listener != null) listener.onValueSelected(HOURS, hour, false);
    return true;
  }
  boolean isPm() { return pm; }
  void setCurrentItemShowing(int which, boolean animate) {
    boolean to = which == MINUTES;
    if (to == minutes) return;
    minutes = to;
    if (animate) ObjectAnimator.ofFloat(this, "part", to ? 1 : 0).setDuration(500).start(); else setPart(to ? 1 : 0);
    if (nodes != null) sendAccessibilityEvent(android.view.accessibility.AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED);
  }
  int getCurrentItemShowing() { return minutes ? MINUTES : HOURS; }
  void setInputEnabled(boolean v) { input = v; invalidate(); }
  /** For the animation between the two faces. */
  public void setPart(float v) { toMinutes = v; invalidate(); }
  public float getPart() { return toMinutes; }

  private boolean inner(int hour) { return is24 && (hour == 0 || hour > 12); }
  private int angle(int hour) { return hour % 12 * 30; }

  @Override protected void onLayout(boolean changed, int l, int t, int right, int bottom) {
    cx = getWidth() / 2;
    cy = getHeight() / 2;
    r = Math.min(cx, cy);
  }
  @Override protected void onDraw(Canvas canvas) {
    int alpha = input ? 255 : (int) (255 * .3f + .5f);
    paint.setColor(face);
    canvas.drawCircle(cx, cy, r, paint);
    float from = r - (inner(hour) ? innerInset : inset), to = r - inset;
    float turn = (minute * 6 - angle(hour)) % 360;
    if (turn > 180) turn -= 360;
    if (turn < -180) turn += 360;
    double at = Math.toRadians(angle(hour) + turn * toMinutes);
    float length = from + (to - from) * toMinutes, x = cx + length * (float) Math.sin(at), y = cy - length * (float) Math.cos(at);
    paint.setColor(hand);
    paint.setAlpha(alpha);
    canvas.drawCircle(x, y, radius, paint);
    line.setColor(hand);
    line.setAlpha(alpha);
    canvas.drawLine(cx, cy, cx + (float) ((center + length - radius) * Math.sin(at)), cy - (float) ((center + length - radius) * Math.cos(at)), line);
    float small = minute % 5 != 0 ? toMinutes : 0;
    if (small > 0) {
      paint.setColor(handOn);
      canvas.drawCircle(x, y, dot * small, paint);
    }
    Path on = new Path();
    on.addCircle(x, y, radius, Path.Direction.CCW);
    for (boolean chosen : new boolean[] {false, true}) {
      canvas.save();
      if (chosen) canvas.clipPath(on); else canvas.clipOutPath(on);
      if (toMinutes < 1) {
        ring(canvas, size, inset, numbers, i -> String.format("%d", i == 0 ? 12 : i), chosen, (int) (alpha * (1 - toMinutes) + .5f));
        if (is24) ring(canvas, innerSize, innerInset, innerNumbers, i -> i == 0 ? "00" : String.format("%d", i + 12), chosen, (int) (alpha * (1 - toMinutes) + .5f));
      }
      if (toMinutes > 0) ring(canvas, size, inset, numbers, i -> String.format("%02d", i * 5), chosen, (int) (alpha * toMinutes + .5f));
      canvas.restore();
    }
    paint.setColor(hand);
    paint.setAlpha(alpha);
    canvas.drawCircle(cx, cy, center, paint);
  }
  private void ring(Canvas canvas, int size, int inset, ColorStateList colors, java.util.function.IntFunction<String> text, boolean chosen, int alpha) {
    paint.setTextSize(size);
    paint.setTypeface(plain);
    int color = colors.getColorForState(chosen ? new int[] {android.R.attr.state_enabled, android.R.attr.state_activated} : ENABLED_STATE_SET, 0);
    paint.setColor(color);
    paint.setAlpha((color >>> 24) * alpha / 255);
    float half = (paint.descent() + paint.ascent()) / 2;
    for (int i = 0; i < 12; i++) {
      double a = Math.toRadians(i * 30);
      canvas.drawText(text.apply(i), cx + (r - inset) * (float) Math.sin(a), cy - half - (r - inset) * (float) Math.cos(a), paint);
    }
  }

  @Override public boolean onTouchEvent(MotionEvent e) {
    if (!input) return true;
    int action = e.getActionMasked();
    if (action != MotionEvent.ACTION_MOVE && action != MotionEvent.ACTION_DOWN && action != MotionEvent.ACTION_UP) return true;
    boolean force = false, advance = false;
    if (action == MotionEvent.ACTION_DOWN) {
      moved = false;
      if (getParent() != null) getParent().requestDisallowInterceptTouchEvent(true);
    } else if (action == MotionEvent.ACTION_UP) {
      advance = true;
      force = !moved;
    }
    moved |= touch(e.getX(), e.getY(), force, advance);
    return true;
  }
  private boolean touch(float x, float y, boolean force, boolean advance) {
    double dx = x - cx, dy = y - cy, far = Math.sqrt(dx * dx + dy * dy);
    boolean in = is24 && !minutes && far <= r - (inset + innerInset) / 2;
    int middle = r - (in ? innerInset : inset);
    if (is24 && !minutes ? far < r - innerInset - radius || far > r - inset + radius : far < middle - radius || far > middle + radius) return false;
    int degrees = (int) (Math.toDegrees(Math.atan2(dy, dx)) + 90 + .5);
    if (degrees < 0) degrees += 360;
    int which, value;
    boolean changed;
    if (minutes) {
      value = Math.round(degrees / 6f) % 60;
      if (force) value = Math.round(value / 5f) * 5 % 60; // a tap means the number, a drag every minute
      changed = minute != value;
      minute = value;
      which = MINUTES;
    } else {
      int h = Math.round(degrees / 30f) % 12;
      value = is24 ? in ? h == 0 ? 0 : h + 12 : h == 0 ? 12 : h : h + (pm ? 12 : 0);
      changed = hour != value;
      hour = value;
      which = HOURS;
    }
    if (!changed && !force && !advance) return false;
    if (listener != null) listener.onValueSelected(which, value, advance);
    if (changed || force) {
      performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);
      invalidate();
    }
    return true;
  }

  @Override public AccessibilityNodeProvider getAccessibilityNodeProvider() {
    if (nodes == null) nodes = new Nodes();
    return nodes;
  }
  /** Every number is a node: its id is the value and 1. */
  private final class Nodes extends AccessibilityNodeProvider {
    private int[] values() {
      int n = minutes ? 12 : is24 ? 24 : 12;
      int[] out = new int[n];
      for (int i = 0; i < n; i++) out[i] = minutes ? i * 5 : is24 ? i : i == 0 ? 12 : i;
      return out;
    }
    @Override public AccessibilityNodeInfo createAccessibilityNodeInfo(int id) {
      AccessibilityNodeInfo n;
      if (id == View.NO_ID) {
        n = AccessibilityNodeInfo.obtain(RadialTimePickerView.this);
        onInitializeAccessibilityNodeInfo(n);
        for (int v : values()) n.addChild(RadialTimePickerView.this, v + 1);
        return n;
      }
      int v = id - 1;
      n = AccessibilityNodeInfo.obtain();
      n.setPackageName(getContext().getPackageName());
      n.setClassName(View.class.getName());
      n.setSource(RadialTimePickerView.this, id);
      n.setParent(RadialTimePickerView.this);
      n.setContentDescription(String.format(minutes ? "%02d" : "%d", v));
      n.setVisibleToUser(isShown());
      n.setEnabled(isEnabled());
      n.setSelected(minutes ? minute == v : is24 ? hour == v : hour % 12 == v % 12);
      n.setClickable(true);
      n.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_CLICK);
      double a = Math.toRadians(minutes ? v * 6 : v % 12 * 30);
      int middle = r - (!minutes && inner(v) ? innerInset : inset), x = (int) (cx + middle * Math.sin(a)), y = (int) (cy - middle * Math.cos(a));
      Rect at = new Rect(x - radius, y - radius, x + radius, y + radius);
      n.setBoundsInParent(at);
      int[] on = new int[2];
      getLocationOnScreen(on);
      at.offset(on[0], on[1]);
      n.setBoundsInScreen(at);
      return n;
    }
    @Override public boolean performAction(int id, int action, Bundle args) {
      if (id == View.NO_ID) return RadialTimePickerView.super.performAccessibilityAction(action, args);
      if (action != AccessibilityNodeInfo.ACTION_CLICK) return false;
      int v = id - 1;
      if (minutes) setCurrentMinute(v); else setCurrentHour(is24 ? v : v % 12 + (pm ? 12 : 0));
      if (listener != null) listener.onValueSelected(minutes ? MINUTES : HOURS, minutes ? v : hour, true);
      return true;
    }
  }
}
