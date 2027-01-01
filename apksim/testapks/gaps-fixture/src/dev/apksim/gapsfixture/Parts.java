package dev.apksim.gapsfixture;

import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.IBinder;
import android.os.Process;

/** The components the manifest declares: the services and the receiver report the process they run in. */
public final class Parts {
  private Parts() {}

  static void at(String name) {
    Main.say(name + " pid=" + (Process.myPid() == Main.pid) + " isolated=" + Process.isIsolated());
  }

  public abstract static class Base extends Service {
    @Override
    public void onCreate() {
      at(getClass().getSimpleName());
    }

    @Override
    public IBinder onBind(Intent intent) {
      return null;
    }
  }

  public static final class Remote extends Base {}

  public static final class Isolated extends Base {}

  public static final class Same extends Base {}

  public static final class Off extends Base {}

  public static final class Receiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
      at("Receiver");
    }
  }

  public static final class Provider extends ContentProvider {
    @Override
    public boolean onCreate() {
      Main.say("Provider created");
      return true;
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) {
      return null;
    }

    @Override
    public String getType(Uri uri) {
      return "text/plain";
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
      return null;
    }

    @Override
    public int delete(Uri uri, String selection, String[] args) {
      return 0;
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] args) {
      return 0;
    }
  }
}
