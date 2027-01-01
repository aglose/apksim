package dev.apksim.platformfixture;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;
import android.widget.Button;
import android.widget.LinearLayout;

/** Logs its lifecycle, for a script that sends the app away, brings it back and ends its process. */
public class Cycle extends Activity {
  private static int made;
  private final int id = ++made;
  private int count;

  private void log(String what) { Log.i("cycle", id + " " + what); }
  private void button(LinearLayout into, String text, Runnable action) {
    Button b = new Button(this);
    b.setText(text);
    b.setOnClickListener(v -> action.run());
    into.addView(b);
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    if (state != null) count = state.getInt("count");
    log("create " + (state != null) + " " + count + " " + getLastNonConfigurationInstance());
    LinearLayout all = new LinearLayout(this);
    all.setOrientation(LinearLayout.VERTICAL);
    all.setPadding(0, 200, 0, 0);
    button(all, "Count", () -> log("count " + ++count));
    button(all, "Leave", () -> log("move " + moveTaskToBack(false) + " " + isTaskRoot()));
    button(all, "Next", () -> startActivityForResult(new Intent(this, Cycle.class), 3));
    button(all, "Return", () -> { setResult(RESULT_OK, new Intent("back").putExtra("count", count)); finish(); });
    button(all, "Answer", () -> {
      PendingIntent answer = createPendingResult(9, new Intent("answer"), PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_ONE_SHOT);
      if (answer == null) { log("no pending result"); return; }
      try { answer.send(7); }
      catch (PendingIntent.CanceledException e) { throw new IllegalStateException(e); }
    });
    setContentView(all);
  }
  @Override public Object onRetainNonConfigurationInstance() { return "kept by " + id; }
  @Override protected void onRestoreInstanceState(Bundle state) { super.onRestoreInstanceState(state); log("restore " + state.getInt("count")); }
  @Override protected void onSaveInstanceState(Bundle state) { super.onSaveInstanceState(state); state.putInt("count", count); log("save"); }
  @Override protected void onRestart() { super.onRestart(); log("restart"); }
  @Override protected void onStart() { super.onStart(); log("start"); }
  @Override protected void onResume() { super.onResume(); log("resume"); }
  @Override protected void onPause() { super.onPause(); log("pause"); }
  @Override protected void onStop() { super.onStop(); log("stop"); }
  @Override protected void onDestroy() { super.onDestroy(); log("destroy " + isFinishing()); }
  @Override protected void onUserLeaveHint() { super.onUserLeaveHint(); log("leave"); }
  @Override public void onTrimMemory(int level) { super.onTrimMemory(level); log("trim " + level); }
  @Override protected void onActivityResult(int request, int code, Intent data) { super.onActivityResult(request, code, data); log("result " + request + " " + code + " " + (data == null ? null : data.getAction() + data.getIntExtra("count", -1))); }
}
