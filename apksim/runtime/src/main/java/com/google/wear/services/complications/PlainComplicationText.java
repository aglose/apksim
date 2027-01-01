package com.google.wear.services.complications;

import android.os.Bundle;

public final class PlainComplicationText implements WireText {
  private final CharSequence text;

  public PlainComplicationText(CharSequence text) {
    this.text = text;
  }

  @Override
  public Bundle toWire() {
    Bundle b = new Bundle();
    b.putCharSequence("surrounding_string", text);
    return b;
  }
}
