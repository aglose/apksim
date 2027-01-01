package check;

import android.app.Activity;
import android.app.Application;
import android.app.Fragment;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.widget.TextView;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.util.ArrayList;
import java.util.List;

/** Asks the service plugin for all it has, with the calls an app would use. Another JAR, which shares no class with it. */
public final class GuestClient implements ApksimPlugin {
  private static boolean installed;

  private static void check(boolean right, String what) {
    if (!right) throw new AssertionError(what);
  }

  /** Starts the service plugin's screen from the app's activity, as a library would, and says what it hears. */
  public static final class Asker extends Fragment {
    private int flags;

    @Override public void onResume() {
      super.onResume();
      if (flags >= 0) startActivityForResult(new Intent("example.guest.SCREEN").addFlags(flags), 1);
      flags = -1;
    }

    @Override public void onActivityResult(int request, int code, Intent data) {
      System.err.println("guest client: answered " + code + (data == null ? "" : " with " + data.getIntExtra("answer", 0)));
    }
  }

  private static final class Resumed implements Application.ActivityLifecycleCallbacks {
    Activity activity;
    @Override public void onActivityResumed(Activity a) { activity = a; }
    @Override public void onActivityCreated(Activity a, Bundle state) {}
    @Override public void onActivityStarted(Activity a) {}
    @Override public void onActivityPaused(Activity a) {}
    @Override public void onActivityStopped(Activity a) {}
    @Override public void onActivitySaveInstanceState(Activity a, Bundle state) {}
    @Override public void onActivityDestroyed(Activity a) {}
  }

  @Override public void onInstall(PluginContext context) throws Exception {
    Resumed resumed = new Resumed();
    context.application().registerActivityLifecycleCallbacks(resumed);
    context.addCommand(args -> {
      Asker asker = new Asker();
      asker.flags = args[0].equals("new-task") ? Intent.FLAG_ACTIVITY_NEW_TASK : 0;
      resumed.activity.getFragmentManager().beginTransaction().add(asker, args[0]).commit();
      return "asked";
    });
    check(!installed, "static state of the test before");
    installed = true;
    try {
      Class.forName("example.guest.Service");
      throw new AssertionError("another plugin's classes are visible");
    } catch (ClassNotFoundException expected) {}
    Application app = context.application();
    try {
      app.getClassLoader().loadClass("check.GuestClient");
      throw new AssertionError("the app sees a plugin's classes");
    } catch (ClassNotFoundException expected) {}
    PackageManager pm = app.getPackageManager();
    check(pm.getPackageInfo("example.guest", 0).getLongVersionCode() == 7, "version");
    ComponentName name = new ComponentName("example.guest", "example.guest.Greeter");
    check(pm.getPackageInfo("example.guest", PackageManager.GET_SIGNATURES).signatures[0].toByteArray().length == 3, "signature");
    check("example.guest".equals(pm.getActivityInfo(new ComponentName("example.guest", "example.guest.Screen"), 0).packageName), "activity");
    check(pm.getInstalledPackages(0).stream().filter(p -> p.packageName.equals("example.guest")).count() == 1, "one package");
    Intent request = new Intent("example.guest.GREET").setPackage("example.guest");
    check(pm.resolveService(request, 0) != null, "no service for the action");
    List<IBinder> connected = new ArrayList<>();
    ServiceConnection connection = new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName service, IBinder binder) {
        check(name.equals(service), String.valueOf(service));
        connected.add(binder);
      }
      @Override public void onServiceDisconnected(ComponentName service) {}
    };
    check(app.bindService(request.setComponent(name), Context.BIND_AUTO_CREATE, Runnable::run, connection), "bind");
    Parcel data = Parcel.obtain(), reply = Parcel.obtain();
    check(connected.get(0).transact(IBinder.FIRST_CALL_TRANSACTION, data, reply, 0), "reply");
    reply.readException();
    check("Hello from a guest plugin".equals(reply.readString()), "greeting");
    app.unbindService(connection);
    System.err.println("guest client: greeted");
    new Handler(Looper.getMainLooper()).post(() -> {
      app.startActivity(new Intent("example.guest.SCREEN").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
      try {
        ClassLoader loader = app.createPackageContext("example.guest", Context.CONTEXT_INCLUDE_CODE | Context.CONTEXT_IGNORE_SECURITY).getClassLoader();
        TextView view = (TextView) loader.loadClass("example.guest.Label").getConstructor(Context.class).newInstance(app);
        System.err.println("guest client: " + view.getText());
      } catch (ReflectiveOperationException | PackageManager.NameNotFoundException e) {
        System.err.println("guest client: no class from the package, " + e);
      }
    });
  }

  @Override public void close() {
    System.err.println("guest client closed");
  }
}
