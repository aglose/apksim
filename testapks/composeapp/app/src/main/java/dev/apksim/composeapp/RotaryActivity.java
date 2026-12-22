package dev.apksim.composeapp;

import android.app.Activity;
import android.os.Bundle;
import android.view.Gravity;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.ViewConfiguration;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** apksim://rotary reads the encoder through the same public APIs available to a Wear app. */
public class RotaryActivity extends Activity {
  private TextView status;
  private ScrollView scroll;

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    status = new TextView(this);
    status.setGravity(Gravity.CENTER);
    status.setText("No encoder");
    for (int id : InputDevice.getDeviceIds()) {
      InputDevice device = InputDevice.getDevice(id);
      if (device != null && device.supportsSource(InputDevice.SOURCE_ROTARY_ENCODER)) {
        status.setText("Encoder ready");
      }
    }
    scroll = new ScrollView(this);
    TextView rows = new TextView(this);
    rows.setGravity(Gravity.CENTER_HORIZONTAL);
    StringBuilder text = new StringBuilder();
    for (int i = 1; i <= 50; i++) text.append("Row ").append(i).append('\n');
    rows.setText(text);
    scroll.addView(rows);
    LinearLayout layout = new LinearLayout(this);
    layout.setOrientation(LinearLayout.VERTICAL);
    layout.addView(status);
    layout.addView(scroll);
    setContentView(layout);
  }

  @Override public boolean dispatchGenericMotionEvent(MotionEvent event) {
    int source = InputDevice.SOURCE_ROTARY_ENCODER;
    if (event.getAction() != MotionEvent.ACTION_SCROLL || !event.isFromSource(source)) {
      return super.dispatchGenericMotionEvent(event);
    }
    InputDevice device = event.getDevice();
    if (device == null || device.getId() != event.getDeviceId()
        || device.getMotionRange(MotionEvent.AXIS_SCROLL, source) == null) {
      status.setText("Missing encoder range");
      return true;
    }
    ViewConfiguration config = ViewConfiguration.get(this);
    float vertical = config.getScaledVerticalScrollFactor();
    float horizontal = config.getScaledHorizontalScrollFactor();
    scroll.scrollBy(0, -Math.round(event.getAxisValue(MotionEvent.AXIS_SCROLL) * vertical));
    status.setText("Offset " + scroll.getScrollY() + " factors " + vertical + "/" + horizontal);
    return true;
  }
}
