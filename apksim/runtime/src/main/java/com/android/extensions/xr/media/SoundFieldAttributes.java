package com.android.extensions.xr.media;

/** A sound from all round, by its ambisonics order. */
public final class SoundFieldAttributes {
  private final int ambisonicsOrder;

  private SoundFieldAttributes(int ambisonicsOrder) {
    this.ambisonicsOrder = ambisonicsOrder;
  }

  public int getAmbisonicsOrder() {
    return ambisonicsOrder;
  }

  public static final class Builder {
    private int ambisonicsOrder = SpatializerExtensions.AMBISONICS_ORDER_FIRST_ORDER;

    public Builder setAmbisonicsOrder(int ambisonicsOrder) {
      this.ambisonicsOrder = ambisonicsOrder;
      return this;
    }

    public SoundFieldAttributes build() throws UnsupportedOperationException {
      return new SoundFieldAttributes(ambisonicsOrder);
    }
  }
}
