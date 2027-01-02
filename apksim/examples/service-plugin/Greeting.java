package example;

import android.content.ComponentName;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.util.List;

/** A client can bind to example.greeting/.Service and ask for a greeting. */
public final class Greeting implements ApksimPlugin {
  @Override public void onInstall(PluginContext context) {
    PackageInfo info = new PackageInfo();
    info.packageName = "example.greeting";
    info.applicationInfo = new ApplicationInfo();
    info.applicationInfo.packageName = info.packageName;
    info.setLongVersionCode(1);
    context.addPackage(info, List.of());

    ComponentName component = new ComponentName(info.packageName, "example.greeting.Service");
    context.addBoundService(component, intent -> component.equals(intent.getComponent()), intent -> new Binder() {
      @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
          throws android.os.RemoteException {
        if (code != IBinder.FIRST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags);
        reply.writeNoException();
        reply.writeString("Hello from apksim");
        return true;
      }
    });
  }
}
