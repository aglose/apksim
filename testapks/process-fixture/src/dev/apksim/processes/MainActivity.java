package dev.apksim.processes;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.net.Uri;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.app.Notification;
import android.app.NotificationManager;
import android.service.notification.StatusBarNotification;
import android.os.Process;
import android.util.Log;
import android.widget.TextView;
import java.util.List;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Checks what a device guarantees across an app's processes and logs each as "PASS name" or "FAIL name: ...", then
 * "DONE passed/total". The remote ones run in {@code :remote}.
 */
public class MainActivity extends Activity {
  private static final String TAG = "Processes";
  private static volatile String back = "none";
  private final BlockingQueue<String> results = new LinkedBlockingQueue<>();
  private volatile String state = "created";
  private int passed, total;
  private TextView text;

  private static final class Link implements ServiceConnection {
    final BlockingQueue<Object> events = new LinkedBlockingQueue<>();

    @Override public void onServiceConnected(ComponentName n, IBinder b) { events.add(b); }
    @Override public void onServiceDisconnected(ComponentName n) { events.add("disconnected"); }
    @Override public void onNullBinding(ComponentName n) { events.add("null binding"); }
    @Override public void onBindingDied(ComponentName n) { events.add("binding died"); }

    Object next() throws InterruptedException { return events.poll(60, TimeUnit.SECONDS); }
  }

