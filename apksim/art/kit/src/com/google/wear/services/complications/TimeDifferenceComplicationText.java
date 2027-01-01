package com.google.wear.services.complications;

import android.os.Bundle;
import java.util.concurrent.TimeUnit;

/** The time to or since a period, as "5m". */
public final class TimeDifferenceComplicationText implements WireText {
  private final Builder b;

  private TimeDifferenceComplicationText(Builder b) {
    this.b = b;
  }

  @Override
  public Bundle toWire() {
    Bundle out = new Bundle();
    out.putCharSequence("surrounding_string", b.surroundingText);
    out.putLong("difference_period_start", b.referencePeriodStartMillis);
    out.putLong("difference_period_end", b.referencePeriodEndMillis);
    out.putInt("difference_style", b.style);
    out.putBoolean("show_now_text", b.showNowText);
    if (b.minimumUnit != null) out.putString("minimum_unit", b.minimumUnit.name());
    return out;
  }

  public static final class Builder {
    private long referencePeriodStartMillis;
    private long referencePeriodEndMillis = Long.MAX_VALUE;
    private int style;
    private CharSequence surroundingText;
    private boolean showNowText = true;
    private TimeUnit minimumUnit;

    public Builder setReferencePeriodStartMillis(long value) {
      referencePeriodStartMillis = value;
      return this;
    }

    public Builder setReferencePeriodEndMillis(long value) {
      referencePeriodEndMillis = value;
      return this;
    }

    public Builder setStyle(int value) {
      style = value;
      return this;
    }

    public Builder setSurroundingText(CharSequence value) {
      surroundingText = value;
      return this;
    }

    public Builder setShowNowText(boolean value) {
      showNowText = value;
      return this;
    }

    public Builder setMinimumUnit(TimeUnit value) {
      minimumUnit = value;
      return this;
    }

    /** The builder is not used after this. */
    public TimeDifferenceComplicationText build() {
      return new TimeDifferenceComplicationText(this);
    }
  }
}
