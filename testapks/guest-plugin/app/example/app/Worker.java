package example.app;

import android.app.Service;
import android.content.Intent;
import android.os.IBinder;

public final class Worker extends Service {
  @Override public int onStartCommand(Intent intent, int flags, int id) {
    Main.hear("service", intent.getExtras());
    stopSelf(id);
    return START_NOT_STICKY;
  }

  @Override public IBinder onBind(Intent intent) { return null; }
}
