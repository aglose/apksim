package check;

import android.content.Intent;
import android.os.Binder;
import android.os.Parcel;
import android.os.RemoteException;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import org.json.JSONObject;

/** Loaded by the ART adapter only. No engine or sibling implementation should be visible. */
public final class ArtExtensions implements ApksimPlugin {
  @Override public void onInstall(PluginContext context) throws Exception {
    if (JSONObject.class.getClassLoader() != Intent.class.getClassLoader()) throw new AssertionError("private JSON");
    try {
      Class.forName("dev.apksim.art.Vm");
      throw new AssertionError("engine visible");
    } catch (ClassNotFoundException expected) {}
    String greeting = new JSONObject("{\"message\":\"hello\"}").getString("message");
    context.addControlCommand("example.echo", arg -> greeting + " " + arg);
    context.addControlCommand("activity", arg -> "shadowed");
    context.addControlCommand("example.multiline", arg -> "one\ntwo");
    try {
      context.addControlCommand("example.echo", arg -> "duplicate");
      throw new AssertionError("duplicate verb");
    } catch (IllegalArgumentException expected) {}
    context.addSystemService("check.own", new Binder() {
      @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
        if (code != 1) return super.onTransact(code, data, reply, flags);
        data.enforceInterface("check.IOwn");
        String name = data.readString();
        reply.writeNoException();
        reply.writeString(greeting + " " + name);
        return true;
      }
    });
    for (String name : new String[] {"check.own", "healthconnect", "webviewupdate"}) {
      try {
        context.addSystemService(name, new Binder());
        throw new AssertionError("a second " + name);
      } catch (IllegalArgumentException expected) {}
    }
    context.addActivityResultHandler(intent -> null);
    context.addActivityResultHandler(intent -> "example.choose".equals(intent.getAction())
        ? new PluginContext.ActivityReply(-1, new Intent("example.answer").putExtra("text", greeting))
        : null);
  }
}
