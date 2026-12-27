package dev.apksim.processes;

import android.app.Activity;
import android.app.ActivityManager;
import android.content.Intent;
import android.os.Bundle;
import android.os.Process;

/** Runs in :web and starts the app again as restart helpers do: a start, then a kill of the default process. */
public final class RestartActivity extends Activity {
  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    startActivity(new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK));
    for (ActivityManager.RunningAppProcessInfo p : getSystemService(ActivityManager.class).getRunningAppProcesses()) {
      if (p.processName.equals(getPackageName())) Process.killProcess(p.pid);
    }
  }
}
