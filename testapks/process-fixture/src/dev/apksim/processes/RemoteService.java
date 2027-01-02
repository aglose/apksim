package dev.apksim.processes;

import android.Manifest;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.os.Binder;
import android.service.notification.StatusBarNotification;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.media.session.MediaSession;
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
  private App.Observer observer;
  private final BroadcastReceiver runtime = new BroadcastReceiver() {
    @Override public void onReceive(Context c, Intent i) { registered = i.getStringExtra("text"); }
  };

  @Override
  public void onCreate() {
    observer = new App.Observer(this);
    // Of a class the manifest has too: another app's broadcast to that one is not for these.
    registerReceiver(new PeerReceiver(), new IntentFilter("dev.apksim.processes.OWN"), Context.RECEIVER_NOT_EXPORTED);
    registerReceiver(new PeerReceiver(), new IntentFilter("dev.apksim.processes.OWN"), Manifest.permission.CAMERA, null, Context.RECEIVER_EXPORTED);
    registerReceiver(runtime, new IntentFilter("dev.apksim.processes.RUNTIME"), Context.RECEIVER_NOT_EXPORTED);
  }

  @Override
  public int onStartCommand(Intent i, int flags, int id) {
    started = i.getStringExtra("text");
    if ("start others".equals(started)) {
      startService(new Intent(this, LocalService.class).putExtra("text", "from " + App.getProcessName()));
      Intent other = new Intent(this, OtherActivity.class);
      getApplicationContext().startActivities(new Intent[] {new Intent(other).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), other});
      sendBroadcast(new Intent("dev.apksim.processes.BACK").setPackage(getPackageName())
          .putExtra("text", "from " + App.getProcessName()));
    }
    android.content.IntentSender sender = i.getParcelableExtra("sender");
    if (sender != null) {
      try {
        sender.sendIntent(this, 0, null, null, null);
      } catch (android.content.IntentSender.SendIntentException e) {
        android.util.Log.i("processes", "FAIL an IntentSender", e);
      }
    }
    if ("notify".equals(started)) {
      NotificationManager m = getSystemService(NotificationManager.class);
      m.createNotificationChannel(new NotificationChannel("remote", "Remote", NotificationManager.IMPORTANCE_HIGH));
      MediaSession session = new MediaSession(this, "remote");
      Intent tapped = new Intent("dev.apksim.processes.BACK").setPackage(getPackageName()).putExtra("text", "tapped");
      startForeground(7, new Notification.Builder(this, "remote").setSmallIcon(android.R.drawable.ic_media_play)
          .setContentTitle("Playing").setStyle(new Notification.MediaStyle().setMediaSession(session.getSessionToken())).setLargeIcon(android.graphics.Bitmap.createBitmap(1200, 1200, android.graphics.Bitmap.Config.ARGB_8888))
          .setContentIntent(PendingIntent.getBroadcast(this, 1, tapped, PendingIntent.FLAG_IMMUTABLE)).build());
      // An update, without the foreground service's flag.
      m.notify(7, new Notification.Builder(this, "remote").setSmallIcon(android.R.drawable.ic_media_play)
          .setContentTitle("Playing on").setContentIntent(PendingIntent.getBroadcast(this, 1, tapped, PendingIntent.FLAG_IMMUTABLE)).build());
      m.notify("done", 8, new Notification.Builder(this, "remote").setSmallIcon(android.R.drawable.ic_media_play)
          .setContentTitle("Downloaded").build());
      m.notify(9, new Notification.Builder(this, "remote").setSmallIcon(android.R.drawable.ic_media_play)
          .setContentTitle("Kept").build());
    }
    return START_NOT_STICKY;
  }

  static String notifications(Context c) {
    java.util.TreeSet<String> l = new java.util.TreeSet<>();
    for (StatusBarNotification n : c.getSystemService(NotificationManager.class).getActiveNotifications()) {
      l.add(n.getId() + " " + n.getNotification().extras.getCharSequence(Notification.EXTRA_TITLE));
    }
    return l.toString();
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
          case "race":
            for (int n = 0; n < 200; n++) {
              App.change(RemoteService.this, n);
            }
            return "done";
          case "notifications at start": return App.notificationsAtStart;
          case "notifications": return notifications(RemoteService.this);
          case "large content intent": return DeepNotifications.replace(RemoteService.this);
          case "channel": return App.channel(RemoteService.this);
          case "heard": return heard;
          case "job": return RemoteJob.ran;
          case "job events": return RemoteJob.events;
          case "deliveries": return RemoteJob.deliveries;
          case "added": RemoteJob.added.countDown(); return "ok";
          case "finish": RemoteJob.finish.release(); return "ok";
          case "schedule":
            // Far off, for scripts/app-processes-check.sh to see.
            getSystemService(android.app.job.JobScheduler.class).schedule(new android.app.job.JobInfo.Builder(77,
                new android.content.ComponentName(RemoteService.this, RemoteJob.class)).setMinimumLatency(3_600_000).build());
            return "done";
          case "observed": return observer.heard + " " + observer.times;
          case "change": App.notifyChange(RemoteService.this, "there"); return "done";
          case "device": return App.device(RemoteService.this);
          case "device at start": return App.deviceAtStart;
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
