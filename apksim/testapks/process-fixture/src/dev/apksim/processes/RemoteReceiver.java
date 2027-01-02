package dev.apksim.processes;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public class RemoteReceiver extends BroadcastReceiver {
  @Override
  public void onReceive(Context c, Intent i) {
    if ("dev.apksim.processes.SHELL".equals(i.getAction())) {
      android.util.Log.i("Processes", "SHELL in " + App.getProcessName() + " " + i.getStringExtra("text"));
      return;
    }
    RemoteService.heard = App.getProcessName() + " " + i.getStringExtra("text");
  }
}
