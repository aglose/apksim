package dev.apksim;

import android.util.SparseArray;
import android.view.MotionEvent;
import android.view.VelocityTracker;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/**
 * A finger's speed, as a device works it out (libinput's VelocityTracker.cpp with its default strategy, LSQ2): the slope
 * at the newest sample of the parabola that fits the last 20 samples of the last 100 ms best. After more than
 * {@link #STOPPED_NANOS} with no sample the finger had stopped, so a list it held still and let go does not fling.
 *
 * <p>Robolectric's averages over 200 ms, takes no notice of when the finger lifts, and reads only the newest sample of an
 * event with history. Not done, as before: {@code getAxisVelocity} (0; a wheel's or crown's fling asks it) and the other
 * strategies {@code obtain} can name.
 */
@Implements(VelocityTracker.class)
public class ShadowSimVelocityTracker {
  private static final int ACTIVE_POINTER_ID = -1;
  private static final long STOPPED_NANOS = 40_000_000L;
  private static final long HORIZON_NANOS = 100_000_000L;
  private static final int HISTORY_SIZE = 20;

  /** By pointer id: the fingers seen since the last DOWN. */
  private final SparseArray<Samples> fingers = new SparseArray<>();
  private int active = ACTIVE_POINTER_ID;
  private long lastNanos;
  /** By pointer id: x's and y's speed as of the last computeCurrentVelocity. */
  private final SparseArray<float[]> computed = new SparseArray<>();

  /** A finger's newest samples, oldest first. */
  private static final class Samples {
    final long[] nanos = new long[HISTORY_SIZE];
    final float[][] places = new float[2][HISTORY_SIZE];
    int size;

    void add(long at, float x, float y) {
      if (size > 0 && nanos[size - 1] == at) size--;  // a finger that went down beside it is told twice: the later counts
      int drop = size == HISTORY_SIZE ? 1 : 0;
      while (drop < size && at - nanos[drop] > HORIZON_NANOS) drop++;
      if (drop > 0) {
        size -= drop;
        System.arraycopy(nanos, drop, nanos, 0, size);
        for (float[] p : places) System.arraycopy(p, drop, p, 0, size);
      }
      nanos[size] = at;
      places[0][size] = x;
      places[1][size++] = y;
    }

    /** Units a second along an axis (0 x, 1 y). */
    float speed(int axis) {
      float[] place = places[axis];
      if (size < 2) return 0;
      if (size == 2) return (place[1] - place[0]) / ((nanos[1] - nanos[0]) * 1e-9f);
      // solveUnweightedLeastSquaresDeg2: y = a*x^2 + b*x + c, x the (negative) age in seconds; the answer is b.
      float sxi = 0, sxiyi = 0, syi = 0, sxi2 = 0, sxi3 = 0, sxi2yi = 0, sxi4 = 0;
      for (int i = 0; i < size; i++) {
        float xi = -(nanos[size - 1] - nanos[i]) * 1e-9f, yi = place[i], xi2 = xi * xi, xi3 = xi2 * xi;
        sxi += xi;
        sxi2 += xi2;
        sxiyi += xi * yi;
        sxi2yi += xi2 * yi;
        syi += yi;
        sxi3 += xi3;
        sxi4 += xi3 * xi;
      }
      float sxx = sxi2 - sxi * sxi / size, sxy = sxiyi - sxi * syi / size, sxx2 = sxi3 - sxi * sxi2 / size;
      float sx2y = sxi2yi - sxi2 * syi / size, sx2x2 = sxi4 - sxi2 * sxi2 / size;
      float denominator = sxx * sx2x2 - sxx2 * sxx2;
      return denominator == 0 ? 0 : (sxy * sx2x2 - sx2y * sxx2) / denominator;
    }
  }

  @Implementation
  protected void clear() {
    fingers.clear();
    active = ACTIVE_POINTER_ID;
  }

  @Implementation
  protected void addMovement(MotionEvent e) {
    if (e == null) throw new IllegalArgumentException("event must not be null");
    int action = e.getActionMasked();
    if (action == MotionEvent.ACTION_CANCEL) {
      clear();
      return;
    }
    if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_POINTER_UP) {
      // It says nothing new about where the finger is, only that it was still if this comes long after the last sample.
      if (action == MotionEvent.ACTION_POINTER_UP && (e.getFlags() & MotionEvent.FLAG_CANCELED) != 0) {
        forget(e.getPointerId(e.getActionIndex()));
      } else if (e.getEventTimeNanos() - lastNanos > STOPPED_NANOS) {
        stopped();
      }
      return;
    }
    if (action == MotionEvent.ACTION_DOWN || action == MotionEvent.ACTION_HOVER_ENTER) clear();
    else if (action == MotionEvent.ACTION_POINTER_DOWN) forget(e.getPointerId(e.getActionIndex()));
    else if (action != MotionEvent.ACTION_MOVE && action != MotionEvent.ACTION_HOVER_MOVE) return;
    int history = e.getHistorySize();
    for (int h = 0; h <= history; h++) {
      long at = h == history ? e.getEventTimeNanos() : e.getHistoricalEventTimeNanos(h);
      for (int i = 0; i < e.getPointerCount(); i++) {
        int id = e.getPointerId(i);
        Samples finger = fingers.get(id);
        if (finger == null) fingers.put(id, finger = new Samples());
        else if (at - lastNanos > STOPPED_NANOS) stopped();
        lastNanos = at;
        if (active == ACTIVE_POINTER_ID) active = id;
        finger.add(at, h == history ? e.getX(i) : e.getHistoricalX(i, h), h == history ? e.getY(i) : e.getHistoricalY(i, h));
      }
    }
  }

  private void stopped() {
    for (int i = 0; i < fingers.size(); i++) fingers.valueAt(i).size = 0;
  }

  private void forget(int id) {
    fingers.remove(id);
    if (active == id) active = fingers.size() > 0 ? fingers.keyAt(0) : ACTIVE_POINTER_ID;
  }

  @Implementation
  protected void computeCurrentVelocity(int units) {
    computeCurrentVelocity(units, Float.MAX_VALUE);
  }

  @Implementation
  protected void computeCurrentVelocity(int units, float max) {
    computed.clear();
    for (int i = 0; i < fingers.size(); i++) {
      Samples finger = fingers.valueAt(i);
      float[] speed = new float[2];
      for (int axis = 0; axis < 2; axis++) speed[axis] = Math.max(-max, Math.min(max, finger.speed(axis) * units / 1000));
      computed.put(fingers.keyAt(i), speed);
    }
  }

  @Implementation
  protected float getXVelocity() {
    return velocity(ACTIVE_POINTER_ID, 0);
  }

  @Implementation
  protected float getYVelocity() {
    return velocity(ACTIVE_POINTER_ID, 1);
  }

  @Implementation
  protected float getXVelocity(int id) {
    return velocity(id, 0);
  }

  @Implementation
  protected float getYVelocity(int id) {
    return velocity(id, 1);
  }

  private float velocity(int id, int axis) {
    float[] speed = computed.get(id == ACTIVE_POINTER_ID ? active : id);
    return speed == null ? 0 : speed[axis];
  }
}
