package android.transition;

import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.Matrix;
import android.graphics.Path;
import android.graphics.PathMeasure;
import android.util.AttributeSet;

/** One path, turned and stretched between any two points. */
public class PatternPathMotion extends PathMotion {
  private Path original;
  private final Path unit = new Path();
  private final Matrix matrix = new Matrix();

  public PatternPathMotion() { unit.lineTo(1, 0); original = unit; }
  public PatternPathMotion(Path pattern) { setPatternPath(pattern); }
  public PatternPathMotion(Context context, AttributeSet attrs) {
    TypedArray a = context.obtainStyledAttributes(attrs, new int[] {android.R.attr.patternPathData});
    String data = a.getString(0);
    a.recycle();
    if (data == null) throw new RuntimeException("pathData must be supplied for patternPathMotion");
    setPatternPath(com.android.internal.PathText.read(data));
  }
  public Path getPatternPath() { return original; }
  public void setPatternPath(Path p) {
    PathMeasure m = new PathMeasure(p, false);
    float[] at = new float[2];
    m.getPosTan(m.getLength(), at, null);
    float x2 = at[0], y2 = at[1];
    m.getPosTan(0, at, null);
    float x = at[0], y = at[1];
    if (x == x2 && y == y2) throw new IllegalArgumentException("pattern must not end at the starting point");
    matrix.setTranslate(-x, -y);
    float dx = x2 - x, dy = y2 - y, by = 1 / (float) Math.hypot(dx, dy);
    matrix.postScale(by, by);
    matrix.postRotate((float) Math.toDegrees(-Math.atan2(dy, dx)));
    p.transform(matrix, unit);
    original = p;
  }
  @Override public Path getPath(float x1, float y1, float x2, float y2) {
    float dx = x2 - x1, dy = y2 - y1, by = (float) Math.hypot(dx, dy);
    matrix.setScale(by, by);
    matrix.postRotate((float) Math.toDegrees(Math.atan2(dy, dx)));
    matrix.postTranslate(x1, y1);
    Path out = new Path();
    unit.transform(matrix, out);
    return out;
  }
}
