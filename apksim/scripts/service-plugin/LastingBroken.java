package check;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Binder;
import android.os.IBinder;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;

/** With lasting=true: fails in the first test once its service is registered, which no later test may see. */
public final class LastingBroken implements ApksimPlugin {
  private static final ComponentName SERVICE = new ComponentName("check.broken", "check.broken.Service");
  private static int installs;

  @Override public void onInstall(PluginContext context) {
    if (++installs == 1) {
      context.addBoundService(SERVICE, intent -> SERVICE.equals(intent.getComponent()), intent -> new Binder());
      throw new IllegalStateException("broken in the first test");
    }
    // Asked while this plugin installs, a bind may still wait for the service: ask once the app runs.
    new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> {
      boolean bound = context.application().bindService(new Intent().setComponent(SERVICE), Context.BIND_AUTO_CREATE, Runnable::run,
          new ServiceConnection() {
            @Override public void onServiceConnected(ComponentName name, IBinder binder) {}
            @Override public void onServiceDisconnected(ComponentName name) {}
          });
      System.err.println("lasting broken: " + (bound ? "bound to" : "refused") + " the service of the failed install");
    });
  }

  @Override public void close() {}
}
