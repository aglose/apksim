package check;

import android.content.ComponentName;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.util.List;

/** With lasting=true: its Binder goes on working in later tests, and it counts the calls of each test from one. */
public final class LastingService implements ApksimPlugin {
  static final ComponentName SERVICE = new ComponentName("check.lasting", "check.lasting.Service");
  /** In a static, because a Binder that the app kept is one of an earlier instance. */
  private static int calls;
  private static int installs;

  @Override public void onInstall(PluginContext context) {
    installs++;
    context.addPackage(named(SERVICE.getPackageName()), List.of());
    if (installs == 1) {  // in the first test only: the others must not see them
      context.addPackage(named("check.first"), List.of());
      var first = new ComponentName("check.first", "check.first.Service");
      context.addBoundService(first, intent -> first.equals(intent.getComponent()), intent -> new Binder());
    }
    context.addBoundService(SERVICE, intent -> SERVICE.equals(intent.getComponent()), intent -> new Binder() {
      @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
          throws android.os.RemoteException {
        if (code != IBinder.FIRST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags);
        reply.writeNoException();
        reply.writeInt(++calls);
        // Loaded by the second test at the earliest, through a Binder of the first.
        reply.writeString(installs == 1 ? "first" : Later.answer());
        return true;
      }
    });
  }

  @Override public void close() {
    calls = 0;
  }

  private static PackageInfo named(String name) {
    PackageInfo info = new PackageInfo();
    info.packageName = name;
    info.applicationInfo = new ApplicationInfo();
    info.applicationInfo.packageName = name;
    return info;
  }

  private static final class Later {
    static String answer() { return "later"; }
  }
}
