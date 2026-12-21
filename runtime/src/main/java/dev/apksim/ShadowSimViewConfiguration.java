package dev.apksim;

import android.view.ViewConfiguration;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowViewConfiguration;

/**
 * The framework's own long press and tap timeouts (400 and 100 ms), as on a device. Robolectric answers the static
 * getters with 500 and 115, but Android 17's View, GestureDetector and Editor read the instance getters
 * (getLongPressTimeoutMillis), which it leaves alone: a long press then came 100 ms before the time
 * getLongPressTimeout() gave.
 */
@Implements(ViewConfiguration.class)
public class ShadowSimViewConfiguration extends ShadowViewConfiguration {
  // No hardware menu key, as no device with a navigation bar has one (Robolectric: yes, so the usual "is there a
  // navigation bar" helper left no room for it). Its setter still wins.
  static {
    setHasPermanentMenuKey(false);
  }

  @Implementation
  protected static int getLongPressTimeout() {
    return Shadow.directlyOn(ViewConfiguration.class, "getLongPressTimeout");
  }

  @Implementation
  protected static int getTapTimeout() {
    return Shadow.directlyOn(ViewConfiguration.class, "getTapTimeout");
  }

  @Implementation
  protected static int getDoubleTapTimeout() {
    return Shadow.directlyOn(ViewConfiguration.class, "getDoubleTapTimeout");
  }

  @Implementation
  protected float getScaledVerticalScrollFactor() {
    if (Device.peek().watch()) {
      return 64f * Device.peek().density();
    }
    return Shadow.directlyOn(realViewConfiguration(), ViewConfiguration.class, "getScaledVerticalScrollFactor");
  }

  @Implementation
  protected float getScaledHorizontalScrollFactor() {
    if (Device.peek().watch()) {
      return 64f * Device.peek().density();
    }
    return Shadow.directlyOn(realViewConfiguration(), ViewConfiguration.class, "getScaledHorizontalScrollFactor");
  }

  private ViewConfiguration realViewConfiguration() {
    return org.robolectric.util.ReflectionHelpers.getField(this, "realViewConfiguration");
  }
}
