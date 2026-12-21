package dev.apksim.wearapp;

import android.app.Service;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;

public class DemoTileService extends Service {
  @Override
  public IBinder onBind(Intent intent) {
    return new Binder() {
      {
        attachInterface(null, "androidx.wear.tiles.TileProvider");
      }

      @SuppressWarnings("unused")
      public int getApiVersion() {
        return 1;
      }
    };
  }
}
