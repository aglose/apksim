package dev.apksim.manifestfixture;

import android.app.Activity;
import android.os.Bundle;

public class LowLauncher extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    Facts.say("started", "LowLauncher");
  }
}