  private interface Fact { Object get() throws Exception; }

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    text = new TextView(this);
    text.setText("Checking");
    setContentView(text);
    registerReceiver(new BroadcastReceiver() {
      @Override public void onReceive(Context c, Intent i) { back = i.getStringExtra("text"); }
    }, new IntentFilter("dev.apksim.processes.BACK"), Context.RECEIVER_NOT_EXPORTED);
    if (state == null) new Thread(this::checks, "checks").start();
  }

  @Override
  protected void onActivityResult(int request, int code, Intent data) {
    results.add(request + " " + code + " " + (data == null ? "nothing" : data.getStringExtra("text")));
  }

  @Override protected void onResume() { super.onResume(); state = "resumed"; }
  @Override protected void onPause() { super.onPause(); state = "paused"; }
  @Override protected void onStop() { super.onStop(); state = "stopped"; }

  /** What an activity of :web answers that is asked to DO something. */
  private String answer(Class<?> activity, int request, String what) throws InterruptedException {
    startActivityForResult(new Intent(this, activity).putExtra("do", what), request);
    return results.poll(60, TimeUnit.SECONDS);
  }

  /** Activities that run in :web. */
  private void activities(String pkg) throws Exception {
    String web = pkg + ":web";
    same("an activity runs in the process it declares, and answers", "5 -1 " + web, () -> answer(WebActivity.class, 5, "answer"));
    becomes("the one that asked is in front again", "resumed", () -> state);
    same("one that only finishes", "6 0 nothing", () -> answer(WebActivity.class, 6, "finish"));
    same("one there asks one here", "7 -1 9 -1 " + pkg + " stopped paused 1", () -> answer(WebActivity.class, 7, "ask here"));
    same("one there asks one there", "8 -1 9 -1 " + web + " paused 1", () -> answer(WebActivity.class, 8, "ask there"));
    same("one on top is given the next intent", "9 -1 again to the same", () -> answer(WebActivity.class, 9, "single top"));
    same("one there clears those above it", "10 -1 back to the same, above destroyed", () -> answer(WebActivity.class, 10, "clear top"));
    same("the one below a dialog there is paused", "11 -1 " + web, () -> {
      startActivityForResult(new Intent(this, WebDialog.class).putExtra("do", "wait"), 11);
      for (int i = 0; i < 1200 && !App.ask(this, "local", "below").equals("shown"); i++) Thread.sleep(50);
      Thread.sleep(300);
      String below = state;
      sendBroadcast(new Intent("dev.apksim.processes.GO").setPackage(pkg));
      String r = results.poll(60, TimeUnit.SECONDS);
      return below.equals("paused") ? r : below;
    });
    same("one whose process ends", "12 0 nothing", () -> answer(WebActivity.class, 12, "kill"));
    same("and the next starts it again", "13 -1 " + web, () -> answer(WebActivity.class, 13, "answer"));
    same("one that answers and ends its process", "14 -1 " + web, () -> answer(WebActivity.class, 14, "answer and end"));
    same("one that ends it as it pauses", "18 -1 " + web, () -> answer(WebActivity.class, 18, "answer and end in onPause"));
    same("one that starts as its process is killed", "16 -1 " + web, () -> {
      answer(WebActivity.class, 15, "answer");
      Process.killProcess(Integer.parseInt(App.ask(this, "web", "pid")));
      return answer(WebActivity.class, 16, "answer");
    });
    same("ProcessPhoenix's runs here", "17 -1 " + pkg, () -> answer(com.jakewharton.processphoenix.PhoenixActivity.class, 17, "answer"));
    same("the callbacks here hear of this process's activities alone", "[AnswerActivity, MainActivity, OtherActivity, PhoenixActivity]", () -> App.seen.toString());
  }

  private void same(String name, Object wanted, Fact got) {
    total++;
    Object g;
    try {
      g = got.get();
    } catch (Throwable e) {
      g = e;
    }
    boolean ok = wanted.equals(g);
    if (ok) passed++;
    Log.i(TAG, (ok ? "PASS " : "FAIL ") + name + (ok ? "" : ": " + g + ", not " + wanted));
  }

  /** As {@link #same}, for what another process does in its own time. */
  private void becomes(String name, Object wanted, Fact got) {
    same(name, wanted, () -> {
      Object g = null;
      for (int i = 0; i < 600; i++) {
        g = got.get();
        if (wanted.equals(g)) break;
        Thread.sleep(50);
      }
      return g;
    });
  }

  private void checks() {
    try {
      String pkg = getPackageName(), pid = String.valueOf(Process.myPid()), uid = String.valueOf(Process.myUid());
      App.mark = "set in the default process";
      same("the default process has the package's name", pkg, App::getProcessName);
      same("Application.getProcessName in static initializer", pkg, () -> App.PROCESS_AT_CLINIT);
      same("ActivityThread.currentProcessName in static initializer", pkg, () -> App.AT_CURRENT_AT_CLINIT);
      same("ActivityThread.getProcessName in static initializer", pkg, () -> App.AT_GET_AT_CLINIT);
      same("Application.getProcessName in constructor", pkg, () -> App.processAtInit);
      same("ActivityThread.currentProcessName in constructor", pkg, () -> App.atCurrentAtInit);
      same("ActivityThread.getProcessName in constructor", pkg, () -> App.atGetAtInit);
      same("getRunningAppProcesses in attachBaseContext", pkg, () -> App.runningProcessAtAttach);
      same(":remote's provider answered Application.onCreate", pkg + ":remote", () -> App.remoteAtStart);
      same("and a provider's onCreate here", pkg + ":remote", () -> LocalProvider.remoteAtCreate);
      same("a provider in :remote is not this process's", false, () -> pid.equals(App.ask(this, "remote", "pid")));
      same("and is queried", App.ask(this, "remote", "pid"), () -> {
        try (var c = getContentResolver().query(Uri.parse("content://dev.apksim.processes.remote/x"), null, null, null, null)) {
          c.moveToFirst();
          return c.getString(0);
        }
      });
      same("statics are each process's own", "unset", () -> App.ask(this, "remote", "mark"));
      same("Application.onCreate ran once here", 1, () -> App.created);
      same("a multiprocess provider is made here", pid, () -> App.ask(this, "each", "pid"));

      Link link = new Link();
      same("bindService", true, () -> bindService(new Intent(this, RemoteService.class).putExtra("text", "bound"), link, BIND_AUTO_CREATE));
      IBinder binder = (IBinder) link.next();
      IRemote remote = IRemote.Stub.asInterface(binder);
      same("another process's service is a proxy", false, () -> remote instanceof IRemote.Stub);
      String remotePid = remote.ask("pid");
      becomes("a broadcast from attachBaseContext", pkg + ":remote early", () -> remote.ask("heard"));
      same("its provider called this process as it was made", "false", () -> remote.ask("stopped"));
      same("a file from before it started", "kept", () -> remote.ask("read " + getFileStreamPath("first.txt")));
      same("the service and the provider share a process", remotePid, () -> App.ask(this, "remote", "pid"));
      same("the service's process name", pkg + ":remote", () -> remote.ask("process"));
      same("Process.myProcessName", pkg + ":remote", () -> remote.ask("myProcessName"));
      same(":remote Application.getProcessName in static initializer", pkg + ":remote", () -> remote.ask("processAtClinit"));
      same(":remote Process.myProcessName in static initializer", pkg + ":remote", () -> remote.ask("myProcessAtClinit"));
      same(":remote ActivityThread.currentProcessName in static initializer", pkg + ":remote", () -> remote.ask("atCurrentAtClinit"));
      same(":remote ActivityThread.getProcessName in static initializer", pkg + ":remote", () -> remote.ask("atGetAtClinit"));
      same(":remote Application.getProcessName in constructor", pkg + ":remote", () -> remote.ask("processAtInit"));
      same(":remote Process.myProcessName in constructor", pkg + ":remote", () -> remote.ask("myProcessAtInit"));
      same(":remote ActivityThread.currentProcessName in constructor", pkg + ":remote", () -> remote.ask("atCurrentAtInit"));
      same(":remote ActivityThread.getProcessName in constructor", pkg + ":remote", () -> remote.ask("atGetAtInit"));
      same(":remote getRunningAppProcesses in attachBaseContext", pkg + ":remote", () -> remote.ask("runningProcessAtAttach"));
      same("the processes have the same splits", App.fact(this, "splits"), () -> remote.ask("splits"));
      same("the processes share a uid", uid, () -> remote.ask("uid"));
      same("Application.onCreate ran once there", "1", () -> remote.ask("created"));
      same("the caller is this process", pid + " " + uid, () -> remote.ask("caller"));
      same("a call runs on a binder thread", "false", () -> remote.ask("main thread"));
      same("the bind's intent", "bound", () -> remote.ask("extra"));
      same("an in argument is a copy", 1, () -> {
        Bundle b = new Bundle();
        b.putInt("n", 1);
        if (remote.touch(b) != 99) return "touch failed";
        return b.getInt("n");
      });
      same("a callback comes back", "hello from " + remotePid, () -> {
        AtomicReference<String> heard = new AtomicReference<>();
        remote.echo(new IEcho.Stub() {
          @Override public void heard(String text) { heard.set(text); }
        }, "hello");
        return heard.get();
      });
      try (var out = openFileOutput("shared.txt", MODE_PRIVATE)) {
        out.write("shared".getBytes());
      }
      same("a file written here", "shared", () -> remote.ask("file"));
      same("and its path", "shared", () -> remote.ask("read " + getFileStreamPath("shared.txt")));
      getSharedPreferences("shared", MODE_PRIVATE).edit().putString("text", "written first").commit();
      same("preferences written before the other process reads them", "written first", () -> remote.ask("prefs"));
      same("the default process's provider, from :remote", pid, () -> remote.ask("local provider"));
      same("a multiprocess provider is made in :remote too", remotePid, () -> remote.ask("each provider"));

      var keys = java.security.KeyStore.getInstance("AndroidKeyStore");
      keys.load(null);
      for (String old : java.util.Collections.list(keys.aliases())) keys.deleteEntry(old);  // an earlier launch's
      same("a Keystore key made here", "[made here]", () -> App.key("made here", true));
      same("and one in :remote", "[made here, made in :remote]", () -> remote.ask("make key"));
      same("are both here", "[made here, made in :remote]", () -> App.key(null, false));

      Link none = new Link();
      bindService(new Intent("null").setClass(this, RemoteService.class), none, BIND_AUTO_CREATE);
      same("onNullBinding", "null binding", none::next);
      unbindService(none);

      startService(new Intent(this, RemoteService.class).putExtra("text", "started"));
      becomes("startService", "started", () -> remote.ask("started"));
      sendBroadcast(new Intent(this, RemoteReceiver.class).putExtra("text", "explicit"));
      becomes("a manifest receiver in :remote", pkg + ":remote explicit", () -> remote.ask("heard"));
      same("does not run here", "none", () -> RemoteService.heard);
      PendingIntent.getBroadcast(this, 1, new Intent(this, RemoteReceiver.class).putExtra("text", "pending"),
          PendingIntent.FLAG_IMMUTABLE).send();
      same("a PendingIntent of an app that only writes its number is none", "null and what follows", () -> {
        Parcel p = Parcel.obtain(), theirs = Parcel.obtain();
        PendingIntent.writePendingIntentOrNullToParcel(PendingIntent.getBroadcast(this, 1, new Intent(this, RemoteReceiver.class), PendingIntent.FLAG_IMMUTABLE), p);
        p.setDataPosition(0);
        theirs.writeInt(p.readInt());
        theirs.writeString("what follows");
        theirs.setDataPosition(0);
        return PendingIntent.readPendingIntentOrNullFromParcel(theirs) + " and " + theirs.readString();
      });
      becomes("a PendingIntent's broadcast", pkg + ":remote pending", () -> remote.ask("heard"));
      sendBroadcast(new Intent(Intent.ACTION_VIEW).setClass(this, RemoteReceiver.class).putExtra("text", "view"));
      becomes("an explicit one with an action of Android's", pkg + ":remote view", () -> remote.ask("heard"));
      sendBroadcast(new Intent("dev.apksim.processes.PING").setPackage(pkg).putExtra("text", "by package"));
      becomes("a broadcast to the package", pkg + ":remote by package", () -> remote.ask("heard"));
      sendBroadcast(new Intent("dev.apksim.processes.RUNTIME").putExtra("text", "implicit"));
      becomes("a receiver :remote registered", "implicit", () -> remote.ask("registered"));
      sendBroadcast(new Intent("dev.apksim.processes.PING").putExtra("text", "implicit"));
      Thread.sleep(300);
      same("an implicit broadcast is not for a manifest receiver", pkg + ":remote by package", () -> remote.ask("heard"));

      startService(new Intent(this, RemoteService.class).putExtra("text", "start others"));
      becomes("a service here that :remote starts", "from " + pkg + ":remote", () -> LocalService.started);
      becomes("two activities here that :remote starts in one go", pkg + " 2", () -> OtherActivity.created);
      becomes("a broadcast :remote sends", "from " + pkg + ":remote", () -> back);
      startService(new Intent(this, RemoteService.class).putExtra("text", "notify"));
      becomes("the notifications :remote posts", "[7 Playing on, 8 Downloaded, 9 Kept]", () -> RemoteService.notifications(this));
      NotificationManager notifications = getSystemService(NotificationManager.class);
      same("its channel", NotificationManager.IMPORTANCE_HIGH, () -> notifications.getNotificationChannel("remote").getImportance());
      for (StatusBarNotification n : notifications.getActiveNotifications()) {
        if (n.getId() == 7) n.getNotification().contentIntent.send();
      }
      becomes("the PendingIntent of one, sent here", "tapped", () -> back);
      startService(new Intent(this, RemoteService.class).putExtra("text", "send").putExtra("sender", PendingIntent.getBroadcast(this, 2,
          new Intent("dev.apksim.processes.BACK").setPackage(pkg).putExtra("text", "from a sender"), PendingIntent.FLAG_IMMUTABLE).getIntentSender()));
      becomes("an IntentSender, sent there", "from a sender", () -> back);
      notifications.cancel("done", 8);
      notifications.notify(10, new Notification.Builder(this, "remote").setSmallIcon(android.R.drawable.ic_media_play)
          .setContentTitle("Main").build());
      becomes("what this process cancels and posts, there", "[10 Main, 7 Playing on, 9 Kept]", () -> remote.ask("notifications"));
      Thread there = new Thread(() -> {
        try {
          remote.ask("race");
        } catch (android.os.RemoteException e) {
          Log.i(TAG, "FAIL the race", e);
        }
      });
      there.start();
      for (int n = 1; n < 200; n++) App.change(this, n);
      there.join();
      becomes("processes that change one notification at once end with the same", true, () -> {
        Thread.sleep(300);
        return RemoteService.notifications(this).equals(remote.ask("notifications"));
      });
      notifications.cancel(20);
      becomes("and one cancelled last is gone", "[10 Main, 7 Playing on, 9 Kept]", () -> remote.ask("notifications"));
      App.Observer observer = new App.Observer(this);
      App.notifyChange(this, "here");
      becomes("notifyChange here, observed there, whose own is observed here", "nested 2", () -> observer.heard + " " + observer.times);
      same("and there", "nested 2", () -> remote.ask("observed"));
      remote.ask("change");
      becomes("notifyChange there, observed here", "there 3", () -> observer.heard + " " + observer.times);
      same("and once there", "there 3", () -> remote.ask("observed"));
      var jobs = getSystemService(android.app.job.JobScheduler.class);
      job("scheduled");
      becomes("a job runs in the process its service declares", pkg + ":remote scheduled 1", () -> remote.ask("job"));
      becomes("and is over here", "[]", () -> jobs.getAllPendingJobs().toString());
      job("slow");
      becomes("a slow one", pkg + ":remote slow 2", () -> remote.ask("job"));
      job("instead");
      becomes("the one scheduled in its place meanwhile runs after it", pkg + ":remote instead 3", () -> remote.ask("job"));
      becomes("once", "[]", () -> jobs.getAllPendingJobs().toString());
      if (!getIntent().getBooleanExtra("art_engine", false)) {  // app-processes-check.sh: ART runs a job again for the work it left (issue 1851)
        afterItsEnd(jobs, remote, job("takes one", new android.app.job.JobInfo.Builder(9, new ComponentName(this, RemoteJob.class)).setMinimumLatency(1)));
        becomes("work enqueued as a job ends there is the next job's", " one after", () -> remote.ask("deliveries"));
        remote.ask("finish");
        becomes("which ends too", "[]", () -> jobs.getAllPendingJobs().toString());
        afterItsEnd(jobs, remote, job("takes one", new android.app.job.JobInfo.Builder(10, new ComponentName(this, RemoteJob.class)).setPeriodic(24 * 3_600_000)));
        Thread.sleep(1500);
        same("a daily job does not run again at once for it", " one after one", () -> remote.ask("deliveries"));
        same("and is still there", true, () -> jobs.getPendingJob(10) != null);
        jobs.cancel(10);
      }
      same("stopService", true, () -> stopService(new Intent(this, RemoteService.class)));
      startService(new Intent(this, RemoteService.class).putExtra("text", "short"));
      same("stopService right after startService", true, () -> stopService(new Intent(this, RemoteService.class)));
      same("leaves it stopped", false, () -> stopService(new Intent(this, RemoteService.class)));

      Link waits = new Link();
      same("bindService that creates nothing", true, () -> bindService(new Intent(this, ThirdService.class).setAction("waits"), waits, 0));
      Thread.sleep(300);
      same("starts no process", false, () -> names().contains("dev.apksim.third"));
      Link third = new Link();
      AtomicReference<IRemote> thirdRef = new AtomicReference<>();
      same("a process with a name of its own", "dev.apksim.third", () -> {
        bindService(new Intent(this, ThirdService.class), third, BIND_AUTO_CREATE);
        IRemote t = IRemote.Stub.asInterface((IBinder) third.next());
        thirdRef.set(t);
        return t.ask("process");
      });
      same("third Application.getProcessName in static initializer", "dev.apksim.third", () -> thirdRef.get().ask("processAtClinit"));
      same("third Application.getProcessName in constructor", "dev.apksim.third", () -> thirdRef.get().ask("processAtInit"));
      same("and connects the binding that waited", true, () -> waits.next() instanceof IBinder);
      becomes("the running processes", "[" + pkg + ", " + pkg + ":remote, dev.apksim.third]", () -> names().toString());
      String expectedImportances = "{" + pkg + "=" + ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
          + ", " + pkg + ":remote=" + ActivityManager.RunningAppProcessInfo.IMPORTANCE_SERVICE
          + ", dev.apksim.third=" + ActivityManager.RunningAppProcessInfo.IMPORTANCE_SERVICE + "}";
      becomes("running process importances here", expectedImportances, () -> App.runningImportances(this));
      becomes("running process importances in :remote", expectedImportances, () -> remote.ask("runningImportances"));
      same("getMyMemoryState in :remote", pkg + ":remote " + ActivityManager.RunningAppProcessInfo.IMPORTANCE_SERVICE,
          () -> remote.ask("myMemoryState"));
      bindService(new Intent(this, ThirdService.class), third, BIND_AUTO_CREATE);
      Thread.sleep(500);
      same("a second bind of a connection calls nothing back", "[]", third.events::toString);
      unbindService(third);
      same("the last BIND_AUTO_CREATE unbound destroys the service", "disconnected", waits::next);
      same("and ends the other bindings", "binding died", waits::next);

      AtomicInteger died = new AtomicInteger();
      binder.linkToDeath(died::incrementAndGet, 0);
      Link unbinds = new Link();
      bindService(new Intent(this, RemoteService.class).setAction("again"), unbinds, 0);
      unbinds.next();
      startService(new Intent(this, RemoteService.class).putExtra("text", "notify"));
      becomes("a foreground service again", "[10 Main, 7 Playing on, 8 Downloaded, 9 Kept]", () -> RemoteService.notifications(this));
      try {
        remote.ask("kill");
      } catch (android.os.DeadObjectException e) {
        // As it should.
      }
      same("onServiceDisconnected", "disconnected", link::next);
      becomes("binderDied", 1, died::get);
      becomes("the ended process's foreground notification goes", "[10 Main, 8 Downloaded, 9 Kept]", () -> RemoteService.notifications(this));
      same("the dead binder", false, binder::isBinderAlive);
      IRemote after = IRemote.Stub.asInterface((IBinder) link.next());
      same("BIND_AUTO_CREATE starts the process again", false, () -> after.ask("pid").equals(remotePid));
      same("on the same clock", true, () -> Math.abs(Long.parseLong(after.ask("time")) - System.currentTimeMillis()) < 1000);
      same("the new one has the notifications from its start", "[10 Main, 8 Downloaded, 9 Kept]", () -> after.ask("notifications at start"));
      same("with its statics new", "none", () -> after.ask("started"));
      same("the provider answers from the new one", after.ask("pid"), () -> App.ask(this, "remote", "pid"));
      try {
        after.ask("say goodbye");
      } catch (android.os.DeadObjectException e) {
        // As it should.
      }
      becomes("what a process sends before it ends itself", "goodbye", () -> back);
      link.next();
      int newPid = Integer.parseInt(IRemote.Stub.asInterface((IBinder) link.next()).ask("pid"));
      unbindService(link);
      Process.killProcess(newPid);
      becomes("killProcess ends another process of the app", false, () -> names().contains(pkg + ":remote"));
      getFileStreamPath("early").createNewFile();
      Link early = new Link();
      bindService(new Intent(this, RemoteService.class), early, BIND_AUTO_CREATE);
      becomes("a channel :remote makes before it is attached", "theirs", () -> App.channel(this));
      IRemote starting = IRemote.Stub.asInterface((IBinder) early.next());
      App.channel(this, "ours");
      becomes("and what this process changes of it later, there", "ours", () -> starting.ask("channel"));
      unbindService(early);
      job("ends after");
      becomes("a job that ends its process once it has finished", "[]", () -> jobs.getAllPendingJobs().toString());
      getFileStreamPath("failed").delete();
      job(7, "fails once");
      becomes("a job that throws as it starts", true, () -> getFileStreamPath("failed").exists());
      job("ends its process");
      Thread.sleep(5000);
      same("one that throws is still to be done", true, () -> jobs.getPendingJob(7) != null);
      same("one that ends its process before it has finished too", true, () -> jobs.getPendingJob(5) != null);
      becomes("and both are after their backoff", "[]", () -> jobs.getAllPendingJobs().toString());
      var extras = new android.os.PersistableBundle();
      extras.putString("text", "ends its process");
      jobs.schedule(new android.app.job.JobInfo.Builder(6, new ComponentName(this, RemoteJob.class)).setExtras(extras)
          .setPeriodic(24 * 3_600_000).setBackoffCriteria(10_000, android.app.job.JobInfo.BACKOFF_POLICY_LINEAR).build());
      becomes("a daily job ends its process", true, () -> getFileStreamPath("ended").exists());
      Thread.sleep(5000);
      becomes("and runs again after its backoff, not a day later", false, () -> getFileStreamPath("ended").exists());
      jobs.cancel(6);
      job(8, "ends its process");
      becomes("a job that ends its process", true, () -> getFileStreamPath("ended").exists());
      Thread.sleep(1500);  // until it waits for its backoff, 10 s
      job(8, "another");
      same("a new one with its number does not wait for that", true, () -> {
        for (int i = 0; i < 120 && jobs.getPendingJob(8) != null; i++) Thread.sleep(50);
        return jobs.getPendingJob(8) == null;
      });
      getFileStreamPath("ended").delete();
      if (getIntent().getBooleanExtra("activities_here", false)) {  // the ART engine: app-processes-check.sh
        same("an activity of another process runs here", "5 -1 " + pkg, () -> answer(WebActivity.class, 5, "answer"));
      } else activities(pkg);
      var apart = new android.os.PersistableBundle();
      apart.putString("text", "holds");
      ComponentName service = new ComponentName(this, RemoteJob.class);
      jobs.schedule(new android.app.job.JobInfo.Builder(78, service).setMinimumLatency(3_600_000).build());
      jobs.forNamespace("apart").schedule(new android.app.job.JobInfo.Builder(78, service).setExtras(apart).setMinimumLatency(1).build());
      peer("exported", new Intent(this, PeerReceiver.class));
      peer("package", new Intent("dev.apksim.processes.PING").setPackage(pkg));
      peer("guarded", new Intent(this, GuardedReceiver.class));
    } catch (Throwable e) {
      total++;
      Log.i(TAG, "FAIL the checks ended", e);
    }
    String done = "DONE " + passed + "/" + total;
    Log.i(TAG, done);
    runOnUiThread(() -> text.setText(done));
    watch();
  }

  /** Logs what :remote knows that scripts/app-processes-check.sh changes, each time it does, over that process's end too. */
  private void watch() {
    Link link = new Link();
    bindService(new Intent(this, RemoteService.class), link, BIND_AUTO_CREATE);
    try {
      boolean first = true;
      while (true) {
        IRemote remote = nextRemote(link);
        try {
          if (!first) Log.i(TAG, "REATTACHED :remote " + remote.ask("pid"));
          first = false;
          remote.ask("schedule");
          Log.i(TAG, "DEVICE at start " + remote.ask("device at start"));
          for (String camera = "", device = "", importance = ""; ; Thread.sleep(50)) {
            String now = "CAMERA in :remote " + remote.ask("camera");
            String there = "DEVICE in :remote " + remote.ask("device");
            String imp = "IMPORTANCE in :remote " + remote.ask("runningImportances");
            if (!now.equals(camera)) Log.i(TAG, now);
            if (!there.equals(device)) Log.i(TAG, there);
            if (!imp.equals(importance)) Log.i(TAG, imp);
            camera = now;
            device = there;
            importance = imp;
          }
        } catch (android.os.DeadObjectException e) {
          // nextRemote() waits for the reconnected IBinder after disconnected
        }
      }
    } catch (android.os.RemoteException | InterruptedException e) {
      Log.i(TAG, "FAIL watching :remote", e);
    }
  }

  private static IRemote nextRemote(Link link) throws InterruptedException {
    for (; ; ) {
      Object event = link.next();
      if (event instanceof IBinder b) return IRemote.Stub.asInterface(b);
      if (event == null) throw new IllegalStateException("timed out waiting for :remote");
    }
  }

  /** Logs INTENT as another app's instance hands it to the system process (SystemLink), for the script to send back. */
  private static void peer(String text, Intent intent) {
    intent.putExtra("text", text).putExtra("dev.apksim.system.senderPackage", "dev.apksim.another")
        .putExtra("dev.apksim.system.senderUid", 10_999);
    android.os.Parcel p = android.os.Parcel.obtain();
    intent.writeToParcel(p, 0);
    Log.i(TAG, "PEER " + text + " " + java.util.Base64.getEncoder().encodeToString(p.marshall()));
    p.recycle();
  }

  /**
   * Enqueues work for a job that takes one item and leaves another, and more once its process has said that it is over and
   * before the main thread here, where the scheduler would hear it, gets to that.
   */
  private void afterItsEnd(android.app.job.JobScheduler jobs, IRemote remote, android.app.job.JobInfo job) throws Exception {
    String before = remote.ask("deliveries");
    for (String action : List.of("one", "left")) jobs.enqueue(job, new android.app.job.JobWorkItem(new Intent(action)));
    becomes("a job there takes work", before + " one", () -> remote.ask("deliveries"));
    var done = new java.util.concurrent.CountDownLatch(1);
    runOnUiThread(() -> {
      try {
        remote.ask("finish");
        Thread.sleep(1000);
        jobs.enqueue(job, new android.app.job.JobWorkItem(new Intent("after")));
      } catch (Exception e) {
        Log.i(TAG, "FAIL enqueue", e);
      }
      done.countDown();
    });
    done.await();
  }

  /** Job 5, of another process's service, now. */
  private void job(String text) {
    job(5, text);
  }

  private void job(int id, String text) {
    getSystemService(android.app.job.JobScheduler.class).schedule(job(text, new android.app.job.JobInfo.Builder(id, new ComponentName(this, RemoteJob.class))
        .setMinimumLatency(1).setBackoffCriteria(10_000, android.app.job.JobInfo.BACKOFF_POLICY_LINEAR)));
  }

  private static android.app.job.JobInfo job(String text, android.app.job.JobInfo.Builder b) {
    var extras = new android.os.PersistableBundle();
    extras.putString("text", text);
    return b.setExtras(extras).build();
  }

  private List<String> names() {
    List<String> l = new java.util.ArrayList<>();
    for (var p : getSystemService(ActivityManager.class).getRunningAppProcesses()) l.add(p.processName);
    java.util.Collections.sort(l.subList(1, l.size()), java.util.Comparator.reverseOrder());
    java.util.Collections.sort(l.subList(1, l.size()), (a, b) -> Boolean.compare(!a.startsWith(getPackageName()), !b.startsWith(getPackageName())));
    return l;
  }
}
