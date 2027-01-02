package dev.apksim.platformfixture;

import android.app.Activity;
import android.app.Service;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.util.Log;
import android.widget.Button;
import android.widget.LinearLayout;

/** Logs what connections hear of a service of the app's own. */
public class Binds extends Activity {
  private static void log(String what) { Log.i("cycle", what); }

  public static class Bound extends Service {
    private static final class Named extends Binder {
      final String name;
      Named(String name) { this.name = name; }
    }
    @Override public void onCreate() { log("service made"); }
    @Override public int onStartCommand(Intent i, int flags, int id) { log("service started"); return START_NOT_STICKY; }
    @Override public IBinder onBind(Intent i) { log("service bind " + i.getAction()); return i.getAction().equals("null") ? null : new Named(i.getAction()); }
    @Override public boolean onUnbind(Intent i) { log("service unbind " + i.getAction()); return false; }
    @Override public void onDestroy() { log("service gone"); }
  }

  private static final class Link implements ServiceConnection {
    private final String who;
    Link(String who) { this.who = who; }
    @Override public void onServiceConnected(ComponentName n, IBinder b) { log(who + " connected " + ((Bound.Named) b).name); }
    @Override public void onServiceDisconnected(ComponentName n) { log(who + " disconnected"); }
    @Override public void onBindingDied(ComponentName n) { log(who + " died"); }
    @Override public void onNullBinding(ComponentName n) { log(who + " null"); }
  }

  private final Link a = new Link("a"), b = new Link("b");
  private Intent to(String action) { return new Intent(action).setClass(this, Bound.class); }
  private void bind(Link link, String action, int flags) { log("bind " + link.who + " " + bindService(to(action), link, flags)); }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    LinearLayout all = new LinearLayout(this);
    all.setOrientation(LinearLayout.VERTICAL);
    all.setPadding(0, 200, 0, 0);
    button(all, "Wait", () -> bind(a, "one", 0));
    button(all, "Start", () -> startService(to(null)));
    button(all, "Again", () -> bind(a, "one", 0));
    button(all, "Other", () -> bind(a, "two", 0));
    button(all, "Null", () -> bind(b, "null", 0));
    button(all, "Create", () -> bind(a, "one", Context.BIND_AUTO_CREATE));
    button(all, "Stop", () -> log("stop " + stopService(to(null))));
    button(all, "Unbind", () -> {
      unbindService(a);
      log("unbound");
      try { unbindService(a); } catch (IllegalArgumentException e) { log("again IllegalArgumentException"); }
    });
    setContentView(all);
  }
  private void button(LinearLayout into, String text, Runnable action) {
    Button b = new Button(this);
    b.setText(text);
    b.setAllCaps(false);
    b.setOnClickListener(v -> action.run());
    into.addView(b);
  }
}
