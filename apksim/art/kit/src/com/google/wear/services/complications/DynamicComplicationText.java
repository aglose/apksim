package com.google.wear.services.complications;

import android.os.Bundle;
import com.google.wear.expression.ProtoLayoutDynamicString;

public final class DynamicComplicationText implements WireText {
  private final ProtoLayoutDynamicString expression;

  public DynamicComplicationText(ProtoLayoutDynamicString expression) {
    this.expression = expression;
  }

  @Override
  public Bundle toWire() {
    Bundle b = new Bundle();
    b.putByteArray("dynamic_string", expression.toBytes());
    return b;
  }
}
