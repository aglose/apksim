package dev.apksim.manifestfixture;

import android.app.Service;
import android.content.Intent;
import android.os.IBinder;

public class OtherService extends Service {
  @Override public IBinder onBind(Intent intent) { return null; }
}
