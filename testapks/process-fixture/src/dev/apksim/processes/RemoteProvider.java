package dev.apksim.processes;

import android.content.Intent;

public class RemoteProvider extends App.Facts {
  static volatile String stopped = "not asked";

  @Override
  public boolean onCreate() {
    stopped = String.valueOf(getContext().stopService(new Intent(getContext(), LocalService.class)));
    return true;
  }
}
