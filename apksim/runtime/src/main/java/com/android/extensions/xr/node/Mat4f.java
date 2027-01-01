package com.android.extensions.xr.node;

import java.util.Arrays;

/** A transform, column by column. */
public final class Mat4f {
  private final float[] values;

  public Mat4f(float[] values) {
    if (values.length != 16) throw new IllegalArgumentException("16 values, not " + values.length);
    this.values = values.clone();
  }

  public float[] getFlattenedMatrix() {
    return values.clone();
  }

  @Override
  public boolean equals(Object other) {
    return other instanceof Mat4f o && Arrays.equals(o.values, values);
  }

  @Override
  public int hashCode() {
    return Arrays.hashCode(values);
  }
}
