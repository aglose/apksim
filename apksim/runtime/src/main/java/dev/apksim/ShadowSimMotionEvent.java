package dev.apksim;

import android.view.InputDevice;
import android.view.MotionEvent;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowMotionEvent;

/**
 * A mouse event's cursor position, by which ViewGroup picks the child under it. Robolectric has no shadow for these two
 * natives, so they answered 0: a wheel or hover went to the view at its parent's top left corner, not the one under the
 * pointer. The framework puts a mouse's cursor at its pointer (MotionEvent.updateCursorPosition); every other event has
 * none (NaN, INVALID_CURSOR_POSITION).
 *
 * <p>And {@code split}, by which ViewGroup gives each of two views the finger that is on it ({@link #splitWhole}).
 */
@Implements(MotionEvent.class)
public class ShadowSimMotionEvent extends ShadowMotionEvent {
  private static final int HISTORY_CURRENT = -0x80000000;

  @RealObject private MotionEvent real;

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

  /**
   * As Input.cpp's MotionEvent::splitFrom: the times, the place in the window and the history of the whole event, for
   * the fingers in {@code idBits}. Robolectric's hands nanoseconds to {@code obtain}, which takes milliseconds, so the
   * times were a million times too large; it leaves out the offset, so x and y were off by where the parent is; and of
   * an event with history it takes the oldest sample's place and drops the rest. Its action and fingers are right.
   */
  @Implementation(minSdk = 35, methodName = "split")
  protected MotionEvent splitWhole(int idBits) {
    MotionEvent part = split(idBits);
    int count = part.getPointerCount();
    int[] from = new int[count];
    MotionEvent.PointerProperties[] fingers = new MotionEvent.PointerProperties[count];
    for (int i = 0; i < count; i++) {
      from[i] = real.findPointerIndex(part.getPointerId(i));
      real.getPointerProperties(from[i], fingers[i] = new MotionEvent.PointerProperties());
    }
    float dx = real.getX() - real.getRawX(), dy = real.getY() - real.getRawY();
    int last = real.getHistorySize();
    MotionEvent m = MotionEvent.obtain(real.getDownTime(), last == 0 ? real.getEventTime() : real.getHistoricalEventTime(0),
        part.getAction(), count, fingers, coords(from, 0, dx, dy), real.getMetaState(), real.getButtonState(),
        real.getXPrecision(), real.getYPrecision(), real.getDeviceId(), real.getEdgeFlags(), real.getSource(),
        real.getDisplayId(), real.getFlags(), real.getClassification());
    part.recycle();
    for (int h = 1; h <= last; h++) {
      m.addBatch(h == last ? real.getEventTime() : real.getHistoricalEventTime(h), coords(from, h, dx, dy), real.getMetaState());
    }
    m.offsetLocation(dx, dy);
    return m;
  }

  /** The fingers' places on the screen in sample {@code h}, the event's own after its history. */
  private MotionEvent.PointerCoords[] coords(int[] from, int h, float dx, float dy) {
    MotionEvent.PointerCoords[] at = new MotionEvent.PointerCoords[from.length];
    for (int i = 0; i < from.length; i++) {
      at[i] = new MotionEvent.PointerCoords();
      if (h == real.getHistorySize()) real.getPointerCoords(from[i], at[i]);
      else real.getHistoricalPointerCoords(from[i], h, at[i]);
      at[i].x -= dx;
      at[i].y -= dy;
    }
    return at;
  }
}
