package example.guest;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageInfo;
import android.content.pm.Signature;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import example.library.Note;
import java.util.List;

/** One JAR for both engines: a package with a bound service, a screen, a command and a class that clients load by name. */
public final class Service implements ApksimPlugin {
  static final String PKG = "example.guest";

  @Override public void onInstall(PluginContext context) {
    PackageInfo info = new PackageInfo();
    info.packageName = PKG;
    info.setLongVersionCode(7);
    info.signatures = new Signature[] {new Signature(new byte[] {1, 2, 3})};
    ActivityInfo screen = new ActivityInfo();
    screen.name = PKG + ".Screen";
    info.activities = new ActivityInfo[] {screen};
    context.addPackage(info, List.of());
    ComponentName name = new ComponentName(PKG, PKG + ".Greeter");
    context.addBoundService(name, intent -> name.equals(intent.getComponent()) || "example.guest.GREET".equals(intent.getAction()), intent -> new Binder() {
      @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
        if (code != IBinder.FIRST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags);
        reply.writeNoException();
        reply.writeString("Hello from a guest plugin");
        return true;
      }
    });
    PackageInfo shared = new PackageInfo();
    shared.packageName = "example.shared";
    shared.setLongVersionCode(1);
    shared.signatures = info.signatures;
    context.addPackage(shared, List.of());
    context.addSystemService("example.guest.own", new Binder() {
      @Override public String getInterfaceDescriptor() { return "example.IOwn"; }
    });
    try { // of --engine art only
      context.addControlCommand("guest.echo", arg -> "echo " + arg);
      context.addActivityResultHandler(intent -> "example.guest.REPLY".equals(intent.getAction())
          ? new PluginContext.ActivityReply(Activity.RESULT_OK, new Intent().putExtra("answer", 43)) : null);
    } catch (UnsupportedOperationException expected) {
      System.err.println("guest service: " + expected.getMessage());
    }
    context.addActivity(intent -> "example.guest.SCREEN".equals(intent.getAction()), (from, intent, result) -> {
      Note note = intent.getParcelableExtra("note");
      if (note != null) System.err.println("guest service: note " + note.text);
      System.err.println("guest screen shown" + (from == null ? "" : " to " + from.getClass().getSimpleName()));
      result.set(Activity.RESULT_OK, new Intent().putExtra("answer", 42));
    });
    context.addCommand(args -> args.length == 0 ? "usage: plugin guest.service WORD" : "heard " + String.join("+", args));
  }

  @Override public void close() {
    System.err.println("guest service closed");
  }
}
