package com.google.wear.services.watchfaces.offload;

import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;

/**
 * Wear OS 7 Display Offload stub service for Declarative Watch Face (DWF) runtimes.
 * Reports offload unavailable/no-op so the DWF runtime renders frames on the CPU/Canvas path.
 */
public final class DisplayOffloadService {
  public static final String DESCRIPTOR = "com.google.wear.services.watchfaces.offload.IDisplayOffloadService";

  private static final IBinder BINDER = new Binder() {
    {
      attachInterface(null, DESCRIPTOR);
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(DESCRIPTOR);
        return true;
      }
      if (reply != null) {
        reply.writeNoException();
        reply.writeInt(0);
      }
      return true;
    }
  };

  private DisplayOffloadService() {}

  public static IBinder binder() {
    return BINDER;
  }
}
