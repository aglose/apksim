package com.google.android.wearable.input;

import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.util.DisplayMetrics;
import android.view.KeyEvent;

/**
 * apksim's stand-in for the Wear OS shared library's hardware buttons, which androidx.wear.input.WearableButtons reads.
 * apksim's watches have the button every watch has (the crown, KEYCODE_STEM_PRIMARY, at three o'clock) and one
 * multifunction button (KEYCODE_STEM_1, at four). The {@code key} control command presses them, and any other. A device
 * that is no watch has none: a phone app may bring the library too.
 */
public final class WearableInputDevice {
  public static final String X_KEY = "x_key";
  public static final String Y_KEY = "y_key";
  public static final String X_KEY_ROTATED = "x_key_rotated";
  public static final String Y_KEY_ROTATED = "y_key_rotated";

  private WearableInputDevice() {}

  private static boolean watch(Context context) {
    return context.getPackageManager().hasSystemFeature(PackageManager.FEATURE_WATCH);
  }

  /** Never null: the older com.google.android.support:wearable reads its length unchecked. */
  public static int[] getAvailableButtonKeyCodes(Context context) {
    if (!watch(context)) return new int[0];
    return new int[] {KeyEvent.KEYCODE_STEM_PRIMARY, KeyEvent.KEYCODE_STEM_1};
  }

  /**
   * Where a button is: the point of the round screen's edge beside it, in pixels, the watch upright. Empty for a button
   * the watch lacks. The rotated point is for a watch worn the other way up (its display turned by 180 degrees).
   */
  public static Bundle getButtonInfo(Context context, int keyCode) {
    Bundle info = new Bundle();
    if (!watch(context)) return info;
    double clockwiseFromEast;
    if (keyCode == KeyEvent.KEYCODE_STEM_PRIMARY) clockwiseFromEast = 0;
    else if (keyCode == KeyEvent.KEYCODE_STEM_1) clockwiseFromEast = Math.PI / 6;
    else return info;
    DisplayMetrics screen = context.getResources().getDisplayMetrics();
    float radiusX = screen.widthPixels / 2f, radiusY = screen.heightPixels / 2f;
    float x = (float) (radiusX * Math.cos(clockwiseFromEast)), y = (float) (radiusY * Math.sin(clockwiseFromEast));
    info.putFloat(X_KEY, radiusX + x);
    info.putFloat(Y_KEY, radiusY + y);
    info.putFloat(X_KEY_ROTATED, radiusX - x);
    info.putFloat(Y_KEY_ROTATED, radiusY - y);
    return info;
  }
}
