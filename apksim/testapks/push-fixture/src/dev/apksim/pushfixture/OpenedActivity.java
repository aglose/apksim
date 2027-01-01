package dev.apksim.pushfixture;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;

/** What a notification opens. */
public class OpenedActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    Log.i("pushfixture", "opened " + getIntent().getStringExtra("kind") + " importance " + PushReceiver.importance(this));
    if ("asked".equals(getIntent().getStringExtra("kind"))) setResult(RESULT_OK);
    if ("stack".equals(getIntent().getStringExtra("kind"))) getWindow().getDecorView().postDelayed(this::finishAffinity, 300);
  }
}
