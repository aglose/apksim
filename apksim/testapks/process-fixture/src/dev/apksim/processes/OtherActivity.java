package dev.apksim.processes;

import android.app.Activity;
import android.os.Bundle;

public class OtherActivity extends Activity {
  static volatile String created = "none";
  private static int count;

  @Override
  protected void onCreate(Bundle b) {
    super.onCreate(b);
    created = App.getProcessName() + " " + ++count;
    finish();
  }
}
