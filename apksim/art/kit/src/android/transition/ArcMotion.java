package android.transition;

import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.Path;
import android.util.AttributeSet;

/** A curve that starts along the longer way and ends along the other, within limits on how much it bends. */
public class ArcMotion extends PathMotion {
  private float minX, minY, max = 70, minXTan, minYTan, maxTan = tan(70);

  public ArcMotion() {}
  public ArcMotion(Context context, AttributeSet attrs) {
    super(context, attrs);
    int[] names = {android.R.attr.minimumHorizontalAngle, android.R.attr.minimumVerticalAngle, android.R.attr.maximumAngle};
    TypedArray a = context.obtainStyledAttributes(attrs, sorted(names));
    for (int i = 0; i < a.getIndexCount(); i++) {
      int at = a.getIndex(i), name = sorted(names)[at];
      if (name == names[0]) setMinimumHorizontalAngle(a.getFloat(at, 0));
      else if (name == names[1]) setMinimumVerticalAngle(a.getFloat(at, 0));
      else setMaximumAngle(a.getFloat(at, 70));
    }
    a.recycle();
  }
  static int[] sorted(int[] names) { int[] s = names.clone(); java.util.Arrays.sort(s); return s; }
  private static float tan(float degrees) {
    if (degrees < 0 || degrees > 90) throw new IllegalArgumentException("Arc must be between 0 and 90 degrees");
    return (float) Math.tan(Math.toRadians(degrees / 2));
  }
  public void setMinimumHorizontalAngle(float v) { minXTan = tan(v); minX = v; }
  public float getMinimumHorizontalAngle() { return minX; }
  public void setMinimumVerticalAngle(float v) { minYTan = tan(v); minY = v; }
  public float getMinimumVerticalAngle() { return minY; }
  public void setMaximumAngle(float v) { maxTan = tan(v); max = v; }
  public float getMaximumAngle() { return max; }

  @Override public Path getPath(float x1, float y1, float x2, float y2) {
    Path path = new Path();
    path.moveTo(x1, y1);
    float dx = x2 - x1, dy = y2 - y1, square = dx * dx + dy * dy, mx = (x1 + x2) / 2, my = (y1 + y2) / 2, quarter = square / 4, ex, ey, least;
    boolean down = y1 > y2;
    if (Math.abs(dx) < Math.abs(dy)) { // the corner is level with one end, as far from both
      float off = Math.abs(square / (2 * dy));
      ex = down ? x2 : x1;
      ey = down ? y2 + off : y1 + off;
      least = quarter * minYTan * minYTan;
    } else {
      float off = dx == 0 ? 0 : square / (2 * dx);
      ex = down ? x1 + off : x2 - off;
      ey = down ? y1 : y2;
      least = quarter * minXTan * minXTan;
    }
    float ax = mx - ex, ay = my - ey, bend = ax * ax + ay * ay, most = quarter * maxTan * maxTan, want = bend < least ? least : bend > most ? most : 0;
    if (want != 0 && bend != 0) {
      float by = (float) Math.sqrt(want / bend);
      ex = mx + by * (ex - mx);
      ey = my + by * (ey - my);
    }
    path.cubicTo((x1 + ex) / 2, (y1 + ey) / 2, (ex + x2) / 2, (ey + y2) / 2, x2, y2);
    return path;
  }
}
