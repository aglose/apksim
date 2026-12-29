package check;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.IBinder;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.PortablePlugin;

/** A service that becomes private or disabled must stop accepting binds from the next test. */
public final class LastingEligibility implements PortablePlugin {
  private static final String PACKAGE = "check.eligibility";
  private static final String[] SERVICES = {"Private", "Disabled"};
  private static int installs;

  @Override public void install(Registry registry) {
    boolean available = ++installs % 2 == 1;
    registry.addPackage(PACKAGE, 1);
    for (String name : SERVICES) {
      Component component = new Component(PACKAGE, PACKAGE + "." + name);
      ServiceSpec spec = new ServiceSpec(component, null,
          available || !name.equals("Private"), available || !name.equals("Disabled"));
      registry.addBoundService(spec, request -> component.equals(request.component()),
          request -> (code, data, reply, flags) -> false);
      if (!available) {
        try {
          registry.addBoundService(component, request -> true, request -> null);
          throw new AssertionError("duplicate accepted for " + name);
        } catch (IllegalArgumentException expected) {
          if (!expected.getMessage().contains("duplicate plugin service")) throw expected;
        }
      }
    }
  }

  // A second plugin checks binds after the service plugin has finished its installation.
  public static final class Client implements ApksimPlugin {
    private static int tests;

    @Override public void onInstall(PluginContext context) {
      boolean available = ++tests % 2 == 1;
      Context app = context.application();
      for (String name : SERVICES) {
        var intent = new Intent().setComponent(new ComponentName(PACKAGE, PACKAGE + "." + name));
        var connection = new ServiceConnection() {
          boolean connected;
          @Override public void onServiceConnected(ComponentName component, IBinder binder) { connected = true; }
          @Override public void onServiceDisconnected(ComponentName component) {}
        };
        boolean bound = app.bindService(intent, Context.BIND_AUTO_CREATE, Runnable::run, connection);
        if (bound != available || connection.connected != available)
          throw new AssertionError(name + " in test " + tests + ": bound=" + bound + " connected=" + connection.connected);
        if (bound) app.unbindService(connection);
      }
      System.err.println("lasting eligibility: test " + tests + " passed");
    }
  }
}
