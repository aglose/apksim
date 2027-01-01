package dev.apksim.platformfixture;

import android.os.Binder;
import android.os.IBinder;
import android.os.IInterface;
import android.os.Parcel;
import android.os.RemoteException;

/** What the aidl tool generates for "interface Calls { int add(int a, int b); }", with a proxy that goes through a Parcel. */
interface Calls extends IInterface {
  String NAME = "dev.apksim.Calls";
  int add(int a, int b) throws RemoteException;

  abstract class Stub extends Binder implements Calls {
    Stub() { attachInterface(this, NAME); }
    static Calls asInterface(IBinder binder) {
      IInterface local = binder.queryLocalInterface(NAME);
      return local instanceof Calls ? (Calls) local : new Proxy(binder);
    }
    @Override public IBinder asBinder() { return this; }
    @Override public boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == IBinder.INTERFACE_TRANSACTION) { reply.writeString(NAME); return true; }
      if (code != IBinder.FIRST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags);
      data.enforceInterface(NAME);
      int result = add(data.readInt(), data.readInt());
      reply.writeNoException();
      reply.writeInt(result);
      return true;
    }
  }

  final class Proxy implements Calls {
    private final IBinder remote;
    Proxy(IBinder remote) { this.remote = remote; }
    @Override public IBinder asBinder() { return remote; }
    @Override public int add(int a, int b) throws RemoteException {
      Parcel data = Parcel.obtain(), reply = Parcel.obtain();
      try {
        data.writeInterfaceToken(NAME);
        data.writeInt(a);
        data.writeInt(b);
        remote.transact(IBinder.FIRST_CALL_TRANSACTION, data, reply, 0);
        reply.readException();
        return reply.readInt();
      } finally {
        data.recycle();
        reply.recycle();
      }
    }
  }
}
