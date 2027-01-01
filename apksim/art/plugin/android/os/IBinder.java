package android.os;

public interface IBinder {
  int FIRST_CALL_TRANSACTION = 1, LAST_CALL_TRANSACTION = 0x00ffffff, INTERFACE_TRANSACTION = 0x5f4e5446, FLAG_ONEWAY = 1;
  boolean transact(int code, Parcel data, Parcel reply, int flags) throws RemoteException;
  String getInterfaceDescriptor() throws RemoteException;
  IInterface queryLocalInterface(String descriptor);
  boolean isBinderAlive();
  boolean pingBinder();
}
