package android.os;

import java.util.Objects;

public class Binder implements IBinder {
  private String descriptor;
  private IInterface owner;

  public Binder() {}
  public Binder(String descriptor) { this.descriptor = descriptor; }
  public void attachInterface(IInterface owner, String descriptor) {
    this.owner = owner;
    this.descriptor = descriptor;
  }
  @Override public String getInterfaceDescriptor() { return descriptor; }
  @Override public IInterface queryLocalInterface(String name) { return Objects.equals(name, descriptor) ? owner : null; }
  @Override public boolean isBinderAlive() { return true; }
  @Override public boolean pingBinder() { return true; }
  @Override public final boolean transact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
    if (data != null) data.setDataPosition(0);
    boolean done = onTransact(code, data, reply, flags);
    if (reply != null) reply.setDataPosition(0);
    return done;
  }
  protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
    if (code != INTERFACE_TRANSACTION) return false;
    if (reply != null) reply.writeString(getInterfaceDescriptor());
    return true;
  }
}
