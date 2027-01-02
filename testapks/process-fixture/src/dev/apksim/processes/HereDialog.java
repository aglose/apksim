package dev.apksim.processes;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.util.Log;
import android.view.MotionEvent;
import android.view.WindowManager;

/** As a dialog, in the default process. */
public class HereDialog extends Activity {
  @Override
  protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    if (getIntent().hasExtra("changes")) {
      java.util.ArrayList<String> list = new java.util.ArrayList<>(java.util.List.of("one"));
      startActivity(new Intent(this, WebActivity.class).putStringArrayListExtra("list", list));
      new android.os.Handler(getMainLooper()).postDelayed(() -> list.add("two"), 200);  // while its process starts
    }
    if (getIntent().hasExtra("keys")) getWindow().addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE);  // they are for the one below
    if (!getIntent().hasExtra("two")) return;
    if (getIntent().getStringExtra("two").startsWith("dialogs")) {  // this one stays below them
      boolean locked = getIntent().getStringExtra("two").equals("dialogs locked");  // the other one may be over the lock screen, too
      Intent only = new Intent(this, locked ? LockedActivity.class : WebActivity.class).putExtra("do", "only dialog");
      Intent beside = new Intent(this, WebDialog.class).putExtra("do", "beside");
      boolean turned = getIntent().getStringExtra("two").equals("dialogs turned");
      startActivity(turned ? beside : only);
      startActivity(turned ? only : beside);
      return;
    }
    // Both are there before the first is drawn, with the see-through one on top.
    startActivity(new Intent(this, WebActivity.class));
    startActivity(new Intent(this, WebActivity.class).putExtra("do", "see through"));
    finish();
  }

  @Override
  protected void onResume() {
    super.onResume();
    Log.i("Processes", "WEB HereDialog resumed" + WebActivity.now());
  }

  @Override
  public boolean dispatchGenericMotionEvent(MotionEvent e) {
    Log.i("Processes", "WEB HereDialog wheel " + e.getAxisValue(MotionEvent.AXIS_VSCROLL));
    return true;
  }

  @Override
  protected void onNewIntent(Intent i) {
    Log.i("Processes", "WEB HereDialog new intent" + WebActivity.now());
    if (getIntent().hasExtra("keys")) finish();
  }

  @Override
  public boolean dispatchTouchEvent(MotionEvent e) {
    Log.i("Processes", "WEB HereDialog touch " + MotionEvent.actionToString(e.getActionMasked()));
    return true;
  }
}
