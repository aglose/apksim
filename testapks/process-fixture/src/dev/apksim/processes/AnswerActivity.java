package dev.apksim.processes;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.view.Gravity;
import android.widget.TextView;

/** Answers with its process, and with whether the one that asked, in :web, has stopped; with "stay" it shows the first only. */
public class AnswerActivity extends Activity {
  @Override
  protected void onCreate(Bundle b) {
    super.onCreate(b);
    android.util.Log.i("Processes", "WEB AnswerActivity created" + WebActivity.now());
    if (getIntent().hasExtra("behind")) return;
    if (getIntent().hasExtra("stay")) {
      TextView text = new TextView(this);
      text.setText("In " + App.getProcessName());
      text.setGravity(Gravity.CENTER);
      setContentView(text);
      return;
    }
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
