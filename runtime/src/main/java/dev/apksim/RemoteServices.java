package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Executor;
import org.robolectric.RuntimeEnvironment;

/**
 * bindService across apps under `apksim os` (docs/multi-app.md phase 4). The client's side: a bind that resolves to
 * another app's exported service goes to the system (`[apksim] system: bind ID INTENT APK`); the system has that app
 * bind its own service and export the binder (RemoteBinders), and answers `system bound ID ENDPOINT HANDLE`, upon which
 * the connection gets onServiceConnected with a proxy, on the main thread (or the bind's Executor). The service's
 * side: `system bind TOKEN INTENT` binds the app's own service as any bind here (BoundServices) and prints `[apksim]
 * system: bound TOKEN ENDPOINT HANDLE` (ENDPOINT: RemoteBinders.endpoint, the port and its key). When the service's app ends, the proxy dies: the connection gets
 * onServiceDisconnected and onBindingDied, as on a device when the service's process goes.
 */
final class RemoteServices {
  private RemoteServices() {}

  /** A client's binding: its connection and where callbacks run. */
  private static final class Binding {
    final int id;
    final ServiceConnection connection;
    final Executor executor;
    final ComponentName name;
    volatile IBinder binder;
    /** Its service went (onBindingDied was called); kept until unbindService, which then calls nothing back. */
    volatile boolean ended;

    Binding(int id, ServiceConnection connection, Executor executor, ComponentName name) {
      this.id = id;
      this.connection = connection;
      this.executor = executor;
      this.name = name;
    }
  }

  private static final Map<Integer, Binding> bindings = new HashMap<>();
  private static int nextId = 1;
  /** The service's side: the binds made here for other apps, by token. */
  private static final Map<Integer, ServiceConnection> served = new HashMap<>();
  private static final Handler main = new Handler(Looper.getMainLooper());

  // ---------------------------------------------------------------- the client's side

  /**
   * Binds another app's exported service through the system and returns true, or false if it is not one. A service of
   * another app that is not exported is refused as ActiveServices does: a SecurityException for the caller.
   */
  static boolean bind(Intent intent, int flags, Executor executor, ServiceConnection connection) {
    ComponentName c = SystemLink.resolveService(intent);
    if (c == null) {
      if (SystemLink.privateService(intent)) throw new SecurityException("Not allowed to bind to service " + intent);
      return false;
    }
    Binding b;
    synchronized (bindings) {
      b = new Binding(nextId++, connection, executor, c);
      bindings.put(b.id, b);
    }
    SystemLink.send("bind " + b.id + " " + SystemLink.encode(new Intent(intent).setComponent(c)) + " " + SystemLink.apkOf(c.getPackageName()));
    return true;
  }

  /**
   * Unbinds every binding of a connection to another app's service; false if it has none. One whose service already
   * went still counts (the app owes unbindService after onBindingDied), and nothing is called back for it.
   */
  static boolean unbind(ServiceConnection connection) {
    List<Binding> gone = new ArrayList<>();
    synchronized (bindings) {
      for (Binding b : bindings.values()) if (b.connection == connection) gone.add(b);
      for (Binding b : gone) bindings.remove(b.id);
    }
    for (Binding b : gone) if (!b.ended) SystemLink.send("unbind " + b.id);
    return !gone.isEmpty();
  }

  /** `system bound ID ENDPOINT HANDLE`: the other app's binder (ENDPOINT 0: its onBind returned null). */
  static String bound(int id, String endpoint, int handle) throws Exception {
    Binding b;
    synchronized (bindings) {
      b = bindings.get(id);
    }
    if (b == null || b.ended) return "no binding " + id;  // unbound meanwhile: the system unbinds it there
    if (endpoint.equals("0")) {
      run(b, () -> b.connection.onNullBinding(b.name));
      return "ok";
    }
    IBinder binder = RemoteBinders.get(endpoint, handle);
    // The service's process going is the binding dying, as LoadedApk's ServiceDispatcher sees it. Linked first: if
    // it is already gone, the system's `unbound` follows and only the failure is logged (no disconnect without a
    // connect).
    binder.linkToDeath(() -> ended(id), 0);
    b.binder = binder;
    run(b, () -> b.connection.onServiceConnected(b.name, binder));
    return "ok";
  }

  /**
   * `system unbound ID`, or a proxy's death: the service went (its app ended, or it refused the bind). Called back
   * once, whichever comes first; the binding stays until unbindService.
   */
  static String ended(int id) {
    Binding b;
    synchronized (bindings) {
      b = bindings.get(id);
      if (b == null || b.ended) return "no binding " + id;
      b.ended = true;
    }
    if (b.binder != null) {
      run(b, () -> {
        b.connection.onServiceDisconnected(b.name);
        b.connection.onBindingDied(b.name);
      });
    } else {
      System.err.println("[apksim] bindService: " + b.name.flattenToShortString() + " could not be bound in its app");
    }
    return "ok";
  }

  private static void run(Binding b, Runnable r) {
    if (b.executor != null) b.executor.execute(r);
    else main.post(r);
  }

  // ---------------------------------------------------------------- the service's side

  /** `system bind TOKEN INTENT`: another app binds one of this app's services. */
  static String serve(Application app, int token, Intent intent) {
    ComponentName c = intent.getComponent();
    String refused = null;
    try {
      if (c == null || !app.getPackageName().equals(c.getPackageName())) refused = "not a service of " + app.getPackageName();
      else if (!app.getPackageManager().getServiceInfo(c, 0).exported) refused = c.getClassName() + " is not exported";
    } catch (Exception e) {
      refused = e.toString();
    }
    if (refused != null) {
      SystemLink.send("unbound " + token);
      return "error: " + refused;
    }
    ServiceConnection conn = new ServiceConnection() {
      @Override
      public void onServiceConnected(ComponentName name, IBinder service) {
        try {
          SystemLink.send("bound " + token + " " + RemoteBinders.endpoint() + " " + RemoteBinders.export(service));
        } catch (Exception e) {
          System.err.println("[apksim] cannot hand " + name.flattenToShortString() + " to another app: " + e);
          SystemLink.send("unbound " + token);
        }
      }

      @Override
      public void onNullBinding(ComponentName name) {
        SystemLink.send("bound " + token + " 0 0");
      }

      @Override
      public void onServiceDisconnected(ComponentName name) {
        SystemLink.send("unbound " + token);
      }
    };
    synchronized (served) {
      served.put(token, conn);
    }
    Context ctx = RuntimeEnvironment.getApplication();
    if (!ctx.bindService(intent, conn, Context.BIND_AUTO_CREATE)) {
      synchronized (served) {
        served.remove(token);
      }
      SystemLink.send("unbound " + token);
      return "error: the bind was refused";
    }
    return "ok";
  }

  /** `system unbind TOKEN`: the other app unbound, or ended. */
  static String unserve(int token) {
    ServiceConnection conn;
    synchronized (served) {
      conn = served.remove(token);
    }
    if (conn == null) return "no binding " + token;
    RuntimeEnvironment.getApplication().unbindService(conn);
    return "ok";
  }
}
