package dev.apksim.processes;

import android.app.Service;
import android.content.Intent;
import android.os.IBinder;

public class LocalService extends Service {
  static volatile String started = "none";

  @Override
  public int onStartCommand(Intent i, int flags, int id) {
    started = i.getStringExtra("text");
    return START_NOT_STICKY;
  }

  @Override public IBinder onBind(Intent i) { return null; }
}
