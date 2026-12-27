package dev.apksim.processes;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/** Answers with its process, and with whether the one that asked, in :web, has stopped. */
public class AnswerActivity extends Activity {
  @Override
  protected void onCreate(Bundle b) {
    super.onCreate(b);
    android.util.Log.i("Processes", "WEB AnswerActivity created");
    if (getIntent().hasExtra("stay") || getIntent().hasExtra("behind")) return;
    new Thread(() -> {
      String asked = "";
      for (int i = 0; i < 200 && !asked.equals("stopped"); i++) {
        asked = App.ask(this, "web", "web state");
        android.os.SystemClock.sleep(50);
      }
      String state = asked;
      runOnUiThread(() -> {
        setResult(RESULT_OK, new Intent().putExtra("text", App.getProcessName() + " " + state));
        finish();
      });
    }).start();
  }

  @Override
  protected void onStop() {
    super.onStop();
    if (getIntent().hasExtra("behind")) finish();
    getWindow().getDecorView().postDelayed(() -> android.util.Log.i("Processes", "WEB AnswerActivity is behind, importance " + WebActivity.importance()), 500);
  }
}
