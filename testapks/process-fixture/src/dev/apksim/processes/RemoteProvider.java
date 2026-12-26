package dev.apksim.processes;

import android.content.Intent;

public class RemoteProvider extends App.Facts {
  static volatile String stopped = "not asked";

  @Override
  public boolean onCreate() {
    stopped = String.valueOf(getContext().stopService(new Intent(getContext(), LocalService.class)));
    if (getContext().getFileStreamPath("early").delete()) {
      App.channel(getContext(), "theirs");
      android.os.SystemClock.sleep(2000);  // the default process has it before it can call this one
    }
    return true;
  }
}
