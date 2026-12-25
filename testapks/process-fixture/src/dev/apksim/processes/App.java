package dev.apksim.processes;

import android.app.Application;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.Process;

public class App extends Application {
  static String notificationsAtStart, deviceAtStart;
  /** What each process has of its own: set by the default process's checks. */
  static volatile String mark = "unset";
  static volatile int created;
  static volatile String remoteAtStart = "not asked";

  @Override
  protected void attachBaseContext(Context base) {
    super.attachBaseContext(base);
    if (getProcessName().equals(getPackageName())) {
      sendBroadcast(new android.content.Intent(this, RemoteReceiver.class).putExtra("text", "early"));
    }
  }

  @Override
  public void onCreate() {
    notificationsAtStart = RemoteService.notifications(this);
    deviceAtStart = device(this);
    super.onCreate();
    created++;
    // The other process's provider answers before this process has started: that process starts for it.
    if (getProcessName().equals(getPackageName())) remoteAtStart = ask(this, "remote", "process");
  }

  private static String night(android.content.res.Configuration c) {
    return (c.uiMode & android.content.res.Configuration.UI_MODE_NIGHT_MASK) == android.content.res.Configuration.UI_MODE_NIGHT_YES ? "dark" : "light";
  }

  /** What scripts/app-processes-check.sh changes about the device. */
  static String device(Context c) {
    var config = c.getResources().getConfiguration();
    var cr = c.getContentResolver();
    var network = c.getSystemService(android.net.ConnectivityManager.class).getActiveNetworkInfo();
    return night(config) + " " + config.getLocales().get(0).toLanguageTag() + " font=" + config.fontScale
        + " zone=" + java.util.TimeZone.getDefault().getID()
        + " anim=" + android.provider.Settings.Global.getFloat(cr, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
        + " setting=" + android.provider.Settings.Global.getString(cr, "process_check")
        + " network=" + (network != null && network.isConnected() ? "on" : "off")
        + " year=" + java.time.Year.now();
  }

  /** Counts what it hears of content://dev.apksim.processes.changes/TEXT and keeps the last. */
  static final class Observer extends android.database.ContentObserver {
    volatile String heard = "none";
    final java.util.concurrent.atomic.AtomicInteger times = new java.util.concurrent.atomic.AtomicInteger();

    private final Context context;

    Observer(Context c) {
      super(null);
      context = c;
      c.getContentResolver().registerContentObserver(Uri.parse("content://dev.apksim.processes.changes"), true, this);
    }

    @Override public void onChange(boolean self, Uri uri) {
      times.incrementAndGet();
      heard = uri.getLastPathSegment();
      if (heard.equals("here") && !getProcessName().equals(context.getPackageName())) notifyChange(context, "nested");
    }
  }

  static void notifyChange(Context c, String what) {
    c.getContentResolver().notifyChange(Uri.parse("content://dev.apksim.processes.changes/" + what), null);
  }

  /** Posts or cancels notification 20: which of the two is last depends on the processes' order. */
  static void change(Context c, int n) {
    android.app.NotificationManager m = c.getSystemService(android.app.NotificationManager.class);
    if (n % 3 == 0) m.cancel(20);
    else m.notify(20, new android.app.Notification.Builder(c, "remote").setSmallIcon(android.R.drawable.ic_media_play)
        .setContentTitle(getProcessName() + " " + n).build());
  }

  static String ask(Context c, String provider, String what) {
    Bundle b = c.getContentResolver().call(Uri.parse("content://dev.apksim.processes." + provider), "ask", what, null);
    return b == null ? null : b.getString("answer");
  }

  /** A fact about the process this runs in. */
  static String fact(Context c, String what) {
    switch (what) {
      case "process": return getProcessName();
      case "myProcessName": return android.os.Build.VERSION.SDK_INT >= 33 ? Process.myProcessName() : getProcessName();
      case "pid": return String.valueOf(Process.myPid());
      case "uid": return String.valueOf(Process.myUid());
      case "mark": return mark;
      case "splits": return java.util.Arrays.toString(c.getApplicationInfo().splitNames);
      case "created": return String.valueOf(created);
      default: return "?";
    }
  }

  /** Makes an AES key in the Android Keystore, or says whether it has one. */
  static String key(String alias, boolean make) {
    try {
      if (make) {
        var g = javax.crypto.KeyGenerator.getInstance("AES", "AndroidKeyStore");
        g.init(new android.security.keystore.KeyGenParameterSpec.Builder(alias, android.security.keystore.KeyProperties.PURPOSE_ENCRYPT).build());
        g.generateKey();
      }
      var store = java.security.KeyStore.getInstance("AndroidKeyStore");
      store.load(null);
      return java.util.Collections.list(store.aliases()).stream().sorted().toList().toString();
    } catch (Exception e) {
      return e.toString();
    }
  }

  /** A provider that answers {@link #fact}, wherever it runs. */
  public abstract static class Facts extends ContentProvider {
    @Override public boolean onCreate() { return true; }

    @Override
    public Bundle call(String method, String what, Bundle extras) {
      Bundle b = new Bundle();
      b.putString("answer", fact(getContext(), what));
      return b;
    }

    @Override public String getType(Uri uri) { return null; }
    @Override public Uri insert(Uri uri, ContentValues v) { return null; }
    @Override public int delete(Uri uri, String s, String[] a) { return 0; }
    @Override public int update(Uri uri, ContentValues v, String s, String[] a) { return 0; }

    @Override
    public Cursor query(Uri uri, String[] p, String s, String[] a, String o) {
      android.database.MatrixCursor c = new android.database.MatrixCursor(new String[] {"pid"});
      c.addRow(new Object[] {Process.myPid()});
      return c;
    }
  }
}
