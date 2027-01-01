package dev.apksim.xr;

import java.util.List;

/** The room the headset is in: a floor, three walls and a table, round the place the app's space starts at. */
final class Room {
  static final float FLOOR = -1.2f;

  /** OpenXR's plane types and labels, as Jetpack XR's natives give them. */
  private static final int UPWARD = 1, VERTICAL = 2;

  /**
   * A flat piece of it, with its middle, how it is turned (its y axis is the normal), its size along its x and z axes,
   * and what Jetpack XR calls it.
   */
  record Surface(long id, int type, String label, float[] middle, float[] turned, float width, float depth) {
    float[] matrix() {
      return XrMath.compose(middle, turned, new float[] {1, 1, 1});
    }

    float[][] corners() {
      float[] m = matrix();
      float x = width / 2, z = depth / 2;
      return new float[][] {XrMath.point(m, -x, 0, -z), XrMath.point(m, x, 0, -z), XrMath.point(m, x, 0, z), XrMath.point(m, -x, 0, z)};
    }

    /** How far along the ray it is met, or NaN. */
    float meets(float[] origin, float[] direction) {
      float[] m = matrix();
      float t = XrMath.meets(origin, direction, m, 1);
      if (Float.isNaN(t)) return t;
      float[] at = XrMath.inside(m, XrMath.along(origin, direction, t));
      return Math.abs(at[0]) <= width / 2 && Math.abs(at[2]) <= depth / 2 ? t : Float.NaN;
    }
  }

  private static final float HALF = (float) Math.sqrt(0.5);

  static final List<Surface> SURFACES = List.of(
      new Surface(1, UPWARD, "FLOOR", new float[] {0, FLOOR, -0.5f}, new float[] {0, 0, 0, 1}, 5, 5),
      new Surface(2, VERTICAL, "WALL", new float[] {0, 0.1f, -3}, new float[] {HALF, 0, 0, HALF}, 5, 2.6f),
      new Surface(3, VERTICAL, "WALL", new float[] {-2.5f, 0.1f, -0.5f}, new float[] {0, 0, -HALF, HALF}, 2.6f, 5),
      new Surface(4, VERTICAL, "WALL", new float[] {2.5f, 0.1f, -0.5f}, new float[] {0, 0, HALF, HALF}, 2.6f, 5),
      new Surface(5, UPWARD, "TABLE", new float[] {0, -0.45f, -0.9f}, new float[] {0, 0, 0, 1}, 1.2f, 0.7f));

  static Surface surface(long id) {
    for (Surface s : SURFACES) {
      if (s.id == id) return s;
    }
    return null;
  }

  private Room() {}
}
