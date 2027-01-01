package com.google.android.wearable.input;

import android.content.Context;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.ViewConfiguration;

/**
 * apksim's stand-in for the Wear OS shared library's rotary input, which apps built with the older
 * com.google.android.support:wearable library read the crown through (android.support.wearable.input.RotaryEncoder).
 */
public final class RotaryEncoderHelper {
  private RotaryEncoderHelper() {}

  public static boolean isFromRotaryEncoder(MotionEvent event) {
    return event.isFromSource(InputDevice.SOURCE_ROTARY_ENCODER);
  }

  public static float getRotaryAxisValue(MotionEvent event) {
    return event.getAxisValue(MotionEvent.AXIS_SCROLL);
  }

  /** Pixels per unit of {@link #getRotaryAxisValue}. */
  public static float getScaledScrollFactor(Context context) {
    return ViewConfiguration.get(context).getScaledVerticalScrollFactor();
  }
}
