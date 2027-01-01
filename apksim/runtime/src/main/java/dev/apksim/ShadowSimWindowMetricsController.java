package dev.apksim;

import android.app.WindowConfiguration;
import android.graphics.Rect;
import android.os.IBinder;
import android.view.Display;
import android.view.InsetsState;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.window.WindowMetricsController;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/**
 * WindowMetrics.getWindowInsets (getCurrentWindowMetrics, getMaximumWindowMetrics) with the display's bars and cutout.
 * The framework asks the window manager for the display's insets state, and Robolectric's window manager leaves it
 * empty from API 33 on, so code that takes the bars off the bounds (the documented replacement of Display.getSize)
 * got the whole screen. Here it is the state the app's windows get theirs from: SystemBars' bars, a bar the app hid
 * not visible, and the skin's cutout. Built when an app asks for the insets, not with the metrics.
 */
@Implements(value = WindowMetricsController.class, isInAndroidSdk = false)
public class ShadowSimWindowMetricsController {
  @Implementation
  protected static WindowInsets getWindowInsetsFromServerForDisplay(int displayId, IBinder token, Rect bounds,
      boolean isScreenRound, @WindowConfiguration.ActivityType int activityType) {
    InsetsState state = new InsetsState();
    if (displayId == Display.DEFAULT_DISPLAY) {
      SystemBars.into(state);
      SkinShape.into(state);
    }
    return state.calculateInsets(bounds, bounds, null, isScreenRound, WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING,
        0, View.SYSTEM_UI_FLAG_VISIBLE, WindowManager.LayoutParams.INVALID_WINDOW_TYPE, activityType, null);
  }
}
