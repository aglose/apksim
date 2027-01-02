package dev.apksim.plugin;

import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.os.Binder;
import android.os.Parcel;
import android.os.RemoteException;
import dev.apksim.plugin.PortablePlugin.*;
import java.util.List;
import java.util.function.Consumer;
import java.util.function.Predicate;

/** Minimal fallback Registry for custom {@link PluginContext} implementations that do not override {@link PluginContext#portable()}. */
final class PortableRegistry implements Registry {
  private final PluginContext context;

  PortableRegistry(PluginContext context) { this.context = context; }

  @Override public String packageName() { return context.application().getPackageName(); }

  @Override public void addPackage(String name, long version) {
    PackageInfo info = new PackageInfo();
    info.packageName = name;
    info.applicationInfo = new ApplicationInfo();
    info.applicationInfo.packageName = name;
    info.setLongVersionCode(version);
    context.addPackage(info, List.of());
  }

  private static Request request(Intent intent) {
    ComponentName c = intent.getComponent();
    return new Request(c == null ? null : new Component(c.getPackageName(), c.getClassName()),
        intent.getAction(), intent.getPackage());
  }

  @Override public void addBoundService(Component component, Predicate<Request> matches, Handler handler) {
    ComponentName name = new ComponentName(component.packageName(), component.className());
    context.addBoundService(name, i -> matches.test(request(i)), intent -> {
      Endpoint service = handler.bind(request(intent));
      if (service == null) return null;
      return new Binder() {
        @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
          if (code == INTERFACE_TRANSACTION && service.interfaceDescriptor() != null && reply != null) {
            reply.writeString(service.interfaceDescriptor());
            return true;
          }
          return service.transact(code, new Reader(data), reply == null ? null : new Writer(reply), flags)
              || super.onTransact(code, data, reply, flags);
        }
      };
    });
  }

  @Override public Host host() {
    throw new UnsupportedOperationException("PortablePlugin.Host requires an engine-provided PluginContext");
  }

  private record Reader(Parcel parcel) implements Input {
    @Override public int readInt() { return parcel.readInt(); }
    @Override public long readLong() { return parcel.readLong(); }
    @Override public String readString() { return parcel.readString(); }
    @Override public byte[] readByteArray() { return parcel.createByteArray(); }
    @Override public int[] readIntArray() { throw unsupported("readIntArray"); }
    @Override public long[] readLongArray() { throw unsupported("readLongArray"); }
    @Override public float[] readFloatArray() { throw unsupported("readFloatArray"); }
    @Override public double[] readDoubleArray() { throw unsupported("readDoubleArray"); }
    @Override public boolean[] readBooleanArray() { throw unsupported("readBooleanArray"); }
    @Override public String[] readStringArray() { throw unsupported("readStringArray"); }
    @Override public List<String> readStringList() { throw unsupported("readStringList"); }
    @Override public int dataPosition() { return parcel.dataPosition(); }
    @Override public void setDataPosition(int position) { parcel.setDataPosition(position); }
    @Override public int dataSize() { return parcel.dataSize(); }
    @Override public int dataAvail() { return parcel.dataAvail(); }
    @Override public void enforceInterface(String descriptor) { parcel.enforceInterface(descriptor); }
    @Override public void enforceNoDataAvail() { parcel.enforceNoDataAvail(); }
    @Override public void readException() { parcel.readException(); }
    @Override public byte[] marshall() { return parcel.marshall(); }
    @Override public BundleData readBundle() { throw unsupported("readBundle"); }
    @Override public String readParcelableClassName() { return parcel.readString(); }
    @Override public Component readComponent() { throw unsupported("readComponent"); }
    @Override public String readUri() { throw unsupported("readUri"); }
    @Override public LocationFix readLocation() { throw unsupported("readLocation"); }
    @Override public IntentFilterSpec readIntentFilter() { throw unsupported("readIntentFilter"); }
    @Override public Request readIntent() { throw unsupported("readIntent"); }
    @Override public ResultCallback readResultReceiver() { throw unsupported("readResultReceiver"); }
    @Override public MessageData readMessage() { throw unsupported("readMessage"); }
    @Override public FdHandle readFileDescriptor() { throw unsupported("readFileDescriptor"); }
    @Override public RemoteBinder readStrongBinder() { throw unsupported("readStrongBinder"); }
  }

  private record Writer(Parcel parcel) implements Output {
    @Override public void writeNoException() { parcel.writeNoException(); }
    @Override public void writeInt(int value) { parcel.writeInt(value); }
    @Override public void writeLong(long value) { parcel.writeLong(value); }
    @Override public void writeString(String value) { parcel.writeString(value); }
    @Override public void writeByteArray(byte[] value) { parcel.writeByteArray(value); }
    @Override public void writeByteArray(byte[] value, int offset, int count) { parcel.writeByteArray(value, offset, count); }
    @Override public void writeIntArray(int[] value) { throw unsupported("writeIntArray"); }
    @Override public void writeLongArray(long[] value) { throw unsupported("writeLongArray"); }
    @Override public void writeFloatArray(float[] value) { throw unsupported("writeFloatArray"); }
    @Override public void writeDoubleArray(double[] value) { throw unsupported("writeDoubleArray"); }
    @Override public void writeBooleanArray(boolean[] value) { throw unsupported("writeBooleanArray"); }
    @Override public void writeStringArray(String[] value) { throw unsupported("writeStringArray"); }
    @Override public void writeStringList(List<String> value) { throw unsupported("writeStringList"); }
    @Override public int dataPosition() { return parcel.dataPosition(); }
    @Override public void setDataPosition(int position) { parcel.setDataPosition(position); }
    @Override public int dataSize() { return parcel.dataSize(); }
    @Override public void writeInterfaceToken(String descriptor) { parcel.writeInterfaceToken(descriptor); }
    @Override public void writeException(RuntimeException exception) { throw unsupported("writeException"); }
    @Override public void unmarshall(byte[] bytes, int offset, int count) { parcel.unmarshall(bytes, offset, count); }
    @Override public void writeBundle(BundleData bundle) { throw unsupported("writeBundle"); }
    @Override public void writeParcelable(String className, Consumer<Output> body) { throw unsupported("writeParcelable"); }
    @Override public void writeComponent(Component component) { throw unsupported("writeComponent"); }
    @Override public void writeUri(String uri) { throw unsupported("writeUri"); }
    @Override public void writeLocation(LocationFix location) { throw unsupported("writeLocation"); }
    @Override public void writeIntentFilter(IntentFilterSpec filter) { throw unsupported("writeIntentFilter"); }
    @Override public void writeIntent(Request intent) { throw unsupported("writeIntent"); }
    @Override public void writeMessage(MessageData message) { throw unsupported("writeMessage"); }
    @Override public void writeCursorWindow(int startPosition, int numColumns, List<Object[]> rows) { throw unsupported("writeCursorWindow"); }
    @Override public void writeFileDescriptor(FdHandle fd) { throw unsupported("writeFileDescriptor"); }
    @Override public void writeStrongBinder(Endpoint endpoint) { throw unsupported("writeStrongBinder"); }
    @Override public void writeStrongBinder(RemoteBinder binder) { throw unsupported("writeStrongBinder"); }
  }

  private static UnsupportedOperationException unsupported(String name) {
    return new UnsupportedOperationException("PortableRegistry fallback does not support " + name);
  }
}
