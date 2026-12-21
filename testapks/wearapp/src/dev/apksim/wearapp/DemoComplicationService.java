package dev.apksim.wearapp;

import android.app.Service;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;

public class DemoComplicationService extends Service {
  @Override
  public IBinder onBind(Intent intent) {
    return new Binder() {
      {
        attachInterface(null, "android.support.wearable.complications.IComplicationProvider");
      }

      @Override
      protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
        if (reply != null) reply.writeNoException();
        return true;
      }
    };
  }
}
