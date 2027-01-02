package dev.apksim.platformfixture;

import android.app.Activity;
import android.app.AlertDialog;
import android.os.Bundle;
import android.util.Log;
import android.widget.Button;
import android.window.BackEvent;
import android.window.OnBackAnimationCallback;
import android.window.OnBackInvokedDispatcher;

/** Logs what a back swipe says to the callbacks of an activity and of a dialog over it. */
public class Swipe extends Activity {
  private static final class Heard implements OnBackAnimationCallback {
    private final String who;
    private final Runnable then;
    Heard(String who, Runnable then) { this.who = who; this.then = then; }
    private void log(String what) { Log.i("cycle", who + " " + what); }
    private String at(BackEvent e) { return e.getTouchX() + " " + e.getTouchY() + " " + e.getProgress() + " " + e.getSwipeEdge(); }
    @Override public void onBackStarted(BackEvent e) { log("started " + at(e)); }
    @Override public void onBackProgressed(BackEvent e) { log("progressed " + at(e)); }
    @Override public void onBackCancelled() { log("cancelled"); }
    @Override public void onBackInvoked() { log("invoked"); then.run(); }
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    OnBackInvokedDispatcher all = getOnBackInvokedDispatcher();
    Heard[] page = new Heard[1];
    page[0] = new Heard("page", () -> all.unregisterOnBackInvokedCallback(page[0]));
    all.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, page[0]);
    Button b = new Button(this);
    b.setText("Ask");
    b.setPadding(0, 200, 0, 0);
    b.setOnClickListener(v -> {
      AlertDialog d = new AlertDialog.Builder(this).setMessage("Sure?").create();
      d.getOnBackInvokedDispatcher().registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, new Heard("dialog", d::dismiss));
      d.setOnDismissListener(x -> Log.i("cycle", "dismissed"));
      d.show();
    });
    setContentView(b);
  }
  /** Not called: the app targets Android 16, where Back goes to the callbacks. */
  @Override public void onBackPressed() { Log.i("cycle", "pressed"); super.onBackPressed(); }
  @Override protected void onDestroy() { super.onDestroy(); Log.i("cycle", "destroy"); }
}
