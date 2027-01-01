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
 *
 * <p>The bind's flags travel in the intent ({@link #FLAGS_EXTRA}, taken out before the service sees it), so the service's
 * app binds with the client's: without BIND_AUTO_CREATE the binding waits for the service to be created there, as on a
 * device. A content provider of another app is reached the same way ({@link #acquire}, RemoteProviders): its binder is
 * asked for as a bind of a made-up component ({@link #PROVIDER}), and the caller's thread waits for it, as
 * ContentResolver's acquireProvider waits for the provider's process to publish it.
 */
final class RemoteServices {
  private RemoteServices() {}

  /** The client's bind flags, in the intent the system hands the service's app. */
  static final String FLAGS_EXTRA = "dev.apksim.system.bindFlags";
  /** The component a provider's binder is asked for by, with the authority in {@link #AUTHORITY_EXTRA}. */
  static final String PROVIDER = "dev.apksim.system.ContentProvider";
  static final String AUTHORITY_EXTRA = "dev.apksim.system.authority";

  /** A client's binding: its connection and where callbacks run. */
  private static final class Binding implements IBinder.DeathRecipient {
    final int id;
    final ServiceConnection connection;
    final Executor executor;
    final ComponentName name;
    volatile IBinder binder;
    boolean answered;  // includes a null binding
    boolean connected;  // onServiceConnected reached the connection's thread
    /** Its service went (onBindingDied was called); kept until unbindService, which then calls nothing back. */
    volatile boolean ended;
    /** A provider's binder waited for ({@link #acquire}): completed with it, or null when refused; no connection. */
    java.util.concurrent.CompletableFuture<IBinder> waiter;
    Runnable onDeath;

    Binding(int id, ServiceConnection connection, Executor executor, ComponentName name) {
      this.id = id;
      this.connection = connection;
      this.executor = executor;
      this.name = name;
    }

    @Override
    public void binderDied() {
      ended(id);
    }

    void unlink() {
      if (binder != null) binder.unlinkToDeath(this, 0);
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
    Intent out = new Intent(intent).setComponent(c).putExtra(FLAGS_EXTRA, flags);
    SystemLink.send("bind " + b.id + " " + SystemLink.encode(out) + " " + SystemLink.apkOf(c.getPackageName()));
    return true;
  }

  /**
   * Another app's content provider binder for AUTHORITY (RemoteProviders), waiting up to TIMEOUT_MS for the system to
   * start that app and for it to hand the binder out; null when it refuses or does not answer. ON_DEATH runs once when
   * that app ends. Answered off the main thread (Control takes `system bound` for a waiting id itself), so the main
   * thread may wait here, as an app's main thread waits for a provider on a device.
   */
  static IBinder acquire(String pkg, String authority, long timeoutMs, Runnable onDeath) {
    Binding b;
    synchronized (bindings) {
      b = new Binding(nextId++, null, null, new ComponentName(pkg, PROVIDER));
      b.waiter = new java.util.concurrent.CompletableFuture<>();
      b.onDeath = onDeath;
      bindings.put(b.id, b);
    }
    Intent out = new Intent().setComponent(b.name).putExtra(AUTHORITY_EXTRA, authority);
    // `provider`, not `bind`: the system answers it on a connection of its own, as the one it sends input on may be
    // holding a command for the main thread this may be blocking.
    SystemLink.send("provider " + b.id + " " + SystemLink.encode(out) + " " + SystemLink.apkOf(pkg));
    IBinder binder = null;
    try {
      binder = b.waiter.get(timeoutMs, java.util.concurrent.TimeUnit.MILLISECONDS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    } catch (java.util.concurrent.ExecutionException | java.util.concurrent.TimeoutException e) {
      // Not answered: as refused.
    }
    if (binder == null) {
      synchronized (bindings) {
        bindings.remove(b.id);
      }
      b.unlink();
      if (!b.ended) SystemLink.send("unbind " + b.id);
    }
    return binder;
  }

  /** Whether ID is a provider's binder some thread waits for: Control answers its `system bound` on arrival. */
  static boolean waited(int id) {
    synchronized (bindings) {
      Binding b = bindings.get(id);
      return b != null && b.waiter != null;
    }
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
    for (Binding b : gone) {
      b.unlink();
      if (!b.ended) SystemLink.send("unbind " + b.id);
    }
    return !gone.isEmpty();
  }

  /** `system bound ID ENDPOINT HANDLE`: the other app's binder (ENDPOINT 0: its onBind returned null). */
  static String bound(int id, String endpoint, int handle) throws Exception {
    Binding b;
    synchronized (bindings) {
      b = bindings.get(id);
      if (b == null || b.ended) return Answers.failed("no binding " + id);
      if (b.answered) return "ok";
    }
    // Connecting can block. Do it outside the lock, then check again: the client may have unbound,
    // a provider's waiter timed out or the peer died while linkToDeath was connecting.
    IBinder binder = endpoint.equals("0") ? null : RemoteBinders.get(endpoint, handle);
    if (binder != null) binder.linkToDeath(b, 0);
    synchronized (bindings) {
      if (bindings.get(id) != b || b.ended || b.answered) {
        if (binder != null) binder.unlinkToDeath(b, 0);
        return Answers.failed("no pending binding " + id);
      }
      b.answered = true;
      b.binder = binder;
    }
    if (b.waiter != null) b.waiter.complete(binder);
    else run(b, false, () -> {
      if (binder == null) b.connection.onNullBinding(b.name);
      else b.connection.onServiceConnected(b.name, binder);
    });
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
      if (b == null || b.ended) return Answers.failed("no binding " + id);
      b.ended = true;
      if (b.waiter != null) bindings.remove(id);
    }
    b.unlink();
    if (b.waiter != null) {
      b.waiter.complete(null);
      if (b.binder != null && b.onDeath != null) b.onDeath.run();
      return "ok";
    }
    if (b.binder != null) {
      run(b, true, () -> {
        if (b.connected) b.connection.onServiceDisconnected(b.name);
        b.connection.onBindingDied(b.name);
      });
    } else {
      System.err.println("[apksim] bindService: " + b.name.flattenToShortString() + " could not be bound in its app");
    }
    return "ok";
  }

  private static void run(Binding b, boolean death, Runnable r) {
    Runnable callback = () -> {
      synchronized (bindings) {
        // An executor or the main looper can hold this callback past unbind or the peer's death.
        if (bindings.get(b.id) != b || b.ended != death) return;
        if (!death && b.binder != null) b.connected = true;
      }
      r.run();
    };
    if (b.executor != null) b.executor.execute(callback);
    else main.post(callback);
  }

  // ---------------------------------------------------------------- the service's side

  /** `system bind TOKEN INTENT`: another app binds one of this app's services. */
  static String serve(Application app, int token, Intent intent) {
    ComponentName c = intent.getComponent();
    if (c != null && c.getClassName().equals(PROVIDER) && app.getPackageName().equals(c.getPackageName())) {
      return RemoteProviders.serve(app, token, intent.getStringExtra(AUTHORITY_EXTRA));
    }
    int flags = Context.BIND_AUTO_CREATE;
    try {
      flags = intent.getIntExtra(FLAGS_EXTRA, flags);
      intent.removeExtra(FLAGS_EXTRA);
    } catch (RuntimeException e) {
      // Extras of a class this app lacks: the bind goes ahead with the default, and onBind sees what a device would.
    }
    String refused = null;
    try {
      if (c == null || !app.getPackageName().equals(c.getPackageName())) refused = "not a service of " + app.getPackageName();
      else if (!app.getPackageManager().getServiceInfo(c, 0).exported) refused = c.getClassName() + " is not exported";
    } catch (Exception e) {
      refused = e.toString();
    }
    if (refused != null) {
      SystemLink.send("unbound " + token);
      return Answers.failed("error: " + refused);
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
    if (!ctx.bindService(intent, conn, flags)) {
      synchronized (served) {
        served.remove(token);
      }
      SystemLink.send("unbound " + token);
      return Answers.failed("error: the bind was refused");
    }
    return "ok";
  }

  /** `system unbind TOKEN`: the other app unbound, or ended. */
  static String unserve(int token) {
    ServiceConnection conn;
    synchronized (served) {
      conn = served.remove(token);
    }
    if (conn == null) return Answers.failed("no binding " + token);
    RuntimeEnvironment.getApplication().unbindService(conn);
    return "ok";
  }
}
