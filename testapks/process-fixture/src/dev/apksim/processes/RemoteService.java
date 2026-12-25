package dev.apksim.processes;

import android.Manifest;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Looper;
import android.os.Process;
import android.os.RemoteException;
import java.io.File;

public class RemoteService extends Service {
  static volatile String started = "none";
  static volatile String heard = "none";
  static volatile String registered = "none";
  private final BroadcastReceiver runtime = new BroadcastReceiver() {
    @Override public void onReceive(Context c, Intent i) { registered = i.getStringExtra("text"); }
  };

  @Override
  public void onCreate() {
    registerReceiver(runtime, new IntentFilter("dev.apksim.processes.RUNTIME"), Context.RECEIVER_NOT_EXPORTED);
  }

  @Override
  public int onStartCommand(Intent i, int flags, int id) {
    started = i.getStringExtra("text");
    if ("start others".equals(started)) {
      startService(new Intent(this, LocalService.class).putExtra("text", "from " + App.getProcessName()));
      startActivity(new Intent(this, OtherActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
      sendBroadcast(new Intent("dev.apksim.processes.BACK").setPackage(getPackageName())
          .putExtra("text", "from " + App.getProcessName()));
    }
    return START_NOT_STICKY;
  }

  private static String read(File f) {
    try {
      return new String(java.nio.file.Files.readAllBytes(f.toPath()));
    } catch (java.io.IOException e) {
      return e.toString();
    }
  }

  @Override public void onDestroy() { started = "destroyed"; }

  @Override
  public IBinder onBind(Intent i) {
    if ("null".equals(i.getAction())) return null;
    return new IRemote.Stub() {
      @Override
      public String ask(String what) {
        switch (what) {
          case "caller": return Binder.getCallingPid() + " " + Binder.getCallingUid();
          case "main thread": return String.valueOf(Looper.myLooper() == Looper.getMainLooper());
          case "started": return started;
          case "time": return String.valueOf(System.currentTimeMillis());
          case "heard": return heard;
          case "registered": return registered;
          case "extra": return i.getStringExtra("text");
          case "camera": return String.valueOf(checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED);
          case "local provider": return App.ask(RemoteService.this, "local", "pid");
          case "each provider": return App.ask(RemoteService.this, "each", "pid");
          case "prefs": return getSharedPreferences("shared", MODE_PRIVATE).getString("text", "none");
          case "file": return read(getFileStreamPath("shared.txt"));
          case "stopped": return RemoteProvider.stopped;
          case "keys": return App.key(null, false);
          case "make key": return App.key("made in :remote", true);
          case "say goodbye":
            sendBroadcast(new Intent("dev.apksim.processes.BACK").setPackage(getPackageName()).putExtra("text", "goodbye"));
            Process.killProcess(Process.myPid());
            return null;
          case "kill": Process.killProcess(Process.myPid()); return null;
          default:
            if (what.startsWith("read ")) return read(new File(what.substring(5)));
            return App.fact(RemoteService.this, what);
        }
      }

      @Override public int touch(Bundle values) { values.putInt("n", 99); return values.getInt("n"); }
      @Override public void echo(IEcho back, String text) throws RemoteException { back.heard(text + " from " + Process.myPid()); }
    };
  }
}
