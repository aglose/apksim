package dev.apksim;

import android.view.InputDevice;
import android.view.MotionEvent;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowMotionEvent;

/**
 * A mouse event's cursor position, by which ViewGroup picks the child under it. Robolectric has no shadow for these two
 * natives, so they answered 0: a wheel or hover went to the view at its parent's top left corner, not the one under the
 * pointer. The framework puts a mouse's cursor at its pointer (MotionEvent.updateCursorPosition); every other event has
 * none (NaN, INVALID_CURSOR_POSITION).
 */
@Implements(MotionEvent.class)
public class ShadowSimMotionEvent extends ShadowMotionEvent {
  private static final int HISTORY_CURRENT = -0x80000000;

  @Implementation(minSdk = 29)
  protected static float nativeGetXCursorPosition(long nativePtr) {
    return cursor(nativePtr, MotionEvent.AXIS_X);
  }

  @Implementation(minSdk = 29)
  protected static float nativeGetYCursorPosition(long nativePtr) {
    return cursor(nativePtr, MotionEvent.AXIS_Y);
  }

  private static float cursor(long nativePtr, int axis) {
    if (nativeGetSource(nativePtr) != InputDevice.SOURCE_MOUSE) return Float.NaN;
    return nativeGetAxisValue(nativePtr, axis, 0, HISTORY_CURRENT);
  }
}
