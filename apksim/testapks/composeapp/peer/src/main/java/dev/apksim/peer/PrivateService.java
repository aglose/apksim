package dev.apksim.peer;

import android.app.Service;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;

/** Not exported: another app's bindService for it is refused (bindService returns false there). */
public class PrivateService extends Service {
  @Override
  public IBinder onBind(Intent intent) {
    return new Binder();
  }
}
