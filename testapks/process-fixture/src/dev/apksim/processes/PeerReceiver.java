package dev.apksim.processes;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** For the broadcasts of another app, which scripts/app-processes-check.sh hands over in its name. */
public class PeerReceiver extends BroadcastReceiver {
  @Override
  public void onReceive(Context c, Intent i) {
    android.util.Log.i("Processes", "PEER in " + App.getProcessName() + " " + getClass().getSimpleName() + " " + i.getStringExtra("text"));
  }
}
