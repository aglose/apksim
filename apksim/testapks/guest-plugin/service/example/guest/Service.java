package example.guest;

import android.app.Activity;
import android.app.Application;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageInfo;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Message;
import android.os.Messenger;
import android.os.Parcel;
import android.os.ResultReceiver;
import android.os.RemoteException;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import example.library.Note;
import example.library.Voice;
import java.util.ArrayList;
import java.util.List;
import java.util.ServiceLoader;

/** One JAR for both engines: a package with a bound service, a screen, a command and a class that clients load by name. */
public final class Service implements ApksimPlugin {
  static final String PKG = "example.guest";
  private static Bundle kept, received;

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
        if (code == IBinder.FIRST_CALL_TRANSACTION + 1) {
          Bundle request = data.readTypedObject(Bundle.CREATOR);
          request.setClassLoader(Service.class.getClassLoader());
          hear("request", request);
          Bundle first = (Bundle) request.getParcelableArray("bundles")[0], second = (Bundle) request.getParcelableArray("bundles")[0];
          first.putString("changed", "yes");
          System.err.println("guest service: a change " + second.getString("changed"));
          first.setClassLoader(Service.class.getClassLoader());
          hear("array", first);
          reply.writeNoException();
          reply.writeTypedObject(notes("r"), 0);
          new Handler(Looper.getMainLooper()).post(() -> send(context.application(), request));
          return true;
        }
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
    shared.requestedPermissions = new String[] {"example.ONE", "example.BOTH"};
    shared.requestedPermissionsFlags = new int[] {PackageInfo.REQUESTED_PERMISSION_GRANTED, 0};
    context.addPackage(shared, List.of());
    context.addSystemService("example.guest.own", new Binder() {
      @Override public String getInterfaceDescriptor() { return "example.IOwn"; }
    });
    context.application().registerReceiver(new BroadcastReceiver() {
      @Override public void onReceive(Context from, Intent intent) {
        if (isOrderedBroadcast()) {
          Bundle own = notes("7");
          setResultExtras(own);
          System.err.println("guest service: its own result " + (getResultExtras(false) == own));
        }
        else if (intent.hasExtra("again")) hear("kept", intent.hasExtra("receiver") ? received : kept); // which the app has read its own copy of
        else hear("registered", new Intent().putExtras(intent).getExtras());
      }
    }, new IntentFilter("example.guest.REGISTERED"), Context.RECEIVER_EXPORTED);
    for (Voice voice : ServiceLoader.load(Voice.class, Service.class.getClassLoader())) System.err.println("guest service: voice of " + voice.says());
    try { // of --engine art only
      context.addControlCommand("guest.echo", arg -> "echo " + arg);
      for (Voice voice : ServiceLoader.load(Voice.class, Thread.currentThread().getContextClassLoader())) System.err.println("guest service: also " + voice.says());
      context.addActivityResultHandler(intent -> "example.guest.REPLY".equals(intent.getAction())
          ? new PluginContext.ActivityReply(Activity.RESULT_OK, new Intent().putExtra("answer", 43)) : null);
    } catch (UnsupportedOperationException expected) {
      System.err.println("guest service: " + expected.getMessage());
    }
    context.addActivity(intent -> "example.guest.SCREEN".equals(intent.getAction()), (from, intent, result) -> {
      Note note = intent.getParcelableExtra("note");
      if (note != null) System.err.println("guest service: note " + note.text);
      System.err.println("guest screen shown" + (from == null ? "" : " to " + from.getClass().getSimpleName()));
      result.set(Activity.RESULT_OK, new Intent().putExtra("answer", 42).putExtras(notes("s")));
    });
    context.addCommand(args -> args.length == 0 ? "usage: plugin guest.service WORD" : "heard " + String.join("+", args));
  }

  private static void hear(String how, Bundle extras) {
    Note note = extras.getParcelable("note");
    Note listed = (Note) extras.getParcelableArrayList("list").get(0);
    Note nested = extras.getBundle("bundle").getParcelable("note");
    System.err.println("guest service: " + how + " " + note.text + listed.text + nested.text);
  }

  private static Bundle notes(String text) {
    Bundle in = new Bundle(), all = new Bundle();
    in.putParcelable("note", new Note(text));
    all.putParcelable("note", new Note(text));
    all.putParcelableArrayList("list", new ArrayList<>(List.of(new Note(text))));
    all.putBundle("bundle", in);
    return all;
  }

  /** A Note to each of the app's components, as a service does that answers later: by name, and through the app's PendingIntents. */
  private static void send(Application app, Bundle request) {
    try {
      app.sendBroadcast(new Intent().setClassName("example.app", "example.app.Hearer").putExtras(notes("1")));
      app.sendBroadcast(new Intent("example.app.REGISTERED").putExtras(notes("2")));
      app.sendStickyBroadcast(new Intent("example.app.STICKY").putExtras(notes("8")));
      app.startService(new Intent().setClassName("example.app", "example.app.Worker").putExtras(notes("3")));
      app.startActivity(new Intent().setClassName("example.app", "example.app.Main").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP)
          .putExtras(notes("4")));
      for (String kind : new String[] {"broadcast", "service", "activity"})
        ((PendingIntent) request.getParcelable("pending " + kind)).send(app, 0, new Intent().putExtras(notes("5")));
      ((ResultReceiver) request.getParcelable("receiver")).send(0, received = notes("9"));
      Uri notes = Uri.parse("content://example.app.notes");
      Bundle asked = notes("c"), answer = app.getContentResolver().call(notes, "swap", null, asked);
      answer.setClassLoader(Service.class.getClassLoader());
      hear("answer", answer);
      hear("asked", asked);
      app.getContentResolver().call(notes, "again", null, null);
      Message message = Message.obtain();
      message.setData(kept = notes("6"));
      ((Messenger) request.getParcelable("messenger")).send(message);
    } catch (PendingIntent.CanceledException | RemoteException e) {
      throw new AssertionError(e);
    }
  }

  @Override public void close() {
    System.err.println("guest service closed");
  }
}
