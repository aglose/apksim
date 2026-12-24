package check;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.IBinder;
import android.os.Parcel;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.util.ArrayList;
import java.util.List;

/** Separately compiled client using only the API and Android, with no link to the service JAR. */
public final class Probe implements ApksimPlugin {
  private static boolean installed;

  @Override public void onInstall(PluginContext context) throws Exception {
    if (installed) throw new AssertionError("static state from the previous test");
    installed = true;
    try {
      Class.forName("example.Greeting");
      throw new AssertionError("sibling implementation visible");
    } catch (ClassNotFoundException expected) {}
    Context app = context.application();
    var pm = app.getPackageManager();
    if (pm.getPackageInfo("example.greeting", 0).getLongVersionCode() != 1) throw new AssertionError("version");
    var service = new ComponentName("example.greeting", "example.greeting.Service");
    Intent request = new Intent().setComponent(service);
    if (pm.resolveService(request, 0) == null) throw new AssertionError("missing service");
    List<IBinder> connected = new ArrayList<>();
    var connection = new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName name, IBinder binder) {
        if (!service.equals(name)) throw new AssertionError(name);
        connected.add(binder);
      }
      @Override public void onServiceDisconnected(ComponentName name) {}
    };
    if (!app.bindService(request, Context.BIND_AUTO_CREATE, Runnable::run, connection)) throw new AssertionError("bind");
    Parcel data = Parcel.obtain(), reply = Parcel.obtain();
    try {
      if (!connected.getFirst().transact(IBinder.FIRST_CALL_TRANSACTION, data, reply, 0)) throw new AssertionError("reply");
      reply.readException();
      if (!"Hello from apksim".equals(reply.readString())) throw new AssertionError("wrong greeting");
    } finally {
      data.recycle();
      reply.recycle();
      app.unbindService(connection);
    }
    System.err.println("probe received greeting");
  }

  @Override public void close() {
    System.err.println("probe closed");
  }
}
