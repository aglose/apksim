package dev.apksim.pushfixture;

import android.app.Service;
import android.content.Intent;
import android.os.IBinder;
import android.util.Log;

public class TapService extends Service {
  @Override
  public int onStartCommand(Intent intent, int flags, int startId) {
    Log.i("pushfixture", "tap service");
    stopSelf();
    return START_NOT_STICKY;
  }

  @Override
  public IBinder onBind(Intent intent) {
    return null;
  }
}
