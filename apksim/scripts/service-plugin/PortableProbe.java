package check;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.IBinder;
import android.os.Parcel;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.PortablePlugin.*;
import java.util.Arrays;
import java.util.List;

/** Two clients share an endpoint. A third bind asks for a separate endpoint of the same service. */
public final class PortableProbe implements ApksimPlugin {
  private static final Component SERVICE = new Component("example.lifecycle", "example.lifecycle.Service");
  private final Server shared = new Server(), other = new Server();

  private static void check(boolean pass) {
    if (!pass) throw new AssertionError("portable binding contract");
  }

  static final class Server implements Endpoint {
    int unbound, rebound, destroyed;

    @Override public boolean transact(int code, Input data, Output reply, int flags) {
      data.enforceInterface("check.roundtrip");
      check(code == 7 && data.readFloat() == 1.25f && data.readDouble() == -0.5);
      check(Arrays.equals(data.readIntArray(), new int[]{2, -4}));
      check(Arrays.equals(data.readStringArray(), new String[]{"one", null}));
      check(data.readStringList().equals(List.of("test", "two")));
      data.enforceNoDataAvail();
      reply.writeNoException();
      reply.writeByteArray(new byte[]{1, 4, 7}, 1, 2);
      reply.writeLongArray(new long[]{Long.MIN_VALUE});
      reply.writeFloatArray(new float[]{-1.5f});
      reply.writeDoubleArray(new double[]{1.25});
      reply.writeBooleanArray(new boolean[]{true, false});
      return true;
    }
    @Override public void onUnbind(Request r) { check(r.extras().getBoolean("ok", false)); unbound++; }
    @Override public void onRebind(Request r) { check(r.extras().getInt("client", -1) == 4); rebound++; }
    @Override public void onDestroy() { destroyed++; }
  }

  static final class Client implements ServiceConnection {
    IBinder endpoint;
    @Override public void onServiceConnected(ComponentName name, IBinder binder) { endpoint = binder; }
    @Override public void onServiceDisconnected(ComponentName name) {}
  }

  private Client connect(Context app, int index) throws Exception {
    Intent request = new Intent("example.BIND").setClassName(SERVICE.packageName(), SERVICE.className())
        .putExtra("ok", true).putExtra("client", index).putExtra("item", "value").addCategory("check");
    Client client = new Client();
    check(app.bindService(request, Context.BIND_AUTO_CREATE, Runnable::run, client));
    Parcel data = Parcel.obtain(), reply = Parcel.obtain();
    try {
      data.writeInterfaceToken("check.roundtrip");
      data.writeFloat(1.25f);
      data.writeDouble(-0.5);
      data.writeIntArray(new int[]{2, -4});
      data.writeStringArray(new String[]{"one", null});
      data.writeStringList(List.of("test", "two"));
      check(client.endpoint.transact(7, data, reply, 0));
      reply.readException();
      check(Arrays.equals(reply.createByteArray(), new byte[]{4, 7}));
      check(Arrays.equals(reply.createLongArray(), new long[]{Long.MIN_VALUE}));
      check(Arrays.equals(reply.createFloatArray(), new float[]{-1.5f}));
      check(Arrays.equals(reply.createDoubleArray(), new double[]{1.25}));
      check(Arrays.equals(reply.createBooleanArray(), new boolean[]{true, false}));
      reply.enforceNoDataAvail();
    } finally {
      data.recycle();
      reply.recycle();
    }
    return client;
  }

  @Override public void onInstall(PluginContext context) throws Exception {
    Context app = context.application();
    Registry registry = context.portable();
    registry.addPackage(SERVICE.packageName(), 3);
    registry.addBoundService(SERVICE, r -> SERVICE.equals(r.component()) && r.categories().contains("check")
        && "value".equals(r.extras().getString("item")), r -> r.extras().getInt("client", -1) == 3 ? other : shared);
    Client first = connect(app, 1), second = connect(app, 2), third = connect(app, 3);
    app.unbindService(first);
    check(shared.unbound == 0 && shared.rebound == 0 && other.unbound == 0);
    app.unbindService(second);
    check(shared.unbound == 1 && other.unbound == 0);
    app.unbindService(connect(app, 4));
    check(shared.unbound == 2 && shared.rebound == 1);
    app.unbindService(third);
    check(other.unbound == 1 && other.rebound == 0);
  }

  @Override public void close() {
    check(shared.destroyed == 1 && other.destroyed == 1 && shared.unbound == 2 && other.unbound == 1);
    System.err.println("portable lifecycle and parcels passed");
  }
}
