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
}
