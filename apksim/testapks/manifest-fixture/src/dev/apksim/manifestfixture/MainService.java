package dev.apksim.manifestfixture;

import android.app.Service;
import android.content.Intent;
import android.os.IBinder;

public class MainService extends Service {
  private final String injected;

  public MainService(String injected) { this.injected = injected; }

  @Override public int onStartCommand(Intent intent, int flags, int id) {
    Facts.say("service", injected);
    Facts.made("heard");
    stopSelf();
    return START_NOT_STICKY;
  }
  @Override public IBinder onBind(Intent intent) { return null; }
}
