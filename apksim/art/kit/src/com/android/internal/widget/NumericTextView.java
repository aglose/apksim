package com.android.internal.widget;

import android.content.Context;
import android.graphics.Rect;
import android.util.AttributeSet;
import android.view.KeyEvent;
import android.widget.TextView;

/** The hour or minute above a clock: a number that takes digits from a keyboard while it has the focus. */
public class NumericTextView extends TextView {
  public interface OnValueChangedListener { void onValueChanged(NumericTextView view, int value, boolean isValid, boolean isFinished); }

  private int min, max = 99, digits = 2, count, value, before;
  private boolean zeros = true;
  private OnValueChangedListener listener;

  public NumericTextView(Context context, AttributeSet attrs) {
    super(context, attrs);
    setHintTextColor(getTextColors().getColorForState(new int[0], 0));
    setFocusable(true);
  }

  public final void setOnDigitEnteredListener(OnValueChangedListener l) { listener = l; }
  public final void setRange(int from, int to) {
    min = from;
    max = to;
    digits = String.valueOf(to).length();
    show();
  }
  public final void setShowLeadingZeroes(boolean v) {
    if (zeros == v) return;
    zeros = v;
    show();
  }
  public final boolean getShowLeadingZeroes() { return zeros; }
  public final void setValue(int v) {
    if (value == v) return;
    value = v;
    show();
  }
  public final int getValue() { return value; }
  private void show() { setText(String.format(zeros ? "%0" + digits + "d" : "%d", value)); }

  @Override protected void onFocusChanged(boolean has, int direction, Rect from) {
    super.onFocusChanged(has, direction, from);
    if (has) {
      before = value;
      value = count = 0;
      setHint(getText());
      setText("");
    } else {
      if (count == 0) {
        value = before;
        setText(getHint());
        setHint("");
      }
      if (value < min) value = min;
      setValue(value);
      if (listener != null) listener.onValueChanged(this, value, true, true);
    }
  }
  private static boolean digit(int code) { return code >= KeyEvent.KEYCODE_0 && code <= KeyEvent.KEYCODE_9 || code >= KeyEvent.KEYCODE_NUMPAD_0 && code <= KeyEvent.KEYCODE_NUMPAD_9 || code == KeyEvent.KEYCODE_DEL; }
  @Override public boolean onKeyDown(int code, KeyEvent e) { return digit(code) || super.onKeyDown(code, e); }
  @Override public boolean onKeyMultiple(int code, int n, KeyEvent e) { return digit(code) || super.onKeyMultiple(code, n, e); }
  @Override public boolean onKeyUp(int code, KeyEvent e) {
    if (!digit(code)) return super.onKeyUp(code, e);
    if (code == KeyEvent.KEYCODE_DEL) {
      if (count > 0) { value /= 10; count--; }
    } else if (count < digits) {
      int next = value * 10 + (code >= KeyEvent.KEYCODE_NUMPAD_0 ? code - KeyEvent.KEYCODE_NUMPAD_0 : code - KeyEvent.KEYCODE_0);
      if (next <= max) { value = next; count++; }
    }
    setText(count == 0 ? "" : String.format("%0" + count + "d", value));
    if (listener != null) listener.onValueChanged(this, value, value >= min, count >= digits || value * 10 > max);
    return true;
  }
}
