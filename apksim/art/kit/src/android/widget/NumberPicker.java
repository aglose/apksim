package android.widget;

import android.content.Context;
import android.content.res.ColorStateList;
import android.content.res.TypedArray;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.text.InputType;
import android.text.Spanned;
import android.text.TextUtils;
import android.text.method.NumberKeyListener;
import android.util.AttributeSet;
import android.view.KeyEvent;
import android.view.LayoutInflater;
import android.view.MotionEvent;
import android.view.VelocityTracker;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityNodeProvider;
import android.view.animation.DecelerateInterpolator;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import com.android.internal.Res;
import java.util.Locale;

/** A wheel of three values, the middle one chosen. It scrolls, flings, steps at a tap and takes typing in the middle. */
public class NumberPicker extends LinearLayout {
  public interface OnValueChangeListener { void onValueChange(NumberPicker picker, int oldVal, int newVal); }
  public interface OnScrollListener {
    int SCROLL_STATE_IDLE = 0, SCROLL_STATE_TOUCH_SCROLL = 1, SCROLL_STATE_FLING = 2;
    void onScrollStateChange(NumberPicker view, int scrollState);
  }
  public interface Formatter { String format(int value); }

  private static final int SHOWN = 3, MIDDLE = 1, SNAP = 300, ADJUST = 800;
  private static final int INCREMENT = 1, INPUT = 2, DECREMENT = 3;

  private final EditText input;
  private final Paint wheel = new Paint();
  private final Scroller fling, adjust;
  private final int touchSlop, minimumVelocity, maximumVelocity, dividersDistance, minHeight, maxHeight, minWidth;
  private final boolean measureWidth, hideWheel;
  private final Drawable pressed;
  private Drawable divider;
  private int dividerHeight, maxWidth, solid;
  private int min, max, value, state;
  private String[] shown;
  private Formatter formatter;
  private OnValueChangeListener onValue;
  private OnScrollListener onScroll;
  private long interval = 300;
  private int gap, element, initial, offset;
  private int flingY, adjustY;
  private boolean wrap, wrapWanted = true, dragging, ignoreMove, ignoreUp, typing;
  private float downY, lastY;
  private VelocityTracker velocity;
  private int held; // the half of the wheel under a finger: -1 up, 1 down
  private Runnable repeat, longPress;
  private Nodes nodes;

