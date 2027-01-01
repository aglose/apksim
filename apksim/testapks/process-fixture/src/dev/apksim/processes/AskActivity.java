package dev.apksim.processes;

import android.Manifest;
import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import android.view.View;

/** Runs in :web, and shows nothing until a permission has been answered. */
public class AskActivity extends Activity {
  private boolean answered;

  @Override
  protected void onCreate(Bundle b) {
    super.onCreate(b);
    View own = getWindow().getDecorView();
    own.setBackgroundColor(0xff3366cc);
    own.getViewTreeObserver().addOnPreDrawListener(() -> {
      if (!answered) own.setVisibility(View.INVISIBLE);
      return true;
    });
    requestPermissions(new String[] {Manifest.permission.CAMERA}, 7);
  }

  @Override
  public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
    answered = true;
    getWindow().getDecorView().setVisibility(View.VISIBLE);
    Log.i("Processes", "WEB AskActivity answered");
  }
}
