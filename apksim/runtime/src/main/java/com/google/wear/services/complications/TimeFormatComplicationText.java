package com.google.wear.services.complications;

import android.icu.util.TimeZone;
import android.os.Bundle;

/** The time in a format, and maybe in a zone of its own. */
public final class TimeFormatComplicationText implements WireText {
  private final Builder b;

  private TimeFormatComplicationText(Builder b) {
    this.b = b;
  }

  @Override
  public Bundle toWire() {
    Bundle out = new Bundle();
    out.putCharSequence("surrounding_string", b.surroundingText);
    out.putString("format_format_string", b.format);
    out.putInt("format_style", b.style);
    if (b.timeZone != null) out.putString("format_time_zone", b.timeZone.getID());
    return out;
  }

  public static final class Builder {
    private String format;
    private int style;
    private CharSequence surroundingText;
    private TimeZone timeZone;

    public Builder setFormat(String value) {
      format = value;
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

    public Builder setTimeZone(TimeZone value) {
      timeZone = value;
      return this;
    }

    /** The builder is not used after this. */
    public TimeFormatComplicationText build() {
      return new TimeFormatComplicationText(this);
    }
  }
}
