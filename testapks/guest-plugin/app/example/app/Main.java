package example.app;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Message;
import android.os.Messenger;
import android.os.Parcel;
import android.os.ResultReceiver;
import example.library.Note;
import example.library.Voice;
import java.util.ArrayList;
import java.util.List;
import java.util.ServiceLoader;

/** Gives the service plugin a Note of its own class in a Bundle, and says how each that the plugin sends arrives. */
public final class Main extends Activity {
  static final List<String> heard = new ArrayList<>();

  /** What came in EXTRAS. A note of the plugin's class is a ClassCastException here. */
  static synchronized void hear(String how, Bundle extras) {
    Note note = extras.getParcelable("note");
    Note listed = (Note) extras.getParcelableArrayList("list").get(0);
    Note nested = extras.getBundle("bundle").getParcelable("note");
    heard.add(how);
    System.err.println("guest app: " + how + " " + note.text + listed.text + nested.text);
  }

  static Bundle notes(String text) {
    Bundle in = new Bundle(), all = new Bundle();
    in.putParcelable("note", new Note(text));
    all.putParcelable("note", new Note(text));
    all.putParcelableArrayList("list", new ArrayList<>(List.of(new Note(text))));
    all.putBundle("bundle", in);
    return all;
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    for (Voice voice : ServiceLoader.load(Voice.class)) System.err.println("guest app: voice of " + voice.says());
    registerReceiver(new Registered(), new IntentFilter("example.app.REGISTERED"), Context.RECEIVER_EXPORTED);
    ServiceConnection connection = new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName name, IBinder binder) { ask(binder); }
      @Override public void onServiceDisconnected(ComponentName name) {}
    };
    bindService(new Intent("example.guest.GREET").setPackage("example.guest"), connection, Context.BIND_AUTO_CREATE);
  }

  private void ask(IBinder plugin) {
    int mutable = PendingIntent.FLAG_MUTABLE;
    Bundle request = notes("a");
    request.putParcelable("pending activity", PendingIntent.getActivity(this, 1, new Intent(this, Second.class).putExtras(notes("z")), mutable));
    request.putParcelable("pending service", PendingIntent.getService(this, 2, new Intent(this, Worker.class), mutable));
    request.putParcelable("pending broadcast", PendingIntent.getBroadcast(this, 3, new Intent(this, Hearer.class), mutable));
    request.putParcelable("messenger", new Messenger(new Handler(getMainLooper()) {
      @Override public void handleMessage(Message message) {
        message.getData().setClassLoader(Main.class.getClassLoader());
        hear("message", message.getData());
        sendBroadcast(new Intent("example.guest.REGISTERED").putExtra("again", true));
        hear("sticky", registerReceiver(null, new IntentFilter("example.app.STICKY")).getExtras());
      }
    }));
    request.putParcelableArray("bundles", new Bundle[] {notes("e")});
    request.putParcelable("receiver", new ResultReceiver(new Handler(getMainLooper())) {
      @Override protected void onReceiveResult(int code, Bundle data) {
        data.setClassLoader(Main.class.getClassLoader());
        hear("result receiver", data);
        sendBroadcast(new Intent("example.guest.REGISTERED").putExtra("again", true).putExtra("receiver", true));
      }
    });
    Message own = Message.obtain();
    Bundle same = notes("f");
    own.setData(same);
    try {
      new Messenger(new Handler(getMainLooper(), message -> {
        System.err.println("guest app: its own message " + (message.getData() == same));
        return true;
      })).send(own);
    } catch (android.os.RemoteException e) {
      throw new AssertionError(e);
    }
    Parcel data = Parcel.obtain(), reply = Parcel.obtain();
    try {
      data.writeTypedObject(request, 0);
      plugin.transact(IBinder.FIRST_CALL_TRANSACTION + 1, data, reply, 0);
      reply.readException();
      Bundle answer = reply.readTypedObject(Bundle.CREATOR);
      answer.setClassLoader(Main.class.getClassLoader());
      hear("reply", answer);
    } catch (android.os.RemoteException e) {
      throw new AssertionError(e);
    }
    sendBroadcast(new Intent("example.guest.REGISTERED").putExtras(notes("b")).putExtra((String) null, "a key may be null"));
    sendOrderedBroadcast(new Intent("example.guest.REGISTERED"), null, new BroadcastReceiver() {
      @Override public void onReceive(Context context, Intent intent) {
        PendingResult later = goAsync();
        hear("ordered", later.getResultExtras(false));
        later.finish();
      }
    }, null, 0, null, null);
    startActivityForResult(new Intent("example.guest.SCREEN").putExtra("note", new Note("from the app")), 1);
  }

  @Override protected void onNewIntent(Intent intent) { hear("new intent", intent.getExtras()); }

  @Override protected void onActivityResult(int request, int code, Intent data) { hear("result", data.getExtras()); }

  public static final class Registered extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) { hear("registered", intent.getExtras()); }
  }
}
