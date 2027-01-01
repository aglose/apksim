package check;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.os.IBinder;
import android.os.Parcel;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;

/** Keeps its Binder in a static from the first test on, as a library in an app does. Linked with nothing of LastingService's JAR. */
public final class LastingClient implements ApksimPlugin {
  private static final ComponentName SERVICE = new ComponentName("check.lasting", "check.lasting.Service");
  private static LastingClient last;
  private static IBinder kept;
  private static int tests;
  private Context app;

  @Override public void onInstall(PluginContext context) throws Exception {
    app = context.application();
    if (last == this || (last == null) != (tests == 0)) throw new AssertionError("not a new instance");
    last = this;
    tests++;
    if (tests == 1) {
      bind(binder -> kept = binder);
      if (kept == null) throw new AssertionError("not connected");
    }
    String answer = tests == 1 ? "first" : "later";
    call(kept, 1, answer);  // the count starts anew in each test
    IBinder[] fresh = new IBinder[1];
    bind(binder -> fresh[0] = binder);
    if (fresh[0] == null || fresh[0] == kept) throw new AssertionError("not bound anew");
    call(fresh[0], 2, answer);  // one state, whichever Binder is asked

    var first = new Intent().setComponent(new ComponentName("check.first", "check.first.Service"));
    boolean there;
    try {
      app.getPackageManager().getPackageInfo("check.first", 0);
      there = true;
    } catch (PackageManager.NameNotFoundException e) {
      there = false;
    }
    if (there != (tests == 1)) throw new AssertionError("a package of the first test: " + there);
    if ((app.getPackageManager().resolveService(first, 0) != null) != (tests == 1)) throw new AssertionError("a service of the first test");
    if (app.bindService(first, Context.BIND_AUTO_CREATE, Runnable::run, new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName name, IBinder binder) {}
      @Override public void onServiceDisconnected(ComponentName name) {}
    }) != (tests == 1)) throw new AssertionError("a bind to a service of the first test");
    System.err.println("lasting client: test " + tests + " passed");
  }

  /** Between two tests, when the service isn't registered: the bind must be kept for the next one. */
  @Override public void close() {
    int closed = tests;
    bind(binder -> {
      if (tests != closed) throw new AssertionError("connected in the wrong test");
      System.err.println("lasting client: connected again");
    });
  }

  private interface Connected { void to(IBinder binder); }

  private void bind(Connected connected) {
    var connection = new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName name, IBinder binder) { connected.to(binder); }
      @Override public void onServiceDisconnected(ComponentName name) {}
    };
    if (!app.bindService(new Intent().setComponent(SERVICE), Context.BIND_AUTO_CREATE, Runnable::run, connection)) {
      throw new AssertionError("bind refused");
    }
  }

  private static void call(IBinder binder, int count, String answer) throws Exception {
    Parcel data = Parcel.obtain(), reply = Parcel.obtain();
    try {
      if (!binder.transact(IBinder.FIRST_CALL_TRANSACTION, data, reply, 0)) throw new AssertionError("no answer");
      reply.readException();
      int counted = reply.readInt();
      String answered = reply.readString();
      if (counted != count || !answer.equals(answered)) {
        throw new AssertionError("call " + counted + " " + answered + ", not " + count + " " + answer);
      }
    } finally {
      data.recycle();
      reply.recycle();
    }
  }
}