  public NumberPicker(Context context) { this(context, null); }
  public NumberPicker(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.numberPickerStyle); }
  public NumberPicker(Context context, AttributeSet attrs, int defStyleAttr) { this(context, attrs, defStyleAttr, 0); }
  public NumberPicker(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
    super(context, attrs, defStyleAttr, defStyleRes);
    int[] names = {Res.solidColor, android.R.attr.selectionDividerHeight, Res.hideWheelUntilFocused, Res.internalLayout,
        Res.internalMaxHeight, Res.internalMaxWidth, Res.internalMinHeight, Res.internalMinWidth, Res.selectionDivider,
        Res.selectionDividersDistance, Res.virtualButtonPressedDrawable};
    TypedArray a = context.obtainStyledAttributes(attrs, names, defStyleAttr, defStyleRes);
    float dp = getResources().getDisplayMetrics().density;
    solid = a.getColor(0, 0);
    dividerHeight = a.getDimensionPixelSize(1, (int) (2 * dp));
    hideWheel = a.getBoolean(2, false);
    int layout = a.getResourceId(3, Res.layout("number_picker_material"));
    maxHeight = a.getDimensionPixelSize(4, -1);
    maxWidth = a.getDimensionPixelSize(5, -1);
    minHeight = a.getDimensionPixelSize(6, -1);
    minWidth = a.getDimensionPixelSize(7, -1);
    divider = a.getDrawable(8);
    dividersDistance = a.getDimensionPixelSize(9, (int) (48 * dp));
    pressed = a.getDrawable(10);
    a.recycle();
    if (minHeight != -1 && maxHeight != -1 && minHeight > maxHeight) throw new IllegalArgumentException("minHeight > maxHeight");
    if (minWidth != -1 && maxWidth != -1 && minWidth > maxWidth) throw new IllegalArgumentException("minWidth > maxWidth");
    measureWidth = maxWidth == -1;
    if (divider != null) {
      divider.setCallback(this);
      divider.setLayoutDirection(getLayoutDirection());
      if (divider.isStateful()) divider.setState(getDrawableState());
    }
    if (pressed != null) pressed.setCallback(this);
    setWillNotDraw(false);
    LayoutInflater.from(context).inflate(layout, this, true);
    input = Res.find(this, "numberpicker_input");
    input.setOnFocusChangeListener((v, has) -> {
      if (has) input.selectAll();
      else {
        input.setSelection(0, 0);
        typed();
      }
    });
    input.setFilters(new android.text.InputFilter[] {new Typing()});
    input.setAccessibilityLiveRegion(ACCESSIBILITY_LIVE_REGION_POLITE);
    input.setRawInputType(InputType.TYPE_CLASS_NUMBER);
    input.setImeOptions(EditorInfo.IME_ACTION_DONE);
    ViewConfiguration c = ViewConfiguration.get(context);
    touchSlop = c.getScaledTouchSlop();
    minimumVelocity = c.getScaledMinimumFlingVelocity();
    maximumVelocity = c.getScaledMaximumFlingVelocity() / 8;
    wheel.setAntiAlias(true);
    wheel.setTextAlign(Paint.Align.CENTER);
    wheel.setTextSize(input.getTextSize());
    wheel.setTypeface(input.getTypeface());
    ColorStateList colors = input.getTextColors();
    wheel.setColor(colors.getColorForState(ENABLED_STATE_SET, 0xffffffff));
    fling = new Scroller(context, null, true);
    adjust = new Scroller(context, new DecelerateInterpolator(2.5f));
    refresh();
    if (getImportantForAccessibility() == IMPORTANT_FOR_ACCESSIBILITY_AUTO) setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
    if (getFocusable() == FOCUSABLE_AUTO) {
      setFocusable(FOCUSABLE);
      setFocusableInTouchMode(true);
    }
  }

  @Override protected void onMeasure(int ws, int hs) {
    super.onMeasure(within(ws, maxWidth), within(hs, maxHeight));
    setMeasuredDimension(minWidth == -1 ? getMeasuredWidth() : resolveSizeAndState(Math.max(minWidth, getMeasuredWidth()), ws, 0),
        minHeight == -1 ? getMeasuredHeight() : resolveSizeAndState(Math.max(minHeight, getMeasuredHeight()), hs, 0));
  }
  private static int within(int spec, int most) {
    if (most == -1 || MeasureSpec.getMode(spec) == MeasureSpec.EXACTLY) return spec;
    int size = MeasureSpec.getMode(spec) == MeasureSpec.AT_MOST ? Math.min(MeasureSpec.getSize(spec), most) : most;
    return MeasureSpec.makeMeasureSpec(size, MeasureSpec.EXACTLY);
  }
  @Override protected void onLayout(boolean changed, int l, int t, int r, int b) {
    int w = input.getMeasuredWidth(), h = input.getMeasuredHeight();
    int x = (getMeasuredWidth() - w) / 2, y = (getMeasuredHeight() - h) / 2;
    input.layout(x, y, x + w, y + h);
    if (!changed) return;
    int size = (int) wheel.getTextSize();
    gap = (int) ((b - t - SHOWN * size) / (float) SHOWN + .5f);
    element = size + gap;
    initial = input.getBaseline() + input.getTop() - element * MIDDLE;
    offset = initial;
    refresh();
    setVerticalFadingEdgeEnabled(true);
    setFadingEdgeLength((b - t - size) / 2);
  }
  private int dividerTop() { return (getHeight() - dividersDistance) / 2 - dividerHeight; }
  private int dividerBottom() { return dividerTop() + dividersDistance + 2 * dividerHeight; }

  // ---- touch

  @Override public boolean onInterceptTouchEvent(MotionEvent e) {
    if (!isEnabled() || e.getActionMasked() != MotionEvent.ACTION_DOWN) return false;
    release();
    getParent().requestDisallowInterceptTouchEvent(true);
    input.setVisibility(INVISIBLE);
    downY = lastY = e.getY();
    ignoreMove = ignoreUp = false;
    if (downY < dividerTop()) press(-1);
    else if (downY > dividerBottom()) press(1);
    if (!fling.isFinished() || !adjust.isFinished()) {
      fling.forceFinished(true);
      adjust.forceFinished(true);
      scrolled(OnScrollListener.SCROLL_STATE_IDLE);
      ignoreUp = true;
    } else if (held != 0) {
      hideKeyboard();
      repeat = new Runnable() {
        @Override public void run() {
          step(held > 0);
          postDelayed(this, interval);
        }
      };
      postDelayed(repeat, ViewConfiguration.getLongPressTimeout());
    } else {
      longPress = this::performLongClick;
      postDelayed(longPress, ViewConfiguration.getLongPressTimeout());
    }
    return true;
  }
  private void press(int which) { held = which; invalidate(); }
  private void release() {
    if (repeat != null) removeCallbacks(repeat);
    if (longPress != null) removeCallbacks(longPress);
    repeat = longPress = null;
    if (held != 0) press(0);
  }
  @Override public boolean onTouchEvent(MotionEvent e) {
    if (!isEnabled()) return false;
    if (velocity == null) velocity = VelocityTracker.obtain();
    velocity.addMovement(e);
    switch (e.getActionMasked()) {
      case MotionEvent.ACTION_MOVE -> {
        if (ignoreMove) return true;
        if (state != OnScrollListener.SCROLL_STATE_TOUCH_SCROLL) {
          if ((int) Math.abs(e.getY() - downY) > touchSlop) {
            release();
            scrolled(OnScrollListener.SCROLL_STATE_TOUCH_SCROLL);
          }
        } else {
          scrollBy(0, (int) (e.getY() - lastY));
          invalidate();
        }
        lastY = e.getY();
      }
      case MotionEvent.ACTION_UP -> {
        int was = held;
        boolean repeated = repeat == null && was != 0;
        release();
        velocity.computeCurrentVelocity(1000, maximumVelocity);
        int speed = (int) velocity.getYVelocity();
        if (Math.abs(speed) > minimumVelocity) {
          flingY = 0;
          fling.fling(0, speed > 0 ? 0 : Integer.MAX_VALUE, 0, speed, 0, 0, 0, Integer.MAX_VALUE);
          if (speed < 0) flingY = Integer.MAX_VALUE;
          invalidate();
          scrolled(OnScrollListener.SCROLL_STATE_FLING);
        } else {
          int moved = (int) Math.abs(e.getY() - downY);
          if (moved <= touchSlop && e.getEventTime() - e.getDownTime() < ViewConfiguration.getTapTimeout() + ViewConfiguration.getLongPressTimeout()) {
            if (ignoreUp) ignoreUp = false;
            else if (was != 0 && !repeated) step(was > 0);
            else if (was == 0) performClick();
          } else settle();
          scrolled(OnScrollListener.SCROLL_STATE_IDLE);
        }
        velocity.recycle();
        velocity = null;
      }
      case MotionEvent.ACTION_CANCEL -> {
        release();
        settle();
        scrolled(OnScrollListener.SCROLL_STATE_IDLE);
      }
      default -> {}
    }
    return true;
  }
  @Override public boolean dispatchTouchEvent(MotionEvent e) {
    int action = e.getActionMasked();
    if (action == MotionEvent.ACTION_CANCEL || action == MotionEvent.ACTION_UP) removeRepeat();
    return super.dispatchTouchEvent(e);
  }
  private void removeRepeat() { if (repeat != null) removeCallbacks(repeat); }
  @Override public boolean onGenericMotionEvent(MotionEvent e) {
    if (isEnabled() && e.getAction() == MotionEvent.ACTION_SCROLL) {
      float by = e.getAxisValue(MotionEvent.AXIS_VSCROLL);
      if (by != 0) { step(by < 0); return true; }
    }
    return super.onGenericMotionEvent(e);
  }
  @Override public boolean dispatchKeyEvent(KeyEvent e) {
    int code = e.getKeyCode();
    if (code == KeyEvent.KEYCODE_DPAD_UP || code == KeyEvent.KEYCODE_DPAD_DOWN) {
      boolean down = code == KeyEvent.KEYCODE_DPAD_DOWN;
      if (e.getAction() == KeyEvent.ACTION_DOWN && (wrap || (down ? value < max : value > min))) {
        requestFocus();
        removeRepeat();
        if (fling.isFinished()) step(down);
        return true;
      }
    }
    return super.dispatchKeyEvent(e);
  }

  // ---- scrolling: the offset is where the first of the three values is drawn

  @Override public void computeScroll() {
    Scroller s = fling;
    boolean flung = true;
    if (s.isFinished()) {
      s = adjust;
      flung = false;
      if (s.isFinished()) return;
    }
    s.computeScrollOffset();
    int y = s.getCurrY(), before = flung ? flingY : adjustY;
    scrollBy(0, y - before);
    if (flung) flingY = y; else adjustY = y;
    if (!s.isFinished()) { invalidate(); return; }
    if (flung) {
      settle();
      show();
      scrolled(OnScrollListener.SCROLL_STATE_IDLE);
    } else if (state != OnScrollListener.SCROLL_STATE_TOUCH_SCROLL) show();
  }
  @Override public void scrollBy(int x, int y) {
    int before = offset;
    if (!wrap && y > 0 && value <= min && offset + y > initial || !wrap && y < 0 && value >= max && offset + y < initial) {
      offset = initial;
      if (before != offset) onScrollChanged(0, offset, 0, before);
      return;
    }
    offset += y;
    while (offset - initial > gap) {
      offset -= element;
      choose(value - 1, true);
      if (!wrap && value <= min && offset > initial) offset = initial;
    }
    while (offset - initial < -gap) {
      offset += element;
      choose(value + 1, true);
      if (!wrap && value >= max && offset < initial) offset = initial;
    }
    if (before != offset) onScrollChanged(0, offset, 0, before);
  }
  @Override protected int computeVerticalScrollOffset() { return offset; }
  @Override protected int computeVerticalScrollRange() { return (max - min + 1) * element; }
  @Override protected int computeVerticalScrollExtent() { return getHeight(); }
  private void step(boolean up) {
    input.setVisibility(INVISIBLE);
    if (!fling.isFinished()) { fling.forceFinished(true); settle(); }
    adjustY = 0;
    adjust.startScroll(0, 0, 0, up ? -element : element, SNAP);
    invalidate();
  }
  /** Slide the nearest value into the middle. */
  private boolean settle() {
    int off = initial - offset;
    if (off == 0) return false;
    adjustY = 0;
    if (Math.abs(off) > element / 2) off += off > 0 ? -element : element;
    adjust.startScroll(0, 0, 0, off, ADJUST);
    invalidate();
    return true;
  }
  private void scrolled(int now) {
    if (state == now) return;
    state = now;
    if (onScroll != null) onScroll.onScrollStateChange(this, now);
  }

  // ---- drawing

  @Override protected void onDraw(Canvas canvas) {
    float x = getWidth() / 2f, y = offset;
    if (pressed != null && held != 0) {
      if (held > 0) pressed.setBounds(0, dividerBottom(), getWidth(), getHeight()); else pressed.setBounds(0, 0, getWidth(), dividerTop());
      pressed.setState(PRESSED_STATE_SET);
      pressed.draw(canvas);
    }
    for (int i = 0; i < SHOWN; i++) {
      String s = label(at(i - MIDDLE));
      if (i != MIDDLE || input.getVisibility() != VISIBLE) canvas.drawText(s, x, y, wheel);
      y += element;
    }
    if (divider == null) return;
    int top = dividerTop(), bottom = dividerBottom();
    divider.setBounds(0, top, getWidth(), top + dividerHeight);
    divider.draw(canvas);
    divider.setBounds(0, bottom - dividerHeight, getWidth(), bottom);
    divider.draw(canvas);
  }
  @Override protected float getTopFadingEdgeStrength() { return .9f; }
  @Override protected float getBottomFadingEdgeStrength() { return .9f; }
  @Override protected void drawableStateChanged() {
    super.drawableStateChanged();
    if (divider != null && divider.isStateful() && divider.setState(getDrawableState())) invalidateDrawable(divider);
  }
  @Override public void jumpDrawablesToCurrentState() {
    super.jumpDrawablesToCurrentState();
    if (divider != null) divider.jumpToCurrentState();
  }
  @Override protected boolean verifyDrawable(Drawable d) { return d == divider || d == pressed || super.verifyDrawable(d); }

  // ---- values

  private int at(int away) {
    int v = value + away;
    if (!wrap) return v;
    int span = max - min + 1;
    return min + Math.floorMod(v - min, span);
  }
  private String label(int v) {
    if (v < min || v > max) return "";
    return shown != null ? shown[v - min] : format(v);
  }
  private String format(int v) { return formatter != null ? formatter.format(v) : String.format(Locale.getDefault(), "%d", v); }
  private void choose(int v, boolean tell) {
    int before = value;
    int now = wrap ? min + Math.floorMod(v - min, max - min + 1) : Math.min(Math.max(v, min), max);
    if (now == before) return;
    value = now;
    if (state != OnScrollListener.SCROLL_STATE_FLING) show();
    if (tell && onValue != null) onValue.onValueChange(this, before, now);
    invalidate();
    if (tell && nodes != null) sendAccessibilityEvent(AccessibilityEvent.TYPE_VIEW_SCROLLED);
  }
  private boolean show() {
    String s = label(value);
    if (TextUtils.isEmpty(s) || s.contentEquals(input.getText())) return false;
    input.setText(s);
    return true;
  }
  private void refresh() { show(); invalidate(); }
  private void widen() {
    if (!measureWidth) return;
    float most = 0;
    if (shown == null) {
      float digit = 0;
      for (int i = 0; i <= 9; i++) digit = Math.max(digit, wheel.measureText(String.format(Locale.getDefault(), "%d", i)));
      int digits = 0;
      for (int v = max; v > 0; v /= 10) digits++;
      most = digits * digit;
    } else for (String s : shown) most = Math.max(most, wheel.measureText(s));
    int wide = (int) most + input.getPaddingLeft() + input.getPaddingRight();
    if (maxWidth != wide) {
      maxWidth = Math.max(wide, minWidth);
      invalidate();
    }
  }
  private void wrapping() { wrap = max - min >= SHOWN && wrapWanted; }

  public void setOnValueChangedListener(OnValueChangeListener l) { onValue = l; }
  public void setOnScrollListener(OnScrollListener l) { onScroll = l; }
  public void setFormatter(Formatter f) {
    if (f == formatter) return;
    formatter = f;
    refresh();
  }
  public void setValue(int v) { choose2(v); }
  private void choose2(int v) {
    int before = value;
    // Not a true modulus: a phone lands one off, and apps see that value.
    value = !wrap ? Math.min(Math.max(v, min), max) : v > max ? min + (v - max) % (max - min) - 1 : v < min ? max - (min - v) % (max - min) + 1 : v;
    if (before != value) { offset = initial; refresh(); }
  }
  public int getValue() { return value; }
  public int getMinValue() { return min; }
  public void setMinValue(int v) {
    if (min == v) return;
    if (v < 0) throw new IllegalArgumentException("minValue must be >= 0");
    min = v;
    if (min > value) value = min;
    limits();
  }
  public int getMaxValue() { return max; }
  public void setMaxValue(int v) {
    if (max == v) return;
    if (v < 0) throw new IllegalArgumentException("maxValue must be >= 0");
    max = v;
    if (max < value) value = max;
    limits();
  }
  private void limits() {
    wrapping();
    if (shown == null || shown.length > max - min) refresh();
    widen();
    invalidate();
  }
  public boolean getWrapSelectorWheel() { return wrap; }
  public void setWrapSelectorWheel(boolean v) { wrapWanted = v; wrapping(); invalidate(); }
  public void setOnLongPressUpdateInterval(long ms) { interval = ms; }
  public String[] getDisplayedValues() { return shown; }
  public void setDisplayedValues(String[] v) {
    if (shown == v) return;
    shown = v;
    input.setRawInputType(v != null ? InputType.TYPE_TEXT_FLAG_MULTI_LINE | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS : InputType.TYPE_CLASS_NUMBER);
    refresh();
    widen();
  }
  public CharSequence getDisplayedValueForCurrentSelection() { return label(value); }
  @Override public int getSolidColor() { return solid; }
  public void setTextColor(int color) {
    wheel.setColor(color);
    input.setTextColor(color);
    invalidate();
  }
  public int getTextColor() { return wheel.getColor(); }
  public void setTextSize(float px) {
    wheel.setTextSize(px);
    input.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, px);
    invalidate();
  }
  public float getTextSize() { return wheel.getTextSize(); }
  public void setSelectionDividerHeight(int px) { dividerHeight = px; invalidate(); }
  public int getSelectionDividerHeight() { return dividerHeight; }
  @Override public void setEnabled(boolean v) { super.setEnabled(v); input.setEnabled(v); }

  // ---- typing

  @Override public boolean performClick() {
    if (!super.performClick()) keyboard();
    return true;
  }
  @Override public boolean performLongClick() {
    if (!super.performLongClick()) { keyboard(); ignoreMove = true; }
    return true;
  }
  private void keyboard() {
    input.setVisibility(VISIBLE);
    input.requestFocus();
    getContext().getSystemService(InputMethodManager.class).showSoftInput(input, 0);
  }
  private void hideKeyboard() {
    InputMethodManager m = getContext().getSystemService(InputMethodManager.class);
    if (m.isActive(input)) {
      m.hideSoftInputFromWindow(getWindowToken(), 0);
      input.setVisibility(INVISIBLE);
    }
  }
  private void typed() {
    String s = String.valueOf(input.getText());
    if (TextUtils.isEmpty(s)) show(); else choose(value(s), true);
    show();
  }
  private int value(String s) {
    if (shown != null) for (int i = 0; i < shown.length; i++)
      if (shown[i].toLowerCase().startsWith(s.toLowerCase())) return min + i;
    try { return Integer.parseInt(s); } catch (NumberFormatException e) { return min; }
  }

  private final class Typing extends NumberKeyListener {
    @Override public int getInputType() { return InputType.TYPE_CLASS_TEXT; }
    @Override protected char[] getAcceptedChars() {
      char[] out = new char[30];
      for (int i = 0; i < 10; i++) { out[i] = (char) ('0' + i); out[10 + i] = (char) (0x660 + i); out[20 + i] = (char) (0x6f0 + i); }
      return out;
    }
    @Override public CharSequence filter(CharSequence source, int start, int end, Spanned dest, int from, int to) {
      if (shown == null) {
        CharSequence good = super.filter(source, start, end, dest, from, to);
        if (good == null) good = source.subSequence(start, end);
        String all = String.valueOf(dest.subSequence(0, from)) + good + dest.subSequence(to, dest.length());
        if (all.isEmpty()) return all;
        return value(all) > max || all.length() > String.valueOf(max).length() ? "" : good;
      }
      String good = String.valueOf(source.subSequence(start, end));
      if (good.isEmpty()) return "";
      String all = String.valueOf(dest.subSequence(0, from)) + good + dest.subSequence(to, dest.length());
      for (String s : shown) if (s.toLowerCase().startsWith(all.toLowerCase())) {
        int typedTo = all.length();
        input.post(() -> input.setSelection(Math.min(typedTo, input.length()), input.length())); // the rest is a guess to type over
        return s.subSequence(from, s.length());
      }
      return "";
    }
  }

  @Override protected void onDetachedFromWindow() { super.onDetachedFromWindow(); release(); }
  @Override public CharSequence getAccessibilityClassName() { return NumberPicker.class.getName(); }

  /** The field a value is typed in. Its done key keeps the value. */
  public static class CustomEditText extends EditText {
    public CustomEditText(Context context, AttributeSet attrs) { super(context, attrs); }
    @Override public void onEditorAction(int action) {
      super.onEditorAction(action);
      if (action == EditorInfo.IME_ACTION_DONE) clearFocus();
    }
  }

  // ---- what a screen reader sees: the value between two buttons

  @Override public AccessibilityNodeProvider getAccessibilityNodeProvider() {
    if (hideWheel) return super.getAccessibilityNodeProvider();
    if (nodes == null) nodes = new Nodes();
    return nodes;
  }
  private final class Nodes extends AccessibilityNodeProvider {
    @Override public AccessibilityNodeInfo createAccessibilityNodeInfo(int id) {
      int[] on = new int[2];
      getLocationOnScreen(on);
      AccessibilityNodeInfo n = AccessibilityNodeInfo.obtain();
      n.setPackageName(getContext().getPackageName());
      n.setEnabled(isEnabled());
      n.setVisibleToUser(isShown());
      Rect at;
      if (id == View.NO_ID) {
        n.setClassName(NumberPicker.class.getName());
        n.setSource(NumberPicker.this);
        if (getParentForAccessibility() instanceof View p) n.setParent(p);
        if (wrap || value > min) n.addChild(NumberPicker.this, DECREMENT);
        n.addChild(NumberPicker.this, INPUT);
        if (wrap || value < max) n.addChild(NumberPicker.this, INCREMENT);
        n.setScrollable(true);
        if (isEnabled() && (wrap || value < max)) n.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD);
        if (isEnabled() && (wrap || value > min)) n.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD);
        at = new Rect(0, 0, getWidth(), getHeight());
      } else {
        boolean up = id == INCREMENT;
        n.setClassName(id == INPUT ? EditText.class.getName() : Button.class.getName());
        n.setSource(NumberPicker.this, id);
        n.setParent(NumberPicker.this);
        n.setText(id == INPUT ? label(value) : label(at(up ? 1 : -1)));
        n.setClickable(true);
        n.setLongClickable(true);
        if (isEnabled()) n.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_CLICK);
        at = id == INPUT ? new Rect(0, dividerTop() + dividerHeight, getWidth(), dividerBottom() - dividerHeight)
            : up ? new Rect(0, dividerBottom() - dividerHeight, getWidth(), getHeight()) : new Rect(0, 0, getWidth(), dividerTop() + dividerHeight);
      }
      n.setBoundsInParent(at);
      at.offset(on[0], on[1]);
      n.setBoundsInScreen(at);
      return n;
    }
    @Override public boolean performAction(int id, int action, Bundle args) {
      if (!isEnabled()) return false;
      if (id == View.NO_ID && (action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD || action == AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)) {
        boolean up = action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD;
        if (!wrap && (up ? value >= max : value <= min)) return false;
        step(up);
        return true;
      }
      if (id == INPUT && action == AccessibilityNodeInfo.ACTION_CLICK) { performClick(); return true; }
      if ((id == INCREMENT || id == DECREMENT) && action == AccessibilityNodeInfo.ACTION_CLICK) { step(id == INCREMENT); return true; }
      return id == View.NO_ID && NumberPicker.super.performAccessibilityAction(action, args);
    }
  }
}
