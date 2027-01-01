package example.app;

import android.app.Activity;
import android.os.Bundle;

public final class Second extends Activity {
  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    Main.hear("activity", getIntent().getExtras());
    finish();
  }
}
